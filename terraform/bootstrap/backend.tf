# =============================================================================
# backend.tf — State của chính bootstrap nằm trong bucket do bootstrap tạo
# -----------------------------------------------------------------------------
# Bài toán con gà – quả trứng:
#   1. Lần đầu apply bootstrap với state LOCAL (chưa có file này) → tạo bucket.
#   2. Thêm file này → `terraform init -migrate-state` → chép state lên S3.
#   3. Xoá terraform.tfstate local.
#
# Khối backend KHÔNG dùng được biến (var.*) — được đọc trước khi biến được xử lý.
# =============================================================================

terraform {
  backend "s3" {
    bucket       = "shipfast-tfstate-021785095374"
    key          = "bootstrap/terraform.tfstate" # mỗi stack một key riêng
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true # khoá bằng bootstrap/terraform.tfstate.tflock trên S3
  }
}
