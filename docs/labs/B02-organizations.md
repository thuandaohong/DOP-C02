# B2 — AWS Organizations + Identity Center: hướng dẫn từ đầu

> **Mục tiêu:** từ một account AWS đơn lẻ, dựng cấu trúc 3 account (management / dev / prod), đăng nhập bằng SSO thay cho access key, và có cảnh báo chi phí.
> **Region:** `us-east-1` · **Thời gian:** ~2–2,5h · **Chi phí:** $0 (Organizations, Identity Center và 2 budget đầu đều miễn phí)

---

## Phần 0. Hiểu trước khi bấm (10 phút)

### Kết quả cuối buổi

```
Organization (o-xxxx)
└── Root
    ├── [Management account] ← account hiện tại, chỉ để quản trị + billing
    └── OU: Workloads
        ├── OU: Dev  → account shipfast-dev
        └── OU: Prod → account shipfast-prod

IAM Identity Center (us-east-1)
└── Group "Admins" (có bạn trong đó)
    └── Permission set "AdministratorAccess" → gán cho cả 3 account

Máy bạn: aws sso login → profile shipfast-mgmt / shipfast-dev / shipfast-prod
```

### Các khái niệm

| Khái niệm | Giải thích |
|---|---|
| **Organization** | Nhóm nhiều account AWS dưới một quản lý chung, billing chung |
| **Management account** | Account tạo ra Organization. **Trả tiền cho tất cả**, quản lý SCP, tạo account. **Không nên chạy workload ở đây**, vì đây là account quyền lực nhất và **SCP không áp lên nó** |
| **Member account** | Account con. Tách biệt hoàn toàn về tài nguyên và quyền: lỗi ở dev không ảnh hưởng prod |
| **OU** (Organizational Unit) | "Thư mục" chứa account. Gắn SCP vào OU thì mọi account bên trong bị áp |
| **SCP** | Service Control Policy: **giới hạn quyền tối đa** của account (không cấp quyền). Mặc định là `FullAWSAccess` (chưa giới hạn gì). Sẽ học ở B28 |
| **Consolidated billing** | Một hoá đơn cho cả Organization; usage được gộp chung để hưởng bậc giá |
| **`OrganizationAccountAccessRole`** | Role tự tạo trong mỗi account con khi tạo bằng Organizations. Management account assume role này để vào account con với quyền admin |
| **Root user** | Email + mật khẩu đăng ký account. Toàn quyền, **không giới hạn được bằng IAM**. Chỉ dùng cho vài việc đặc biệt (đổi gói support, đóng account…) |
| **IAM user** | User dài hạn trong một account, thường kèm **access key dài hạn** → rủi ro lộ key |
| **IAM Identity Center** (SSO) | Đăng nhập **một lần** vào **nhiều account**, cấp **credential tạm thời** (hết hạn sau vài giờ). Đây là cách AWS khuyên dùng cho người |
| **Permission set** | Bộ quyền (policy) trong Identity Center. Gán *(user/group + permission set + account)* thì Identity Center tự tạo IAM role tương ứng trong account đó |

### Vì sao bỏ IAM user `admin-thuan` + access key?

Access key dài hạn mà lộ (commit nhầm lên GitHub, máy bị nhiễm malware) thì kẻ xấu dùng được **mãi mãi**, cho tới khi bạn phát hiện. Credential của SSO **tự hết hạn** sau vài giờ. Đề thi luôn coi "người dùng → Identity Center, máy → IAM role" là đáp án đúng.

---

## Phần 1. Bảo vệ management account (20 phút)

Đăng nhập **bằng root** (email + mật khẩu) tại https://console.aws.amazon.com.

### 1.1 Bật MFA cho root
1. Góc phải trên: tên account → **Security credentials**.
2. **Multi-factor authentication (MFA) → Assign MFA device**.
3. Chọn **Passkey / security key** (Touch ID của Mac) hoặc **Authenticator app** (Google Authenticator, 1Password…).
4. Nên đăng ký **2 thiết bị** (AWS cho tối đa 8), phòng khi mất điện thoại.

### 1.2 Xoá access key của root (nếu có)
- Cùng trang **Security credentials → Access keys**: phải **trống**. Nếu có key nào → **Deactivate** rồi **Delete**.

### 1.3 Thông tin account
- Tên account → **Account**:
  - Kiểm tra **Contact information** đúng.
  - **Alternate contacts**: điền email cho Billing / Operations / Security (có thể dùng chính email của bạn). AWS sẽ gửi cảnh báo bảo mật vào đây.
  - **IAM user and role access to Billing information → Edit → Activate.** Không bật thì user SSO admin cũng không xem được Billing.

### 1.4 Đổi tên account cho dễ nhận
- **Account → Account name** → đặt `shipfast-mgmt`.

