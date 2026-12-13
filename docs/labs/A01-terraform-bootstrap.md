# A1 — Terraform nền + remote state + OIDC cho GitHub Actions

> **Mục tiêu:** dựng "móng" cho toàn bộ Phase 0a:
> 1. Hiểu Terraform đủ để đọc và viết các module sau này.
> 2. Có **S3 bucket lưu state** an toàn, có khoá (lock).
> 3. Có **OIDC role** để GitHub Actions vào AWS **không cần access key**.
> 4. Có thư mục `envs/dev` dùng remote state, apply thử thành công.
>
> **Account:** `shipfast-dev` (021785095374) · **Region:** `us-east-1` · **Thời gian:** ~2–2,5h
> **Chi phí:** ~$0 (S3 vài KB, IAM miễn phí). Phần bootstrap **giữ lại lâu dài**, không destroy cuối buổi.

---

## Phần 0. Hiểu trước khi gõ (20 phút)

### 0.1 Terraform là gì, khác CloudFormation thế nào?

Terraform là công cụ IaC: bạn **mô tả trạng thái mong muốn** bằng file `.tf` (ngôn ngữ HCL), Terraform tự tính ra cần tạo, sửa hay xoá gì để AWS khớp với mô tả.

| | Terraform | CloudFormation |
|---|---|---|
| Ai giữ state | **Bạn** (file state, thường lưu trên S3) | **AWS** giữ (stack) |
| Xem trước thay đổi | `terraform plan` | Change set |
| Đa cloud | Có (AWS, GCP, GitHub, Cloudflare…) | Chỉ AWS |
| Ngôn ngữ | HCL | YAML / JSON |
| Rollback khi lỗi | **Không tự rollback**, dừng giữa chừng, sửa rồi apply lại | Tự rollback về trạng thái cũ |
| Đề DOP-C02 | Không thi | **Thi nhiều** |

> Học Terraform trước rồi sang CloudFormation (Phase 1) giúp bạn **so sánh được**, và đề hay hỏi đúng những điểm khác biệt ở bảng trên ở phía CloudFormation.

### 0.2 Vòng làm việc

```
viết .tf ──► terraform init ──► terraform plan ──► terraform apply ──► (terraform destroy)
              tải provider,       so sánh code        thực hiện thay đổi,
              cấu hình backend    với state + AWS     ghi lại vào state
```

| Lệnh | Làm gì |
|---|---|
| `terraform init` | Tải provider (plugin AWS), cấu hình backend (nơi lưu state). Chạy lần đầu và mỗi khi đổi provider, backend hay module |
| `terraform fmt` | Tự format code cho đẹp, chuẩn |
| `terraform validate` | Kiểm tra cú pháp và tham chiếu (không gọi AWS) |
| `terraform plan` | Hiện **sẽ** tạo (`+`), sửa (`~`), xoá (`-`), thay thế (`-/+`) gì. **Không thay đổi gì** |
| `terraform apply` | Chạy plan rồi hỏi `yes` để thực hiện |
| `terraform destroy` | Xoá mọi thứ trong state |
| `terraform state list` | Liệt kê tài nguyên Terraform đang quản lý |
| `terraform output` | In các output |

### 0.3 Các khối cơ bản của HCL

```hcl
terraform {                      # cấu hình bản thân Terraform
  required_version = ">= 1.10"
  required_providers { aws = { source = "hashicorp/aws", version = "~> 6.0" } }
  backend "s3" { ... }           # nơi lưu state
}

provider "aws" {                 # cấu hình kết nối tới AWS
  region = var.region
}

variable "region" {              # đầu vào (giống tham số hàm)
  type    = string
  default = "us-east-1"
}

locals {                         # biến nội bộ, tính toán trung gian
  bucket_name = "shipfast-tfstate-${data.aws_caller_identity.current.account_id}"
}

data "aws_caller_identity" "current" {}   # ĐỌC thông tin có sẵn (không tạo gì)

resource "aws_s3_bucket" "state" {        # TẠO / quản lý một tài nguyên
  bucket = local.bucket_name               # loại = aws_s3_bucket, tên nội bộ = state
}

output "bucket_name" {                     # đầu ra (in ra / cho module khác dùng)
  value = aws_s3_bucket.state.bucket
}
```

