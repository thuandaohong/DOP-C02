# A2 — Module VPC + Security Groups

> **Mục tiêu:** tự viết module VPC kiểu production: 2 AZ × 3 tầng subnet, Internet Gateway, NAT Gateway, route table, S3 gateway endpoint, VPC Flow Logs, và chuỗi security group ALB → app → DB.
>
> **Account:** `shipfast-dev` · **Region:** `us-east-1` · **Thời gian:** ~2–2,5h
> **Điều kiện:** đã xong A1 (bucket state tồn tại, `envs/dev` init được backend S3).
> **Chi phí:** NAT Gateway ~$0,045/giờ + public IPv4 ~$0,005/giờ ≈ **$1,2/ngày nếu để chạy**. ➜ **`terraform destroy` cuối buổi.**

---

## Phần 0. Hiểu trước khi gõ (25 phút)

### 0.1 Kiến trúc mạng đích

```
                         Internet
                            │
                    ┌───────┴────────┐
                    │ Internet Gateway│
                    └───────┬────────┘
 VPC 10.0.0.0/16            │
 ┌──────────────────────────┼──────────────────────────────┐
 │        us-east-1a        │         us-east-1b            │
 │ ┌──────────────────┐     │     ┌──────────────────┐      │
 │ │ public 10.0.0.0/24│◄───┴────►│ public 10.0.1.0/24│      │  ALB, NAT
 │ │   [NAT GW]        │          │  ([NAT GW] nếu HA)│      │
 │ └────────┬─────────┘          └────────┬─────────┘      │
 │ ┌────────▼─────────┐          ┌────────▼─────────┐      │
 │ │ app 10.0.10.0/24  │          │ app 10.0.11.0/24  │      │  EC2 (A3)
 │ └──────────────────┘          └──────────────────┘      │
 │ ┌──────────────────┐          ┌──────────────────┐      │
 │ │ db  10.0.20.0/24  │          │ db  10.0.21.0/24  │      │  RDS (A3)
 │ └──────────────────┘          └──────────────────┘      │
 │   [S3 Gateway Endpoint] ← route table app & db          │
 │   [Flow Logs] → CloudWatch Logs                         │
 └─────────────────────────────────────────────────────────┘
```

### 0.2 Các thành phần và vai trò

| Thành phần | Vai trò | Ghi chú |
|---|---|---|
| **VPC** | Mạng riêng ảo, dải IP `10.0.0.0/16` (65.536 địa chỉ) | Mỗi region mặc định có một VPC "default". Production luôn tự tạo VPC riêng |
| **Subnet** | Chia nhỏ VPC, **mỗi subnet nằm trong đúng 1 AZ** | AWS giữ lại 5 IP mỗi subnet (/24 còn 251 IP dùng được) |
| **Internet Gateway (IGW)** | Cửa ra/vào internet của VPC | Một VPC chỉ gắn được 1 IGW. Miễn phí |
| **Route table** | Bảng chỉ đường: traffic tới đích X thì đi qua đâu | Subnet "public" hay "private" là **do route table quyết định**, không phải do tên |
| **NAT Gateway** | Cho máy trong private subnet **đi ra** internet (cập nhật OS, kéo image), nhưng internet **không vào được** | Đặt ở public subnet, cần Elastic IP. **Tốn tiền theo giờ + theo GB** |
| **S3 Gateway Endpoint** | Traffic tới S3 đi thẳng trong mạng AWS, không qua NAT | **Miễn phí**. Image ECR lưu layer trên S3 → giảm phí NAT đáng kể |
| **Flow Logs** | Ghi log mọi kết nối IP (nguồn, đích, port, ACCEPT/REJECT) | Dùng để điều tra bảo mật và debug "sao không kết nối được" |
| **Security Group (SG)** | Tường lửa gắn vào từng ENI (EC2, ALB, RDS) | **Stateful**: cho vào thì chiều trả về tự được cho ra. Chỉ có rule allow |
| **NACL** | Tường lửa cấp subnet | **Stateless**: phải mở cả 2 chiều. Có rule deny. Ở đây để mặc định (cho tất cả) |

### 0.3 Public subnet vs private subnet: khác nhau ở route table

