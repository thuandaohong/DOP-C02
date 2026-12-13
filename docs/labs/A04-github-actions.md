# A4 — GitHub Actions: CI cho app + pipeline Terraform

> **Mục tiêu:** mọi thay đổi đi qua Pull Request. PR sửa app sẽ chạy lint, test, build image arm64 và quét lỗ hổng. Merge vào `main` thì push image lên ECR với tag = git SHA. PR sửa Terraform sẽ chạy fmt, validate, tflint, checkov, rồi `plan` và comment kết quả vào PR. Merge thì `apply`, nhưng **chỉ chạy sau khi bạn bấm duyệt**. GitHub không giữ access key nào, mọi thứ đi qua OIDC.
>
> **Account:** `shipfast-dev` · **Region:** `us-east-1` · **Thời gian:** ~2,5h
> **Điều kiện:** A1 đã apply (OIDC provider + 2 role), A3 đã có repo ECR và ít nhất 1 image push bằng tay.
> **Chi phí:** GitHub Actions **miễn phí** cho repo public. AWS: chỉ tốn khi job `apply` dựng `envs/dev` (xem A3).

---

## Phần 0. Hiểu trước khi gõ (30 phút)

### 0.1 Bức tranh tổng thể

```
 feature branch ──push──► Pull Request ──────────────────────────► merge vào main
                              │                                         │
      ┌───────────────────────┴─────────────┐          ┌────────────────┴───────────────┐
      │ ci.yml        (nếu sửa app/**)      │          │ ci.yml                          │
      │  test: ruff + pytest                │          │  test → build → scan            │
      │  image: build arm64 → Trivy scan    │          │  → PUSH ECR :<sha>  (role push) │
      │                                     │          │                                 │
      │ terraform.yml (nếu sửa terraform/**)│          │ terraform.yml                   │
      │  static: fmt, validate, tflint,     │          │  static                         │
      │          checkov                    │          │  apply ⏸ CHỜ BẠN DUYỆT          │
      │  plan  → comment vào PR (role plan) │          │        (environment dev)        │
      └─────────────────────────────────────┘          │  → plan + apply   (role apply)  │
                                                       └─────────────────────────────────┘
   Ruleset bảo vệ main: không push thẳng, bắt buộc PR, check phải xanh
```

**CI** (Continuous Integration) **tạo ra artifact**: image `shipfast:<sha>` đã test và quét. **CD** (Continuous Delivery/Deployment) **đem artifact đi triển khai**. A4 làm CI và phần CD cho hạ tầng (Terraform). Deploy app blue/green là việc của A5.

### 0.2 Giải phẫu một workflow GitHub Actions

```yaml
name: ci                      # tên hiển thị ở tab Actions
on:                           # SỰ KIỆN kích hoạt
  pull_request:
    paths: ["app/**"]         #   chỉ chạy khi PR sửa file trong app/
  push:
    branches: [main]
permissions:                  # quyền của GITHUB_TOKEN (mặc định nên để tối thiểu)
  contents: read
concurrency:                  # chống chạy chồng
  group: terraform-dev
jobs:                         # nhiều JOB, mặc định chạy SONG SONG
  test:
    runs-on: ubuntu-24.04     #   mỗi job = một máy ảo mới tinh
    steps:                    #   các STEP chạy TUẦN TỰ trong cùng máy
      - uses: actions/checkout@v4      # step dùng action có sẵn
      - run: pytest -q                 # step chạy lệnh shell
  image:
    needs: test               #   chờ job test xong và xanh mới chạy
    if: github.event_name == 'push'    # điều kiện
    environment: dev          #   gắn environment → có thể phải chờ duyệt
```

| Khái niệm | Ý nghĩa | Tương đương bên AWS (đề thi) |
|---|---|---|
| Workflow (`.github/workflows/*.yml`) | Một pipeline | CodePipeline |
| Job | Một máy chạy một loạt bước | Một action CodeBuild |
| Step | Một lệnh hoặc một action | Một lệnh trong `buildspec.yml` (phase `build`) |
| `needs:` | Thứ tự giữa các job | Thứ tự stage |
| Environment có required reviewer | Dừng chờ người duyệt | **Manual approval action** |
| `concurrency` | Không cho 2 lần chạy chồng nhau | Pipeline execution mode `SUPERSEDED` / `QUEUED` |
| Artifact (image ECR) | Đầu ra bất biến của CI | Output artifact (S3), image ECR |

### 0.3 OIDC: GitHub vào AWS không cần access key (nhắc lại A1)