- **Tham chiếu** giữa các khối: `aws_s3_bucket.state.arn`, `var.region`, `local.bucket_name`, `data.aws_caller_identity.current.account_id`.
- **Thứ tự không quan trọng**: Terraform tự dựng đồ thị phụ thuộc từ các tham chiếu. Tài nguyên B dùng `aws_s3_bucket.state.id` thì bucket được tạo trước.
- Mọi file `.tf` trong **một thư mục** được gộp lại thành một cấu hình. Chia file (`main.tf`, `variables.tf`…) chỉ để dễ đọc.
- **Module** = một thư mục `.tf` được gọi từ chỗ khác bằng khối `module "x" { source = "../modules/vpc" }`. Sẽ dùng ở A2.

### 0.4 State là gì, vì sao phải để trên S3?

**State** (`terraform.tfstate`) là file JSON Terraform dùng để nhớ *"tài nguyên `aws_s3_bucket.state` trong code ứng với bucket thật tên X"*. Không có state thì Terraform không biết cái gì do nó tạo ra.

| Vấn đề nếu để state trên máy | Giải pháp |
|---|---|
| Mất máy là mất state, Terraform "quên" toàn bộ hạ tầng | Lưu state trên **S3**, bật **versioning** để khôi phục bản cũ |
| GitHub Actions (A4) không đọc được state trên máy bạn | S3 thì ai có quyền cũng đọc được |
| 2 người (hoặc bạn + CI) apply cùng lúc làm hỏng state | **Lock**: ai apply trước thì giữ khoá, người sau phải chờ |
| State chứa **secret dạng chữ thường** (mật khẩu DB, key…) | Bucket **mã hoá**, **chặn public**, giới hạn quyền đọc. **Không bao giờ commit state lên git** |

**Lock kiểu mới:** từ Terraform 1.10, backend S3 tự khoá bằng một file `.tflock` nằm cạnh state (`use_lockfile = true`). Trước đây phải dùng thêm một **DynamoDB table**, cách đó giờ đã deprecated. Bạn sẽ còn gặp DynamoDB lock trong tài liệu cũ.

### 0.5 Bài toán "con gà – quả trứng" của bootstrap

Muốn lưu state trên S3 thì phải có bucket, nhưng bucket cũng nên tạo bằng Terraform. Cách giải:

```
Bước 1: bootstrap/ tạo bucket, state tạm để LOCAL (trên máy)
Bước 2: thêm backend "s3" vào bootstrap/ → terraform init -migrate-state
        → Terraform chuyển state của chính bootstrap lên bucket vừa tạo
Bước 3: envs/dev/ dùng backend S3 ngay từ đầu
```

### 0.6 OIDC: GitHub Actions vào AWS không cần access key

**Cách cũ (không nên dùng):** tạo IAM user, lấy access key, dán vào GitHub Secrets. Key sống mãi, lộ là nguy hiểm.

**Cách mới, OIDC (OpenID Connect):**

```
GitHub Actions job                         AWS
──────────────────                         ───
1. Xin GitHub một JWT token đã ký,
   trong đó ghi: repo nào, branch nào,
   environment nào, event gì
                        ── token ──►  2. STS kiểm tra:
                                         - chữ ký đúng của GitHub? (OIDC provider)
                                         - aud = sts.amazonaws.com?
                                         - sub khớp điều kiện trong trust policy của role?
                        ◄── credential tạm (1h) ──  3. AssumeRoleWithWebIdentity
4. Dùng credential gọi AWS
```

- Không có secret nào lưu trong GitHub. Credential **tự hết hạn**.
- **`sub` (subject) claim** là chìa khoá bảo mật. Nó cho biết token đến từ đâu:

  | Tình huống trong workflow | Giá trị `sub` |
  |---|---|
  | Job có `environment: dev` | `repo:thuandaohong/DOP-C02:environment:dev` |
  | Job chạy do pull request | `repo:thuandaohong/DOP-C02:pull_request` |
  | Push lên nhánh main (không có environment) | `repo:thuandaohong/DOP-C02:ref:refs/heads/main` |

- Trust policy của role **phải giới hạn `sub`**. Nếu để `repo:*` thì **mọi repo trên GitHub** đều assume được role của bạn. Đây là lỗi bảo mật kinh điển.

### 0.7 Thiết kế 2 role (least privilege)

