# =============================================================================
# outputs.tf — Giá trị in ra của môi trường dev
# -----------------------------------------------------------------------------
# Xem lại bất cứ lúc nào: terraform output / terraform output -raw vpc_id
# =============================================================================

output "name_prefix" {
  description = "Tiền tố đặt tên tài nguyên"
  value       = local.name_prefix
}

output "active_color_param" {
  description = "Tên SSM parameter giữ màu blue/green đang active"
  value       = aws_ssm_parameter.active_color.name
}

# ---------- A2: mạng ----------

output "vpc_id" {
  value = module.vpc.vpc_id
}

output "azs" {
  value = module.vpc.azs
}

output "public_subnet_ids" {
  value = module.vpc.public_subnet_ids
}

output "app_subnet_ids" {
  value = module.vpc.app_subnet_ids
}

output "db_subnet_ids" {
  value = module.vpc.db_subnet_ids
}

output "nat_public_ips" {
  value = module.vpc.nat_public_ips
}

output "security_group_ids" {
  description = "SG của từng tầng — A3 gắn vào ALB / EC2 / RDS"
  value = {
    alb = aws_security_group.alb.id
    app = aws_security_group.app.id
    db  = aws_security_group.db.id
  }
}

# ---------- A3: app ----------

output "alb_url" {
  description = "Mở thử: curl $(terraform output -raw alb_url)/health"
  value       = "http://${module.alb.alb_dns_name}"
}

output "listener_arn" {
  description = "A5: đổi trọng số blue/green trên listener này"
  value       = module.alb.listener_arn
}

output "target_group_arns" {
  value = module.alb.target_group_arns
}

output "asg_names" {
  description = "{ blue = \"shipfast-dev-blue\", green = \"shipfast-dev-green\" }"
  value       = { for color, m in module.asg : color => m.asg_name }
}

output "rds_address" {
  value = module.rds.address
}

output "db_secret_arn" {
  description = "Chỉ là ARN, không phải mật khẩu — an toàn để in ra"
  value       = module.rds.master_secret_arn
}

output "app_log_group" {
  value = aws_cloudwatch_log_group.app.name
}

# ---------- A5: blue/green ----------

output "alarm_names" {
  description = "Alarm mà scripts/bluegreen.sh theo dõi khi deploy"
  value       = module.alb.alarm_names
}

# ---------- A6 ----------

output "dashboard_url" {
  description = "Dashboard CloudWatch: traffic từng màu, 5xx, latency, RAM, RDS"
  value       = module.monitoring.dashboard_url
}

output "composite_alarm_name" {
  value = module.monitoring.composite_alarm_name
}
