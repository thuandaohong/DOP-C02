# =============================================================================
# modules/vpc — VPC kiểu production: N AZ × 3 tầng subnet
# -----------------------------------------------------------------------------
# Module KHÔNG có khối `provider`: nó dùng provider của nơi gọi (envs/dev),
# nên tự thừa hưởng region, default_tags và allowed_account_ids.
#
# Input:  name_prefix, cidr, az_count, single_nat_gateway, enable_flow_logs...
# Output: vpc_id, public/app/db subnet ids, nat_public_ips...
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
