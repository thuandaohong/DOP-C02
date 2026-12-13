# =============================================================================
# ecr.tf — Kho image Docker của ShipFast (A3)
# -----------------------------------------------------------------------------
# Vì sao đặt ở bootstrap mà không ở envs/dev?
#   envs/dev bị `terraform destroy` mỗi cuối buổi (cho đỡ tốn NAT/ALB/RDS).
#   Nếu ECR nằm trong đó → mỗi buổi mất hết image, phải build/push lại.
#   ECR gần như miễn phí (~$0,10/GB/tháng) → đặt ở stack SỐNG LÂU.
#   envs/dev chỉ ĐỌC repo này bằng data source `aws_ecr_repository`.
#
# Nguyên tắc: tách stack theo VÒNG ĐỜI
#   - Sống lâu : state bucket, OIDC, ECR          → bootstrap
#   - Tạo/xoá liên tục : VPC, ALB, EC2, RDS        → envs/dev
# =============================================================================

resource "aws_ecr_repository" "app" {
  name = "shipfast"

  # IMMUTABLE: tag đã tồn tại thì KHÔNG push đè được.
  # Kết hợp tag = git SHA → "a1b2c3d" ở dev và ở prod chắc chắn là CÙNG MỘT image
  # (artifact bất biến — build một lần, promote nhiều môi trường).
  # Hệ quả: không dùng tag "latest" được (push lần 2 sẽ bị từ chối) — đó là chủ ý.
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    # Basic scanning: quét CVE của gói OS mỗi lần push, miễn phí.
    # (Enhanced scanning = Amazon Inspector, quét liên tục + thư viện ngôn ngữ → B30)
    scan_on_push = true
  }

  encryption_configuration {
    # AES256 = khoá do AWS quản lý. KMS (CMK) thì kiểm soát được key policy nhưng tốn phí.
    encryption_type = "AES256"
  }
}

# Lifecycle policy: ECR tự dọn image cũ, không cần script cron.
# Rule có rulePriority NHỎ được xét TRƯỚC.
resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Xoa image khong tag sau 1 ngay" # image "mồ côi" do build lỗi giữa chừng
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = 1
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Chi giu 20 image moi nhat" # đủ để rollback về ~20 bản trước
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = 20
        }
        action = { type = "expire" }
      },
    ]
  })
}
