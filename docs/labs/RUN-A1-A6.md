# Runbook chạy và kiểm tra Phase 0a (A1 → A6)

> Chạy **toàn bộ từ nhánh `feat/a6-hardening`** (chứa đủ code A1–A6).
> Mỗi bước: **lệnh** → **kỳ vọng**. Ký hiệu ⏸ = dừng lại đọc kỹ trước khi đi tiếp.
> Chi tiết lý thuyết + thí nghiệm mở rộng: `docs/labs/A01…A06`.

**Lưu ý chung**
- Code đã là bản A6 → bootstrap tạo luôn ECR, role push ECR, SNS, budget; `envs/dev` có cả monitoring.
- Từ A3: RDS bật **deletion protection** → tắt hạ tầng bằng `scripts/teardown.sh`, **không** dùng `terraform destroy` tay.
- Mọi lệnh `terraform` trong runbook dùng `plan -out=tfplan` rồi `apply tfplan` → apply đúng thứ đã đọc.
- Gặp lỗi: chép nguyên thông báo lỗi, ghi vào `notes/` — đó là phần học quý nhất.

---

## Buổi 1 — Chuẩn bị + A1 + A2 (~2h, ~$0,1)

### 0. Chuẩn bị (5 phút)
```bash
cd ~/Documents/devops
git switch feat/a6-hardening && git pull

# Email nhận cảnh báo — file này đã gitignore, KHÔNG commit
cat > terraform/bootstrap/local.auto.tfvars <<'EOF'
alert_email = "email-cua-ban@gmail.com"
EOF
git status --short terraform/bootstrap/    # KHÔNG được thấy local.auto.tfvars

aws sso login --sso-session shipfast
export AWS_PROFILE=shipfast-dev
aws sts get-caller-identity --query Account --output text   # → 021785095374 (shipfast-dev)
```
> Mở terminal mới phải `export AWS_PROFILE=shipfast-dev` lại.

### A1 — Bootstrap: state bucket, OIDC, ECR, SNS, budget (40 phút)

| # | Lệnh | Kỳ vọng |
|---|---|---|
| 1 | `cd terraform/bootstrap && terraform init && terraform validate` | `Success! The configuration is valid.` Provider lấy từ cache, không tải lại |
| 2 | `terraform plan -out=tfplan` | ⏸ Chỉ có `+ create`, **`0 to destroy`**; `alert_email` hiện `(sensitive value)`; thấy: bucket + 5 cấu hình bucket, OIDC provider, 3 role + policy, ECR + lifecycle, SNS + policy + subscription, budget |
| 3 | `terraform apply tfplan` | `Apply complete!` |
| 4 | `terraform output` | `state_bucket`, `gha_plan_role_arn`, `gha_apply_role_arn`, `gha_ecr_push_role_arn`, `ecr_repository_url`, `alerts_topic_arn` |
| 5 | Mở hộp thư → email **AWS Notification - Subscription Confirmation** → **Confirm subscription** | |
| 6 | `aws sns list-subscriptions-by-topic --topic-arn "$(terraform output -raw alerts_topic_arn)" --query 'Subscriptions[].SubscriptionArn' --output text` | Ra một ARN, **không** phải `PendingConfirmation` |

**Chuyển state bootstrap lên S3:**
```bash
cat > backend.tf <<'EOF'
terraform {
  backend "s3" {
    bucket       = "shipfast-tfstate-021785095374"
    key          = "bootstrap/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}
EOF
terraform init -migrate-state          # hỏi copy state → gõ yes
aws s3 ls s3://shipfast-tfstate-021785095374/bootstrap/   # → terraform.tfstate
terraform plan                          # → No changes.
rm -f terraform.tfstate terraform.tfstate.backup tfplan
```

**Thí nghiệm A1:**
| Lệnh | Kỳ vọng |
|---|---|
| `curl -s -o /dev/null -w '%{http_code}\n' http://shipfast-tfstate-021785095374.s3.amazonaws.com/` | `403` (bucket chặn public + chặn không-TLS) |
| `aws s3api get-bucket-versioning --bucket shipfast-tfstate-021785095374` | `"Status": "Enabled"` |
| `aws iam get-role --role-name gha-shipfast-dev-plan --query 'Role.AssumeRolePolicyDocument'` | Trust chỉ cho `repo:thuandaohong/DOP-C02:pull_request` |
| `aws ecr describe-repositories --repository-names shipfast --query 'repositories[0].imageTagMutability'` | `"IMMUTABLE"` |

