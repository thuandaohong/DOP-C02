# Exam guide DOP-C02, giải thích chi tiết

> Nguồn: exam guide chính thức của AWS (bản DOP-C02, đọc ngày 01/12/2026) và trang certification.
> Mỗi task gồm: **nội dung đề hỏi** → **kiến thức cần hiểu** → **tình huống đề hay ra** → **học ở buổi nào**.

---

## Phần 1. Thông tin kỳ thi

| Mục | Chi tiết | Ý nghĩa với bạn |
|---|---|---|
| Số câu | **75 câu**: 65 câu tính điểm + 10 câu thử nghiệm (không tính điểm, nhưng không biết câu nào) | Phải làm nghiêm túc mọi câu |
| Thời gian | **180 phút** → ~2,4 phút/câu | Câu rất dài (5–10 dòng tình huống), luyện đọc nhanh là bắt buộc |
| Dạng câu | **Multiple choice**: 1 đúng / 3 sai. **Multiple response**: chọn ≥2 trong ≥5 đáp án | Câu chọn nhiều đáp án phải đúng **hết** mới được điểm |
| Câu bỏ trống | Tính là sai, **không trừ điểm khi đoán sai** | Không bao giờ bỏ trống |
| Điểm đậu | **750 / 1000** (thang điểm quy đổi) | Ước chừng đúng ~72–75% |
| Mô hình chấm | **Compensatory**: chỉ cần tổng điểm đậu, không cần đậu từng domain | Domain mạnh bù được domain yếu, nhưng không nên bỏ domain nào |
| Giá | **300 USD** | |
| Ngôn ngữ | Anh, Nhật, Hàn (bản tiếng Hàn ngừng sau 31/12/2026), Trung giản thể | Thi tiếng Anh |
| Hình thức | Trung tâm Pearson VUE hoặc online có giám thị | Thi online cần phòng kín, webcam, bàn trống |
| Hiệu lực | **3 năm** | |
| Kinh nghiệm khuyến nghị | ≥2 năm vận hành AWS + biết lập trình / scripting | Plan này thay phần kinh nghiệm bằng lab thật |
| Phiên bản | DOP-C02 vẫn là bản hiện hành, **chưa có thông báo DOP-C03** | Kiểm tra lại trước khi đặt lịch |

**Lưu ý:** đề dùng **tên ngắn** của service (ví dụ "Kinesis Data Firehose" thay vì "Amazon Kinesis Data Firehose"). Danh sách tên ngắn có trong nút Help khi thi.

### Tư duy "Professional": đề hỏi gì khác bản Associate?

Đề Associate hỏi "service nào làm được X". Đề Professional hỏi "**trong 4 cách đều làm được X, cách nào tốt nhất theo ràng buộc Y**". Ràng buộc nằm trong vài chữ cuối câu hỏi:

| Cụm từ trong đề | Nghĩa là nên chọn |
|---|---|
| *least operational overhead* / *minimal management effort* | Managed service, có sẵn tính năng, **không tự viết script / Lambda** nếu có cách native |
| *most cost-effective* | Rẻ nhất mà **vẫn đáp ứng yêu cầu** (ví dụ pilot light thay vì multi-site) |
| *minimal downtime* / *zero downtime* | Blue/green, immutable, rolling with additional batch |
| *fastest recovery* / *lowest RTO* | Warm standby / multi-site, failover tự động |
| *least privilege* | Policy hẹp nhất, có điều kiện, dùng role thay vì user |
| *automatically* / *without manual intervention* | EventBridge + Lambda / SSM Automation / Config remediation |
| *across all accounts* / *organization-wide* | Organizations, StackSets (service-managed), delegated admin, SCP |

Mẹo: đọc **câu hỏi cuối** trước, gạch chân ràng buộc, rồi mới đọc tình huống.

---

## Phần 2. Sáu domain: task và kiến thức liên quan

```
Domain 1  SDLC Automation .................. 22%  ███████████
Domain 2  Config Management & IaC .......... 17%  ████████▌
Domain 6  Security & Compliance ............ 17%  ████████▌
Domain 3  Resilient Cloud Solutions ........ 15%  ███████▌
Domain 4  Monitoring & Logging ............. 15%  ███████▌
Domain 5  Incident & Event Response ........ 14%  ███████
```

Với 65 câu tính điểm, mỗi 1% ≈ 0,65 câu → Domain 1 có khoảng **14 câu**, Domain 5 khoảng **9 câu**.

---

### Domain 1 — SDLC Automation (22%)

Domain nặng nhất: **đưa code từ máy dev lên production một cách tự động, an toàn, có kiểm thử, rollback được.**

#### Task 1.1 · Implement CI/CD pipelines

**Đề hỏi:** dựng pipeline cho một hoặc nhiều account; quản lý repo code / image / artifact; cấu hình build; quản lý secret khi build và deploy; chọn chiến lược deploy.

**Kiến thức cần hiểu**
- **CI vs CD:** CI (Continuous Integration) = mỗi lần merge đều build + test tự động. CD có 2 nghĩa: *Continuous Delivery* (luôn sẵn sàng deploy, nhưng cần người bấm) và *Continuous Deployment* (tự deploy thẳng lên prod).
- **Bộ AWS-native:**
  ```
  Source (GitHub qua CodeConnections / S3 / ECR)
     → CodeBuild (build, test, đóng gói)
     → CodeDeploy / CloudFormation / ECS action (deploy)
  điều phối bởi CodePipeline
  ```
- **CodePipeline:** stage → action; action trong cùng stage chạy song song nếu cùng `runOrder`; artifact truyền giữa các stage qua **S3 artifact bucket**.
- **Pipeline multi-account:** pipeline nằm ở account "tools", deploy sang dev/prod bằng cách **assume role** trong account đích. Cần 3 thứ: **KMS CMK** (key do bạn tạo, không dùng key mặc định `aws/s3`) có key policy cho account đích + **bucket policy** cho account đích đọc artifact + **cross-account role** trong account đích.
- **Secret khi build:** buildspec có `env: secrets-manager:` và `env: parameter-store:`. **Không bao giờ** để secret trong biến môi trường dạng chữ thường của project CodeBuild.

