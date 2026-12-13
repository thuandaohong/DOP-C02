# IAM chi tiết — policy, role, trust, quyền (Phase 0 + 0a)

> Bản giải thích chi tiết cho **Phần B** của [phase0-tong-hop.md](phase0-tong-hop.md).
> Mọi ví dụ JSON lấy từ chính code của project (`<dev>` = account ID shipfast-dev).

---

## 1. Mô hình tư duy: một request AWS gồm 4 thứ

Mỗi lần gọi API AWS (CLI, SDK, console, Terraform...), AWS hỏi đúng 1 câu:

> **AI** (principal) có được làm **VIỆC GÌ** (action) lên **CÁI GÌ** (resource) trong **HOÀN CẢNH NÀO** (condition) không?

| Thành phần | Ví dụ trong ShipFast |
|---|---|
| Principal | Role `shipfast-dev-app-instance` (EC2 đang chạy app) |
| Action | `secretsmanager:GetSecretValue` |
| Resource | `arn:aws:secretsmanager:us-east-1:<dev>:secret:rds!db-xxxx` |
| Condition | (không có) / `aws:SecureTransport = true` / `sub = repo:…:pull_request` |

Hai bước tách biệt:
- **Authentication (xác thực)**: bạn là ai? → chữ ký request bằng access key / credential tạm (SigV4).
- **Authorization (phân quyền)**: được làm gì? → AWS gom **mọi policy liên quan** rồi đánh giá (mục 7).

**So sánh tòa nhà văn phòng:**
- **User** = nhân viên có thẻ cố định (access key dài hạn) → nguy hiểm nếu mất thẻ.
- **Role** = **thẻ khách** phát tại quầy, hết hạn sau vài giờ. Ai được nhận thẻ do **trust policy** quyết định; thẻ mở được phòng nào do **permission policy** quyết định.
- **SCP** = nội quy toà nhà: kể cả giám đốc cũng không vào được tầng bị cấm.
- **Resource policy** = khoá riêng của từng phòng: chủ phòng tự quyết ai vào được.

---

## 2. Giải phẫu một policy JSON

