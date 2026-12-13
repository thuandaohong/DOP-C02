# =============================================================================
# alarms.tf — Alarm ứng dụng (gộp bằng composite) + alarm hạ tầng (gửi thẳng)
# -----------------------------------------------------------------------------
#   ỨNG DỤNG — KHÔNG gửi riêng (alarm_actions rỗng):
#     latency p90 ┐
#     ELB 5xx     ├─► COMPOSITE "user-facing" ──► SNS (1 sự cố = 1 email)
#     app errors  │
#     blue/green 5xx (A5) ┘
#   HẠ TẦNG — gửi thẳng SNS (mỗi loại xử lý khác nhau):
#     RDS CPU, RDS free storage, RAM từng ASG
#
# Vì sao gộp? Một sự cố thường làm NHIỀU alarm kêu cùng lúc (5xx tăng thì latency
# cũng tăng) → 5 email cho 1 sự cố = "alarm fatigue", người trực bắt đầu lờ email.
# =============================================================================

locals {
  alb_dims = { LoadBalancer = var.alb_arn_suffix }
}

# ======================= ỨNG DỤNG =======================

resource "aws_cloudwatch_metric_alarm" "latency_p90" {
  alarm_name        = "${var.name_prefix}-latency-p90"
  alarm_description = "p90 thoi gian target tra loi > ${var.latency_p90_threshold_seconds}s (3/5 phut)"

  namespace   = "AWS/ApplicationELB"
  metric_name = "TargetResponseTime" # giây: từ lúc ALB gửi request tới lúc target trả header
  dimensions  = local.alb_dims
  # Percentile: 90% request nhanh hơn mức này. Average che mất "đuôi chậm":
  # 95 request 50ms + 5 request 10s → average 0,55s trông ổn, nhưng 5% người dùng chờ 10s.
  extended_statistic = "p90"

  period              = 60
  evaluation_periods  = 5 # xét 5 datapoint (5 phút) gần nhất...
  datapoints_to_alarm = 3 # ...3 cái vượt ngưỡng mới kêu ("M of N") → bỏ qua đỉnh nhọn thoáng qua
  threshold           = var.latency_p90_threshold_seconds
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching" # không có request = không có dữ liệu = OK
}

resource "aws_cloudwatch_metric_alarm" "elb_5xx" {
  alarm_name        = "${var.name_prefix}-elb-5xx"
  alarm_description = "ALB tu sinh 5xx: 502 (target dong ket noi), 503 (khong co target healthy), 504 (timeout)"

  namespace   = "AWS/ApplicationELB"
  metric_name = "HTTPCode_ELB_5XX_Count" # khác HTTPCode_Target_5XX_Count (do app trả)
  dimensions  = local.alb_dims
  statistic   = "Sum"

  period              = 300
  evaluation_periods  = 1
  threshold           = 5
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
}

resource "aws_cloudwatch_metric_alarm" "app_errors" {
  alarm_name        = "${var.name_prefix}-app-errors"
  alarm_description = "Log app ghi request co status >= 500 (metric filter tren log group app)"

  namespace   = var.app_error_metric.namespace
  metric_name = var.app_error_metric.name
  statistic   = "Sum"

  period              = 300
  evaluation_periods  = 1
  threshold           = 5
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
}

# Composite alarm: trạng thái tính từ BIỂU THỨC trên các alarm khác (theo TÊN).
# Toán tử: ALARM(), OK(), INSUFFICIENT_DATA(), AND, OR, NOT, ngoặc.
resource "aws_cloudwatch_composite_alarm" "user_facing" {
  alarm_name        = "${var.name_prefix}-user-facing"
  alarm_description = "Nguoi dung dang bi loi hoac cham. Mo dashboard ${var.name_prefix}, xem README muc runbook"

  # Kết quả dạng: ALARM("a") OR ALARM("b") OR ...
  alarm_rule = join(" OR ", [for n in concat(
    [
      aws_cloudwatch_metric_alarm.latency_p90.alarm_name,
      aws_cloudwatch_metric_alarm.elb_5xx.alarm_name,
      aws_cloudwatch_metric_alarm.app_errors.alarm_name,
    ],
    # Alarm 5xx từng màu của A5 (phần tử [0] = 5xx, [1] = unhealthy).
    # Chúng vẫn không gửi email riêng — là tín hiệu cho script deploy;
    # composite báo cho bạn biết khi deploy gặp lỗi/rollback.
    [for color, names in var.deploy_alarm_names : names[0]],
  ) : "ALARM(\"${n}\")"])

  alarm_actions = [var.alarm_topic_arn]
  ok_actions    = [var.alarm_topic_arn] # báo cả khi hết sự cố
}

# ======================= HẠ TẦNG =======================

resource "aws_cloudwatch_metric_alarm" "rds_cpu" {
  alarm_name        = "${var.name_prefix}-rds-cpu"
  alarm_description = "RDS CPU trung binh > 80% trong 15 phut"

  namespace   = "AWS/RDS"
  metric_name = "CPUUtilization"
  dimensions  = { DBInstanceIdentifier = var.rds_identifier }
  statistic   = "Average"

  period              = 300
  evaluation_periods  = 3 # 3 × 5 phút liên tiếp: tải cao KÉO DÀI, không phải 1 query nặng
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"

  alarm_actions = [var.alarm_topic_arn]
  ok_actions    = [var.alarm_topic_arn]
}

resource "aws_cloudwatch_metric_alarm" "rds_free_storage" {
  alarm_name        = "${var.name_prefix}-rds-free-storage"
  alarm_description = "RDS con < 2 GiB trong. Storage autoscaling (toi da 50 GB) se noi, nhung can biet"

  namespace   = "AWS/RDS"
  metric_name = "FreeStorageSpace" # đơn vị byte
  dimensions  = { DBInstanceIdentifier = var.rds_identifier }
  statistic   = "Minimum" # thời điểm ít chỗ trống nhất trong period

  period              = 300
  evaluation_periods  = 1
  threshold           = 2 * 1024 * 1024 * 1024 # 2 GiB
  comparison_operator = "LessThanThreshold"

  alarm_actions = [var.alarm_topic_arn]
  ok_actions    = [var.alarm_topic_arn]
}

# RAM theo ASG — metric từ CloudWatch Agent (namespace CWAgent).
# Dimension chỉ có AutoScalingGroupName nhờ aggregation_dimensions trong config agent
# (bản gộp mọi máy của ASG) → alarm không phụ thuộc instance ID (máy thay liên tục).
resource "aws_cloudwatch_metric_alarm" "memory" {
  for_each = var.asg_names

  alarm_name        = "${var.name_prefix}-${each.key}-memory"
  alarm_description = "RAM trung binh ASG ${each.value} > ${var.memory_threshold_percent}% trong 10 phut"

  namespace   = "CWAgent"
  metric_name = "mem_used_percent"
  dimensions  = { AutoScalingGroupName = each.value }
  statistic   = "Average"

  period              = 300
  evaluation_periods  = 2
  threshold           = var.memory_threshold_percent
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching" # màu đang 0 máy → không có dữ liệu → OK

  alarm_actions = [var.alarm_topic_arn]
  ok_actions    = [var.alarm_topic_arn]
}
