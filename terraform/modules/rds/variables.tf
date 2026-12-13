# =============================================================================
# variables.tf — Đầu vào module RDS
# =============================================================================

variable "name_prefix" {
  type = string
}

variable "db_subnet_ids" {
  description = "Subnet tầng db (A2) — không có route ra internet"
  type        = list(string)
}

variable "security_group_id" {
  description = "db-sg (A2): chỉ nhận 5432 từ app-sg"
  type        = string
}

variable "db_name" {
  description = "Tên database tạo sẵn lúc khởi tạo"
  type        = string
  default     = "shipfast"
}

variable "username" {
  description = "User master. Mật khẩu KHÔNG có ở đây — RDS tự sinh (manage_master_user_password)"
  type        = string
  default     = "shipfast"
}

variable "engine_version" {
  description = "Chỉ ghi major → RDS chọn minor mới nhất, auto_minor_version_upgrade lo phần còn lại"
  type        = string
  default     = "16"
}

variable "instance_class" {
  type    = string
  default = "db.t4g.micro" # Graviton, rẻ nhất cho Postgres 16
}

variable "allocated_storage" {
  description = "Dung lượng ban đầu (GB)"
  type        = number
  default     = 20
}

variable "max_allocated_storage" {
  description = "Trần storage auto scaling (GB). > allocated_storage thì tính năng được bật"
  type        = number
  default     = 50
}

variable "multi_az" {
  description = "true = có standby đồng bộ ở AZ khác, tự failover (B15). Lab: false cho rẻ"
  type        = bool
  default     = false
}

variable "backup_retention_days" {
  description = "Số ngày giữ automated backup (0 = tắt, sẽ không làm read replica được)"
  type        = number
  default     = 1
}

variable "skip_final_snapshot" {
  description = "false = khi xoá DB, RDS chụp snapshot cuối (production). Lab: true"
  type        = bool
  default     = true
}

variable "deletion_protection" {
  description = "Production: true. Lab: false để destroy được"
  type        = bool
  default     = false
}
