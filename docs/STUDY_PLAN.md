# ShipFast — Plan học chi tiết AWS DevOps Pro (DOP-C02)

> Tài liệu gốc: "AWS DevOps Pro (DOP-C02) — Lab Plan" (27/11/2026).
> Bản này chia nhỏ thành **48 buổi**: B1–B37 bám đề thi, cộng 6 buổi A1–A6 của Phase 0a (Terraform + GitHub Actions) và 5 buổi C1–C5 của Phase 0b (ShipFast v2: login, S3, Redis, xử lý nền). Sau khi thi: lộ trình hướng Nhật J1–J4 (bảo mật, FinOps, thiết kế, AIOps, tiếng Nhật, ứng tuyển), Phase 9 (Master Backend) và mini-lab EKS. Mỗi buổi có mục tiêu, việc cần làm, file đầu ra, kiến thức cần nhớ cho đề thi và bước dọn dẹp.

## 0. Nhịp học & lịch tổng

**Nhịp học: 2 buổi/tuần × ~2–2,5h = ~4,5h/tuần** (nằm trong giới hạn <5h).

| Gợi ý | Thời gian |
|---|---|
| Buổi A (trong tuần, ví dụ tối thứ 4) | 2h, làm lab |
| Buổi B (cuối tuần) | 2,5h, làm lab + ghi chú |
| Hằng ngày (không bắt buộc) | 10 phút flashcard (Anki) các chữ in đậm trong mục "Nhớ cho đề" |

**Quy tắc mỗi buổi**
1. 10 phút đầu: đọc lại `notes/` của buổi trước.
2. Làm lab, **mọi thứ đều viết bằng CloudFormation** (trừ khi buổi đó ghi rõ là bấm Console).
3. 15 phút cuối: viết `notes/Bxx.md` (đã làm gì, lỗi gặp phải, 3–5 ý cần nhớ cho đề) rồi commit.
4. Chạy `scripts/teardown.sh`, rồi kiểm tra Billing / Cost Explorer.

**Lịch dự kiến (bắt đầu tuần 07/12/2026, thi khoảng cuối tháng 5/2027)**

| Tuần | Từ ngày | Buổi | Phase |
|---|---|---|---|
| W1 | 07/12 | B1–B2 | Phase 0: Nền |
| W2 | 14/12 | A1–A2 | **Phase 0a: Terraform + GitHub Actions** |
| W3 | 21/12 | A3–A4 | Phase 0a |
| W4 | 28/12 | A5–A6 | Phase 0a |
| W5 | 04/01 | C1–C2 | **Phase 0b: ShipFast v2** |
| W6 | 11/01 | C3–C4 | Phase 0b |
| W7 | 18/01 | C5 + B3 | Phase 0b → Phase 1: IaC |
| W8 | 25/01 | B4–B5 | Phase 1 |
| W9 | 01/02 | Tuần đệm Tết (Tết âm lịch rơi vào 06/02/2027), chỉ ôn flashcard | — |
| W10 | 08/02 | B6–B7 | Phase 1 |
| W11 | 15/02 | B8–B9 | Phase 2: CI/CD |
| W12 | 22/02 | B10–B11 | Phase 2 |
| W13 | 01/03 | B12–B13 | Phase 2 |
| W14 | 08/03 | B14–B15 | Phase 2 → Phase 3: Resilient |
| W15 | 15/03 | B16–B17 | Phase 3 |
| W16 | 22/03 | B18–B19 | Phase 3 → Phase 4: Monitoring |
| W17 | 29/03 | B20–B21 (+ ôn lý thuyết B22) | Phase 4 |
| W18 | 05/04 | B23–B24 | Phase 5: Incident |
| W19 | 12/04 | B25–B26 | Phase 5 |
| W20 | 19/04 | B27–B28 | Phase 6: Security |
| W21 | 26/04 | B29–B30 | Phase 6 |
| W22 | 03/05 | B31–B32 | Phase 6 → Capstone |
| W23 | 10/05 | B33–B34 | Phase 7: Capstone |
| W24 | 17/05 | B35–B36 | Phase 8: Ôn thi |
| W25 | 24/05 | B37 + đệm | Phase 8 |
| W26 | 31/05 | **THI** | — |

> **Phase 0b lùi lịch thi 2 tuần** (17/05 → 31/05/2027): 5 buổi C1–C5, trừ đi B22 (X-Ray) đã làm thực hành ở C5 nên chỉ còn ôn lý thuyết. Hai tuần ôn cuối giữ nguyên.

> Phase 0a và 0b **không có trong đề**, nhưng là kỹ năng đi làm thật. Nó cũng giúp bạn hiểu CodeDeploy tự động hoá những gì, vì ở 0a bạn sẽ tự tay làm blue/green.
>
> Bị trễ thì **không cắt Phase 2 và Phase 6** (chiếm 22% và 17% đề). Mục nên rút gọn trước: B18 (Beanstalk, chỉ đọc lý thuyết); C5 (CloudFront + tracing) có thể bỏ phần CloudFront.

---

## 1. Cấu trúc repo

```
devops/
├── app/                     # ShipFast REST API (FastAPI)
│   ├── src/  tests/  Dockerfile  requirements.txt
├── infra/
│   ├── cfn/                 # nested stacks: main.yaml, network.yaml, ecs.yaml, alb.yaml, rds.yaml
│   ├── stacksets/           # baseline đa account
│   ├── pipeline/            # pipeline.yaml, cross-account-roles.yaml, kms.yaml
│   ├── ec2/                 # image-builder.yaml, asg-codedeploy.yaml
│   ├── lambda/              # SAM template (canary)
│   ├── monitoring/          # alarms.yaml, dashboard.yaml, logging.yaml
│   ├── incident/            # eventbridge-remediation.yaml, ssm-automation.yaml, stepfunctions.yaml
│   └── security/            # scp/, config-rules.yaml, guardduty-securityhub.yaml, kms.yaml
├── terraform/               # Phase 0a
│   ├── bootstrap/           # S3 bucket chứa state + IAM OIDC role cho GitHub Actions
│   ├── modules/             # vpc/, alb/, asg/, rds/, ecr/, monitoring/
│   └── envs/dev/            # main.tf, backend.tf, variables.tf, terraform.tfvars
├── .github/workflows/       # Phase 0a: ci.yml, terraform.yml, deploy-bluegreen.yml, destroy.yml
├── buildspec.yml  appspec.yaml  taskdef.json
├── scripts/                 # deploy.sh, teardown.sh
├── notes/                   # B01.md … B37.md + cheatsheet.md
└── docs/STUDY_PLAN.md
```

## 2. Kiểm soát chi phí (đọc trước khi bắt đầu)

| Tài nguyên tốn tiền | Cách tiết kiệm |
|---|---|
| NAT Gateway (~$32/tháng nếu để chạy suốt) | Môi trường dev: cho Fargate chạy ở public subnet + SG chặt, hoặc dùng VPC endpoint (ECR, Logs, S3). Chỉ bật NAT ở buổi cần |
| ALB (~$16/tháng) | Xoá stack sau mỗi buổi |
| RDS | `db.t4g.micro`; chỉ bật Multi-AZ ở B15 rồi tắt |
| GuardDuty / Security Hub / Inspector / Config | Bật ở Phase 6, tắt sau khi học xong (có 30 ngày dùng thử) |
| Org trail CloudTrail | Trail quản lý đầu tiên miễn phí; data events thì tốn tiền |

