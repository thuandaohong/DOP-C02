#!/usr/bin/env bash
# =============================================================================
# teardown.sh — Tắt toàn bộ envs/dev an toàn + kiểm tra tài nguyên tốn tiền còn sót (A6)
# -----------------------------------------------------------------------------
# Dùng:
#   AWS_PROFILE=shipfast-dev scripts/teardown.sh        # hỏi xác nhận
#   scripts/teardown.sh --yes                           # CI (destroy.yml) — đã xác nhận ở input
#
# Các bước:
#   1. Tắt deletion protection của RDS (nếu bật) — destroy không tự làm được
#   2. terraform destroy
#   3. Kiểm tra sót: ALB, NAT, RDS, EC2, Elastic IP, WAF (những thứ tính tiền theo giờ)
#      Còn sót → exit 1 (workflow đỏ) để bạn biết mà xử lý.
#
# KHÔNG đụng bootstrap (state, OIDC, ECR, SNS, budget) — sống lâu, gần như miễn phí.
# =============================================================================
set -euo pipefail

PREFIX="${PREFIX:-shipfast-dev}"
PROJECT_TAG="${PROJECT_TAG:-shipfast}"

for tool in aws terraform; do
  command -v "$tool" >/dev/null || {
    echo "Thiếu lệnh '$tool'" >&2
    exit 1
  }
done

cd "$(dirname "$0")/../terraform/envs/dev"

if [ "${1:-}" != "--yes" ]; then
  read -r -p "Gõ 'destroy-dev' để xoá toàn bộ $PREFIX: " answer
  if [ "$answer" != "destroy-dev" ]; then
    echo "Huỷ."
    exit 1
  fi
fi

terraform init -input=false

# --- 1. Deletion protection -----------------------------------------------------
# `terraform destroy` chỉ XOÁ theo state; nó không "cập nhật cờ rồi mới xoá".
# DB đang bật deletion_protection → API DeleteDBInstance bị từ chối → destroy lỗi.
# → Một lần apply nhắm đúng DB với cờ = false, rồi mới destroy.
dp=$(aws rds describe-db-instances --db-instance-identifier "$PREFIX-postgres" \
  --query 'DBInstances[0].DeletionProtection' --output text 2>/dev/null || echo "None")
if [ "$dp" = "True" ]; then
  echo "▶ Tắt deletion protection của RDS..."
  # -target: chỉ đụng đúng resource này (Terraform cảnh báo — chấp nhận, dùng có chủ đích)
  terraform apply -input=false -auto-approve \
    -var db_deletion_protection=false \
    -target=module.rds.aws_db_instance.this
fi

# --- 2. Destroy -------------------------------------------------------------------
echo "▶ terraform destroy (RDS mất ~5–10 phút)..."
# Truyền lại -var: nếu không, cấu hình (true) khác state (false) — vô hại với destroy,
# nhưng giữ nhất quán để không có cảnh báo khó hiểu.
terraform destroy -input=false -auto-approve -var db_deletion_protection=false

# --- 3. Kiểm tra sót ----------------------------------------------------------------
leftover=0
check() { # check <tên> <danh sách id (rỗng = sạch)>
  if [ -n "$2" ] && [ "$2" != "None" ]; then
    echo "⚠️  Còn $1: $2"
    leftover=1
  else
    echo "✅ Không còn $1"
  fi
}

check "ALB" "$(aws elbv2 describe-load-balancers \
  --query "LoadBalancers[?starts_with(LoadBalancerName, '$PREFIX')].LoadBalancerName" --output text)"
check "NAT gateway" "$(aws ec2 describe-nat-gateways \
  --filter "Name=tag:Project,Values=$PROJECT_TAG" Name=state,Values=pending,available \
  --query 'NatGateways[].NatGatewayId' --output text)"
check "RDS" "$(aws rds describe-db-instances \
  --query "DBInstances[?starts_with(DBInstanceIdentifier, '$PREFIX')].DBInstanceIdentifier" --output text)"
check "EC2" "$(aws ec2 describe-instances \
  --filters "Name=tag:Project,Values=$PROJECT_TAG" Name=instance-state-name,Values=pending,running,stopping,stopped \
  --query 'Reservations[].Instances[].InstanceId' --output text)"
check "Elastic IP" "$(aws ec2 describe-addresses --filters "Name=tag:Project,Values=$PROJECT_TAG" \
  --query 'Addresses[].AllocationId' --output text)"
check "WAF web ACL" "$(aws wafv2 list-web-acls --scope REGIONAL \
  --query "WebACLs[?starts_with(Name, '$PREFIX')].Name" --output text)"

if [ "$leftover" -eq 0 ]; then
  echo "🎉 Sạch. Còn lại (sống lâu, gần như miễn phí): bootstrap — state bucket, OIDC, ECR, SNS, budget."
fi
exit "$leftover"
