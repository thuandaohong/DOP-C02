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
      # A6: lọc chi phí theo tag (phải "Activate" ở Billing → Cost allocation tags
      # của account management, hiệu lực sau ~24h)
      Owner      = var.owner
      CostCenter = var.cost_center
    }
  }
}
