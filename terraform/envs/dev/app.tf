# =============================================================================
# app.tf — Ghép ứng dụng: ECR (đọc) + log group + image tag + ALB + RDS + ASG ×2
# -----------------------------------------------------------------------------
# Thứ tự Terraform tự suy ra từ tham chiếu (không cần depends_on):
#   VPC, SG ─► ALB ─┐
#   VPC, SG ─► RDS ─┼─► IAM (cần ARN secret) ─► ASG blue / green
#   log group ──────┘
# =============================================================================

# ECR do bootstrap tạo và quản lý → ở đây chỉ ĐỌC theo tên (data source).
# Nếu repo chưa tồn tại, plan báo lỗi ngay → nhắc phải apply bootstrap trước.
data "aws_ecr_repository" "app" {
  name = "shipfast"
}

# Log group tạo bằng Terraform (không để Docker tự tạo) để kiểm soát retention.
# Không đặt retention → log giữ VĨNH VIỄN và tính tiền mãi.
resource "aws_cloudwatch_log_group" "app" {
  name              = "/${var.project}/${var.env}/app"
  retention_in_days = 7
}

# Tag image của từng màu: /shipfast/dev/blue/image_tag, /shipfast/dev/green/image_tag
# User data đọc parameter này lúc boot. A5: workflow ghi tag mới rồi mới scale màu đó lên.
resource "aws_ssm_parameter" "image_tag" {
  for_each = toset(["blue", "green"])

  name  = "/${var.project}/${var.env}/${each.key}/image_tag"
  type  = "String" # không phải bí mật → String; bí mật thì SecureString hoặc Secrets Manager
  value = var.initial_image_tag

  lifecycle {
    # Chỉ dùng giá trị ban đầu; sau đó workflow deploy là "chủ" của giá trị này.
    ignore_changes = [value]
  }
}

module "alb" {
  source = "../../modules/alb"

  name_prefix       = local.name_prefix
  vpc_id            = module.vpc.vpc_id
  public_subnet_ids = module.vpc.public_subnet_ids
  security_group_id = aws_security_group.alb.id
  app_port          = var.app_port
}

module "rds" {
  source = "../../modules/rds"

  name_prefix       = local.name_prefix
  db_subnet_ids     = module.vpc.db_subnet_ids
  security_group_id = aws_security_group.db.id

  # A6: PITR 7 ngày + chống xoá nhầm (scripts/teardown.sh tự tắt trước khi destroy)
  backup_retention_days = var.db_backup_retention_days
  deletion_protection   = var.db_deletion_protection
}

# -----------------------------------------------------------------------------
# for_each trên CẢ MODULE: một khối tạo 2 bản độc lập
#   module.asg["blue"]  → launch template + ASG shipfast-dev-blue  (2 máy)
#   module.asg["green"] → launch template + ASG shipfast-dev-green (0 máy)
# each.key = màu, each.value = số máy ban đầu.
# -----------------------------------------------------------------------------
module "asg" {
  source   = "../../modules/asg"
  for_each = { blue = var.blue_desired, green = var.green_desired }

  name_prefix           = local.name_prefix
  color                 = each.key
  desired_capacity      = each.value
  subnet_ids            = module.vpc.app_subnet_ids
  security_group_id     = aws_security_group.app.id
  instance_profile_name = aws_iam_instance_profile.app.name
  target_group_arn      = module.alb.target_group_arns[each.key] # TG cùng màu
  instance_type         = var.instance_type

  user_data_vars = {
    region          = var.region
    app_port        = var.app_port
    image_tag_param = aws_ssm_parameter.image_tag[each.key].name
    ecr_repo_url    = data.aws_ecr_repository.app.repository_url
    db_host         = module.rds.address
    db_name         = module.rds.db_name
    db_secret_arn   = module.rds.master_secret_arn
    log_group       = aws_cloudwatch_log_group.app.name

    cw_agent_config_param = aws_ssm_parameter.cw_agent_config.name # A6 (monitoring.tf)
  }

  # EC2 boot mà role CHƯA có quyền (IAM lan truyền chậm vài giây) → user data lỗi.
  # Ép chờ policy gắn xong. (Tham chiếu instance profile chỉ đảm bảo profile tồn tại,
  # không đảm bảo các policy attachment đã xong.)
  depends_on = [
    aws_iam_role_policy.app_instance,
    aws_iam_role_policy_attachment.ssm_core,
    aws_iam_role_policy_attachment.ecr_pull,
    aws_iam_role_policy_attachment.cw_agent, # A6
  ]
}
