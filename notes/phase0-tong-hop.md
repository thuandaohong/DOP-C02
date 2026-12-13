# Tổng hợp kiến thức Phase 0 + 0a (B1–B2, A1–A6)

> Tổng hợp từ tài liệu `docs/labs/` và code `terraform/`, `.github/`, `scripts/`.
> ⚠️ A1–A6 đã viết code + tài liệu nhưng **chưa apply lên AWS**: chạy lab xong, bổ sung lỗi thực tế gặp phải vào cuối file.

**Bản chi tiết:**
| File | Nội dung |
|---|---|
| [1/3 Container, account, Terraform](phase0-chi-tiet-1-nen-terraform.md) | Mục A1–A3 |
| [2/3 Mạng, compute, ALB, ASG, RDS, ECR](phase0-chi-tiet-2-mang-compute.md) | Mục A4–A5 |
| [3/3 CI/CD, deploy, observability, hardening](phase0-chi-tiet-3-cicd-deploy-observability.md) | Mục A6–A8 |
| [IAM chi tiết](phase0-iam-chi-tiet.md) | Phần B |

---

## PHẦN A — Kiến thức cloud theo chủ đề

### A1. Container & app (B1)
- **12-factor**: config qua biến môi trường, log ra stdout (JSON), app stateless.
- **Dockerfile multi-stage**: `builder` → `test` (ruff + pytest, build fail nếu test fail) → `runtime` (không có công cụ dev, user non-root uid 10001, `HEALTHCHECK`).
- **Liveness vs readiness**: `/health` không chạm DB (ALB dùng) — `/ready` kiểm tra DB (trả 503). Health check gọi DB → DB chậm làm ALB đá hết máy.
- **Kiến trúc CPU**: Mac M-series build **arm64** → chạy trên EC2 **Graviton (t4g)**; sai kiến trúc → `exec format error`.

### A2. Tổ chức account (B2)
- **AWS Organizations**: management account + OU (`Workloads/Dev`, `Workloads/Prod`) + member account; **consolidated billing**.
- **IAM Identity Center** (SSO): user/group → **permission set** → gán vào account → sinh role `AWSReservedSSO_*` trong account đó. CLI: `aws configure sso`, `aws sso login`.
- Root: bật MFA, **không có access key**. Budgets cảnh báo chi phí.

### A3. Terraform & state (A1)
- Workflow `init → plan → apply → destroy`; provider, resource, data source, variable (+ `validation`, `sensitive`), output, `locals`, module, `for_each` vs `count`, `depends_on`, `lifecycle` (`prevent_destroy`, `ignore_changes`).
- **Remote state** trên S3 (versioning, mã hoá, chặn public, chỉ TLS) + **khoá state bằng `use_lockfile`** (không cần DynamoDB từ TF 1.10). State chứa secret → bảo vệ như secret.
- **Bài toán con gà – quả trứng**: bucket state tạo bằng state local, rồi `init -migrate-state` lên S3.
- `allowed_account_ids` (chặn apply nhầm account), `default_tags`.
- **Lock file** `.terraform.lock.hcl` có hash nhiều nền tảng (`providers lock -platform=...`) để CI Linux dùng được.
- **Tách stack theo vòng đời**: `bootstrap` (sống lâu: state, OIDC, ECR, SNS, budget) vs `envs/dev` (tạo/xoá mỗi buổi).

### A4. Mạng VPC (A2)
- VPC `/16`, **subnet nằm trong đúng 1 AZ**, AWS giữ 5 IP mỗi subnet. 3 tầng × 2 AZ: **public** (ALB, NAT) / **app** (EC2) / **db** (RDS, không ra internet).
- **Public hay private do route table quyết định**: `0.0.0.0/0 → IGW` (public), `→ NAT` (private), không có route (isolated).
- **NAT Gateway**: chỉ đi ra; tính tiền giờ + GB; **1 NAT/AZ cho HA** (NAT nằm 1 AZ, AZ đó chết → AZ kia mất đường ra).
- **VPC endpoint**: **Gateway** (S3, DynamoDB — miễn phí, gắn vào route table) vs **Interface/PrivateLink** (ENI có IP trong subnet, tính tiền theo giờ × AZ, cần private DNS + SG).
- **Security Group** (stateful, chỉ allow, gắn ENI, **tham chiếu SG khác**) vs **NACL** (stateless, có deny, cấp subnet). Khoá **default SG**.
- **VPC Flow Logs** → CloudWatch Logs (ACCEPT/REJECT, điều tra "sao không kết nối được").

