# =============================================================================
# modules/monitoring — Alarm, composite alarm, EventBridge, dashboard
# -----------------------------------------------------------------------------
# Không có khối provider: dùng provider của nơi gọi (envs/dev) → thừa hưởng
# region, default_tags, allowed_account_ids.
# =============================================================================

terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}