| Role | Ai dùng (`sub`) | Quyền | Dùng ở |
|---|---|---|---|
| `gha-shipfast-dev-plan` | `...:pull_request` | **ReadOnlyAccess** + đọc state + ghi / xoá file lock | `terraform plan` khi mở PR (A4) |
| `gha-shipfast-dev-apply` | `...:environment:dev` | **AdministratorAccess** (lab) | `terraform apply` + deploy sau khi merge (A4, A5) |

- PR có thể đến từ code chưa review, nên chỉ cho **đọc**. Apply chỉ chạy trong GitHub **environment `dev`**, nơi có thể bắt buộc người duyệt (A4).
- AdministratorAccess cho role apply là **chấp nhận được cho lab**. Production thật sẽ thu hẹp quyền hoặc gắn **permissions boundary** (B27).

> 💡 **Nhớ cho đề:** đây là **web identity federation**, API `sts:AssumeRoleWithWebIdentity`. Cùng cơ chế với EKS IRSA và Cognito. Đề hay hỏi *"cách an toàn nhất để CI/CD bên ngoài truy cập AWS"* → OIDC + role, giới hạn bằng condition, không dùng access key.

---

## Phần 1. Chuẩn bị (10 phút)

### 1.1 Đăng nhập và chọn đúng account
```bash
aws sso login --sso-session shipfast
export AWS_PROFILE=shipfast-dev
aws sts get-caller-identity --query Account --output text   # phải ra 021785095374
terraform version                                            # >= 1.10
```

> **Vì sao dùng biến `AWS_PROFILE` thay vì ghi `profile = "shipfast-dev"` trong code?** Trên GitHub Actions không có profile này, credential đến từ OIDC. Code không chứa profile thì chạy được ở cả 2 nơi.

### 1.2 Cấu trúc thư mục sẽ tạo
```
terraform/
├── bootstrap/                 # chạy 1 lần, giữ lâu dài
│   ├── versions.tf
│   ├── providers.tf
│   ├── variables.tf
│   ├── state_bucket.tf
│   ├── github_oidc.tf
│   ├── outputs.tf
│   └── backend.tf             # thêm ở Phần 3 (sau khi có bucket)
├── envs/
│   └── dev/                   # môi trường dev, A2–A6 sẽ thêm vào đây
│       ├── versions.tf
│       ├── backend.tf
│       ├── providers.tf
│       ├── variables.tf
│       ├── main.tf
│       └── outputs.tf
└── modules/                   # A2 trở đi: vpc/, alb/, asg/...
```

---

## Phần 2. Bootstrap: state bucket + OIDC (40 phút)

### 2.1 `bootstrap/versions.tf`
```hcl
terraform {
  required_version = ">= 1.10" # cần >= 1.10 cho use_lockfile

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0" # cho phép 6.x, không tự nhảy lên 7.0
    }
  }
}
```
- `~> 6.0` = "từ 6.0 trở lên nhưng dưới 7.0". Bản major mới có thể có thay đổi phá vỡ tương thích, nên khoá lại.
- Sau `init`, Terraform tạo file **`.terraform.lock.hcl`** ghi chính xác phiên bản provider đã dùng. **Commit file này** để máy bạn và CI dùng đúng cùng một phiên bản.

### 2.2 `bootstrap/providers.tf`
```hcl
provider "aws" {
  region = var.region

  # Chốt an toàn: lỡ dùng nhầm profile (mgmt / prod) thì Terraform DỪNG ngay
  allowed_account_ids = [var.account_id]

  # Gắn tag cho MỌI tài nguyên tạo bởi provider này
  default_tags {
    tags = {
      Project   = "shipfast"
      Env       = "dev"
      ManagedBy = "terraform"
      Stack     = "bootstrap"
    }
  }
}
```
- **`allowed_account_ids`** là thói quen rất đáng có. Bạn có 3 account, chỉ cần quên `export AWS_PROFILE` là có thể tạo nhầm tài nguyên vào mgmt.
- **`default_tags`**: tag dùng để lọc chi phí (Cost Explorer) và quản trị. Khỏi phải ghi tag ở từng resource.

### 2.3 `bootstrap/variables.tf`
```hcl
variable "region" {
  type    = string
  default = "us-east-1"
}

variable "account_id" {
  description = "Account dev — chặn apply nhầm account"
  type        = string
  default     = "021785095374"
}

variable "github_repo" {
  description = "owner/repo trên GitHub (phân biệt hoa thường)"
  type        = string
  default     = "thuandaohong/DOP-C02"
}
```
> ⚠️ `sub` claim **phân biệt hoa thường**. Phải ghi đúng `DOP-C02` như tên repo trên GitHub.

