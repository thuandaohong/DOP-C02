# =============================================================================
# outputs.tf — Giá trị module RDS trả ra
# =============================================================================

output "address" {
  description = "Hostname của DB (không kèm port). Multi-AZ failover vẫn giữ nguyên DNS này"
  value       = aws_db_instance.this.address
}

output "port" {
  value = aws_db_instance.this.port
}

output "db_name" {
  value = aws_db_instance.this.db_name
}

output "identifier" {
  description = "Dimension DBInstanceIdentifier cho CloudWatch alarm (A6)"
  value       = aws_db_instance.this.identifier
}

output "master_secret_arn" {
  description = "ARN secret {username, password} do RDS quản lý — EC2 đọc lúc khởi động"
  # master_user_secret là list (0 hoặc 1 phần tử) → lấy phần tử [0]
  value = aws_db_instance.this.master_user_secret[0].secret_arn
}