### A5. Compute + load balancing + DB + registry (A3)
- **ECR**: tag **IMMUTABLE** + tag = git SHA (artifact bất biến), scan on push, lifecycle policy.
- **ALB**: L7, ≥ 2 AZ, **target group** (instance / ip / lambda), health check (interval × threshold = thời gian phát hiện), **deregistration delay** (connection draining), `drop_invalid_header_fields`, **access log → S3 (chỉ SSE-S3)**.
- **Listener forward có trọng số** (weighted target groups) — nền của blue/green/canary.
- **Launch template** (có version; launch configuration đã ngừng) + **ASG**: rải AZ, `health_check_type = ELB` (thay máy khi APP hỏng) + **grace period** (ngắn hơn thời gian boot → thay máy liên tục).
- **AMI từ SSM public parameter** (không hard-code `ami-xxx`). **User data** chạy 1 lần lúc boot, log ở `/var/log/cloud-init-output.log`.
- **IMDSv2** (`http_tokens = required`, hop limit 2 cho container) — chống SSRF lấy credential.
- **Session Manager** thay SSH: không port 22, không key pair, có log, phân quyền bằng IAM.
- **RDS**: subnet group ≥ 2 AZ, `manage_master_user_password` (mật khẩu ở Secrets Manager, không nằm trong state), **storage autoscaling**, mã hoá chỉ bật được lúc tạo, Multi-AZ (standby, cùng DNS), backup + **PITR**, `deletion_protection`, final snapshot.
- **CloudWatch Logs** qua Docker driver `awslogs`; log group tạo trước để đặt **retention**.

### A6. CI/CD (A4)
- **CI tạo artifact** (image đã test + quét), **CD triển khai đúng artifact đó**; build 1 lần, scan đúng image đó, push đúng image đó.
- GitHub Actions: workflow / job / step, `needs`, `if`, `permissions` tối thiểu, `concurrency` (deploy **xếp hàng, không huỷ giữa chừng**), **environment + required reviewer** (≈ manual approval), path filter (bẫy required check).
- Terraform trong CI: **plan ở PR (read-only) → comment vào PR → apply sau duyệt** (apply đúng file plan). `-input=false`, `-lock-timeout`, `TF_IN_AUTOMATION`.
- **Shift-left security**: ruff/pytest, **Trivy** (CVE image), tflint, checkov. Bảo mật workflow: không `pull_request_target`, đưa input qua `env` (chống **script injection**), pin action theo SHA.
- Idempotent khi re-run: kiểm tra tag đã tồn tại trước khi push (repo immutable).

### A7. Chiến lược deploy (A5)
- All-at-once, rolling, rolling + batch, **immutable**, **blue/green**, **canary**, **linear** — downtime / tốc độ rollback / chi phí.
- Blue/green tự làm: màu idle ← image mới → healthy → **smoke test qua header rule** → chuyển 10/50/100% với **bake time** → **tự rollback khi alarm** → giữ màu cũ 15' → tắt.
- **Ranh giới Terraform ↔ pipeline**: `ignore_changes` cho trọng số listener, `desired_capacity`, tag image (SSM).
- Nguồn sự thật dùng chung: **SSM Parameter Store** (`active_color`, `image_tag`).
- Metric ALB trễ ~1–2 phút → bake ≥ 3 phút; dev không có traffic → **traffic giả** (production: Synthetics).
- **DB dùng chung 2 màu** → migration phải tương thích ngược (expand → contract).
- Bash: `set -e` **không** hiệu lực trong hàm gọi ở vế trái `||` → lệnh quan trọng tự `|| die`.

