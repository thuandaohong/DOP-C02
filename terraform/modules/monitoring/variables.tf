# =============================================================================
# variables.tf — Đầu vào module monitoring
# -----------------------------------------------------------------------------
# Module chỉ ĐỌC định danh của tài nguyên khác (arn_suffix, tên ASG, id RDS)
# để tạo alarm/dashboard — không tạo hạ tầng ứng dụng.
# =============================================================================

variable "name_prefix" {
  type = string
}

variable "region" {
  description = "Region cho widget dashboard (dashboard là global, metric thì theo region)"
  type        = string
}

variable "alarm_topic_arn" {
  description = "SNS topic nhận cảnh báo (bootstrap/notifications.tf)"
  type        = string
}

variable "alb_arn_suffix" {
  description = "Dimension LoadBalancer: app/shipfast-dev-alb/xxx"
  type        = string
}

variable "target_group_arn_suffixes" {
  description = "{ blue = \"targetgroup/...\", green = \"...\" } — dimension TargetGroup"
  type        = map(string)
}

variable "deploy_alarm_names" {
  description = "Alarm [5xx, unhealthy] từng màu (module alb, A5) — 5xx được gộp vào composite"
  type        = map(list(string))
}

variable "asg_names" {
  description = "{ blue = \"shipfast-dev-blue\", green = \"...\" }"
  type        = map(string)
}

variable "rds_identifier" {
  type = string
}

variable "app_log_group_name" {
  description = "Log group của app — cho widget Logs Insights"
  type        = string
}

variable "app_error_metric" {
  description = "Metric do metric filter tạo ra"
  type = object({
    namespace = string
    name      = string
  })
}

variable "latency_p90_threshold_seconds" {
  description = "Ngưỡng p90 TargetResponseTime (giây)"
  type        = number
  default     = 1
}

variable "memory_threshold_percent" {
  description = "Ngưỡng RAM trung bình theo ASG (%)"
  type        = number
  default     = 85
}