| Tầng | Route `0.0.0.0/0` trỏ tới | Ý nghĩa |
|---|---|---|
| **public** | Internet Gateway | Vào/ra internet trực tiếp (tài nguyên phải có public IP) |
| **app** (private) | NAT Gateway | Chỉ **đi ra** được, không ai từ internet gọi vào được |
| **db** (isolated) | *(không có)* | Không ra được internet. RDS không cần internet |

Cả ba đều có route `10.0.0.0/16 → local` (tự có) nên **trong VPC nói chuyện với nhau được**. Ai được nói chuyện với ai là việc của security group.

### 0.4 Một NAT hay mỗi AZ một NAT?

```
single_nat_gateway = true  (lab)              single_nat_gateway = false (production)
  app-1a ─┐                                     app-1a ──► NAT-1a
          ├──► NAT-1a ──► IGW                   app-1b ──► NAT-1b
  app-1b ─┘    (AZ 1a chết → 1b mất internet)   (mỗi AZ độc lập)
```

- NAT Gateway là **tài nguyên theo AZ**. Đặt 1 cái thì AZ đó chết là **mọi** private subnet mất đường ra internet, tức là **single point of failure**.
- Production: **1 NAT mỗi AZ**, route table của app mỗi AZ trỏ tới NAT cùng AZ (còn tránh được phí traffic chéo AZ).
- Lab: 1 NAT cho rẻ. Module có biến để bật/tắt, nên chỉ cần đổi 1 dòng là chuyển sang kiểu production.

### 0.5 Chuỗi security group

```
Internet ──80/443──► [alb-sg] ──8000──► [app-sg] ──5432──► [db-sg]
```

| SG | Inbound | Outbound |
|---|---|---|
| `alb-sg` | 80, 443 từ `0.0.0.0/0` | 8000 **tới `app-sg`** |
| `app-sg` | 8000 **từ `alb-sg`** | Tất cả (cần ra internet qua NAT: ECR, SSM, cập nhật OS) |
| `db-sg` | 5432 **từ `app-sg`** | *(không có)* |

- **Tham chiếu SG thay vì CIDR**: "cho phép từ mọi thứ gắn `alb-sg`". ALB đổi IP hay ASG thêm EC2 thì rule vẫn đúng, không phải sửa.
- DB **không bao giờ** có rule từ internet. Muốn vào DB để debug thì đi qua EC2 bằng SSM (A3).
- Cổng test `8080` cho blue/green sẽ thêm ở A5.

### 0.6 Chia dải IP bằng `cidrsubnet()`

```hcl
cidrsubnet("10.0.0.0/16", 8, 0)   # → 10.0.0.0/24    (thêm 8 bit: /16 → /24, lấy khối số 0)
cidrsubnet("10.0.0.0/16", 8, 1)   # → 10.0.1.0/24
cidrsubnet("10.0.0.0/16", 8, 10)  # → 10.0.10.0/24
cidrsubnet("10.0.0.0/16", 8, 20)  # → 10.0.20.0/24
```
Quy ước: public = khối `0+i`, app = `10+i`, db = `20+i` (i = số thứ tự AZ). Nhìn IP là biết tầng nào.

### 0.7 Kiến thức Terraform mới trong buổi này

| Khái niệm | Dùng để |
|---|---|
| **Module** (`module "vpc" { source = "../../modules/vpc" }`) | Đóng gói thành phần tái sử dụng, có input (variables) và output |
| **`for_each`** | Tạo nhiều tài nguyên cùng loại từ một map, ví dụ mỗi AZ một subnet. Key ổn định (tên AZ) nên thêm/bớt AZ không làm xáo trộn tài nguyên khác |
| **`count`** với điều kiện (`count = var.enable_flow_logs ? 1 : 0`) | Bật/tắt tài nguyên theo biến |
| **`data "aws_availability_zones"`** | Hỏi AWS các AZ đang khả dụng, không ghi cứng |
| **`aws_vpc_security_group_ingress_rule`** | Mỗi rule SG là một resource riêng (cách khuyên dùng hiện nay), tránh xung đột khi sửa |

> **`for_each` vs `count`:** `count` đánh số 0, 1, 2… Xoá phần tử ở giữa thì mọi phần tử sau bị **đánh số lại → bị xoá rồi tạo lại**. `for_each` dùng key (tên AZ) nên không bị vậy. Quy tắc: tập hợp tài nguyên thì dùng `for_each`; bật/tắt một tài nguyên thì dùng `count`.