**Tình huống đề hay ra**
> "Pipeline ở account A cần deploy CloudFormation vào account B, bị lỗi AccessDenied khi đọc artifact." → Kiểm tra KMS key policy và bucket policy, không phải IAM của account A.

**Học ở:** B8, B9, B12 · A4 (GitHub Actions tương đương)

#### Task 1.2 · Integrate automated testing into CI/CD pipelines

**Đề hỏi:** loại test nào chạy ở giai đoạn nào; chạy test khi có PR; load test; dùng exit code để biết pass hay fail; code coverage.

**Kiến thức cần hiểu**
- **Kim tự tháp test và vị trí trong pipeline:**

  | Loại test | Chạy khi | Tốc độ |
  |---|---|---|
  | Unit test, lint, SAST (quét code) | Mỗi commit / PR | Giây |
  | Security scan image (ECR / Inspector) | Sau build image | Phút |
  | Integration test | Sau khi deploy lên môi trường test | Phút |
  | Acceptance / UI test | Môi trường staging | Phút–giờ |
  | Load / stress test | Staging, trước khi lên prod | Giờ |

- **Exit code:** CodeBuild coi lệnh trả **exit code ≠ 0 là fail**, và pipeline dừng. Test của bạn phải trả exit code đúng (pytest làm sẵn điều này).
- **CodeBuild reports:** đọc file JUnit XML / coverage để hiện báo cáo test trong console.
- **Chạy test khi có PR:** CodeBuild webhook (filter theo event `PULL_REQUEST_CREATED`); CodePipeline V2 có trigger theo branch / PR.
- **Gọi service AWS để test:** Lambda invoke action trong pipeline; CodeDeploy hook (`AfterAllowTestTraffic`) gọi Lambda test bản mới trước khi chuyển traffic.

**Tình huống đề hay ra**
> "Muốn chạy unit test mỗi khi dev mở PR, và chặn merge nếu fail, ít công vận hành nhất." → CodeBuild + webhook PR + báo trạng thái về repo.

**Học ở:** B1 (stage test trong Dockerfile), B8, B11, A4

#### Task 1.3 · Build and manage artifacts

**Đề hỏi:** tạo và lưu artifact an toàn; vòng đời artifact; build image EC2 và image container tự động.

**Kiến thức cần hiểu**
- **Artifact** = sản phẩm build, không đổi sau khi tạo: image Docker, file zip, AMI, package.
- **Nơi lưu:**

  | Kho | Chứa |
  |---|---|
  | **ECR** | Image container (scan on push, lifecycle policy xoá image cũ, replication cross-region / cross-account) |
  | **CodeArtifact** | Package: npm, pip, Maven, NuGet. Làm **proxy** cho kho public (upstream) để chặn package lạ / cache lại |
  | **S3** | Zip bundle, artifact của pipeline (bật versioning + mã hoá) |
  | **EC2 Image Builder** | Tạo **AMI / image container** tự động theo lịch: recipe + component + test + distribution sang account/region khác |

- **Bất biến (immutable artifact):** build **một lần**, đem cùng artifact đó deploy dev → staging → prod. Không build lại cho từng môi trường. Tag image bằng git SHA, không dùng `latest`.
- **Vòng đời:** ECR lifecycle policy (giữ N image gần nhất), S3 lifecycle (chuyển Glacier / xoá).

**Tình huống đề hay ra**
> "Dev tải package từ internet, công ty muốn kiểm soát và cache package." → CodeArtifact với upstream repository nối tới public repo.
> "Cần AMI vá lỗi hàng tháng, phân phối sang 3 region." → EC2 Image Builder pipeline có lịch + distribution settings.

**Học ở:** B1 (tag theo SHA), B8 (ECR, CodeArtifact), B17 (Image Builder), A3

#### Task 1.4 · Implement deployment strategies for instance, container, and serverless environments

**Đề hỏi:** deploy lên EC2 / ECS / EKS / Lambda; mutable vs immutable; cấu hình CodeDeploy agent; **troubleshoot deploy lỗi**; blue/green, canary.

**Kiến thức cần hiểu**
- **Mutable vs immutable:**
  - *Mutable* (in-place): cập nhật trên server đang chạy. Rẻ, nhưng dễ lỗi và rollback chậm.
  - *Immutable*: tạo server / task mới với bản mới rồi bỏ server cũ. An toàn hơn, rollback nhanh.
- **Các chiến lược deploy:**

  | Chiến lược | Cách làm | Downtime | Rollback |
  |---|---|---|---|
  | All-at-once | Cập nhật tất cả cùng lúc | Có | Deploy lại bản cũ |
  | Rolling | Cập nhật từng lô | Không (giảm capacity) | Deploy lại |
  | Blue/green | Dựng môi trường mới song song, chuyển traffic | Không | Chuyển traffic về, rất nhanh |
  | Canary | Chuyển một phần nhỏ (10%) trước, rồi phần còn lại | Không | Nhanh |
  | Linear | Chuyển đều, ví dụ 10% mỗi phút | Không | Nhanh |

- **CodeDeploy hỗ trợ gì cho từng nền tảng** (rất hay hỏi):

  | Nền tảng | Kiểu deploy | Chuyển traffic |
  |---|---|---|
  | EC2 / on-prem | In-place hoặc blue/green | **Theo lô instance** (OneAtATime, HalfAtATime, AllAtOnce, hoặc tự định nghĩa) |
  | ECS | Blue/green | **Canary, Linear, AllAtOnce** |
  | Lambda | Đổi trọng số alias | **Canary, Linear, AllAtOnce** |

- **CodeDeploy agent:** chỉ cần cho **EC2 / on-prem**. Lỗi hay gặp: agent không chạy, instance profile thiếu quyền đọc S3, sai tag deployment group.
- **Storage khi deploy:** dữ liệu cần giữ qua các lần deploy (upload của user, session) không được nằm trên ổ EC2. Đưa ra **EFS** (chia sẻ nhiều instance), **S3**, hoặc DB. EBS gắn với 1 instance / 1 AZ.