> ✅ Từ đây **không dùng root nữa**, trừ khi thật cần.

---

## Phần 2. Cảnh báo chi phí (15 phút) — làm TRƯỚC khi tạo bất kỳ tài nguyên nào

Vào **Billing and Cost Management → Budgets → Create budget**.

### 2.1 Budget $20 (cảnh báo sớm)
1. **Use a template** → **Monthly cost budget**.
2. Budget name: `shipfast-monthly-20`, amount: `20`.
3. Email recipients: email của bạn.
4. Template này tự tạo các ngưỡng cảnh báo: **85% actual**, **100% actual**, **100% forecasted**.
5. **Create budget**.

### 2.2 Budget $50 (báo động)
- Làm tương tự với `shipfast-monthly-50`, amount `50`.

### 2.3 Bật thêm
- **Billing preferences → Alert preferences**: bật **Receive AWS Free Tier alerts**.
- **Cost Anomaly Detection → Create monitor** (loại *AWS services*, miễn phí): ML phát hiện chi phí tăng bất thường, gửi email hằng ngày.

> 💡 Budget đặt ở management account sẽ tính **chi phí của cả Organization**, vì billing đã gộp. Sau này có thể tạo thêm budget lọc theo *Linked account* để xem riêng dev và prod.
> ⚠️ Budget chỉ **cảnh báo**, không tự tắt tài nguyên. Thói quen teardown sau mỗi buổi vẫn là quan trọng nhất.

---

## Phần 3. Tạo Organization (10 phút)

1. Console → tìm **AWS Organizations** → **Create an organization**.
2. Organization được tạo với **All features** (đầy đủ: SCP, quản lý tập trung…). Không chọn kiểu chỉ có consolidated billing.
3. AWS gửi email xác minh tới email của management account → **bấm Verify** trong email. Chưa verify thì không mời được account đã có sẵn (tạo account mới thì vẫn được).

**Cách làm bằng CLI (tham khảo):**
```bash
aws organizations create-organization --feature-set ALL
aws organizations describe-organization
```

---

## Phần 4. Tạo OU (5 phút)

**AWS Organizations → AWS accounts → chọn Root → Actions → Create new** (organizational unit):

1. Dưới **Root** tạo OU `Workloads`.
2. Chọn `Workloads` → tạo 2 OU con: `Dev` và `Prod`.

```
Root
└── Workloads
    ├── Dev
    └── Prod
```

> Vì sao tách Dev / Prod thành OU riêng? Để sau này gắn **SCP khác nhau**: prod chặt hơn (ví dụ cấm xoá RDS, bắt buộc mã hoá), dev thoải mái hơn.

**CLI (tham khảo):**
```bash
ROOT_ID=$(aws organizations list-roots --query 'Roots[0].Id' --output text)
WL=$(aws organizations create-organizational-unit --parent-id $ROOT_ID --name Workloads --query 'OrganizationalUnit.Id' --output text)
aws organizations create-organizational-unit --parent-id $WL --name Dev
aws organizations create-organizational-unit --parent-id $WL --name Prod
```

---

## Phần 5. Tạo 2 account con (15 phút + chờ)

**AWS Organizations → AWS accounts → Add an AWS account → Create an AWS account**

| Field | Account dev | Account prod |
|---|---|---|
| AWS account name | `shipfast-dev` | `shipfast-prod` |
| Email address | `<gmail-cua-ban>+shipfast-dev@gmail.com` | `<gmail-cua-ban>+shipfast-prod@gmail.com` |
| IAM role name | `OrganizationAccountAccessRole` (để mặc định) | như bên trái |

- **Gmail alias:** phần sau dấu `+` bị Gmail bỏ qua khi nhận thư, nên thư vẫn về hộp thư chính. Với AWS thì đây là 2 email khác nhau. Mỗi email chỉ dùng được cho **một** account AWS.
- Tạo account mất vài phút. Trạng thái chuyển sang *Active* thì xong.

### 5.1 Chuyển account vào đúng OU
- Tick `shipfast-dev` → **Actions → Move** → chọn `Workloads/Dev`.
- Tick `shipfast-prod` → **Move** → `Workloads/Prod`.

### 5.2 Root của account con
- Account con được tạo **không có mật khẩu root**. Bạn không cần đăng nhập root của chúng, vì sẽ vào bằng SSO.
- **Tuỳ chọn (nên biết cho đề):** **IAM → Root access management → Enable** (*centralized root access*). Tính năng này cho phép management account **xoá hẳn credential root** của các account con và thực hiện các thao tác cần quyền root từ xa. Account con sẽ không còn root để bị chiếm.

