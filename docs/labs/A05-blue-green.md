# A5 — Blue/green deploy tự làm: chuyển traffic dần, tự rollback khi có alarm

> **Mục tiêu:** merge code app → CI push image (A4) → workflow deploy **tự động**: dựng màu idle với image mới, kiểm tra, chuyển traffic **10% → 50% → 100%**, theo dõi alarm sau mỗi bước. Có lỗi thì **trả traffic về màu cũ trong vài giây**. Thành công thì giữ màu cũ thêm 15 phút (để rollback nhanh) rồi tắt.
>
> **Account:** `shipfast-dev` · **Region:** `us-east-1` · **Thời gian:** ~3h (mỗi lần deploy ~15 phút)
> **Điều kiện:** A3 chạy được (`envs/dev` đã apply), A4 có pipeline CI push image và environment `dev`.
> **Chi phí:** như A3 (~$0,12/h); lúc deploy có 4 EC2 chạy cùng lúc, thêm ~$0,02/h. Alarm CloudWatch: 4 alarm, nằm trong free tier (10 alarm). ➜ **destroy cuối buổi.**

---

## Phần 0. Hiểu trước khi gõ (30 phút)

### 0.1 Các chiến lược deploy (đề thi hỏi rất nhiều)

| Chiến lược | Cách làm | Downtime | Rollback | Chi phí lúc deploy |
|---|---|---|---|---|
| **All at once / in-place** | Thay bản mới trên mọi máy cùng lúc | Có | Chậm (deploy lại bản cũ) | Không thêm |
| **Rolling** | Thay từng nhóm máy (batch) | Không, nhưng **giảm capacity** | Chậm (rolling ngược lại) | Không thêm |
| **Rolling with additional batch** | Thêm 1 batch mới trước rồi mới rolling | Không, giữ nguyên capacity | Chậm | Thêm 1 batch |
| **Immutable** | Dựng nhóm máy mới hoàn toàn, xong mới bỏ máy cũ | Không | Nhanh (xoá nhóm mới) | Gấp đôi trong lúc deploy |
| **Blue/green** | 2 môi trường song song, **chuyển traffic** từ blue sang green | Không | **Rất nhanh** (chuyển traffic về) | Gấp đôi trong lúc deploy |
| **Canary** | Blue/green nhưng chuyển **một phần nhỏ trước** (10%), chờ, rồi phần còn lại | Không | Rất nhanh, **ít người dùng bị ảnh hưởng** | Gấp đôi |
| **Linear** | Chuyển đều: 10% mỗi N phút | Không | Rất nhanh | Gấp đôi |

**A5 làm: blue/green + chuyển traffic kiểu canary nhiều bước** (10 → 50 → 100), có **bake time** (thời gian "ủ" để quan sát) sau mỗi bước.

### 0.2 Luồng deploy

```
CI push shipfast:abc1234 (main) ──workflow_run──► deploy-bluegreen.yml  ⏸ duyệt (environment dev)
                                                     │
 active_color = blue  →  idle = green                ▼
 ┌────────────────────────────────────────────────────────────────────────────────┐
 │ 1. Ghi /shipfast/dev/green/image_tag = abc1234                                  │
 │ 2. Scale ASG green 0 → 2   (user data đọc tag ở bước 1)                          │
 │ 3. Chờ TG green: 2/2 healthy                          ── timeout ──► ROLLBACK    │
 │ 4. Smoke test: curl -H "X-Target-Color: green" /health /ready /version          │
 │                                                       ── sai ──────► ROLLBACK    │
 │ 5. Trọng số blue/green: 90/10 → ủ 3' → 50/50 → ủ 3' → 0/100 → ủ 3'               │
 │    trong lúc ủ: tạo traffic giả + 15s kiểm tra alarm green ── ALARM ──► ROLLBACK │
 │ 6. active_color = green                                                         │
 │ 7. Giữ blue 15 phút (rollback tức thì nếu cần) → scale blue về 0                │
 └────────────────────────────────────────────────────────────────────────────────┘
 ROLLBACK = trọng số về blue 100 / green 0 (vài giây) + scale green về 0
```