**Commit `backend.tf`** (để khỏi quên): `git add terraform/bootstrap/backend.tf && git commit -m "chore: migrate bootstrap state to S3" && git push`

### A2 — Mạng (chỉ VPC + SG), trong `envs/dev` (40 phút)

```bash
cd ~/Documents/devops/terraform/envs/dev
terraform init                         # lần này kết nối backend S3

# Chỉ dựng phần mạng: ALB/ASG/RDS phải chờ có image ở A3.
# Dùng MẢNG (T=(...) + "${T[@]}"): zsh KHÔNG tự tách biến chuỗi "$T" thành nhiều tham số.
T=(-target=module.vpc -target=aws_ssm_parameter.active_color
   -target=aws_security_group.alb -target=aws_security_group.app -target=aws_security_group.db
   -target=aws_vpc_security_group_ingress_rule.alb_http -target=aws_vpc_security_group_ingress_rule.alb_https
   -target=aws_vpc_security_group_egress_rule.alb_to_app -target=aws_vpc_security_group_ingress_rule.app_from_alb
   -target=aws_vpc_security_group_egress_rule.app_all -target=aws_vpc_security_group_ingress_rule.db_from_app)

terraform plan "${T[@]}" -out=tfplan          # ⏸ đọc plan
terraform apply tfplan                 # NAT mất 1–2 phút
```

| # | Kiểm tra | Kỳ vọng |
|---|---|---|
| 1 | Đọc plan | 6 subnet, 1 NAT + 1 EIP, 4 route table (1 public, 2 app, 1 db), 1 S3 endpoint, 3 SG + 6 rule, Flow Logs (log group + role + flow log), default SG, 1 SSM parameter. Cảnh báo `-target` là bình thường |
| 2 | **VPC console → Your VPCs → `shipfast-dev-vpc` → tab Resource map** | Sơ đồ subnet → route table → IGW/NAT/endpoint khớp hướng dẫn A02 |
| 3 | Route (lệnh dưới) | `rt-public`: `0.0.0.0/0 → igw-…`; `rt-app-*`: `0.0.0.0/0 → nat-…` + `pl-… → vpce-…`; `rt-db`: **không có** `0.0.0.0/0` |
| 4 | **EC2 → Security Groups → `shipfast-dev-db-sg` → Inbound** | Nguồn là `sg-…` (app-sg), không phải CIDR |
| 5 | Default SG của VPC | Inbound và outbound **trống** |
| 6 | `terraform plan "${T[@]}" -var single_nat_gateway=false` (**không apply**) | Thêm 1 EIP + 1 NAT ở AZ thứ 2, **sửa** route `rt-app-us-east-1b`; không xoá gì |

```bash
VPC=$(terraform output -raw vpc_id)
aws ec2 describe-route-tables --filters Name=vpc-id,Values=$VPC \
  --query 'RouteTables[].{Name:Tags[?Key==`Name`]|[0].Value,Routes:Routes[].[DestinationCidrBlock||DestinationPrefixListId,GatewayId||NatGatewayId]}' \
  --output yaml
```

**Dọn dẹp A2 (bắt buộc):**
```bash
terraform destroy "${T[@]}"                   # gõ yes
aws ec2 describe-nat-gateways --filter Name=state,Values=available --query 'NatGateways[].NatGatewayId' --output text   # → trống
rm -f tfplan
```
➜ Ghi `notes/A01.md`, `notes/A02.md` (đã làm gì, lỗi gặp, 3–5 ý nhớ).

---

## Buổi 2 — A3 + A4 (~3h, ~$0,4)

### Chuẩn bị
```bash
open -a Docker                         # đợi Docker Desktop chạy xong
docker info >/dev/null && echo OK
aws sso login --sso-session shipfast && export AWS_PROFILE=shipfast-dev
cd ~/Documents/devops
```

