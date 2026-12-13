# =============================================================================
# providers.tf — Cấu hình kết nối tới AWS
# -----------------------------------------------------------------------------
# Credential KHÔNG ghi ở đây. Terraform lấy credential theo chuỗi mặc định của
# AWS SDK:
#   - Trên máy bạn:      export AWS_PROFILE=shipfast-dev  (SSO)
#   - Trên GitHub Actions: biến môi trường do OIDC cấp
# Nhờ vậy cùng một code chạy được ở cả hai nơi.
# =============================================================================

provider "aws" {
  region = var.region

  # CHỐT AN TOÀN: nếu credential hiện tại thuộc account khác (ví dụ quên
  # export AWS_PROFILE và đang dùng mgmt/prod), Terraform dừng ngay với lỗi
  # "AWS account ID not allowed" trước khi tạo/sửa bất cứ thứ gì.
  allowed_account_ids = [var.account_id]

  # Tag gắn tự động cho MỌI tài nguyên tạo bởi provider này.
  # Dùng để lọc chi phí trong Cost Explorer và biết tài nguyên do đâu tạo ra.
  default_tags {
    tags = {
      Project   = "shipfast"
      Env       = "dev"
      ManagedBy = "terraform"
      Stack     = "bootstrap"
    }
  }
}