### 0.3 Ba thứ trạng thái và ai giữ

| Trạng thái | Nơi lưu | Ai đổi |
|---|---|---|
| Màu đang active | SSM `/shipfast/dev/active_color` | Script deploy (bước 6) |
| Image của từng màu | SSM `/shipfast/dev/<color>/image_tag` | Script deploy (bước 1) |
| Trọng số traffic | Listener :80 của ALB | Script deploy (bước 5) |
| Số máy mỗi màu | `desired_capacity` của ASG | Script deploy (bước 2, 7) |

Terraform tạo các thứ này nhưng **không giành quyền điều khiển** (`ignore_changes`, đã làm ở A1/A3). Đây là **ranh giới Terraform ↔ pipeline**.

### 0.4 Smoke test màu idle: header routing thay cho test listener

Trước khi cho người dùng thật vào màu mới, cần **gọi thẳng** vào màu đó qua ALB. Có 2 cách:

| Cách | Làm | Nhược |
|---|---|---|
| Test listener `:8080` trỏ TG idle (kiểu CodeDeploy ECS) | Thêm listener + mở SG 8080 | Thêm port mở ra internet; script phải đổi target của listener test mỗi lần |
| **Listener rule theo header** (dùng ở đây) | Rule: header `X-Target-Color: green` → TG green; `blue` → TG blue | Ai biết header cũng gọi được màu idle (lab chấp nhận; production dùng giá trị header bí mật hoặc chỉ cho IP nội bộ) |

Rule theo header là **tĩnh**: Terraform tạo 1 lần, không cần đổi khi deploy. Request **không** có header thì rơi xuống **default action** (chia theo trọng số).

```
Listener :80
 ├─ rule 10: header X-Target-Color = blue  → TG blue
 ├─ rule 20: header X-Target-Color = green → TG green
 └─ default: forward có trọng số (blue W1 / green W2)   ← script deploy đổi W1/W2
```

### 0.5 Alarm: "con mắt" của quá trình deploy

Mỗi màu có 2 alarm (Terraform tạo trong module ALB):

| Alarm | Metric (namespace `AWS/ApplicationELB`) | Điều kiện | Bắt lỗi gì |
|---|---|---|---|
| `shipfast-dev-<color>-5xx` | `HTTPCode_Target_5XX_Count`, Sum / 60s | ≥ 3 | App trả 500 (bug code, mất kết nối DB...) |
| `shipfast-dev-<color>-unhealthy` | `UnHealthyHostCount`, Maximum / 60s | ≥ 1 | Máy fail health check |

- Dimension: `LoadBalancer` + `TargetGroup` → alarm tách riêng cho **từng màu**. Đó là lý do cần 2 target group: biết lỗi đến từ **bản mới** hay bản cũ.
- `treat_missing_data = notBreaching`: màu không có traffic (không có dữ liệu) được coi là OK.
- **Traffic giả** trong lúc ủ: dev không có người dùng thật, nên không có request thì không có 5xx, alarm không bao giờ kêu. Script tự gọi `/items` ~2 request/giây trong lúc ủ. Production dùng **CloudWatch Synthetics canary** (B21) hoặc traffic thật.
- **Độ trễ:** metric ALB có độ phân giải 1 phút, cộng ~1–2 phút để alarm đổi trạng thái. Nên bake time phải **≥ 3 phút**, ngắn hơn thì alarm chưa kịp kêu đã chuyển bước tiếp.

> **Đề thi:** CodeDeploy làm đúng việc này bằng **"rollback when alarm thresholds are met"**: gắn CloudWatch alarm vào deployment group, alarm kêu thì tự rollback.

### 0.6 Vì sao giữ màu cũ 15 phút?