**Tình huống đề hay ra**
> "Deploy Lambda, muốn 10% traffic sang bản mới trong 10 phút, có lỗi thì tự quay lại." → SAM `DeploymentPreference: Canary10Percent10Minutes` + CloudWatch alarm.
> "Deploy CodeDeploy lên EC2 bị fail ở bước `ApplicationStop` ngay lần đầu." → Lần đầu chưa có bản cũ, script tham chiếu file không tồn tại → sửa script, hoặc dùng `--ignore-application-stop-failures`.

**Học ở:** A5 (blue/green tự làm), B10, B13, B14, B18

---

### Domain 2 — Configuration Management and IaC (17%)

**Hạ tầng viết bằng code, tái sử dụng được, quản lý được thay đổi, áp dụng cho nhiều account.**

#### Task 2.1 · Define cloud infrastructure and reusable components

**Đề hỏi:** viết template IaC (SAM, CloudFormation, CDK); StackSets cho nhiều account / region; chọn service quản lý cấu hình phù hợp; đóng gói chuẩn bảo mật thành template tái sử dụng.

**Kiến thức cần hiểu**
- **3 công cụ IaC native:**

  | Công cụ | Là gì | Khi nào dùng |
  |---|---|---|
  | **CloudFormation** | YAML / JSON khai báo | Nền tảng của tất cả, đề hỏi nhiều nhất |
  | **SAM** | Phần mở rộng của CFN cho serverless (`Transform: AWS::Serverless-2016-10-31`) | Lambda, API Gateway, canary deploy |
  | **CDK** | Viết bằng Python / TypeScript, **sinh ra CloudFormation** (`cdk synth`) | Team thích code, cần logic phức tạp |

- **Quản lý thay đổi:** **change set** (xem trước thay đổi, giống `terraform plan`), **stack policy** (chặn update tài nguyên quan trọng), **drift detection** (phát hiện ai sửa tay), `DeletionPolicy` / `UpdateReplacePolicy`.
- **StackSets:** deploy một template sang nhiều account × nhiều region. *Service-managed* (dùng Organizations, tự deploy khi có account mới vào OU) vs *self-managed* (tự tạo IAM role).
- **Chọn service quản lý cấu hình:**

  | Service | Dùng để |
  |---|---|
  | **Systems Manager** (State Manager, Run Command, Patch Manager…) | Cấu hình bên trong OS của EC2 / on-prem |
  | **AWS Config** | Ghi lại và **đánh giá** cấu hình tài nguyên AWS có đúng chuẩn không |
  | **AppConfig** | Config của **ứng dụng** (feature flag), deploy dần, có rollback |
  | **OpsWorks** | Chef / Puppet. **Đã ngừng hoạt động (EOL)** nhưng vẫn còn trong guide → biết khái niệm |

- **Tái sử dụng có quản trị:** **Service Catalog** (IT duyệt sẵn template, user tự bấm tạo nhưng chỉ trong khuôn khổ cho phép), **CloudFormation modules**, CDK constructs.

**Tình huống đề hay ra**
> "Cho phép dev tự tạo môi trường nhưng phải đúng chuẩn bảo mật, dev không có quyền IAM rộng." → Service Catalog + **launch constraint** (product chạy bằng role của Service Catalog, không phải quyền của dev).

**Học ở:** A1–A3 (Terraform), B3–B7, B14 (SAM), B28 (Service Catalog)

#### Task 2.2 · Automate creating, onboarding, and securing accounts in multi-account / multi-Region

**Đề hỏi:** chuẩn hoá việc tạo account; Organizations, Control Tower; IAM cho nhiều account (SCP, assume role); áp dụng guardrail bảo mật ở quy mô lớn.

**Kiến thức cần hiểu**
- **Vì sao dùng nhiều account:** cách ly giới hạn ảnh hưởng (lỗi ở dev không lan sang prod), tách billing, tách quyền.
- **Organizations:** cây OU, consolidated billing, **SCP** = giới hạn quyền tối đa của account (không cấp quyền, chỉ giới hạn; **không áp lên management account**).
- **Control Tower:** dựng sẵn landing zone theo best practice (account Log Archive, Audit), **controls** (guardrail):
  - *Preventive* → dùng SCP (chặn trước)
  - *Detective* → dùng AWS Config rule (phát hiện sau)
  - *Proactive* → dùng CloudFormation Hooks (chặn template xấu trước khi deploy)
  - **Account Factory** tạo account mới đúng chuẩn; **AFT** (Account Factory for Terraform).
- **Delegated administrator:** giao quyền quản trị GuardDuty / Security Hub / Config / StackSets cho account Security, khỏi phải dùng management account.

**Tình huống đề hay ra**
> "Tạo account mới phải tự động có CloudTrail, Config, role audit." → Control Tower Account Factory, hoặc StackSets service-managed với auto-deployment theo OU.

**Học ở:** B2, B6, B28

#### Task 2.3 · Automate complex tasks and large-scale environments

**Đề hỏi:** tự động kiểm kê (inventory), cấu hình và vá lỗi (patch); Lambda + SDK + Step Functions cho tác vụ phức tạp; đưa phần mềm về trạng thái mong muốn; duy trì compliance.

**Kiến thức cần hiểu**
- **Systems Manager:**

  | Tính năng | Việc làm |
  |---|---|
  | **Inventory** | Thu danh sách phần mềm / cấu hình trên các instance |
  | **Patch Manager** | Vá OS theo patch baseline, patch group (tag), maintenance window |
  | **State Manager** | Liên tục giữ instance ở trạng thái mong muốn (cấu hình lệch thì áp lại) |
  | **Run Command** | Chạy lệnh trên hàng loạt instance, không cần SSH |
  | **Automation** | Runbook nhiều bước (snapshot → stop → start…) |
  | **Compliance** | Báo instance nào thiếu patch / lệch cấu hình |