---

## Phần 1. Cấu trúc file

```
terraform/
├── modules/
│   └── vpc/
│       ├── versions.tf
│       ├── variables.tf      # input của module
│       ├── main.tf           # VPC, subnet, IGW, route table
│       ├── nat.tf            # EIP + NAT Gateway + route của tầng app
│       ├── endpoints.tf      # S3 gateway endpoint
│       ├── flow_logs.tf      # Flow Logs → CloudWatch Logs
│       └── outputs.tf
└── envs/dev/
    ├── main.tf               # + gọi module "vpc"
    ├── security_groups.tf    # chuỗi alb → app → db
    ├── variables.tf          # + vpc_cidr, single_nat_gateway, app_port...
    └── outputs.tf            # + vpc_id, subnet ids, sg ids
```

> **Vì sao SG để ở `envs/dev` chứ không ở trong module VPC?** Module VPC chỉ lo **mạng**, dùng lại được cho mọi ứng dụng. SG phụ thuộc **ứng dụng** (port 8000, Postgres…) nên để ở tầng môi trường.

---

## Phần 2. Module VPC

### 2.1 `modules/vpc/versions.tf`
```hcl
terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}
```
> Module **không có khối `provider`**: nó dùng provider của nơi gọi (envs/dev), kể cả `default_tags` và `allowed_account_ids`.

### 2.2 `modules/vpc/variables.tf`
```hcl
variable "name_prefix" {
  description = "Tiền tố tên tài nguyên, ví dụ shipfast-dev"
  type        = string
}

variable "cidr" {
  description = "Dải IP của VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "az_count" {
  description = "Số AZ sử dụng (tối thiểu 2 để HA)"
  type        = number
  default     = 2

  validation {
    condition     = var.az_count >= 2 && var.az_count <= 3
    error_message = "az_count phải là 2 hoặc 3."
  }
}

variable "single_nat_gateway" {
  description = "true = 1 NAT dùng chung (rẻ, lab); false = mỗi AZ 1 NAT (HA, production)"
  type        = bool
  default     = true
}

variable "enable_flow_logs" {
  description = "Bật VPC Flow Logs ghi vào CloudWatch Logs"
  type        = bool
  default     = true
}

variable "flow_logs_retention_days" {
  description = "Số ngày giữ Flow Logs"
  type        = number
  default     = 7
}
```

### 2.3 `modules/vpc/main.tf`
```hcl
# Lấy danh sách AZ đang khả dụng trong region, chọn N cái đầu
data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, var.az_count)

  # Map: tên AZ → số thứ tự. Ví dụ { "us-east-1a" = 0, "us-east-1b" = 1 }
  # Dùng làm for_each: key là tên AZ (ổn định), value để tính CIDR.
  az_index = { for i, az in local.azs : az => i }
}

resource "aws_vpc" "this" {
  cidr_block           = var.cidr
  enable_dns_support   = true # bật DNS resolver của AWS trong VPC
  enable_dns_hostnames = true # cấp hostname DNS cho instance (cần cho VPC endpoint, RDS)

  tags = { Name = "${var.name_prefix}-vpc" }
}

# Khoá SG mặc định của VPC: xoá mọi rule. Không ai vô tình dùng được
# (khuyến nghị của CIS Benchmark / Security Hub).
resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name_prefix}-default-locked" }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name_prefix}-igw" }
}

# ---------- Subnet: 3 tầng × N AZ ----------
resource "aws_subnet" "public" {
  for_each = local.az_index

  vpc_id                  = aws_vpc.this.id
  availability_zone       = each.key
  cidr_block              = cidrsubnet(var.cidr, 8, each.value) # 10.0.0.0/24, 10.0.1.0/24
  map_public_ip_on_launch = false # không tự cấp public IP; ALB và NAT tự có IP riêng

  tags = { Name = "${var.name_prefix}-public-${each.key}", Tier = "public" }
}

resource "aws_subnet" "app" {
  for_each = local.az_index

  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(var.cidr, 8, 10 + each.value) # 10.0.10.0/24, 10.0.11.0/24

  tags = { Name = "${var.name_prefix}-app-${each.key}", Tier = "app" }
}

resource "aws_subnet" "db" {
  for_each = local.az_index

  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(var.cidr, 8, 20 + each.value) # 10.0.20.0/24, 10.0.21.0/24

  tags = { Name = "${var.name_prefix}-db-${each.key}", Tier = "db" }
}

# ---------- Route table tầng public: 0.0.0.0/0 → IGW ----------
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name_prefix}-rt-public" }
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  for_each       = aws_subnet.public
  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

# ---------- Route table tầng db: KHÔNG có route ra internet ----------
resource "aws_route_table" "db" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name_prefix}-rt-db" }
}

resource "aws_route_table_association" "db" {
  for_each       = aws_subnet.db
  subnet_id      = each.value.id
  route_table_id = aws_route_table.db.id
}
```

