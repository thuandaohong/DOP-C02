# =============================================================================
# main.tf — VPC, Internet Gateway, subnet 3 tầng, route table public & db
# -----------------------------------------------------------------------------
# Quy ước dải IP (VPC 10.0.0.0/16, i = số thứ tự AZ):
#   public : 10.0.(0+i).0/24   → ALB, NAT Gateway
#   app    : 10.0.(10+i).0/24  → EC2 (private, ra internet qua NAT)
#   db     : 10.0.(20+i).0/24  → RDS (isolated, KHÔNG ra internet)
#
# Nhớ: subnet "public" hay "private" là do ROUTE TABLE quyết định, không do tên.
# =============================================================================

# Hỏi AWS các AZ đang khả dụng thay vì ghi cứng "us-east-1a"...
data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  # Lấy N AZ đầu tiên, ví dụ ["us-east-1a", "us-east-1b"]
  azs = slice(data.aws_availability_zones.available.names, 0, var.az_count)

  # Map tên AZ → số thứ tự: { "us-east-1a" = 0, "us-east-1b" = 1 }
  # Dùng làm for_each: key là tên AZ (ổn định) → thêm/bớt AZ không làm
  # đánh số lại các subnet khác như khi dùng count.
  az_index = { for i, az in local.azs : az => i }
}

# -----------------------------------------------------------------------------
# VPC
# -----------------------------------------------------------------------------
resource "aws_vpc" "this" {
  cidr_block = var.cidr

  # Bật DNS resolver của AWS trong VPC + cấp hostname DNS cho instance.
  # BẮT BUỘC cho interface endpoint (private DNS) và RDS endpoint.
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "${var.name_prefix}-vpc" }
}

# -----------------------------------------------------------------------------
# Khoá security group mặc định của VPC: resource này "nhận quản lý" SG default
# và xoá MỌI rule (không khai báo ingress/egress = không có rule nào).
# Không ai vô tình gắn nhầm SG default mà mở được traffic.
# (Khuyến nghị CIS Benchmark — Security Hub control EC2.2)
# -----------------------------------------------------------------------------
resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name_prefix}-default-locked" }
}

# Cửa ra/vào internet của VPC (miễn phí, mỗi VPC tối đa 1 cái)
resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name_prefix}-igw" }
}

# -----------------------------------------------------------------------------
# Subnet: 3 tầng × N AZ. Mỗi subnet nằm trong ĐÚNG 1 AZ.
# Địa chỉ trong state: aws_subnet.public["us-east-1a"]
# -----------------------------------------------------------------------------
resource "aws_subnet" "public" {
  for_each = local.az_index

  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  # cidrsubnet(prefix, newbits, netnum): /16 + 8 bit = /24, lấy khối số netnum
  cidr_block = cidrsubnet(var.cidr, 8, each.value)

  # Không tự cấp public IP cho instance; ALB và NAT có IP riêng của chúng.
  map_public_ip_on_launch = false

  tags = { Name = "${var.name_prefix}-public-${each.key}", Tier = "public" }
}

resource "aws_subnet" "app" {
  for_each = local.az_index

  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(var.cidr, 8, 10 + each.value)

  tags = { Name = "${var.name_prefix}-app-${each.key}", Tier = "app" }
}

resource "aws_subnet" "db" {
  for_each = local.az_index

  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(var.cidr, 8, 20 + each.value)

  tags = { Name = "${var.name_prefix}-db-${each.key}", Tier = "db" }
}

# -----------------------------------------------------------------------------
# Route table tầng PUBLIC: 0.0.0.0/0 → Internet Gateway
# Dùng chung 1 bảng cho mọi AZ (IGW không gắn với AZ nào).
# -----------------------------------------------------------------------------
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
  for_each = aws_subnet.public # lặp trên chính map subnet → key vẫn là tên AZ

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

# -----------------------------------------------------------------------------
# Route table tầng DB: KHÔNG có route 0.0.0.0/0 → RDS không ra/vào internet.
# Chỉ có route "local" (tự có) + route S3 qua gateway endpoint (endpoints.tf).
# Route table tầng APP nằm ở nat.tf vì phụ thuộc NAT.
# -----------------------------------------------------------------------------
resource "aws_route_table" "db" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name_prefix}-rt-db" }
}

resource "aws_route_table_association" "db" {
  for_each = aws_subnet.db

  subnet_id      = each.value.id
  route_table_id = aws_route_table.db.id
}
