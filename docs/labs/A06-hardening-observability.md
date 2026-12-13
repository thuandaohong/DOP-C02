# A6 — Hardening + Observability + Teardown: từ "chạy được" thành "vận hành được"

> **Mục tiêu:**
> - Có sự cố thì **email tới bạn**: alarm ứng dụng gộp bằng **composite alarm**, alarm hạ tầng gửi thẳng, sự kiện ASG đi qua **EventBridge**.
> - **Dashboard** một màn hình: nhìn thấy traffic chuyển blue → green lúc deploy.
> - EC2 gửi **RAM, đĩa** qua **CloudWatch Agent**. Log app tạo ra **metric lỗi** qua **metric filter**.
> - Hardening: tag chuẩn, RDS backup 7 ngày + deletion protection, **WAF** (bật/tắt bằng biến).
> - Tắt dọn **một nút bấm** (`destroy.yml` / `teardown.sh`) có kiểm tra sót tài nguyên. README runbook. Bảng tổng kết sang Phase 1.
>
> **Account:** `shipfast-dev` · **Region:** `us-east-1` · **Thời gian:** ~3h
> **Điều kiện:** A1–A5 xong (pipeline A4 chạy, deploy A5 chạy).
> **Chi phí thêm:** SNS/EventBridge/dashboard (3 dashboard đầu miễn phí): ~$0. Custom metric CWAgent: vài cent. **WAF khi bật: ~$0,011/h** ($5 web ACL + $1 × 3 rule mỗi tháng, tính theo giờ). Budget: 2 budget đầu miễn phí.

---

## Phần 0. Hiểu trước khi gõ (30 phút)

### 0.1 Ba câu hỏi của observability

| Câu hỏi | Công cụ ở A6 | Ví dụ |
|---|---|---|
| **Có chuyện gì không?** (phát hiện) | Alarm → SNS → email; EventBridge rule | "p90 latency > 1s trong 3/5 phút" |
| **Chuyện gì, ở đâu?** (khoanh vùng) | Dashboard, metric theo từng màu / ASG / RDS | 5xx chỉ ở green → lỗi do bản mới |
| **Vì sao?** (điều tra) | Logs Insights, ALB access log (A3), WAF log | Request nào lỗi, stack trace, IP nào bị chặn |

### 0.2 Kiến trúc cảnh báo

```
                       ┌──────────────── bootstrap (sống lâu) ─────────────────┐
                       │  SNS topic "shipfast-alerts" ──► email (xác nhận 1 lần)│
                       │  Budget dev $20/tháng ──────────┘                      │
                       └────────────────────▲──────────────────────────────────┘
                                            │ publish
 envs/dev ─────────────────────────────────┼─────────────────────────────────────
  ỨNG DỤNG (gộp, chống spam):              │
    latency p90 ─┐                          │
    ELB 5xx ─────┤                          │
    app errors ──┼─► COMPOSITE "user-facing" ┤
    blue 5xx ────┤   (OR)                    │
    green 5xx ───┘                          │
  HẠ TẦNG (gửi thẳng):                      │
    RDS CPU, RDS storage, RAM blue/green ───┤
  SỰ KIỆN:                                  │
    EventBridge: ASG launch/terminate lỗi ──┘
```

- **Alarm ứng dụng** không gửi email riêng lẻ. Một sự cố thường làm **nhiều alarm kêu cùng lúc** (5xx tăng thì latency cũng tăng), nếu mỗi alarm một email thì bạn nhận 5 email cho 1 sự cố (**alarm fatigue**). **Composite alarm** gộp lại bằng biểu thức `ALARM(a) OR ALARM(b) …`: chỉ 1 email.
- **Alarm 5xx từng màu (A5)** vẫn giữ `alarm_actions = []`: chúng là tín hiệu cho script deploy. Composite chỉ "nghe" chúng để báo bạn khi có rollback.
- **Alarm hạ tầng** gửi thẳng, vì mỗi alarm cần một cách xử lý khác nhau.

### 0.3 SNS và budget đặt ở `bootstrap`, vì sao?

- Đăng ký email với SNS phải **bấm link xác nhận** trong email. Nếu topic nằm ở `envs/dev` (destroy mỗi tối) thì mỗi buổi phải xác nhận lại.
- Budget theo dõi chi phí **cả tháng**, kể cả lúc `envs/dev` đã tắt.
- Cùng nguyên tắc với ECR (A3): **tách stack theo vòng đời**.

### 0.4 Email không được vào repo public

Email là thông tin cá nhân. Repo public: ai cũng đọc được code, comment plan, log Actions.
- `variable "alert_email"` đánh dấu `sensitive = true`, nên plan in ra `(sensitive value)`.
- Giá trị nằm trong `terraform/bootstrap/local.auto.tfvars` **được gitignore**. Terraform tự nạp file `*.auto.tfvars`.
- `bootstrap` chỉ apply từ laptop, CI không cần email.

### 0.5 Vì sao cần CloudWatch Agent?

EC2 **mặc định** gửi CPU, network, disk I/O, status check. **Không có RAM và % đĩa đã dùng**, vì đó là số liệu **bên trong hệ điều hành**, hypervisor không nhìn thấy.
➜ Cài **CloudWatch Agent** trên máy, đọc cấu hình từ **SSM Parameter** (Terraform quản lý), gửi vào namespace `CWAgent`.

> **Đề thi hỏi rất nhiều:** "Cần theo dõi memory của EC2" → **CloudWatch agent**. Policy `CloudWatchAgentServerPolicy`. Cấu hình lưu ở **SSM Parameter Store**, phân phối hàng loạt bằng **SSM Run Command** (`AmazonCloudWatch-ManageAgent`) hoặc State Manager.

**Thay đổi user data áp dụng thế nào?** Launch template ra version mới, nhưng **máy đang chạy không đổi**. Máy mới (deploy A5 tiếp theo) mới có agent. Nghĩa là **thay đổi hạ tầng của EC2 cũng được "deploy" qua blue/green**, giống như image mới.

### 0.6 Metric filter: biến log thành metric

Log JSON của app có dòng access log: `{"msg":"request","status":500,…}`. **Metric filter** đếm những dòng khớp mẫu `{ $.msg = "request" && $.status >= 500 }` thành metric `ShipFast/AppErrors`, rồi đặt alarm trên metric đó.

Khác `HTTPCode_Target_5XX_Count` của ALB: metric filter đếm từ **góc nhìn của app**. Khi đổi điều kiện (ví dụ `level = "ERROR"`, hoặc `duration_ms > 2000`) thì có metric mới **không cần sửa code**.

### 0.7 Alarm: các tham số đề thi hay hỏi