### 2.4 `modules/vpc/nat.tf`
```hcl
locals {
  # AZ nào có NAT: single → chỉ AZ đầu tiên; HA → mọi AZ
  nat_azs = var.single_nat_gateway ? { (local.azs[0]) = 0 } : local.az_index
}

# Elastic IP cố định cho NAT (traffic đi ra internet mang IP này)
resource "aws_eip" "nat" {
  for_each = local.nat_azs
  domain   = "vpc"
  tags     = { Name = "${var.name_prefix}-nat-eip-${each.key}" }
}

resource "aws_nat_gateway" "this" {
  for_each = local.nat_azs

  allocation_id = aws_eip.nat[each.key].id
  subnet_id     = aws_subnet.public[each.key].id # NAT phải nằm ở PUBLIC subnet

  tags = { Name = "${var.name_prefix}-nat-${each.key}" }

  # NAT cần IGW có trước mới ra internet được
  depends_on = [aws_internet_gateway.this]
}

# Mỗi AZ một route table cho tầng app → trỏ tới NAT cùng AZ (nếu có),
# không thì trỏ tới NAT duy nhất.
resource "aws_route_table" "app" {
  for_each = local.az_index
  vpc_id   = aws_vpc.this.id
  tags     = { Name = "${var.name_prefix}-rt-app-${each.key}" }
}

resource "aws_route" "app_nat" {
  for_each = local.az_index

  route_table_id         = aws_route_table.app[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id = (
    var.single_nat_gateway
    ? aws_nat_gateway.this[local.azs[0]].id
    : aws_nat_gateway.this[each.key].id
  )
}

resource "aws_route_table_association" "app" {
  for_each       = aws_subnet.app
  subnet_id      = each.value.id
  route_table_id = aws_route_table.app[each.key].id
}
```

### 2.5 `modules/vpc/endpoints.tf`
```hcl
# Gateway endpoint cho S3: thêm route "prefix list S3 → endpoint" vào route table.
# Traffic tới S3 (kể cả layer image ECR, gói yum của Amazon Linux) đi thẳng
# trong mạng AWS → không qua NAT → không mất phí NAT theo GB. Miễn phí.
data "aws_region" "current" {}

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${data.aws_region.current.region}.s3"
  vpc_endpoint_type = "Gateway"

  route_table_ids = concat(
    [for rt in aws_route_table.app : rt.id],
    [aws_route_table.db.id],
  )

  tags = { Name = "${var.name_prefix}-vpce-s3" }
}
```

### 2.6 `modules/vpc/flow_logs.tf`
```hcl
resource "aws_cloudwatch_log_group" "flow_logs" {
  count             = var.enable_flow_logs ? 1 : 0
  name              = "/vpc/${var.name_prefix}/flow-logs"
  retention_in_days = var.flow_logs_retention_days # mặc định CloudWatch giữ MÃI MÃI → tốn tiền
}

# Role cho service VPC Flow Logs ghi vào CloudWatch Logs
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
  count              = var.enable_flow_logs ? 1 : 0
  name               = "${var.name_prefix}-vpc-flow-logs"
  assume_role_policy = data.aws_iam_policy_document.flow_logs_trust.json
}

data "aws_iam_policy_document" "flow_logs_write" {
  count = var.enable_flow_logs ? 1 : 0
  statement {
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogStreams",
    ]
    resources = ["${aws_cloudwatch_log_group.flow_logs[0].arn}:*"]
  }
}

resource "aws_iam_role_policy" "flow_logs" {
  count  = var.enable_flow_logs ? 1 : 0
  name   = "write-flow-logs"
  role   = aws_iam_role.flow_logs[0].id
  policy = data.aws_iam_policy_document.flow_logs_write[0].json
}

resource "aws_flow_log" "this" {
  count                    = var.enable_flow_logs ? 1 : 0
  vpc_id                   = aws_vpc.this.id
  traffic_type             = "ALL" # ACCEPT + REJECT; chỉ REJECT thì rẻ hơn
  log_destination_type     = "cloud-watch-logs"
  log_destination          = aws_cloudwatch_log_group.flow_logs[0].arn
  iam_role_arn             = aws_iam_role.flow_logs[0].arn
  max_aggregation_interval = 60 # gom log mỗi 60 giây (mặc định 600)

  tags = { Name = "${var.name_prefix}-flow-logs" }
}
```