**CLI (tham khảo):**
```bash
aws organizations create-account --account-name shipfast-dev \
  --email "<gmail>+shipfast-dev@gmail.com" --role-name OrganizationAccountAccessRole
aws organizations list-create-account-status --states IN_PROGRESS SUCCEEDED
aws organizations move-account --account-id <DEV_ID> \
  --source-parent-id <ROOT_ID> --destination-parent-id <DEV_OU_ID>
```

> ⚠️ **Muốn xoá account con thì phải đóng account**: account vào trạng thái *suspended* **90 ngày** rồi mới bị xoá hẳn, và mỗi 30 ngày chỉ đóng được tối đa 10% số account. Vì vậy chỉ tạo account khi cần.

---

## Phần 6. IAM Identity Center (25 phút)

### 6.1 Bật Identity Center
1. **Đổi region góc phải trên sang `US East (N. Virginia) us-east-1`** trước. Identity Center chỉ chạy ở **một** region, đổi về sau rất phiền.
2. Console → **IAM Identity Center → Enable**. Đứng ở management account đã có Organization thì AWS tự tạo **organization instance** (màn hình ghi rõ chữ này). Nếu màn hình ghi **account instance** thì bạn đang ở sai account, hoặc chưa tạo Organization.
   - **Instance configuration** → chọn **Single-Region instance** (key mã hoá do AWS quản lý, miễn phí). *Multi-Region* sao chép sang `us-west-2` và dùng KMS key do bạn quản lý (tốn phí), không cần cho lab. **Primary Region không đổi được về sau.**
3. **Settings → Identity source**: để mặc định **Identity Center directory** (user tạo ngay trong Identity Center). Doanh nghiệp thường nối Google Workspace / Entra ID / Okta.
4. **Settings → AWS access portal URL → Customize**, đặt ví dụ `shipfast-<tenban>`. URL sẽ thành `https://shipfast-<tenban>.awsapps.com/start`. **Ghi lại URL này.**

### 6.2 Bật MFA cho user SSO
- **Settings → Authentication → Multi-factor authentication → Configure**:
  - Prompt users for MFA: **Every time they sign in**.
  - Users can authenticate with: **Security keys and built-in authenticators** + **Authenticator apps**.
  - If a user does not yet have a registered MFA device: **Require them to register an MFA device at sign in**.

### 6.3 Tạo group và user
1. **Groups → Create group** → tên `Admins`.
2. **Users → Add user**:
   - Username: `thuan` (hoặc tên bạn muốn)
   - Email: email chính của bạn
   - First / last name
   - Add to group: `Admins`
3. Mở email → **Accept invitation** → đặt mật khẩu → đăng ký MFA.

> Vì sao gán quyền qua **group** chứ không gán thẳng user? Khi có thêm người, chỉ cần thêm họ vào group. Đổi quyền thì sửa một chỗ.

### 6.4 Tạo permission set
**Permission sets → Create permission set**:

| Permission set | Loại | Session duration | Dùng khi |
|---|---|---|---|
| `AdministratorAccess` | Predefined → AdministratorAccess | **4 hours** | Làm lab |
| `ReadOnlyAccess` | Predefined → ReadOnlyAccess | 8 hours | Xem prod mà không sợ lỡ tay sửa |

### 6.5 Gán quyền cho account
**AWS accounts** → tick **cả 3 account** (`shipfast-mgmt`, `shipfast-dev`, `shipfast-prod`) → **Assign users or groups**:
1. Tab **Groups** → chọn `Admins`.
2. Chọn permission set `AdministratorAccess` (và `ReadOnlyAccess`).
3. **Submit**.

Identity Center sẽ tạo trong mỗi account một IAM role tên `AWSReservedSSO_AdministratorAccess_<random>`. **Không sửa hay xoá tay role này.**

### 6.6 Kiểm tra trên web
- Mở **access portal URL** (bước 6.1) → đăng nhập bằng user `thuan` + MFA → thấy 3 account, mỗi account có quyền `AdministratorAccess` / `ReadOnlyAccess` → bấm vào là vào thẳng console của account đó.

---

## Phần 7. Cấu hình AWS CLI bằng SSO (15 phút)

### 7.1 Tạo SSO session + profile đầu tiên
```bash
aws configure sso
```
Trả lời các câu hỏi:
```
SSO session name (Recommended): shipfast
SSO start URL [None]: https://shipfast-<tenban>.awsapps.com/start
SSO region [None]: us-east-1
SSO registration scopes [sso:account:access]:     ← Enter
```
→ Trình duyệt mở ra để bạn xác nhận → chọn account **shipfast-mgmt**, role **AdministratorAccess**:
```
Default client Region [None]: us-east-1
CLI default output format [None]: json
Profile name [...]: shipfast-mgmt
```

