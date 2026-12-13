# =============================================================================
# flow_logs.tf — VPC Flow Logs → CloudWatch Logs
# -----------------------------------------------------------------------------
# Flow Logs ghi METADATA của mọi kết nối IP (không ghi nội dung gói tin):
#   version account eni src dst srcport dstport proto packets bytes start end ACCEPT|REJECT
# Dùng để: điều tra bảo mật (IP lạ quét port), debug "sao không kết nối được"
# (thấy REJECT → do SG/NACL chặn).
# Muốn xem NỘI DUNG gói tin thì dùng Traffic Mirroring, không phải Flow Logs.
#
# Mọi tài nguyên ở đây dùng `count = var.enable_flow_logs ? 1 : 0`:
#   count dùng để BẬT/TẮT một tài nguyên; truy cập bằng [0].
# =============================================================================

resource "aws_cloudwatch_log_group" "flow_logs" {
  count = var.enable_flow_logs ? 1 : 0

  name = "/vpc/${var.name_prefix}/flow-logs"
  # CloudWatch mặc định giữ log MÃI MÃI → luôn đặt retention.
  retention_in_days = var.flow_logs_retention_days
}

# -----------------------------------------------------------------------------
# IAM role cho SERVICE vpc-flow-logs ghi vào CloudWatch Logs.
# Trust policy: chỉ service vpc-flow-logs.amazonaws.com được assume.
# (Khác OIDC ở A1: principal ở đây là "Service", không phải "Federated".)
# -----------------------------------------------------------------------------
data "aws_iam_policy_document" "flow_logs_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "flow_logs" {
  count = var.enable_flow_logs ? 1 : 0

  name               = "${var.name_prefix}-vpc-flow-logs"
  assume_role_policy = data.aws_iam_policy_document.flow_logs_trust.json
}

# Least privilege: chỉ được ghi vào ĐÚNG log group này.
data "aws_iam_policy_document" "flow_logs_write" {
  count = var.enable_flow_logs ? 1 : 0

  statement {
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogStreams",
    ]
    # ":*" = mọi log stream bên trong log group
    resources = ["${aws_cloudwatch_log_group.flow_logs[0].arn}:*"]
  }
}

resource "aws_iam_role_policy" "flow_logs" {
  count = var.enable_flow_logs ? 1 : 0

  name   = "write-flow-logs"
  role   = aws_iam_role.flow_logs[0].id
  policy = data.aws_iam_policy_document.flow_logs_write[0].json
}

resource "aws_flow_log" "this" {
  count = var.enable_flow_logs ? 1 : 0

  vpc_id       = aws_vpc.this.id # ghi cho toàn VPC (có thể chọn từng subnet/ENI)
  traffic_type = "ALL"           # ACCEPT + REJECT. Chỉ "REJECT" thì rẻ hơn.

  log_destination_type = "cloud-watch-logs" # khác: "s3", "kinesis-data-firehose"
  log_destination      = aws_cloudwatch_log_group.flow_logs[0].arn
  iam_role_arn         = aws_iam_role.flow_logs[0].arn

  # Gom log mỗi 60 giây (mặc định 600) → thấy kết quả nhanh hơn khi debug.
  max_aggregation_interval = 60

  tags = { Name = "${var.name_prefix}-flow-logs" }
}
