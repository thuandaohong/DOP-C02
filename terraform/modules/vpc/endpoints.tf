# =============================================================================
# endpoints.tf — S3 Gateway Endpoint
# -----------------------------------------------------------------------------
# Gateway endpoint (chỉ có cho S3 và DynamoDB) = AWS thêm một route
#   "prefix list của S3 (pl-xxxx) → vpce-xxxx"
# vào các route table được chọn. Traffic tới S3 đi thẳng trong mạng AWS,
# KHÔNG qua NAT → không mất phí NAT theo GB. Bản thân endpoint MIỄN PHÍ,
# không cần security group.
#
# Vì sao quan trọng với ShipFast: layer của image ECR lưu trên S3, gói yum
# của Amazon Linux cũng trên S3 → kéo image/cập nhật OS không tốn phí NAT.
#
# So sánh: Interface endpoint (PrivateLink) cho SSM, ECR API, Logs... là một
# ENI có IP private trong subnet, tốn ~$7/tháng/AZ mỗi endpoint, cần SG 443.
# Lab dùng NAT thay vì interface endpoint vì rẻ hơn khi cần nhiều service.
# =============================================================================

data "aws_region" "current" {}

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${data.aws_region.current.region}.s3"
  vpc_endpoint_type = "Gateway"

  # Gắn vào route table của tầng app (mọi AZ) và tầng db.
  # Tầng public không cần: ở đó chỉ có ALB và NAT.
  route_table_ids = concat(
    [for rt in aws_route_table.app : rt.id],
    [aws_route_table.db.id],
  )

  tags = { Name = "${var.name_prefix}-vpce-s3" }
}