- **B2 bắt buộc:** tạo AWS Budgets với ngưỡng $20 và $50, gửi cảnh báo qua email.
- Phase 0a: EC2 ở private subnet cần đường ra internet để kéo image từ ECR. Dùng **1 NAT Gateway** (bản production thật thì 1 NAT mỗi AZ). Interface endpoint tính tiền theo từng endpoint × AZ, nên với lab thì NAT rẻ hơn. Cuối mỗi buổi chạy `terraform destroy`, **nhưng giữ lại** `bootstrap/` (state bucket + OIDC role) vì gần như không tốn tiền.
- Ước tính: **~$15–40/tháng** nếu teardown đều đặn.

---

## Phase 0 — Scaffold + Organizations (W1)

### B1 · ShipFast app + Docker
- **Làm:** API FastAPI gồm `GET /health`, `GET /items`, `POST /items` (dùng Postgres qua biến `DB_*`), `GET /version` (trả về git SHA, để kiểm tra blue/green). Viết pytest, Dockerfile multi-stage chạy user non-root, docker-compose kèm Postgres để chạy local. Push lên GitHub.
- **Đầu ra:** `app/`, `docker-compose.yml`, README.
- **Xong khi:** chạy `docker compose up` rồi `curl /health` trả về OK.

### B2 · Organizations + truy cập
- **Hướng dẫn từng bước:** [labs/B02-organizations.md](labs/B02-organizations.md)
- **Làm:**
  - Bật Organizations ở account management.
  - Tạo OU `Workloads/Dev` và `Workloads/Prod`, mỗi OU một account.
  - Bật IAM Identity Center, tạo permission set `AdministratorAccess`, cấu hình `aws configure sso` với 3 profile.
  - Tạo Budgets.
  - Bật MFA cho root, không dùng access key của root.
- **Nhớ cho đề:** management account **không bị SCP tác động**; consolidated billing; role `OrganizationAccountAccessRole`.
- **Đầu ra:** `notes/B02.md` ghi account ID và tên profile (không commit secret).

---

## Phase 0a — Deploy kiểu production bằng Terraform + GitHub Actions (W2–W4 · 6 buổi)

**Mục tiêu:** đưa ShipFast lên account **dev** với hạ tầng giống production thật. Toàn bộ là Terraform, CI/CD dùng GitHub Actions, deploy theo kiểu **blue/green tự làm**. Phase này không có trong đề thi.

**Kiến trúc đích**

```
Internet
   │
[ALB] (public subnet, 2 AZ)  ── listener :80/:443 ── forward có trọng số
   │                                 ├── TG-blue  → ASG-blue  (EC2, private subnet, 2 AZ)
   │                                 └── TG-green → ASG-green (EC2, private subnet, 2 AZ)
   │
[NAT GW] ← EC2 ra internet (kéo image từ ECR, cập nhật OS)
[RDS Postgres] (private DB subnet) ← chỉ SG của EC2 được vào :5432
EC2: không có SSH, không public IP; quản lý qua SSM Session Manager
```

### A1 · Terraform nền + remote state + OIDC
- **Hướng dẫn từng bước:** [labs/A01-terraform-bootstrap.md](labs/A01-terraform-bootstrap.md)
- **Làm:**
  - Học nhanh Terraform: provider, resource, variable, output, `locals`, module, `for_each` / `count`, data source; workflow `init / plan / apply / destroy`.
  - Thư mục `terraform/bootstrap/` (apply một lần bằng tay):
    - S3 bucket chứa state (versioning, mã hoá, chặn public access).
    - Khoá state bằng **S3 native locking** (`use_lockfile = true`, từ Terraform 1.10, không cần DynamoDB nữa).
    - **IAM OIDC provider cho GitHub** + role `gha-shipfast-dev`, trust chỉ cho `repo:<user>/<repo>:ref:refs/heads/main` và environment `dev`.
  - `terraform/envs/dev/backend.tf` trỏ vào state bucket.
- **Nhớ:** state chứa secret, nên phải mã hoá và giới hạn quyền đọc; **không bao giờ dùng access key dài hạn trong GitHub**, chỉ dùng OIDC.
- **Xong khi:** từ máy local, `terraform plan` ở `envs/dev` chạy được với remote backend.

### A2 · Module VPC + security groups
- **Hướng dẫn từng bước:** [labs/A02-vpc.md](labs/A02-vpc.md)
- **Làm:** `modules/vpc` tự viết (không dùng module có sẵn, để hiểu từng resource):
  - VPC `10.0.0.0/16`, 2 AZ, mỗi AZ có 3 tầng subnet: **public** (ALB, NAT), **private-app** (EC2), **private-db** (RDS).
  - IGW, 1 NAT Gateway (biến `single_nat = true`; production thì `false` để có 1 NAT mỗi AZ), route table cho từng tầng.
  - **S3 Gateway endpoint** (miễn phí), **VPC Flow Logs** → CloudWatch Logs.
  - Security group theo chuỗi: `alb-sg` (80/443 từ internet) → `app-sg` (cổng app, chỉ từ `alb-sg`) → `db-sg` (5432, chỉ từ `app-sg`).
- **Nhớ:** SG tham chiếu SG thay vì CIDR; NACL để mặc định; vì sao production cần NAT ở mỗi AZ (nếu AZ chứa NAT chết thì AZ còn lại mất đường ra internet).

### A3 · ALB + ASG + RDS: app chạy được
- **Hướng dẫn từng bước:** [labs/A03-alb-asg-rds.md](labs/A03-alb-asg-rds.md)
- **Làm:**
  - ECR đặt ở `bootstrap/` (sống lâu, không mất image khi destroy `envs/dev`): repo immutable, scan on push, lifecycle giữ 20 image.
  - `modules/rds`: Postgres `db.t4g.micro`, DB subnet group, mật khẩu do RDS quản lý trong **Secrets Manager** (`manage_master_user_password`).
  - `modules/alb`: ALB, **2 target group (blue, green)**, health check `/health`, access logs → S3. Nếu có domain thì thêm ACM + Route 53 + redirect 80→443; không có thì dùng HTTP.
  - `modules/asg` (gọi 2 lần: blue và green):
    - Launch template dùng AMI Amazon Linux 2023 (lấy từ SSM public parameter), IMDSv2 bắt buộc, không có key pair.
    - Instance profile: `AmazonSSMManagedInstanceCore`, quyền pull ECR, quyền đọc secret DB, CloudWatch Agent.
    - User data: cài Docker, đọc tag image từ **SSM Parameter `/shipfast/dev/<color>/image_tag`**, chạy container, lấy secret DB rồi truyền vào bằng biến môi trường.
    - ASG chạy ở 2 private subnet, `health_check_type = "ELB"`, gắn vào target group tương ứng.
  - Push image đầu tiên bằng tay, chỉ bật blue (`desired = 2`), green để `desired = 0`.
- **Xong khi:** `curl http://<alb-dns>/health` trả OK; vào được EC2 bằng `aws ssm start-session`; app ghi và đọc được dữ liệu từ RDS.

### A4 · GitHub Actions: CI + Terraform pipeline
- **Hướng dẫn từng bước:** [labs/A04-github-actions.md](labs/A04-github-actions.md)
- **Làm:**
  - Thêm role OIDC thứ 3 `gha-shipfast-ecr-push` (trust `ref:refs/heads/main`, chỉ push repo `shipfast`) ở bootstrap.
  - `ci.yml` (chạy khi mở PR hoặc push): lint (ruff), pytest, `docker build` arm64 trên runner `ubuntu-24.04-arm`, quét image bằng **Trivy**. Khi merge vào `main`: dùng OIDC (`aws-actions/configure-aws-credentials`), push image lên ECR với tag là **git SHA**.
  - `terraform.yml`:
    - Khi mở PR có thay đổi `terraform/**`: chạy `fmt -check`, `validate`, **tflint**, **checkov / tfsec**, rồi `plan` và comment kết quả plan vào PR.
    - Khi merge: `apply`, chạy trong GitHub **environment `dev`** (có required reviewer = bạn, tương đương manual approval).
  - Ruleset bảo vệ `main`: cấm push thẳng và force push, bắt buộc đi qua PR (không bắt buộc status check vì workflow có `paths:`, xem hướng dẫn 4.3).
