# A3 — ALB + Auto Scaling Group + RDS + ECR: app chạy thật trên AWS

> **Mục tiêu:** ShipFast chạy trên EC2 trong private subnet, sau ALB, nối RDS Postgres, image kéo từ ECR, mật khẩu DB lấy từ Secrets Manager, log đẩy lên CloudWatch, vào máy bằng SSM (không SSH).
>
> **Account:** `shipfast-dev` · **Region:** `us-east-1` · **Thời gian:** ~2,5h (RDS tạo mất 5–10 phút)
> **Điều kiện:** đã xong A1 (state bucket) và A2 (VPC + SG).
> **Chi phí khi chạy:** ALB ~$0,023/h + 2× t4g.micro ~$0,017/h + RDS t4g.micro ~$0,016/h + NAT ~$0,045/h + IPv4 public ≈ **$0,12/giờ (~$3/ngày)**. ➜ **`terraform destroy` cuối buổi.**

---

## Phần 0. Hiểu trước khi gõ (25 phút)

### 0.1 Kiến trúc sau A3

```
                    Internet
                       │ :80
              ┌────────▼────────┐  public subnet ×2
              │       ALB        │  access logs → S3
              │ listener :80     │
              │ forward có trọng số: blue 100 / green 0
              └───┬─────────┬───┘
         TG-blue  │         │  TG-green  (health check GET /health)
     ┌────────────▼──┐  ┌───▼───────────┐  app subnet ×2 (private)
     │ ASG-blue (2)   │  │ ASG-green (0)  │
     │ EC2 t4g.micro  │  │ (để trống, A5) │
     │  └ docker: shipfast:<sha>         │
     └───────┬────────┘  └────────────────┘
             │ :5432                │ kéo image (ECR) / đọc secret / gửi log
     ┌───────▼────────┐             ▼
     │ RDS Postgres 16 │      NAT → ECR, Secrets Manager, SSM, CloudWatch Logs
     │ db subnet ×2    │      (layer image đi qua S3 gateway endpoint)
     └────────────────┘
```

### 0.2 Từng thành phần làm gì

| Thành phần | Vai trò | Điểm then chốt |
|---|---|---|
| **ECR** | Kho image Docker riêng | **Tag bất biến** (immutable): tag `abc123` đã có thì không ghi đè được. Scan on push. Lifecycle xoá image cũ |
| **ALB** (Application Load Balancer) | Nhận HTTP từ internet, chia cho các EC2 khoẻ mạnh | Nằm ở public subnet 2 AZ. Health check liên tục, EC2 nào lỗi thì ngừng gửi traffic tới nó |
| **Target Group (TG)** | Nhóm đích mà ALB gửi traffic tới | Có **2 TG: blue và green**. Listener chia traffic theo **trọng số** (A5 sẽ chuyển 0 → 100) |
| **Launch Template** | "Khuôn" tạo EC2: AMI, loại máy, role, SG, user data | Mỗi lần sửa ra một **version** mới |
| **Auto Scaling Group (ASG)** | Giữ đúng số EC2 mong muốn, EC2 chết thì tự thay | `health_check_type = ELB`: **ALB báo unhealthy thì ASG thay máy** (tự hồi phục) |
| **User data** | Script chạy **một lần** khi EC2 khởi động lần đầu | Cài Docker, lấy secret, chạy container |
| **Instance profile (IAM role cho EC2)** | Quyền của EC2: kéo ECR, đọc secret, SSM, ghi log | Không có access key nào trên máy, credential tạm do IMDS cấp |
| **RDS Postgres** | Database managed | Ở db subnet, chỉ app-sg vào được. **Mật khẩu do RDS tự sinh và cất trong Secrets Manager** |
| **CloudWatch Logs** | Log của container | Docker driver `awslogs` đẩy stdout (log JSON từ B1) lên thẳng |

### 0.3 Một request đi qua hệ thống

```
1. curl http://<alb-dns>/items
2. ALB (alb-sg cho phép :80) → chọn TG theo trọng số → chọn EC2 healthy trong TG-blue
3. EC2 :8000 (app-sg chỉ nhận từ alb-sg) → container ShipFast
4. ShipFast → RDS :5432 (db-sg chỉ nhận từ app-sg)
5. Trả kết quả ngược lại (SG stateful, không cần rule chiều về)
```

### 0.4 EC2 khởi động thế nào (user data)

