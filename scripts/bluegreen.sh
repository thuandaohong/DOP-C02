#!/usr/bin/env bash
# =============================================================================
# bluegreen.sh — Blue/green deploy ShipFast trên ALB + 2 ASG (A5)
# -----------------------------------------------------------------------------
# Dùng:
#   scripts/bluegreen.sh status               # xem màu active, trọng số, số máy, alarm
#   scripts/bluegreen.sh deploy <image_tag>   # deploy tag vào màu idle, chuyển traffic dần
#   scripts/bluegreen.sh rollback             # trả 100% traffic về màu trước (nếu còn chạy)
#   scripts/bluegreen.sh cleanup <old_color>  # chờ KEEP_OLD_MINUTES rồi tắt màu cũ
#
# Chạy local:  AWS_PROFILE=shipfast-dev scripts/bluegreen.sh status
# Chạy CI   :  workflow deploy-bluegreen.yml / rollback.yml (credential qua OIDC)
#
# Nguồn sự thật (SSM Parameter Store):
#   /shipfast/dev/active_color         màu đang nhận traffic
#   /shipfast/dev/<color>/image_tag    image mà máy màu đó chạy (user data đọc lúc boot)
#
# Tài nguyên tìm theo QUY ƯỚC TÊN (Terraform đặt): shipfast-dev-alb,
# shipfast-dev-blue / -green (cả ASG lẫn target group), alarm shipfast-dev-<color>-5xx...
# → script không cần đọc Terraform state.
#
# Cần: aws CLI v2, jq, curl.
# =============================================================================
set -euo pipefail

# ----- Cấu hình (ghi đè bằng biến môi trường) --------------------------------
PROJECT="${PROJECT:-shipfast}"
ENV_NAME="${ENV_NAME:-dev}"
DESIRED="${DESIRED:-2}"                    # số máy cho màu mới
STEPS="${STEPS:-10 50 100}"                # % traffic cho màu mới qua từng bước
BAKE_SECONDS="${BAKE_SECONDS:-180}"        # thời gian "ủ" mỗi bước (≥ 180 để alarm kịp kêu)
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-600}"    # chờ máy mới healthy tối đa (giây)
KEEP_OLD_MINUTES="${KEEP_OLD_MINUTES:-15}" # giữ màu cũ để rollback tức thì
PREFIX="$PROJECT-$ENV_NAME"
PARAM_ROOT="/$PROJECT/$ENV_NAME"

# ----- Tiện ích ---------------------------------------------------------------
log() { echo "[$(date -u +%H:%M:%S)] $*" >&2; } # ghi ra stderr để không lẫn với giá trị trả về
die() {
  log "❌ $*"
  exit 1
}
# Ghi markdown vào trang Summary của GitHub Actions (chạy local thì bỏ qua)
summary() { if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then echo "$*" >>"$GITHUB_STEP_SUMMARY"; fi; }
other() { if [ "$1" = blue ]; then echo green; else echo blue; fi; }

param_get() { aws ssm get-parameter --name "$1" --query Parameter.Value --output text; }
param_put() { aws ssm put-parameter --name "$1" --value "$2" --overwrite >/dev/null; }

# ----- Tìm tài nguyên theo tên -------------------------------------------------
discover() {
  LB_ARN=$(aws elbv2 describe-load-balancers --names "$PREFIX-alb" \
    --query 'LoadBalancers[0].LoadBalancerArn' --output text 2>/dev/null) ||
    die "Không thấy ALB $PREFIX-alb — envs/dev đã apply chưa?"
  ALB_DNS=$(aws elbv2 describe-load-balancers --load-balancer-arns "$LB_ARN" \
    --query 'LoadBalancers[0].DNSName' --output text)
  # JMESPath: lọc listener có Port == 80 (backtick = literal số trong JMESPath)
  LISTENER_ARN=$(aws elbv2 describe-listeners --load-balancer-arn "$LB_ARN" \
    --query 'Listeners[?Port==`80`].ListenerArn | [0]' --output text)
  TG_blue=$(aws elbv2 describe-target-groups --names "$PREFIX-blue" \
    --query 'TargetGroups[0].TargetGroupArn' --output text)
  TG_green=$(aws elbv2 describe-target-groups --names "$PREFIX-green" \
    --query 'TargetGroups[0].TargetGroupArn' --output text)
}
tg_of() { if [ "$1" = blue ]; then echo "$TG_blue"; else echo "$TG_green"; fi; }