| Tham số | Ý nghĩa | Ví dụ ở A6 |
|---|---|---|
| `period` | Độ dài 1 datapoint | 60s (latency), 300s (RDS) |
| `evaluation_periods` (N) | Xét N datapoint gần nhất | 5 |
| `datapoints_to_alarm` (M) | Cần M trong N vượt ngưỡng ("**M of N**") | 3/5: bỏ qua đỉnh nhọn thoáng qua |
| `statistic` / `extended_statistic` | Sum, Average, Maximum / **p90, p99** | Latency dùng **p90**: trung bình che mất người dùng chậm |
| `treat_missing_data` | Thiếu dữ liệu thì coi là gì | `notBreaching` cho metric chỉ có khi có lỗi |

### 0.8 Hardening: những gì đã có và những gì A6 thêm

| Hạng mục | Đã có (A1–A5) | A6 thêm |
|---|---|---|
| Tag | Project, Env, ManagedBy, Repo | **Owner, CostCenter**; tag lan xuống **EC2 do ASG tạo** |
| RDS | Mã hoá, private, mật khẩu ở Secrets Manager | **Backup 7 ngày** (PITR), **deletion protection** (biến), export log Postgres, copy tag sang snapshot |
| ALB | `drop_invalid_header_fields`, access log | **WAF**: managed rules + rate limit (biến `enable_waf`) |
| TLS | Chưa có HTTPS (không có domain) | Giải thích + code mẫu (Phần 7) |
| Teardown | Destroy bằng tay | `teardown.sh` + `destroy.yml`, tự xử lý deletion protection, **kiểm tra sót** |

---

## Phần 1. Cấu trúc file

```
terraform/
├── bootstrap/
│   ├── notifications.tf       # MỚI: SNS topic + policy + email + budget
│   ├── variables.tf           # + alert_email (sensitive), monthly_budget_usd
│   ├── outputs.tf             # + alerts_topic_arn
│   └── local.auto.tfvars      # MỚI, GITIGNORE: alert_email = "..."
├── modules/
│   ├── monitoring/            # MỚI
│   │   ├── versions.tf  variables.tf  outputs.tf
│   │   ├── alarms.tf          # latency, ELB 5xx, app errors, RDS, RAM, composite
│   │   ├── events.tf          # EventBridge: ASG launch/terminate lỗi → SNS
│   │   └── dashboard.tf
│   ├── asg/                   # user data + CloudWatch Agent; tag mặc định xuống EC2
│   └── rds/                   # backup, deletion protection, log export
└── envs/dev/
    ├── providers.tf           # + Owner, CostCenter
    ├── monitoring.tf          # MỚI: config agent (SSM), metric filter, gọi module
    ├── waf.tf                 # MỚI: count = enable_waf ? 1 : 0
    ├── iam_instance.tf        # + CloudWatchAgentServerPolicy
    ├── app.tf                 # truyền biến mới cho rds/asg
    ├── variables.tf  outputs.tf
scripts/teardown.sh            # MỚI
.github/workflows/destroy.yml  # MỚI
README.md                      # + runbook
.gitignore                     # + local.auto.tfvars
```

---

## Phần 2. Bootstrap: SNS + budget

### 2.1 `.gitignore`: thêm
```gitignore
# Giá trị cá nhân (email...) cho Terraform — không commit (repo public)
local.auto.tfvars
```

### 2.2 `bootstrap/variables.tf`: thêm
```hcl
variable "alert_email" {
  description = "Email nhận cảnh báo. Đặt trong local.auto.tfvars (gitignore), KHÔNG commit"
  type        = string
  sensitive   = true # plan/apply in "(sensitive value)"

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.alert_email))
    error_message = "alert_email không đúng định dạng email."
  }
}

variable "monthly_budget_usd" {
  description = "Ngân sách tháng cho account dev"
  type        = number
  default     = 20
}
```

### 2.3 `bootstrap/local.auto.tfvars` (không commit)
```hcl
alert_email = "ban+shipfast-alerts@gmail.com"
```

### 2.4 `bootstrap/notifications.tf`
```hcl
resource "aws_sns_topic" "alerts" {
  name = "shipfast-alerts"
  # KHÔNG bật mã hoá bằng key aws/sns: key AWS-managed không cấp quyền được cho
  # CloudWatch/EventBridge/Budgets → alarm publish thất bại "âm thầm".
  # Production: SSE bằng CMK (KMS) có key policy cho các service đó.
}

data "aws_iam_policy_document" "alerts_topic" {
  # Chủ account quản lý topic như bình thường (thay cho policy mặc định)
  statement {
    sid       = "AccountOwner"
    actions   = ["SNS:*"]
    resources = [aws_sns_topic.alerts.arn]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${var.account_id}:root"]
    }
  }

  # Các DỊCH VỤ được publish — chỉ khi hành động xuất phát từ account này
  statement {
    sid       = "AwsServicesPublish"
    actions   = ["SNS:Publish"]
    resources = [aws_sns_topic.alerts.arn]
    principals {
      type = "Service"
      identifiers = [
        "cloudwatch.amazonaws.com", # alarm
        "events.amazonaws.com",     # EventBridge rule
        "budgets.amazonaws.com",    # budget
      ]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount" # chống "confused deputy"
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
  # Trạng thái "PendingConfirmation" cho tới khi bấm link trong email.
}

resource "aws_budgets_budget" "monthly" {
  name         = "shipfast-dev-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # Thực tế đã tiêu > 80%
  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 80
    threshold_type            = "PERCENTAGE"
    notification_type         = "ACTUAL"
    subscriber_sns_topic_arns = [aws_sns_topic.alerts.arn]
  }

  # DỰ BÁO cuối tháng sẽ vượt 100% → cảnh báo sớm
  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 100
    threshold_type            = "PERCENTAGE"
    notification_type         = "FORECASTED"
    subscriber_sns_topic_arns = [aws_sns_topic.alerts.arn]
  }

  depends_on = [aws_sns_topic_policy.alerts] # budgets kiểm tra quyền publish lúc tạo
}
```

### 2.5 `bootstrap/outputs.tf`: thêm
```hcl
output "alerts_topic_arn" {
  description = "SNS topic nhận cảnh báo — envs/dev tìm theo tên shipfast-alerts"
  value       = aws_sns_topic.alerts.arn
}
```

### 2.6 Apply + xác nhận email
```bash
cd terraform/bootstrap
terraform plan    # 4 to add: topic, topic policy, subscription, budget
terraform apply
```
Mở hộp thư → email **"AWS Notification - Subscription Confirmation"** → **Confirm subscription**.
```bash
aws sns list-subscriptions-by-topic --topic-arn $(terraform output -raw alerts_topic_arn) \
  --query 'Subscriptions[].SubscriptionArn' --output text   # không còn "PendingConfirmation"
```