- **Điều kiện bắt buộc:** instance phải có **SSM Agent** + instance profile có `AmazonSSMManagedInstanceCore` + đường ra endpoint SSM (internet hoặc VPC endpoint). Đây là lỗi đề hay gài: *"instance không hiện trong Fleet Manager"*.
- **Step Functions:** điều phối nhiều bước (Lambda, SSM, chờ người duyệt), có retry / catch, trạng thái rõ ràng. Hợp hơn một Lambda dài vì Lambda chạy tối đa 15 phút.

**Tình huống đề hay ra**
> "Cần vá 500 EC2 Windows và Linux mỗi Chủ nhật, báo cáo instance nào chưa vá." → Patch Manager + maintenance window + patch group + Compliance.

**Học ở:** A3 (SSM Session Manager), B24, B31

---

### Domain 3 — Resilient Cloud Solutions (15%)

**Hệ thống không chết khi có sự cố, co giãn theo tải, và khôi phục được trong thời gian cho phép.**

#### Task 3.1 · Implement highly available solutions

**Đề hỏi:** Multi-AZ, multi-Region cho tầng compute và data; SLA; replication và failover cho dịch vụ có trạng thái; tìm và loại bỏ **single point of failure**.

**Kiến thức cần hiểu**
- **Region / AZ:** một AZ = một hoặc nhiều data center riêng biệt. **Multi-AZ** chống mất một data center; **multi-Region** chống mất cả vùng (hoặc phục vụ người dùng toàn cầu).
- **Single point of failure hay gặp:** 1 EC2 duy nhất, 1 NAT Gateway cho nhiều AZ, RDS Single-AZ, file lưu trên ổ EC2.
- **Tầng data, cách làm HA:**

  | Dịch vụ | Multi-AZ | Multi-Region |
  |---|---|---|
  | RDS | Multi-AZ (standby đồng bộ, tự failover) | Cross-region read replica (promote khi cần) |
  | Aurora | 6 bản sao trên 3 AZ sẵn | **Aurora Global Database** (RPO ~1 giây, failover ~1 phút) |
  | DynamoDB | Mặc định đã multi-AZ | **Global Tables** (active-active) |
  | S3 | Mặc định ≥3 AZ | **Cross-Region Replication (CRR)** |

- **SLA:** cam kết uptime (99,9% ≈ 8,76 giờ downtime/năm, 99,99% ≈ 52 phút). Ghép nhiều thành phần nối tiếp thì SLA tổng = **tích** các SLA, nên luôn thấp hơn từng cái.
- **Load balancer cross-zone:** ALB phân phối đều qua các AZ (mặc định bật với ALB).

**Tình huống đề hay ra**
> "App chạy 1 EC2 + RDS Single-AZ, cần HA với chi phí hợp lý." → ASG ≥2 instance qua 2 AZ sau ALB + RDS Multi-AZ.

**Học ở:** A2–A3 (VPC 2 AZ, ASG), B15, B16

#### Task 3.2 · Implement scalable solutions

**Đề hỏi:** chọn metric phù hợp để scale; kiến trúc loosely coupled; serverless; container; scale đa region.

**Kiến thức cần hiểu**
- **Các kiểu scaling policy:**

  | Policy | Cách hoạt động | Dùng khi |
  |---|---|---|
  | **Target tracking** | Giữ metric quanh mức mục tiêu (CPU 50%) | Mặc định, đơn giản nhất |
  | **Step scaling** | Vượt ngưỡng càng nhiều thì thêm càng nhiều | Cần phản ứng mạnh theo mức độ |
  | **Scheduled** | Theo giờ | Tải biết trước (8h sáng) |
  | **Predictive** | ML dự đoán từ lịch sử | Tải có chu kỳ |

- **Chọn metric đúng:** web app → `ALBRequestCountPerTarget`; worker xử lý queue → **số message trong SQS chia cho số instance** (backlog per instance), không phải CPU.
- **Loosely coupled:** đặt **SQS** giữa các thành phần. Bên nhận chết thì message vẫn nằm trong queue, bên gửi không bị ảnh hưởng.
- **Caching:** CloudFront (nội dung tĩnh, edge), ElastiCache (kết quả query DB).
- **Container:** ECS Service Auto Scaling, **capacity provider** (tự scale EC2 cho cluster ECS), Fargate (không phải quản lý server); EKS: HPA + Cluster Autoscaler / Karpenter.

**Tình huống đề hay ra**
> "Worker đọc SQS, queue bị dồn ứ vào giờ cao điểm dù CPU thấp." → Scale theo backlog per instance thay vì CPU.

**Học ở:** A3, B15, B17, B19

#### Task 3.3 · Automated recovery to meet RTO and RPO

**Đề hỏi:** khái niệm DR; AWS Backup và các chiến lược khôi phục; **test** failover; cấu hình load balancer tự hồi phục khi backend lỗi.

**Kiến thức cần hiểu**
- **RPO** (Recovery Point Objective) = được phép **mất bao nhiêu dữ liệu** (tính theo thời gian). RPO 1 giờ → backup / replicate ít nhất mỗi giờ.
- **RTO** (Recovery Time Objective) = được phép **chết bao lâu** trước khi chạy lại.
- **4 mô hình DR** (từ rẻ đến đắt, từ chậm đến nhanh):

  ```
  Backup & Restore → Pilot Light → Warm Standby → Multi-site (Active-Active)
  RTO: giờ             10s phút      phút           ~0
  Chi phí: $           $$            $$$            $$$$
  ```

  | Mô hình | Ở region DR có gì |
  |---|---|
  | Backup & Restore | Chỉ có bản backup, khi cần mới dựng hạ tầng (bằng IaC) |
  | Pilot Light | **Data đã replicate sẵn**, compute tắt hoặc không có |
  | Warm Standby | **Bản thu nhỏ đang chạy**, khi cần thì scale lên |
  | Multi-site | Chạy đầy đủ ở cả 2 region, nhận traffic thật |