```
 Job (permissions: id-token: write)
   1. Xin GitHub một JWT ký số, chứa claim:
        sub = "repo:thuandaohong/DOP-C02:<ngữ cảnh>"
        aud = "sts.amazonaws.com"
   2. Gửi JWT cho STS: AssumeRoleWithWebIdentity(role ARN)
   3. STS kiểm tra: chữ ký đúng GitHub? aud đúng? sub khớp trust policy của role?
   4. Trả credential tạm (sống ≤ 1h) → các step sau dùng AWS CLI / Terraform
```

**Claim `sub` phụ thuộc NGỮ CẢNH của job**, và đây là chìa khoá để chia quyền:

| Job chạy khi | `sub` | Role được assume | Quyền |
|---|---|---|---|
| Pull request | `repo:…:pull_request` | `gha-shipfast-dev-plan` | ReadOnly + khoá state |
| Push `main`, **không** gắn environment | `repo:…:ref:refs/heads/main` | `gha-shipfast-ecr-push` (**mới ở A4**) | Chỉ push vào repo ECR `shipfast` |
| Job có `environment: dev` | `repo:…:environment:dev` | `gha-shipfast-dev-apply` | Admin (đã có người duyệt chặn trước) |

> ⚠️ Một job đã gắn `environment:` thì `sub` **luôn** là `environment:<tên>`, kể cả khi chạy trên `main`. Đây là lỗi hay gặp khi trust policy ghi `ref:refs/heads/main` mà job lại có environment.

**Vì sao cần thêm role `ecr-push`?** Job push image chạy mỗi lần merge. Nếu dùng role apply (gắn environment `dev`) thì **mỗi lần merge app đều phải bấm duyệt**, và job build image cũng cầm quyền Admin. Một role riêng chỉ push được vào đúng một repo là cách least privilege.

### 0.4 Artifact bất biến: build một lần, chạy mọi nơi

- Tag image = **7 ký tự đầu của git SHA** (`github.sha`). Từ tag là truy ra được đúng commit.
- Repo ECR đặt `IMMUTABLE` (A3), nên tag đã có thì không ghi đè được. Workflow phải **kiểm tra image đã tồn tại chưa** trước khi push (trường hợp bấm "Re-run job").
- Không dùng tag `latest`. Muốn biết môi trường đang chạy bản nào thì xem SSM parameter `/shipfast/dev/<color>/image_tag` (A5).
- **Build một lần, scan đúng image đó, push đúng image đó.** Không build lại ở bước push, vì build lại có thể ra image khác (base image vừa cập nhật).

### 0.5 Build image arm64 trên GitHub

EC2 là t4g (arm64), nên image phải là arm64. Có 2 cách:

| Cách | Cách làm | Tốc độ |
|---|---|---|
| **Runner arm64 native** (dùng ở đây) | `runs-on: ubuntu-24.04-arm`. **Miễn phí cho repo public** | Nhanh như build trên Mac |
| QEMU giả lập | Runner x86 + `docker/setup-qemu-action` + `platforms: linux/arm64` | Chậm 3–10 lần (giả lập từng lệnh CPU) |

> Nếu sau này repo chuyển private và runner arm không có sẵn, chuyển sang cách QEMU (Phần 9).

### 0.6 Các công cụ kiểm tra

| Công cụ | Kiểm tra gì | Khi lỗi |
|---|---|---|
| `ruff check` / `ruff format --check` | Lint + format Python | Fail |
| `pytest` | Unit test (B1: 9 test) | Fail |
| **Trivy** (image) | CVE trong gói OS và thư viện Python của image | Fail nếu có CVE **CRITICAL** đã có bản vá |
| `terraform fmt -check` | Định dạng HCL | Fail |
| `terraform validate` | Cú pháp, kiểu dữ liệu, tham chiếu | Fail |
| **tflint** | Lỗi mà validate bỏ qua: instance type sai tên, biến khai báo mà không dùng... | Fail |
| **checkov** | Cấu hình kém an toàn (bucket không log, SG mở 0.0.0.0/0, ALB không HTTPS...) | **Chỉ cảnh báo** (`soft_fail`), vì lab cố tình còn vài chỗ (HTTP, single NAT) |

> **tfsec** đã được gộp vào **Trivy** (`trivy config`). Đề thi AWS không hỏi các tool này; đề hỏi **CodeGuru Reviewer**, **Inspector** (scan ECR), **CloudFormation Guard / cfn-lint**. Ý tưởng giống nhau: **shift-left security**, chặn lỗi trước khi lên môi trường.