# ----- Traffic ------------------------------------------------------------------
# set_traffic <color> <percent>: màu đó nhận <percent>%, màu kia nhận phần còn lại.
# Thay TOÀN BỘ default action của listener :80 (Terraform đã ignore_changes phần này).
set_traffic() {
  local color=$1 pct=$2 wb wg
  if [ "$color" = blue ]; then
    wb=$pct
    wg=$((100 - pct))
  else
    wg=$pct
    wb=$((100 - pct))
  fi
  # jq -n dựng JSON an toàn (không ghép chuỗi tay → không lỗi dấu nháy)
  local actions
  actions=$(jq -cn \
    --arg b "$TG_blue" --arg g "$TG_green" --argjson wb "$wb" --argjson wg "$wg" '[{
      Type: "forward",
      ForwardConfig: {
        TargetGroups: [{TargetGroupArn: $b, Weight: $wb}, {TargetGroupArn: $g, Weight: $wg}],
        TargetGroupStickinessConfig: {Enabled: false}
      }}]') || die "Không dựng được JSON default action"
  # `|| die` tường minh: hàm này được gọi cả trong ngữ cảnh `cmd || rollback_deploy`,
  # nơi `set -e` KHÔNG có hiệu lực → lỗi sẽ bị nuốt nếu không tự kiểm tra.
  aws elbv2 modify-listener --listener-arn "$LISTENER_ARN" --default-actions "$actions" >/dev/null ||
    die "modify-listener thất bại — KIỂM TRA TRỌNG SỐ LISTENER BẰNG TAY"
  log "Traffic: blue $wb% / green $wg%"
}

current_weights() {
  aws elbv2 describe-listeners --listener-arns "$LISTENER_ARN" \
    --query 'Listeners[0].DefaultActions[0].ForwardConfig.TargetGroups[].[TargetGroupArn,Weight]' \
    --output text | while read -r arn w; do
    if [ "$arn" = "$TG_blue" ]; then echo "blue=$w"; else echo "green=$w"; fi
  done | sort | tr '\n' ' '
}

# ----- Capacity -----------------------------------------------------------------
# Chỉ đổi desired; min=0, max=4 do Terraform đặt (ASG ignore_changes desired_capacity).
scale() {
  aws autoscaling update-auto-scaling-group --auto-scaling-group-name "$PREFIX-$1" \
    --desired-capacity "$2" || die "Không scale được ASG $PREFIX-$1"
  log "ASG $PREFIX-$1 → desired $2"
}
instance_count() { # gồm cả máy đang Pending / Terminating
  aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$PREFIX-$1" \
    --query 'length(AutoScalingGroups[0].Instances)' --output text
}
healthy_count() {
  aws elbv2 describe-target-health --target-group-arn "$(tg_of "$1")" \
    --query 'length(TargetHealthDescriptions[?TargetHealth.State==`healthy`])' --output text
}
# Tự viết vòng chờ thay cho `aws elbv2 wait target-in-service`: waiter đó có thể
# trả về ngay khi TG chưa có target nào, và không cho đặt timeout tuỳ ý.
wait_healthy() { # wait_healthy <color> <n>
  local color=$1 n=$2 waited=0 h
  while :; do
    h=$(healthy_count "$color")
    log "TG $color: $h/$n healthy"
    [ "$h" -ge "$n" ] && return 0
    [ "$waited" -ge "$HEALTH_TIMEOUT" ] && return 1
    sleep 15
    waited=$((waited + 15))
  done
}
wait_empty() {
  while [ "$(instance_count "$1")" -gt 0 ]; do
    log "Chờ ASG $1 về 0 máy..."
    sleep 15
  done
}

# ----- Alarm --------------------------------------------------------------------
alarms_in_alarm() { # số alarm của màu đang ở trạng thái ALARM
  aws cloudwatch describe-alarms --state-value ALARM \
    --alarm-names "$PREFIX-$1-5xx" "$PREFIX-$1-unhealthy" \
    --query 'length(MetricAlarms)' --output text
}
# Alarm có thể còn ALARM từ lần deploy lỗi trước (chưa có datapoint mới để về OK).
# Chuyển traffic khi đó → bake rollback oan ngay lập tức.
wait_alarms_ok() {
  local waited=0
  while [ "$(alarms_in_alarm "$1")" -gt 0 ]; do
    [ "$waited" -ge 300 ] && return 1
    log "Alarm $1 còn ALARM (từ lần trước?) — chờ về OK..."
    sleep 20
    waited=$((waited + 20))
  done
}