- **AWS Backup:** backup tập trung theo **backup plan** + chọn tài nguyên theo **tag**; **copy cross-region / cross-account**; **Vault Lock** (không ai xoá được, kể cả root, chống ransomware).
- **AWS Elastic Disaster Recovery (DRS):** replicate liên tục server (kể cả on-prem) sang AWS, RPO tính bằng giây.
- **Test failover:** RDS `reboot --force-failover`; **AWS FIS** (Fault Injection Simulator: gây lỗi có kiểm soát, như chaos engineering); **Resilience Hub** (đánh giá app có đạt RTO/RPO mục tiêu không).

**Tình huống đề hay ra**
> "RTO 4 giờ, RPO 1 giờ, chi phí thấp nhất." → Backup & Restore hoặc Pilot Light (đọc kỹ con số).
> "RTO vài phút, có thể chịu chi phí trung bình." → Warm Standby.

**Học ở:** B15, B16, B33 (game day)

---

### Domain 4 — Monitoring and Logging (15%)

**Thu thập metric / log, phân tích để phát hiện vấn đề, và tự động phản ứng.**

#### Task 4.1 · Collect, aggregate, and store logs and metrics

**Đề hỏi:** cấu trúc metric CloudWatch; đưa log vào real-time; mã hoá log; IAM cho thu log; metric filter; metric stream; CloudWatch agent; vòng đời log; subscription filter; Logs Insights.

**Kiến thức cần hiểu**
- **Cấu trúc metric:** *namespace* (ví dụ `AWS/EC2`) → *metric name* (`CPUUtilization`) → *dimensions* (`InstanceId=i-123`). *Resolution*: standard 1 phút, **high-resolution 1 giây** (custom metric).
- **EC2 mặc định KHÔNG có metric RAM và disk usage** → phải cài **CloudWatch agent** (config lưu trong SSM Parameter Store).
- **Đưa log và metric đi đâu:**

  | Nhu cầu | Giải pháp |
  |---|---|
  | Tạo metric từ log (đếm `ERROR`) | **Metric filter** |
  | Đẩy log **real-time** đi xử lý | **Subscription filter** → Kinesis Data Streams / Firehose / Lambda / OpenSearch |
  | Đẩy **metric** liên tục ra ngoài (Datadog, S3) | **Metric streams** → Firehose |
  | Lưu log rẻ, lâu dài | Firehose → S3 + lifecycle; hoặc export task (**không real-time**) |
  | Gom log nhiều account | Subscription filter → **cross-account destination** → Firehose → S3 trung tâm |

- **Vòng đời:** đặt **retention** cho log group (mặc định **giữ mãi mãi**, tốn tiền); S3 lifecycle chuyển Glacier.
- **Mã hoá:** log group mã hoá bằng **KMS key** (key policy phải cho phép service `logs.<region>.amazonaws.com`).

**Tình huống đề hay ra**
> "Cần phân tích log gần real-time từ 50 account tại một chỗ." → Subscription filter → cross-account destination (Kinesis / Firehose) → S3 / OpenSearch.

**Học ở:** B1 (log JSON), A6, B19, B21

#### Task 4.2 · Audit, monitor, and analyze logs and metrics to detect issues

**Đề hỏi:** anomaly detection; các metric phổ biến; Inspector; Config rules; CloudTrail; dashboard; alarm; X-Ray; phân tích stream real-time; Athena, Logs Insights.

**Kiến thức cần hiểu**
- **Metric phổ biến cần thuộc:** EC2 `CPUUtilization`, `StatusCheckFailed`; ALB `HTTPCode_Target_5XX_Count`, `TargetResponseTime`, `UnHealthyHostCount`; SQS `ApproximateNumberOfMessagesVisible`, `ApproximateAgeOfOldestMessage`; RDS `DatabaseConnections`, `FreeStorageSpace`, `ReplicaLag`.
- **Alarm:** static threshold vs **anomaly detection** (ML học khoảng bình thường, hợp với traffic dao động theo giờ); **composite alarm** (A AND B) giúp giảm cảnh báo nhiễu; **metric math**.
- **X-Ray:** trace một request đi qua nhiều service (ALB → ECS → RDS), xem service map, tìm chỗ chậm. Cấu hình: daemon / ADOT sidecar cho container, bật active tracing cho Lambda / API Gateway.
- **Phân tích log:** **Logs Insights** (query log trong CloudWatch, nhanh); **Athena** (SQL trên S3, hợp với CloudTrail / ALB access log khối lượng lớn); **Quick Sight** (dashboard BI).

**Tình huống đề hay ra**
> "Traffic cao ban ngày, thấp ban đêm, threshold cố định báo động sai liên tục." → CloudWatch **anomaly detection** alarm.

**Học ở:** A6, B19, B20, B22

#### Task 4.3 · Automate monitoring and event management

**Đề hỏi:** pattern event-driven; khả năng auto scaling của nhiều service; alarm → hành động; health check; cài agent; Config rule tự khắc phục.

**Kiến thức cần hiểu**
- **Event-driven:** S3 Event Notification / EventBridge → SNS / SQS / Lambda.
- **Auto scaling không chỉ có EC2:** DynamoDB (capacity), **RDS storage auto scaling**, ECS capacity provider, EKS autoscaler, Aurora replica auto scaling.
- **Alarm action:** gửi SNS, gọi Lambda (qua SNS / EventBridge), action ASG, **EC2 automatic recovery** (alarm `StatusCheckFailed_System` → recover instance sang phần cứng khác, giữ nguyên IP và volume).
- **Health check:** ALB target group (HTTP path, ngưỡng healthy / unhealthy); Route 53 (endpoint, calculated, theo CloudWatch alarm cho tài nguyên private).
- **Agent trên EC2:** SSM Agent + CloudWatch agent (cài và cấu hình hàng loạt qua SSM).

**Tình huống đề hay ra**
> "EC2 lỗi phần cứng vật lý, cần tự khôi phục giữ nguyên Elastic IP." → CloudWatch alarm `StatusCheckFailed_System` + action **recover**.