```
EC2 boot (AMI Amazon Linux 2023 arm64)
 └─ user data (chạy bằng root, 1 lần):
    1. dnf install docker jq        (qua NAT; gói lấy từ S3 → đi qua S3 endpoint)
    2. Đọc tag image:  SSM Parameter /shipfast/dev/blue/image_tag  → "a1b2c3d"
    3. Đọc mật khẩu DB: Secrets Manager (secret do RDS quản lý)  → {username, password}
    4. docker login ECR → docker run shipfast:a1b2c3d
         -e DB_HOST=... -e DB_PASSWORD=...  --log-driver awslogs
 └─ ALB health check /health mỗi 15s → 2 lần OK liên tiếp → healthy → nhận traffic
```

> **Credential AWS trên EC2 đến từ đâu?** Không có access key nào. EC2 gắn **instance profile** (role). AWS CLI trên máy hỏi **IMDS** (`169.254.169.254`, dịch vụ metadata của EC2) để lấy credential tạm thời, tự gia hạn. Launch template bắt buộc **IMDSv2** (phải lấy token trước), để chặn kiểu tấn công SSRF đánh cắp credential.

### 0.5 Vì sao có 2 ASG (blue/green) ngay từ bây giờ?

A5 sẽ deploy theo kiểu blue/green. Dựng sẵn khung ở A3 để A5 chỉ còn phần **logic chuyển traffic**:
- `ASG-blue` có 2 máy, nhận 100% traffic.
- `ASG-green` có 0 máy, trọng số 0. Khi deploy: scale green lên với bản mới, rồi chuyển trọng số.

### 0.6 Hai ranh giới quan trọng giữa Terraform và CI (chuẩn bị cho A5)

| Thứ | Terraform tạo | Sau đó ai thay đổi | Cách tránh Terraform "giật về" |
|---|---|---|---|
| Trọng số listener (blue/green) | blue 100 / green 0 | Workflow deploy | `ignore_changes = [default_action]` |
| Số máy mỗi ASG | blue 2 / green 0 | Workflow deploy | `ignore_changes = [desired_capacity]` |
| Tag image của từng màu | giá trị ban đầu | Workflow deploy | `ignore_changes = [value]` |

### 0.7 Image arm64 và EC2 Graviton

- Máy Mac M-series build image **arm64**. Chọn EC2 **t4g** (chip Graviton, arm64) cho **khớp kiến trúc** và rẻ hơn ~20% so với t3.
- Image arm64 chạy trên EC2 x86 (hoặc ngược lại) sẽ báo lỗi `exec format error`.
- Ở A4, GitHub Actions (x86) phải build bằng `docker buildx --platform linux/arm64`.

### 0.8 ECR vì sao đặt ở `bootstrap` chứ không ở `envs/dev`?

`envs/dev` bị **destroy mỗi cuối buổi** (để khỏi tốn tiền NAT, ALB, RDS). Nếu ECR nằm trong đó thì mỗi buổi **mất hết image** và phải push lại. ECR gần như miễn phí (~$0,10/GB/tháng), nên đặt ở stack **sống lâu** (`bootstrap`). `envs/dev` tìm repo bằng **data source** (đọc tài nguyên có sẵn theo tên).

> Đây là một nguyên tắc tách stack theo **vòng đời**: thứ sống lâu (state, OIDC, ECR) tách khỏi thứ tạo/xoá liên tục (VPC, ALB, EC2, RDS).

---

## Phần 1. Cấu trúc file

```
terraform/
├── bootstrap/
│   └── ecr.tf                    # MỚI: repo ECR (sống lâu)
├── modules/
│   ├── alb/                      # MỚI
│   │   ├── versions.tf  variables.tf  outputs.tf
│   │   ├── main.tf               # ALB, 2 target group, listener :80 có trọng số
│   │   └── access_logs.tf        # bucket S3 nhận access log
│   ├── asg/                      # MỚI (gọi 2 lần: blue, green)
│   │   ├── versions.tf  variables.tf  outputs.tf
│   │   ├── main.tf               # launch template + ASG
│   │   └── user_data.sh.tftpl    # script khởi động EC2
│   └── rds/                      # MỚI
│       ├── versions.tf  variables.tf  outputs.tf
│       └── main.tf               # subnet group + instance Postgres
└── envs/dev/
    ├── iam_instance.tf           # MỚI: role + instance profile cho EC2
    ├── app.tf                    # MỚI: log group, tham số image tag, gọi alb/asg/rds
    ├── variables.tf              # + instance_type, desired, db...
    └── outputs.tf                # + alb_dns_name, rds endpoint...
```

---

## Phần 2. ECR trong bootstrap

