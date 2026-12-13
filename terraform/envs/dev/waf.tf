# =============================================================================
# waf.tf — AWS WAF cho ALB (A6), bật/tắt bằng biến
# -----------------------------------------------------------------------------
#   terraform apply -var enable_waf=true    # bật để thí nghiệm (~$0,011/giờ)
#   terraform apply -var enable_waf=false   # tắt (mặc định)
#
# count = 0 → resource không tồn tại; count = 1 → tạo 1 bản, tham chiếu bằng [0].
#
# Request vào ALB → web ACL xét rule theo priority (nhỏ trước):
#   10 aws-common     (OWASP: XSS, path traversal, body quá lớn...)   → block
#   20 aws-sqli       (SQL injection)                                  → block
#   30 rate-limit-ip  (> waf_rate_limit request / 5 phút / IP)         → block
#   không khớp rule nào → default_action allow
# Bị chặn → ALB trả 403 ngay, request KHÔNG tới EC2.
# =============================================================================

resource "aws_wafv2_web_acl" "alb" {
  count = var.enable_waf ? 1 : 0

  name        = "${local.name_prefix}-alb"
  description = "WAF cho ALB ${local.name_prefix}"
  # REGIONAL: ALB, API Gateway, AppSync, Cognito... CLOUDFRONT: chỉ tạo ở us-east-1.
  scope = "REGIONAL"

  default_action {
    allow {}
  }

  rule {
    name     = "aws-common"
    priority = 10

    # Với managed rule group dùng override_action (không phải action):
    #   none {}  = giữ nguyên hành động của từng rule trong group (thường là block)
    #   count {} = chỉ ĐẾM, không chặn → chạy thử trên traffic thật trước khi bật
    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        vendor_name = "AWS"
        name        = "AWSManagedRulesCommonRuleSet"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true # metric AWS/WAFV2 theo rule
      metric_name                = "aws-common"
      sampled_requests_enabled   = true # xem mẫu request bị chặn trên console
    }
  }

  rule {
    name     = "aws-sqli"
    priority = 20

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        vendor_name = "AWS"
        name        = "AWSManagedRulesSQLiRuleSet"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "aws-sqli"
      sampled_requests_enabled   = true
    }
  }

  # Rule tự viết → dùng action (không phải override_action)
  rule {
    name     = "rate-limit-ip"
    priority = 30

    action {
      block {}
    }

    statement {
      rate_based_statement {
        limit              = var.waf_rate_limit # số request trong cửa sổ 5 phút (mặc định)
        aggregate_key_type = "IP"               # đếm theo IP nguồn
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "rate-limit-ip"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${local.name_prefix}-alb"
    sampled_requests_enabled   = true
  }
}

# Gắn web ACL vào ALB (một tài nguyên chỉ gắn được 1 web ACL)
resource "aws_wafv2_web_acl_association" "alb" {
  count = var.enable_waf ? 1 : 0

  resource_arn = module.alb.alb_arn
  web_acl_arn  = aws_wafv2_web_acl.alb[0].arn
}

# Log WAF: tên log group BẮT BUỘC bắt đầu "aws-waf-logs-" (S3 bucket / Firehose cũng vậy)
resource "aws_cloudwatch_log_group" "waf" {
  count = var.enable_waf ? 1 : 0

  name              = "aws-waf-logs-${local.name_prefix}"
  retention_in_days = 7
}

resource "aws_wafv2_web_acl_logging_configuration" "alb" {
  count = var.enable_waf ? 1 : 0

  resource_arn            = aws_wafv2_web_acl.alb[0].arn
  log_destination_configs = [aws_cloudwatch_log_group.waf[0].arn]
}
