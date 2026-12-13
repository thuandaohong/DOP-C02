# =============================================================================
# outputs.tf — Giá trị module ALB trả ra
# =============================================================================

output "alb_arn" {
  value = aws_lb.this.arn
}

output "alb_dns_name" {
  description = "DNS public của ALB, ví dụ shipfast-dev-alb-123.us-east-1.elb.amazonaws.com"
  value       = aws_lb.this.dns_name
}

output "alb_arn_suffix" {
  description = "Phần đuôi ARN (app/shipfast-dev-alb/xxx) — dimension LoadBalancer của CloudWatch metric (A6)"
  value       = aws_lb.this.arn_suffix
}

output "listener_arn" {
  description = "A5: workflow deploy đổi trọng số blue/green trên listener này"
  value       = aws_lb_listener.http.arn
}

output "target_group_arns" {
  description = "Map màu → ARN target group: { blue = \"...\", green = \"...\" }"
  value       = { for color, tg in aws_lb_target_group.this : color => tg.arn }
}

output "target_group_arn_suffixes" {
  description = "Dimension TargetGroup cho CloudWatch alarm (A6)"
  value       = { for color, tg in aws_lb_target_group.this : color => tg.arn_suffix }
}

output "alarm_names" {
  description = "{ blue = [5xx, unhealthy], green = [...] } — scripts/bluegreen.sh theo dõi các alarm này"
  value = {
    for color in keys(aws_lb_target_group.this) : color => [
      aws_cloudwatch_metric_alarm.target_5xx[color].alarm_name,
      aws_cloudwatch_metric_alarm.unhealthy_hosts[color].alarm_name,
    ]
  }
}