### 2.4 `bootstrap/state_bucket.tf`: bucket lưu state
```hcl
locals {
  state_bucket_name = "shipfast-tfstate-${var.account_id}"
}

resource "aws_s3_bucket" "state" {
  bucket = local.state_bucket_name

  # Không cho `terraform destroy` xoá nhầm bucket chứa state của mọi môi trường
  lifecycle {
    prevent_destroy = true
  }
}

# Giữ mọi phiên bản cũ của state → state hỏng / bị ghi đè thì khôi phục được
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

# Mã hoá at-rest
resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256" # SSE-S3; production có thể dùng aws:kms + CMK
    }
  }
}

# Chặn mọi đường public (ACL lẫn bucket policy)
resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Tắt ACL, quyền chỉ quản lý bằng policy (best practice hiện tại)
resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# Chỉ chấp nhận kết nối HTTPS (mã hoá in-transit)
resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })

  # tránh xung đột khi AWS đang áp public access block
  depends_on = [aws_s3_bucket_public_access_block.state]
}

# Xoá phiên bản cũ sau 90 ngày cho đỡ rác (vẫn đủ lâu để khôi phục)
resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }
  depends_on = [aws_s3_bucket_versioning.state]
}
```

**Giải thích:**
- Tên bucket S3 phải **duy nhất trên toàn AWS**, nên gắn thêm account ID.
- Từ provider AWS v4, mỗi cấu hình của bucket (versioning, encryption, policy…) là **một resource riêng** chứ không viết lồng trong `aws_s3_bucket` như trước.
- **`prevent_destroy`**: nếu plan có hành động xoá bucket này, Terraform báo lỗi và dừng.
- **`jsonencode({...})`**: viết policy bằng cú pháp HCL rồi chuyển sang JSON. Tránh lỗi thiếu dấu phẩy so với viết JSON tay.
- **`Deny` + `aws:SecureTransport = false`**: mẫu policy rất hay gặp trong đề (bắt buộc mã hoá in-transit cho S3).

### 2.5 `bootstrap/github_oidc.tf`: OIDC provider + 2 role
```hcl
# 1) Cho AWS biết "tin tưởng token do GitHub Actions ký"
#    Mỗi account chỉ cần 1 provider cho URL này.
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"] # giá trị 'aud' trong token
  # thumbprint_list không còn bắt buộc: AWS tự xác minh CA của GitHub
}

# Hàm tạo trust policy: chỉ token có aud đúng VÀ sub khớp mới assume được
locals {
  oidc_url = "token.actions.githubusercontent.com"
}

data "aws_iam_policy_document" "trust_plan" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_url}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_url}:sub"
      values   = ["repo:${var.github_repo}:pull_request"]
    }
  }
}

data "aws_iam_policy_document" "trust_apply" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_url}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_url}:sub"
      values   = ["repo:${var.github_repo}:environment:dev"]
    }
  }
}

# 2) Role cho terraform plan (PR) — chỉ đọc
resource "aws_iam_role" "gha_plan" {
  name                 = "gha-shipfast-dev-plan"
  assume_role_policy   = data.aws_iam_policy_document.trust_plan.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "gha_plan_readonly" {
  role       = aws_iam_role.gha_plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

# plan vẫn cần GHI file lock (.tflock) vào bucket state
data "aws_iam_policy_document" "state_lock" {
  statement {
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]
  }
  statement {
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.state.arn}/*"]
  }
  statement {
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/*.tflock"]
  }
}

resource "aws_iam_role_policy" "gha_plan_state" {
  name   = "terraform-state-lock"
  role   = aws_iam_role.gha_plan.id
  policy = data.aws_iam_policy_document.state_lock.json
}

# 3) Role cho terraform apply + deploy — chỉ chạy trong environment "dev"
resource "aws_iam_role" "gha_apply" {
  name                 = "gha-shipfast-dev-apply"
  assume_role_policy   = data.aws_iam_policy_document.trust_apply.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "gha_apply_admin" {
  role       = aws_iam_role.gha_apply.name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess" # lab; thu hẹp ở B27
}
```

