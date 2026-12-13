# =============================================================================
# outputs.tf — Giá trị in ra sau apply (xem lại bằng `terraform output`)
# -----------------------------------------------------------------------------
# Hai ARN role sẽ được dán vào workflow GitHub Actions ở A4.
# =============================================================================

output "state_bucket" {
  description = "Bucket lưu state — dùng trong khối backend \"s3\" của mọi stack"
  value       = aws_s3_bucket.state.bucket
}

output "github_oidc_provider_arn" {
  description = "ARN của OIDC provider GitHub"
  value       = aws_iam_openid_connect_provider.github.arn
}

output "gha_plan_role_arn" {
  description = "Role cho terraform plan trên pull request"
  value       = aws_iam_role.gha_plan.arn
}

output "gha_apply_role_arn" {
  description = "Role cho terraform apply / deploy trong environment dev"
  value       = aws_iam_role.gha_apply.arn
}

# ---------- A3 ----------

output "ecr_repository_url" {
  description = "URL repo ECR, dạng <account>.dkr.ecr.<region>.amazonaws.com/shipfast"
  value       = aws_ecr_repository.app.repository_url
}

# ---------- A4 ----------

output "gha_ecr_push_role_arn" {
  description = "Role cho job CI push image (nhánh main) — dán vào repo variable AWS_ECR_PUSH_ROLE_ARN"
  value       = aws_iam_role.gha_ecr_push.arn
}

# ---------- A6 ----------

output "alerts_topic_arn" {
  description = "SNS topic nhận cảnh báo — envs/dev tìm theo tên shipfast-alerts"
  value       = aws_sns_topic.alerts.arn
}