### 2.7 `modules/vpc/outputs.tf`
```hcl
output "vpc_id" {
  value = aws_vpc.this.id
}

output "vpc_cidr" {
  value = aws_vpc.this.cidr_block
}

output "azs" {
  value = local.azs
}

output "public_subnet_ids" {
  description = "Cho ALB (A3)"
  value       = [for s in aws_subnet.public : s.id]
}

output "app_subnet_ids" {
  description = "Cho Auto Scaling Group (A3)"
  value       = [for s in aws_subnet.app : s.id]
}

output "db_subnet_ids" {
  description = "Cho RDS DB subnet group (A3)"
  value       = [for s in aws_subnet.db : s.id]
}

output "nat_public_ips" {
  description = "IP mà traffic từ private subnet mang khi ra internet"
  value       = [for e in aws_eip.nat : e.public_ip]
}
```

---

## Phần 3. Gọi module từ `envs/dev`

### 3.1 Thêm biến vào `envs/dev/variables.tf`
```hcl
variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "single_nat_gateway" {
  description = "Lab: true cho rẻ. Đổi false để thấy kiến trúc NAT HA"
  type        = bool
  default     = true
}

variable "app_port" {
  description = "Cổng ShipFast lắng nghe trên EC2"
  type        = number
  default     = 8000
}
```

### 3.2 Thêm vào `envs/dev/main.tf`
```hcl
module "vpc" {
  source = "../../modules/vpc"

  name_prefix        = local.name_prefix
  cidr               = var.vpc_cidr
  az_count           = 2
  single_nat_gateway = var.single_nat_gateway
}
```

### 3.3 `envs/dev/security_groups.tf`
```hcl
# ---------- ALB: nhận traffic từ internet ----------
resource "aws_security_group" "alb" {
  name        = "${local.name_prefix}-alb-sg"
  description = "ALB - HTTP/HTTPS tu internet"
  vpc_id      = module.vpc.vpc_id
  tags        = { Name = "${local.name_prefix}-alb-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTP tu internet"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_ingress_rule" "alb_https" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTPS tu internet"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

# ALB chỉ được gửi tới app, đúng cổng app (không mở egress tất cả)
resource "aws_vpc_security_group_egress_rule" "alb_to_app" {
  security_group_id            = aws_security_group.alb.id
  description                  = "Toi app"
  ip_protocol                  = "tcp"
  from_port                    = var.app_port
  to_port                      = var.app_port
  referenced_security_group_id = aws_security_group.app.id
}

# ---------- App (EC2): chỉ nhận từ ALB ----------
resource "aws_security_group" "app" {
  name        = "${local.name_prefix}-app-sg"
  description = "EC2 app - chi nhan tu ALB"
  vpc_id      = module.vpc.vpc_id
  tags        = { Name = "${local.name_prefix}-app-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "app_from_alb" {
  security_group_id            = aws_security_group.app.id
  description                  = "App port tu ALB"
  ip_protocol                  = "tcp"
  from_port                    = var.app_port
  to_port                      = var.app_port
  referenced_security_group_id = aws_security_group.alb.id
}

# App cần đi ra: ECR, SSM, Secrets Manager, cập nhật OS (qua NAT), RDS (trong VPC)
resource "aws_vpc_security_group_egress_rule" "app_all" {
  security_group_id = aws_security_group.app.id
  description       = "Ra ngoai qua NAT va toi RDS"
  ip_protocol       = "-1" # mọi giao thức
  cidr_ipv4         = "0.0.0.0/0"
}

# ---------- DB (RDS): chỉ nhận từ app ----------
resource "aws_security_group" "db" {
  name        = "${local.name_prefix}-db-sg"
  description = "RDS Postgres - chi nhan tu app"
  vpc_id      = module.vpc.vpc_id
  tags        = { Name = "${local.name_prefix}-db-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "db_from_app" {
  security_group_id            = aws_security_group.db.id
  description                  = "Postgres tu app"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.app.id
}
# db-sg không có egress rule: RDS chỉ trả lời (SG stateful), không tự gọi ra.
```

