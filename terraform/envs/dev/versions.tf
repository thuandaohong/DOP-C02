# =============================================================================
# versions.tf — Ràng buộc phiên bản Terraform và provider
# -----------------------------------------------------------------------------
# Khoá phiên bản để máy bạn và GitHub Actions luôn chạy cùng một bộ công cụ.
# Phiên bản chính xác của provider được ghi vào .terraform.lock.hcl sau khi
# `terraform init` — file đó PHẢI được commit.
# =============================================================================

terraform {
  # >= 1.10 vì backend S3 cần tính năng `use_lockfile` (khoá state bằng file
  # .tflock trên S3, thay cho DynamoDB table kiểu cũ).
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # "~> 6.0" = mọi bản 6.x, nhưng KHÔNG tự nhảy lên 7.0.
      # Bản major mới có thể có thay đổi phá vỡ tương thích.
      version = "~> 6.0"
    }
  }
}
