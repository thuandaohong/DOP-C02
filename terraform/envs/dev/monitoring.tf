# =============================================================================
# monitoring.tf — Observability cho dev (A6)
# -----------------------------------------------------------------------------
#   - Config CloudWatch Agent (SSM Parameter) → EC2 gửi RAM, % đĩa
#   - Metric filter: log app → metric ShipFast/AppErrors
#   - module monitoring: alarm, composite alarm, EventBridge, dashboard
# SNS topic nằm ở bootstrap (sống lâu, xác nhận email 1 lần) → đọc bằng data source.
# =============================================================================

data "aws_sns_topic" "alerts" {
  name = "shipfast-alerts" # chưa apply bootstrap A6 → plan báo lỗi "not found"
}

# Config CloudWatch Agent. Tên BẮT BUỘC bắt đầu "AmazonCloudWatch-": managed policy
# CloudWatchAgentServerPolicy chỉ cho đọc parameter có tiền tố này.
# Đổi config → máy MỚI nhận ngay; máy đang chạy cần chạy lại fetch-config
# (SSM Run Command: AmazonCloudWatch-ManageAgent) hoặc được thay qua deploy A5.
resource "aws_ssm_parameter" "cw_agent_config" {
  name        = "AmazonCloudWatch-${local.name_prefix}"
  description = "Config CloudWatch Agent cho EC2 ${local.name_prefix}"
  type        = "String"

  value = jsonencode({
    agent = {
      metrics_collection_interval = 60 # giây; 1–59 = high-resolution (đắt hơn)
    }
    metrics = {
      namespace = "CWAgent"
      # "$${...}" trong Terraform = chuỗi literal "${...}" (escape nội suy).
      # Agent tự thay bằng giá trị thật của máy lúc chạy.
      append_dimensions = {
        AutoScalingGroupName = "$${aws:AutoScalingGroupName}"
        InstanceId           = "$${aws:InstanceId}"
      }
      # Ngoài metric theo từng máy, gửi thêm bản GỘP chỉ theo ASG
      # → alarm/dashboard theo ASG, không phụ thuộc instance ID (máy thay liên tục).
      aggregation_dimensions = [["AutoScalingGroupName"]]
      metrics_collected = {
        mem  = { measurement = ["mem_used_percent"] }
        disk = { measurement = ["used_percent"], resources = ["/"] } # → disk_used_percent
      }
    }
  })
}

# Metric filter: mỗi dòng access log (JSON, B1) có status >= 500 → +1.
# Cú pháp JSON pattern: { ($.field = "x") && ($.n >= 500) }
# Chỉ áp dụng cho log ĐẾN SAU khi tạo filter (không quét log cũ).
# Thử pattern không cần deploy: aws logs test-metric-filter (README / hướng dẫn A6).
resource "aws_cloudwatch_log_metric_filter" "app_errors" {
  name           = "${local.name_prefix}-app-5xx"
  log_group_name = aws_cloudwatch_log_group.app.name
  pattern        = "{ ($.msg = \"request\") && ($.status >= 500) }"

  metric_transformation {
    namespace     = "ShipFast"
    name          = "AppErrors"
    value         = "1"
    default_value = "0" # phút không có lỗi vẫn ghi 0 → đồ thị liền mạch
  }
}

module "monitoring" {
  source = "../../modules/monitoring"

  name_prefix               = local.name_prefix
  region                    = var.region
  alarm_topic_arn           = data.aws_sns_topic.alerts.arn
  alb_arn_suffix            = module.alb.alb_arn_suffix
  target_group_arn_suffixes = module.alb.target_group_arn_suffixes
  deploy_alarm_names        = module.alb.alarm_names
  asg_names                 = { for color, m in module.asg : color => m.asg_name }
  rds_identifier            = module.rds.identifier
  app_log_group_name        = aws_cloudwatch_log_group.app.name

  app_error_metric = {
    namespace = aws_cloudwatch_log_metric_filter.app_errors.metric_transformation[0].namespace
    name      = aws_cloudwatch_log_metric_filter.app_errors.metric_transformation[0].name
  }
}
