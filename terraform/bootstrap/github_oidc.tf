# =============================================================================
# github_oidc.tf — Cho GitHub Actions vào AWS bằng OIDC, KHÔNG dùng access key
# -----------------------------------------------------------------------------
# Luồng hoạt động:
#   1. Job GitHub Actions (có `permissions: id-token: write`) xin GitHub một
#      JWT token đã ký. Token ghi: repo nào, branch/environment nào, event gì.
#   2. Job gửi token cho AWS STS, gọi sts:AssumeRoleWithWebIdentity.
#   3. STS kiểm tra: chữ ký của GitHub (qua OIDC provider bên dưới), claim
#      `aud`, claim `sub` có khớp trust policy của role không.
#   4. Khớp → trả credential TẠM THỜI (tối đa max_session_duration).
#
# Claim `sub` theo từng tình huống:
#   job có `environment: dev`        → repo:<owner>/<repo>:environment:dev
#   job chạy do pull request         → repo:<owner>/<repo>:pull_request
#   push lên main, không environment → repo:<owner>/<repo>:ref:refs/heads/main
#
# ⚠️ Trust policy BẮT BUỘC giới hạn `sub`. Để `repo:*` thì MỌI repo trên GitHub
#    đều assume được role của bạn.
#
# Ba role theo least privilege — mỗi NGỮ CẢNH (sub) một role:
#   gha-shipfast-dev-plan  ← PR (code chưa review)          → chỉ ĐỌC
#   gha-shipfast-dev-apply ← environment "dev" (có người duyệt) → Admin
#   gha-shipfast-ecr-push  ← push lên main (A4)             → chỉ push repo shipfast
# =============================================================================

locals {
  # Host của OIDC issuer — dùng làm tiền tố cho condition key (:aud, :sub).
  github_oidc_host = "token.actions.githubusercontent.com"

  # Giá trị sub được phép cho từng role.
  sub_pull_request = "repo:${var.github_repo}:pull_request"
  sub_environment  = "repo:${var.github_repo}:environment:${var.github_environment}"
  sub_main_branch  = "repo:${var.github_repo}:ref:refs/heads/main"
}

# -----------------------------------------------------------------------------
# OIDC identity provider: khai báo với IAM "tin token do GitHub Actions ký".
# Mỗi account chỉ được có MỘT provider cho cùng một URL.
# -----------------------------------------------------------------------------
resource "aws_iam_openid_connect_provider" "github" {
  url = "https://${local.github_oidc_host}"

  # 'aud' (audience) mà token phải mang. Action aws-actions/configure-aws-credentials
  # mặc định xin token với aud = sts.amazonaws.com.
  client_id_list = ["sts.amazonaws.com"]

  # thumbprint_list không còn bắt buộc: AWS tự xác minh chứng chỉ của GitHub
  # bằng CA tin cậy, nên bỏ qua để khỏi phải cập nhật khi GitHub đổi cert.
}

# =============================================================================
# Role 1: PLAN — dùng cho `terraform plan` khi mở pull request
# =============================================================================

# Trust policy = AI được assume role này.
data "aws_iam_policy_document" "trust_plan" {
  statement {
    sid     = "GitHubActionsPullRequest"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    # Token phải dành cho STS...
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }

    # ...VÀ phải đến từ pull request của đúng repo này.
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_host}:sub"
      values   = [local.sub_pull_request]
    }
  }
}

resource "aws_iam_role" "gha_plan" {
  name                 = "gha-shipfast-dev-plan"
  description          = "GitHub Actions - terraform plan tren pull request (read-only)"
  assume_role_policy   = data.aws_iam_policy_document.trust_plan.json
  max_session_duration = 3600 # credential sống tối đa 1 giờ
}

