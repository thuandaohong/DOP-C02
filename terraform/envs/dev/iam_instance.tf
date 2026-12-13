# =============================================================================
# iam_instance.tf — Quyền của EC2 chạy ShipFast (A3)
# -----------------------------------------------------------------------------
# EC2 KHÔNG có access key nào. Thay vào đó:
#   role (ai được assume: ec2.amazonaws.com)
#     └─ gói trong instance profile → gắn vào launch template
#        └─ AWS CLI/SDK/Docker trên máy hỏi IMDS → nhận credential tạm, tự gia hạn
#
# Least privilege: mỗi quyền chỉ trỏ đúng tài nguyên cần (1 secret, 1 log group,
# parameter dưới /shipfast/dev/). Không dùng "*" cho resource nếu tránh được.
# =============================================================================

# Trust policy: CHỈ dịch vụ EC2 được "đội" role này
data "aws_iam_policy_document" "ec2_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "app_instance" {
  name               = "${local.name_prefix}-app-instance"
  assume_role_policy = data.aws_iam_policy_document.ec2_trust.json
}

# --- Managed policy của AWS --------------------------------------------------

# SSM Agent (có sẵn trên AL2023) đăng ký máy với Systems Manager:
# Session Manager (thay SSH), Run Command, Patch Manager, Inventory...
resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.app_instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Chỉ KÉO image từ ECR (GetAuthorizationToken, BatchGetImage...), không push được.
# (Policy cũ AmazonEC2ContainerRegistryReadOnly cho thêm quyền liệt kê/mô tả repo.)
resource "aws_iam_role_policy_attachment" "ecr_pull" {
  role       = aws_iam_role.app_instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryPullOnly"
}

# --- Inline policy: quyền riêng của app --------------------------------------

data "aws_iam_policy_document" "app_instance" {
  # Đọc đúng 1 secret: mật khẩu DB do RDS quản lý.
  # Secret mã hoá bằng key aws/secretsmanager (AWS managed) → không cần quyền kms:Decrypt riêng.
  statement {
    sid       = "ReadDbSecret"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [module.rds.master_secret_arn]
  }

  # Đọc parameter của app: /shipfast/dev/blue/image_tag, /shipfast/dev/active_color...
  statement {
    sid       = "ReadAppParams"
    actions   = ["ssm:GetParameter", "ssm:GetParameters"]
    resources = ["arn:aws:ssm:${var.region}:${var.account_id}:parameter/${var.project}/${var.env}/*"]
  }

  # Docker driver awslogs ghi log container. Log group do Terraform tạo sẵn
  # nên KHÔNG cấp logs:CreateLogGroup (tránh app tự đẻ log group không retention).
  # ARN log group kết thúc bằng ":*"; stream nằm dưới đó.
  statement {
    sid       = "WriteAppLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.app.arn}:*"]
  }
}

resource "aws_iam_role_policy" "app_instance" {
  name   = "app-runtime"
  role   = aws_iam_role.app_instance.id
  policy = data.aws_iam_policy_document.app_instance.json
}

# EC2 không gắn role trực tiếp mà qua instance profile (cái "vỏ" chứa đúng 1 role).
# Console tạo role cho EC2 thì tự tạo instance profile cùng tên; Terraform/CLI phải tạo riêng.
resource "aws_iam_instance_profile" "app" {
  name = "${local.name_prefix}-app"
  role = aws_iam_role.app_instance.name
}

# --- A6: CloudWatch Agent ------------------------------------------------------
# cloudwatch:PutMetricData, logs:*, và ssm:GetParameter trên parameter tên
# "AmazonCloudWatch-*" (đó là lý do tên parameter config bắt buộc có tiền tố này).
resource "aws_iam_role_policy_attachment" "cw_agent" {
  role       = aws_iam_role.app_instance.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}