---

## Phần 3. Module `monitoring`

### 3.1 `modules/monitoring/variables.tf`
```hcl
variable "name_prefix" { type = string }
variable "region" { type = string }

variable "alarm_topic_arn" {
  description = "SNS topic nhận cảnh báo (từ bootstrap)"
  type        = string
}

variable "alb_arn_suffix" { type = string }

variable "target_group_arn_suffixes" {
  description = "{ blue = \"targetgroup/...\", green = \"...\" }"
  type        = map(string)
}

variable "deploy_alarm_names" {
  description = "Alarm 5xx/unhealthy từng màu (module alb) — gộp vào composite"
  type        = map(list(string))
}

variable "asg_names" {
  description = "{ blue = \"shipfast-dev-blue\", green = \"...\" }"
  type        = map(string)
}

variable "rds_identifier" { type = string }
variable "app_log_group_name" { type = string }

variable "app_error_metric" {
  description = "Metric do metric filter tạo: { namespace, name }"
  type        = object({ namespace = string, name = string })
}

variable "latency_p90_threshold_seconds" {
  type    = number
  default = 1
}

variable "memory_threshold_percent" {
  type    = number
  default = 85
}
```

### 3.2 `modules/monitoring/alarms.tf`
```hcl
locals {
  alb_dims = { LoadBalancer = var.alb_arn_suffix }
}

# ======================= ỨNG DỤNG (không gửi riêng — gộp ở composite) ======================

resource "aws_cloudwatch_metric_alarm" "latency_p90" {
  alarm_name        = "${var.name_prefix}-latency-p90"
  alarm_description = "p90 thoi gian target tra loi > ${var.latency_p90_threshold_seconds}s"

  namespace          = "AWS/ApplicationELB"
  metric_name        = "TargetResponseTime" # giây, đo từ lúc ALB gửi tới lúc target trả header
  dimensions         = local.alb_dims
  extended_statistic = "p90" # 90% request nhanh hơn mức này. Average che mất đuôi chậm

  period              = 60
  evaluation_periods  = 5 # xét 5 phút gần nhất...
  datapoints_to_alarm = 3 # ...3 phút vượt ngưỡng mới kêu (M of N): bỏ qua đỉnh nhọn
  threshold           = var.latency_p90_threshold_seconds
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
}

resource "aws_cloudwatch_metric_alarm" "elb_5xx" {
  alarm_name        = "${var.name_prefix}-elb-5xx"
  alarm_description = "ALB tu tra 5xx (502/503/504): khong co target healthy, target treo..."

  namespace   = "AWS/ApplicationELB"
  metric_name = "HTTPCode_ELB_5XX_Count"
  dimensions  = local.alb_dims
  statistic   = "Sum"

  period              = 300
  evaluation_periods  = 1
  threshold           = 5
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
}

resource "aws_cloudwatch_metric_alarm" "app_errors" {
  alarm_name        = "${var.name_prefix}-app-errors"
  alarm_description = "Log app ghi request status >= 500 (metric filter)"

  namespace   = var.app_error_metric.namespace
  metric_name = var.app_error_metric.name
  statistic   = "Sum"

  period              = 300
  evaluation_periods  = 1
  threshold           = 5
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
}

# Composite: 1 sự cố = 1 email. Biểu thức tham chiếu alarm theo TÊN.
resource "aws_cloudwatch_composite_alarm" "user_facing" {
  alarm_name        = "${var.name_prefix}-user-facing"
  alarm_description = "Nguoi dung dang bi anh huong (loi hoac cham). Xem dashboard ${var.name_prefix}"

  alarm_rule = join(" OR ", [for n in concat(
    [
      aws_cloudwatch_metric_alarm.latency_p90.alarm_name,
      aws_cloudwatch_metric_alarm.elb_5xx.alarm_name,
      aws_cloudwatch_metric_alarm.app_errors.alarm_name,
    ],
    [for color, names in var.deploy_alarm_names : names[0]], # alarm 5xx từng màu (A5)
  ) : "ALARM(\"${n}\")"])

  alarm_actions = [var.alarm_topic_arn]
  ok_actions    = [var.alarm_topic_arn] # báo cả khi hết sự cố
}

# ======================= HẠ TẦNG (gửi thẳng) =======================

resource "aws_cloudwatch_metric_alarm" "rds_cpu" {
  alarm_name        = "${var.name_prefix}-rds-cpu"
  alarm_description = "RDS CPU > 80% trong 15 phut"

  namespace   = "AWS/RDS"
  metric_name = "CPUUtilization"
  dimensions  = { DBInstanceIdentifier = var.rds_identifier }
  statistic   = "Average"

  period              = 300
  evaluation_periods  = 3
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"

  alarm_actions = [var.alarm_topic_arn]
  ok_actions    = [var.alarm_topic_arn]
}

resource "aws_cloudwatch_metric_alarm" "rds_free_storage" {
  alarm_name        = "${var.name_prefix}-rds-free-storage"
  alarm_description = "RDS con < 2 GiB trong (storage autoscaling se noi, nhung nen biet)"

  namespace   = "AWS/RDS"
  metric_name = "FreeStorageSpace" # byte
  dimensions  = { DBInstanceIdentifier = var.rds_identifier }
  statistic   = "Minimum"

  period              = 300
  evaluation_periods  = 1
  threshold           = 2 * 1024 * 1024 * 1024
  comparison_operator = "LessThanThreshold"

  alarm_actions = [var.alarm_topic_arn]
  ok_actions    = [var.alarm_topic_arn]
}

# RAM theo từng ASG — metric từ CloudWatch Agent (namespace CWAgent),
# gộp theo dimension AutoScalingGroupName (aggregation_dimensions trong config agent)
resource "aws_cloudwatch_metric_alarm" "memory" {
  for_each = var.asg_names

  alarm_name        = "${var.name_prefix}-${each.key}-memory"
  alarm_description = "RAM trung binh ASG ${each.value} > ${var.memory_threshold_percent}%"

  namespace   = "CWAgent"
  metric_name = "mem_used_percent"
  dimensions  = { AutoScalingGroupName = each.value }
  statistic   = "Average"

  period              = 300
  evaluation_periods  = 2
  threshold           = var.memory_threshold_percent
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching" # màu đang 0 máy → không có dữ liệu

  alarm_actions = [var.alarm_topic_arn]
  ok_actions    = [var.alarm_topic_arn]
}
```