### 0.7 Terraform trong pipeline: plan ở PR, apply sau khi duyệt

```
PR mở ──► plan (role read-only) ──► comment "Plan: 3 to add, 1 to change" vào PR
              ▲ người review đọc plan NGAY TRONG PR
merge ──► job apply ⏸ chờ duyệt (environment dev) ──► plan lại + apply (role admin)
```

- **Vì sao plan dùng role read-only?** PR có thể đến từ code chưa được review. Plan chỉ cần **đọc** AWS và **ghi file khoá state**.
- **Vì sao apply phải plan lại?** Từ lúc PR được plan tới lúc merge, `main` có thể đã đổi hoặc hạ tầng đã bị sửa (drift). Plan trong job apply mới là thứ thật sự được áp dụng.
  - Cách chặt chẽ hơn: lưu file plan làm artifact rồi apply đúng file đó. Lab không làm, vì file plan có thể chứa giá trị nhạy cảm.
- **`concurrency: terraform-dev` + `cancel-in-progress: false`:** hai lần apply sẽ **xếp hàng**, không huỷ nhau. Huỷ giữa chừng một lần apply có thể làm hỏng state. Ngoài ra, state đã có lock S3 (A1) làm lớp bảo vệ thứ hai.

> ⚠️ **Lab đặc biệt:** `envs/dev` bị destroy mỗi cuối buổi. Merge một PR Terraform lúc hạ tầng đang tắt thì job apply sẽ **dựng lại toàn bộ** (~$3/ngày). Lúc đó **bấm Reject** ở màn hình duyệt nếu chưa muốn dựng.

### 0.8 Bảo mật riêng cho repo public

- **Ai cũng xem được tab Actions và comment plan.** Plan có lộ account ID, ARN, CIDR. Chấp nhận được, vì đây không phải bí mật, và giá trị `sensitive` thì Terraform đã che. **Không bao giờ** `echo` secret ra log.
- Workflow chỉ dùng trigger `pull_request`, **không** dùng `pull_request_target`. PR từ fork chạy với quyền thấp nhất, không lấy được token OIDC.
- `permissions:` ở đầu workflow đặt **tối thiểu** (`contents: read`), job nào cần gì thì mở thêm cho đúng job đó.
- Production nên **pin action theo commit SHA** (`actions/checkout@<sha>`) để phòng action bị chiếm quyền rồi đổi tag. Lab dùng tag `@v4` cho dễ đọc.

---

## Phần 1. Cấu trúc file

```
.github/
└── workflows/
    ├── ci.yml                 # MỚI: app → test, build arm64, Trivy, push ECR
    └── terraform.yml          # MỚI: fmt/validate/tflint/checkov → plan (PR) / apply (main)
terraform/
├── .tflint.hcl                # MỚI: cấu hình tflint + plugin AWS
├── bootstrap/
│   ├── github_oidc.tf         # + role gha-shipfast-ecr-push
│   └── outputs.tf             # + gha_ecr_push_role_arn
└── envs/dev/
    └── terraform.tfvars       # MỚI: initial_image_tag (để CI khỏi phải truyền -var)
```

---

## Phần 2. Thêm role push ECR (bootstrap, apply tay)

### 2.1 Thêm vào `bootstrap/github_oidc.tf`
```hcl
# ---------------------------------------------------------------------------
# Role 3: push image lên ECR — job CI chạy trên main, KHÔNG gắn environment
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "trust_ecr_push" {
  statement {
    sid     = "GitHubActionsMainBranch"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_host}:sub"
      values   = ["repo:${var.github_repo}:ref:refs/heads/main"]
    }
  }
}

resource "aws_iam_role" "gha_ecr_push" {
  name                 = "gha-shipfast-ecr-push"
  description          = "GitHub Actions - push image len ECR tu nhanh main"
  assume_role_policy   = data.aws_iam_policy_document.trust_ecr_push.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "ecr_push" {
  # Lấy token đăng nhập registry: API này không gắn với repo cụ thể → resource "*"
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  # Push / kiểm tra image: CHỈ repo shipfast
  statement {
    sid = "PushShipfast"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage",
      "ecr:BatchGetImage",
      "ecr:DescribeImages",
      "ecr:DescribeImageScanFindings",
    ]
    resources = [aws_ecr_repository.app.arn]
  }
}

resource "aws_iam_role_policy" "gha_ecr_push" {
  name   = "ecr-push-shipfast"
  role   = aws_iam_role.gha_ecr_push.id
  policy = data.aws_iam_policy_document.ecr_push.json
}
```