- **Nhớ:** tách **CI** (build artifact) khỏi **CD** (deploy); dùng `concurrency` để tránh 2 lần apply chạy cùng lúc; artifact bất biến (cùng một image SHA chạy ở mọi môi trường).

### A5 · Blue/green deploy tự làm
- **Hướng dẫn từng bước:** [labs/A05-blue-green.md](labs/A05-blue-green.md)
- **Làm:** logic trong `scripts/bluegreen.sh` (chạy được từ laptop), workflow `deploy-bluegreen.yml` + `rollback.yml`, kích hoạt sau khi CI push image xong (hoặc chạy tay qua `workflow_dispatch` với input `image_tag`):
  1. Đọc màu đang active (lưu ở SSM Parameter `/shipfast/dev/active_color`) → màu kia là màu **idle**.
  2. Ghi `image_tag` mới vào parameter của màu idle, rồi scale ASG idle lên `desired = 2` (hoặc chạy **instance refresh** nếu ASG idle đang chạy).
  3. Chờ target group idle **healthy**, rồi smoke test qua **listener rule theo header** `X-Target-Color: <màu>` (thay cho test listener :8080: không mở thêm port, rule tĩnh do Terraform quản lý) bằng `/health`, `/ready`, `/version`.
  4. Chuyển traffic dần bằng **weighted forward** trên listener: 10% → ủ 3 phút (tạo traffic giả, theo dõi alarm `5xx` + `unhealthy` của màu mới, Terraform tạo ở A5) → 50% → 100%.
  5. Alarm kêu ở bất kỳ bước nào → **rollback**: trả 100% về màu cũ, scale màu idle về 0.
  6. Thành công → cập nhật `active_color`, giữ màu cũ ~15 phút để có thể rollback nhanh, sau đó scale về 0.
- **Ranh giới Terraform ↔ Actions:** Terraform tạo hạ tầng; Actions điều khiển traffic và capacity. Dùng `lifecycle { ignore_changes = [default_action] }` cho listener và `ignore_changes = [desired_capacity]` cho ASG, để `terraform apply` sau này **không giật traffic về** cấu hình ban đầu.
- **Nhớ:** blue/green khác rolling và canary ở chỗ nào; vì sao giữ lại màu cũ; vì sao connection draining (deregistration delay) quan trọng khi chuyển traffic.
- **Xong khi:** đổi code (ví dụ sửa message ở `/version`) → merge → tự deploy không downtime (chạy `while true; curl` trong lúc deploy, không thấy lỗi). Deploy một bản cố tình trả 500 → tự rollback.

### A6 · Hardening + observability + dọn dẹp
- **Hướng dẫn từng bước:** [labs/A06-hardening-observability.md](labs/A06-hardening-observability.md)
- **Làm:**
  - `bootstrap`: SNS topic `shipfast-alerts` + email (xác nhận 1 lần; email để trong `local.auto.tfvars` đã gitignore vì repo public) + budget dev $20.
  - `modules/monitoring`: alarm ứng dụng (latency p90, ELB 5xx, app errors từ **metric filter**, 5xx từng màu của A5) gộp bằng **composite alarm** → 1 email; alarm hạ tầng (RDS CPU/storage, RAM từng ASG) gửi thẳng; **EventBridge** bắt ASG launch/terminate lỗi; **dashboard** thấy traffic chuyển màu.
  - **CloudWatch Agent** trên EC2 (RAM, % đĩa), config ở SSM Parameter Store. Log container đã lên CloudWatch từ A3 (driver `awslogs`).
  - Tagging chuẩn qua `default_tags` (+ Owner, CostCenter), lan xuống EC2 do ASG tạo.
  - RDS: backup 7 ngày (PITR), deletion protection (bật mặc định, teardown tự tắt), export log Postgres.
  - **WAF** trên ALB (managed rules + rate limit), bật/tắt bằng biến `enable_waf`. TLS 1.2+/HTTPS chỉ đọc hiểu (chưa có domain).
  - `destroy.yml` (chạy tay, có xác nhận) + `scripts/teardown.sh` (kiểm tra sót tài nguyên tốn tiền).
  - README: runbook (deploy, rollback, xử lý từng loại email cảnh báo).
- **Tổng kết (ghi vào `notes/A6.md`):** viết bảng so sánh để dùng ở Phase 1–2:

| Việc ở 0a | Tương đương AWS-native (trong đề) | Học ở |
|---|---|---|
| Terraform + S3 state | CloudFormation (state do AWS giữ), change set ≈ `plan` | B3–B5 |
| GitHub Actions | CodePipeline + CodeBuild | B8–B9 |
| GitHub environment reviewer | Manual approval action | B11 |
| Script blue/green + weighted listener | CodeDeploy blue/green (ECS / EC2) | B10, B13 |
| Rollback tự viết theo alarm | CodeDeploy auto-rollback | B25 |
| OIDC role cho GitHub | Cross-account role / service role | B12, B27 |

---

## Phase 0b — ShipFast v2: login, S3, Redis, xử lý nền (W5–W7 · 5 buổi)

**Mục tiêu:** biến ShipFast từ API CRUD thành app **có trạng thái thật**: người dùng đăng nhập, upload file lên S3, Redis giữ session/cache, file được xử lý nền qua SQS + Lambda. Vẫn chạy trên hạ tầng 0a (Terraform, ALB, 2 ASG blue/green, GitHub Actions). Phase này **không có trong đề**, nhưng phần hạ tầng đi kèm (S3, ElastiCache, SQS/DLQ, Lambda, CloudFront, X-Ray, migration khi blue/green) thì đề hỏi nhiều.

**Nguyên tắc:** code app ở mức **đủ dùng**; thời gian dồn vào hạ tầng và vận hành.

**Kiến trúc đích**

```
Trình duyệt ──HTTPS──► CloudFront ──┬─► ALB ─► ASG blue/green (FastAPI)          (C5)
                                    └─► S3 thumbnails (OAC)                       (C5)
FastAPI ──► RDS Postgres  (users, items, files — schema quản lý bằng Alembic)      (C1, C3)
        ──► ElastiCache Redis (session, cache, rate limit)                         (C1, C3)
        ──► ký presigned URL ──► trình duyệt upload/download THẲNG với S3          (C2)
S3 ObjectCreated ──► SQS (+ DLQ) ──► Lambda worker (checksum, thumbnail) ──► RDS   (C4)
Tracing: OpenTelemetry → X-Ray (app, Lambda)                                       (C5)
```

**API mới:** `POST /auth/register`, `POST /auth/login`, `POST /auth/logout`, `GET /me`, `POST /files` (xin presigned URL), `GET /files`, `GET /files/{id}/download`, `DELETE /files/{id}`. Items gắn với người tạo.

### C1 · App v2 chạy local: đăng nhập + migration
- **Làm:**
  - **Alembic**: migration đầu tiên = schema hiện có (`items`), sau đó thêm `users`, `files`; bỏ `CREATE TABLE` trong code app.
  - Đăng ký / login / logout / `me`: mật khẩu hash bằng **argon2**; session token ngẫu nhiên lưu Redis `session:<token>` (TTL 24h), gửi bằng cookie `HttpOnly; Secure; SameSite=Lax`. Logout = xoá key, có hiệu lực ngay.
  - `docker-compose`: thêm `redis:7` và **MinIO** (S3 chạy local). Test dùng `fakeredis` + moto.
