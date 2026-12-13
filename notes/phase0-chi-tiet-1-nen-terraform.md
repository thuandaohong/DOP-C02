# Chi tiết 1/3 — Container, tổ chức account, Terraform (B1, B2, A1)

> Bản chi tiết cho mục A1–A3 của [phase0-tong-hop.md](phase0-tong-hop.md).
> Phần IAM: [phase0-iam-chi-tiet.md](phase0-iam-chi-tiet.md) · Tiếp theo: [2/3 mạng + compute](phase0-chi-tiet-2-mang-compute.md)

---

## 1. Container và app (B1)

### 1.1 Vì sao container?
- **"Chạy được trên máy tôi"**: image đóng gói **app + thư viện + runtime + OS userland** → chạy giống nhau trên laptop, CI, EC2, ECS, EKS.
- **Image** = bản mẫu bất biến (gồm nhiều **layer** chồng lên nhau). **Container** = một tiến trình chạy từ image.
- Container **không phải máy ảo**: dùng chung kernel của host, khởi động trong giây, nhẹ hơn nhiều.

### 1.2 12-factor app — 4 nguyên tắc ShipFast áp dụng
| Nguyên tắc | ShipFast làm | Vì sao quan trọng với DevOps |
|---|---|---|
| **Config qua biến môi trường** | `DB_HOST`, `DB_PASSWORD`, `APP_VERSION` đọc từ env (`config.py`) | Cùng 1 image chạy dev/prod, chỉ khác env → **artifact bất biến** |
| **Log ra stdout** | JSON 1 dòng/sự kiện (`logging_config.py`) | Nền tảng (Docker `awslogs`, ECS, EKS) tự gom log; Logs Insights tách field tự động |
| **Stateless** | Không lưu gì trong RAM/đĩa của container (dữ liệu ở RDS; session ở Redis từ C1) | Máy chết, scale, blue/green → không mất dữ liệu người dùng |
| **Dev/prod parity** | `docker compose` có Postgres thật | Lỗi phát hiện sớm ở local |

### 1.3 Dockerfile multi-stage
```
builder  : cài dependency vào /install          (có compiler, pip cache... nặng)
test     : ruff + pytest — FAIL thì build dừng   (CI: docker build --target test)
runtime  : python:slim + /install + src        (không pytest, không compiler)
           USER app (uid 10001), HEALTHCHECK, CMD uvicorn
```
- **Image nhỏ hơn** → kéo nhanh hơn (EC2 boot nhanh), **ít CVE hơn** (Trivy ít cảnh báo).
- **Non-root**: container bị chiếm cũng không có quyền root trong container.
- **Thứ tự layer**: `COPY requirements.txt` + `pip install` **trước** `COPY src/` → sửa code không phải cài lại thư viện (cache layer).

### 1.4 Liveness vs readiness
| Endpoint | Kiểm tra | Ai dùng | Nếu lỗi |
|---|---|---|---|
| `/health` (liveness) | Process còn sống, trả lời được | **ALB health check**, Docker HEALTHCHECK | Thay máy / khởi động lại container |
| `/ready` (readiness) | Kết nối DB được | Smoke test (A5), người vận hành | Không nhận traffic, nhưng **không** thay máy |

**Bẫy:** ALB health check gọi endpoint có chạm DB → DB chậm 30s → **mọi máy** bị đánh dấu unhealthy → ASG thay hết máy → sự cố nhỏ thành sập toàn bộ (**cascading failure**).

### 1.5 Kiến trúc CPU
- Mac M-series build **arm64** mặc định. EC2 **t4g / m7g / c7g** (Graviton) là arm64, rẻ hơn ~20% so với x86 cùng cỡ.
- Sai kiến trúc → container chết ngay với `exec format error`.
- Build cho kiến trúc khác: `docker buildx build --platform linux/arm64` (QEMU giả lập, chậm) hoặc **runner arm native** (A4 dùng `ubuntu-24.04-arm`). Image **multi-arch** (manifest list) chứa cả 2 bản.

---

## 2. Tổ chức account (B2)