### 2.2 Thêm vào `bootstrap/outputs.tf`
```hcl
output "gha_ecr_push_role_arn" {
  description = "Role cho job CI push image (nhánh main)"
  value       = aws_iam_role.gha_ecr_push.arn
}
```

### 2.3 Apply
```bash
aws sso login --sso-session shipfast
export AWS_PROFILE=shipfast-dev
cd terraform/bootstrap
terraform plan     # 2 to add (role + inline policy), 0 to destroy — đọc kỹ trước khi apply
terraform apply
terraform output   # ghi lại 3 ARN role cho Phần 4
```

---

## Phần 3. `envs/dev/terraform.tfvars`

CI không gõ `-var` được, nên đặt giá trị vào file:
```hcl
# Tag image ĐÃ CÓ trong ECR. Chỉ dùng lúc tạo SSM parameter image_tag lần đầu
# (sau đó ignore_changes — A5 điều khiển). Không phải bí mật → commit được.
initial_image_tag = "8bb3d10"   # ← thay bằng tag bạn đã push ở A3
```
> Terraform **tự nạp** file tên đúng `terraform.tfvars` (và `*.auto.tfvars`) trong thư mục đang chạy.

---

## Phần 4. Cấu hình phía GitHub (làm trên web, 15 phút)

### 4.1 Repository variables: ARN các role
**Repo → Settings → Secrets and variables → Actions → tab Variables → New repository variable**

| Name | Value |
|---|---|
| `AWS_REGION` | `us-east-1` |
| `AWS_PLAN_ROLE_ARN` | `arn:aws:iam::021785095374:role/gha-shipfast-dev-plan` |
| `AWS_APPLY_ROLE_ARN` | `arn:aws:iam::021785095374:role/gha-shipfast-dev-apply` |
| `AWS_ECR_PUSH_ROLE_ARN` | `arn:aws:iam::021785095374:role/gha-shipfast-ecr-push` |

> Dùng **Variables**, không dùng **Secrets**: ARN không phải bí mật (không có nó cũng không làm được gì nếu trust policy đúng). Workflow đọc bằng `${{ vars.AWS_PLAN_ROLE_ARN }}`.

### 4.2 Environment `dev` có người duyệt
**Settings → Environments → New environment** → tên: `dev`
- **Required reviewers:** tick, thêm chính bạn (`thuandaohong`).
- **Prevent self-review:** **bỏ tick**. Lab chỉ có một người; tick vào thì bạn không duyệt được job do chính mình kích hoạt.
- **Deployment branches and tags:** chọn **Selected branches and tags** → thêm `main`. Chỉ code trên `main` mới vào được `dev`.
- **Save protection rules**.

> Tên environment phải là `dev`, khớp với trust policy role apply ở A1 (`repo:…:environment:dev`).

### 4.3 Ruleset bảo vệ `main`
Làm **sau** khi merge PR đầu tiên ở Phần 8.1, vì ruleset chặn push thẳng.

**Settings → Rules → Rulesets → New ruleset → New branch ruleset**
- **Ruleset name:** `protect-main`; **Enforcement status:** Active
- **Target branches → Add target → Include default branch**
- Tick:
  - **Restrict deletions**
  - **Block force pushes**
  - **Require a pull request before merging**, với Required approvals = **0** (bạn làm một mình; mục đích là bắt buộc đi qua PR để CI chạy)
  - **Không** tick *Require status checks to pass* (lý do ngay dưới)
- **Bypass list:** để trống. Tự nhắc mình: kể cả admin cũng phải đi PR.

> ⚠️ **Bẫy path filter:** hai workflow đều có `paths:`, nên PR chỉ sửa docs sẽ không chạy workflow nào. Nếu bắt buộc check `test` hay `static`, PR đó sẽ **kẹt mãi** ở trạng thái "Expected — Waiting for status to be reported". Có 2 cách:
> - **(a)** Không bắt buộc check nào, chỉ bắt buộc PR (đơn giản, **lab chọn cách này**). Tự giữ kỷ luật: **không merge khi CI đỏ**.
> - **(b)** Production: thêm một workflow "gate" **luôn chạy** với mọi PR (dùng `dorny/paths-filter` để quyết định chạy job con nào), rồi chỉ bắt buộc check của gate.

---

## Phần 5. `.github/workflows/ci.yml`