- **Nhớ:** app **stateless** (session không nằm trong RAM của máy) là điều kiện để blue/green và auto scaling không làm người dùng bị đăng xuất.
- **Xong khi:** `docker compose up` → register → login → `/me` 200 → logout → `/me` 401; `alembic upgrade head` / `downgrade` chạy được.

### C2 · Upload/download S3 bằng presigned URL
- **Làm:**
  - App: `POST /files` tạo bản ghi `pending` + trả **presigned POST** (giới hạn `content-length-range`, `Content-Type`, key `uploads/<user_id>/<uuid>`); `GET /files/{id}/download` trả presigned GET sống 5 phút.
  - Terraform: bucket uploads (chặn public, SSE-S3, chặn non-TLS, **CORS** cho upload từ trình duyệt, lifecycle: huỷ multipart dở sau 1 ngày, chuyển Standard-IA sau 30 ngày), role EC2 chỉ `PutObject/GetObject/DeleteObject` trên `uploads/*`.
- **Nhớ:** presigned URL mang **quyền của người ký** (credential tạm của role hết hạn thì URL hết hạn sớm hơn thời gian đã đặt); file không đi qua EC2 (không tốn băng thông/RAM máy); S3 gateway endpoint (A2) làm traffic EC2 ↔ S3 không qua NAT.

### C3 · ElastiCache Redis + migration trong quy trình deploy
- **Làm:**
  - `modules/redis`: replication group `cache.t4g.micro` (lab 1 node, biến bật Multi-AZ), subnet group ở db subnet, `redis-sg` chỉ nhận 6379 từ `app-sg`, mã hoá at-rest + in-transit, AUTH token trong Secrets Manager.
  - App: cache `GET /items` (TTL 30s, xoá khi có ghi), **rate limit** login 5 lần/phút/IP (`INCR` + `EXPIRE`).
  - `bluegreen.sh` thêm bước **migrate**: chạy `alembic upgrade head` qua **SSM Run Command** trên một máy màu mới, **trước** khi chuyển traffic. Viết migration theo kiểu **expand → contract** để bản cũ vẫn chạy được với schema mới.
- **Thí nghiệm:** login → deploy blue/green → vẫn còn đăng nhập; thêm một cột → deploy → rollback → bản cũ vẫn chạy.
- **Nhớ:** Redis vs Memcached; cluster mode; Multi-AZ + automatic failover; Global Datastore; ElastiCache Serverless.

### C4 · Xử lý nền: S3 → SQS → Lambda
- **Làm:**
  - S3 event notification (`ObjectCreated`, prefix `uploads/`) → **SQS** (+ **DLQ**, `maxReceiveCount = 3`, visibility timeout ≥ 6 × timeout của Lambda) → **Lambda** Python trong VPC: tính SHA-256, kiểm tra content type, tạo thumbnail nếu là ảnh → cập nhật `files.status` (`pending` → `ready` / `failed`).
  - **Partial batch response** (`ReportBatchItemFailures`); xử lý **idempotent** (S3 có thể gửi cùng một event 2 lần).
  - Alarm: DLQ có message, `ApproximateAgeOfOldestMessage`, Lambda `Errors` / `Throttles` → composite / SNS của A6.
- **Thí nghiệm:** upload một file làm Lambda lỗi → message vào DLQ → sửa code → **redrive** từ DLQ.
- **Nhớ:** SQS standard vs FIFO; visibility timeout; DLQ + redrive; event source mapping (batch size, batch window, concurrency); S3 → SQS vs S3 → EventBridge.

### C5 · CloudFront + tracing X-Ray + hoàn thiện CI/CD
- **Làm:**
  - **CloudFront**: origin ALB (cache tắt, chuyển tiếp cookie/header) + origin S3 thumbnails qua **OAC** (có cache). Có **HTTPS miễn phí** qua `*.cloudfront.net`. ALB chỉ nhận traffic từ CloudFront (managed prefix list + header bí mật).
  - **Tracing**: OpenTelemetry cho FastAPI, psycopg, redis, boto3 → CloudWatch Agent (đã có từ A6, bật nhận OTLP) → **X-Ray**; Lambda bật active tracing. Xem trace map: ALB → app → RDS / Redis / S3, và S3 → SQS → Lambda.
  - CI: `ci.yml` chạy test với Redis + MinIO service container; đóng gói Lambda; kiểm tra migration chạy được trên DB trống.
- **Nhớ:** CloudFront OAC vs OAI; cache policy vs origin request policy; invalidation; X-Ray sampling rule, annotation vs metadata, segment/subsegment, X-Ray group; CloudWatch Application Signals.
- **Chi phí thêm của Phase 0b:** ElastiCache ~$0,016/h; SQS, Lambda, CloudFront, X-Ray, S3 nằm trong free tier ở mức lab. Vẫn destroy cuối buổi.

---

## Phase 1 — IaC CloudFormation (Domain 2 · 17% · W7–W10)

### B3 · CFN cơ bản + stack network
- **Làm:** viết `network.yaml`: VPC, 2 AZ, public/private subnet, IGW, route table, NAT tuỳ chọn qua Condition. Dùng Parameters, Mappings, Conditions, Outputs, `Fn::Sub`, `Fn::GetAZs`, `Fn::Select`.
- **Gợi ý:** VPC này bạn đã dựng bằng Terraform ở A2, nên ở đây viết lại bằng CFN rồi so sánh (state, cú pháp, cách quản lý thay đổi). Buổi này sẽ nhanh hơn.
- **Nhớ cho đề:** các phần của template; **Outputs + Export / `Fn::ImportValue`** (không xoá được stack đang được stack khác import); thứ tự `DependsOn`.

### B4 · Nested stacks: ECS + ALB + RDS
- **Làm:**
  - `main.yaml` gọi `network`, `ecs` (cluster + service Fargate + task definition), `alb`, `rds`.
  - Đóng gói bằng `aws cloudformation package` → S3, rồi `deploy`.
  - Đẩy image tay lên ECR để service chạy được.
- **Thêm (exam guide 2.1):** viết lại stack nhỏ nhất (ECR repo) bằng **CDK** (Python), chạy `cdk synth` để thấy CDK sinh ra CloudFormation, rồi `cdk deploy` / `cdk destroy`.
- **Nhớ cho đề:** **nested stack (tái sử dụng component) vs cross-stack reference (chia sẻ giữa các team/vòng đời)**; `TemplateURL`.

### B5 · CFN nâng cao (phần đề hay hỏi)
- **Làm:**
  - **Change set** trước mỗi lần update.
  - **Stack policy** chặn update RDS.
  - `DeletionPolicy: Snapshot` / `Retain`, `UpdateReplacePolicy`.
  - **Termination protection**.
  - **Rollback triggers** (gắn alarm).
  - **Custom resource** dùng Lambda (ví dụ dọn sạch S3 bucket khi xoá stack).
  - Thử một EC2 với **cfn-init + cfn-signal + CreationPolicy** (`cfn-hup` để áp lại metadata).
  - Cố ý làm hỏng: sửa tay SG để tạo **drift**, rồi chạy drift detection.
  - Đẩy stack vào trạng thái `UPDATE_ROLLBACK_FAILED`, xử lý bằng `continue-update-rollback`.
- **Nhớ cho đề:** WaitCondition vs CreationPolicy; custom resource phải trả response về **pre-signed S3 URL** (không trả thì stack treo khoảng 1 giờ); `cfn-guard` / `cfn-lint` / CloudFormation Hooks.

### B6 · StackSets đa account
- **Làm:** StackSet loại **service-managed** nhắm vào OU `Workloads`, bật **automatic deployment** (account mới vào OU sẽ tự nhận stack). Baseline gồm S3 bucket chứa log, IAM role `ShipFastDeployRole` (dùng ở B12), SNS topic cảnh báo. Thử thay đổi `MaxConcurrent` / `FailureTolerance`.
- **Nhớ cho đề:** self-managed (cần `AWSCloudFormationStackSetAdministrationRole` / `ExecutionRole`) **vs** service-managed (Organizations); **delegated administrator**.

