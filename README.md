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