```yaml
name: ci

on:
  pull_request:
    paths: ["app/**", ".github/workflows/ci.yml"]
  push:
    branches: [main]
    paths: ["app/**", ".github/workflows/ci.yml"]
  workflow_dispatch: {} # cho phép bấm chạy tay ở tab Actions

permissions:
  contents: read

concurrency:
  group: ci-${{ github.ref }}
  # PR push commit mới → huỷ lần chạy cũ (vô ích). Trên main thì KHÔNG huỷ (đang push image).
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

env:
  ECR_REPOSITORY: shipfast

jobs:
  test:
    runs-on: ubuntu-24.04
    defaults:
      run:
        working-directory: app
    steps:
      - uses: actions/checkout@v4

      - uses: actions/setup-python@v5
        with:
          python-version: "3.12"
          cache: pip
          cache-dependency-path: app/requirements*.txt

      - run: pip install -r requirements-dev.txt
      - run: ruff check src tests
      - run: ruff format --check src tests
      - run: pytest -q

  image:
    needs: test
    runs-on: ubuntu-24.04-arm # build arm64 native, khớp EC2 t4g
    permissions:
      contents: read
      id-token: write # để xin JWT OIDC (chỉ dùng ở các step push trên main)
    steps:
      - uses: actions/checkout@v4

      - name: Tính tag = 7 ký tự đầu git SHA
        run: echo "TAG=${GITHUB_SHA::7}" >> "$GITHUB_ENV"

      - uses: docker/setup-buildx-action@v3

      - name: Build image (chưa push)
        uses: docker/build-push-action@v6
        with:
          context: app
          target: runtime
          platforms: linux/arm64
          build-args: APP_VERSION=${{ env.TAG }}
          tags: ${{ env.ECR_REPOSITORY }}:${{ env.TAG }}
          load: true # nạp vào docker local để Trivy quét và để push đúng image này
          cache-from: type=gha
          cache-to: type=gha,mode=max

      - name: Quét lỗ hổng bằng Trivy
        uses: aquasecurity/trivy-action@0.28.0
        with:
          image-ref: ${{ env.ECR_REPOSITORY }}:${{ env.TAG }}
          severity: CRITICAL
          ignore-unfixed: true # chỉ fail với CVE đã có bản vá (sửa được)
          exit-code: "1"

      # ----- Từ đây chỉ chạy khi push lên main -----

      - name: Lấy credential AWS qua OIDC
        if: github.ref == 'refs/heads/main'
        uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: ${{ vars.AWS_ECR_PUSH_ROLE_ARN }}
          aws-region: ${{ vars.AWS_REGION }}

      - name: Đăng nhập ECR
        if: github.ref == 'refs/heads/main'
        id: ecr
        uses: aws-actions/amazon-ecr-login@v2

      - name: Push image (bỏ qua nếu tag đã có — repo IMMUTABLE)
        if: github.ref == 'refs/heads/main'
        env:
          REGISTRY: ${{ steps.ecr.outputs.registry }}
        run: |
          if aws ecr describe-images --repository-name "$ECR_REPOSITORY" \
               --image-ids imageTag="$TAG" >/dev/null 2>&1; then
            echo "Image $TAG đã tồn tại, bỏ qua push"
          else
            docker tag "$ECR_REPOSITORY:$TAG" "$REGISTRY/$ECR_REPOSITORY:$TAG"
            docker push "$REGISTRY/$ECR_REPOSITORY:$TAG"
          fi
          echo "### Image: \`$REGISTRY/$ECR_REPOSITORY:$TAG\`" >> "$GITHUB_STEP_SUMMARY"
```

---

## Phần 6. `.github/workflows/terraform.yml`

