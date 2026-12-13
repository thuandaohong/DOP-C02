# =============================================================================
# variables.tf — Đầu vào của môi trường dev
# -----------------------------------------------------------------------------
# A2: mạng · A3: app (instance type, số máy, image tag) · A4–A6 thêm tiếp.
# =============================================================================

variable "region" {
  description = "Region triển khai"
  type        = string
  default     = "us-east-1"
}

variable "account_id" {
  description = "ID account shipfast-dev — chốt an toàn allowed_account_ids"
  type        = string
  default     = "021785095374"
}

variable "project" {
  description = "Tên project — tiền tố cho tên tài nguyên"
  type        = string
  default     = "shipfast"
}

variable "env" {
  description = "Tên môi trường"
  type        = string
  default     = "dev"
}

# ---------- A2: mạng ----------

variable "vpc_cidr" {
  description = "Dải IP của VPC dev"
  type        = string
  default     = "10.0.0.0/16"
}

variable "single_nat_gateway" {
  description = "Lab: true cho rẻ. Thử `terraform plan -var single_nat_gateway=false` để thấy kiến trúc NAT HA"
  type        = bool
  default     = true
}

variable "app_port" {
  description = "Cổng ShipFast lắng nghe trên EC2 (uvicorn trong container)"
  type        = number
  default     = 8000
}

# ---------- A3: app ----------

variable "instance_type" {
  description = "Loại EC2. Phải là arm64 (t4g/m7g...) vì image build arm64"
  type        = string
  default     = "t4g.micro"
}

variable "blue_desired" {
  description = "Số EC2 blue lúc TẠO ASG (sau đó A5 điều khiển)"
  type        = number
  default     = 2
}

variable "green_desired" {
  description = "Số EC2 green lúc TẠO ASG — 0: màu nghỉ"
  type        = number
  default     = 0
}

variable "initial_image_tag" {
  description = "Tag image đã push lên ECR (git SHA). Chỉ dùng lúc tạo parameter image_tag lần đầu"
  type        = string
  # Không có default → bắt buộc truyền: -var initial_image_tag=8bb3d10 hoặc terraform.tfvars

  validation {
    condition     = can(regex("^[0-9a-f]{7,40}$", var.initial_image_tag))
    error_message = "initial_image_tag phải là git SHA (7–40 ký tự hex), không dùng 'latest'."
  }
}

# ---------- A6: hardening + observability ----------

variable "owner" {
  description = "Người chịu trách nhiệm (tag Owner)"
  type        = string
  default     = "thuandaohong"
}

variable "cost_center" {
  description = "Trung tâm chi phí (tag CostCenter)"
  type        = string
  default     = "devops-study"
}

variable "db_backup_retention_days" {
  description = "Số ngày giữ automated backup (PITR). Backup storage miễn phí tới đúng dung lượng DB"
  type        = number
  default     = 7
}

variable "db_deletion_protection" {
  description = "true = không xoá được DB, kể cả bằng terraform destroy (teardown.sh tự tắt trước)"
  type        = bool
  default     = true
}

variable "enable_waf" {
  description = "Bật WAF cho ALB (~$0,011/giờ). Bật để thí nghiệm rồi tắt"
  type        = bool
  default     = false
}

variable "waf_rate_limit" {
  description = "Số request tối đa / 5 phút / IP trước khi WAF chặn"
  type        = number
  default     = 1000 # cao hơn traffic giả của bluegreen.sh (~600 / 5 phút)
}
