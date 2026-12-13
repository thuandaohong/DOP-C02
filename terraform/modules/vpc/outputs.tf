# =============================================================================
# outputs.tf — Giá trị module trả ra cho nơi gọi (envs/dev)
# -----------------------------------------------------------------------------
# Nơi gọi đọc bằng: module.vpc.vpc_id, module.vpc.app_subnet_ids...
# Danh sách subnet trả theo thứ tự AZ (key của map được sắp xếp tăng dần).
# =============================================================================

output "vpc_id" {
  description = "ID của VPC"
  value       = aws_vpc.this.id
}

output "vpc_cidr" {
  description = "Dải IP của VPC"
  value       = aws_vpc.this.cidr_block
}

output "azs" {
  description = "Các AZ đang dùng"
  value       = local.azs
}

output "public_subnet_ids" {
  description = "Subnet public — cho ALB (A3)"
  value       = [for s in aws_subnet.public : s.id]
}

output "app_subnet_ids" {
  description = "Subnet app (private) — cho Auto Scaling Group (A3)"
  value       = [for s in aws_subnet.app : s.id]
}

output "db_subnet_ids" {
  description = "Subnet db (isolated) — cho RDS DB subnet group (A3)"
  value       = [for s in aws_subnet.db : s.id]
}

output "nat_public_ips" {
  description = "IP public mà traffic từ private subnet mang khi ra internet"
  value       = [for e in aws_eip.nat : e.public_ip]
}

output "s3_endpoint_id" {
  description = "ID của S3 gateway endpoint"
  value       = aws_vpc_endpoint.s3.id
}
