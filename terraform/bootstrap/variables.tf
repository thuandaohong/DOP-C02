# =============================================================================
# variables.tf — Đầu vào của stack bootstrap
# -----------------------------------------------------------------------------
# Có default sẵn nên chỉ cần `terraform apply`. Muốn đổi thì truyền
# -var="github_repo=..." hoặc tạo file terraform.tfvars.
# =============================================================================

variable "region" {
  description = "Region chính của lab"
  type        = string
  default     = "us-east-1"
}

variable "account_id" {
  description = "ID account shipfast-dev — dùng cho allowed_account_ids và tên bucket"
  type        = string
  default     = "021785095374"

  # Kiểm tra đầu vào: account ID AWS luôn là đúng 12 chữ số.
  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id phải gồm đúng 12 chữ số."
  }
}

variable "github_repo" {
  description = "Repo GitHub dạng owner/repo. PHÂN BIỆT HOA THƯỜNG vì nằm trong sub claim của OIDC token."
  type        = string
  default     = "thuandaohong/DOP-C02"
}

variable "github_environment" {
  description = "Tên GitHub environment được phép assume role apply"
  type        = string
  default     = "dev"
}

# ---------- A6: cảnh báo + ngân sách ----------

variable "alert_email" {
  description = "Email nhận cảnh báo. Đặt trong local.auto.tfvars (đã gitignore) — KHÔNG commit (repo public)"
  type        = string
  sensitive   = true # plan/apply in "(sensitive value)" thay vì địa chỉ thật

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.alert_email))
    error_message = "alert_email không đúng định dạng email."
  }
}

variable "monthly_budget_usd" {
  description = "Ngân sách mỗi tháng cho account dev (USD)"
  type        = number
  default     = 20
}