### A8. Observability & hardening (A6)
- **CloudWatch Agent** cho RAM / % đĩa (EC2 mặc định không có), config ở SSM Parameter `AmazonCloudWatch-*`.
- **Metric filter** (log → metric, chỉ log mới) vs subscription filter vs Logs Insights.
- Alarm: period, **M of N**, **percentile p90**, `treat_missing_data`; **composite alarm** chống alarm fatigue; `set-alarm-state` để test.
- **EventBridge**: phản ứng **sự kiện** (ASG launch lỗi), content filtering (`prefix`), **input transformer**.
- **SNS**: topic policy cho service principal; SSE bằng `aws/sns` làm hỏng publish từ CloudWatch/EventBridge.
- **Budgets** (actual/forecast), **cost allocation tags** (activate ở management account), `default_tags` không lan xuống EC2 do ASG tạo.
- **WAF** (managed rules, SQLi, rate-based, `count` mode, log `aws-waf-logs-*`, không gắn NLB). **TLS**: ACM + `ELBSecurityPolicy-TLS13-1-2-*`, redirect 80→443.
- **Teardown có kiểm tra sót**; deletion protection chặn cả `terraform destroy`.

---

## PHẦN B — IAM: policy, role, trust, quyền (trọng tâm)

> Bản giải thích chi tiết, có JSON thật và tình huống từng bước: [phase0-iam-chi-tiet.md](phase0-iam-chi-tiet.md)

### B1. Các loại policy

| Loại | Gắn vào | Trả lời câu hỏi | Gặp ở đâu trong project |
|---|---|---|---|
| **Identity-based — AWS managed** | User / group / role | Principal này được làm gì | `ReadOnlyAccess`, `AdministratorAccess`, `AmazonSSMManagedInstanceCore`, `AmazonEC2ContainerRegistryPullOnly`, `CloudWatchAgentServerPolicy` |
| **Identity-based — customer managed** | Như trên, tái sử dụng được | — | (chưa dùng; production nên dùng thay inline lặp lại) |
| **Inline policy** | Đúng 1 principal, sống/chết cùng nó | Quyền riêng, gắn chặt | `terraform-state-lock` (role plan), `app-runtime` (role EC2), `ecr-push-shipfast` |
| **Trust policy** (assume role policy) | Role | **AI** được assume role này | Mọi role: OIDC GitHub, `ec2.amazonaws.com`, Identity Center |
| **Resource-based policy** | Tài nguyên (S3, SNS, ECR, KMS, SQS, Lambda...) | Ai (kể cả account khác / service) được làm gì **với tài nguyên này** | Bucket policy state (chặn non-TLS), bucket policy ALB log (ELB service account), SNS topic policy (CloudWatch/EventBridge/Budgets) |
| **Permission set** | Identity Center → account | Người dùng SSO có quyền gì ở account nào | `AdministratorAccess` (4h), `ReadOnlyAccess` (8h) |
| **SCP** (Organizations) | OU / account | **Trần quyền** tối đa (không cấp quyền) | Chưa làm — B28. **Không tác động management account** |
| **Permissions boundary** | User / role | Trần quyền cho 1 principal | Chưa làm — B27 (đề xuất cho role apply thay vì Admin) |
| **Session policy** | Lúc assume role | Thu hẹp thêm cho phiên đó | Khái niệm |
| **ACL** (S3) | Bucket/object | Cơ chế cũ | Đã **tắt** bằng `BucketOwnerEnforced` |

### B2. Thứ tự đánh giá quyền (rút gọn)
```
1. Có Deny tường minh ở BẤT KỲ policy nào?          → DENY
2. SCP (nếu account trong Org) không cho phép?       → DENY
3. Resource policy cho phép (cùng account)?          → có thể ALLOW
4. Identity policy cho phép?                         → cần có Allow
5. Permissions boundary / session policy chặn?       → DENY
6. Không có Allow nào                                → DENY ngầm định (implicit deny)
```
- Cùng account: identity **hoặc** resource policy cho phép là đủ (trừ KMS key policy, trust policy — bắt buộc phía tài nguyên cho phép).
- **Khác account: phải cả hai phía cho phép** (identity bên gọi + resource/trust bên nhận).

