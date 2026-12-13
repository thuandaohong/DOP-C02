# =============================================================================
# backend.tf — Nơi lưu state của môi trường dev
# -----------------------------------------------------------------------------
# Dùng remote state trên S3 ngay từ đầu (bucket tạo bởi terraform/bootstrap).
#
# ⚠️ Khối backend KHÔNG dùng được biến (var.*) vì Terraform đọc backend trước
#    khi xử lý biến → mọi giá trị phải ghi cố định.
# =============================================================================

terraform {
  backend "s3" {
    bucket = "shipfast-tfstate-021785095374"

    # Mỗi stack một key riêng → state tách biệt hoàn toàn.
    # Apply dev không bao giờ đụng tới state của bootstrap.
    key = "envs/dev/terraform.tfstate"

    region  = "us-east-1"
    encrypt = true # mã hoá object state (bucket cũng đã bật SSE mặc định)

    # Khoá state bằng file envs/dev/terraform.tfstate.tflock trên S3.
    # Ai đang plan/apply thì giữ khoá, người/CI khác phải chờ.
    use_lockfile = true
  }
}