Policy `app-runtime` của EC2 (Terraform `data "aws_iam_policy_document" "app_instance"` sinh ra):

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "ReadDbSecret",
      "Effect": "Allow",
      "Action": "secretsmanager:GetSecretValue",
      "Resource": "arn:aws:secretsmanager:us-east-1:<dev>:secret:rds!db-1234abcd"
    },
    {
      "Sid": "ReadAppParams",
      "Effect": "Allow",
      "Action": ["ssm:GetParameter", "ssm:GetParameters"],
      "Resource": "arn:aws:ssm:us-east-1:<dev>:parameter/shipfast/dev/*"
    },
    {
      "Sid": "WriteAppLogs",
      "Effect": "Allow",
      "Action": ["logs:CreateLogStream", "logs:PutLogEvents"],
      "Resource": "arn:aws:logs:us-east-1:<dev>:log-group:/shipfast/dev/app:*"
    }
  ]
}
```

| Trường | Ý nghĩa | Ghi chú |
|---|---|---|
| `Version` | Phiên bản ngôn ngữ policy | Luôn `2012-10-17` (bản cũ `2008-10-17` không hỗ trợ biến `${aws:username}`...) |
| `Statement` | Danh sách quy tắc | Đánh giá **tất cả**, không theo thứ tự |
| `Sid` | Tên quy tắc | Chỉ để đọc / debug |
| `Effect` | `Allow` hoặc `Deny` | **Deny luôn thắng** |
| `Action` | API được/bị cấm | Dạng `dịch-vụ:TênAPI`, hỗ trợ `*` (`s3:Get*`). Có `NotAction` (mọi action **trừ**...) |
| `Resource` | ARN tài nguyên | `*` = mọi tài nguyên. Có `NotResource` |
| `Condition` | Điều kiện thêm | Mục 9 |
| `Principal` | **Ai** — chỉ có trong **trust policy** và **resource-based policy** | Identity policy không có `Principal` (principal chính là thứ policy gắn vào) |

**Đọc ARN:** `arn:aws:<service>:<region>:<account>:<resource>`
- S3 không có region/account trong ARN: `arn:aws:s3:::bucket-name/key`.
- IAM là global: `arn:aws:iam::<account>:role/tên-role` (region trống).
- Log group: `…:log-group:/shipfast/dev/app` là chính nhóm; `…:log-group:/shipfast/dev/app:*` là **các stream bên trong** — `PutLogEvents` cần ARN có `:*`.

---

## 3. Identity-based policy: 3 kiểu

| Kiểu | Ai tạo / sửa | Gắn được vào | Ưu | Nhược | Trong project |
|---|---|---|---|---|---|
| **AWS managed** | AWS | Nhiều principal | Có sẵn, AWS tự cập nhật khi có API mới | Thường **rộng hơn cần**; AWS đổi nội dung → quyền của bạn đổi theo | `ReadOnlyAccess`, `AdministratorAccess`, `AmazonSSMManagedInstanceCore`, `AmazonEC2ContainerRegistryPullOnly`, `CloudWatchAgentServerPolicy` |
| **Customer managed** | Bạn | Nhiều principal | Tái sử dụng, có **version** (tối đa 5, rollback được) | Phải tự bảo trì | Chưa dùng |
| **Inline** | Bạn | **Đúng 1** principal | Gắn chặt 1-1, xoá role là xoá luôn | Không tái sử dụng, khó audit tập trung | `app-runtime`, `terraform-state-lock`, `ecr-push-shipfast` |

**Khi nào dùng gì:**
- Quyền **chung chuẩn** (SSM agent, ECR pull) → AWS managed, khỏi tự liệt kê hàng chục action.
- Quyền **trỏ vào tài nguyên cụ thể của project** (1 secret, 1 log group) → inline hoặc customer managed. Trong project dùng inline vì mỗi quyền chỉ phục vụ 1 role.
- Production nhiều team → customer managed để review và tái sử dụng.

**Ví dụ AWS managed "rộng hơn cần":** `AmazonEC2ContainerRegistryReadOnly` cho cả `DescribeRepositories`, `ListImages`... trên **mọi repo**. Project chọn `AmazonEC2ContainerRegistryPullOnly` (mới hơn) — chỉ đủ để kéo image.

---

## 4. Role: không phải "người", mà là "chiếc mũ" để đội tạm

Role có **2 nửa**, thiếu nửa nào cũng không dùng được:

```
┌──────────────── ROLE gha-shipfast-dev-plan ────────────────┐
│ TRUST POLICY  (ai được đội mũ này?)                         │
│   → GitHub Actions, repo DOP-C02, chỉ khi chạy pull request │
│ PERMISSION POLICIES  (đội xong làm được gì?)                │
│   → ReadOnlyAccess + ghi/xoá file *.tflock                  │
└─────────────────────────────────────────────────────────────┘
```

**Assume role = đổi danh tính tạm thời.** STS trả về bộ credential tạm:

```json
{
  "AccessKeyId": "ASIA...",          // bắt đầu bằng ASIA = tạm thời (AKIA = dài hạn của user)
  "SecretAccessKey": "...",
  "SessionToken": "...",              // credential tạm BẮT BUỘC có token này
  "Expiration": "2026-12-13T10:00:00Z"
}
```

| API STS | Ai gọi | Trong project |
|---|---|---|
| `AssumeRole` | Principal AWS (user/role khác, service) | Management account → `OrganizationAccountAccessRole`; dịch vụ EC2 lấy role cho instance |
| `AssumeRoleWithWebIdentity` | Người có **token OIDC** (GitHub, Google, EKS service account) | 3 role GitHub Actions |
| `AssumeRoleWithSAML` | Người có **SAML assertion** | Identity Center → `AWSReservedSSO_*` |
| `GetCallerIdentity` | Ai cũng gọi được, không cần quyền | `aws sts get-caller-identity` — "tôi đang là ai?" |

**Thời hạn:** `max_session_duration` của role (project đặt 3600s = 1h; tối đa 12h). **Role chaining** (đang là role A rồi assume role B) bị giới hạn **tối đa 1h**.

---

## 5. Trust policy chi tiết

### 5.1 Role GitHub (Federated / OIDC)
```json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Sid": "GitHubActionsPullRequest",
    "Effect": "Allow",
    "Principal": {
      "Federated": "arn:aws:iam::<dev>:oidc-provider/token.actions.githubusercontent.com"
    },
    "Action": "sts:AssumeRoleWithWebIdentity",
    "Condition": {
      "StringEquals": {
        "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
        "token.actions.githubusercontent.com:sub": "repo:thuandaohong/DOP-C02:pull_request"
      }
    }
  }]
}
```
Đọc từng dòng:
- `Principal.Federated`: "tôi tin token do **OIDC provider** này ký" — provider đã khai báo ở `aws_iam_openid_connect_provider.github`.
- `Action: AssumeRoleWithWebIdentity`: cách duy nhất để đổi token OIDC lấy credential.
- `aud`: token phải được **phát cho STS** (không phải cho dịch vụ khác).
- `sub`: token phải đến từ **đúng repo + đúng ngữ cảnh**. Hai key trong cùng một khối `StringEquals` = **AND**.

**Token GitHub trông thế nào** (phần payload của JWT, rút gọn):
```json
{
  "iss": "https://token.actions.githubusercontent.com",
  "aud": "sts.amazonaws.com",
  "sub": "repo:thuandaohong/DOP-C02:pull_request",
  "repository": "thuandaohong/DOP-C02",
  "ref": "refs/pull/12/merge",
  "event_name": "pull_request",
  "exp": 1765620000
}
```

**Nguy hiểm khi viết lỏng:**
| Trust viết | Hậu quả |
|---|---|
| Không có điều kiện `sub` | **Mọi repo trên GitHub** (của bất kỳ ai) assume được role |
| `StringLike sub = repo:thuandaohong/*` | Mọi repo của bạn (kể cả repo thử nghiệm) |
| `StringLike sub = repo:thuandaohong/DOP-C02:*` | Mọi nhánh, mọi PR, mọi environment → PR chưa review lấy được role Admin |
| `StringEquals` đúng 1 giá trị | ✅ Cách project dùng |

### 5.2 Role EC2 (Service)
```json
{
  "Effect": "Allow",
  "Principal": { "Service": "ec2.amazonaws.com" },
  "Action": "sts:AssumeRole"
}
```
"Dịch vụ EC2 được đội mũ này" → EC2 lấy credential rồi đưa cho máy qua IMDS. **Không ai khác** (kể cả admin) assume trực tiếp được role này qua trust policy.

### 5.3 `iam:PassRole` — mắt xích hay bị bỏ quên
Gắn role cho dịch vụ (instance profile vào launch template, role cho Lambda, role cho ECS task...) thì **người gắn** cần quyền `iam:PassRole` trên role đó.
- Lý do: nếu không, một người quyền thấp có thể tạo EC2 gắn role **Admin** rồi vào máy lấy credential → **leo thang đặc quyền**.
- Trong project: role `gha-shipfast-dev-apply` có `AdministratorAccess` nên có sẵn PassRole. Khi thu hẹp quyền ở B27, phải cấp `iam:PassRole` **chỉ cho** `shipfast-dev-app-instance`, kèm điều kiện `iam:PassedToService = ec2.amazonaws.com`.
- **Đề thi rất hay hỏi**: "lỗi `not authorized to perform iam:PassRole`" → thêm PassRole cho principal đang tạo tài nguyên.

---

## 6. Resource-based policy

Gắn vào **tài nguyên**, có trường `Principal`. Dịch vụ hỗ trợ: S3, SNS, SQS, ECR, KMS (key policy), Lambda, Secrets Manager, API Gateway, EventBridge bus, OpenSearch...

### 6.1 Bucket state: chặn không-TLS (Deny)
```json
{
  "Sid": "DenyInsecureTransport",
  "Effect": "Deny",
  "Principal": "*",
  "Action": "s3:*",
  "Resource": ["arn:aws:s3:::shipfast-tfstate-<dev>", "arn:aws:s3:::shipfast-tfstate-<dev>/*"],
  "Condition": { "Bool": { "aws:SecureTransport": "false" } }
}
```
- `Principal: "*"` + `Deny` = **áp cho tất cả**, kể cả Admin.
- Hai resource vì `ListBucket` áp lên **bucket**, `GetObject` áp lên **object** (`/*`) — quên một trong hai là lỗ hổng.

### 6.2 Bucket ALB access log: cho **dịch vụ AWS khác account** ghi vào
```json
{
  "Sid": "AllowELBWriteAccessLogs",
  "Effect": "Allow",
  "Principal": { "AWS": "arn:aws:iam::127311923021:root" },
  "Action": "s3:PutObject",
  "Resource": "arn:aws:s3:::shipfast-dev-alb-logs-<dev>/alb/AWSLogs/<dev>/*"
}
```
`127311923021` là account của dịch vụ ELB tại us-east-1 — **không phải account của bạn**. Không có policy này, ALB không ghi được log (và tạo ALB lỗi ngay vì AWS ghi thử 1 file lúc bật).

### 6.3 SNS topic: cho dịch vụ publish, chống confused deputy
```json
{
  "Sid": "AwsServicesPublish",
  "Effect": "Allow",
  "Principal": { "Service": ["cloudwatch.amazonaws.com", "events.amazonaws.com", "budgets.amazonaws.com"] },
  "Action": "SNS:Publish",
  "Resource": "arn:aws:sns:us-east-1:<dev>:shipfast-alerts",
  "Condition": { "StringEquals": { "aws:SourceAccount": "<dev>" } }
}
```
Topic policy **thay thế** policy mặc định → phải tự thêm statement `AccountOwner` cho chính account, nếu không bạn mất quyền quản lý topic.

### 6.4 Identity policy vs resource policy — khi nào cần cái nào?
| Tình huống | Identity policy (bên gọi) | Resource policy (bên tài nguyên) |
|---|---|---|
| Cùng account | Một trong hai **Allow** là đủ | |
| **Khác account** | **Bắt buộc Allow** | **Bắt buộc Allow** |
| Dịch vụ AWS truy cập tài nguyên (ELB → S3, CloudWatch → SNS) | (dịch vụ không có identity policy của bạn) | **Bắt buộc** |
| KMS key | Key policy **bắt buộc** cho phép (ít nhất là cho account dùng IAM) | |
| Trust policy của role | Bên gọi cần `sts:AssumeRole` (cross-account) | Trust **bắt buộc** cho phép |

Ví dụ Phase 2: account **prod** kéo image từ ECR ở account **dev** → ECR repo policy ở dev cho phép principal prod **và** role của prod có `ecr:BatchGetImage`.

---

## 7. AWS đánh giá quyền thế nào — đi từng bước

```
Bắt đầu: mặc định DENY (implicit deny)
   │
   ├─ Có statement Deny nào khớp (ở BẤT KỲ policy nào)?  ── có ──► DENY (explicit, không gì lật được)
   │
   ├─ Account thuộc Organization và SCP không cho phép?   ── đúng ─► DENY
   ├─ (RCP — resource control policy — không cho phép?)   ── đúng ─► DENY
   │
   ├─ Resource policy cho phép? (cùng account)            ── có ──► ALLOW*
   │
   ├─ Identity policy cho phép?                           ── không ─► DENY (implicit)
   ├─ Permissions boundary (nếu có) cho phép?             ── không ─► DENY
   ├─ Session policy (nếu có) cho phép?                   ── không ─► DENY
   │
   └─► ALLOW
```
\* Chi tiết đầy đủ của trường hợp resource policy có nhiều ngoại lệ; mức đề thi chỉ cần: **explicit deny > mọi allow; SCP/boundary là trần; cross-account cần 2 phía**.

### Tình huống thực tế trong ShipFast
| # | Request | Kết quả | Vì sao |
|---|---|---|---|
| 1 | EC2 đọc secret DB | ✅ ALLOW | Inline `ReadDbSecret` cho đúng ARN này; không có Deny |
| 2 | EC2 đọc **secret khác** trong account | ❌ implicit DENY | Không statement nào Allow ARN đó |
| 3 | EC2 tạo log group mới | ❌ implicit DENY | Cố ý không cấp `logs:CreateLogGroup` |
| 4 | Role **apply (Admin)** gọi S3 bucket state qua **HTTP** | ❌ explicit DENY | Bucket policy Deny `SecureTransport=false` thắng `AdministratorAccess` |
| 5 | Role **plan** chạy `terraform apply` tạo EC2 | ❌ implicit DENY | `ReadOnlyAccess` không có `ec2:RunInstances` |
| 6 | Role plan ghi đè **file state** `terraform.tfstate` | ❌ implicit DENY | `PutObject` chỉ cho `*.tflock` |
| 7 | Job PR thử assume role **apply** | ❌ DENY ở bước assume | Trust yêu cầu `sub = environment:dev`, token PR có `sub = pull_request` |
| 8 | Bạn (SSO ReadOnly) `terraform apply` | ❌ | Permission set ReadOnly |
| 9 | (B28) Admin ở account dev tạo tài nguyên ở `eu-west-1` | ❌ explicit DENY | SCP chặn region ngoài `us-east-1` — Admin cũng không vượt qua |

---

## 8. Các "trần quyền": SCP, permissions boundary, session policy

**Quyền thực tế = giao (∩) của tất cả các tầng**, không phải hợp:

```
  Identity policy (cấp quyền)       ████████████████
  ∩ Permissions boundary (trần)     ██████████
  ∩ SCP của OU/account (trần)       ████████████
  ∩ Session policy (trần)           ███████████████
  = Quyền thực tế                   ████████
```

| | SCP | Permissions boundary | Session policy |
|---|---|---|---|
| Đặt ở | Organizations: root / OU / account | IAM user hoặc role | Tham số lúc `AssumeRole` |
| Áp cho | **Mọi** principal trong account (kể cả root của member account) | Đúng principal đó | Đúng phiên đó |
| Cấp quyền? | **Không** — chỉ giới hạn | **Không** | **Không** |
| Ngoại lệ | **Không áp cho management account**; không áp cho service-linked role | | |
| Dùng khi | Chặn cả tổ chức (region, tắt CloudTrail, rời Org...) | **Uỷ quyền tạo role an toàn**: dev tự tạo role nhưng role đó không bao giờ vượt quá boundary | Thu hẹp tạm thời cho 1 tác vụ |
| Project | B28 | B27 (thay Admin của role apply) | — |

**Ví dụ boundary (B27):** cho role apply quyền `iam:CreateRole` **chỉ khi** role mới gắn boundary `ShipFastBoundary` (điều kiện `iam:PermissionsBoundary`) → pipeline tạo được role cho app nhưng không tạo nổi role Admin.

---

## 9. Condition: toán tử và key quan trọng

**Toán tử:**
| Toán tử | Dùng | Ví dụ |
|---|---|---|
| `StringEquals` / `StringNotEquals` | Khớp chính xác | `sub` của OIDC |
| `StringLike` | Có `*`, `?` | `s3:prefix = uploads/${aws:userid}/*` |
| `Bool` | true/false | `aws:SecureTransport`, `aws:MultiFactorAuthPresent` |
| `IpAddress` / `NotIpAddress` | CIDR | `aws:SourceIp` |
| `ArnLike` / `ArnEquals` | So ARN | `aws:SourceArn` |
| `NumericLessThan`... / `DateGreaterThan`... | Số, thời gian | `aws:MultiFactorAuthAge` |
| `...IfExists` | Chỉ xét nếu key có mặt | `StringEqualsIfExists` |
| `ForAnyValue:` / `ForAllValues:` | Key nhiều giá trị (tag keys...) | `aws:TagKeys` |

- Nhiều **key** trong một khối = **AND**. Nhiều **giá trị** cho một key = **OR**.

**Key global hay dùng:**
| Key | Ý nghĩa | Dùng cho |
|---|---|---|
| `aws:SecureTransport` | Request qua TLS? | Deny HTTP (bucket state) |
| `aws:SourceAccount` / `aws:SourceArn` | Dịch vụ AWS đang hành động **thay mặt** account/tài nguyên nào | Chống confused deputy (SNS, S3 → SQS ở C4) |
| `aws:PrincipalOrgID` | Principal thuộc Organization nào | Chia sẻ bucket/ECR cho **cả Org** thay vì liệt kê từng account |
| `aws:RequestedRegion` | Region của API | SCP chặn region |
| `aws:PrincipalTag/…`, `aws:ResourceTag/…` | Tag của principal / tài nguyên | **ABAC** (phân quyền theo tag) — B27 |
| `aws:MultiFactorAuthPresent` | Đăng nhập có MFA? | Bắt MFA cho thao tác nguy hiểm |
| `aws:SourceIp` / `aws:SourceVpce` | IP / VPC endpoint gửi request | Chỉ cho truy cập từ mạng công ty / endpoint |

**Confused deputy là gì?** Dịch vụ AWS (ví dụ CloudWatch) có quyền publish vào topic của bạn. Kẻ xấu ở account khác tạo alarm trỏ vào **topic của bạn** → CloudWatch (người "đại diện" bị lừa) publish hộ họ. `aws:SourceAccount = <dev>` đảm bảo CloudWatch chỉ publish khi alarm thuộc **account của bạn**.

---

## 10. Credential trên EC2: instance profile + IMDSv2

```
Launch template ──gắn──► Instance profile "shipfast-dev-app" ──chứa──► Role "app-instance"
EC2 boot → dịch vụ EC2 AssumeRole → credential tạm đặt vào IMDS của máy
Trong máy: AWS CLI / SDK / Docker → hỏi IMDS → nhận credential → tự gia hạn trước khi hết hạn
```

**IMDSv2 hoạt động thế nào:**
```bash
# Bước 1: PUT xin token (bắt buộc với IMDSv2)
TOKEN=$(curl -s -X PUT http://169.254.169.254/latest/api/token \
  -H "X-aws-ec2-metadata-token-ttl-seconds: 21600")
# Bước 2: GET kèm token
curl -s -H "X-aws-ec2-metadata-token: $TOKEN" \
  http://169.254.169.254/latest/meta-data/iam/security-credentials/shipfast-dev-app-instance
```
- **SSRF**: app có lỗi cho phép kẻ tấn công bắt server gọi URL tuỳ ý (`GET http://169.254.169.254/...`). IMDSv1 trả credential ngay cho GET → lộ. IMDSv2 cần **PUT + header đặc biệt** trước → kiểu tấn công SSRF thông thường (chỉ điều khiển được URL của GET) không làm được.
- **Hop limit**: response token chỉ đi được N "bước nhảy" mạng. Container sau Docker bridge cách IMDS 2 hop → đặt `2`. Đặt `1` = container không lấy được credential (cách cố ý chặn container dùng role của máy).

**Thứ tự AWS CLI/SDK tìm credential (credential provider chain, rút gọn):**
1. Tham số dòng lệnh / biến môi trường `AWS_ACCESS_KEY_ID`...
2. `AWS_PROFILE` → `~/.aws/config` (SSO, assume role, `credential_process`)
3. Web identity token (`AWS_WEB_IDENTITY_TOKEN_FILE` — EKS, GitHub)
4. Container credentials (ECS task role)
5. **IMDS** (EC2 instance profile)

→ Trên laptop bạn dùng (2) với SSO; trên EC2 dùng (5); trên GitHub dùng OIDC (action `configure-aws-credentials` ghi vào biến môi trường).

---

## 11. Identity Center (SSO) vs IAM user

| | IAM user | Identity Center |
|---|---|---|
| Credential | Mật khẩu + **access key dài hạn** | Đăng nhập 1 lần, **credential tạm** mỗi account |
| Nhiều account | Phải tạo user ở từng account | 1 user → nhiều account qua **permission set** |
| Thu hồi | Xoá từng nơi | Tắt 1 chỗ |
| Bên trong account | — | Role `AWSReservedSSO_<PermissionSet>_<hash>` (do Identity Center quản lý, **không sửa tay**) |
| Khuyến nghị | Chỉ cho trường hợp đặc biệt (máy không hỗ trợ role) | ✅ Cách cho người dùng |

Permission set có **session duration** (project: Admin 4h, ReadOnly 8h) — hết hạn phải `aws sso login` lại (lỗi "Token has expired" bạn gặp).

---

## 12. Service role vs service-linked role

| | Service role | Service-linked role |
|---|---|---|
| Ai tạo | **Bạn** | **AWS** tự tạo lần đầu dùng dịch vụ |
| Sửa quyền | Được | **Không** |
| Tên | Tuỳ bạn | `AWSServiceRoleFor<Dịch vụ>` |
| Ví dụ project | Role Flow Logs, role EC2 app | `AWSServiceRoleForAutoScaling`, `…ElasticLoadBalancing`, `…RDS` |
| SCP | Áp dụng | **Không** áp dụng |

---

## 13. Debug lỗi quyền

| Công cụ | Trả lời |
|---|---|
| `aws sts get-caller-identity` | Tôi đang là ai? (rất nhiều lỗi do **nhầm profile/account**) |
| Thông báo lỗi `AccessDenied` | Thường ghi rõ: principal, action, resource, và **loại policy chặn** ("…because no identity-based policy allows…", "…with an explicit deny in a service control policy") |
| **CloudTrail** Event history | `errorCode = AccessDenied`, ai gọi, từ đâu; `AssumeRoleWithWebIdentity` cho OIDC |
| **IAM Policy Simulator** | Thử "role X có làm được action Y lên Z không" mà không chạy thật |
| **IAM Access Analyzer** | Tài nguyên nào **chia sẻ ra ngoài** account/Org; **validate policy** (lỗi cú pháp, quá rộng); **sinh policy từ CloudTrail** (least privilege từ hoạt động thật); **unused access** |
| **Last accessed** (Access Advisor) | Dịch vụ nào role chưa dùng tới trong N ngày → gỡ bớt quyền |

---

## 14. Bẫy hay gặp (đề thi + thực tế)

1. **Deny thắng tất cả** — kể cả `AdministratorAccess` (bucket state qua HTTP).
2. **SCP không áp cho management account** và không cấp quyền.
3. **Cross-account cần cả hai phía** Allow.
4. **KMS**: key policy phải cho phép; SNS mã hoá bằng key AWS-managed `aws/sns` → CloudWatch/EventBridge không publish được.
5. **`iam:PassRole`** thiếu khi gắn role cho EC2/Lambda/ECS.
6. Trust OIDC thiếu `sub` hoặc dùng `StringLike` với `*` quá rộng.
7. Job có `environment:` → `sub` là `environment:X`, không phải `ref:...`.
8. Bucket policy quên một trong hai ARN (`bucket` và `bucket/*`).
9. ALB access log chỉ hỗ trợ **SSE-S3**.
10. Instance profile ≠ role (Terraform phải tạo riêng); IAM lan truyền chậm → `depends_on`.
11. Credential tạm thiếu `SessionToken` → `InvalidClientTokenId`.
12. Role chaining tối đa 1h dù `max_session_duration` là 12h.
13. Sửa `AWSReservedSSO_*` bằng tay → bị Identity Center ghi đè; phải sửa **permission set**.
14. Tag `default_tags` không lan xuống EC2 do ASG tạo (không phải lỗi quyền, nhưng làm hỏng **ABAC** dựa trên tag).