# ----- Kiểm tra -----------------------------------------------------------------
# Smoke test qua listener rule theo header → đi thẳng vào màu idle (0% traffic thật)
smoke_test() { # smoke_test <color> <expected_tag>
  local color=$1 tag=$2 base="http://$ALB_DNS" v
  curl -fsS --max-time 5 -H "X-Target-Color: $color" "$base/health" >/dev/null || return 1
  curl -fsS --max-time 5 -H "X-Target-Color: $color" "$base/ready" >/dev/null || return 1 # có DB
  v=$(curl -fsS --max-time 5 -H "X-Target-Color: $color" "$base/version" | jq -r .version) || return 1
  log "Smoke $color: /version = $v (mong đợi $tag)"
  [ "$v" = "$tag" ] # đúng phiên bản vừa deploy, không phải bản cũ còn sót
}

# Ủ: tạo traffic giả (~2 req/s, KHÔNG header → đi theo trọng số) + kiểm tra alarm mỗi 15s.
# Dev không có người dùng thật; không có request thì không có 5xx, alarm không bao giờ kêu.
bake() { # bake <color> → 0 = ổn, 1 = alarm kêu
  local color=$1 end=$((SECONDS + BAKE_SECONDS)) next_check=$((SECONDS + 15))
  log "Ủ ${BAKE_SECONDS}s, theo dõi alarm $color..."
  while [ "$SECONDS" -lt "$end" ]; do # $SECONDS: biến bash, số giây từ lúc script chạy
    curl -s -o /dev/null --max-time 3 "http://$ALB_DNS/items" || true
    sleep 0.5
    if [ "$SECONDS" -ge "$next_check" ]; then
      if [ "$(alarms_in_alarm "$color")" -gt 0 ]; then
        log "🚨 Alarm $color đang ALARM"
        return 1
      fi
      next_check=$((SECONDS + 15))
    fi
  done
  # Kiểm tra LẦN CUỐI khi hết giờ ủ: alarm kêu trong 15s cuối (hoặc BAKE_SECONDS < 15)
  # vẫn phải bị bắt trước khi sang bước traffic tiếp theo.
  if [ "$(alarms_in_alarm "$color")" -gt 0 ]; then
    log "🚨 Alarm $color đang ALARM (kiểm tra cuối)"
    return 1
  fi
}

# Rollback trong lúc deploy: màu cũ CHƯA từng bị tắt → chỉ cần đổi trọng số (vài giây)
rollback_deploy() { # rollback_deploy <old> <new> <lý do>
  log "⏪ ROLLBACK: $3"
  set_traffic "$1" 100
  scale "$2" 0
  summary "### ❌ Deploy thất bại, đã rollback về **$1**: $3"
  exit 1
}

# ============================== Lệnh ==========================================
cmd_status() {
  discover
  local active
  active=$(param_get "$PARAM_ROOT/active_color")
  echo "ALB:      http://$ALB_DNS"
  echo "Active:   $active"
  echo "Weights:  $(current_weights)"
  for c in blue green; do
    printf '%-6s tag=%-10s instances=%s healthy=%s alarms_firing=%s\n' "$c" \
      "$(param_get "$PARAM_ROOT/$c/image_tag")" "$(instance_count "$c")" \
      "$(healthy_count "$c")" "$(alarms_in_alarm "$c")"
  done
}

