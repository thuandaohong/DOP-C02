# =============================================================================
# alarms.tf — "Con mắt" của quá trình deploy blue/green (A5)
# -----------------------------------------------------------------------------
# Mỗi màu 2 alarm. Dimension LoadBalancer + TargetGroup → alarm tách riêng
# từng màu → biết lỗi do BẢN MỚI hay bản cũ. (Lý do cần 2 target group.)
#
#   shipfast-dev-<color>-5xx        app trả 5xx ≥ 3 lần / phút   → bug, mất DB...
#   shipfast-dev-<color>-unhealthy  ≥ 1 target fail health check → máy/app chết
#
# scripts/bluegreen.sh kiểm tra trạng thái các alarm này mỗi 15s lúc "ủ";
# ALARM → trả traffic về màu cũ. (CodeDeploy: "rollback when alarm thresholds are met")
#
# Độ trễ: metric ALB phân giải 1 phút + alarm đánh giá thêm ~1 phút
# → bake time phải ≥ 3 phút mới bắt kịp.
# =============================================================================

resource "aws_cloudwatch_metric_alarm" "target_5xx" {
  for_each = aws_lb_target_group.this

  alarm_name        = "${var.name_prefix}-${each.key}-5xx"
  alarm_description = "Target ${each.key} tra 5xx - workflow deploy rollback khi ALARM"

  namespace = "AWS/ApplicationELB"
  # HTTPCode_Target_5XX_Count: 5xx do APP trả về.
  # Khác HTTPCode_ELB_5XX_Count: 5xx do chính ALB sinh (502 không kết nối được target,
  # 503 không có target healthy, 504 timeout) — A6 có thể thêm alarm cho loại này.
  metric_name = "HTTPCode_Target_5XX_Count"
  dimensions = {
    LoadBalancer = aws_lb.this.arn_suffix # app/shipfast-dev-alb/abc...
    TargetGroup  = each.value.arn_suffix  # targetgroup/shipfast-dev-blue/def...
  }

  statistic           = "Sum" # tổng số lỗi trong mỗi period
  period              = 60    # giây — độ phân giải nhỏ nhất của metric ALB
  evaluation_periods  = 1     # 1 period vượt ngưỡng là kêu (nhạy, hợp với deploy)
  threshold           = var.alarm_5xx_threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"

  # Màu không có traffic → ALB không phát metric → "missing data".
  # notBreaching = coi như OK. (missing mặc định → INSUFFICIENT_DATA)
  treat_missing_data = "notBreaching"

  alarm_actions = var.alarm_actions # khi chuyển sang ALARM
  ok_actions    = var.alarm_actions # khi trở về OK
}

resource "aws_cloudwatch_metric_alarm" "unhealthy_hosts" {
  for_each = aws_lb_target_group.this

  alarm_name        = "${var.name_prefix}-${each.key}-unhealthy"
  alarm_description = "Co target ${each.key} fail health check"

  namespace   = "AWS/ApplicationELB"
  metric_name = "UnHealthyHostCount" # số target unhealthy (đo theo từng AZ, gộp lại)
  dimensions = {
    LoadBalancer = aws_lb.this.arn_suffix
    TargetGroup  = each.value.arn_suffix
  }

  statistic           = "Maximum" # chỉ cần 1 thời điểm có máy unhealthy là tính
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"

  alarm_actions = var.alarm_actions
  ok_actions    = var.alarm_actions
}