### B7 · Config & secret
- **Làm:**
  - SSM Parameter Store theo phân cấp `/shipfast/dev/...` (String, SecureString).
  - Secrets Manager giữ DB credentials, tạo bằng CFN (`GenerateSecretString`, `SecretTargetAttachment`).
  - **Dynamic reference** `{{resolve:secretsmanager:...}}` và `{{resolve:ssm:...}}`.
  - Task definition ECS dùng `secrets:` để inject.
- **Thêm (exam guide 2.1):** **AppConfig**: tạo feature flag `enable_thumbnails` (bật/tắt tạo thumbnail ở Lambda worker C4 của ShipFast v2), deploy dần (strategy linear) và gắn alarm để tự rollback.
- **Nhớ cho đề:** Parameter Store (rẻ, không tự rotate, gói advanced có TTL policy) **vs** Secrets Manager (có rotation, cross-account qua resource policy); `ssm-secure` không dùng được ở mọi resource property.
- **Kiểm tra Phase 1:** làm 20 câu Domain 2 trên Tutorials Dojo (bộ topic-based), ghi điểm vào bảng tiến độ.

---

## Phase 2 — CI/CD AWS-native (Domain 1 · 22% · W11–W14)

### B8 · CodeBuild + ECR + CodeArtifact
- **Làm:**
  - `buildspec.yml` với các phase `install / pre_build / build / post_build`; `env: parameter-store / secrets-manager`; `reports:` (JUnit từ pytest); `cache:` (S3 / local).
  - Push image lên ECR với tag là git SHA.
  - ECR: lifecycle policy, **scan on push** (enhanced scan qua Inspector).
  - CodeArtifact làm proxy PyPI.
- **Nhớ cho đề:** CodeBuild chạy trong VPC (để truy cập RDS / tài nguyên private); `artifacts` / `secondary-artifacts`; `imagedefinitions.json` (ECS standard deploy) **vs** `imageDetail.json` (blue/green).

### B9 · CodePipeline (V2)
- **Làm:** `pipeline.yaml`: Source (GitHub qua **CodeConnections**) → Build. Artifact bucket mã hoá bằng KMS CMK. Pipeline V2 với **trigger lọc theo branch / tag / file path** và **pipeline variables**.
- **Nhớ cho đề:** cấu trúc stage / action / runOrder (action song song); **execution mode** (superseded / queued / parallel); dùng EventBridge rule để bắt sự kiện pipeline thất bại → SNS.

### B10 · CodeDeploy ECS blue/green
- **Làm:**
  - 2 target group, production listener :80, **test listener :8080**.
  - Deployment group ECS; `appspec.yaml` có hook `AfterAllowTestTraffic` (Lambda gọi `/version` để kiểm tra).
  - Thử lần lượt `ECSCanary10Percent5Minutes`, `ECSLinear10PercentEvery1Minutes`, `AllAtOnce`.
- **Nhớ cho đề:** thứ tự hook của ECS (`BeforeInstall → AfterInstall → AfterAllowTestTraffic → BeforeAllowTraffic → AfterAllowTraffic`); thời gian giữ bản cũ (termination wait). Đọc thêm: ECS hiện có **blue/green native** (không cần CodeDeploy). Biết cả hai, đề có thể vẫn hỏi theo cách dùng CodeDeploy.

### B11 · Test stage + manual approval
- **Làm:** thêm stage `Test` (CodeBuild chạy integration test vào ALB dev), stage `Approval` (manual approval kèm SNS email + URL review), action song song (lint ‖ unit test).
- **Thêm (exam guide 1.2):** **load test** nhỏ: CodeBuild chạy k6 hoặc Locust vào ALB dev, fail stage nếu p95 latency vượt ngưỡng (dùng exit code).
- **Nhớ cho đề:** approval hết hạn sau **7 ngày**; dùng Lambda invoke action cho các bước custom.

### B12 · Cross-account deploy dev → prod
- **Làm:**
  - Pipeline đặt ở account management (hoặc tools).
  - Artifact bucket dùng **KMS CMK có key policy cho account prod**, kèm bucket policy.
  - Role `ShipFastDeployRole` ở prod (đã tạo từ B6) có trust tới pipeline role.
  - Action deploy prod khai báo `RoleArn`.
  - Deploy CFN sang prod bằng action `CloudFormation` (CREATE_UPDATE / change set).
- **Nhớ cho đề:** **vì sao không dùng được AWS-managed key `aws/s3` cho cross-account**; cần 3 thứ: key policy + bucket policy + assume role.

### B13 · CodeDeploy trên EC2 (in-place & blue/green)
- **Làm:**
  - ASG nhỏ (t4g.micro × 2) cài CodeDeploy agent (qua SSM Distributor hoặc user data).
  - `appspec.yml` cho EC2 với scripts ở từng hook.
  - Thử `OneAtATime`, `HalfAtATime`, rồi **blue/green với ASG** (copy ASG).
- **Thêm (exam guide 1.4, 2.3 – hybrid):** đăng ký một VM local (Docker hoặc Multipass) làm **managed node** qua **SSM hybrid activation**, rồi CodeDeploy lên nó như một máy **on-premises**.
- **Nhớ cho đề:** thứ tự hook EC2 `ApplicationStop → DownloadBundle → BeforeInstall → Install → AfterInstall → ApplicationStart → ValidateService` (thêm Block / AllowTraffic khi có LB); lỗi hay gặp: agent chưa chạy, IAM instance profile thiếu quyền đọc S3; ASG scale-out **giữa lúc deploy** khiến instance mới chạy bản cũ.

### B14 · SAM + Lambda canary
- **Làm:** `infra/lambda/template.yaml` với `AutoPublishAlias: live`, `DeploymentPreference: Canary10Percent5Minutes`, `Alarms:` (lỗi > 0), hook `PreTraffic` / `PostTraffic`. Chạy `sam build && sam deploy`, sau đó đưa vào pipeline.
- **Nhớ cho đề:** Lambda version / alias + weighted alias; Canary vs Linear vs AllAtOnce; SAM transform `AWS::Serverless-2016-10-31`.
- **Kiểm tra Phase 2:** làm 25 câu Domain 1.

---

## Phase 3 — Resilient Cloud (Domain 3 · 15% · W14–W16)

### B15 · Auto Scaling + HA + RDS
- **Làm:**
  - ECS Service Auto Scaling (target tracking theo CPU / `ALBRequestCountPerTarget`, scheduled).
  - ALB health check, deregistration delay.
  - RDS bật Multi-AZ rồi **ép failover** (`reboot --force-failover`), đo downtime.
  - Thêm read replica, snapshot copy sang region khác.
  - **ShipFast (mở rộng):** đặt **RDS Proxy** giữa app/Lambda worker (C4) và RDS (connection pooling, failover nhanh hơn, IAM auth); `GET /files` đọc từ read replica.
- **Thêm (exam guide 4.3):** **RDS storage auto scaling**; **ECS capacity provider** (khái niệm, vì ShipFast chạy Fargate); alarm `StatusCheckFailed_System` → **EC2 automatic recovery** cho một instance lẻ.
- **Nhớ cho đề:** Multi-AZ instance (standby không đọc được) **vs** Multi-AZ cluster (2 standby đọc được) **vs** read replica; Aurora Global Database (RPO ~1s); DynamoDB global tables.