**Học ở:** A6, B19–B21, B23, B29

---

### Domain 5 — Incident and Event Response (14%)

**Khi có sự cố hoặc sự kiện: nhận biết → thông báo → tự xử lý → tìm nguyên nhân gốc.**

#### Task 5.1 · Manage event sources to process, notify, and take action

**Đề hỏi:** các nguồn sinh event (AWS Health, EventBridge, CloudTrail); kiến trúc event-driven (fan-out, streaming, queue); xây workflow xử lý event.

**Kiến thức cần hiểu**
- **Nguồn event:**
  - **CloudTrail** → mọi API call (ai làm gì) đều đi vào EventBridge.
  - **AWS Health** → AWS báo sự cố / bảo trì ảnh hưởng tài nguyên của bạn.
  - Service events: EC2 state change, CodePipeline fail, GuardDuty finding…
- **EventBridge:** rule với **event pattern** (lọc theo `source`, `detail-type`, `detail`) → target. Có **cross-account event bus**, archive / replay, input transformer.
- **Mẫu kiến trúc:**

  | Mẫu | Service | Khi nào |
  |---|---|---|
  | Fan-out | SNS → nhiều SQS / Lambda | Một event, nhiều bên xử lý |
  | Queue | SQS (+ DLQ) | Đệm tải, xử lý lại khi lỗi |
  | Streaming | Kinesis Data Streams | Dữ liệu liên tục, cần đúng thứ tự, nhiều consumer đọc lại được |
  | Workflow | Step Functions | Nhiều bước, có điều kiện, chờ người duyệt |

**Tình huống đề hay ra**
> "Nhận thông báo khi AWS lên lịch bảo trì EC2 của mình và tự xử lý." → EventBridge rule `source: aws.health` → Lambda / SSM Automation.

**Học ở:** B23, B24

#### Task 5.2 · Implement configuration changes in response to events

**Đề hỏi:** quản lý fleet (Systems Manager, Auto Scaling); Config; áp thay đổi cấu hình; sửa hạ tầng khi có event; **đưa hệ thống về trạng thái đúng**.

**Kiến thức cần hiểu**
- **Auto-remediation:** phát hiện → sửa tự động.
  ```
  AWS Config rule NON_COMPLIANT ──→ Remediation action (SSM Automation document)
  CloudTrail event ─→ EventBridge ─→ Lambda / SSM Automation
  ```
- **Ví dụ kinh điển:** security group mở port 22 ra `0.0.0.0/0` → tự xoá rule; S3 bucket bị public → tự chặn; EBS chưa mã hoá → báo + gắn tag.
- **ASG lifecycle hook:** chặn instance lại lúc launch / terminate để làm việc gì đó (cài đặt, đẩy log) trước khi tiếp tục.

**Học ở:** A5 (rollback tự động), B23, B25, B29

#### Task 5.3 · Troubleshoot system and application failures

**Đề hỏi:** dùng CloudWatch, X-Ray, Health, OpsCenter; phân tích nguyên nhân gốc (root cause); **phân tích deploy lỗi** (CodePipeline / CodeBuild / CodeDeploy / CloudFormation / Synthetics); phân tích lỗi auto scaling, ECS, EKS.

**Kiến thức cần hiểu**: các lỗi kinh điển

| Triệu chứng | Nguyên nhân hay gặp |
|---|---|
| ECS task `STOPPED`, không kéo được image | Execution role thiếu quyền ECR, subnet private không có NAT / VPC endpoint |
| ASG tạo rồi terminate instance liên tục | Health check ELB fail (sai path / port / SG), grace period quá ngắn |
| CodeDeploy fail ở hook | Script lỗi / timeout, agent không chạy, thiếu quyền S3 |
| CloudFormation `UPDATE_ROLLBACK_FAILED` | Tài nguyên bị sửa / xoá tay → `continue-update-rollback` (bỏ qua tài nguyên lỗi) |
| CodeBuild `AccessDenied` | Service role thiếu quyền đọc SSM / Secrets / KMS |
| Lambda timeout trong VPC | Không có đường ra internet / VPC endpoint để gọi service AWS |

- **CloudWatch Synthetics:** canary (script) gọi app định kỳ như người dùng thật, phát hiện lỗi trước người dùng.
- **Systems Manager OpsCenter:** gom sự cố thành **OpsItem** để xử lý tập trung.

**Học ở:** B5, B26, A5, B33

---

### Domain 6 — Security and Compliance (17%)

**Phân quyền đúng ở quy mô lớn, tự động áp kiểm soát bảo mật, bảo vệ dữ liệu, giám sát và audit.**

#### Task 6.1 · Identity and access management at scale

**Đề hỏi:** dùng đúng loại IAM entity cho người và máy; federation (Identity Center); **permission boundary**; SCP; least privilege; RBAC / ABAC; rotate credential cho máy; MFA, STS.

**Kiến thức cần hiểu**
- **Người → Identity Center (SSO) + permission set**, không tạo IAM user. **Máy → IAM role** (instance profile, task role, OIDC cho GitHub), **không dùng access key dài hạn**.
- **Thứ tự đánh giá policy** (rất hay hỏi):
  ```
  1. Có explicit DENY ở bất kỳ đâu? → TỪ CHỐI
  2. SCP (và RCP) của Organization có cho phép không? Không → TỪ CHỐI
  3. Resource-based policy cho phép? → (cùng account) CHO PHÉP
  4. Permission boundary có cho phép không? Không → TỪ CHỐI
  5. Session policy (nếu có) có cho phép không? Không → TỪ CHỐI
  6. Identity-based policy có cho phép? → CHO PHÉP, không thì TỪ CHỐI (deny mặc định)
  ```