### 2.1 `bootstrap/ecr.tf`
```hcl
resource "aws_ecr_repository" "app" {
  name = "shipfast"

  # Tag bất biến: tag = git SHA, đã push thì không ghi đè được.
  # → "a1b2c3d" ở dev và ở prod CHẮC CHẮN là cùng một image (artifact bất biến).
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true # quét CVE cơ bản mỗi lần push (miễn phí)
  }

  encryption_configuration {
    encryption_type = "AES256"
  }
}

resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Xoa image khong tag sau 1 ngay"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = 1
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Chi giu 20 image moi nhat"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = 20
        }
        action = { type = "expire" }
      },
    ]
  })
}
```

### 2.2 Thêm vào `bootstrap/outputs.tf`
```hcl
output "ecr_repository_url" {
  value = aws_ecr_repository.app.repository_url # 021785095374.dkr.ecr.us-east-1.amazonaws.com/shipfast
}
```

### 2.3 Apply rồi push image đầu tiên
```bash
cd terraform/bootstrap && terraform apply        # + 2 tài nguyên

REPO=$(terraform output -raw ecr_repository_url)
REGISTRY=${REPO%/*}                               # bỏ "/shipfast" → phần registry
TAG=$(git rev-parse --short HEAD)                 # ví dụ 8bb3d10

aws ecr get-login-password | docker login --username AWS --password-stdin $REGISTRY
cd ../../app
docker build --target runtime --platform linux/arm64 --build-arg APP_VERSION=$TAG -t $REPO:$TAG .
docker push $REPO:$TAG
aws ecr describe-images --repository-name shipfast --query 'imageDetails[].imageTags' --output text
```
> Ghi lại `TAG`: lát nữa truyền vào Terraform làm image ban đầu.

---

## Phần 3. Module ALB

### 3.1 `modules/alb/variables.tf`
```hcl
variable "name_prefix" { type = string }
variable "vpc_id" { type = string }
variable "public_subnet_ids" { type = list(string) }
variable "security_group_id" { type = string }

variable "app_port" {
  type    = number
  default = 8000
}

variable "health_check_path" {
  type    = string
  default = "/health"
}

variable "deregistration_delay" {
  description = "Giây chờ request đang chạy xong trước khi gỡ target (connection draining)"
  type        = number
  default     = 30 # mặc định AWS 300s; lab để ngắn cho deploy nhanh
}
```

### 3.2 `modules/alb/main.tf`
```hcl
resource "aws_lb" "this" {
  name               = "${var.name_prefix}-alb"
  load_balancer_type = "application"
  internal           = false # internet-facing
  subnets            = var.public_subnet_ids
  security_groups    = [var.security_group_id]

  drop_invalid_header_fields = true # chống HTTP request smuggling (Security Hub ELB.4)

  access_logs {
    bucket  = aws_s3_bucket.logs.id
    prefix  = "alb"
    enabled = true
  }

  depends_on = [aws_s3_bucket_policy.logs] # ALB kiểm tra quyền ghi bucket ngay lúc tạo
}

# Hai target group giống hệt nhau: blue và green
resource "aws_lb_target_group" "this" {
  for_each = toset(["blue", "green"])

  name        = "${var.name_prefix}-${each.key}"
  vpc_id      = var.vpc_id
  port        = var.app_port
  protocol    = "HTTP"
  target_type = "instance" # ASG tự đăng ký EC2 vào. (Fargate dùng "ip")

  deregistration_delay = var.deregistration_delay

  health_check {
    path                = var.health_check_path
    matcher             = "200"
    interval            = 15 # giây giữa 2 lần kiểm tra
    timeout             = 5
    healthy_threshold   = 2 # 2 lần OK liên tiếp → healthy
    unhealthy_threshold = 3 # 3 lần lỗi liên tiếp → unhealthy
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "forward"

    forward {
      target_group {
        arn    = aws_lb_target_group.this["blue"].arn
        weight = 100
      }
      target_group {
        arn    = aws_lb_target_group.this["green"].arn
        weight = 0
      }
    }
  }

  lifecycle {
    # A5: workflow deploy đổi trọng số blue/green.
    # Không ignore thì mỗi `terraform apply` sẽ giật traffic về blue 100.
    ignore_changes = [default_action]
  }
}
```