cmd_deploy() {
  local tag=${1:-}
  [ -n "$tag" ] || die "Thiếu image_tag"
  [[ "$tag" =~ ^[0-9a-f]{7,40}$ ]] || die "image_tag phải là git SHA (hex), nhận được: $tag"
  # Kiểm tra trước: tag không có trong ECR → máy mới boot sẽ docker pull lỗi
  aws ecr describe-images --repository-name "$PROJECT" --image-ids imageTag="$tag" >/dev/null 2>&1 ||
    die "Image $PROJECT:$tag không có trong ECR"
  discover

  local old new
  old=$(param_get "$PARAM_ROOT/active_color")
  new=$(other "$old")
  log "Deploy $tag: $old (active) → $new (idle)"
  [ "$(healthy_count "$old")" -ge 1 ] || log "⚠️  Màu active $old không có máy healthy"

  # Màu idle còn máy (vd đang trong thời gian giữ của lần trước, hoặc rollback tay)
  # → tắt hẳn trước, để mọi máy của màu mới đều boot với tag mới.
  if [ "$(instance_count "$new")" -gt 0 ]; then
    scale "$new" 0
    wait_empty "$new"
  fi

  # 1–2. Ghi tag TRƯỚC, scale SAU: user data đọc parameter lúc boot
  param_put "$PARAM_ROOT/$new/image_tag" "$tag"
  scale "$new" "$DESIRED"

  # 3. Máy mới qua health check của ALB
  wait_healthy "$new" "$DESIRED" ||
    rollback_deploy "$old" "$new" "TG $new không healthy sau ${HEALTH_TIMEOUT}s"

  # 4. Smoke test đi thẳng vào màu mới (chưa có traffic thật)
  smoke_test "$new" "$tag" || rollback_deploy "$old" "$new" "smoke test $new thất bại"
  wait_alarms_ok "$new" || rollback_deploy "$old" "$new" "alarm $new không về OK"

  # 5. Chuyển traffic từng bước, ủ sau mỗi bước (kể cả 100%: màu cũ vẫn chạy để lùi)
  for pct in $STEPS; do
    set_traffic "$new" "$pct"
    bake "$new" || rollback_deploy "$old" "$new" "alarm $new kêu ở mức $pct%"
  done

  # 6. Chốt màu mới
  param_put "$PARAM_ROOT/active_color" "$new"
  log "✅ $new ($tag) đang nhận 100% traffic"
  summary "### ✅ Deployed \`$tag\` → **$new** (màu cũ $old giữ ${KEEP_OLD_MINUTES} phút)"
  # Cho workflow biết màu cũ để bước cleanup tắt sau
  if [ -n "${GITHUB_OUTPUT:-}" ]; then echo "old_color=$old" >>"$GITHUB_OUTPUT"; fi
}

cmd_cleanup() { # tắt màu cũ sau thời gian giữ — NẾU nó vẫn không phải màu active
  local old=${1:-}
  [ "$old" = blue ] || [ "$old" = green ] || die "old_color phải là blue|green"
  log "Giữ $old thêm ${KEEP_OLD_MINUTES} phút để rollback tức thì..."
  sleep $((KEEP_OLD_MINUTES * 60))
  # Trong lúc chờ có thể đã chạy workflow rollback → $old thành active lại → không tắt
  if [ "$(param_get "$PARAM_ROOT/active_color")" = "$old" ]; then
    log "Đã có rollback về $old trong lúc chờ → không tắt"
    return 0
  fi
  scale "$old" 0
  summary "Đã tắt màu cũ **$old**"
}

cmd_rollback() { # trả traffic về màu trước — chỉ được nếu màu đó còn máy healthy
  discover
  local cur prev
  cur=$(param_get "$PARAM_ROOT/active_color")
  prev=$(other "$cur")
  [ "$(healthy_count "$prev")" -ge 1 ] ||
    die "Màu $prev không còn máy healthy → chạy deploy với image_tag cũ ($(param_get "$PARAM_ROOT/$prev/image_tag")) (roll forward)"
  set_traffic "$prev" 100
  param_put "$PARAM_ROOT/active_color" "$prev"
  log "⏪ 100% traffic → $prev ($(param_get "$PARAM_ROOT/$prev/image_tag")). Màu $cur vẫn chạy để điều tra."
  summary "### ⏪ Rollback: 100% traffic → **$prev**"
}

# Kiểm tra công cụ trước khi làm bất cứ gì (macOS: brew install jq)
for tool in aws jq curl; do
  command -v "$tool" >/dev/null || die "Thiếu lệnh '$tool'"
done

case "${1:-}" in
status) cmd_status ;;
deploy) cmd_deploy "${2:-}" ;;
cleanup) cmd_cleanup "${2:-}" ;;
rollback) cmd_rollback ;;
*)
  echo "Dùng: $0 status | deploy <tag> | cleanup <old_color> | rollback" >&2
  exit 2
  ;;
esac