```yaml
name: terraform

on:
  pull_request:
    paths: ["terraform/**", ".github/workflows/terraform.yml"]
  push:
    branches: [main]
    paths: ["terraform/**", ".github/workflows/terraform.yml"]
  workflow_dispatch: {}

permissions:
  contents: read

# Mọi lần chạy đụng state dev xếp hàng; KHÔNG huỷ apply giữa chừng
concurrency:
  group: terraform-dev
  cancel-in-progress: false

env:
  TF_VERSION: "1.17.x"
  TF_IN_AUTOMATION: "true" # Terraform bớt in gợi ý dành cho người gõ tay
  WORKDIR: terraform/envs/dev

jobs:
  static:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      - uses: hashicorp/setup-terraform@v3
        with:
          terraform_version: ${{ env.TF_VERSION }}

      - name: terraform fmt
        run: terraform fmt -check -recursive -diff terraform

      - name: terraform validate (không cần AWS)
        run: |
          for d in terraform/bootstrap terraform/envs/dev; do
            echo "::group::$d"
            terraform -chdir="$d" init -backend=false -input=false
            terraform -chdir="$d" validate
            echo "::endgroup::"
          done

      - uses: terraform-linters/setup-tflint@v4
      - name: tflint
        env:
          GITHUB_TOKEN: ${{ github.token }} # tải plugin từ GitHub không bị giới hạn rate
        run: |
          tflint --init --config "$GITHUB_WORKSPACE/terraform/.tflint.hcl"
          tflint --recursive --chdir terraform --config "$GITHUB_WORKSPACE/terraform/.tflint.hcl"

      - name: checkov (chỉ cảnh báo)
        uses: bridgecrewio/checkov-action@v12
        with:
          directory: terraform
          framework: terraform
          quiet: true # chỉ in check FAIL
          soft_fail: true

  plan:
    if: github.event_name == 'pull_request'
    needs: static
    runs-on: ubuntu-24.04
    permissions:
      contents: read
      id-token: write
      pull-requests: write # để comment plan
    defaults:
      run:
        working-directory: ${{ env.WORKDIR }}
    steps:
      - uses: actions/checkout@v4
      - uses: hashicorp/setup-terraform@v3
        with:
          terraform_version: ${{ env.TF_VERSION }}
          terraform_wrapper: false

      - uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: ${{ vars.AWS_PLAN_ROLE_ARN }}
          aws-region: ${{ vars.AWS_REGION }}

      - run: terraform init -input=false

      - name: terraform plan
        id: plan
        run: |
          set +e
          terraform plan -input=false -no-color -lock-timeout=5m -out=tfplan > plan.log 2>&1
          code=$?
          set -e
          if [ $code -eq 0 ]; then terraform show -no-color tfplan > plan.txt; else cp plan.log plan.txt; fi
          echo "exitcode=$code" >> "$GITHUB_OUTPUT"

      - name: Comment plan vào PR
        uses: actions/github-script@v7
        env:
          PLAN_EXIT: ${{ steps.plan.outputs.exitcode }}
        with:
          script: |
            const fs = require('fs');
            const marker = '<!-- terraform-plan-dev -->';
            let plan = fs.readFileSync(`${process.env.WORKDIR}/plan.txt`, 'utf8');
            if (plan.length > 60000) plan = plan.slice(0, 60000) + '\n... (cắt bớt, xem log job)';
            const ok = process.env.PLAN_EXIT === '0';
            const summary = (plan.match(/^(Plan:.*|No changes\..*)$/m) || ['(không thấy dòng tóm tắt)'])[0];
            const body = [
              marker,
              `### Terraform plan \`envs/dev\` ${ok ? '✅' : '❌'}`,
              `**${summary}**`,
              '<details><summary>Xem chi tiết</summary>',
              '',
              '```',
              plan,
              '```',
              '</details>',
              '',
              `_commit ${context.sha.slice(0, 7)} · run #${context.runNumber}_`,
            ].join('\n');
            // Cập nhật comment cũ thay vì spam comment mới mỗi lần push
            const { data: comments } = await github.rest.issues.listComments({
              ...context.repo, issue_number: context.issue.number });
            const old = comments.find(c => c.body.includes(marker));
            if (old) {
              await github.rest.issues.updateComment({ ...context.repo, comment_id: old.id, body });
            } else {
              await github.rest.issues.createComment({ ...context.repo, issue_number: context.issue.number, body });
            }

      - name: Fail nếu plan lỗi
        if: steps.plan.outputs.exitcode != '0'
        run: exit 1

  apply:
    if: github.ref == 'refs/heads/main' && github.event_name != 'pull_request'
    needs: static
    runs-on: ubuntu-24.04
    environment: dev # ⏸ dừng chờ duyệt; sub OIDC = repo:…:environment:dev
    permissions:
      contents: read
      id-token: write
    defaults:
      run:
        working-directory: ${{ env.WORKDIR }}
    steps:
      - uses: actions/checkout@v4
      - uses: hashicorp/setup-terraform@v3
        with:
          terraform_version: ${{ env.TF_VERSION }}
          terraform_wrapper: false

      - uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: ${{ vars.AWS_APPLY_ROLE_ARN }}
          aws-region: ${{ vars.AWS_REGION }}

      - run: terraform init -input=false
      - run: terraform plan -input=false -lock-timeout=5m -out=tfplan
      - run: terraform apply -input=false -lock-timeout=5m tfplan # apply đúng file plan vừa in