### 3.3 `modules/alb/access_logs.tf`
```hcl
data "aws_caller_identity" "current" {}

# Account ELB của AWS trong region này: chính "người" ghi log vào bucket.
data "aws_elb_service_account" "this" {}

resource "aws_s3_bucket" "logs" {
  bucket        = "${var.name_prefix}-alb-logs-${data.aws_caller_identity.current.account_id}"
  force_destroy = true # lab: destroy được kể cả khi còn log. Production: KHÔNG
}

resource "aws_s3_bucket_public_access_block" "logs" {
  bucket                  = aws_s3_bucket.logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ⚠️ ALB access log CHỈ hỗ trợ SSE-S3, KHÔNG hỗ trợ SSE-KMS (đề hay hỏi)
resource "aws_s3_bucket_server_side_encryption_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id
  rule {
    id     = "expire-7-days"
    status = "Enabled"
    filter {}
    expiration {
      days = 7
    }
  }
}

data "aws_iam_policy_document" "logs" {
  statement {
    sid       = "AllowELBWrite"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.logs.arn}/alb/AWSLogs/${data.aws_caller_identity.current.account_id}/*"]
    principals {
      type        = "AWS"
      identifiers = [data.aws_elb_service_account.this.arn]
    }
  }
}

resource "aws_s3_bucket_policy" "logs" {
  bucket     = aws_s3_bucket.logs.id
  policy     = data.aws_iam_policy_document.logs.json
  depends_on = [aws_s3_bucket_public_access_block.logs]
}
```

### 3.4 `modules/alb/outputs.tf`
```hcl
output "alb_arn" { value = aws_lb.this.arn }
output "alb_dns_name" { value = aws_lb.this.dns_name }
output "alb_arn_suffix" { value = aws_lb.this.arn_suffix } # dùng cho CloudWatch alarm (A6)
output "listener_arn" { value = aws_lb_listener.http.arn }  # A5 đổi trọng số trên listener này

output "target_group_arns" {
  value = { for k, tg in aws_lb_target_group.this : k => tg.arn } # { blue = "...", green = "..." }
}

output "target_group_arn_suffixes" {
  value = { for k, tg in aws_lb_target_group.this : k => tg.arn_suffix }
}
```

---

## Phần 4. Module RDS

### 4.1 `modules/rds/variables.tf`
```hcl
variable "name_prefix" { type = string }
variable "db_subnet_ids" { type = list(string) }
variable "security_group_id" { type = string }

variable "db_name" {
  type    = string
  default = "shipfast"
}

variable "username" {
  type    = string
  default = "shipfast"
}

variable "instance_class" {
  type    = string
  default = "db.t4g.micro"
}

variable "multi_az" {
  description = "true = có standby ở AZ khác, tự failover (B15). Lab: false cho rẻ"
  type        = bool
  default     = false
}

variable "backup_retention_days" {
  type    = number
  default = 1
}

variable "deletion_protection" {
  description = "Production: true. Lab: false để destroy được"
  type        = bool
  default     = false
}
```

### 4.2 `modules/rds/main.tf`
```hcl
# RDS phải biết được phép đặt ở những subnet nào (≥ 2 AZ)
resource "aws_db_subnet_group" "this" {
  name       = "${var.name_prefix}-db"
  subnet_ids = var.db_subnet_ids
}

resource "aws_db_instance" "this" {
  identifier     = "${var.name_prefix}-postgres"
  engine         = "postgres"
  engine_version = "16" # chỉ ghi major; RDS chọn minor mới nhất
  instance_class = var.instance_class

  db_name  = var.db_name
  username = var.username

  # RDS tự sinh mật khẩu mạnh và cất vào Secrets Manager (có rotation sẵn).
  # → Mật khẩu KHÔNG nằm trong code, KHÔNG nằm trong Terraform state.
  manage_master_user_password = true

  # Storage: gp3, mã hoá, tự nới từ 20 lên tối đa 50 GB khi sắp đầy
  allocated_storage     = 20
  max_allocated_storage = 50 # bật "storage auto scaling" (exam guide 4.3)
  storage_type          = "gp3"
  storage_encrypted     = true

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [var.security_group_id]
  publicly_accessible    = false
  multi_az               = var.multi_az

  backup_retention_period    = var.backup_retention_days
  auto_minor_version_upgrade = true
  deletion_protection        = var.deletion_protection

  # Lab: xoá không cần snapshot cuối. Production: false + final_snapshot_identifier
  skip_final_snapshot = true
  apply_immediately   = true # lab: áp thay đổi ngay, không đợi maintenance window
}
```

### 4.3 `modules/rds/outputs.tf`
```hcl
output "address" { value = aws_db_instance.this.address } # hostname, không kèm port
output "port" { value = aws_db_instance.this.port }
output "db_name" { value = aws_db_instance.this.db_name }
output "identifier" { value = aws_db_instance.this.identifier }

output "master_secret_arn" {
  description = "Secret {username, password} do RDS quản lý"
  value       = aws_db_instance.this.master_user_secret[0].secret_arn
}
```

---

## Phần 5. Module ASG