- Lỗi có thể xuất hiện **sau** khi đã 100% (memory leak, job chạy định kỳ...).
- Màu cũ còn chạy → rollback = **đổi trọng số**, mất vài giây.
- Màu cũ đã tắt → rollback = **deploy lại tag cũ**, mất ~10 phút.
- CodeDeploy EC2 blue/green có đúng tuỳ chọn này: *"Terminate the original instances … after X minutes"*.

### 0.7 Connection draining khi chuyển traffic

- Đổi trọng số: **request mới** theo trọng số mới; request đang chạy vẫn chạy xong trên máy cũ.
- Scale màu cũ về 0: ASG **deregister** máy khỏi TG → ALB ngừng gửi request mới, chờ request dở chạy xong tối đa `deregistration_delay` (30s, A3) → rồi mới terminate máy.
- Stickiness tắt: mỗi request được chia ngẫu nhiên theo trọng số. Nếu app cần session dính máy thì bật **target group stickiness** ở mức forward action. Khi đó chuyển traffic chậm hơn (người dùng cũ dính màu cũ đến hết thời gian stickiness).

### 0.8 Script tách khỏi workflow

Logic nằm trong **`scripts/bluegreen.sh`**, còn workflow chỉ gọi script:
- Chạy được **từ laptop** (`AWS_PROFILE=shipfast-dev scripts/bluegreen.sh status`), nên debug không phải push rồi chờ CI.
- Workflow ngắn, dễ đọc. Đổi CI (GitHub → CodeBuild) thì giữ nguyên script.
- Tìm tài nguyên bằng **quy ước tên** (`shipfast-dev-alb`, `shipfast-dev-blue`...), không cần đọc Terraform state.

---

## Phần 1. Cấu trúc file

```
.github/workflows/
├── deploy-bluegreen.yml       # MỚI: tự chạy sau ci (main) hoặc bấm tay với image_tag
└── rollback.yml               # MỚI: bấm tay — trả traffic về màu trước
scripts/
└── bluegreen.sh               # MỚI: logic deploy / rollback / status
terraform/modules/alb/
├── main.tf                    # + 2 listener rule theo header
├── alarms.tf                  # MỚI: alarm 5xx + unhealthy cho từng màu
├── variables.tf               # + alarm_5xx_threshold, alarm_actions
└── outputs.tf                 # + alarm_names
```

---

## Phần 2. Terraform: header rule + alarm

### 2.1 Thêm vào `modules/alb/main.tf`
```hcl
# Rule tĩnh: request có header X-Target-Color: <màu> → đi thẳng TG màu đó,
# bỏ qua trọng số. Dùng cho smoke test màu idle trước khi chuyển traffic.
resource "aws_lb_listener_rule" "color_header" {
  for_each = aws_lb_target_group.this

  listener_arn = aws_lb_listener.http.arn
  priority     = each.key == "blue" ? 10 : 20 # số nhỏ được xét trước

  action {
    type             = "forward"
    target_group_arn = each.value.arn
  }

  condition {
    http_header {
      http_header_name = "X-Target-Color"
      values           = [each.key]
    }
  }
}
```

### 2.2 Thêm vào `modules/alb/variables.tf`
```hcl
variable "alarm_5xx_threshold" {
  description = "Số response 5xx từ target trong 1 phút để alarm kêu"
  type        = number
  default     = 3
}

variable "alarm_actions" {
  description = "ARN SNS topic nhận thông báo alarm (A6 điền)"
  type        = list(string)
  default     = []
}
```

