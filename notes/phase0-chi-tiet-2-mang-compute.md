# Chi tiết 2/3 — Mạng VPC, compute, load balancing, database, registry (A2, A3)

> Bản chi tiết cho mục A4–A5 của [phase0-tong-hop.md](phase0-tong-hop.md).
> Trước: [1/3 nền + Terraform](phase0-chi-tiet-1-nen-terraform.md) · Tiếp theo: [3/3 CI/CD + deploy + observability](phase0-chi-tiet-3-cicd-deploy-observability.md)

---

## 1. VPC (A2)

### 1.1 Chia địa chỉ IP
- VPC `10.0.0.0/16` = 65.536 địa chỉ. Subnet `/24` = 256 địa chỉ, **AWS giữ 5** (network, router `.1`, DNS `.2`, dự phòng `.3`, broadcast) → còn 251.
- `cidrsubnet("10.0.0.0/16", 8, i)` → `10.0.i.0/24`. Project: public `0–1`, app `10–11`, db `20–21` → nhìn IP biết tầng.
- **Mỗi subnet nằm trong đúng 1 AZ** → muốn HA phải có subnet ở ≥ 2 AZ cho mỗi tầng.
- Chọn CIDR **không trùng** với mạng khác sẽ nối vào (VPC peering, Transit Gateway, VPN về văn phòng) — trùng thì không định tuyến được.

### 1.2 Route table quyết định public / private
| Tầng | Route `0.0.0.0/0` | Đặt gì | Từ internet vào được? | Ra internet được? |
|---|---|---|---|---|
| **public** | → **Internet Gateway** | ALB, NAT | Có (nếu có public IP + SG cho phép) | Có |
| **app** (private) | → **NAT Gateway** | EC2 | **Không** | Có (qua NAT) |
| **db** (isolated) | *(không có)* | RDS | Không | **Không** |

Route `10.0.0.0/16 → local` luôn có sẵn: mọi subnet trong VPC nói chuyện được với nhau (SG mới là thứ chặn).

### 1.3 NAT Gateway
- Đặt ở **public** subnet, có **Elastic IP**. Dịch địa chỉ nguồn: máy private → IP của NAT → internet. Chỉ chiều đi ra.
- Tính tiền: **~$0,045/giờ + ~$0,045/GB xử lý** → thứ tốn tiền nhất của lab nếu quên destroy.
- **Single NAT** (lab): AZ chứa NAT chết → AZ kia cũng mất đường ra. **Một NAT mỗi AZ** (production): mỗi AZ route ra NAT của chính nó, còn tránh được phí traffic chéo AZ.
- NAT Gateway (managed, tự scale) vs **NAT instance** (EC2 tự làm, rẻ, phải tự lo HA, tắt source/dest check) — đề có thể hỏi.

### 1.4 VPC endpoint: đi tới dịch vụ AWS không qua internet
| | **Gateway endpoint** | **Interface endpoint (PrivateLink)** |
|---|---|---|
| Dịch vụ | **Chỉ S3 và DynamoDB** | Hầu hết dịch vụ (ECR, SSM, Secrets Manager, Logs, STS...) |
| Cách hoạt động | Thêm **route** (prefix list của dịch vụ) vào route table | Tạo **ENI có IP private** trong subnet; private DNS trỏ tên dịch vụ về IP đó |
| Chi phí | **Miễn phí** | ~$0,01/giờ × mỗi AZ × mỗi endpoint + phí GB |
| Bảo vệ bằng | Endpoint policy | Endpoint policy + **Security Group** |
| Project | S3 (layer image ECR thật ra nằm trên S3 → giảm phí NAT) | Không dùng (lab dùng NAT rẻ hơn; production private hoàn toàn thì cần ECR api/dkr, Logs, SSM...) |

**Endpoint policy** giới hạn được truy cập qua endpoint (ví dụ chỉ bucket của Org). Bucket policy có thể yêu cầu `aws:SourceVpce` → chỉ nhận request đi qua endpoint của bạn.