### 3.3 `modules/monitoring/events.tf`
```hcl
# EventBridge: phản ứng với SỰ KIỆN (không phải metric).
# ASG không tạo/xoá được máy (hết capacity, AMI lỗi, sai quyền instance profile...)
resource "aws_cloudwatch_event_rule" "asg_failures" {
  name        = "${var.name_prefix}-asg-failures"
  description = "ASG launch/terminate that bai"

  event_pattern = jsonencode({
    source      = ["aws.autoscaling"]
    detail-type = ["EC2 Instance Launch Unsuccessful", "EC2 Instance Terminate Unsuccessful"]
    detail = {
      AutoScalingGroupName = [{ prefix = "${var.name_prefix}-" }] # content filtering
    }
  })
}

resource "aws_cloudwatch_event_target" "asg_failures_sns" {
  rule = aws_cloudwatch_event_rule.asg_failures.name
  arn  = var.alarm_topic_arn

  # Input transformer: rút gọn event JSON dài thành 1 câu dễ đọc trong email
  input_transformer {
    input_paths = {
      asg    = "$.detail.AutoScalingGroupName"
      type   = "$.detail-type"
      reason = "$.detail.StatusMessage"
    }
    input_template = "\"[${var.name_prefix}] <type> trong ASG <asg>: <reason>\""
  }
}
```

### 3.4 `modules/monitoring/dashboard.tf`
```hcl
locals {
  tg  = var.target_group_arn_suffixes
  lb  = var.alb_arn_suffix
  elb = "AWS/ApplicationELB"

  # Dòng metric cho từng màu: [namespace, metric, dim, value, dim, value, {options}]
  per_color = { for c, tg in local.tg : c => ["TargetGroup", tg, "LoadBalancer", local.lb] }
  colors    = { blue = "#1f77b4", green = "#2ca02c" }
}

resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = var.name_prefix

  dashboard_body = jsonencode({
    widgets = [
      {
        type = "text", x = 0, y = 0, width = 24, height = 2
        properties = {
          markdown = "# ${var.name_prefix}\nDeploy: `scripts/bluegreen.sh status` · Rollback: workflow **rollback** · Runbook: README.md"
        }
      },
      {
        type = "metric", x = 0, y = 2, width = 12, height = 6
        properties = {
          title   = "Request theo màu (thấy traffic chuyển lúc deploy)"
          region  = var.region
          stacked = true
          view    = "timeSeries"
          metrics = [for c, d in local.per_color :
            concat([local.elb, "RequestCount"], d, [{ stat = "Sum", period = 60, label = c, color = local.colors[c] }])]
        }
      },
      {
        type = "metric", x = 12, y = 2, width = 12, height = 6
        properties = {
          title  = "5xx: app từng màu + ALB"
          region = var.region
          view   = "timeSeries"
          metrics = concat(
            [for c, d in local.per_color :
            concat([local.elb, "HTTPCode_Target_5XX_Count"], d, [{ stat = "Sum", period = 60, label = "${c} target 5xx", color = local.colors[c] }])],
            [[local.elb, "HTTPCode_ELB_5XX_Count", "LoadBalancer", local.lb, { stat = "Sum", period = 60, label = "ALB 5xx", color = "#d62728" }]]
          )
        }
      },
      {
        type = "metric", x = 0, y = 8, width = 8, height = 6
        properties = {
          title  = "Latency (giây)"
          region = var.region
          metrics = [for s in ["p50", "p90", "p99"] :
          [local.elb, "TargetResponseTime", "LoadBalancer", local.lb, { stat = s, period = 60, label = s }]]
          annotations = { horizontal = [{ value = var.latency_p90_threshold_seconds, label = "ngưỡng p90" }] }
        }
      },
      {
        type = "metric", x = 8, y = 8, width = 8, height = 6
        properties = {
          title  = "Target healthy theo màu"
          region = var.region
          metrics = [for c, d in local.per_color :
          concat([local.elb, "HealthyHostCount"], d, [{ stat = "Minimum", period = 60, label = c, color = local.colors[c] }])]
        }
      },
      {
        type = "metric", x = 16, y = 8, width = 8, height = 6
        properties = {
          title  = "RAM theo ASG (CloudWatch Agent)"
          region = var.region
          metrics = [for c, asg in var.asg_names :
          ["CWAgent", "mem_used_percent", "AutoScalingGroupName", asg, { stat = "Average", label = c, color = local.colors[c] }]]
          yAxis = { left = { min = 0, max = 100 } }
        }
      },
      {
        type = "metric", x = 0, y = 14, width = 12, height = 6
        properties = {
          title  = "RDS"
          region = var.region
          metrics = [
            ["AWS/RDS", "CPUUtilization", "DBInstanceIdentifier", var.rds_identifier, { label = "CPU %" }],
            ["AWS/RDS", "DatabaseConnections", "DBInstanceIdentifier", var.rds_identifier, { label = "Connections", yAxis = "right" }],
          ]
        }
      },
      {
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
```

### 3.5 `modules/monitoring/outputs.tf`
```hcl
output "dashboard_url" {
  value = "https://${var.region}.console.aws.amazon.com/cloudwatch/home?region=${var.region}#dashboards/dashboard/${aws_cloudwatch_dashboard.main.dashboard_name}"
}

output "composite_alarm_name" {
  value = aws_cloudwatch_composite_alarm.user_facing.alarm_name
}
```
`versions.tf` giống các module khác.

---

## Phần 4. Sửa các module có sẵn

### 4.1 `modules/asg`: CloudWatch Agent + tag mặc định xuống EC2

**`variables.tf`**: thêm field vào `user_data_vars`:
```hcl
    cw_agent_config_param = string # tên SSM parameter chứa config agent
```

**`user_data.sh.tftpl`**: thêm sau `systemctl enable --now docker`:
```bash
# --- CloudWatch Agent: RAM + % đĩa (EC2 mặc định KHÔNG có 2 metric này) -------
dnf install -y amazon-cloudwatch-agent
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -a fetch-config -m ec2 -s -c "ssm:${cw_agent_config_param}"
```

**`main.tf`**: tag mặc định của provider **không** tự lan xuống EC2/EBS do ASG tạo, nên phải đọc ra và ghép vào:
```hcl
# Đọc default_tags của provider (Project, Env, Owner, CostCenter...)
data "aws_default_tags" "this" {}

locals {
  instance_tags = merge(data.aws_default_tags.this.tags, { Name = local.name, Color = var.color })
}
# rồi trong 2 khối tag_specifications: tags = local.instance_tags
```