### 2.3 `modules/alb/alarms.tf`
```hcl
resource "aws_cloudwatch_metric_alarm" "target_5xx" {
  for_each = aws_lb_target_group.this

  alarm_name        = "${var.name_prefix}-${each.key}-5xx"
  alarm_description = "Target ${each.key} tra 5xx - workflow deploy rollback khi ALARM"

  namespace   = "AWS/ApplicationELB"
  metric_name = "HTTPCode_Target_5XX_Count" # 5xx do APP trả (khác HTTPCode_ELB_5XX_Count: do ALB tự sinh)
  dimensions = {
    LoadBalancer = aws_lb.this.arn_suffix
    TargetGroup  = each.value.arn_suffix
  }

  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = var.alarm_5xx_threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching" # không traffic = không có dữ liệu = OK

  alarm_actions = var.alarm_actions
  ok_actions    = var.alarm_actions
}

resource "aws_cloudwatch_metric_alarm" "unhealthy_hosts" {
  for_each = aws_lb_target_group.this

  alarm_name        = "${var.name_prefix}-${each.key}-unhealthy"
  alarm_description = "Co target ${each.key} fail health check"

  namespace   = "AWS/ApplicationELB"
  metric_name = "UnHealthyHostCount"
  dimensions = {
    LoadBalancer = aws_lb.this.arn_suffix
    TargetGroup  = each.value.arn_suffix
  }

  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"

  alarm_actions = var.alarm_actions
  ok_actions    = var.alarm_actions
}
```

### 2.4 Thêm vào `modules/alb/outputs.tf`
```hcl
output "alarm_names" {
  description = "{ blue = [5xx, unhealthy], green = [...] } — script deploy theo dõi"
  value = {
    for color in keys(aws_lb_target_group.this) : color => [
      aws_cloudwatch_metric_alarm.target_5xx[color].alarm_name,
      aws_cloudwatch_metric_alarm.unhealthy_hosts[color].alarm_name,
    ]
  }
}
```

Apply qua PR (A4): `plan` thấy **+6** (2 rule + 4 alarm), **0 to change** listener (nhờ `ignore_changes`).

---

## Phần 3. `scripts/bluegreen.sh`

```bash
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
```

> `chmod +x scripts/bluegreen.sh` trước khi commit. Git lưu cả quyền thực thi.
>
> Chạy local cần `jq`: `brew install jq`. Script kiểm tra đủ `aws`, `jq`, `curl` trước khi làm gì.
>
> **Bẫy bash đã gặp khi viết script này:** `set -e` **không có hiệu lực** bên trong hàm được gọi ở vế trái của `||` (ví dụ `bake || rollback_deploy`). Nên các lệnh quan trọng (`modify-listener`, `update-auto-scaling-group`) phải tự `|| die`, nếu không thì rollback có thể hỏng mà không báo lỗi.

---

## Phần 4. `.github/workflows/deploy-bluegreen.yml`

```yaml
name: deploy

on:
  # Tự chạy khi workflow "ci" chạy XONG trên main (push image xong)
  workflow_run:
    workflows: [ci]
    types: [completed]
    branches: [main]
  # Hoặc chạy tay với tag bất kỳ đã có trong ECR (deploy lại bản cũ = roll forward)
  workflow_dispatch:
    inputs:
      image_tag:
        description: "Tag image (git SHA 7 ký tự) đã có trong ECR"
        required: true
      bake_seconds:
        description: "Thời gian ủ mỗi bước (giây)"
        default: "180"
      keep_old_minutes:
        description: "Giữ màu cũ bao lâu trước khi tắt"
        default: "15"

permissions:
  contents: read

concurrency:
  group: deploy-dev # 2 deploy không bao giờ chạy chồng nhau
  cancel-in-progress: false

jobs:
  deploy:
    # workflow_run chạy cả khi ci FAIL → chỉ deploy khi ci thành công
    if: github.event_name == 'workflow_dispatch' || github.event.workflow_run.conclusion == 'success'
    runs-on: ubuntu-24.04
    environment: dev # ⏸ duyệt; sub OIDC = environment:dev → role apply
    timeout-minutes: 60
    permissions:
      contents: read
      id-token: write
    env:
      BAKE_SECONDS: ${{ inputs.bake_seconds || '180' }}
      KEEP_OLD_MINUTES: ${{ inputs.keep_old_minutes || '15' }}
    steps:
      - uses: actions/checkout@v4

      - name: Xác định image tag
        env:
          INPUT_TAG: ${{ inputs.image_tag }}
          RUN_SHA: ${{ github.event.workflow_run.head_sha }}
        run: |
          if [ -n "$INPUT_TAG" ]; then TAG="$INPUT_TAG"; else TAG="${RUN_SHA::7}"; fi
          echo "TAG=$TAG" >> "$GITHUB_ENV"
          echo "Deploy tag: $TAG"

      - uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: ${{ vars.AWS_APPLY_ROLE_ARN }}
          aws-region: ${{ vars.AWS_REGION }}
          role-duration-seconds: 3600 # deploy + 15' giữ màu cũ < 1h

      - name: Trạng thái trước deploy
        run: scripts/bluegreen.sh status

      - name: Blue/green deploy
        id: bg
        run: scripts/bluegreen.sh deploy "$TAG"

      - name: Trạng thái sau deploy
        if: always()
        run: scripts/bluegreen.sh status

      - name: Giữ màu cũ rồi tắt
        if: steps.bg.outputs.old_color != ''
        run: scripts/bluegreen.sh cleanup "${{ steps.bg.outputs.old_color }}"
```

