# =============================================================================
# state_bucket.tf — S3 bucket lưu Terraform state cho mọi stack của account dev
# -----------------------------------------------------------------------------
# State chứa ánh xạ code ↔ tài nguyên thật VÀ có thể chứa secret dạng chữ
# thường (mật khẩu DB...). Vì vậy bucket này phải:
#   - versioning   → khôi phục được khi state hỏng / bị ghi đè
#   - mã hoá       → at-rest (SSE) và in-transit (chỉ HTTPS)
#   - chặn public  → không bao giờ lộ ra internet
#   - chống xoá    → prevent_destroy
#
# Bố cục object trong bucket (mỗi stack một key riêng → state tách biệt):
#   bootstrap/terraform.tfstate
#   envs/dev/terraform.tfstate
#   envs/dev/terraform.tfstate.tflock   (chỉ tồn tại trong lúc có người đang chạy)
# =============================================================================

locals {
  # Tên bucket S3 phải DUY NHẤT trên toàn AWS → gắn account ID vào cho chắc.
  state_bucket_name = "shipfast-tfstate-${var.account_id}"
}

resource "aws_s3_bucket" "state" {
  bucket = local.state_bucket_name

  lifecycle {
    # Nếu một plan nào đó có hành động XOÁ bucket này (destroy, đổi tên...),
    # Terraform báo lỗi và dừng. Muốn xoá thật phải sửa code bỏ dòng này trước.
    prevent_destroy = true
  }
}

# -----------------------------------------------------------------------------
# Versioning: mỗi lần Terraform ghi state là một phiên bản mới.
# State hỏng → vào S3 console khôi phục phiên bản trước.
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

# -----------------------------------------------------------------------------
# Mã hoá at-rest mặc định cho mọi object.
# AES256 = SSE-S3 (key do S3 quản lý, miễn phí). Production có thể dùng
# "aws:kms" + KMS key riêng để kiểm soát ai được giải mã (học ở B31).
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# -----------------------------------------------------------------------------
# Chặn MỌI đường public: cả ACL public lẫn bucket policy public.
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true # từ chối request đặt ACL public
  block_public_policy     = true # từ chối bucket policy cho phép public
  ignore_public_acls      = true # bỏ qua ACL public đã có (nếu có)
  restrict_public_buckets = true # chỉ principal trong account / service AWS truy cập được
}

# -----------------------------------------------------------------------------
# Tắt hoàn toàn ACL: mọi object thuộc về chủ bucket, quyền chỉ quản lý bằng
# IAM / bucket policy. Đây là best practice hiện tại của AWS.
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# -----------------------------------------------------------------------------
# Bucket policy: TỪ CHỐI mọi request không đi qua HTTPS (mã hoá in-transit).
# Mẫu "Deny + aws:SecureTransport = false" rất hay gặp trong đề thi.
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id

  # jsonencode: viết policy bằng cú pháp HCL, Terraform chuyển sang JSON
  # → không lo thiếu dấu phẩy / ngoặc như khi viết JSON tay.
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource = [
        aws_s3_bucket.state.arn,        # chính bucket (ListBucket...)
        "${aws_s3_bucket.state.arn}/*", # mọi object bên trong
      ]
      Condition = {
        Bool = { "aws:SecureTransport" = "false" }
      }
    }]
  })

  # Áp public access block xong rồi mới đặt policy, tránh lỗi tranh chấp
  # khi AWS đang xử lý cấu hình public access.
  depends_on = [aws_s3_bucket_public_access_block.state]
}

# -----------------------------------------------------------------------------
# Lifecycle: xoá các phiên bản CŨ (noncurrent) sau 90 ngày cho đỡ rác.
# Phiên bản hiện tại không bao giờ bị xoá bởi rule này.
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"

    filter {} # filter rỗng = áp cho mọi object trong bucket

    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }

  # Lifecycle trên phiên bản cũ chỉ có nghĩa khi versioning đã bật.
  depends_on = [aws_s3_bucket_versioning.state]
}