### B16 · Route 53 + DR + AWS Backup
- **Làm:**
  - Health check cho ALB, failover record primary/secondary (secondary là S3 static page "maintenance").
  - **AWS Backup:** backup plan theo tag, vault, copy cross-region / cross-account, **Vault Lock**.
- **Nhớ cho đề:** 4 mô hình DR **Backup & Restore → Pilot Light → Warm Standby → Multi-site**, gắn với RTO / RPO và chi phí; health check kiểu calculated / CloudWatch alarm (cho tài nguyên private); routing latency / weighted / geolocation / geoproximity.

### B17 · EC2 Image Builder (golden AMI)
- **Làm:**
  - Recipe (base Amazon Linux 2023 + component cài agent CloudWatch / CodeDeploy), test component.
  - Distribution sang account prod, ghi AMI ID vào SSM Parameter.
  - Launch template của ASG đọc AMI từ SSM, chạy **instance refresh**.
- **Nhớ cho đề:** dùng EventBridge / SNS khi pipeline có AMI mới để kích hoạt instance refresh; **warm pools**; ASG mixed instances + Spot.

### B18 · Elastic Beanstalk (có thể rút gọn)
- **Làm:** deploy ShipFast lên Beanstalk (Docker platform), thử từng deployment policy, `.ebextensions`, **swap environment URL**.
- **Nhớ cho đề (quan trọng hơn lab):**

| Policy | Downtime | Giảm capacity | Rollback | Chi phí |
|---|---|---|---|---|
| All at once | Có | Có | Deploy lại | Thấp nhất |
| Rolling | Không | Có | Deploy lại | Thấp |
| Rolling + additional batch | Không | Không | Deploy lại | Hơi cao |
| Immutable | Không | Không | Nhanh (xoá ASG mới) | Cao |
| Traffic splitting | Không | Không | Nhanh | Cao |
| Blue/green (swap URL) | Không | Không | Swap lại | Cao nhất |

  - RDS nên **tách khỏi môi trường EB** (nếu không, xoá env là mất DB).
- **Kiểm tra Phase 3:** làm 20 câu Domain 3.

---

## Phase 4 — Monitoring & Logging (Domain 4 · 15% · W16–W17)

### B19 · Metrics & logs
- **Làm:**
  - Bật Container Insights; app ghi log JSON.
  - **Metric filter** đếm `ERROR`; custom metric bằng **EMF**.
  - Cài CloudWatch agent lên EC2 (config lưu trong SSM Parameter).
  - Viết 5 câu **Logs Insights** (top lỗi, p95 latency…).
- **Nhớ cho đề:** EC2 mặc định **không có metric RAM / disk**, phải cài agent; log retention; export log sang S3 (không real-time) **vs** subscription filter (real-time).

### B20 · Alarm & dashboard
- **Làm:** alarm static + **anomaly detection**, **metric math**, **composite alarm** (5xx cao AND latency cao), dashboard bằng CFN, **Synthetics canary** gọi `/health`, **cross-account observability** (account monitoring xem được dev và prod).
- **ShipFast (mở rộng):** đặt **SLO** cho API upload (99,5% request thành công, p95 < 500ms) bằng **CloudWatch Application Signals**; alarm theo **error budget burn rate**; Synthetics canary chạy kịch bản login → upload → chờ `ready`.
- **Nhớ cho đề:** trạng thái alarm và cách xử lý missing data; composite alarm giúp giảm alarm noise.

### B21 · CloudTrail + logging tập trung
- **Làm:**
  - **Organization trail** → S3 ở account log, bật **log file validation**, mã hoá KMS.
  - Subscription filter của CloudWatch Logs → **Firehose** → S3 trung tâm (cross-account destination).
  - Query bằng **Athena**.
- **Thêm (exam guide 4.1, 4.2):** **CloudWatch metric streams** → Firehose → S3; so sánh subscription filter đích **Kinesis Data Streams** (real-time, nhiều consumer, đọc lại được) với **Firehose** (đổ thẳng S3 / OpenSearch, có buffer) và **OpenSearch** (search / dashboard log).
- **Nhớ cho đề:** CloudTrail Lake; management events vs data events; trail đẩy sang CloudWatch Logs + metric filter để cảnh báo khi có `ConsoleLogin` của root.

### B22 · X-Ray / tracing (có thể rút gọn)
- **Làm:** sidecar ADOT collector trong ECS task, xem service map, cấu hình sampling rule.
- **Nhớ cho đề:** X-Ray daemon / ADOT; trace header đi qua ALB; CloudWatch Application Signals / ServiceLens (biết khái niệm).
- **Kiểm tra Phase 4:** làm 20 câu Domain 4.

---

## Phase 5 — Incident & Event Response (Domain 5 · 14% · W18–W19)

### B23 · EventBridge auto-remediation
- **Làm:**
  - Rule bắt `AuthorizeSecurityGroupIngress` mở `0.0.0.0/0:22` (qua CloudTrail) → Lambda revoke rule + gửi SNS.
  - Rule bắt **AWS Health** event.
  - Cross-account event bus (dev/prod gửi về account trung tâm).
  - DLQ + retry cho target.
  - **ShipFast (mở rộng):** **EventBridge Scheduler** chạy Lambda dọn file `pending` quá 24h (upload bỏ dở) mỗi đêm; Lambda worker (C4) xử lý xong → event → **SES** gửi email "file đã sẵn sàng".
- **Nhớ cho đề:** cấu trúc event pattern; EventBridge Scheduler; input transformer.

### B24 · SSM Automation + Step Functions
- **Làm:**
  - Custom Automation runbook (snapshot EBS → restart instance → kiểm tra health).
  - Run Command; State Manager association.
  - Step Functions orchestrate quy trình remediation: phát hiện → chờ **approval bằng callback task token** → chạy runbook → thông báo (có Retry / Catch).
- **Nhớ cho đề:** Automation `executeScript` / `aws:approve`; OpsCenter (OpsItems); Incident Manager: biết khái niệm, kiểm tra xem dịch vụ còn mở cho khách hàng mới hay không.

### B25 · Auto-rollback + lifecycle hook
- **Làm:**
  - CodeDeploy (ECS và Lambda) gắn **alarm** + `autoRollbackConfiguration` (DEPLOYMENT_FAILURE, DEPLOYMENT_STOP_ON_ALARM). Deploy một bản cố ý trả 500 để xem tự rollback.
  - ASG **lifecycle hook** `autoscaling:EC2_INSTANCE_TERMINATING` → EventBridge → SSM Run Command đẩy log lên S3 trước khi terminate → `complete-lifecycle-action`.
- **Nhớ cho đề:** heartbeat timeout; ASG health check kiểu EC2 vs ELB; ECS **deployment circuit breaker**.

### B26 · Troubleshooting drill
- **Làm:** tự gây lỗi rồi tìm nguyên nhân bằng log:
  - ECS task không kéo được image (thiếu quyền execution role / không có đường ra internet).
  - CodeBuild lỗi `AccessDenied` đọc SSM.
  - CFN báo `Resource limit exceeded`.
  - CodeDeploy timeout ở hook.
- **Nhớ cho đề:** Service Quotas + alarm; Trusted Advisor; AWS Health Dashboard.
- **Kiểm tra Phase 5:** làm 20 câu Domain 5.

---

## Phase 6 — Security & Compliance (Domain 6 · 17% · W20–W22)

### B27 · IAM chuyên sâu
- **Làm:**
  - Cross-account role có **ExternalId**.
  - **Permission boundary** cho role do developer tạo (họ chỉ tạo được role nằm trong boundary).
  - ABAC bằng tag; session policy.
  - **IAM Access Analyzer** (external access + unused access + kiểm tra policy).
- **Nhớ cho đề:** **thứ tự đánh giá policy** (explicit deny → SCP / RCP → resource-based → boundary → session → identity); `iam:PassRole`; `aws:PrincipalOrgID`.