- **Permission boundary:** giới hạn quyền **tối đa** mà một role / user có thể có. Dùng để **giao quyền tạo role cho dev** mà không sợ họ tự cấp quyền admin cho mình.
- **RBAC vs ABAC:** RBAC = quyền theo vai trò (role Dev, role Ops). ABAC = quyền theo **tag** (`aws:PrincipalTag/team == aws:ResourceTag/team`), mở rộng tốt khi có nhiều team.
- **Rotate credential cho máy:** Secrets Manager rotation (Lambda tự đổi mật khẩu DB định kỳ).

**Tình huống đề hay ra**
> "Cho dev tự tạo IAM role cho Lambda của họ, nhưng không được vượt quá quyền X." → Permission boundary + điều kiện `iam:PermissionsBoundary` trong policy của dev.

**Học ở:** B2, A1 (OIDC), B27

#### Task 6.2 · Automation for security controls and data protection

**Đề hỏi:** thành phần bảo mật mạng (SG, NACL, Network Firewall, WAF, Shield); certificate / PKI; phân loại và mã hoá dữ liệu; áp kiểm soát cho nhiều account; **defense in depth**; tìm dữ liệu nhạy cảm (Macie); mã hoá in-transit / at-rest.

**Kiến thức cần hiểu**
- **Các lớp bảo mật mạng (defense in depth = nhiều lớp chồng nhau):**

  | Lớp | Service | Đặc điểm |
  |---|---|---|
  | Edge | **Shield** (chống DDoS), **WAF** (lọc HTTP: SQL injection, rate limit) | Gắn vào CloudFront / ALB / API Gateway |
  | VPC | **Network Firewall** | Lọc traffic cả VPC, có deep packet inspection |
  | Subnet | **NACL** | **Stateless**, có rule deny, đánh giá theo số thứ tự |
  | Instance / ENI | **Security Group** | **Stateful**, chỉ có allow |

- **Mã hoá:**
  - *At rest:* **KMS** (key policy là bắt buộc; grants; multi-Region keys), **CloudHSM** (HSM riêng, bạn toàn quyền quản lý key, cần FIPS 140-2 Level 3).
  - *In transit:* TLS, **ACM** (cấp và tự gia hạn certificate cho ALB / CloudFront).
- **Macie:** quét S3 tìm dữ liệu nhạy cảm (PII, số thẻ).
- **Áp kiểm soát cho nhiều account:** Security Hub (bật standard cho toàn org), Control Tower controls, SCP, Config conformance pack qua Organizations.

**Tình huống đề hay ra**
> "Chặn tấn công SQL injection và giới hạn request theo IP vào ALB." → **WAF** (managed rules + rate-based rule). Không phải Shield, không phải SG.

**Học ở:** A2 (SG theo chuỗi), A6 (WAF), B28, B30, B31

#### Task 6.3 · Security monitoring and auditing

**Đề hỏi:** dịch vụ audit (CloudTrail, Config, VPC Flow Logs, drift detection); phát hiện lỗ hổng và mối đe doạ (GuardDuty, Inspector, Access Analyzer, Config); các mối đe doạ phổ biến; cảnh báo khi có sự kiện bất thường.

**Kiến thức cần hiểu**: phân biệt các service (đề rất hay gài)

| Service | Trả lời câu hỏi | Ví dụ |
|---|---|---|
| **CloudTrail** | **Ai** gọi API **gì**, lúc nào? | Ai xoá bucket lúc 2h sáng |
| **AWS Config** | Cấu hình tài nguyên **có đúng chuẩn không**, **thay đổi ra sao** theo thời gian? | Bucket nào chưa mã hoá |
| **VPC Flow Logs** | Traffic mạng nào đi vào / ra (IP, port, accept / reject)? | IP lạ quét port |
| **GuardDuty** | Có **dấu hiệu tấn công** không? (ML trên CloudTrail, Flow Logs, DNS) | EC2 đang đào coin, gọi IP độc hại |
| **Inspector** | Có **lỗ hổng phần mềm (CVE)** không? | Image ECR có thư viện lỗi |
| **IAM Access Analyzer** | Tài nguyên nào **chia sẻ ra ngoài** account / org? Quyền nào không dùng tới? | S3 bucket cho account lạ đọc |
| **Security Hub** | **Gom tất cả findings** về một chỗ + chấm điểm theo chuẩn | Dashboard bảo mật toàn org |
| **Detective** | **Điều tra** nguyên nhân của một finding | Truy vết sau khi GuardDuty báo |
| **Macie** | S3 có **dữ liệu nhạy cảm** không? | File chứa số CCCD |

- **Mối đe doạ phổ biến** (theo guide): web traffic không mã hoá, **lộ access key** (ví dụ commit lên GitHub), S3 public hoặc chưa mã hoá.
- **Cảnh báo bất thường:** finding → EventBridge → SNS / Lambda; CloudTrail → CloudWatch Logs + metric filter (root login, thay đổi IAM policy).

**Tình huống đề hay ra**
> "Biết ngay khi root account đăng nhập." → CloudTrail → CloudWatch Logs metric filter (hoặc EventBridge rule) → SNS.

**Học ở:** A2 (Flow Logs), B5 (drift), B21, B29, B30

---

## Phần 3. Danh sách service trong phạm vi đề (in-scope)

> Guide ghi rõ danh sách này **chưa đầy đủ và có thể thay đổi**. Không phải service nào cũng được hỏi sâu như nhau.

Ký hiệu: ⭐⭐⭐ = trọng tâm, phải làm lab · ⭐⭐ = hiểu rõ, biết khi nào dùng · ⭐ = biết là gì

