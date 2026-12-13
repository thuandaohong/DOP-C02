# =============================================================================
# events.tf — EventBridge: phản ứng với SỰ KIỆN (không phải metric)
# -----------------------------------------------------------------------------
# Metric trả lời "bao nhiêu" (5xx/phút). Sự kiện trả lời "chuyện gì vừa xảy ra"
# (ASG không tạo được máy). Lỗi kiểu này không hiện thành metric dễ đặt alarm.
#
# Ví dụ nguyên nhân: hết capacity t4g ở AZ, AMI lỗi, instance profile thiếu quyền,
# vượt quota vCPU. Không bắt → ASG cứ thử lại mãi, deploy A5 kẹt ở "0/2 healthy".
#
# Cùng cơ chế này là xương sống của auto-remediation (Domain 5): đổi target
# từ SNS sang Lambda / SSM Automation để TỰ SỬA thay vì chỉ báo.
# =============================================================================

resource "aws_cloudwatch_event_rule" "asg_failures" {
  name        = "${var.name_prefix}-asg-failures"
  description = "ASG launch/terminate that bai cho ${var.name_prefix}-*"

  event_pattern = jsonencode({
    source      = ["aws.autoscaling"]
    detail-type = ["EC2 Instance Launch Unsuccessful", "EC2 Instance Terminate Unsuccessful"]
    detail = {
      # Content filtering: chỉ ASG của project này (prefix match)
      AutoScalingGroupName = [{ prefix = "${var.name_prefix}-" }]
    }
  })
}

resource "aws_cloudwatch_event_target" "asg_failures_sns" {
  rule = aws_cloudwatch_event_rule.asg_failures.name
  arn  = var.alarm_topic_arn

  # Input transformer: event JSON dài ~40 dòng → 1 câu dễ đọc trong email.
  # input_paths: lấy giá trị bằng JSONPath; input_template: ghép bằng <tên>.
  input_transformer {
    input_paths = {
      asg    = "$.detail.AutoScalingGroupName"
      type   = "$.detail-type"
      reason = "$.detail.StatusMessage"
    }
    # Template là một chuỗi JSON (có dấu nháy kép bao ngoài)
    input_template = "\"[${var.name_prefix}] <type> trong ASG <asg>: <reason>\""
  }
}