> **Vì sao input dùng `env:` rồi mới `$INPUT_TAG`, không nhét thẳng `${{ inputs.image_tag }}` vào `run:`?** Chống **script injection**: `${{ }}` được thay vào script **trước khi** bash chạy. Ai nhập `abc; rm -rf /` thì nó thành lệnh thật. Qua biến môi trường thì chỉ là chuỗi.

---

## Phần 5. `.github/workflows/rollback.yml`

```yaml
name: rollback

on:
  workflow_dispatch: {}

permissions:
  contents: read

# Group KHÁC deploy-dev: rollback phải chạy được NGAY cả khi deploy đang
# trong 15 phút giữ màu cũ (job deploy vẫn đang giữ group deploy-dev).
concurrency:
  group: rollback-dev
  cancel-in-progress: false

jobs:
  rollback:
    runs-on: ubuntu-24.04
    environment: dev
    permissions:
      contents: read
      id-token: write
    steps:
      - uses: actions/checkout@v4
      - uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: ${{ vars.AWS_APPLY_ROLE_ARN }}
          aws-region: ${{ vars.AWS_REGION }}
      - run: scripts/bluegreen.sh rollback
      - if: always()
        run: scripts/bluegreen.sh status
```

> Rollback trong 15 phút: script đổi `active_color` về màu cũ. Bước `cleanup` của job deploy thấy `active_color` == màu nó định tắt → **không tắt**. Hai workflow phối hợp qua **một nguồn sự thật** (SSM parameter).

---

## Phần 6. Chạy (90 phút)

### 6.1 Chuẩn bị
```bash
aws sso login --sso-session shipfast
export AWS_PROFILE=shipfast-dev
# envs/dev đang chạy (A3) và đã có rule + alarm (Phần 2, apply qua PR)
scripts/bluegreen.sh status
```
Kỳ vọng: `Active: blue`, `blue=100 green=0`, blue 2 máy healthy, green 0.

### 6.2 Deploy thử bằng tay từ laptop (debug nhanh)
```bash
BAKE_SECONDS=60 KEEP_OLD_MINUTES=1 scripts/bluegreen.sh deploy <tag-đang-có-trong-ECR>
```
Terminal khác, theo dõi **không downtime**:
```bash
URL=http://$(aws elbv2 describe-load-balancers --names shipfast-dev-alb --query 'LoadBalancers[0].DNSName' --output text)
while true; do printf '%s %s\n' "$(date +%T)" "$(curl -s -o /dev/null -w '%{http_code}' $URL/version) $(curl -s $URL/version)"; sleep 0.5; done
```
Thấy `version` chuyển dần từ tag cũ sang tag mới (trộn lẫn ở các bước 10% và 50%), **không có dòng nào khác 200**.