### B28 · SCP / RCP + Control Tower + Service Catalog
- **Làm:**
  - SCP: chặn region ngoài `us-east-1` (nhớ loại trừ các service global như IAM, Organizations, Route 53, CloudFront, Support), cấm tắt CloudTrail / GuardDuty, cấm rời Organization.
  - Tag policy.
  - Service Catalog: portfolio + product (template ShipFast env) + launch constraint, share cho OU.
  - Control Tower: **đọc / xem demo là đủ**, vì dựng trên Organizations có sẵn rất phiền và khó gỡ. Nếu muốn làm thì nên dùng một Organization riêng.
- **Nhớ cho đề:** controls preventive (SCP) / detective (Config) / proactive (CFN Hooks); Account Factory, AFT; SCP **không cấp quyền** mà chỉ giới hạn.

### B29 · AWS Config + auto-remediation
- **Làm:** managed rules (`s3-bucket-public-read-prohibited`, `restricted-ssh`, `encrypted-volumes`), custom rule (Lambda hoặc **Guard**), **conformance pack**, **aggregator** cho toàn Org, remediation tự động bằng SSM Automation (`AWS-DisablePublicAccessForSecurityGroup`).
- **Nhớ cho đề:** Config (đánh giá cấu hình, có lịch sử) **vs** CloudTrail (ai gọi API) **vs** GuardDuty (phát hiện mối đe doạ).

### B30 · GuardDuty / Security Hub / Inspector
- **Làm:**
  - Bật ở cấp Org với **delegated administrator**.
  - Tạo sample findings.
  - Security Hub chạy standard FSBP, findings → EventBridge → Lambda / SNS.
  - Inspector quét ECR + EC2 + Lambda.
  - **ShipFast (mở rộng):** bật **GuardDuty Malware Protection for S3** trên bucket uploads → kết quả quét (tag object + EventBridge) → Lambda đổi `files.status` sang `quarantined` và chặn download. Thử bằng file mẫu EICAR.
- **Nhớ cho đề:** Macie (dữ liệu nhạy cảm trong S3), Detective (điều tra), Security Lake: biết khái niệm.

### B31 · KMS + rotation + Patch Manager
- **Làm:**
  - CMK cho S3 / RDS / Logs / SNS / Secrets, key policy cross-account, **multi-Region key**.
  - Secrets Manager **rotation** cho RDS (rotation Lambda managed).
  - SSM **Patch Manager**: patch baseline, patch group (tag), **maintenance window**.
  - **Session Manager** thay SSH (log session về S3).
- **Nhớ cho đề:** key policy là bắt buộc (IAM thôi chưa đủ); grants; EBS encryption by default; không mã hoá trực tiếp được một snapshot chưa mã hoá mà phải copy kèm KMS.
- **Kiểm tra Phase 6:** làm 25 câu Domain 6.

---

## Phase 7 — Capstone (W22–W23)

### B32 · Ghép toàn bộ
- Một lệnh `scripts/deploy.sh` dựng: baseline (StackSets) → network / ECS / ALB / RDS → pipeline cross-account → monitoring → remediation → Config rules. Mọi thứ là CloudFormation / SAM.

### B33 · Game day
- **Thêm (exam guide 3.3):** dùng **AWS FIS** để gây lỗi (stop ECS task, ép failover RDS, CPU stress EC2) thay vì làm tay; chạy **Resilience Hub** đánh giá ShipFast theo RTO / RPO mục tiêu.

Checklist cần pass:
- [ ] Push code → pipeline chạy → blue/green lên dev → approval → prod
- [ ] Deploy bản lỗi → alarm → **tự rollback**
- [ ] Kill task ECS → service tự hồi phục; ép failover RDS → app tự nối lại
- [ ] Mở SG 0.0.0.0/0 → bị tự đóng trong < 2 phút
- [ ] Tạo S3 public → Config báo NON_COMPLIANT → remediation chạy
- [ ] Tắt primary → Route 53 chuyển sang trang maintenance

### B34 · Đóng gói
- Viết README có sơ đồ kiến trúc, ghi lại bài học; `teardown.sh` xoá sạch toàn bộ; kiểm tra Cost Explorer.

---

## Phase 8 — Ôn thi (W24–W25)

### B35 · Practice exam #1
- Làm full đề (75 câu / **180 phút**) trong điều kiện như thi thật, vào cuối tuần. Chấm điểm theo domain, ghi vào bảng bên dưới.

### B36 · Ôn domain yếu + Practice exam #2
- Đọc lại giải thích **cả câu đúng lẫn câu sai**. Luyện kỹ năng đọc câu dài: gạch chân ràng buộc ("least operational overhead", "most cost-effective", "minimal downtime").

### B37 · Chốt
- Viết `notes/cheatsheet.md` 1–2 trang (bảng Beanstalk, thứ tự hook CodeDeploy, DR patterns, thứ tự đánh giá policy). Làm thêm official practice question set trên AWS Skill Builder.
- **Đặt lịch thi khi practice exam ≥ 80% ở 2 lần liên tiếp.**

---

## Bảng tiến độ

| Phase | Buổi | Xong? | Điểm quiz domain | Ghi chú |
|---|---|---|---|---|
| 0 Nền | B1–B2 | [ ] | — | |
| 0a Terraform + GHA | A1–A6 | [ ] | — | Deploy không downtime + rollback được |
| 0b ShipFast v2 | C1–C5 | [ ] | — | Login qua blue/green không mất session; upload → xử lý nền → ready |
| 1 IaC | B3–B7 | [ ] | __/20 | |
| 2 CI/CD | B8–B14 | [ ] | __/25 | |
| 3 Resilient | B15–B18 | [ ] | __/20 | |
| 4 Monitoring | B19–B22 | [ ] | __/20 | |
| 5 Incident | B23–B26 | [ ] | __/20 | |
| 6 Security | B27–B31 | [ ] | __/25 | |
| 7 Capstone | B32–B34 | [ ] | — | |
| 8 Ôn thi | B35–B37 | [ ] | PE1 __% · PE2 __% | |
| 9 Master Backend (sau thi) | D1–D12 | [ ] | — | ShipFast v3 |

## Tài liệu

- Exam guide DOP-C02 (trang chính thức của AWS Certification): đọc ở B1, đọc lại ở B35
- AWS Skill Builder: Official Practice Question Set DOP-C02
- Tutorials Dojo: practice exams + bộ câu hỏi theo topic + cheat sheets
- AWS Well-Architected: trụ cột Reliability & Operational Excellence (đọc ở Phase 3–5)

## Lộ trình sau thi — hướng thị trường Nhật (từ tháng 6/2027)

**Mục tiêu nghề nghiệp:** AWS Cloud Engineer / Solution Architect làm cho khách Nhật. Theo xu hướng tuyển dụng: không chỉ build, mà **thiết kế, bảo mật, tối ưu chi phí, AI cho vận hành**, viết tài liệu tốt và **làm việc trực tiếp với khách bằng tiếng Nhật**.