### B3. Các loại principal đã dùng

| Principal | Ví dụ | Dùng khi |
|---|---|---|
| `AWS` — account | `arn:aws:iam::<id>:root` | "Cả account" (thực tế là các principal của account **có quyền IAM tương ứng**) — topic policy `AccountOwner` |
| `AWS` — service account của AWS | ELB service account `127311923021` (us-east-1) | Bucket policy cho ALB ghi access log |
| `Service` | `ec2.amazonaws.com`, `vpc-flow-logs.amazonaws.com`, `cloudwatch.amazonaws.com`, `events.amazonaws.com`, `budgets.amazonaws.com` | Cho **dịch vụ AWS** assume role / publish |
| `Federated` | OIDC provider `token.actions.githubusercontent.com` | GitHub Actions assume role không cần key |
| Identity Center | role `AWSReservedSSO_*` (SAML) | Người dùng đăng nhập SSO |

### B4. Tất cả role trong project

| Role | Trust (ai assume) | Điều kiện trust | Quyền | Vì sao thiết kế vậy |
|---|---|---|---|---|
| `gha-shipfast-dev-plan` | OIDC GitHub | `sub = repo:…:pull_request`, `aud = sts.amazonaws.com` | `ReadOnlyAccess` + inline ghi/xoá file khoá state | PR = code chưa review → chỉ đọc |
| `gha-shipfast-dev-apply` | OIDC GitHub | `sub = repo:…:environment:dev` | `AdministratorAccess` (lab) | Chỉ chạy sau khi người duyệt bấm Approve |
| `gha-shipfast-ecr-push` | OIDC GitHub | `sub = repo:…:ref:refs/heads/main` | Inline: `GetAuthorizationToken` (`*`) + push **chỉ repo shipfast** | Merge app không cần duyệt; job build không cầm Admin |
| `shipfast-dev-app-instance` (+ instance profile `shipfast-dev-app`) | `ec2.amazonaws.com` | — | SSM core, ECR pull-only, CloudWatch Agent, inline: **1 secret**, parameter `/shipfast/dev/*`, ghi **1 log group** | EC2 không có access key; credential tạm qua IMDS |
| Role Flow Logs (module vpc) | `vpc-flow-logs.amazonaws.com` | — | Ghi log vào log group flow logs | Dịch vụ cần role để ghi log |
| `AWSReservedSSO_AdministratorAccess_*` / `ReadOnlyAccess_*` | Identity Center (SAML) | — | Theo permission set | Do Identity Center tự tạo/quản lý — không sửa tay |
| `OrganizationAccountAccessRole` | Management account | — | Admin trong member account | Tự có khi tạo account qua Organizations |
| Service-linked roles (`AWSServiceRoleForAutoScaling`, `…ElasticLoadBalancing`, `…RDS`...) | Dịch vụ tương ứng | — | Do AWS định nghĩa sẵn | Tự tạo lần đầu dùng dịch vụ, không sửa được |

### B5. OIDC GitHub → AWS (chi tiết)
```
Job (permissions: id-token: write)
 → GitHub ký JWT: iss=token.actions.githubusercontent.com, aud=sts.amazonaws.com, sub=repo:<owner>/<repo>:<ngữ cảnh>
 → sts:AssumeRoleWithWebIdentity(role)
 → STS kiểm tra chữ ký (OIDC provider), aud, sub so với trust policy
 → credential tạm ≤ max_session_duration (1h)
```

| Ngữ cảnh job | Claim `sub` |
|---|---|
| Pull request | `repo:…:pull_request` |
| Push nhánh, **không** environment | `repo:…:ref:refs/heads/<nhánh>` |
| Job có `environment: X` | `repo:…:environment:X` (**luôn**, kể cả chạy trên main) |

- **Bắt buộc giới hạn `sub`**: để `repo:*` → mọi repo GitHub assume được role của bạn.
- Lỗi `Not authorized to perform sts:AssumeRoleWithWebIdentity` → so `sub` trong CloudTrail với trust policy; thiếu `id-token: write`.
- Dấu vết: CloudTrail `AssumeRoleWithWebIdentity` cho biết repo/nhánh/job nào đã vào AWS.