### 6.3 Deploy tự động end-to-end
1. Nhánh mới → sửa nhỏ app (ví dụ thêm `"color_hint": "new"` vào `/version`, sửa test) → PR → CI xanh → **merge**.
2. `ci` trên main push image → `deploy` tự kích hoạt → **Review deployments → Approve**.
3. Xem log job: chờ healthy → smoke → 10% → ủ → 50% → ủ → 100% → ủ → chốt → giữ 15 phút → tắt màu cũ.
4. Trong lúc đó chạy vòng `curl` ở 6.2, không có lỗi.

### 6.4 Thí nghiệm rollback tự động (bản lỗi)
Tạo image lỗi **chỉ ở `/items`** (health vẫn OK, nên qua được bước healthy và smoke, chỉ alarm mới bắt được):
```bash
git switch -c exp/broken-items
# app/src/shipfast/main.py: dòng đầu hàm list_items thêm:
#     raise HTTPException(status_code=500, detail="boom")   (import HTTPException từ fastapi)
git commit -am "exp: break /items"
TAG=$(git rev-parse --short HEAD)
REPO=$(aws ecr describe-repositories --repository-names shipfast --query 'repositories[0].repositoryUri' --output text)
aws ecr get-login-password | docker login --username AWS --password-stdin ${REPO%/*}
docker build --platform linux/arm64 --target runtime --build-arg APP_VERSION=$TAG -t $REPO:$TAG app
docker push $REPO:$TAG
git switch main   # KHÔNG merge nhánh này
```
GitHub → Actions → **deploy → Run workflow** → `image_tag` = `$TAG` → Approve. Kỳ vọng:
- Healthy ✅, smoke ✅ (vì `/health`, `/ready`, `/version` vẫn chạy).
- Lên 10% → traffic giả gọi `/items` → green trả 500 → alarm `shipfast-dev-green-5xx` **ALARM** sau ~1–2 phút.
- Script: **ROLLBACK** → blue 100% → green về 0 → job đỏ, Summary ghi lý do.
- Vòng `curl /items` chỉ thấy vài lỗi 500 trong lúc 10%. Đó là **blast radius** của canary: chỉ ~10% request bị ảnh hưởng trong ~2 phút.

### 6.5 Thí nghiệm rollback tay
Sau một lần deploy **thành công**, trong vòng 15 phút giữ màu cũ: Actions → **rollback → Run workflow** → Approve.
- Traffic về màu cũ **trong vài giây** (không phải chờ máy boot).
- Job deploy đang ngủ ở bước cleanup: khi tỉnh dậy, log ghi "Đã có rollback … → không tắt".

Thử lại **sau** 15 phút: rollback báo màu cũ không còn máy, gợi ý chạy deploy với tag cũ (**roll forward**).

---

## Phần 7. Sự cố thường gặp

| Hiện tượng | Nguyên nhân | Sửa |
|---|---|---|
| Kẹt "TG green: 0/2 healthy" rồi rollback | User data lỗi (tag không có trong ECR, sai quyền...) | Vào máy green bằng SSM xem `/var/log/cloud-init-output.log` (tăng `HEALTH_TIMEOUT` để kịp vào) |
| Smoke test: version khác tag | Máy boot trước khi ghi parameter (không xảy ra nếu đúng thứ tự); hoặc image build sai `APP_VERSION` | Kiểm tra `--build-arg APP_VERSION` trong ci.yml |
| `wait_alarms_ok` chờ mãi | Alarm còn ALARM từ lần lỗi trước, chưa có datapoint mới | Chờ 1–2 phút; `treat_missing_data` sẽ đưa về OK |
| Deploy không tự chạy sau ci | `workflow_run` chỉ kích hoạt với file workflow **trên nhánh mặc định** | Merge `deploy-bluegreen.yml` vào main trước |
| `ValidationError` khi `modify-listener` | ARN target group sai (đã destroy/apply lại) | Script `discover` lại mỗi lần chạy; kiểm tra tên TG |
| Rollback chờ mãi không chạy | Cùng concurrency group với deploy | Group riêng `rollback-dev` (Phần 5) |

---

## Phần 8. Dọn dẹp