### A3 — App chạy thật (90 phút)

**1. Build + push image đầu tiên**
```bash
REPO=$(terraform -chdir=terraform/bootstrap output -raw ecr_repository_url)
TAG=$(git rev-parse --short HEAD)
aws ecr get-login-password | docker login --username AWS --password-stdin ${REPO%/*}
docker build --platform linux/arm64 --target runtime --build-arg APP_VERSION=$TAG -t $REPO:$TAG app
docker push $REPO:$TAG
aws ecr describe-images --repository-name shipfast --query 'imageDetails[].imageTags' --output text   # → $TAG
docker push $REPO:$TAG                  # lần 2: không đổi gì → "Layer already exists"; image khác cùng tag sẽ bị từ chối (immutable)
```

**2. Ghi tag vào tfvars + commit** (CI ở A4 dùng file này)
```bash
sed -i '' "s/^initial_image_tag = .*/initial_image_tag = \"$TAG\"/" terraform/envs/dev/terraform.tfvars
grep initial_image_tag terraform/envs/dev/terraform.tfvars
git add terraform/envs/dev/terraform.tfvars && git commit -m "chore: set initial image tag" && git push
```

**3. Dựng toàn bộ `envs/dev`**
```bash
cd terraform/envs/dev
terraform plan -out=tfplan             # ⏸ chỉ có create; có ALB, 2 TG, 2 rule header, listener, RDS, 2 ASG, IAM, monitoring, alarm...
terraform apply tfplan                 # ~10–15 phút (RDS lâu nhất)
URL=$(terraform output -raw alb_url); echo $URL
```

| # | Kiểm tra | Kỳ vọng |
|---|---|---|
| 1 | `curl -s $URL/health` | `{"status":"ok"}` (502/503 vài phút đầu là bình thường: EC2 đang cài Docker) |
| 2 | `curl -s $URL/ready` | `"db": true` → EC2 nói chuyện được với RDS |
| 3 | `curl -s $URL/version` | Đúng `$TAG` |
| 4 | `curl -s -X POST $URL/items -H 'Content-Type: application/json' -d '{"name":"from aws"}'` rồi `curl -s $URL/items` | Thấy item vừa tạo |
| 5 | `aws elbv2 describe-target-health --target-group-arn "$(terraform output -json target_group_arns \| jq -r .blue)" --query 'TargetHealthDescriptions[].[Target.Id,TargetHealth.State]' --output table` (chưa có jq: xem **EC2 → Target Groups → shipfast-dev-blue → Targets**) | 2 instance **healthy**, ở 2 AZ khác nhau |
| 6 | Vào máy (lệnh dưới) | `docker ps` có container `shipfast`; log cloud-init không lỗi; `curl localhost:8000/version` |
| 7 | **CloudWatch → Logs Insights** → `/shipfast/dev/app` → `fields @timestamp, method, path, status, duration_ms \| filter msg = "request" \| sort @timestamp desc \| limit 20` | Field được tách sẵn |
| 8 | **Thí nghiệm terminate**: vòng `curl` (lệnh dưới) + `aws ec2 terminate-instances --instance-ids $ID` | Gần như toàn `200`; **ASG → Activity** thấy tạo máy thay |
| 9 | **Thí nghiệm ELB health**: vào 1 máy, `sudo docker stop shipfast` | Sau ~1 phút target unhealthy → ASG thay máy dù EC2 vẫn chạy |

```bash
# Vào máy bằng Session Manager
ID=$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names shipfast-dev-blue \
     --query 'AutoScalingGroups[0].Instances[0].InstanceId' --output text)
aws ssm start-session --target $ID
#   sudo docker ps
#   sudo tail -50 /var/log/cloud-init-output.log
#   curl -s localhost:8000/version
#   exit

# Vòng curl theo dõi (terminal riêng)
while true; do printf '%s %s\n' "$(date +%T)" "$(curl -s -o /dev/null -w '%{http_code}' $URL/health)"; sleep 1; done
```
> **Giữ hạ tầng chạy** để làm A4 ngay sau (nếu nghỉ giữa chừng → teardown, xem cuối buổi).

