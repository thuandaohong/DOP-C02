# =============================================================================
# providers.tf — Kết nối AWS cho môi trường dev
# -----------------------------------------------------------------------------
# Credential: export AWS_PROFILE=shipfast-dev (máy local) hoặc OIDC (CI).
# =============================================================================

provider "aws" {
  region = var.region

  # Chặn apply nhầm vào account mgmt/prod.
  allowed_account_ids = [var.account_id]

  default_tags {
    tags = {
      Project   = var.project
      Env       = var.env
      ManagedBy = "terraform"
      Repo      = "DOP-C02"
    }
  }
}