```bash
cd terraform/envs/dev && terraform destroy
```
Destroy xong, lần apply sau `active_color` được tạo lại là `blue`, các ASG về giá trị ban đầu (blue 2 / green 0). Tag image ban đầu lấy từ `terraform.tfvars`, nên **cập nhật nó thành tag mới nhất** để khỏi chạy lại bản cũ.

---

## Phần 9. Checklist A5

- [ ] 2 listener rule theo header + 4 alarm (apply qua PR, listener default **không đổi**)
- [ ] `scripts/bluegreen.sh status` chạy được từ laptop
- [ ] Deploy tay từ laptop: traffic chuyển 10 → 50 → 100, vòng `curl` không lỗi
- [ ] Merge PR app → ci push image → deploy tự chạy (sau khi duyệt) → thành công
- [ ] Bản lỗi `/items` → alarm 5xx → **tự rollback**, chỉ ~10% request lỗi
- [ ] Rollback tay trong 15 phút: tức thì; cleanup không tắt màu đã rollback
- [ ] Hiểu vì sao: bake ≥ 3 phút, traffic giả, 2 TG tách alarm, giữ màu cũ
- [ ] **Destroy `envs/dev`**; cập nhật `initial_image_tag`
- [ ] Ghi `notes/A05.md`

---

## Phần 10. Nhớ (cho đi làm và cho đề)

**Tự làm (A5) ↔ dịch vụ AWS (B10–B12, B15)**

| A5 tự làm | CodeDeploy / dịch vụ AWS |
|---|---|
| 2 ASG + chuyển trọng số ALB | **CodeDeploy EC2 blue/green**: copy ASG (hoặc instance có tag), chuyển ALB/CLB sang nhóm mới |
| Bước 10 → 50 → 100 + ủ | **ECS/Lambda**: `Canary10Percent5Minutes`, `Linear10PercentEvery1Minute`, `AllAtOnce`. EC2 blue/green chỉ chuyển **all at once** |
| Header rule để smoke test | **ECS blue/green: test listener** (port riêng); hook `AfterAllowTestTraffic` chạy Lambda test |
| `bake` kiểm tra alarm | **Rollback when alarm thresholds are met** (gắn CloudWatch alarm vào deployment group) |
| Rollback khi healthy/smoke lỗi | **Rollback when a deployment fails** |
| Giữ màu cũ 15' rồi tắt | *Terminate original instances … after N minutes* (EC2) / termination wait time (ECS) |
| Tự rollback = đổi trọng số | CodeDeploy rollback = **deployment mới** với revision cũ (đề hay bẫy: không phải "khôi phục" mà là deploy lại) |
| Lambda: — | **Alias** chuyển trọng số giữa 2 version; hook `BeforeAllowTraffic` / `AfterAllowTraffic` |

**Các cách chuyển traffic khác**
- **Route 53 weighted records**: blue/green ở mức DNS, nhưng **bị TTL và cache DNS của client** làm chậm, không dứt khoát. ALB weighted thì tức thì.
- **Elastic Beanstalk**: *swap environment URLs* (CNAME swap) = blue/green; *Immutable*; *Traffic splitting* = canary.
- **ASG instance refresh**: rolling thay máy theo launch template mới, có `MinHealthyPercentage`, **checkpoint**, **auto rollback**, skip matching. Nhanh và gọn, nhưng không có 2 môi trường song song.
- **API Gateway canary release**: % traffic sang stage canary.
- **CloudFront continuous deployment**: staging distribution + % traffic hoặc theo header.

**Nguyên tắc**
- Blue/green tốn gấp đôi tài nguyên trong lúc deploy, đổi lại **rollback tức thì**.
- **DB schema** dùng chung 2 màu, nên migration phải **tương thích ngược** (expand → deploy → contract). Đây là điểm yếu kinh điển của blue/green.
- Health check ≠ smoke test ≠ alarm: máy sống, app trả đúng phiên bản, app phục vụ đúng dưới traffic thật. Cần cả 3.
