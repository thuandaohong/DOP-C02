# =============================================================================
# main.tf — Hạ tầng môi trường dev
# -----------------------------------------------------------------------------
# A1: chỉ có một SSM parameter để kiểm tra remote state hoạt động.
# A2–A6 sẽ gọi các module (vpc, alb, asg, rds...) từ đây.
# =============================================================================

locals {
  # Tiền tố đặt tên cho mọi tài nguyên: "shipfast-dev-vpc", "shipfast-dev-alb"...
  name_prefix = "${var.project}-${var.env}"
}

# -----------------------------------------------------------------------------
# A2: Mạng — gọi module VPC tự viết.
# `source` là đường dẫn tương đối tới thư mục module. Sau khi thêm/đổi module
# phải chạy lại `terraform init`.
# Tài nguyên bên trong có địa chỉ dạng module.vpc.aws_subnet.app["us-east-1a"].
# -----------------------------------------------------------------------------
module "vpc" {
  source = "../../modules/vpc"

  name_prefix        = local.name_prefix
  cidr               = var.vpc_cidr
  az_count           = 2
  single_nat_gateway = var.single_nat_gateway
}

# -----------------------------------------------------------------------------
# Màu đang nhận traffic trong blue/green (dùng thật ở A5).
#
# Ranh giới trách nhiệm:
#   - Terraform: tạo parameter với giá trị BAN ĐẦU "blue".
#   - Workflow deploy (A5): đổi giá trị blue ↔ green sau mỗi lần deploy.
#
# ignore_changes = [value] → Terraform bỏ qua khi giá trị bị đổi từ bên ngoài,
# nên `terraform apply` sau này KHÔNG giật nó về "blue" và làm lệch traffic.
# -----------------------------------------------------------------------------
resource "aws_ssm_parameter" "active_color" {
  name        = "/${var.project}/${var.env}/active_color"
  description = "Mau dang nhan traffic (blue|green) - workflow deploy cap nhat"
  type        = "String"
  value       = "blue"

  lifecycle {
    ignore_changes = [value]
  }
}