### 5.1 `modules/asg/variables.tf`
```hcl
variable "name_prefix" { type = string }

variable "color" {
  description = "blue hoặc green"
  type        = string
  validation {
    condition     = contains(["blue", "green"], var.color)
    error_message = "color phải là blue hoặc green."
  }
}

variable "subnet_ids" { type = list(string) }
variable "security_group_id" { type = string }
variable "instance_profile_name" { type = string }
variable "target_group_arn" { type = string }

variable "instance_type" {
  type    = string
  default = "t4g.micro" # Graviton arm64 — khớp image build trên Mac M-series
}

variable "min_size" {
  type    = number
  default = 0
}

variable "max_size" {
  type    = number
  default = 4
}

variable "desired_capacity" {
  description = "Chỉ dùng lúc tạo; sau đó workflow deploy (A5) điều khiển"
  type        = number
  default     = 0
}

# Dữ liệu truyền vào user data
variable "user_data_vars" {
  description = "Biến cho user_data.sh.tftpl"
  type = object({
    region          = string
    app_port        = number
    image_tag_param = string
    ecr_repo_url    = string
    db_host         = string
    db_name         = string
    db_secret_arn   = string
    log_group       = string
  })
}
```

### 5.2 `modules/asg/user_data.sh.tftpl`
```bash
#!/bin/bash
# Chạy 1 lần bằng root khi EC2 khởi động. Log: /var/log/cloud-init-output.log
# Trong template: ${...} là biến Terraform; biến shell viết $VAR (không ngoặc nhọn).
set -euo pipefail

dnf install -y docker jq
systemctl enable --now docker

REGION="${region}"
COLOR="${color}"

# 1) Tag image của màu này — workflow deploy (A5) cập nhật parameter này
TAG=$(aws ssm get-parameter --region "$REGION" --name "${image_tag_param}" \
      --query Parameter.Value --output text)

# 2) Mật khẩu DB từ Secrets Manager (secret do RDS quản lý: {"username","password"})
SECRET=$(aws secretsmanager get-secret-value --region "$REGION" \
         --secret-id "${db_secret_arn}" --query SecretString --output text)
DB_USER=$(echo "$SECRET" | jq -r .username)
DB_PASSWORD=$(echo "$SECRET" | jq -r .password)

# 3) Đăng nhập ECR bằng credential của instance profile
aws ecr get-login-password --region "$REGION" \
  | docker login --username AWS --password-stdin "${ecr_registry}"

# 4) Chạy container. Log stdout (JSON) → CloudWatch Logs qua driver awslogs
docker run -d --name shipfast --restart unless-stopped \
  -p ${app_port}:8000 \
  -e APP_VERSION="$TAG" \
  -e DB_HOST="${db_host}" -e DB_PORT=5432 -e DB_NAME="${db_name}" \
  -e DB_USER="$DB_USER" -e DB_PASSWORD="$DB_PASSWORD" \
  --log-driver awslogs \
  --log-opt awslogs-region="$REGION" \
  --log-opt awslogs-group="${log_group}" \
  --log-opt awslogs-stream="$COLOR-$(hostname)" \
  "${ecr_repo_url}:$TAG"
```

> Truyền mật khẩu bằng `-e` thì ai vào được máy chạy `docker inspect` là thấy. Chấp nhận cho lab; cách tốt hơn là **ECS inject secret** trực tiếp (B7).

### 5.3 `modules/asg/main.tf`
```hcl
# AMI Amazon Linux 2023 arm64 mới nhất — AWS công bố qua SSM public parameter
data "aws_ssm_parameter" "al2023_arm64" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

locals {
  name = "${var.name_prefix}-${var.color}" # shipfast-dev-blue
}

resource "aws_launch_template" "this" {
  name_prefix   = "${local.name}-"
  image_id      = data.aws_ssm_parameter.al2023_arm64.value
  instance_type = var.instance_type

  iam_instance_profile {
    name = var.instance_profile_name
  }

  vpc_security_group_ids = [var.security_group_id]

  metadata_options {
    http_tokens                 = "required" # BẮT BUỘC IMDSv2 (chống SSRF lấy credential)
    http_put_response_hop_limit = 2          # cho phép container (đi qua 1 hop bridge) gọi IMDS
    http_endpoint               = "enabled"
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size = 10
      volume_type = "gp3"
      encrypted   = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/user_data.sh.tftpl", merge(
    var.user_data_vars,
    {
      color        = var.color
      ecr_registry = split("/", var.user_data_vars.ecr_repo_url)[0]
    }
  )))

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = local.name, Color = var.color }
  }

  tag_specifications {
    resource_type = "volume"
    tags          = { Name = local.name, Color = var.color }
  }

  update_default_version = true
}

resource "aws_autoscaling_group" "this" {
  name                = local.name
  vpc_zone_identifier = var.subnet_ids # 2 subnet app → EC2 rải đều 2 AZ
  min_size            = var.min_size
  max_size            = var.max_size
  desired_capacity    = var.desired_capacity

  target_group_arns = [var.target_group_arn] # ASG tự đăng ký/gỡ EC2 khỏi TG

  # ELB: dùng health check của ALB (gọi /health) để quyết định thay máy,
  # thay vì chỉ kiểm tra "máy còn bật" (EC2 status check)
  health_check_type         = "ELB"
  health_check_grace_period = 180 # chờ 3 phút cho user data cài Docker xong rồi mới chấm điểm

  launch_template {
    id      = aws_launch_template.this.id
    version = aws_launch_template.this.latest_version
  }

  tag {
    key                 = "Color"
    value               = var.color
    propagate_at_launch = true
  }

  lifecycle {
    ignore_changes = [desired_capacity] # A5: workflow deploy scale ASG lên/xuống
  }
}
```