### 4.2 `modules/rds`
**`variables.tf`**: thêm
```hcl
variable "skip_final_snapshot" {
  description = "false = khi xoá DB, RDS chụp snapshot cuối (production). Lab: true"
  type        = bool
  default     = true
}
```
**`main.tf`**: sửa/thêm trong `aws_db_instance`:
```hcl
  skip_final_snapshot       = var.skip_final_snapshot
  final_snapshot_identifier = var.skip_final_snapshot ? null : "${var.name_prefix}-postgres-final"
  copy_tags_to_snapshot     = true # snapshot mang tag → tính chi phí theo project được

  # Log Postgres (lỗi, query chậm) → CloudWatch Logs /aws/rds/instance/<id>/postgresql
  enabled_cloudwatch_logs_exports = ["postgresql"]
```
Backup 7 ngày và deletion protection đã có biến (`backup_retention_days`, `deletion_protection`). `envs/dev` sẽ truyền giá trị mới.

> Backup > 0 thì có **PITR** (point-in-time restore): khôi phục về **bất kỳ giây nào** trong N ngày, tạo ra **DB instance mới** (không ghi đè DB cũ). Backup storage miễn phí tới đúng dung lượng DB.

---

## Phần 5. `envs/dev`

### 5.1 `variables.tf`: thêm
```hcl
# ---------- A6 ----------
variable "owner" {
  description = "Người chịu trách nhiệm (tag Owner)"
  type        = string
  default     = "thuandaohong"
}

variable "cost_center" {
  type    = string
  default = "devops-study"
}

variable "db_backup_retention_days" {
  type    = number
  default = 7
}

variable "db_deletion_protection" {
  description = "true = không xoá được DB (teardown.sh tự tắt trước khi destroy)"
  type        = bool
  default     = true
}

variable "enable_waf" {
  description = "Bật WAF cho ALB (~$0,011/giờ)"
  type        = bool
  default     = false
}

variable "waf_rate_limit" {
  description = "Số request tối đa / 5 phút / IP trước khi bị chặn"
  type        = number
  default     = 1000 # đủ cao để traffic giả của bluegreen.sh (~600/5') không bị chặn
}
```

### 5.2 `providers.tf`: `default_tags` thêm
```hcl
      Owner      = var.owner
      CostCenter = var.cost_center
```
> Muốn **lọc chi phí theo tag** trong Cost Explorer: account **management** → Billing → **Cost allocation tags** → tick `Project`, `Env`, `Owner`, `CostCenter` → **Activate**. Mất tới 24h để có hiệu lực, chỉ tính từ lúc activate trở đi.

### 5.3 `iam_instance.tf`: thêm
```hcl
# CloudWatch Agent: PutMetricData, ghi log, đọc SSM parameter tên "AmazonCloudWatch-*"
resource "aws_iam_role_policy_attachment" "cw_agent" {
  role       = aws_iam_role.app_instance.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}
```
Thêm `aws_iam_role_policy_attachment.cw_agent` vào `depends_on` của `module "asg"`.

### 5.4 `monitoring.tf`
```hcl
# SNS topic sống ở bootstrap → tìm theo tên
data "aws_sns_topic" "alerts" {
  name = "shipfast-alerts"
}

# Config CloudWatch Agent. Tên BẮT BUỘC bắt đầu "AmazonCloudWatch-" để
# CloudWatchAgentServerPolicy cho phép đọc.
resource "aws_ssm_parameter" "cw_agent_config" {
  name = "AmazonCloudWatch-${local.name_prefix}"
  type = "String"
  value = jsonencode({
    agent = { metrics_collection_interval = 60 }
    metrics = {
      namespace = "CWAgent"
      # "$${...}" = chuỗi literal "${...}" (escape Terraform). Agent tự thay bằng giá trị thật.
      append_dimensions = {
        AutoScalingGroupName = "$${aws:AutoScalingGroupName}"
        InstanceId           = "$${aws:InstanceId}"
      }
      # Ngoài metric theo từng máy, gửi thêm bản GỘP theo ASG → alarm/dashboard theo ASG
      aggregation_dimensions = [["AutoScalingGroupName"]]
      metrics_collected = {
        mem  = { measurement = ["mem_used_percent"] }
        disk = { measurement = ["used_percent"], resources = ["/"] }
      }
    }
  })
}

# Metric filter: dòng access log có status >= 500 → +1 vào ShipFast/AppErrors
resource "aws_cloudwatch_log_metric_filter" "app_errors" {
  name           = "${local.name_prefix}-app-5xx"
  log_group_name = aws_cloudwatch_log_group.app.name
  pattern        = "{ ($.msg = \"request\") && ($.status >= 500) }"

  metric_transformation {
    namespace     = "ShipFast"
    name          = "AppErrors"
    value         = "1"
    default_value = "0" # phút không có lỗi vẫn ghi 0 → đồ thị liền mạch
  }
}

module "monitoring" {
  source = "../../modules/monitoring"

  name_prefix               = local.name_prefix
  region                    = var.region
  alarm_topic_arn           = data.aws_sns_topic.alerts.arn
  alb_arn_suffix            = module.alb.alb_arn_suffix
  target_group_arn_suffixes = module.alb.target_group_arn_suffixes
  deploy_alarm_names        = module.alb.alarm_names
  asg_names                 = { for c, m in module.asg : c => m.asg_name }
  rds_identifier            = module.rds.identifier
  app_log_group_name        = aws_cloudwatch_log_group.app.name
  app_error_metric = {
    namespace = aws_cloudwatch_log_metric_filter.app_errors.metric_transformation[0].namespace
    name      = aws_cloudwatch_log_metric_filter.app_errors.metric_transformation[0].name
  }
}
```

### 5.5 `app.tf`: sửa
```hcl
module "rds" {
  # ... như cũ, thêm:
  backup_retention_days = var.db_backup_retention_days
  deletion_protection   = var.db_deletion_protection
}

module "asg" {
  # ... user_data_vars thêm:
    cw_agent_config_param = aws_ssm_parameter.cw_agent_config.name
}
```