**Giải thích:**
- **`data "aws_iam_policy_document"`**: viết policy IAM bằng HCL, Terraform sinh ra JSON. Cách này kiểm tra cú pháp tốt hơn `jsonencode`.
- **Trust policy** (`assume_role_policy`) = **AI được assume** role. **Permission policy** (attachment, inline) = assume xong **được làm gì**. Đây là 2 loại policy khác nhau gắn trên role, đề hay hỏi.
- **`StringEquals` trên `sub`**: khớp chính xác. Có thể dùng `StringLike` với `*` nếu muốn cho nhiều nhánh (ví dụ `ref:refs/heads/release-*`), nhưng **không bao giờ** để `repo:*`.
- **Plan role** không ghi được gì ngoài file `.tflock`, nên PR có chứa code độc cũng không phá được hạ tầng.
- Role để CI **push image lên ECR** khi merge vào `main` (`sub = ref:refs/heads/main`) sẽ thêm ở **A4**, khi cần đến.

### 2.6 `bootstrap/outputs.tf`
```hcl
output "state_bucket" {
  value = aws_s3_bucket.state.bucket
}

output "gha_plan_role_arn" {
  value = aws_iam_role.gha_plan.arn
}

output "gha_apply_role_arn" {
  value = aws_iam_role.gha_apply.arn
}
```

### 2.7 Chạy bootstrap
```bash
cd terraform/bootstrap
terraform init        # tải provider AWS, tạo .terraform/ và .terraform.lock.hcl
terraform fmt         # format code
terraform validate    # "Success! The configuration is valid."
terraform plan        # đọc kỹ: phải là "Plan: 13 to add, 0 to change, 0 to destroy"
terraform apply       # gõ yes
```

**Đọc output của `plan`:**
```
  # aws_s3_bucket.state will be created
  + resource "aws_s3_bucket" "state" {
      + arn    = (known after apply)     ← giá trị chỉ biết sau khi tạo
      + bucket = "shipfast-tfstate-021785095374"
      ...
    }
Plan: 13 to add, 0 to change, 0 to destroy.
```
- `+` tạo · `~` sửa tại chỗ · `-` xoá · `-/+` **xoá rồi tạo lại** (cẩn thận: mất dữ liệu nếu là DB / bucket).

Apply xong, thư mục `bootstrap/` có file **`terraform.tfstate`** (local). File này đã bị chặn bởi `.gitignore` nên không lo commit nhầm.

---

## Phần 3. Chuyển state của bootstrap lên S3 (10 phút)

### 3.1 Tạo `bootstrap/backend.tf`
```hcl
terraform {
  backend "s3" {
    bucket       = "shipfast-tfstate-021785095374"
    key          = "bootstrap/terraform.tfstate" # đường dẫn object trong bucket
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true # khoá bằng file .tflock trên S3 (Terraform >= 1.10)
  }
}
```
> ⚠️ Khối `backend` **không dùng được biến** (`var.*`), phải ghi giá trị cố định. Đây là giới hạn của Terraform, vì backend được đọc trước khi biến được xử lý.

### 3.2 Migrate
```bash
terraform init -migrate-state
# "Do you want to copy existing state to the new backend?" → yes
```

### 3.3 Kiểm tra
```bash
aws s3 ls s3://shipfast-tfstate-021785095374/bootstrap/
# → terraform.tfstate

terraform plan
# → "No changes. Your infrastructure matches the configuration."

rm terraform.tfstate terraform.tfstate.backup   # bản local giờ không còn dùng
```

---

## Phần 4. `envs/dev`: môi trường dùng remote state ngay từ đầu (25 phút)

### 4.1 `envs/dev/versions.tf`
Giống hệt `bootstrap/versions.tf`.

### 4.2 `envs/dev/backend.tf`
```hcl
terraform {
  backend "s3" {
    bucket       = "shipfast-tfstate-021785095374"
    key          = "envs/dev/terraform.tfstate" # KHÁC key của bootstrap
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}
```
- Mỗi môi trường / stack dùng **một `key` riêng** → state tách biệt. Apply dev không bao giờ đụng state của bootstrap.

### 4.3 `envs/dev/providers.tf`
```hcl
provider "aws" {
  region              = var.region
  allowed_account_ids = [var.account_id]

  default_tags {
    tags = {
      Project   = "shipfast"
      Env       = "dev"
      ManagedBy = "terraform"
      Repo      = "DOP-C02"
    }
  }
}
```