> **Vì sao không viết rule ngay trong khối `aws_security_group`?** Cách cũ (rule lồng trong SG) dễ gây vòng tham chiếu (alb ↔ app tham chiếu nhau) và Terraform hay "đánh nhau" khi có người sửa tay. Mỗi rule là một resource riêng thì rõ ràng hơn và không bị vòng lặp.

### 3.4 Thêm vào `envs/dev/outputs.tf`
```hcl
output "vpc_id" {
  value = module.vpc.vpc_id
}

output "public_subnet_ids" {
  value = module.vpc.public_subnet_ids
}

output "app_subnet_ids" {
  value = module.vpc.app_subnet_ids
}

output "db_subnet_ids" {
  value = module.vpc.db_subnet_ids
}

output "nat_public_ips" {
  value = module.vpc.nat_public_ips
}

output "security_group_ids" {
  value = {
    alb = aws_security_group.alb.id
    app = aws_security_group.app.id
    db  = aws_security_group.db.id
  }
}
```

---

## Phần 4. Chạy (20 phút)

```bash
aws sso login --sso-session shipfast
export AWS_PROFILE=shipfast-dev
cd terraform/envs/dev

terraform init        # thêm module mới → phải init lại
terraform fmt -recursive ../..
terraform validate
terraform plan        # đọc kỹ: khoảng 40 tài nguyên được tạo
terraform apply       # NAT Gateway mất 1–2 phút
terraform output
```

**Đọc plan:** đếm xem có đúng 6 subnet, 1 NAT, 1 EIP, 4 route table (1 public, 2 app, 1 db), 1 endpoint, 3 SG + 6 rule, Flow Logs. Tài nguyên trong module có địa chỉ dạng `module.vpc.aws_subnet.app["us-east-1a"]`. Chính key của `for_each` hiện ra trong ngoặc vuông.

---

## Phần 5. Kiểm tra (20 phút)

### 5.1 Xem bản đồ VPC trên console
**VPC console → Your VPCs → chọn `shipfast-dev-vpc` → tab Resource map.** Bạn sẽ thấy sơ đồ: subnet → route table → IGW / NAT / endpoint. Đối chiếu với sơ đồ ở 0.1.

### 5.2 Kiểm tra route bằng CLI
```bash
VPC=$(terraform output -raw vpc_id)
aws ec2 describe-route-tables --filters Name=vpc-id,Values=$VPC \
  --query 'RouteTables[].{Name:Tags[?Key==`Name`]|[0].Value,Routes:Routes[].[DestinationCidrBlock||DestinationPrefixListId,GatewayId||NatGatewayId]}' \
  --output yaml
```
Phải thấy:
- `rt-public`: `0.0.0.0/0 → igw-…`
- `rt-app-*`: `0.0.0.0/0 → nat-…` + `pl-… (S3) → vpce-…`
- `rt-db`: chỉ có `local` + `pl-… → vpce-…`, **không có** `0.0.0.0/0`

### 5.3 Kiểm tra SG
**EC2 console → Security Groups → `shipfast-dev-db-sg` → Inbound rules:** nguồn phải là `sg-…` (app-sg), **không phải** CIDR.

### 5.4 Flow Logs
**CloudWatch → Log groups → `/vpc/shipfast-dev/flow-logs`.** Có thể chưa có gì vì chưa có máy chạy. Sang A3 sẽ thấy traffic của EC2. Định dạng một dòng:
```
version account-id eni-id srcaddr dstaddr srcport dstport protocol packets bytes start end action log-status
2 021785095374 eni-0abc 10.0.10.5 52.94.x.x 43512 443 6 10 840 1700000000 1700000060 ACCEPT OK
```