### 7.2 Thêm profile dev và prod
Chạy `aws configure sso` thêm 2 lần, **chọn lại session `shipfast` có sẵn**, chọn account dev / prod, đặt tên `shipfast-dev`, `shipfast-prod`.

Hoặc sửa thẳng file `~/.aws/config`. Kết quả cuối sẽ như sau:
```ini
[sso-session shipfast]
sso_start_url = https://shipfast-<tenban>.awsapps.com/start
sso_region = us-east-1
sso_registration_scopes = sso:account:access

[profile shipfast-mgmt]
sso_session = shipfast
sso_account_id = <MGMT_ID>
sso_role_name = AdministratorAccess
region = us-east-1
output = json

[profile shipfast-dev]
sso_session = shipfast
sso_account_id = <DEV_ID>
sso_role_name = AdministratorAccess
region = us-east-1
output = json

[profile shipfast-prod]
sso_session = shipfast
sso_account_id = <PROD_ID>
sso_role_name = AdministratorAccess
region = us-east-1
output = json
```

### 7.3 Kiểm tra
```bash
aws sso login --sso-session shipfast        # đăng nhập 1 lần cho cả 3 profile

for p in shipfast-mgmt shipfast-dev shipfast-prod; do
  echo "== $p"; aws sts get-caller-identity --profile $p --query Arn --output text
done
```
Kết quả đúng: 3 account ID khác nhau, ARN dạng `arn:aws:sts::<ID>:assumed-role/AWSReservedSSO_AdministratorAccess_.../thuan`.

**Dùng hằng ngày:**
```bash
aws sso login --sso-session shipfast   # mỗi buổi học (token hết hạn sau vài giờ)
export AWS_PROFILE=shipfast-dev        # làm việc với dev trong terminal này
aws s3 ls
```

---

## Phần 8. Bỏ access key cũ (5 phút)

Profile `default` đang dùng access key của IAM user `admin-thuan`. Sau khi SSO chạy ổn:

1. Kiểm tra key đó có đang được dùng ở đâu khác không (script, app, CI…). **IAM → Users → admin-thuan → Security credentials** → xem cột **Last used**.
2. **Deactivate** key (chưa xoá), dùng SSO khoảng 1 tuần. Không có gì hỏng thì **Delete** key.
3. Sau đó xoá luôn IAM user `admin-thuan`, hoặc ít nhất bỏ quyền admin của nó.
4. Xoá phần `[default]` trong `~/.aws/credentials`.

> ⚠️ Mình không tự làm bước này, vì không biết key đó còn được dùng ở đâu. Bạn tự kiểm tra rồi quyết định.

---

## Phần 9. Checklist hoàn thành B2

- [ ] Root của management account có MFA, không có access key
- [ ] Bật IAM access to Billing; có alternate contacts
- [ ] 2 budget ($20, $50) + Free Tier alerts + Cost Anomaly Detection
- [ ] Organization (All features), email đã verify
- [ ] OU `Workloads/Dev`, `Workloads/Prod`; account `shipfast-dev` và `shipfast-prod` nằm đúng OU
- [ ] Identity Center ở `us-east-1`, có MFA, user nằm trong group `Admins`, permission set đã gán cho 3 account
- [ ] Đăng nhập được access portal
- [ ] `aws sts get-caller-identity` chạy được với cả 3 profile
- [ ] Access key cũ đã deactivate (hoặc đã lên lịch xoá)
- [ ] Ghi `notes/B02.md`: account ID, access portal URL, tên profile. **Không ghi mật khẩu hay secret.**

---

## Phần 10. Nhớ cho đề

- **Management account không bị SCP giới hạn** → không chạy workload ở đó.
- **SCP không cấp quyền**, chỉ đặt giới hạn tối đa. Quyền thực tế = giao giữa SCP và IAM policy.
- Organization có 2 chế độ: **All features** vs **Consolidated billing only**. Muốn dùng SCP thì phải bật All features.
- Account tạo bằng Organizations có sẵn role **`OrganizationAccountAccessRole`**. Account được **mời** vào thì **không có** role này, phải tự tạo.
- **Người → Identity Center** (credential tạm thời, MFA, quản lý tập trung). **Máy → IAM role**. Tránh IAM user + access key dài hạn.
- **Permission set** được Identity Center triển khai thành IAM role `AWSReservedSSO_*` trong mỗi account được gán.
- Identity Center có thể **delegated administrator** sang một account khác, để không phải đăng nhập management account khi quản lý quyền.
- **Centralized root access**: xoá credential root của account con từ management account.
- Đóng account con: account **suspended 90 ngày** trước khi bị xoá hẳn.
- Budget **chỉ cảnh báo** (trừ khi cấu hình **Budget actions**: tự gắn SCP / IAM policy hoặc dừng EC2 / RDS khi vượt ngưỡng). Câu này đề hay hỏi.
