# =============================================================================
# access_logs.tf — Bucket S3 nhận access log của ALB
# -----------------------------------------------------------------------------
# Access log = 1 dòng cho MỖI request (client IP, path, status, latency,
# target nào xử lý...). Dùng để điều tra sự cố, query bằng Athena (B21).
#
# ⚠️ Nhớ cho đề:
#   - ALB access log CHỈ hỗ trợ mã hoá SSE-S3, KHÔNG hỗ trợ SSE-KMS.
#   - Người ghi log là ELB service account của AWS trong region → bucket policy
#     phải cho principal đó quyền s3:PutObject.
# =============================================================================

data "aws_caller_identity" "current" {}

# Account ID của dịch vụ ELB tại region hiện tại (us-east-1: 127311923021).
# Data source tự tra theo region của provider, không cần hard-code.
data "aws_elb_service_account" "this" {}

resource "aws_s3_bucket" "logs" {
  # Tên bucket là duy nhất TOÀN CẦU → gắn account ID cho chắc không trùng
  bucket = "${var.name_prefix}-alb-logs-${data.aws_caller_identity.current.account_id}"

  # Lab: cho phép destroy kể cả khi bucket còn file log.
  # Production: KHÔNG bật — log là bằng chứng điều tra/audit.
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "logs" {
  bucket                  = aws_s3_bucket.logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256" # SSE-S3 — loại duy nhất ALB access log hỗ trợ
    }
  }
}

# Tự xoá log cũ → bucket không phình mãi
resource "aws_s3_bucket_lifecycle_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id

  rule {
    id     = "expire-logs"
    status = "Enabled"
    filter {} # áp cho mọi object

    expiration {
      days = var.access_logs_retention_days
    }
  }
}

# Chỉ cho ELB ghi vào ĐÚNG prefix của account mình (least privilege)
data "aws_iam_policy_document" "logs" {
  statement {
    sid       = "AllowELBWriteAccessLogs"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.logs.arn}/alb/AWSLogs/${data.aws_caller_identity.current.account_id}/*"]

    principals {
      type        = "AWS"
      identifiers = [data.aws_elb_service_account.this.arn]
    }
  }
}

resource "aws_s3_bucket_policy" "logs" {
  bucket = aws_s3_bucket.logs.id
  policy = data.aws_iam_policy_document.logs.json

  # Gắn policy trước khi public access block xong có thể bị S3 từ chối/đua nhau
  depends_on = [aws_s3_bucket_public_access_block.logs]
}
