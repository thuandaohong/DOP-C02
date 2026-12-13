# =============================================================================
# main.tf — ALB, 2 target group (blue/green), listener :80 chia theo trọng số
# -----------------------------------------------------------------------------
#   Internet ──:80──► ALB ──► listener ──┬─ weight 100 ─► TG blue  ─► ASG blue
#                                        └─ weight 0   ─► TG green ─► ASG green
#
# A5 (deploy blue/green) chỉ cần đổi 2 con số weight trên listener.
# =============================================================================

resource "aws_lb" "this" {
  name               = "${var.name_prefix}-alb"
  load_balancer_type = "application" # L7 (HTTP). "network" = NLB (L4, TCP/UDP, IP tĩnh)
  internal           = false         # internet-facing: có DNS public
  subnets            = var.public_subnet_ids
  security_groups    = [var.security_group_id]

  # Bỏ header HTTP không hợp lệ → chống HTTP request smuggling.
  # Security Hub control ELB.4 kiểm tra đúng cờ này.
  drop_invalid_header_fields = true

  access_logs {
    bucket  = aws_s3_bucket.logs.id
    prefix  = "alb" # log nằm ở s3://<bucket>/alb/AWSLogs/<account>/elasticloadbalancing/...
    enabled = true
  }

  # Khi bật access log, AWS ghi thử 1 file vào bucket NGAY lúc tạo ALB.
  # Bucket policy chưa có → tạo ALB lỗi "Access Denied". Nên phải chờ policy xong.
  depends_on = [aws_s3_bucket_policy.logs]
}

# Hai target group giống hệt nhau, chỉ khác tên.
# for_each trên set → địa chỉ trong state: aws_lb_target_group.this["blue"] / ["green"]
resource "aws_lb_target_group" "this" {
  for_each = toset(["blue", "green"])

  name     = "${var.name_prefix}-${each.key}" # shipfast-dev-blue
  vpc_id   = var.vpc_id
  port     = var.app_port
  protocol = "HTTP" # ALB → EC2 trong VPC đi HTTP thường (TLS kết thúc ở ALB khi có HTTPS)

  # instance: target là EC2 ID, ASG tự đăng ký/gỡ.
  # ip      : target là IP (bắt buộc cho ECS Fargate awsvpc, on-prem qua VPN).
  # lambda  : target là Lambda function.
  target_type = "instance"

  # Connection draining: target bị gỡ (scale in / deploy) vẫn được phục vụ nốt
  # request đang dở trong tối đa N giây, nhưng không nhận request mới.
  deregistration_delay = var.deregistration_delay

  health_check {
    path                = var.health_check_path
    matcher             = "200" # chỉ HTTP 200 mới tính là khoẻ
    interval            = 15    # giây giữa 2 lần kiểm tra
    timeout             = 5     # quá 5s không trả lời = lỗi
    healthy_threshold   = 2     # 2 lần OK liên tiếp  → healthy   (~30s)
    unhealthy_threshold = 3     # 3 lần lỗi liên tiếp → unhealthy (~45s)
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"
  # Production: thêm listener :443 (HTTPS) + certificate ACM, và :80 redirect sang 443.
  # Lab chưa có domain nên chỉ dùng :80.

  default_action {
    type = "forward"

    # forward có nhiều target_group = "weighted target groups".
    # Tỉ lệ traffic = weight / tổng weight. 100/0 → toàn bộ vào blue.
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
    # Sau khi tạo, workflow deploy (A5) sẽ đổi weight blue/green bằng AWS CLI.
    # Không ignore → lần `terraform apply` sau thấy "lệch" và GIẬT traffic về blue 100,
    # có thể chuyển traffic sang màu đang chạy bản cũ / đang tắt → sự cố.
    ignore_changes = [default_action]
  }
}

# -----------------------------------------------------------------------------
# A5: Rule theo header — smoke test màu idle TRƯỚC khi chuyển traffic thật
# -----------------------------------------------------------------------------
#   curl -H "X-Target-Color: green" http://<alb>/version  → luôn vào TG green
# Request KHÔNG có header → không khớp rule nào → rơi xuống default_action
# (forward có trọng số ở trên).
#
# Rule tĩnh: Terraform tạo 1 lần, script deploy không đụng tới.
# (Cách CodeDeploy ECS làm: test listener ở port riêng, vd :8080.)
# Lab chấp nhận ai biết header cũng gọi được màu idle; production: giá trị
# header bí mật, hoặc thêm điều kiện source_ip.
# -----------------------------------------------------------------------------
resource "aws_lb_listener_rule" "color_header" {
  for_each = aws_lb_target_group.this # key = "blue" / "green"

  listener_arn = aws_lb_listener.http.arn
  priority     = each.key == "blue" ? 10 : 20 # số NHỎ được xét TRƯỚC (1–50000)

  action {
    type             = "forward"
    target_group_arn = each.value.arn
  }

  condition {
    http_header {
      http_header_name = "X-Target-Color"
      values           = [each.key] # so khớp không phân biệt hoa thường, hỗ trợ wildcard * ?
    }
  }
}
