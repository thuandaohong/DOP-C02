# =============================================================================
# terraform.tfvars — Giá trị biến cho envs/dev (Terraform TỰ nạp file tên này)
# -----------------------------------------------------------------------------
# Có file này thì CI (và bạn) chạy `terraform plan` không cần gõ -var.
# Chỉ chứa giá trị KHÔNG bí mật → commit được. Bí mật để ở Secrets Manager.
# =============================================================================

# Tag image ĐÃ CÓ trong ECR (git SHA 7 ký tự). Chỉ dùng lúc TẠO SSM parameter
# /shipfast/dev/<color>/image_tag lần đầu; sau đó ignore_changes, A5 điều khiển.
# ⚠️ Sau khi push image bằng tay ở A3 (Phần 2.3), sửa giá trị này cho khớp tag đã push.
initial_image_tag = "9723f3b"