### 2.1 Vì sao nhiều account?
- **Account là ranh giới cách ly mạnh nhất** của AWS: quyền, quota, chi phí, sự cố đều tách biệt. Lỡ tay xoá ở dev không đụng được prod.
- Mô hình ShipFast:
```
Root (Organization)
├── management account   (billing, Organizations, Identity Center) — KHÔNG chạy workload
└── OU Workloads
    ├── OU Dev  → shipfast-dev
    └── OU Prod → shipfast-prod
```

### 2.2 AWS Organizations
| Khái niệm | Ý nghĩa |
|---|---|
| **Management account** | Tạo Org, trả tiền cho tất cả. **SCP không áp lên nó** → giữ nó sạch, ít người dùng |
| **Member account** | Account con. Tạo qua Org thì có sẵn role `OrganizationAccountAccessRole` (management assume vào được, quyền Admin) |
| **OU** | Nhóm account để áp chính sách chung (SCP, StackSets, tag policy) |
| **Consolidated billing** | 1 hoá đơn, **gộp mức sử dụng** để được giá bậc thang / Savings Plans dùng chung |
| **All features** | Bật SCP, tag policy, backup policy... (khác "consolidated billing only") |
| **Delegated administrator** | Giao quyền quản trị 1 dịch vụ (GuardDuty, Config, StackSets...) cho account khác thay vì management (Phase 6) |

### 2.3 IAM Identity Center
```
User "thuan" ─┬─ Group ─► gán [account shipfast-dev + permission set AdministratorAccess]
              └─────────► gán [account shipfast-prod + permission set ReadOnlyAccess]
        ↓ đăng nhập access portal (có MFA)
Trong shipfast-dev xuất hiện role AWSReservedSSO_AdministratorAccess_xxxx
```
- **Permission set** = "mẫu quyền" (policy + session duration). Gán vào account nào thì Identity Center **tự tạo role** ở account đó.
- **Instance**: organization instance (gắn Org, dùng được cho nhiều account) vs account instance (chỉ 1 account, cho app).
- CLI: `aws configure sso` tạo `sso-session` + profile; `aws sso login --sso-session shipfast` lấy token (hết hạn → lỗi "Token has expired").

### 2.4 Bảo vệ root + chi phí
- Root: **MFA**, **không access key**, chỉ dùng cho việc bắt buộc root (đổi thông tin billing, đóng account, khôi phục...).
- **Budgets**: ngưỡng actual/forecast → email/SNS. Budget **không tự dừng chi tiêu** (trừ khi cấu hình budget actions).
- Gmail alias `ban+shipfast-dev@gmail.com`: mỗi account cần **email riêng duy nhất**; alias `+` vẫn về cùng hộp thư.

---

## 3. Terraform và state (A1)

### 3.1 Terraform làm gì
Bạn **khai báo trạng thái mong muốn** (HCL) → Terraform so với **state** (thứ nó nhớ đã tạo) và **thực tế** (gọi API refresh) → lập **kế hoạch** tạo/sửa/xoá → thực hiện theo đúng thứ tự phụ thuộc.

```
code (.tf) ──┐
state ───────┼──► terraform plan ──► "+ 3 to add, ~ 1 to change, - 0 to destroy"
thực tế AWS ─┘                         └─► terraform apply ──► gọi API ──► cập nhật state
```

### 3.2 Khối xây dựng
| Khối | Vai trò | Ví dụ project |
|---|---|---|
| `provider` | Kết nối tới AWS (region, credential, `default_tags`, `allowed_account_ids`) | `providers.tf` |
| `resource` | Thứ Terraform **tạo và quản lý** | `aws_vpc`, `aws_lb` |
| `data` | **Đọc** thứ có sẵn, không quản lý | `aws_ecr_repository` (repo do bootstrap tạo), AMI từ SSM |
| `variable` (+ `validation`, `sensitive`) | Đầu vào | `initial_image_tag` chỉ nhận git SHA |
| `output` | Đầu ra | `alb_url` |
| `locals` | Biến nội bộ tính toán | `name_prefix = "shipfast-dev"` |
| `module` | Gói tái sử dụng | `modules/vpc` gọi từ `envs/dev` |