### 1.5 Security Group vs NACL
| | Security Group | NACL |
|---|---|---|
| Gắn vào | **ENI** (EC2, ALB, RDS, Lambda trong VPC...) | **Subnet** |
| Trạng thái | **Stateful**: cho vào thì chiều trả về tự được ra | **Stateless**: phải mở cả 2 chiều (kể cả cổng tạm 1024–65535 cho chiều về) |
| Rule | Chỉ **Allow** | Allow **và Deny**, có số thứ tự, xét từ nhỏ đến lớn |
| Nguồn | CIDR **hoặc SG khác** | Chỉ CIDR |
| Dùng khi | Mọi lúc (lớp chính) | Chặn nhanh 1 dải IP xấu ở mức subnet |

**Chuỗi SG của ShipFast:**
```
internet ─:80/443─► alb-sg ─:8000─► app-sg ─:5432─► db-sg
```
- `app-sg` cho phép nguồn **là `alb-sg`** (không phải CIDR) → ALB thêm/bớt node, đổi IP vẫn đúng; máy lạ trong cùng subnet vẫn bị chặn.
- `db-sg` không có rule egress: DB không cần chủ động gọi ra ngoài.
- **Default SG bị khoá** (không rule): tài nguyên nào quên gán SG sẽ không thông được với ai.
- Viết rule bằng `aws_vpc_security_group_ingress_rule` riêng (provider mới) → mỗi rule là 1 tài nguyên, tránh xung đột.

### 1.6 VPC Flow Logs
- Ghi metadata mọi kết nối IP: nguồn, đích, cổng, số byte, **ACCEPT/REJECT** (không ghi nội dung gói tin).
- Gắn ở VPC / subnet / ENI; gửi tới CloudWatch Logs, S3 hoặc Firehose.
- Dùng: "sao EC2 không vào được RDS?" → thấy `REJECT` ở cổng 5432 → lỗi SG/NACL. Điều tra bảo mật (IP lạ quét cổng).

---

## 2. ECR — kho image (A3)

| Tính năng | Ý nghĩa | Project |
|---|---|---|
| **Tag immutability** | Tag đã có thì không push đè | `IMMUTABLE` + tag = git SHA → "a1b2c3d" ở mọi môi trường là **cùng một image** |
| **Scan on push** | Quét CVE gói OS (basic) | Bật. Enhanced scanning (Inspector) quét liên tục + thư viện ngôn ngữ (B30) |
| **Lifecycle policy** | Tự xoá image | Untagged sau 1 ngày; giữ 20 image gần nhất |
| **Repository policy** | Resource policy cho cross-account pull | Phase 2 (prod kéo image từ dev) |
| **Replication** | Sao chép sang region/account khác | DR, Phase 3 |
| Đăng nhập | `aws ecr get-login-password \| docker login` — token sống **12h** | User data, CI |

Vì sao không dùng tag `latest`: không biết chính xác đang chạy bản nào, rollback không xác định, cache của máy có thể giữ bản cũ.

---

## 3. Application Load Balancer (A3)

### 3.1 Thành phần
```
ALB (public subnet ×2, alb-sg)
 └─ Listener :80  (port + protocol)
     ├─ Rule 10: header X-Target-Color=blue  → TG blue        (A5)
     ├─ Rule 20: header X-Target-Color=green → TG green       (A5)
     └─ Default action: forward có trọng số blue 100 / green 0
            └─ Target group: danh sách target + health check
```
| Thành phần | Ý nghĩa |
|---|---|
| **Listener** | Cổng ALB lắng nghe (80/443). HTTPS cần certificate ACM + `ssl_policy` |
| **Rule** | Điều kiện (path, host, header, method, query, source IP) → hành động (forward, redirect, fixed-response, authenticate OIDC/Cognito). Priority nhỏ xét trước |
| **Target group** | Nơi gửi traffic. `target_type`: `instance` (EC2 qua ASG), `ip` (**Fargate**, on-prem), `lambda` |
| **Health check** | Path, matcher, interval, timeout, healthy/unhealthy threshold |

### 3.2 Health check và thời gian phát hiện lỗi
- Project: interval 15s, unhealthy threshold 3 → mất **~45s** để đánh dấu máy hỏng; healthy threshold 2 → **~30s** để nhận máy mới.
- Ngắn quá → máy chập chờn bị loại oan; dài quá → người dùng gặp lỗi lâu.
- ALB **không gửi traffic** cho target unhealthy. Nếu **tất cả** đều unhealthy, ALB "fail open" — gửi cho tất cả (tránh sập hoàn toàn vì health check sai).

