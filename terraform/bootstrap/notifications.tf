# =============================================================================
# notifications.tf — Kênh cảnh báo + ngân sách (A6)
# -----------------------------------------------------------------------------
# Vì sao ở bootstrap (sống lâu) mà không ở envs/dev?
#   - Đăng ký email với SNS phải bấm link xác nhận. Topic nằm ở envs/dev
#     (destroy mỗi tối) → mỗi buổi lại phải xác nhận email mới.
#   - Budget theo dõi chi phí CẢ THÁNG, kể cả lúc envs/dev đã tắt.
#
#   CloudWatch alarm ─┐
#   EventBridge rule ─┼─► SNS "shipfast-alerts" ──► email
#   Budget ───────────┘
#
# Email KHÔNG nằm trong repo: biến sensitive, giá trị ở local.auto.tfvars (gitignore).
# =============================================================================

resource "aws_sns_topic" "alerts" {
  name = "shipfast-alerts"

  # Cố ý KHÔNG mã hoá bằng key AWS-managed `alias/aws/sns`: key policy của nó
  # không cho các service (CloudWatch, EventBridge, Budgets) dùng → publish thất
  # bại mà không báo lỗi gì ở phía alarm (bẫy kinh điển, đề thi có hỏi).
  # Production: SSE bằng CMK (KMS) với key policy cho phép các service principal.
}

# Topic policy thay cho policy mặc định → phải tự khai cả quyền của chủ account
data "aws_iam_policy_document" "alerts_topic" {
  statement {
    sid = "AccountOwner"
    # Topic policy KHÔNG nhận wildcard "SNS:*" → lỗi "Policy statement action out
    # of service scope". Phải liệt kê đúng các action của policy mặc định SNS.
    actions = [
      "SNS:GetTopicAttributes",
      "SNS:SetTopicAttributes",
      "SNS:AddPermission",
      "SNS:RemovePermission",
      "SNS:DeleteTopic",
      "SNS:Subscribe",
      "SNS:ListSubscriptionsByTopic",
      "SNS:Publish",
    ]
    resources = [aws_sns_topic.alerts.arn]

    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${var.account_id}:root"] # = mọi IAM principal của account CÓ quyền IAM tương ứng
    }
  }

  statement {
    sid       = "AwsServicesPublish"
    actions   = ["SNS:Publish"]
    resources = [aws_sns_topic.alerts.arn]

    principals {
      type = "Service"
      identifiers = [
        "cloudwatch.amazonaws.com", # alarm
        "events.amazonaws.com",     # EventBridge rule
        "budgets.amazonaws.com",    # budget notification
      ]
    }

    # Chỉ khi hành động xuất phát từ CHÍNH account này — chống "confused deputy"
    # (account khác lợi dụng service AWS để publish vào topic của mình).
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [var.account_id]
    }
  }
}

resource "aws_sns_topic_policy" "alerts" {
  arn    = aws_sns_topic.alerts.arn
  policy = data.aws_iam_policy_document.alerts_topic.json
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
  # Sau apply: trạng thái "PendingConfirmation" cho tới khi bấm link
  # "Confirm subscription" trong email AWS gửi tới.
}

resource "aws_budgets_budget" "monthly" {
  name         = "shipfast-dev-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd) # API nhận chuỗi
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # Đã tiêu THỰC TẾ > 80% ngân sách
  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 80
    threshold_type            = "PERCENTAGE"
    notification_type         = "ACTUAL"
    subscriber_sns_topic_arns = [aws_sns_topic.alerts.arn]
  }

  # DỰ BÁO cuối tháng sẽ vượt 100% → cảnh báo sớm, trước khi tiền thật bị tiêu
  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 100
    threshold_type            = "PERCENTAGE"
    notification_type         = "FORECASTED"
    subscriber_sns_topic_arns = [aws_sns_topic.alerts.arn]
  }

  # Budgets kiểm tra quyền publish vào topic ngay lúc tạo
  depends_on = [aws_sns_topic_policy.alerts]
}