```

> **Vì sao `apply` không dùng `-auto-approve`?** Khi truyền **file plan**, `terraform apply tfplan` không hỏi lại; bước duyệt đã nằm ở environment. Nó cũng đảm bảo chỉ áp dụng **đúng** những gì vừa in ra ở step plan ngay trên.

---

## Phần 7. `terraform/.tflint.hcl`

```hcl
# Bộ rule chung cho mọi code Terraform (biến không dùng, thiếu type, đặt tên...)
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

# Rule riêng cho AWS: instance type không tồn tại, AMI sai định dạng...
plugin "aws" {
  enabled = true
  version = "0.36.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
```

---

## Phần 8. Chạy thử end-to-end (60 phút)

### 8.1 PR đầu tiên: đưa workflow lên
```bash
git switch -c ci/a4-pipelines
git add .github terraform
git commit -m "ci: add app CI and terraform pipelines"
git push -u origin ci/a4-pipelines
```
Mở PR trên GitHub (banner **Compare & pull request**). Tab **Checks** của PR:
- `terraform / static` chạy, vì PR sửa `terraform/**`.
- `terraform / plan` chạy và **comment plan vào PR**. Nếu `envs/dev` đang destroy, plan báo khoảng 60 resource "to add". Đọc thử.
- `ci` **không chạy**, vì chưa sửa `app/**`. Đúng như thiết kế.

**Merge** PR → tab **Actions** → run `terraform` trên `main` → job `apply` hiện **Waiting for review** → **Review deployments**:
- Chưa muốn dựng hạ tầng (tốn tiền): **Reject**.
- Muốn dựng: **Approve and deploy**, khoảng 10 phút.

### 8.2 PR sửa app: thấy CI chạy và push image
```bash
git switch main && git pull
git switch -c feat/version-message
# sửa nhỏ trong app, ví dụ thêm field "service": "shipfast" vào /version (nhớ sửa test)
git commit -am "feat: add service name to /version"
git push -u origin feat/version-message
```
- Trên PR: `test` xanh, rồi `image` (build arm64 + Trivy) xanh, **không push**.
- Merge: `image` chạy lại và **push** `shipfast:<sha7>`. Mở **Summary** của run để thấy URI image.
```bash
aws ecr describe-images --repository-name shipfast \
  --query 'sort_by(imageDetails,&imagePushedAt)[-3:].[imageTags[0],imagePushedAt]' --output table
```

### 8.3 Thí nghiệm bắt buộc
| Thí nghiệm | Làm | Kỳ vọng |
|---|---|---|
| Test đỏ | Sửa test cho sai, push lên PR | `test` đỏ, `image` **không chạy** (`needs`) |
| Format Terraform | Thêm khoảng trắng lung tung vào một file `.tf` | `static` đỏ ở `terraform fmt`, `-diff` chỉ đúng chỗ sai |
| Re-run trên main | Tab Actions → run `ci` trên main → **Re-run all jobs** | Bước push in "đã tồn tại, bỏ qua", không lỗi tag immutable |
| Push thẳng `main` | `git push origin main` (sau khi có ruleset) | Bị từ chối: `GH013: Repository rule violations` |
| Sai `sub` | Tạm đổi job `plan` dùng `AWS_APPLY_ROLE_ARN` | Lỗi `Not authorized to perform sts:AssumeRoleWithWebIdentity`, vì PR không được lấy role admin |

### 8.4 Xem dấu vết trong AWS
**CloudTrail → Event history** → lọc **Event name = AssumeRoleWithWebIdentity**:
- `userIdentity` → `identityProvider: token.actions.githubusercontent.com`
- `requestParameters.roleSessionName`: `GitHubActions` + số run
- Trong event có claim `sub`, cho biết **job nào, repo nào, nhánh nào** đã vào AWS. Đây là audit trail mà access key không cho được.

---

## Phần 9. Sự cố thường gặp

| Lỗi | Nguyên nhân | Sửa |
|---|---|---|
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | `sub` không khớp trust policy (job có `environment:` mà role trust `ref:`, hoặc ngược lại); thiếu `id-token: write` | So sánh claim trong CloudTrail với trust policy |
| `Credentials could not be loaded` | Thiếu `permissions: id-token: write` ở job | Thêm vào job |
| `tag invalid: The image tag '…' already exists … immutable` | Push lại tag đã có | Bước kiểm tra `describe-images` (đã có trong workflow) |
| Job `apply` không bao giờ chạy | Environment `dev` có **Deployment branches** không gồm `main` | Sửa ở Settings → Environments |
| Không duyệt được job của chính mình | Tick **Prevent self-review** | Bỏ tick |
| `Error acquiring the state lock` | Một lần chạy khác (hoặc máy bạn) đang giữ lock | Chờ; `-lock-timeout=5m` đã xử lý. Lock chết hẳn thì `terraform force-unlock <ID>` |
| `runs-on: ubuntu-24.04-arm` treo "Waiting for a runner" | Repo private không có runner arm | Đổi sang `ubuntu-24.04` + thêm step `docker/setup-qemu-action@v3` trước buildx |
| tflint báo `terraform_unused_declarations` | Biến khai báo mà không dùng | Xoá biến, hoặc dùng nó |
| PR kẹt "Expected — Waiting for status to be reported" | Bắt buộc check của workflow có `paths:` không khớp | Xem Phần 4.3 |

---

## Phần 10. Checklist A4

- [ ] Role `gha-shipfast-ecr-push` (trust `ref:refs/heads/main`, chỉ push repo `shipfast`) đã apply
- [ ] `envs/dev/terraform.tfvars` có `initial_image_tag`
- [ ] 4 repository variables; environment `dev` có required reviewer và chỉ cho branch `main`
- [ ] PR Terraform: `static` xanh, comment plan xuất hiện và được **cập nhật** (không nhân bản) khi push thêm
- [ ] Merge: `apply` dừng ở **Waiting for review**; đã thử Reject và Approve
- [ ] PR app: test + build arm64 + Trivy; merge thì image `:<sha7>` có trong ECR
- [ ] Re-run trên main không lỗi tag immutable
- [ ] Ruleset `protect-main`: push thẳng bị chặn
- [ ] Thấy `AssumeRoleWithWebIdentity` trong CloudTrail
- [ ] **Nếu đã Approve apply: destroy `envs/dev` cuối buổi**
- [ ] Ghi `notes/A04.md`

---

## Phần 11. Nhớ (cho đi làm và cho đề)

**Pipeline nói chung**
- **Tách CI và CD**: CI tạo **artifact bất biến** (image tag = commit SHA), CD đem đúng artifact đó qua các môi trường. Không build lại cho từng môi trường.
- **Shift-left**: lint, test, scan (Trivy ~ **Inspector/ECR enhanced scanning**; checkov ~ **CloudFormation Guard / cfn-lint**; review code ~ **CodeGuru Reviewer**) chạy ở PR, trước khi merge.
- **Manual approval** chỉ đặt **trước** bước thay đổi môi trường, không đặt ở bước build.
- **Concurrency** cho deploy: xếp hàng, không chạy song song, không huỷ giữa chừng. CodePipeline có mode `QUEUED` / `SUPERSEDED` / `PARALLEL`.

**Credential cho CI/CD**
- **OIDC + role** thay cho access key dài hạn. GitHub dùng OIDC; **CodeBuild dùng service role**; Jenkins on-prem dùng **IAM Roles Anywhere** hoặc OIDC.
- Trust policy **bắt buộc giới hạn `sub`** (repo + nhánh/environment). Mỗi ngữ cảnh một role với quyền tối thiểu.
- Trên AWS, pipeline cross-account dùng **role trong account đích** + **KMS key và bucket artifact cho phép account kia** (B9).

**Terraform trong CI**
- Plan ở PR (read-only), apply sau duyệt (quyền ghi). Remote state + lock (S3 `use_lockfile` / DynamoDB cũ).
- `TF_IN_AUTOMATION`, `-input=false`, `-lock-timeout`; apply bằng **file plan** để áp đúng thứ đã in.
- Bên AWS tương đương: **CloudFormation change set** (xem trước) → execute (B5).

**Map sang dịch vụ AWS cho đề (B3–B4)**

| GitHub Actions (A4) | AWS Developer Tools |
|---|---|
| `ci.yml` jobs `test` / `image` | **CodeBuild** + `buildspec.yml` (phase install/pre_build/build/post_build, `reports` cho test) |
| Trigger `pull_request` / `push` | **CodePipeline** source (CodeStar Connections/GitHub App), trigger filter theo branch/file path (pipeline V2) |
| Environment + required reviewer | **Manual approval** action (+ SNS) |
| `actions/cache` / `type=gha` | CodeBuild **local cache** hoặc **S3 cache** |
| `runs-on: ubuntu-24.04-arm` | CodeBuild **ARM environment** (`ARM_CONTAINER`) |
| Comment plan vào PR | CodeBuild report / CodeGuru comment vào PR |