---

## Phần 6. Thí nghiệm (15 phút): đọc plan thay vì apply

### 6.1 Chuyển sang NAT HA
```bash
terraform plan -var single_nat_gateway=false
```
Plan sẽ **thêm** 1 EIP + 1 NAT ở AZ thứ 2, và **sửa** route của `rt-app-us-east-1b` sang NAT mới. Không xoá gì → chuyển sang HA không gây downtime. **Không apply** (tốn thêm tiền), chỉ đọc để hiểu.

### 6.2 Thấy sức mạnh của `for_each`
```bash
terraform plan -var 'vpc_cidr=10.1.0.0/16'
```
Đổi CIDR VPC → plan báo **thay thế (`-/+`) toàn bộ** VPC và subnet, vì CIDR không sửa tại chỗ được. Đây là lý do phải **chọn CIDR cẩn thận từ đầu** (và tránh trùng với mạng khác nếu sau này peering / VPN).

---

## Phần 7. Dọn dẹp, BẮT BUỘC (5 phút)

```bash
terraform destroy     # gõ yes — xoá VPC, NAT, EIP... (giữ lại state bucket ở bootstrap)
```
- Kiểm tra: **VPC console → NAT gateways** không còn NAT ở trạng thái *Available*; **Elastic IPs** trống.
- SSM parameter `active_color` cũng bị xoá theo. Lần sau `apply` lại sẽ tạo lại, không sao.
- Commit code (không có state):
  ```bash
  git add terraform/ && git commit -m "feat(terraform): vpc module + security groups" && git push
  ```

---

## Phần 8. Checklist A2

- [ ] Module `modules/vpc` tự viết, `terraform validate` OK
- [ ] 6 subnet (3 tầng × 2 AZ) đúng CIDR quy ước
- [ ] Route: public → IGW, app → NAT, db → không ra internet; S3 endpoint gắn app + db
- [ ] Default SG đã bị khoá (không còn rule)
- [ ] Flow Logs ghi vào CloudWatch với retention 7 ngày
- [ ] SG chuỗi alb → app → db tham chiếu SG, không dùng CIDR cho app/db
- [ ] Đã đọc plan khi `single_nat_gateway=false`
- [ ] **Đã `terraform destroy`**, không còn NAT và EIP
- [ ] Ghi `notes/A02.md`

---

## Phần 9. Nhớ (cho đi làm và cho đề)

- Subnet **public / private do route table quyết định**: có `0.0.0.0/0 → IGW` thì là public.
- **NAT Gateway nằm trong một AZ**. HA = **mỗi AZ một NAT** + route table theo AZ. Một NAT cho nhiều AZ = single point of failure (đề hay hỏi khi tìm SPOF).
- NAT Gateway (managed, tự scale, không cần SG) vs **NAT instance** (EC2 tự quản, phải tắt *source/dest check*). Đề cũ còn hỏi, đáp án thường là NAT Gateway.
- **Gateway endpoint** (chỉ **S3** và **DynamoDB**, miễn phí, thêm vào route table) vs **Interface endpoint / PrivateLink** (hầu hết service khác, là một ENI có IP trong subnet, **tốn phí theo giờ + GB**, cần SG).
- Private subnet muốn gọi API AWS (SSM, ECR, Logs) mà **không có NAT** thì cần **interface endpoint** cho từng service. Đây là nguyên nhân kinh điển của "EC2 không hiện trong SSM" / "ECS task không kéo được image".
- **Security Group**: stateful, chỉ allow, gắn vào ENI, tham chiếu được SG khác. **NACL**: stateless, allow + deny, gắn vào subnet, đánh giá theo số thứ tự rule. Chặn một IP cụ thể thì dùng **NACL deny** (SG không deny được).
- **VPC Flow Logs** ghi metadata kết nối (không ghi nội dung gói tin). Đích: CloudWatch Logs, S3, Firehose. Phân tích bằng Logs Insights / Athena. Muốn xem **nội dung gói tin** thì dùng **Traffic Mirroring**.
- **Default security group** nên được khoá (Security Hub control EC2.2).
- Public IPv4 (kể cả EIP gắn NAT) **tính phí theo giờ** từ 2024.