### 5.6 `waf.tf`
```hcl
# count = 0 → không tạo gì. Bật: terraform apply -var enable_waf=true
resource "aws_wafv2_web_acl" "alb" {
  count = var.enable_waf ? 1 : 0

  name  = "${local.name_prefix}-alb"
  scope = "REGIONAL" # ALB/API Gateway/AppSync. CloudFront: "CLOUDFRONT" (chỉ ở us-east-1)

  default_action {
    allow {} # không khớp rule chặn nào → cho qua
  }

  # Rule 1: bộ luật chung của AWS (OWASP top 10: XSS, path traversal, body quá lớn...)
  rule {
    name     = "aws-common"
    priority = 10
    override_action {
      none {} # giữ nguyên hành động của rule group (block). count {} = chỉ đếm, thử nghiệm
    }
    statement {
      managed_rule_group_statement {
        vendor_name = "AWS"
        name        = "AWSManagedRulesCommonRuleSet"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "aws-common"
      sampled_requests_enabled   = true
    }
  }

  # Rule 2: SQL injection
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

  # Rule 3: giới hạn tốc độ theo IP (chống brute force / scraping / DoS lớp 7 đơn giản)
  rule {
    name     = "rate-limit-ip"
    priority = 30
    action {
      block {}
    }
    statement {
      rate_based_statement {
        limit              = var.waf_rate_limit # trong cửa sổ 5 phút
        aggregate_key_type = "IP"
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

resource "aws_wafv2_web_acl_association" "alb" {
  count        = var.enable_waf ? 1 : 0
  resource_arn = module.alb.alb_arn
  web_acl_arn  = aws_wafv2_web_acl.alb[0].arn
}

# Log WAF: tên log group BẮT BUỘC bắt đầu "aws-waf-logs-"
resource "aws_cloudwatch_log_group" "waf" {
  count             = var.enable_waf ? 1 : 0
  name              = "aws-waf-logs-${local.name_prefix}"
  retention_in_days = 7
}

resource "aws_wafv2_web_acl_logging_configuration" "alb" {
  count                   = var.enable_waf ? 1 : 0
  resource_arn            = aws_wafv2_web_acl.alb[0].arn
  log_destination_configs = [aws_cloudwatch_log_group.waf[0].arn]
}
```

### 5.7 `outputs.tf`: thêm
```hcl
output "dashboard_url" {
  value = module.monitoring.dashboard_url
}
```

---

## Phần 6. Teardown một nút bấm

### 6.1 `scripts/teardown.sh`
```bash
#!/usr/bin/env bash
# Tắt toàn bộ envs/dev an toàn + kiểm tra tài nguyên tốn tiền còn sót.
#   scripts/teardown.sh          # hỏi xác nhận
#   scripts/teardown.sh --yes    # CI (destroy.yml) — đã xác nhận ở input workflow
set -euo pipefail

PREFIX="${PREFIX:-shipfast-dev}"
cd "$(dirname "$0")/../terraform/envs/dev"

if [ "${1:-}" != "--yes" ]; then
  read -r -p "Gõ 'destroy-dev' để xoá toàn bộ $PREFIX: " answer
  [ "$answer" = "destroy-dev" ] || { echo "Huỷ."; exit 1; }
fi

terraform init -input=false

# 1. Deletion protection chặn cả `terraform destroy` → phải TẮT bằng một lần apply trước.
#    (destroy không "cập nhật rồi xoá"; nó chỉ xoá theo state hiện tại.)
dp=$(aws rds describe-db-instances --db-instance-identifier "$PREFIX-postgres" \
      --query 'DBInstances[0].DeletionProtection' --output text 2>/dev/null || echo "None")
if [ "$dp" = "True" ]; then
  echo "▶ Tắt deletion protection của RDS..."
  terraform apply -input=false -auto-approve \
    -var db_deletion_protection=false -target=module.rds.aws_db_instance.this
fi

# 2. Destroy
echo "▶ terraform destroy..."
terraform destroy -input=false -auto-approve -var db_deletion_protection=false

# 3. Kiểm tra sót — đúng các thứ TỐN TIỀN THEO GIỜ
leftover=0
check() { # check <tên> <danh sách id>
  if [ -n "$2" ] && [ "$2" != "None" ]; then
    echo "⚠️  Còn $1: $2"; leftover=1
  else
    echo "✅ Không còn $1"
  fi
}
check "ALB" "$(aws elbv2 describe-load-balancers \
  --query "LoadBalancers[?starts_with(LoadBalancerName, '$PREFIX')].LoadBalancerName" --output text)"
check "NAT gateway" "$(aws ec2 describe-nat-gateways \
  --filter Name=tag:Project,Values=shipfast Name=state,Values=pending,available \
  --query 'NatGateways[].NatGatewayId' --output text)"
check "RDS" "$(aws rds describe-db-instances \
  --query "DBInstances[?starts_with(DBInstanceIdentifier, '$PREFIX')].DBInstanceIdentifier" --output text)"
check "EC2" "$(aws ec2 describe-instances \
  --filters Name=tag:Project,Values=shipfast Name=instance-state-name,Values=pending,running,stopping,stopped \
  --query 'Reservations[].Instances[].InstanceId' --output text)"
check "Elastic IP" "$(aws ec2 describe-addresses --filters Name=tag:Project,Values=shipfast \
  --query 'Addresses[].AllocationId' --output text)"
check "WAF web ACL" "$(aws wafv2 list-web-acls --scope REGIONAL \
  --query "WebACLs[?starts_with(Name, '$PREFIX')].Name" --output text)"

[ "$leftover" -eq 0 ] && echo "🎉 Sạch. Còn lại (miễn phí/rẻ): bootstrap — state, ECR, SNS, budget." 
exit "$leftover"
```

### 6.2 `.github/workflows/destroy.yml`
```yaml
name: destroy

on:
  workflow_dispatch:
    inputs:
      confirm:
        description: "Gõ destroy-dev để xác nhận"
        required: true
        type: string

permissions:
  contents: read

# CÙNG group với terraform.yml: destroy không được chạy song song với apply
concurrency:
  group: terraform-dev
  cancel-in-progress: false

jobs:
  destroy:
    if: inputs.confirm == 'destroy-dev' # gõ sai → job bị skip
    runs-on: ubuntu-24.04
    environment: dev # vẫn phải duyệt
    timeout-minutes: 45
    permissions:
      contents: read
      id-token: write
    steps:
      - uses: actions/checkout@v4
      - uses: hashicorp/setup-terraform@v3
        with:
          terraform_version: "1.17.x"
          terraform_wrapper: false
      - uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: ${{ vars.AWS_APPLY_ROLE_ARN }}
          aws-region: ${{ vars.AWS_REGION }}
      - run: scripts/teardown.sh --yes
```

> **Ý tưởng mở rộng:** chạy `destroy.yml` theo `schedule:` (ví dụ 0h mỗi đêm) như lưới an toàn khi quên destroy. Nhưng environment `dev` có required reviewer, nên lịch chạy sẽ **đứng chờ duyệt**. Phải dùng environment riêng không reviewer, và thêm `sub` đó vào trust policy. Để dành làm bài tập.

---

## Phần 7. HTTPS + TLS (đọc hiểu, làm khi có domain)

