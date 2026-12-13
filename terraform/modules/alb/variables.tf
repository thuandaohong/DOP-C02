# =============================================================================
# variables.tf — Đầu vào module ALB
# =============================================================================

variable "name_prefix" {
  description = "Tiền tố tên, ví dụ shipfast-dev. Lưu ý: tên ALB/TG tối đa 32 ký tự"
  type        = string
}

variable "vpc_id" {
  description = "VPC chứa target group"
  type        = string
}

variable "public_subnet_ids" {
  description = "Subnet public (≥ 2 AZ — ALB bắt buộc tối thiểu 2 AZ)"
  type        = list(string)
}

variable "security_group_id" {
  description = "alb-sg (A2): vào 80/443 từ internet, ra app_port tới app-sg"
  type        = string
}

variable "app_port" {
  description = "Cổng app trên EC2 — target group gửi traffic tới cổng này"
  type        = number
  default     = 8000
}

variable "health_check_path" {
  description = "Endpoint health check. /health KHÔNG gọi DB → DB chậm không làm ALB đá hết máy"
  type        = string
  default     = "/health"
}

variable "deregistration_delay" {
  description = "Giây chờ request đang chạy xong trước khi gỡ target (connection draining)"
  type        = number
  default     = 30 # mặc định AWS 300s; lab để ngắn cho deploy nhanh
}

variable "access_logs_retention_days" {
  description = "Số ngày giữ access log trong S3"
  type        = number
  default     = 7
}

# ---------- A5: alarm cho deploy ----------

variable "alarm_5xx_threshold" {
  description = "Số response 5xx (do app trả) trong 1 phút để alarm kêu → deploy rollback"
  type        = number
  default     = 3
}

variable "alarm_actions" {
  description = "ARN nhận thông báo khi alarm đổi trạng thái (A6: SNS topic). Rỗng = chỉ đổi trạng thái"
  type        = list(string)
  default     = []
}