### 3.3 `count` vs `for_each`
| | `count = 2` | `for_each = toset(["blue","green"])` |
|---|---|---|
| Địa chỉ | `aws_x.this[0]`, `[1]` | `aws_x.this["blue"]`, `["green"]` |
| Xoá phần tử giữa | **Đánh số lại** → Terraform xoá/tạo lại phần tử phía sau | Chỉ phần tử đó bị xoá |
| Dùng khi | Bật/tắt (`count = var.enable ? 1 : 0` — WAF A6) | Tập có tên ổn định (subnet theo AZ, target group theo màu) |

### 3.4 `lifecycle`
| Thuộc tính | Tác dụng | Project |
|---|---|---|
| `prevent_destroy` | `plan` báo lỗi nếu định xoá | Bucket state |
| `ignore_changes` | Không "kéo" thuộc tính về code nếu bị đổi bên ngoài | Trọng số listener, `desired_capacity`, image tag (A5 điều khiển) |
| `create_before_destroy` | Tạo cái mới trước khi xoá cái cũ (tránh gián đoạn) | Khái niệm |

### 3.5 State — thứ quan trọng nhất
- State = **bản đồ** giữa code và tài nguyên thật (`aws_vpc.this` ↔ `vpc-0abc...`) + thuộc tính đã biết.
- **Chứa giá trị nhạy cảm** (mật khẩu nếu truyền thẳng, private key...) **dưới dạng plaintext** → bảo vệ như secret: bucket mã hoá, chặn public, chỉ TLS, quyền đọc hạn chế. (RDS `manage_master_user_password` giúp mật khẩu **không** vào state.)
- **Remote state** (S3): cả nhóm + CI dùng chung, không mất khi đổi máy. **Versioning** → khôi phục được state cũ khi lỡ hỏng.
- **Locking**: hai người `apply` cùng lúc → state hỏng. `use_lockfile = true` tạo file `<key>.tflock` bằng **S3 conditional write** (ghi chỉ khi chưa tồn tại). Cách cũ: bảng DynamoDB.
- Lệnh state hay dùng: `terraform state list`, `state show`, `import` (đưa tài nguyên có sẵn vào quản lý), `state mv` (đổi địa chỉ khi refactor), `force-unlock` (lock bị kẹt).

### 3.6 Bài toán con gà – quả trứng
Bucket lưu state phải tồn tại **trước** khi dùng làm backend, nhưng chính bucket cũng muốn được Terraform quản lý:
1. Apply `bootstrap` với **state local**.
2. Thêm `backend.tf` trỏ vào bucket vừa tạo.
3. `terraform init -migrate-state` → chép state local lên S3, rồi xoá file local.

### 3.7 Lock file provider
`.terraform.lock.hcl` ghi **version chính xác** + **hash** của provider → mọi máy/CI dùng đúng bản đó (chống supply chain). Hash theo từng nền tảng (`h1:` cho gói đã giải nén, `zh:` cho file zip của từng OS/CPU) → thêm đủ hash Linux để CI chạy được: `terraform providers lock -platform=linux_amd64 -platform=darwin_arm64`.

### 3.8 Chốt an toàn
- `allowed_account_ids`: profile nhầm sang prod → Terraform **từ chối chạy**.
- `default_tags`: mọi tài nguyên có `Project/Env/ManagedBy` (lọc chi phí, tìm tài nguyên sót).
- **Tách stack theo vòng đời**: `bootstrap` (state, OIDC, ECR, SNS, budget — hiếm khi đổi, không bao giờ destroy) và `envs/dev` (destroy mỗi tối). Stack nhỏ → plan nhanh, "bán kính nổ" nhỏ.

### 3.9 Terraform ↔ CloudFormation (chuẩn bị Phase 1)
| | Terraform | CloudFormation |
|---|---|---|
| State | Tự giữ (S3) | **AWS giữ** trong stack |
| Xem trước | `plan` | **Change set** |
| Tái sử dụng | Module | Nested stack, module CFN, CDK construct |
| Nhiều account/region | Nhiều provider/workspace | **StackSets** |
| Rollback khi lỗi | Không tự rollback (dừng giữa chừng) | **Tự rollback** về trạng thái trước |
| Phát hiện lệch | `plan` (refresh) | **Drift detection** |
| Đa cloud | Có | Chỉ AWS |