### A4 — GitHub Actions (60 phút)

**1. Cấu hình GitHub (trên web)** — theo `docs/labs/A04` Phần 4:
- **Settings → Secrets and variables → Actions → Variables**: `AWS_REGION`, `AWS_PLAN_ROLE_ARN`, `AWS_APPLY_ROLE_ARN`, `AWS_ECR_PUSH_ROLE_ARN` (giá trị lấy từ `terraform -chdir=terraform/bootstrap output`).
- **Settings → Environments → New environment `dev`**: Required reviewers = bạn; **bỏ tick** Prevent self-review; Deployment branches = `main`.
- ⚠️ Làm **xong environment trước** khi merge bất kỳ PR nào.

**2. Đưa code lên `main` qua 3 PR nối tiếp**
| # | Làm | Kỳ vọng |
|---|---|---|
| 1 | Mở PR `ci/a4-pipelines` → `main` | `terraform / static` xanh; `plan` comment vào PR. Nhánh này **thiếu code A5/A6** → plan báo **xoá** alarm/monitoring: bình thường |
| 2 | Merge → Actions → `terraform` → job `apply` → **Review deployments → Reject** | Hạ tầng không đổi |
| 3 | Mở PR `feat/a5-bluegreen` → merge → **Reject** apply | |
| 4 | Mở PR `feat/a6-hardening` → plan comment | ⏸ Gần như **No changes** (vì `main` giờ = code đang chạy) |
| 5 | Merge → **Approve** apply | Apply xanh |

> Nếu PR tự đổi đích sau khi xoá nhánh trước: bình thường. Nếu có conflict, báo mình.

**3. Ruleset bảo vệ `main`** (Settings → Rules → Rulesets, theo A04 Phần 4.3).

**4. Kiểm tra CI app**
| # | Làm | Kỳ vọng |
|---|---|---|
| 1 | Nhánh mới, sửa nhỏ app (vd thêm field vào `/version` + sửa test) → PR | `ci / test` xanh → `ci / image` (build arm64 + Trivy) xanh, **không push** |
| 2 | Merge | `image` push `shipfast:<sha7>`; Summary hiện URI; `deploy` được kích hoạt → **Reject** (để A5) |
| 3 | Re-run job `image` trên main | "Image … đã tồn tại, bỏ qua push" |
| 4 | Sửa test cho sai trên PR | `test` đỏ, `image` không chạy |
| 5 | `git push origin main` thử push thẳng | Bị chặn `GH013` |
| 6 | **CloudTrail → Event history → Event name = AssumeRoleWithWebIdentity** | Thấy role GitHub đã assume, kèm `sub` |

**Cuối buổi — teardown (bắt buộc):**
```bash
cd ~/Documents/devops && scripts/teardown.sh     # gõ destroy-dev
```
Kỳ vọng: tự tắt deletion protection RDS → destroy → in ✅ cho ALB, NAT, RDS, EC2, EIP, WAF.
➜ Ghi `notes/A03.md`, `notes/A04.md`.

---

## Buổi 3 — A5 + A6 (~3h, ~$0,4)

### Chuẩn bị
```bash
brew install jq
aws sso login --sso-session shipfast && export AWS_PROFILE=shipfast-dev
cd ~/Documents/devops && git switch main && git pull
cd terraform/envs/dev && terraform init && terraform plan -out=tfplan && terraform apply tfplan
cd ~/Documents/devops
URL=$(terraform -chdir=terraform/envs/dev output -raw alb_url)
```
> Hoặc dựng bằng CI: sửa nhỏ một file `terraform/**` → PR → merge → Approve apply.

### A5 — Blue/green (90 phút)