### 5.4 `modules/asg/outputs.tf`
```hcl
output "asg_name" { value = aws_autoscaling_group.this.name }
output "launch_template_id" { value = aws_launch_template.this.id }
```

---

## Phần 6. Ghép ở `envs/dev`

### 6.1 `envs/dev/iam_instance.tf`: quyền của EC2
```hcl
data "aws_iam_policy_document" "ec2_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "app_instance" {
  name               = "${local.name_prefix}-app-instance"
  assume_role_policy = data.aws_iam_policy_document.ec2_trust.json
}

# SSM Agent: Session Manager, Run Command, Patch Manager
resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.app_instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Chỉ KÉO image từ ECR (không push được)
resource "aws_iam_role_policy_attachment" "ecr_pull" {
  role       = aws_iam_role.app_instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryPullOnly"
}

data "aws_iam_policy_document" "app_instance" {
  statement {
    sid       = "ReadDbSecret"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [module.rds.master_secret_arn] # đúng 1 secret
  }
  statement {
    sid       = "ReadAppParams"
    actions   = ["ssm:GetParameter", "ssm:GetParameters"]
    resources = ["arn:aws:ssm:${var.region}:${var.account_id}:parameter/${var.project}/${var.env}/*"]
  }
  statement {
    sid       = "WriteAppLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.app.arn}:*"]
  }
}

resource "aws_iam_role_policy" "app_instance" {
  name   = "app-runtime"
  role   = aws_iam_role.app_instance.id
  policy = data.aws_iam_policy_document.app_instance.json
}

# EC2 không gắn role trực tiếp, mà qua "instance profile" (cái vỏ chứa role)
resource "aws_iam_instance_profile" "app" {
  name = "${local.name_prefix}-app"
  role = aws_iam_role.app_instance.name
}
```

### 6.2 `envs/dev/app.tf`
```hcl
# ECR do bootstrap tạo → chỉ đọc
data "aws_ecr_repository" "app" {
  name = "shipfast"
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "/${var.project}/${var.env}/app"
  retention_in_days = 7
}

# Tag image của từng màu (A5: workflow đổi giá trị trước khi scale màu đó lên)
resource "aws_ssm_parameter" "image_tag" {
  for_each = toset(["blue", "green"])

  name  = "/${var.project}/${var.env}/${each.key}/image_tag"
  type  = "String"
  value = var.initial_image_tag

  lifecycle {
    ignore_changes = [value]
  }
}

module "alb" {
  source            = "../../modules/alb"
  name_prefix       = local.name_prefix
  vpc_id            = module.vpc.vpc_id
  public_subnet_ids = module.vpc.public_subnet_ids
  security_group_id = aws_security_group.alb.id
  app_port          = var.app_port
}

module "rds" {
  source            = "../../modules/rds"
  name_prefix       = local.name_prefix
  db_subnet_ids     = module.vpc.db_subnet_ids
  security_group_id = aws_security_group.db.id
}

module "asg" {
  source   = "../../modules/asg"
  for_each = { blue = var.blue_desired, green = var.green_desired }

  name_prefix           = local.name_prefix
  color                 = each.key
  desired_capacity      = each.value
  subnet_ids            = module.vpc.app_subnet_ids
  security_group_id     = aws_security_group.app.id
  instance_profile_name = aws_iam_instance_profile.app.name
  target_group_arn      = module.alb.target_group_arns[each.key]
  instance_type         = var.instance_type

  user_data_vars = {
    region          = var.region
    app_port        = var.app_port
    image_tag_param = aws_ssm_parameter.image_tag[each.key].name
    ecr_repo_url    = data.aws_ecr_repository.app.repository_url
    db_host         = module.rds.address
    db_name         = module.rds.db_name
    db_secret_arn   = module.rds.master_secret_arn
    log_group       = aws_cloudwatch_log_group.app.name
  }
}
```
> **`for_each` trên cả module:** một khối `module` tạo ra **2 bản** (`module.asg["blue"]`, `module.asg["green"]`), mỗi bản có launch template + ASG riêng. Đây là lý do module được viết "trung lập màu", màu là một input.

