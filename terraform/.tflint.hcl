# =============================================================================
# .tflint.hcl — Cấu hình tflint cho toàn bộ thư mục terraform/
# -----------------------------------------------------------------------------
# tflint bắt những lỗi `terraform validate` bỏ qua:
#   - biến/khối data khai báo mà không dùng, thiếu type, thiếu version provider
#   - instance type / class không tồn tại (t4g.mirco), AMI sai định dạng...
# Chạy local:
#   cd terraform && tflint --init && tflint --recursive --config "$PWD/.tflint.hcl"
# =============================================================================

# Rule chung cho mọi code Terraform
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

# Rule riêng cho AWS (tải plugin từ GitHub ở bước `tflint --init`)
plugin "aws" {
  enabled = true
  version = "0.36.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
