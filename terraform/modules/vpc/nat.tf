# =============================================================================
# nat.tf — NAT Gateway + route table tầng APP
# -----------------------------------------------------------------------------
# NAT cho máy trong private subnet ĐI RA internet (kéo image, cập nhật OS,
# gọi API AWS), nhưng internet KHÔNG gọi VÀO được.
#
# NAT Gateway là tài nguyên theo AZ:
#   single_nat_gateway = true   app-1a ─┐
#                               app-1b ─┴─► NAT-1a   (AZ 1a chết → cả 2 mất internet)
#   single_nat_gateway = false  app-1a ──► NAT-1a
#                               app-1b ──► NAT-1b    (mỗi AZ độc lập — production)
#
# 💰 NAT tính tiền theo GIỜ (~$0.045) + theo GB (~$0.045). Destroy cuối buổi!
# =============================================================================

locals {
  # AZ nào đặt NAT: single → chỉ AZ đầu tiên; HA → mọi AZ.
  # Cú pháp { (expr) = value }: ngoặc tròn để dùng biểu thức làm key của map.
  nat_azs = var.single_nat_gateway ? { (local.azs[0]) = 0 } : local.az_index
}

# Elastic IP: IP public cố định của NAT. Mọi traffic từ private subnet ra
# internet đều mang IP này (hữu ích khi bên thứ 3 cần whitelist IP của bạn).
resource "aws_eip" "nat" {
  for_each = local.nat_azs

  domain = "vpc"
  tags   = { Name = "${var.name_prefix}-nat-eip-${each.key}" }
}

resource "aws_nat_gateway" "this" {
  for_each = local.nat_azs

  allocation_id = aws_eip.nat[each.key].id
  # NAT phải nằm ở PUBLIC subnet (có route ra IGW) mới ra được internet.
  subnet_id = aws_subnet.public[each.key].id

  tags = { Name = "${var.name_prefix}-nat-${each.key}" }

  # IGW phải có trước, nếu không NAT tạo xong cũng không ra được internet.
  depends_on = [aws_internet_gateway.this]
}

# -----------------------------------------------------------------------------
# Route table tầng APP: mỗi AZ một bảng riêng để trỏ tới NAT CÙNG AZ (khi HA)
# → vừa chịu lỗi theo AZ, vừa tránh phí traffic chéo AZ.
# Khi single NAT: cả hai bảng đều trỏ về NAT duy nhất.
# -----------------------------------------------------------------------------
resource "aws_route_table" "app" {
  for_each = local.az_index

  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name_prefix}-rt-app-${each.key}" }
}

resource "aws_route" "app_nat" {
  for_each = local.az_index

  route_table_id         = aws_route_table.app[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id = (
    var.single_nat_gateway
    ? aws_nat_gateway.this[local.azs[0]].id # tất cả về NAT của AZ đầu
    : aws_nat_gateway.this[each.key].id     # NAT cùng AZ
  )
}

resource "aws_route_table_association" "app" {
  for_each = aws_subnet.app

  subnet_id      = each.value.id
  route_table_id = aws_route_table.app[each.key].id
}