### 6.3 Thêm vào `envs/dev/variables.tf`
```hcl
variable "instance_type" {
  type    = string
  default = "t4g.micro"
}

variable "blue_desired" {
  type    = number
  default = 2
}

variable "green_desired" {
  type    = number
  default = 0
}

variable "initial_image_tag" {
  description = "Tag image đã push lên ECR (git SHA). Chỉ dùng lúc tạo parameter lần đầu"
  type        = string
}
```

### 6.4 Thêm vào `envs/dev/outputs.tf`
```hcl
output "alb_url" { value = "http://${module.alb.alb_dns_name}" }
output "rds_address" { value = module.rds.address }
output "db_secret_arn" { value = module.rds.master_secret_arn }
output "asg_names" { value = { for k, m in module.asg : k => m.asg_name } }
```

---

## Phần 7. Chạy (30 phút, phần lớn là chờ RDS)

```bash
aws sso login --sso-session shipfast
export AWS_PROFILE=shipfast-dev
cd terraform/envs/dev

terraform init                    # có 3 module mới
terraform validate
terraform plan  -var initial_image_tag=$TAG
terraform apply -var initial_image_tag=$TAG       # ~10 phút (RDS lâu nhất)
```
> Không muốn gõ `-var` mỗi lần thì tạo `envs/dev/terraform.tfvars` với dòng `initial_image_tag = "8bb3d10"`. File này không chứa secret nên commit được.

---

## Phần 8. Kiểm tra (30 phút)

### 8.1 App chạy qua ALB
```bash
URL=$(terraform output -raw alb_url)
curl -s $URL/health      # {"status":"ok"}
curl -s $URL/ready       # {"status":"ok","db":true}   ← EC2 nói chuyện được với RDS
curl -s $URL/version     # {"version":"8bb3d10"}
curl -s -X POST $URL/items -H 'Content-Type: application/json' -d '{"name":"from aws"}'
curl -s $URL/items
```
Nếu `/health` trả 502/503 trong vài phút đầu thì bình thường: EC2 còn đang cài Docker. Chờ đến khi target healthy.

### 8.2 Target health
**EC2 console → Target Groups → `shipfast-dev-blue` → tab Targets:** 2 instance ở 2 AZ khác nhau, trạng thái **healthy**. TG green trống.
```bash
aws elbv2 describe-target-health --target-group-arn <ARN_BLUE> \
  --query 'TargetHealthDescriptions[].[Target.Id,TargetHealth.State]' --output table
```

### 8.3 Vào EC2 bằng Session Manager (không SSH, không có port 22)
```bash
brew install --cask session-manager-plugin     # cài 1 lần
ID=$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names shipfast-dev-blue \
     --query 'AutoScalingGroups[0].Instances[0].InstanceId' --output text)
aws ssm start-session --target $ID
# trong máy:
sudo docker ps
sudo tail -50 /var/log/cloud-init-output.log   # log của user data
curl -s localhost:8000/version
exit
```

### 8.4 Log của app trên CloudWatch
**CloudWatch → Log groups → `/shipfast/dev/app`** → mỗi EC2 một stream `blue-ip-10-0-10-x`. Thử **Logs Insights**:
```
fields @timestamp, method, path, status, duration_ms
| filter msg = "request"
| sort @timestamp desc
| limit 20
```
Log JSON từ B1 được tách thành từng field tự động.

### 8.5 Thí nghiệm tự hồi phục
```bash
aws ec2 terminate-instances --instance-ids $ID
```
Trong lúc đó chạy `while true; do curl -s -o /dev/null -w "%{http_code}\n" $URL/health; sleep 1; done`:
- Gần như toàn `200` (ALB dồn traffic sang EC2 còn lại).
- Sau ~1 phút: ASG phát hiện thiếu máy → tạo EC2 mới → sau ~3 phút EC2 mới healthy.
- **EC2 console → Auto Scaling Groups → `shipfast-dev-blue` → tab Activity** thấy rõ từng bước.

