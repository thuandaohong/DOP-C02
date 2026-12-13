# =============================================================================
# security_groups.tf — Chuỗi security group ALB → app → DB
# -----------------------------------------------------------------------------
#   Internet ──80/443──► [alb-sg] ──app_port──► [app-sg] ──5432──► [db-sg]
#
# Nguyên tắc:
#   - Tham chiếu SG thay vì CIDR: "cho phép từ mọi thứ gắn alb-sg". ALB đổi IP
#     hay ASG thêm EC2 thì rule vẫn đúng, không phải sửa.
#   - SG là STATEFUL: cho chiều vào thì chiều trả lời tự được cho ra.
#   - DB không bao giờ có rule từ internet.
#
# Vì sao để ở envs/dev chứ không trong module VPC? Module VPC chỉ lo MẠNG (tái
# sử dụng cho mọi app); SG phụ thuộc ỨNG DỤNG (port 8000, Postgres...).
#
# Mỗi rule là một resource riêng (aws_vpc_security_group_*_rule) — cách
# khuyên dùng hiện nay: tránh vòng tham chiếu alb ↔ app và tránh Terraform
# "đánh nhau" với thay đổi tay như khi viết rule lồng trong aws_security_group.
#
# Cổng test 8080 cho blue/green sẽ thêm ở A5.
# =============================================================================

# =============================================================================
# ALB — nhận traffic từ internet
# =============================================================================
resource "aws_security_group" "alb" {
  name        = "${local.name_prefix}-alb-sg"
  description = "ALB - HTTP/HTTPS tu internet"
  vpc_id      = module.vpc.vpc_id

  tags = { Name = "${local.name_prefix}-alb-sg" }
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

# ALB chỉ được gửi tới app, đúng cổng app — không mở egress "tất cả".
resource "aws_vpc_security_group_egress_rule" "alb_to_app" {
  security_group_id            = aws_security_group.alb.id
  description                  = "Toi app"
  ip_protocol                  = "tcp"
  from_port                    = var.app_port
  to_port                      = var.app_port
  referenced_security_group_id = aws_security_group.app.id
}

# =============================================================================
# APP (EC2) — chỉ nhận từ ALB
# =============================================================================
resource "aws_security_group" "app" {
  name        = "${local.name_prefix}-app-sg"
  description = "EC2 app - chi nhan tu ALB"
  vpc_id      = module.vpc.vpc_id

  tags = { Name = "${local.name_prefix}-app-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "app_from_alb" {
  security_group_id            = aws_security_group.app.id
  description                  = "App port tu ALB"
  ip_protocol                  = "tcp"
  from_port                    = var.app_port
  to_port                      = var.app_port
  referenced_security_group_id = aws_security_group.alb.id
}

# App cần đi ra: ECR, SSM, Secrets Manager, CloudWatch, cập nhật OS (qua NAT)
# và tới RDS (trong VPC). Không có SSH (port 22) — quản lý bằng SSM.
resource "aws_vpc_security_group_egress_rule" "app_all" {
  security_group_id = aws_security_group.app.id
  description       = "Ra ngoai qua NAT va toi RDS"
  ip_protocol       = "-1" # mọi giao thức, mọi cổng
  cidr_ipv4         = "0.0.0.0/0"
}

# =============================================================================
# DB (RDS) — chỉ nhận từ app
# =============================================================================
resource "aws_security_group" "db" {
  name        = "${local.name_prefix}-db-sg"
  description = "RDS Postgres - chi nhan tu app"
  vpc_id      = module.vpc.vpc_id

  tags = { Name = "${local.name_prefix}-db-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "db_from_app" {
  security_group_id            = aws_security_group.db.id
  description                  = "Postgres tu app"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.app.id
}

# db-sg KHÔNG có egress rule: RDS chỉ trả lời kết nối (SG stateful lo chiều
# trả về), không bao giờ tự gọi ra ngoài.
