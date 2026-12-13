# =============================================================================
# outputs.tf — Giá trị module ASG trả ra
# =============================================================================

output "asg_name" {
  description = "A5: workflow deploy gọi `aws autoscaling update-auto-scaling-group` theo tên này"
  value       = aws_autoscaling_group.this.name
}

output "launch_template_id" {
  value = aws_launch_template.this.id
}

output "launch_template_latest_version" {
  value = aws_launch_template.this.latest_version
}
