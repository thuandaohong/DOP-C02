# =============================================================================
# outputs.tf — Giá trị module monitoring trả ra
# =============================================================================

output "dashboard_url" {
  description = "Mở thẳng dashboard trên console"
  value       = "https://${var.region}.console.aws.amazon.com/cloudwatch/home?region=${var.region}#dashboards/dashboard/${aws_cloudwatch_dashboard.main.dashboard_name}"
}

output "composite_alarm_name" {
  description = "Alarm gộp phía người dùng — test: aws cloudwatch set-alarm-state trên một alarm con"
  value       = aws_cloudwatch_composite_alarm.user_facing.alarm_name
}

output "infra_alarm_names" {
  value = concat(
    [aws_cloudwatch_metric_alarm.rds_cpu.alarm_name, aws_cloudwatch_metric_alarm.rds_free_storage.alarm_name],
    [for a in aws_cloudwatch_metric_alarm.memory : a.alarm_name],
  )
}