```hcl
# Chứng chỉ miễn phí, tự gia hạn — xác thực bằng bản ghi DNS trong Route 53
resource "aws_acm_certificate" "app" {
  domain_name       = "api.example.com"
  validation_method = "DNS"
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  certificate_arn   = aws_acm_certificate.app.arn
  # Chỉ TLS 1.2 + 1.3, cipher mạnh (Security Hub ELB.17)
  ssl_policy = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  default_action { /* forward có trọng số như listener :80 */ }
}

# :80 chỉ còn redirect sang :443
resource "aws_lb_listener" "http" {
  # ...
  default_action {
    type = "redirect"
    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}
```
Khi đó, script A5 đổi trọng số trên listener **:443**.
- **ACM**: chứng chỉ cho ALB/CloudFront phải là ACM. Chứng chỉ cho CloudFront phải ở **us-east-1**. ACM **không export** được private key của chứng chỉ public.

---

## Phần 8. README: runbook

Thêm vào `README.md` (gốc repo) một mục **Vận hành (dev)**, viết cho người **chưa từng thấy hệ thống**:

```markdown
## Vận hành môi trường dev

### Kiến trúc
<sơ đồ ALB → TG blue/green → ASG → RDS; NAT; SSM; CloudWatch — copy từ docs/labs/A03>

### Dựng / tắt
| Việc | Cách |
|---|---|
| Dựng | Merge PR đổi `terraform/**` → duyệt job `apply`; hoặc `terraform apply` ở `terraform/envs/dev` |
| Tắt | Actions → **destroy** → gõ `destroy-dev` → duyệt; hoặc `scripts/teardown.sh` |

### Deploy
- Tự động: merge PR đổi `app/**` → `ci` push image → `deploy` (duyệt) → blue/green 10→50→100%.
- Tay: Actions → **deploy** → `image_tag` = SHA 7 ký tự có trong ECR.
- Xem trạng thái: `AWS_PROFILE=shipfast-dev scripts/bluegreen.sh status`

### Rollback
| Tình huống | Làm |
|---|---|
| Trong 15' sau deploy | Actions → **rollback** (tức thì, đổi trọng số) |
| Sau 15' (màu cũ đã tắt) | Actions → **deploy** với tag cũ (`aws ssm get-parameter --name /shipfast/dev/<màu cũ>/image_tag`) |

### Khi nhận email cảnh báo
| Alarm | Ý nghĩa | Làm gì trước |
|---|---|---|
| `shipfast-dev-user-facing` | Người dùng bị lỗi/chậm | Dashboard: lỗi ở màu nào? Vừa deploy → rollback. Logs Insights: request lỗi |
| `…-rds-cpu` | DB quá tải | RDS → Performance Insights / log Postgres; xem query chậm |
| `…-rds-free-storage` | Sắp đầy đĩa DB | Autoscaling storage tới 50 GB có chạy không; tìm bảng phình |
| `…-<màu>-memory` | RAM EC2 > 85% | SSM vào máy: `docker stats`; rò bộ nhớ → deploy bản sửa |
| `ASG … Unsuccessful` | ASG không tạo được máy | Tab Activity của ASG: thiếu quyền, AMI, capacity |

### Link
- Dashboard: `terraform output dashboard_url`
- Log app: CloudWatch Logs `/shipfast/dev/app`
```

---

## Phần 9. Chạy + thí nghiệm (75 phút)

### 9.1 Áp dụng
1. Bootstrap (laptop): Phần 2.6, **xác nhận email**.
2. Nhánh `feat/a6-hardening` → PR → đọc plan (+ khoảng 15 tài nguyên, **~ in-place** launch template, RDS) → merge → duyệt `apply`.
3. Chạy một **deploy** (A5) để máy mới có CloudWatch Agent.
4. `terraform output -raw dashboard_url` → mở dashboard.

### 9.2 Thí nghiệm
| # | Làm | Kỳ vọng |
|---|---|---|
| 1 | `aws cloudwatch set-alarm-state --alarm-name shipfast-dev-elb-5xx --state-value ALARM --state-reason "test"` | Composite → ALARM → **1 email**. Vài phút sau alarm con tự về OK (lần đánh giá tiếp theo) → email OK |
| 2 | Deploy (A5) và nhìn widget "Request theo màu" | Thấy cột green lớn dần: 10% → 50% → 100% |
| 3 | `aws logs test-metric-filter --filter-pattern '{ ($.msg = "request") && ($.status >= 500) }' --log-event-messages '{"msg":"request","status":503}' '{"msg":"request","status":200}'` | Chỉ dòng 503 khớp. Thử pattern **không cần deploy** |
| 4 | Metric RAM: CloudWatch → Metrics → **CWAgent** → AutoScalingGroupName | Có `mem_used_percent` cho ASG đang chạy |
| 5 | Ép RAM (SSM Run Command):<br>`aws ssm send-command --document-name AWS-RunShellScript --targets Key=tag:Color,Values=green --parameters 'commands=["python3 -c \"a=bytearray(750*1024*1024); import time; time.sleep(900)\" &"]'` | Sau ~10 phút: `…-green-memory` ALARM → email |
| 6 | `terraform apply -var enable_waf=true`, rồi:<br>`curl -s -o /dev/null -w '%{http_code}\n' -G --data-urlencode 'q=<script>alert(1)</script>' $URL/items`<br>`curl -s -o /dev/null -w '%{http_code}\n' -G --data-urlencode "q=1' OR '1'='1" $URL/items` | **403** cả hai (XSS / SQLi bị chặn) |
| 7 | Rate limit: `seq 1500 \| xargs -P 30 -I{} curl -s -o /dev/null -w '%{http_code}\n' $URL/health \| sort \| uniq -c` | Sau ~1000 request: xuất hiện **403** (WAF cần ~30s để phát hiện) |
| 8 | Xem log WAF: Logs Insights trên `aws-waf-logs-shipfast-dev`: `fields @timestamp, httpRequest.clientIp, terminatingRuleId, action \| filter action = "BLOCK"` | Thấy rule nào chặn, IP nào |
| 9 | `terraform apply -var enable_waf=false` | WAF bị gỡ (hết tính phí) |
| 10 | Deletion protection: `aws rds delete-db-instance --db-instance-identifier shipfast-dev-postgres --skip-final-snapshot` | **Lỗi**: `Cannot delete protected DB Instance` (chứng minh lớp bảo vệ hoạt động). Không thử bằng `terraform destroy`: nó xoá dở dang tài nguyên khác trước khi gặp lỗi ở RDS |
| 11 | PITR: `aws rds describe-db-instances --db-instance-identifier shipfast-dev-postgres --query 'DBInstances[0].LatestRestorableTime'` | Thời điểm gần nhất (thường cách hiện tại ~5 phút) có thể khôi phục |
| 12 | Actions → **destroy** → `destroy-dev` → duyệt | Script tắt deletion protection, destroy, in ✅ từng mục |

---

## Phần 10. Checklist A6

- [ ] SNS `shipfast-alerts` + email đã **Confirmed**; budget dev $20 (80% actual, 100% forecast)
- [ ] `local.auto.tfvars` **không** có trong `git status` (đã gitignore)
- [ ] Composite alarm: test bằng `set-alarm-state` → đúng 1 email
- [ ] Alarm hạ tầng: RDS CPU, RDS storage, RAM từng màu; EventBridge rule ASG
- [ ] Metric filter `ShipFast/AppErrors` (test bằng `test-metric-filter`)
- [ ] CloudWatch Agent chạy trên máy mới, có metric `CWAgent/mem_used_percent`
- [ ] Dashboard: thấy traffic chuyển màu trong 1 lần deploy
- [ ] EC2 do ASG tạo có tag `Project`, `Owner`, `CostCenter`
- [ ] RDS: backup 7 ngày, deletion protection bật, log Postgres trên CloudWatch
- [ ] WAF: chặn XSS, SQLi, rate limit; xem được log; đã **tắt** lại
- [ ] `destroy.yml` / `teardown.sh` chạy sạch, không sót tài nguyên
- [ ] README có mục runbook
- [ ] `notes/A06.md` + bảng tổng kết Phase 0a (Phần 12)

---

## Phần 11. Nhớ (cho đi làm và cho đề)

**CloudWatch metrics + alarms**
- **Memory, disk %** của EC2 cần **CloudWatch agent** (+ `CloudWatchAgentServerPolicy`, config ở **SSM Parameter Store**). Agent cũng thu **log file** trên máy và **procstat**, **StatsD/collectd**.
- **Composite alarm**: giảm nhiễu, chỉ báo khi tổ hợp điều kiện đúng; có thể **suppress** (ActionsSuppressor) trong lúc bảo trì.
- **M of N** (`datapoints_to_alarm`), **percentile** (p90/p99), **anomaly detection** (dải kỳ vọng do ML học, hợp với metric có chu kỳ ngày/tuần), **metric math** (tỉ lệ lỗi = 5xx / RequestCount × 100).
- `treat_missing_data`: `missing` (mặc định), `notBreaching`, `breaching`, `ignore`.
- Test alarm/notification: **`set-alarm-state`**.
- Alarm actions: SNS, **Auto Scaling**, **EC2 action** (stop/terminate/reboot/**recover**), **SSM OpsItem/Incident Manager**, Lambda.
- Custom metric độ phân giải cao: 1 giây (**high-resolution**), alarm 10s/30s.

**CloudWatch Logs**
- **Metric filter** (log → metric, chỉ áp dụng cho log **mới**), **subscription filter** (log → Kinesis/Firehose/Lambda/OpenSearch, real-time), **Logs Insights** (query), **export to S3** (không real-time), **Contributor Insights** (top-N), **data protection policy** (che PII).
- Cross-account: **CloudWatch cross-account observability** (OAM sink/link) hoặc subscription filter sang account trung tâm (B21).

**EventBridge**
- Phản ứng với **sự kiện** (ASG, EC2 state change, CodePipeline, GuardDuty, Health, Config...), lọc bằng **content filtering** (`prefix`, `anything-but`, `numeric`...), **input transformer**, target SNS/Lambda/SSM Automation/Step Functions. Đây là xương sống của **auto-remediation** (Domain 5).

**SNS**
- Topic policy cho service principal + `aws:SourceAccount`. **SSE bằng key `aws/sns` làm hỏng publish từ CloudWatch/EventBridge**: dùng CMK có key policy cho service.

**Chi phí**
- **Budgets** (actual/forecast; **budget actions** có thể gắn SCP/IAM policy hoặc stop EC2/RDS), **Cost allocation tags** (activate ở management account), **Cost Anomaly Detection**, **Tag policies** (Organizations, B28).
- `default_tags` của Terraform **không** lan xuống EC2/EBS do ASG tạo: dùng `tag_specifications` / `propagate_at_launch`.

**RDS**
- Automated backup + **PITR** (tạo instance mới), snapshot tay (giữ tới khi xoá), **copy snapshot cross-region/cross-account** (DR, B33), `deletion_protection`, `final_snapshot`.
- Giám sát: CloudWatch metrics (mức hypervisor), **Enhanced Monitoring** (OS, tới 1s, cần IAM role), **Performance Insights** (DB load, query nào chậm), **log exports**.

**WAF**
- Gắn được vào **ALB, API Gateway, CloudFront, AppSync, Cognito, App Runner, Verified Access**. **Không** gắn vào NLB.
- Managed rule groups (AWS, Marketplace), **rate-based rule**, **geo match**, **IP set**. `count` mode để thử trước khi `block`.
- Log tới CloudWatch Logs (`aws-waf-logs-*`), S3, Firehose. **Firewall Manager**: áp WAF/SG/Shield cho cả Organization (B28).
- DDoS: **Shield Standard** (miễn phí, L3/L4), **Shield Advanced** (trả phí, DRT, bảo vệ chi phí).

---

## Phần 12. Tổng kết Phase 0a (ghi vào `notes/A06.md`)

| Việc ở 0a | Tương đương AWS-native (đề thi) | Học ở |
|---|---|---|
| Terraform + S3 state + lock | **CloudFormation** (state do AWS giữ); change set ≈ `plan`; StackSets cho multi-account | B3–B5 |
| Module Terraform | Nested stacks / CDK constructs / **Service Catalog** product | B4–B6 |
| GitHub Actions `ci.yml` | **CodeBuild** + `buildspec.yml`, CodeArtifact cho thư viện | B8 |
| `terraform.yml`, `deploy-bluegreen.yml` | **CodePipeline** (stages, actions, artifacts) | B9 |
| Environment reviewer | **Manual approval** action (+ SNS) | B11 |
| Script blue/green + weighted listener | **CodeDeploy** blue/green (EC2 / ECS / Lambda), deployment config | B10, B13 |
| Rollback theo alarm | CodeDeploy **automatic rollback** on alarm | B25 |
| OIDC role cho GitHub | Service role, **cross-account role**, IAM Roles Anywhere | B12, B27 |
| Trivy, checkov | **Inspector** (ECR enhanced scan), **CodeGuru**, **cfn-guard**, **Config rules** | B26, B30 |
| CloudWatch alarm/composite/dashboard | CloudWatch (giữ nguyên) + **Synthetics**, **X-Ray**, **Application Signals** | B20–B22 |
| EventBridge → SNS | EventBridge → **SSM Automation** (auto-remediation), **Incident Manager** | B23–B24 |
| `teardown.sh` | **Service Catalog** termination, **AWS Nuke** (ngoài AWS), Budget actions | — |
| WAF trên ALB | WAF + **Firewall Manager** cho cả Organization | B28 |