### 8.6 Thí nghiệm health check ELB
Vào một EC2 bằng SSM → `sudo docker stop shipfast`. Máy vẫn **chạy** (EC2 status OK) nhưng `/health` lỗi → ALB đánh dấu unhealthy → vì `health_check_type = ELB` nên **ASG thay máy**. Nếu để `EC2` thì máy hỏng app vẫn được giữ lại mãi.

---

## Phần 9. Dọn dẹp, BẮT BUỘC

```bash
cd terraform/envs/dev
terraform destroy -var initial_image_tag=$TAG     # ~10 phút (chờ RDS xoá)
```
- **Kiểm tra trên console:** không còn **Load Balancers**, **NAT gateways**, **RDS databases**; EC2 ở trạng thái *terminated*.
- **ECR (bootstrap) vẫn còn:** đúng như thiết kế, image không mất.
- **Secret do RDS quản lý** bị xoá cùng DB instance. Lần sau apply sẽ có secret mới với mật khẩu mới.

---

## Phần 10. Checklist A3

- [ ] Repo ECR `shipfast` (immutable, scan on push, lifecycle) ở bootstrap; image arm64 đã push với tag git SHA
- [ ] ALB + 2 TG (blue/green) + listener có trọng số; access log vào S3
- [ ] RDS Postgres 16 ở db subnet, mật khẩu trong Secrets Manager, mã hoá, có storage auto scaling
- [ ] 2 ASG từ cùng 1 module; blue có 2 máy healthy ở 2 AZ, green 0 máy
- [ ] `/ready` trả `db: true` qua ALB
- [ ] Vào EC2 bằng `aws ssm start-session`, không có SSH
- [ ] Log app hiện trong CloudWatch, query được bằng Logs Insights
- [ ] Đã thử terminate EC2 và thấy ASG tự thay
- [ ] **Đã destroy `envs/dev`**
- [ ] Commit code + ghi `notes/A03.md`

---

## Phần 11. Nhớ (cho đi làm và cho đề)

**ALB / Target group**
- **Health check** của TG quyết định target nào nhận traffic. Threshold × interval = thời gian phát hiện lỗi (3 × 15s = 45s).
- **Deregistration delay** (connection draining): khi gỡ target, ALB chờ request đang chạy xong (mặc định 300s). Đặt quá dài thì deploy chậm, quá ngắn thì cắt ngang request.
- `target_type`: `instance` (EC2 qua ASG), `ip` (**Fargate**, on-prem), `lambda`.
- **Weighted target groups** trên listener: nền tảng của blue/green và canary bằng ALB.
- ALB access log → S3 **chỉ SSE-S3**, bucket policy cấp quyền cho **ELB service account** của region.

**Auto Scaling**
- `health_check_type = ELB` + `health_check_grace_period`: ASG thay máy khi **app** hỏng, không chỉ khi **máy** hỏng. Grace period ngắn hơn thời gian khởi động thì ASG **thay máy liên tục** (lỗi kinh điển trong đề).
- Launch **template** (có version, hỗ trợ đầy đủ tính năng mới) vs launch **configuration** (cũ, đã ngừng). Đề luôn chọn template.
- ASG rải máy qua nhiều AZ; một AZ chết thì ASG tạo bù ở AZ còn lại.

**EC2**
- **Instance profile** = vỏ chứa IAM role cho EC2. Credential tạm lấy từ **IMDS**. **IMDSv2** (`http_tokens = required`) chống SSRF.
- **Session Manager** thay SSH: không mở port 22, không cần key pair, có log phiên làm việc, quyền quản lý bằng IAM.
- User data chạy **một lần** lúc boot đầu tiên; log ở `/var/log/cloud-init-output.log`.

**RDS**
- `manage_master_user_password`: mật khẩu do RDS sinh và cất trong **Secrets Manager**, có **rotation** sẵn, không lọt vào state Terraform.
- **Storage auto scaling** (`max_allocated_storage`): tự nới dung lượng khi sắp đầy.
- `deletion_protection`, `skip_final_snapshot`, `final_snapshot_identifier`: bảo vệ dữ liệu khi xoá. Tương đương `DeletionPolicy: Snapshot` của CloudFormation (B5).
- Multi-AZ (bật ở B15): standby đồng bộ ở AZ khác, failover tự động ~1–2 phút, **cùng DNS endpoint**.

**ECR**
- **Immutable tags** + tag = git SHA → artifact bất biến. Lifecycle policy dọn image cũ. Scan on push (basic) hoặc enhanced scanning (Inspector, B30).
- Policy `AmazonEC2ContainerRegistryPullOnly`: EC2 chỉ kéo, không đẩy được image.