### 4.4 `envs/dev/variables.tf`
```hcl
variable "region" {
  type    = string
  default = "us-east-1"
}

variable "account_id" {
  type    = string
  default = "021785095374"
}

variable "project" {
  type    = string
  default = "shipfast"
}

variable "env" {
  type    = string
  default = "dev"
}
```

### 4.5 `envs/dev/main.tf`: một tài nguyên nhỏ để kiểm tra
```hcl
locals {
  name_prefix = "${var.project}-${var.env}" # "shipfast-dev", dùng cho mọi tên sau này
}

# Màu đang nhận traffic trong blue/green (dùng thật ở A5).
# Terraform chỉ tạo giá trị ban đầu; về sau workflow deploy đổi giá trị này.
resource "aws_ssm_parameter" "active_color" {
  name  = "/${var.project}/${var.env}/active_color"
  type  = "String"
  value = "blue"

  lifecycle {
    ignore_changes = [value] # không giật về "blue" mỗi lần terraform apply
  }
}
```
- **`lifecycle.ignore_changes`**: Terraform tạo giá trị ban đầu, nhưng **bỏ qua** khi giá trị bị thay đổi bên ngoài Terraform (bởi workflow deploy ở A5). Đây là cách chia ranh giới "Terraform quản lý hạ tầng, CI quản lý trạng thái deploy" mà A5 cần.

### 4.6 `envs/dev/outputs.tf`
```hcl
output "name_prefix" {
  value = local.name_prefix
}

output "active_color_param" {
  value = aws_ssm_parameter.active_color.name
}
```

### 4.7 Chạy
```bash
cd ../envs/dev
terraform init
terraform plan        # Plan: 1 to add
terraform apply
aws ssm get-parameter --name /shipfast/dev/active_color --query Parameter.Value --output text   # blue
aws s3 ls s3://shipfast-tfstate-021785095374/envs/dev/
```

---

## Phần 5. Thí nghiệm để hiểu sâu (20 phút)

### 5.1 Thấy lock hoạt động
1. Terminal 1 (trong `envs/dev`): `terraform apply`, **đừng gõ yes**, để nó chờ.
2. Terminal 2 (cũng `export AWS_PROFILE=shipfast-dev`): `terraform plan`
   → báo lỗi **`Error acquiring the state lock`**, kèm ID khoá và ai đang giữ.
3. Trong lúc chờ: `aws s3 ls s3://shipfast-tfstate-021785095374/envs/dev/` → thấy file **`terraform.tfstate.tflock`**.
4. Terminal 1 gõ `no` → khoá được nhả, file `.tflock` biến mất.

> Nếu Terraform bị kill giữa chừng và khoá bị kẹt: `terraform force-unlock <LOCK_ID>`. Chỉ dùng khi chắc chắn không ai đang chạy.

### 5.2 Thấy drift
1. Sửa tay: `aws ssm put-parameter --name /shipfast/dev/active_color --value green --overwrite`
2. `terraform plan` → **No changes**, vì `ignore_changes`.
3. Thử xoá dòng `ignore_changes` → `plan` sẽ đòi đổi `green` về `blue`. **Đây chính là drift detection** (CloudFormation cũng có, B5). Thêm dòng đó lại.

### 5.3 Thấy chốt an toàn `allowed_account_ids`
```bash
AWS_PROFILE=shipfast-prod terraform plan
# → Error: AWS account ID not allowed: 184781680767
```

### 5.4 Xem state chứa gì
```bash
terraform state list                                  # aws_ssm_parameter.active_color
terraform state show aws_ssm_parameter.active_color  # mọi thuộc tính, kể cả value
```
→ Hiểu vì sao state phải được bảo vệ: nếu đây là SecureString, giá trị cũng nằm trong state ở dạng chữ thường.