### 3.3 Deregistration delay (connection draining)
Gỡ target (scale in, deploy): ALB **ngừng gửi request mới** nhưng chờ request đang dở chạy xong tối đa N giây (mặc định 300s, project 30s). Quá dài → deploy chậm; quá ngắn → cắt ngang request của người dùng.

### 3.4 Trọng số (weighted target groups)
Default action `forward` có nhiều TG, mỗi TG một `weight` (0–999). Tỉ lệ traffic = weight / tổng. Đổi trọng số **có hiệu lực ngay** (khác Route 53 weighted phải chờ TTL DNS). Stickiness ở mức target group của forward: người dùng dính 1 màu trong khoảng thời gian cấu hình.

### 3.5 Bảo mật & log
- `drop_invalid_header_fields = true`: chống HTTP request smuggling (Security Hub ELB.4).
- **Access log → S3**: mỗi request 1 dòng (IP, latency, status, target...). **Chỉ SSE-S3**; bucket policy cho **ELB service account** của region. Query bằng Athena.
- ALB vs NLB: ALB = L7 HTTP (path/host routing, WAF, OIDC auth); **NLB** = L4 TCP/UDP/TLS, IP tĩnh/Elastic IP, độ trễ cực thấp, giữ IP client, **không gắn WAF**. GWLB = chèn appliance bảo mật.

---

## 4. EC2 + Launch template + Auto Scaling Group (A3)

### 4.1 Launch template
"Khuôn" tạo máy: AMI, instance type, instance profile, SG, user data, IMDS, ổ đĩa, tag. **Có version**; ASG trỏ `latest_version`. Đổi template **không** thay máy đang chạy — chỉ máy tạo sau mới dùng bản mới (muốn thay hết: **instance refresh** hoặc blue/green như A5). Launch **configuration** là bản cũ đã ngừng → đề luôn chọn template.

### 4.2 AMI từ SSM public parameter
`/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64` → luôn ra ID AMI mới nhất đúng region. Không hard-code `ami-xxx` (mỗi region một ID, đổi theo bản vá). Doanh nghiệp: tự build **golden AMI** bằng EC2 Image Builder (B17) rồi công bố qua parameter riêng.

### 4.3 User data
- Script chạy **1 lần**, bằng **root**, lúc boot đầu tiên (cloud-init). Log: `/var/log/cloud-init-output.log`.
- Project: cài Docker + CloudWatch Agent → đọc tag image (SSM) → đọc mật khẩu DB (Secrets Manager) → login ECR → `docker run`.
- `set -euo pipefail`: bước nào lỗi thì dừng, không chạy container nửa vời → máy không healthy → ASG thay.
- Giới hạn 16 KB; nhiều logic → đóng gói vào AMI hoặc dùng SSM/State Manager.

### 4.4 Auto Scaling Group
| Thuộc tính | Ý nghĩa | Project |
|---|---|---|
| `min / max / desired` | Giới hạn và số máy mong muốn | blue 0/4/2, green 0/4/0 |
| `vpc_zone_identifier` | Subnet (nhiều AZ) → ASG **rải đều**; AZ chết thì tạo bù ở AZ còn lại | 2 app subnet |
| `target_group_arns` | ASG tự register/deregister máy vào TG | TG cùng màu |
| `health_check_type` | `EC2` (chỉ máy chết) / **`ELB`** (cả khi app chết) | `ELB` |
| `health_check_grace_period` | Thời gian "miễn chấm điểm" sau khi máy bật | 180s |

**Lỗi kinh điển:** grace period ngắn hơn thời gian user data chạy xong → ASG thấy unhealthy → thay máy → máy mới lại chưa kịp xong → **thay máy vô tận**.

**Scaling policy** (Phase 3): target tracking (giữ CPU 50%, `ALBRequestCountPerTarget`), step, scheduled, predictive. **Lifecycle hook** (B25): tạm dừng máy ở trạng thái Pending:Wait / Terminating:Wait để chạy việc (lấy log trước khi xoá). **Warm pool**: máy dựng sẵn để scale nhanh.

