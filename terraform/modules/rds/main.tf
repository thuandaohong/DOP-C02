# =============================================================================
# main.tf — DB subnet group + RDS PostgreSQL
# -----------------------------------------------------------------------------
# Bảo mật nhiều lớp:
#   mạng   : db subnet không có route internet + publicly_accessible = false
#   SG     : db-sg chỉ nhận 5432 từ app-sg
#   dữ liệu: storage_encrypted (KMS key aws/rds)
#   bí mật : mật khẩu do RDS sinh, nằm trong Secrets Manager, KHÔNG có trong state
# =============================================================================

# RDS cần danh sách subnet được phép đặt instance (bắt buộc phủ ≥ 2 AZ,
# kể cả khi multi_az = false — để sau này bật Multi-AZ/failover có chỗ đặt standby).
resource "aws_db_subnet_group" "this" {
  name       = "${var.name_prefix}-db"
  subnet_ids = var.db_subnet_ids
}

resource "aws_db_instance" "this" {
  identifier     = "${var.name_prefix}-postgres" # tên instance, xuất hiện trong endpoint DNS
  engine         = "postgres"
  engine_version = var.engine_version
  instance_class = var.instance_class

  db_name  = var.db_name
  username = var.username

  # ---------------------------------------------------------------------------
  # Mật khẩu: RDS tự sinh và cất vào Secrets Manager.
  #   - Secret dạng JSON {"username": "...", "password": "..."}
  #   - Có rotation sẵn (mặc định 7 ngày) do RDS điều khiển
  #   - Terraform chỉ biết ARN của secret → mật khẩu KHÔNG lọt vào tfstate
  # Cách cũ (password = var.db_password) → mật khẩu nằm PLAINTEXT trong state.
  # ---------------------------------------------------------------------------
  manage_master_user_password = true

  # ---------------------------------------------------------------------------
  # Storage: gp3, mã hoá, auto scaling 20 → tối đa 50 GB
  # Storage auto scaling: khi còn < 10% trống (kéo dài ≥ 5 phút), RDS tự nới,
  # không downtime. (exam guide task 4.3)
  # ---------------------------------------------------------------------------
  allocated_storage     = var.allocated_storage
  max_allocated_storage = var.max_allocated_storage
  storage_type          = "gp3"
  storage_encrypted     = true # chỉ bật được LÚC TẠO; DB đã tạo không mã hoá → phải snapshot + copy có mã hoá + restore

  # Mạng
  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [var.security_group_id]
  publicly_accessible    = false
  multi_az               = var.multi_az

  # Vận hành
  backup_retention_period    = var.backup_retention_days
  auto_minor_version_upgrade = true # vá bảo mật minor tự động trong maintenance window
  deletion_protection        = var.deletion_protection

  # Snapshot cuối khi xoá DB (tương đương DeletionPolicy: Snapshot của CloudFormation — B5).
  # Lab: bỏ qua. Production: false → RDS chụp snapshot tên dưới đây trước khi xoá
  # (snapshot tay giữ tới khi tự xoá; trùng tên lần sau thì xoá thất bại).
  skip_final_snapshot       = var.skip_final_snapshot
  final_snapshot_identifier = var.skip_final_snapshot ? null : "${var.name_prefix}-postgres-final"
  copy_tags_to_snapshot     = true # snapshot mang tag → lọc chi phí theo project được

  # A6: log Postgres (lỗi, query chậm...) → CloudWatch Logs /aws/rds/instance/<id>/postgresql
  enabled_cloudwatch_logs_exports = ["postgresql"]

  # Lab: áp thay đổi (đổi instance class...) ngay lập tức.
  # Production thường để false → thay đổi chờ maintenance window, tránh restart giờ cao điểm.
  apply_immediately = true
}