| # | Lệnh / làm | Kỳ vọng |
|---|---|---|
| 1 | `scripts/bluegreen.sh status` | Active `blue`, `blue=100 green=0`, blue 2 healthy |
| 2 | Terminal riêng: vòng `curl` lệnh dưới | |
| 3 | `BAKE_SECONDS=60 KEEP_OLD_MINUTES=1 scripts/bluegreen.sh deploy <tag-có-trong-ECR>` | Green healthy → smoke → 10 → 50 → 100%; vòng curl **toàn 200**, version đổi dần |
| 4 | Merge 1 thay đổi app → `ci` push → `deploy` tự chạy → **Approve** | Log job: healthy → smoke → 3 bước traffic → chốt → giữ 15' → tắt màu cũ |
| 5 | Bản lỗi `/items` (A05 Phần 6.4: build + push tay, **không merge**) → Actions → **deploy** → Run workflow với tag đó | Lên 10% → alarm `…-5xx` → **ROLLBACK**, job đỏ; curl `/items` chỉ lỗi vài lần |
| 6 | Sau một deploy thành công, trong 15': Actions → **rollback** | Traffic về màu cũ trong vài giây; job deploy tỉnh dậy ghi "không tắt" |
| 7 | Thử rollback **sau** 15' | Báo màu cũ không còn máy → gợi ý deploy lại tag cũ |

```bash
while true; do printf '%s %s %s\n' "$(date +%T)" "$(curl -s -o /dev/null -w '%{http_code}' $URL/version)" "$(curl -s $URL/version)"; sleep 0.5; done
```

### A6 — Observability + hardening (60 phút)

| # | Lệnh / làm | Kỳ vọng |
|---|---|---|
| 1 | `open "$(terraform -chdir=terraform/envs/dev output -raw dashboard_url)"` | Dashboard 8 ô; lúc deploy thấy ô "Request theo màu" chuyển dần |
| 2 | `aws cloudwatch set-alarm-state --alarm-name shipfast-dev-elb-5xx --state-value ALARM --state-reason test` | Composite `shipfast-dev-user-facing` → **1 email**; vài phút sau email OK |
| 3 | `aws logs test-metric-filter --filter-pattern '{ ($.msg = "request") && ($.status >= 500) }' --log-event-messages '{"msg":"request","status":503}' '{"msg":"request","status":200}'` | Chỉ dòng 503 khớp |
| 4 | **CloudWatch → Metrics → CWAgent → AutoScalingGroupName** | Có `mem_used_percent` (máy tạo **sau** A6 mới có agent) |
| 5 | **EC2 → Instances** → chọn 1 máy → Tags | Có `Project`, `Owner`, `CostCenter` |
| 6 | `terraform -chdir=terraform/envs/dev apply -var enable_waf=true` | Tạo web ACL + gắn ALB |
| 7 | `curl -s -o /dev/null -w '%{http_code}\n' -G --data-urlencode 'q=<script>alert(1)</script>' $URL/items` | `403` |
| 8 | `curl -s -o /dev/null -w '%{http_code}\n' -G --data-urlencode "q=1' OR '1'='1" $URL/items` | `403` |
| 9 | `seq 1500 \| xargs -P 30 -I{} curl -s -o /dev/null -w '%{http_code}\n' $URL/health \| sort \| uniq -c` | Xuất hiện `403` sau ~1000 request |
| 10 | `terraform -chdir=terraform/envs/dev apply -var enable_waf=false` | Gỡ WAF (hết tính phí) |
| 11 | `aws rds delete-db-instance --db-instance-identifier shipfast-dev-postgres --skip-final-snapshot` | **Lỗi** `Cannot delete protected DB Instance` → deletion protection hoạt động. (Không thử bằng `terraform destroy`: nó xoá dở dang các tài nguyên khác trước khi gặp lỗi ở RDS) |
| 12 | Actions → **destroy** → gõ `destroy-dev` → Approve | Job xanh, in ✅ từng mục |

➜ Ghi `notes/A05.md`, `notes/A06.md`; bổ sung lỗi thực tế vào cuối `notes/phase0-tong-hop.md`.

---

## Khi nào dừng để hỏi
- Plan có **`destroy`** hoặc **`replace`** mà bạn không chờ đợi.
- Lỗi quyền (`AccessDenied`, `not authorized`) — chép nguyên thông báo.
- Bất kỳ lúc nào tài nguyên tốn tiền còn chạy mà bạn phải dừng giữa chừng → chạy `scripts/teardown.sh` trước.