| Nhóm | Service |
|---|---|
| **Developer Tools** | ⭐⭐⭐ CodePipeline, CodeBuild, CodeDeploy, CodeArtifact · ⭐⭐ CDK, X-Ray, **FIS** · ⭐ CLI, CloudShell, SDKs, CodeGuru, CodeStar |
| **Management & Governance** | ⭐⭐⭐ CloudFormation, CloudWatch (+ Logs), CloudTrail, Config, Systems Manager, Organizations · ⭐⭐ Control Tower, Service Catalog, Auto Scaling, Health, Trusted Advisor, **Resilience Hub** · ⭐ Compute Optimizer, License Manager, Managed Grafana, Managed Prometheus, Proton, OpsWorks |
| **Security** | ⭐⭐⭐ IAM, Identity Center, KMS, Secrets Manager, GuardDuty, Security Hub, Inspector · ⭐⭐ STS, ACM, WAF, Macie, Detective, Network Firewall, Shield, RAM · ⭐ CloudHSM, Cognito, Directory Service |
| **Compute** | ⭐⭐⭐ EC2, EC2 Auto Scaling, Image Builder, Elastic Beanstalk · ⭐ App Runner, Serverless Application Repository |
| **Containers** | ⭐⭐⭐ ECS, ECR, Fargate · ⭐⭐ EKS · ⭐ Copilot, App2Container, EKS Distro, ROSA |
| **Serverless** | ⭐⭐⭐ Lambda, SAM · ⭐⭐ SNS, SQS, Step Functions |
| **Networking** | ⭐⭐ VPC, ELB, Route 53, CloudFront, API Gateway, PrivateLink · ⭐ Transit Gateway, Site-to-Site VPN, Client VPN |
| **Database** | ⭐⭐ RDS, Aurora, DynamoDB · ⭐ Aurora Serverless v2, ElastiCache, MemoryDB, DocumentDB, Redshift, DMS |
| **Storage** | ⭐⭐ S3, EBS, EFS, AWS Backup, Elastic Disaster Recovery · ⭐ S3 Glacier, FSx (các loại), Storage Gateway |
| **Analytics** | ⭐⭐ Kinesis Data Streams, Kinesis Data Firehose, Athena, OpenSearch · ⭐ Quick Sight, EMR |
| **Application Integration** | ⭐⭐⭐ EventBridge · ⭐ AppFlow |

**Vài điểm đáng chú ý trong danh sách**
- **OpsWorks và CodeStar** vẫn nằm trong danh sách dù AWS đã ngừng (EOL). Chỉ cần biết khái niệm: OpsWorks = Chef / Puppet managed.
- **CodeCommit** không có tên trong danh sách in-scope. Đề có thể vẫn nhắc tới nó trong tình huống (đề viết từ trước), nhưng không cần học sâu.
- **EKS** có trong đề (Task 1.4, 3.2, 5.3), nhưng ECS được hỏi nhiều hơn. Mini-lab EKS sau khi thi vẫn có ích.
- **FIS, Resilience Hub, AppConfig, Managed Grafana / Prometheus** là các service mới hơn, đề có thể hỏi ở mức "dùng cái nào cho việc này".

---

## Phần 4. Ngoài phạm vi đề (out-of-scope)

Guide **không có danh sách service bị loại**. Chỉ có danh sách **công việc** nằm ngoài phạm vi kỳ thi:

| Ngoài phạm vi | Nghĩa là |
|---|---|
| Kiến thức mạng nâng cao (thuật toán routing, kỹ thuật failover mạng) | Không hỏi BGP, thiết kế Transit Gateway phức tạp → đó là đề Advanced Networking |
| Đưa khuyến nghị bảo mật chuyên sâu cho developer | Không hỏi secure coding chi tiết → đó là đề Security Specialty |
| Thiết kế, viết query, tối ưu hiệu năng database | Không hỏi index, tuning SQL. Chỉ hỏi DB ở góc độ HA / backup / failover |
| Viết code full-stack | Không bắt viết code. Chỉ cần **đọc hiểu** buildspec, appspec, template, policy JSON |

Guide còn có trang **"Technologies and concepts"** liệt kê các mảng có thể xuất hiện: deploy ứng dụng, tích hợp ứng dụng, pipeline, tự động hoá, best practice cho repo code, **tối ưu chi phí**, yêu cầu deploy, **hybrid deployment** (on-prem + AWS), IAM policy, metric / alarm / log, thiết kế NACL và SG, best practice vận hành, **quy trình rollback**.

---

## Phần 5. Đối chiếu plan với guide: những chỗ cần bổ sung

So với guide, plan hiện tại còn thiếu hoặc mỏng ở mấy điểm sau. Đề xuất lồng vào buổi có sẵn, không thêm buổi:

| Chủ đề trong guide | Task | Lồng vào |
|---|---|---|
| **AWS FIS** (gây lỗi có kiểm soát) + **Resilience Hub** | 3.3 | B33 game day: dùng FIS để kill task / ép failover thay vì làm tay |
| **AppConfig** (feature flag, deploy config dần) | 2.1 | B7: thêm một feature flag cho ShipFast |
| **CDK** | 2.1 | B4: viết lại 1 stack nhỏ bằng CDK để biết cách `cdk synth` ra CloudFormation |
| **Metric streams**, Kinesis Data Streams, OpenSearch | 4.1, 4.2 | B21: đọc lý thuyết + so sánh với subscription filter |
| **EC2 automatic recovery**, **RDS storage auto scaling**, ECS capacity provider | 4.3 | B15 / B20: mỗi thứ một alarm hoặc một dòng cấu hình |
| **Load test** | 1.2 | B11: chạy load test nhỏ (k6 / Locust trong CodeBuild) |
| **Quick Sight** | 4.2 | Chỉ đọc khái niệm |
| **Hybrid** (SSM cho on-prem, CodeDeploy on-prem) | 2.3, 1.4 | B13 / B31: đăng ký một VM local làm *managed node* qua SSM hybrid activation |

---

## Phần 6. Cách dùng tài liệu này

1. **Bây giờ:** đọc lướt Phần 1–2 để biết bản đồ đề thi. Chưa cần hiểu hết, vì lab sẽ giải thích dần.
2. **Cuối mỗi phase:** quay lại đọc các task của domain tương ứng, tự hỏi "mình đã làm được skill này chưa?".
3. **Phase 8 (ôn thi):** dùng bảng ở Phần 3 và các bảng "phân biệt service" làm cheat sheet.
4. **Trước khi đặt lịch thi:** mở lại trang certification, kiểm tra đã có thông báo DOP-C03 hay thay đổi guide chưa.