# Permission policy = assume xong ĐƯỢC LÀM GÌ.
# ReadOnlyAccess đủ để plan đọc trạng thái mọi tài nguyên.
resource "aws_iam_role_policy_attachment" "gha_plan_readonly" {
  role       = aws_iam_role.gha_plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

# Nhưng plan vẫn phải GHI/XOÁ file .tflock để giữ khoá state trong lúc chạy.
# Chỉ cho ghi đúng các object *.tflock, không cho ghi đè chính file state.
data "aws_iam_policy_document" "state_lock" {
  statement {
    sid       = "ListStateBucket"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]
  }

  statement {
    sid       = "ReadState"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.state.arn}/*"]
  }

  statement {
    sid       = "ManageLockFile"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/*.tflock"]
  }
}

# Inline policy: gắn thẳng vào role, sống/chết cùng role.
resource "aws_iam_role_policy" "gha_plan_state" {
  name   = "terraform-state-lock"
  role   = aws_iam_role.gha_plan.id
  policy = data.aws_iam_policy_document.state_lock.json
}

# =============================================================================
# Role 2: APPLY — dùng cho `terraform apply` và deploy
# Chỉ assume được khi job chạy trong GitHub environment "dev"
# (environment có thể cấu hình bắt buộc người duyệt — làm ở A4).
# =============================================================================

data "aws_iam_policy_document" "trust_apply" {
  statement {
    sid     = "GitHubActionsEnvironment"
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
      values   = [local.sub_environment]
    }
  }
}

resource "aws_iam_role" "gha_apply" {
  name                 = "gha-shipfast-dev-apply"
  description          = "GitHub Actions - terraform apply va deploy trong environment dev"
  assume_role_policy   = data.aws_iam_policy_document.trust_apply.json
  max_session_duration = 3600
}

# AdministratorAccess: chấp nhận được cho LAB vì Terraform cần tạo đủ loại
# tài nguyên (VPC, IAM, RDS...). Production: thu hẹp quyền hoặc gắn
# permissions boundary — học ở B27.
resource "aws_iam_role_policy_attachment" "gha_apply_admin" {
  role       = aws_iam_role.gha_apply.name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}

# =============================================================================
# Role 3: ECR PUSH — job CI build image, chạy khi push lên main (A4)
# -----------------------------------------------------------------------------
# Vì sao không dùng role apply?
#   - Job gắn `environment: dev` → mỗi lần merge app đều phải bấm duyệt.
#   - Job build (chạy code bên thứ 3: pip, docker build) không nên cầm quyền Admin.
# → Role riêng, CHỈ push được vào đúng 1 repo ECR.
#
# ⚠️ Job dùng role này KHÔNG được gắn `environment:` — nếu gắn, sub sẽ thành
#    "environment:..." và không khớp trust policy bên dưới.
# =============================================================================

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

    # Chỉ nhánh main. Nhánh feature/PR không push được image lên ECR.
    condition {
      test     = "StringEquals"
      variable = "${local.github_oidc_host}:sub"
      values   = [local.sub_main_branch]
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
  # Lấy token đăng nhập registry (docker login). API này không gắn với repo
  # cụ thể nên BẮT BUỘC resource "*" — đây là ngoại lệ hợp lệ duy nhất.
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  # Push image = upload từng layer rồi PutImage (manifest).
  # Describe*/BatchGetImage: để workflow kiểm tra tag đã tồn tại chưa.
  statement {
    sid = "PushShipfastOnly"
    actions = [
      "ecr:BatchCheckLayerAvailability", # layer nào registry đã có → khỏi upload lại
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage", # ghi manifest + tag
      "ecr:BatchGetImage",
      "ecr:DescribeImages",
      "ecr:DescribeImageScanFindings", # đọc kết quả scan on push
    ]
    resources = [aws_ecr_repository.app.arn]
  }
}

resource "aws_iam_role_policy" "gha_ecr_push" {
  name   = "ecr-push-shipfast"
  role   = aws_iam_role.gha_ecr_push.id
  policy = data.aws_iam_policy_document.ecr_push.json
}