### B6. Credential trên EC2
- **Instance profile** = vỏ chứa đúng 1 role → gắn vào launch template. Console tự tạo profile cùng tên role; Terraform/CLI phải tạo riêng.
- SDK/CLI/Docker lấy credential tạm từ **IMDS** (`169.254.169.254`), tự gia hạn.
- **IMDSv2**: PUT lấy token trước → chống SSRF. **Hop limit 2**: container sau Docker bridge cần thêm 1 hop.
- **IAM lan truyền chậm vài giây**: EC2 boot trước khi policy gắn xong → user data lỗi → `depends_on` các policy attachment.

### B7. Condition key đã dùng

| Condition | Ở đâu | Tác dụng |
|---|---|---|
| `token.actions.githubusercontent.com:sub` / `:aud` | Trust 3 role GitHub | Chỉ đúng repo + ngữ cảnh |
| `aws:SecureTransport = false` → **Deny** | Bucket policy state | Chặn truy cập không TLS |
| `aws:SourceAccount` | SNS topic policy | Chống **confused deputy** (account khác lợi dụng service AWS) |

### B8. Least privilege — các kỹ thuật đã áp dụng
1. **Mỗi ngữ cảnh một role** (plan / apply / push) thay vì 1 role Admin dùng chung.
2. **Resource cụ thể** thay vì `*`: 1 secret ARN, 1 repo ECR, `parameter/shipfast/dev/*`, `log-group:…:*`, prefix `AWSLogs/<account>/` cho ALB log. Ngoại lệ hợp lệ: `ecr:GetAuthorizationToken` bắt buộc `*`.
3. **Không cấp quyền thừa**: không `logs:CreateLogGroup` cho app (log group tạo sẵn có retention); ECR **PullOnly** thay vì ReadOnly.
4. **Không secret dài hạn**: OIDC thay access key; RDS tự quản mật khẩu (Secrets Manager); EC2 dùng role.
5. **Tên tài nguyên là một phần của quyền**: `AmazonCloudWatch-*` (agent đọc config), `aws-waf-logs-*` (WAF log).
6. **Biết chỗ còn rộng**: role apply = Admin (lab) → production: permissions boundary / quyền thu hẹp (B27).

### B9. "Policy" ngoài IAM trong project

| Thứ | Loại | Ghi nhớ |
|---|---|---|
| Security group chain `alb-sg → app-sg → db-sg` | Tường lửa ENI, stateful | Tham chiếu SG thay vì CIDR |
| Default SG bị khoá | Hardening | Tài nguyên quên chỉ định SG không tự thông nhau |
| S3 Public Access Block + `BucketOwnerEnforced` | Chặn public / tắt ACL | Bật cho mọi bucket |
| ECR lifecycle policy | Dọn image | rulePriority nhỏ xét trước |
| S3 lifecycle (noncurrent 90 ngày, log 7 ngày) | Dọn dữ liệu | Kèm versioning |
| Environment protection rules (GitHub) | Cổng duyệt | Deployment branches = `main` |
| Ruleset `main` | Bảo vệ nhánh | Cấm push thẳng, bắt PR |
| Stack/Org: SCP, tag policy | Organizations | Phase 6 (B28) |

### B10. Bẫy hay gặp (đề thi + thực tế)
- Trust policy sai `sub` / quên `aud`; job có `environment` nhưng trust ghi `ref:`.
- SNS mã hoá bằng `aws/sns` → CloudWatch không publish được.
- ALB access log với SSE-KMS → không ghi được (chỉ SSE-S3).
- `default_tags` không lan xuống EC2 do ASG tạo.
- **SCP không ảnh hưởng management account**; SCP không cấp quyền, chỉ giới hạn.
- Resource policy cross-account cần **cả hai phía** cho phép.
- `AWSReservedSSO_*` do Identity Center quản lý — sửa permission set, không sửa role.

---

## Lỗi thực tế khi chạy lab (bổ sung sau)
- …
