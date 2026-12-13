# =============================================================================
# variables.tf — Đầu vào module ASG
# -----------------------------------------------------------------------------
# Module "trung lập màu": màu (blue/green) là một input. envs/dev gọi module
# này 2 lần bằng for_each → 2 launch template + 2 ASG độc lập.
# =============================================================================

variable "name_prefix" {
  type = string
}

variable "color" {
  description = "blue hoặc green"
  type        = string

  validation {
    condition     = contains(["blue", "green"], var.color)
    error_message = "color phải là blue hoặc green."
  }
}

variable "subnet_ids" {
  description = "Subnet tầng app (private) — EC2 rải đều các AZ"
  type        = list(string)
}

variable "security_group_id" {
  description = "app-sg (A2): chỉ nhận app_port từ alb-sg"
  type        = string
}

variable "instance_profile_name" {
  description = "Instance profile chứa role của EC2 (tạo ở envs/dev/iam_instance.tf)"
  type        = string
}

variable "target_group_arn" {
  description = "TG cùng màu — ASG tự đăng ký EC2 mới vào, gỡ EC2 bị xoá ra"
  type        = string
}

variable "instance_type" {
  type    = string
  default = "t4g.micro" # Graviton arm64 — khớp image build trên Mac M-series
}

variable "min_size" {
  type    = number
  default = 0 # 0 để màu "nghỉ" (green) có thể không có máy nào
}

variable "max_size" {
  type    = number
  default = 4
}

variable "desired_capacity" {
  description = "Chỉ dùng LÚC TẠO; sau đó workflow deploy (A5) điều khiển (xem ignore_changes)"
  type        = number
  default     = 0
}

variable "health_check_grace_period" {
  description = "Giây ASG chờ trước khi tin health check ELB. Phải > thời gian user data chạy xong"
  type        = number
  default     = 180
}

# Gom mọi giá trị user data cần vào 1 object → chữ ký module gọn,
# và thêm biến mới cho script không phải sửa nhiều chỗ.
variable "user_data_vars" {
  description = "Biến cho user_data.sh.tftpl"
  type = object({
    region          = string
    app_port        = number
    image_tag_param = string # tên SSM parameter giữ tag image của MÀU NÀY
    ecr_repo_url    = string
    db_host         = string
    db_name         = string
    db_secret_arn   = string
    log_group       = string
    # A6: tên SSM parameter chứa config CloudWatch Agent (AmazonCloudWatch-...)
    cw_agent_config_param = string
  })
}