### 5.5 (Tuỳ chọn) Thử OIDC thật từ GitHub Actions
Tạo `.github/workflows/oidc-test.yml`:
```yaml
name: oidc-test
on: workflow_dispatch          # bấm chạy tay trên tab Actions

permissions:
  id-token: write              # BẮT BUỘC: cho phép job xin OIDC token
  contents: read

jobs:
  whoami:
    runs-on: ubuntu-latest
    environment: dev           # → sub = repo:thuandaohong/DOP-C02:environment:dev
    steps:
      - uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: arn:aws:iam::021785095374:role/gha-shipfast-dev-apply
          aws-region: us-east-1
      - run: aws sts get-caller-identity
```
Push lên → tab **Actions** → **oidc-test** → **Run workflow**. Log sẽ in ra ARN dạng `assumed-role/gha-shipfast-dev-apply/GitHubActions`.
- GitHub tự tạo environment `dev` nếu chưa có.
- Thử đổi `environment: dev` thành `environment: prod` → lỗi **`Not authorized to perform sts:AssumeRoleWithWebIdentity`**, vì `sub` không khớp. ✅ Chứng minh trust policy hoạt động.

---

## Phần 6. Commit và dọn dẹp (10 phút)

### 6.1 Commit gì, không commit gì
| File | Commit? |
|---|---|
| `*.tf` | ✅ |
| `.terraform.lock.hcl` | ✅ (khoá phiên bản provider) |
| `.terraform/` (thư mục provider tải về) | ❌ (đã có trong `.gitignore`) |
| `terraform.tfstate*` | ❌ **Tuyệt đối không** |
| `*.tfplan` | ❌ (có thể chứa secret) |

```bash
git status            # kiểm tra không có .tfstate / .terraform/
git add terraform/
git commit -m "feat(terraform): bootstrap state bucket, GitHub OIDC roles, dev env skeleton"
git push
```

### 6.2 Dọn dẹp cuối buổi
- **`bootstrap/`: KHÔNG destroy.** Bucket có `prevent_destroy`, và chi phí gần như $0.
- **`envs/dev/`:** chỉ có một SSM parameter miễn phí, có thể để nguyên. Từ A2 trở đi (có NAT Gateway) thì cuối mỗi buổi **phải** chạy `terraform destroy` trong `envs/dev`.

---

## Phần 7. Checklist hoàn thành A1

- [ ] `aws sts get-caller-identity` với `AWS_PROFILE=shipfast-dev` → 021785095374
- [ ] Bucket `shipfast-tfstate-021785095374`: versioning, SSE, chặn public, policy HTTPS-only
- [ ] State của bootstrap đã nằm trên S3 (`bootstrap/terraform.tfstate`), đã xoá bản local
- [ ] OIDC provider `token.actions.githubusercontent.com` + 2 role `gha-shipfast-dev-plan` / `gha-shipfast-dev-apply`
- [ ] `envs/dev` apply thành công, state ở `envs/dev/terraform.tfstate`
- [ ] Đã thấy lỗi lock khi chạy 2 lệnh cùng lúc
- [ ] Đã thấy `allowed_account_ids` chặn profile prod
- [ ] (Tuỳ chọn) Workflow `oidc-test` chạy thành công
- [ ] Commit `.tf` + `.terraform.lock.hcl`, không có file state nào trong git
- [ ] Ghi `notes/A01.md`

---

## Phần 8. Nhớ (cho đi làm và cho đề)

- **Terraform state** = bộ nhớ ánh xạ code ↔ tài nguyên thật. Lưu trên S3 có versioning, mã hoá, lock. **Chứa secret** nên không commit.
- **CloudFormation không có file state**, vì AWS tự giữ trong stack. Đổi lại, CFN tự rollback khi lỗi còn Terraform thì không.
- `terraform plan` ≈ **CloudFormation change set**. Drift: Terraform phát hiện khi `plan`; CloudFormation có **drift detection** riêng (B5).
- `lifecycle { prevent_destroy }` ≈ CloudFormation **`DeletionPolicy: Retain`** / **stack policy** / **termination protection**.
- `lifecycle { ignore_changes }`: để Terraform không ghi đè thay đổi do hệ thống khác làm (ASG desired count, giá trị deploy…).
- **OIDC / web identity federation**: `sts:AssumeRoleWithWebIdentity`; trust policy **bắt buộc** điều kiện `aud` và `sub`; không dùng access key dài hạn cho CI.
- **Trust policy** (ai được assume) ≠ **permission policy** (được làm gì).
- **Least privilege theo giai đoạn pipeline:** PR chỉ đọc, apply cần environment có người duyệt.
- S3 bắt buộc HTTPS: bucket policy `Deny` khi `aws:SecureTransport = false`.
