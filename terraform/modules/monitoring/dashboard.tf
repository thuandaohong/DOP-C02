# =============================================================================
# dashboard.tf — Một màn hình cho ShipFast dev
# -----------------------------------------------------------------------------
# Lưới 24 cột. Mỗi widget: x, y (vị trí), width, height.
# Dòng metric: [namespace, metric, dimName, dimValue, ..., {tuỳ chọn}]
#
#   ┌──────────────── tiêu đề + hướng dẫn ─────────────────┐
#   │ Request theo màu (stacked)  │ 5xx: blue, green, ALB   │
#   │ Latency p50/p90/p99 │ Healthy theo màu │ RAM theo ASG  │
#   │ RDS CPU + connections       │ Logs Insights: req lỗi  │
#   └──────────────────────────────────────────────────────┘
# 3 dashboard đầu tiên mỗi account: miễn phí.
# =============================================================================

locals {
  lb  = var.alb_arn_suffix
  elb = "AWS/ApplicationELB"

  # Phần dimension cho từng màu: TargetGroup + LoadBalancer
  per_color = { for c, tg in var.target_group_arn_suffixes : c => ["TargetGroup", tg, "LoadBalancer", local.lb] }
  colors    = { blue = "#1f77b4", green = "#2ca02c" }
}

resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = var.name_prefix

  dashboard_body = jsonencode({
    widgets = [
      {
        type = "text", x = 0, y = 0, width = 24, height = 2
        properties = {
          markdown = "# ${var.name_prefix}\nTrạng thái deploy: `scripts/bluegreen.sh status` · Rollback: workflow **rollback** · Runbook: README.md"
        }
      },
      {
        # Stacked: tổng chiều cao = tổng request; phần màu = tỉ lệ traffic
        # → lúc deploy thấy green "ăn" dần blue: 10% → 50% → 100%
        type = "metric", x = 0, y = 2, width = 12, height = 6
        properties = {
          title   = "Request theo màu (thấy traffic chuyển lúc deploy)"
          region  = var.region
          view    = "timeSeries"
          stacked = true
          metrics = [for c, d in local.per_color :
            concat([local.elb, "RequestCount"], d, [{ stat = "Sum", period = 60, label = c, color = local.colors[c] }])
          ]
        }
      },
      {
        type = "metric", x = 12, y = 2, width = 12, height = 6
        properties = {
          title  = "5xx: app từng màu + ALB tự sinh"
          region = var.region
          view   = "timeSeries"
          metrics = concat(
            [for c, d in local.per_color :
              concat([local.elb, "HTTPCode_Target_5XX_Count"], d, [{ stat = "Sum", period = 60, label = "${c} target 5xx", color = local.colors[c] }])
            ],
            [[local.elb, "HTTPCode_ELB_5XX_Count", "LoadBalancer", local.lb, { stat = "Sum", period = 60, label = "ALB 5xx", color = "#d62728" }]]
          )
        }
      },
      {
        type = "metric", x = 0, y = 8, width = 8, height = 6
        properties = {
          title  = "Latency (giây)"
          region = var.region
          view   = "timeSeries"
          metrics = [for s in ["p50", "p90", "p99"] :
            [local.elb, "TargetResponseTime", "LoadBalancer", local.lb, { stat = s, period = 60, label = s }]
          ]
          annotations = { horizontal = [{ value = var.latency_p90_threshold_seconds, label = "ngưỡng alarm p90" }] }
        }
      },
      {
        type = "metric", x = 8, y = 8, width = 8, height = 6
        properties = {
          title  = "Target healthy theo màu"
          region = var.region
          view   = "timeSeries"
          metrics = [for c, d in local.per_color :
            concat([local.elb, "HealthyHostCount"], d, [{ stat = "Minimum", period = 60, label = c, color = local.colors[c] }])
          ]
        }
      },
      {
        type = "metric", x = 16, y = 8, width = 8, height = 6
        properties = {
          title  = "RAM theo ASG % (CloudWatch Agent)"
          region = var.region
          view   = "timeSeries"
          metrics = [for c, asg in var.asg_names :
            ["CWAgent", "mem_used_percent", "AutoScalingGroupName", asg, { stat = "Average", label = c, color = local.colors[c] }]
          ]
          yAxis       = { left = { min = 0, max = 100 } }
          annotations = { horizontal = [{ value = var.memory_threshold_percent, label = "ngưỡng alarm" }] }
        }
      },
      {
        type = "metric", x = 0, y = 14, width = 12, height = 6
        properties = {
          title  = "RDS"
          region = var.region
          view   = "timeSeries"
          metrics = [
            ["AWS/RDS", "CPUUtilization", "DBInstanceIdentifier", var.rds_identifier, { label = "CPU %" }],
            ["AWS/RDS", "DatabaseConnections", "DBInstanceIdentifier", var.rds_identifier, { label = "Connections", yAxis = "right" }],
          ]
        }
      },
      {
        # Widget log: chạy query Logs Insights mỗi lần mở dashboard
        type = "log", x = 12, y = 14, width = 12, height = 6
        properties = {
          title  = "Request lỗi gần nhất (Logs Insights)"
          region = var.region
          view   = "table"
          query  = "SOURCE '${var.app_log_group_name}' | fields @timestamp, method, path, status, duration_ms, @logStream | filter msg = 'request' and status >= 500 | sort @timestamp desc | limit 20"
        }
      },
    ]
  })
}