### 4.5 Session Manager thay SSH
- Không mở port 22, không key pair, không bastion; quyền vào máy kiểm soát bằng IAM; **ghi lại phiên** (S3/CloudWatch).
- Điều kiện: **SSM Agent** (có sẵn trên AL2023) + role `AmazonSSMManagedInstanceCore` + đường ra tới endpoint SSM (NAT hoặc interface endpoint `ssm`, `ssmmessages`, `ec2messages`).
- `aws ssm start-session --target i-xxx` (cần session-manager-plugin trên laptop). Cũng dùng **port forwarding** để vào RDS từ laptop.

---

## 5. RDS PostgreSQL (A3, A6)

| Tính năng | Ý nghĩa | Project |
|---|---|---|
| **DB subnet group** | Subnet được phép đặt DB, ≥ 2 AZ (để Multi-AZ/failover có chỗ) | 2 db subnet |
| `publicly_accessible = false` | Không có IP public | ✓ |
| **`manage_master_user_password`** | RDS sinh mật khẩu, cất ở **Secrets Manager**, có rotation; Terraform chỉ biết ARN → mật khẩu **không vào state** | ✓ |
| **Storage autoscaling** | `max_allocated_storage` > `allocated_storage` → tự nới khi còn < 10% trống | 20 → 50 GB |
| **Mã hoá at-rest** | KMS; **chỉ bật được lúc tạo** (DB cũ không mã hoá: snapshot → copy có mã hoá → restore) | ✓ |
| **Multi-AZ** (instance) | Standby **đồng bộ** ở AZ khác, **không đọc được**, failover tự động 1–2 phút, **cùng DNS** | Biến, bật ở B15 |
| **Read replica** | Bản sao **bất đồng bộ**, **đọc được**, có thể ở region khác, promote thành DB độc lập | B15 |
| **Automated backup + PITR** | Khôi phục về bất kỳ giây nào trong N ngày (tạo **instance mới**) | 7 ngày (A6) |
| **Snapshot tay** | Giữ đến khi tự xoá; copy cross-region/account | Final snapshot (biến) |
| `deletion_protection` | Chặn xoá (kể cả `terraform destroy`) | Bật (A6), `teardown.sh` tự tắt |
| Log exports | Log Postgres → CloudWatch Logs | A6 |
| Giám sát sâu | **Enhanced Monitoring** (OS, tới 1s), **Performance Insights** (truy vấn nào gây tải) | Khái niệm |

---

## 6. Secrets Manager vs SSM Parameter Store (dùng ở A3, A5)

| | Parameter Store | Secrets Manager |
|---|---|---|
| Giá | Standard **miễn phí** | ~$0,40/secret/tháng |
| Loại | String, StringList, **SecureString** (KMS) | Secret (thường là JSON) |
| **Rotation tự động** | Không | **Có** (Lambda; RDS-managed có sẵn) |
| Cross-account | Hạn chế (advanced tier chia sẻ qua RAM) | **Resource policy** |
| Project | `/shipfast/dev/active_color`, `/<color>/image_tag`, config CloudWatch Agent | Mật khẩu RDS |
| Dùng khi | Cấu hình, cờ, giá trị không bí mật hoặc bí mật đơn giản | Mật khẩu DB, API key cần xoay vòng |

Phân cấp tên `/project/env/...` → cấp quyền theo prefix (`parameter/shipfast/dev/*`), lấy cả nhánh bằng `get-parameters-by-path`.

---

## 7. Logs của container (A3)
- Docker **log driver `awslogs`**: daemon Docker trên host đẩy stdout/stderr của container thẳng lên CloudWatch Logs bằng credential của instance profile.
- Log group **tạo trước bằng Terraform** để đặt **retention** (không đặt = giữ vĩnh viễn, trả tiền mãi). Không cấp `logs:CreateLogGroup` cho app.
- Stream theo máy: `blue-ip-10-0-10-23` → biết log của màu nào, máy nào.
- Log JSON → **Logs Insights** tách field tự động: `filter msg = "request" and status >= 500`.
