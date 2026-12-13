# ShipFast

REST API nhỏ (FastAPI + Postgres), dùng làm "hàng" để học DevOps trên AWS. Plan học: [docs/STUDY_PLAN.md](docs/STUDY_PLAN.md).

## Endpoints

| Method | Path | Mô tả |
|---|---|---|
| GET | `/health` | Liveness, không kiểm tra DB (ALB health check dùng endpoint này) |
| GET | `/ready` | Readiness, có kiểm tra DB (trả 503 nếu DB lỗi) |
| GET | `/version` | Trả về `APP_VERSION` (git SHA), dùng để kiểm tra blue/green |
| GET | `/items?limit=50` | Liệt kê item |
| POST | `/items` | Tạo item `{"name": "..."}` |

## Chạy local

```bash
docker compose up -d --build
curl localhost:8000/health
docker compose down        # thêm -v để xoá luôn dữ liệu DB
```

## Test + lint

```bash
docker build --target test app/        # ruff + pytest, build fail nếu test fail
```

## Build image production

```bash
docker build --target runtime --build-arg APP_VERSION=$(git rev-parse --short HEAD) -t shipfast app/
```

## Config (biến môi trường)

| Biến | Mặc định |
|---|---|
| `APP_VERSION` | `dev` |
| `LOG_LEVEL` | `INFO` |
| `DB_HOST` / `DB_PORT` / `DB_NAME` / `DB_USER` / `DB_PASSWORD` | `localhost` / `5432` / `shipfast` / `shipfast` / rỗng |

## Vận hành môi trường dev (runbook)

Hướng dẫn chi tiết từng phần: [docs/labs/](docs/labs/) (A01–A06).

### Kiến trúc

```
Internet ──:80──► ALB (public subnet ×2, WAF tuỳ chọn)
                   ├─ forward có trọng số ─► TG blue  ─► ASG blue  (EC2 t4g, private subnet ×2)
                   └─                      ─► TG green ─► ASG green (0 máy khi không deploy)
EC2 ──► RDS Postgres 16 (db subnet, mật khẩu ở Secrets Manager)
EC2 ──NAT──► ECR, SSM, Secrets Manager, CloudWatch      Vào máy: SSM Session Manager (không SSH)
Alarm / EventBridge / Budget ──► SNS shipfast-alerts ──► email
```

### Dựng / tắt

| Việc | Cách |
|---|---|
| Dựng | Merge PR đổi `terraform/**` → duyệt job `apply` (workflow **terraform**); hoặc `terraform apply` ở `terraform/envs/dev` |
| Tắt | Actions → **destroy** → gõ `destroy-dev` → duyệt; hoặc `AWS_PROFILE=shipfast-dev scripts/teardown.sh` |

⚠️ `terraform destroy` chạy tay sẽ **lỗi** vì RDS bật deletion protection — dùng `teardown.sh`.

### Deploy

- **Tự động:** merge PR đổi `app/**` → `ci` push image `shipfast:<sha7>` → `deploy` (duyệt) → blue/green 10% → 50% → 100%, mỗi bước ủ 3 phút theo dõi alarm.
- **Tay:** Actions → **deploy** → `image_tag` = SHA 7 ký tự đã có trong ECR.
- **Trạng thái:** `AWS_PROFILE=shipfast-dev scripts/bluegreen.sh status` (cần `jq`).

### Rollback

| Tình huống | Làm |
|---|---|
| Deploy đang chạy, alarm kêu | Tự động: traffic về màu cũ, màu mới về 0 máy |
| Trong 15 phút sau deploy | Actions → **rollback** (tức thì, chỉ đổi trọng số) |
| Sau 15 phút (màu cũ đã tắt) | Actions → **deploy** với tag cũ: `aws ssm get-parameter --name /shipfast/dev/<màu cũ>/image_tag` |

### Khi nhận email cảnh báo

| Alarm | Ý nghĩa | Làm gì trước |
|---|---|---|
| `shipfast-dev-user-facing` | Người dùng đang bị lỗi hoặc chậm | Dashboard: lỗi ở màu nào? Vừa deploy → **rollback**. Widget Logs Insights: request nào lỗi |
| `shipfast-dev-rds-cpu` | DB quá tải kéo dài | Log Postgres (`/aws/rds/instance/shipfast-dev-postgres/postgresql`): query chậm |
| `shipfast-dev-rds-free-storage` | DB sắp đầy | Storage autoscaling (tối đa 50 GB) đã nới chưa; tìm bảng phình |
| `shipfast-dev-<màu>-memory` | RAM EC2 > 85% | SSM vào máy: `sudo docker stats`; rò bộ nhớ → deploy bản sửa |
| `… Instance Launch Unsuccessful` | ASG không tạo được máy | EC2 → Auto Scaling Groups → tab **Activity**: quyền, AMI, capacity, quota |
| Budget | Chi phí vượt 80% / dự báo vượt 100% | Chạy **destroy**; Cost Explorer lọc theo tag `Project` |

### Link

- Dashboard: `terraform -chdir=terraform/envs/dev output -raw dashboard_url`
- Log app: CloudWatch Logs `/shipfast/dev/app`
- Vào máy: `aws ssm start-session --target <instance-id>`