| Bước | Thời gian | Làm gì (trên ShipFast) | Chứng chỉ / đầu ra |
|---|---|---|---|
| **J1 · Bảo mật + FinOps** | 06–08/2027 | **Control Tower** nhiều account + guardrail + log tập trung; Security Hub / GuardDuty / KMS sâu hơn Phase 6; đọc chuẩn **ISMAP** (khối nhà nước). FinOps: CUR + Athena, Compute Optimizer, bài toán Savings Plans, **so chi phí ShipFast trên EC2 vs Fargate vs Lambda** | **Security – Specialty** |
| **J2 · Thiết kế + tài liệu kiểu Nhật** | 09–11/2027 | Viết bộ tài liệu ShipFast **bằng tiếng Nhật** như dự án cho khách: 要件定義書 (yêu cầu, phi chức năng: RTO/RPO, SLA), 基本設計書 (kiến trúc), **パラメータシート** (bảng thông số từng tài nguyên), **運用設計書** (giám sát, backup, quy trình sự cố — nền từ A6), テスト仕様書 + エビデンス, ước lượng chi phí (Pricing Calculator), rà soát **Well-Architected**. Tự thuyết trình 15 phút bằng tiếng Nhật | **SAP-C02** |
| **J3 · AI cho vận hành** | 12/2027–02/2028 | Agent **Bedrock** điều tra sự cố ShipFast: alarm (A6) kêu → agent đọc log, metric, lần deploy gần nhất → tóm tắt nguyên nhân khả dĩ, gửi kèm email. **RAG** trên runbook + `docs/labs`. Bản nhiều account (như bài toán quản lý 100+ account sau Gov Cloud) | **AIP** (Generative AI Developer – Professional) hoặc MLA |
| **Song song** | Suốt quá trình | **Tiếng Nhật**: mục tiêu **N2** trước J4 (N1 nếu nhắm vai trò làm việc trực tiếp với khách / presales); tiếng Nhật IT (thuật ngữ AWS, 敬語, viết email, họp) | JLPT N2 → N1 |
| **J4 · Bước cuối: ứng tuyển và làm việc ở Nhật** | 03/2028 → | Xem chi tiết bên dưới | Offer + visa |

### J4 · Ứng tuyển và làm việc ở Nhật (bước cuối)

**1. Hồ sơ (viết bằng tiếng Nhật)**
- **履歴書** (sơ yếu lý lịch theo mẫu) + **職務経歴書** (quan trọng nhất). Viết theo từng dự án: vai trò, quy mô, **phạm vi công đoạn đã làm** (要件定義 / 基本設計 / 詳細設計 / 構築 / テスト / 運用), công nghệ, **thành tích có số** (ví dụ "giảm chi phí 30%", "deploy không downtime, rollback < 1 phút").
- ShipFast là một dòng dự án trong 職務経歴書: blue/green tự làm, IaC, CI/CD OIDC, observability, bảo mật nhiều account, AIOps.

**2. Portfolio**
- Repo ShipFast (README có kiến trúc + runbook) + **bộ tài liệu tiếng Nhật ở J2** (khách Nhật đánh giá rất cao khả năng viết tài liệu).
- Danh sách chứng chỉ AWS. Ở Nhật có chương trình vinh danh như *Japan AWS Top Engineers* / *All Certifications Engineers* dành cho kỹ sư của công ty AWS Partner — mục tiêu dài hạn.
- Bài viết kỹ thuật (Qiita / Zenn bằng tiếng Nhật), tham gia cộng đồng **JAWS-UG**.

**3. Kênh tìm việc**
- Agent IT (ví dụ các agent được nhắc trong bài: Levtech, JAC Recruitment, Robert Walters), LinkedIn, tuyển dụng trực tiếp của công ty **AWS Partner** tại Nhật.
- **Đường vòng an toàn:** vào công ty Việt Nam làm offshore cho khách Nhật ở vai trò **"BrSE mảng cloud"** → onsite → chuyển hẳn sang Nhật. Tận dụng đúng lợi thế "người Việt có tiếng Nhật + chiều sâu AWS".

**4. Phỏng vấn**
- 自己紹介, 志望動機, 逆質問 (câu hỏi ngược cho công ty) — chuẩn bị sẵn bằng tiếng Nhật.
- Kỹ thuật: giải thích **vì sao** chọn thiết kế (blue/green vs CodeDeploy, NAT vs endpoint, Terraform vs CFN...) — chính là phần "Nhớ" và `notes/` đã viết.
- Thiết kế tại chỗ: vẽ kiến trúc theo yêu cầu, ước lượng chi phí sơ bộ.

**5. Visa và thủ tục**
- Diện phổ biến cho kỹ sư IT: **技術・人文知識・国際業務**. Điều kiện thường gặp: bằng đại học/cao đẳng phù hợp, hoặc đủ năm kinh nghiệm, hoặc đậu một số kỳ thi IT được Nhật công nhận. ⚠️ Điều kiện thay đổi theo thời gian → **kiểm tra trên trang chính thức của Cục Xuất nhập cảnh Nhật** và hỏi công ty tuyển dụng (công ty thường lo hồ sơ COE).

> Phase 9 (Master Backend) bên dưới vẫn giữ, nhưng **ưu tiên J1–J4** cho mục tiêu Nhật. Có thể chọn lọc vài buổi Phase 9 làm xen kẽ (D1–D2 thiết kế API, D6 database, D10 hiệu năng).

## Phase 9 — Master Backend (sau khi thi · từ tháng 6/2027 · ~12 buổi, ~6 tuần)

**Mục tiêu:** đưa ShipFast lên **v3** để luyện các kỹ năng backend mà đề thi không hỏi. Hạ tầng và pipeline đã có từ các phase trước, nên mỗi buổi tập trung vào code và thiết kế. Thứ tự gợi ý (có thể đổi):

| Buổi | Chủ đề | Tính năng ShipFast v3 |
|---|---|---|
| D1 | **Thiết kế API**: versioning `/v1`, chuẩn lỗi RFC 9457, OpenAPI là hợp đồng, cursor pagination | Mọi endpoint theo chuẩn; client sinh từ OpenAPI |
| D2 | **Idempotency + retry**: idempotency key, retry có backoff + jitter, timeout ở mọi lời gọi ra ngoài | `POST /files` gọi lại không tạo trùng |
| D3 | **Phân quyền**: RBAC (admin/user), quyền theo tài nguyên | Chia sẻ file cho người khác (xem/sửa), share link có hạn, quota dung lượng mỗi user |
| D4 | **Auth nâng cao**: OAuth2/OIDC (login Google), reset mật khẩu + xác thực email (SES), CSRF | Đăng nhập Google; quên mật khẩu |
| D5 | **MFA TOTP** + audit log | Bật 2FA; ghi lại ai tải file nào, lúc nào |
| D6 | **Database**: index + `EXPLAIN ANALYZE`, N+1, transaction/isolation, optimistic locking | Sửa metadata file không ghi đè nhau; trang danh sách nhanh với 1 triệu bản ghi |
| D7 | **Tìm kiếm**: Postgres full-text (`tsvector`), so sánh với OpenSearch | Tìm file theo tên/nội dung mô tả |
| D8 | **Outbox pattern** + consumer idempotent | "Ghi DB + phát event" không mất event, không trùng |
| D9 | **Realtime**: SSE / WebSocket, Redis pub/sub | Trạng thái file tự đổi `pending → ready` trên màn hình |
| D10 | **Hiệu năng**: load test k6, profiling, cache stampede, rate limit token bucket | Đo p99 khi 500 user upload cùng lúc, tìm và sửa nút cổ chai |
| D11 | **Kiến trúc**: modular monolith → tách 1 service; viết lại 1 tính năng bằng API Gateway + Lambda | Tách "notification service" |
| D12 | **Testing + bảo mật**: Testcontainers, contract test, e2e; rà soát OWASP Top 10, an toàn upload | CI chạy đủ 3 tầng test |

Sau Phase 9 có thể làm tiếp mini-lab EKS bên dưới: chạy ShipFast v3 (nhiều service) trên Kubernetes.

## Mini-lab EKS (sau khi thi đậu)

Giữ nguyên như plan gốc, khoảng 5 buổi: cluster (eksctl) → Deployment / Service / Ingress (ALB Controller) → CodeBuild + Helm → HPA + Karpenter → Prometheus / Grafana.
