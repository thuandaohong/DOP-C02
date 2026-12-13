# =============================================================================
# variables.tf — Input của module VPC
# =============================================================================

variable "name_prefix" {
  description = "Tiền tố tên tài nguyên, ví dụ shipfast-dev"
  type        = string
}

variable "cidr" {
  description = "Dải IP của VPC. Chọn kỹ từ đầu: đổi về sau = thay thế toàn bộ VPC"
  type        = string
  default     = "10.0.0.0/16"

  validation {
    condition     = can(cidrhost(var.cidr, 0)) && tonumber(split("/", var.cidr)[1]) <= 16
    error_message = "cidr phải là CIDR hợp lệ và có prefix <= /16 (để chia được các subnet /24)."
  }
}

variable "az_count" {
  description = "Số AZ sử dụng. Tối thiểu 2 để có High Availability"
  type        = number
  default     = 2

  validation {
    condition     = var.az_count >= 2 && var.az_count <= 3
    error_message = "az_count phải là 2 hoặc 3."
  }
}

variable "single_nat_gateway" {
  description = <<-EOT
    true  = 1 NAT dùng chung cho mọi AZ (rẻ, dùng cho lab — nhưng là single point of failure)
    false = mỗi AZ 1 NAT (HA, kiểu production)
  EOT
  type        = bool
  default     = true
}

variable "enable_flow_logs" {
  description = "Bật VPC Flow Logs ghi vào CloudWatch Logs"
  type        = bool
  default     = true
}

variable "flow_logs_retention_days" {
  description = "Số ngày giữ Flow Logs (CloudWatch mặc định giữ MÃI MÃI → tốn tiền)"
  type        = number
  default     = 7
}
