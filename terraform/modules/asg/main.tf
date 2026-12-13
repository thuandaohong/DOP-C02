# =============================================================================
# main.tf — Launch template + Auto Scaling Group cho MỘT màu
# -----------------------------------------------------------------------------
#   Launch template = "khuôn" tạo EC2 (AMI, loại máy, role, SG, user data, IMDS)
#   ASG             = giữ đúng N máy từ khuôn đó, rải nhiều AZ, máy hỏng thì thay
# =============================================================================

# AMI Amazon Linux 2023 arm64 mới nhất. AWS công bố ID AMI qua SSM PUBLIC
# parameter → không hard-code ami-xxxx (mỗi region một ID, và đổi theo bản vá).
# Lưu ý: AMI mới ra → plan thấy launch template đổi → version mới (không tự thay máy cũ).
data "aws_ssm_parameter" "al2023_arm64" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

# A6: đọc default_tags của provider (Project, Env, Owner, CostCenter...).
# default_tags chỉ gắn lên tài nguyên TERRAFORM tạo (launch template, ASG...);
# EC2/EBS do ASG tạo ra thì KHÔNG tự có → phải ghép vào tag_specifications.
data "aws_default_tags" "this" {}

locals {
  name = "${var.name_prefix}-${var.color}" # shipfast-dev-blue

  # Tag cho EC2 + EBS: tag mặc định + Name/Color riêng của màu
  instance_tags = merge(data.aws_default_tags.this.tags, { Name = local.name, Color = var.color })
}

resource "aws_launch_template" "this" {
  # name_prefix: AWS thêm hậu tố ngẫu nhiên → không đụng tên khi phải tạo lại
  name_prefix   = "${local.name}-"
  image_id      = data.aws_ssm_parameter.al2023_arm64.value
  instance_type = var.instance_type
  # Không có key_name: KHÔNG dùng SSH key. Vào máy bằng Session Manager.

  iam_instance_profile {
    name = var.instance_profile_name
  }

  vpc_security_group_ids = [var.security_group_id]

  metadata_options {
    http_endpoint = "enabled"
    # required = BẮT BUỘC IMDSv2: phải PUT lấy token trước rồi mới GET metadata.
    # Chặn kiểu tấn công SSRF (lừa app gọi http://169.254.169.254/... để lấy credential).
    http_tokens = "required"
    # Số "bước nhảy" mạng tối đa của response token. Mặc định 1 = chỉ process trên host.
    # Container sau Docker bridge cách thêm 1 hop → cần 2 nếu app trong container gọi IMDS.
    http_put_response_hop_limit = 2
  }

  block_device_mappings {
    device_name = "/dev/xvda" # root volume của AL2023
    ebs {
      volume_size           = 10
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true # EC2 bị ASG xoá → xoá luôn ổ đĩa (máy "gia súc", không phải "thú cưng")
    }
  }

  # templatefile(): đọc file .tftpl, thay $${...} bằng giá trị trong map.
  # merge(): ghép biến từ nơi gọi + 2 biến module tự tính.
  # base64encode(): launch template yêu cầu user data dạng base64.
  user_data = base64encode(templatefile("${path.module}/user_data.sh.tftpl", merge(
    var.user_data_vars,
    {
      color = var.color
      # "0217....dkr.ecr.us-east-1.amazonaws.com/shipfast" → lấy phần trước dấu "/"
      ecr_registry = split("/", var.user_data_vars.ecr_repo_url)[0]
    }
  )))

  # Tag gắn lên EC2 và EBS do template tạo ra (A6: gồm cả default_tags,
  # để lọc chi phí theo Project/Owner/CostCenter và để teardown.sh tìm máy sót)
  tag_specifications {
    resource_type = "instance"
    tags          = local.instance_tags
  }

  tag_specifications {
    resource_type = "volume"
    tags          = local.instance_tags
  }

  # Mỗi lần sửa template → version mới, và đặt luôn làm "default"
  update_default_version = true
}

resource "aws_autoscaling_group" "this" {
  name = local.name

  # 2 subnet app ở 2 AZ → ASG rải máy đều; 1 AZ chết thì tạo bù ở AZ còn lại
  vpc_zone_identifier = var.subnet_ids
  min_size            = var.min_size
  max_size            = var.max_size
  desired_capacity    = var.desired_capacity

  # ASG tự register EC2 mới vào TG và deregister EC2 sắp bị xoá
  target_group_arns = [var.target_group_arn]

  # ---------------------------------------------------------------------------
  # health_check_type:
  #   "EC2" (mặc định) — chỉ thay máy khi EC2 status check lỗi (máy chết/treo)
  #   "ELB"            — thay máy cả khi ALB báo unhealthy (APP chết dù máy còn sống)
  # grace period: thời gian "miễn chấm điểm" sau khi máy bật. Ngắn hơn thời gian
  #   user data chạy → máy bị thay liên tục, không bao giờ lên được (lỗi kinh điển).
  # ---------------------------------------------------------------------------
  health_check_type         = "ELB"
  health_check_grace_period = var.health_check_grace_period

  launch_template {
    id = aws_launch_template.this.id
    # Dùng version mới nhất. Lưu ý: đổi template KHÔNG tự thay máy đang chạy —
    # chỉ máy tạo SAU mới dùng bản mới (muốn thay hết: instance refresh, hoặc blue/green A5).
    version = aws_launch_template.this.latest_version
  }

  # Chờ tối đa bao lâu để ASG đạt desired khi apply. "0" = không chờ.
  # Để mặc định (10m) → apply báo lỗi nếu EC2 không lên được, phát hiện sớm.
  wait_for_capacity_timeout = "10m"

  tag {
    key                 = "Color"
    value               = var.color
    propagate_at_launch = true
  }

  lifecycle {
    # A5: workflow deploy scale màu mới lên N, màu cũ về 0.
    # Không ignore → apply sau sẽ ép desired về giá trị trong code.
    ignore_changes = [desired_capacity]
  }
}
