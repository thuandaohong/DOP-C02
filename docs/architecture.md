# Kiến trúc ShipFast — môi trường dev (Phase 0a: A1–A6)

> Sơ đồ vẽ bằng Mermaid: GitHub hiển thị trực tiếp; trong VS Code cần extension "Markdown Preview Mermaid Support".
> Account `shipfast-dev` · Region `us-east-1` · 2 AZ (`us-east-1a`, `us-east-1b`).

---

## 1. Hạ tầng lúc chạy (runtime)

```mermaid
flowchart TB
    user(["Người dùng / curl"])
    inet(("Internet"))

    subgraph vpc["VPC 10.0.0.0/16 — shipfast-dev"]
        igw["Internet Gateway<br/>(gắn vào VPC, không thuộc AZ)"]

        subgraph pub["Public subnets — rt-public: 0.0.0.0/0 → IGW"]
            direction LR
            alb["ALB shipfast-dev-alb<br/>alb-sg: vào 80/443 · ra 8000<br/>listener :80<br/>• rule 10: X-Target-Color=blue → TG blue<br/>• rule 20: X-Target-Color=green → TG green<br/>• default: forward có trọng số blue/green"]
            nat["NAT Gateway + EIP<br/>(chỉ ở us-east-1a — lab)"]
        end

        subgraph app["App subnets (private) — rt-app-*: 0.0.0.0/0 → NAT"]
            direction LR
            tgb["TG blue<br/>health /health"]
            tgg["TG green<br/>health /health"]
            asgb["ASG shipfast-dev-blue<br/>EC2 t4g.micro × 2 (2 AZ)<br/>Docker: shipfast:SHA<br/>+ CloudWatch Agent"]
            asgg["ASG shipfast-dev-green<br/>0 máy khi không deploy"]
        end

        subgraph db["DB subnets (isolated) — rt-db: không có route ra internet"]
            rds[("RDS Postgres 16<br/>db.t4g.micro · mã hoá<br/>backup 7 ngày · deletion protection")]
        end

        s3ep["S3 Gateway Endpoint<br/>(route trong rt-app, rt-db)"]
        flow["VPC Flow Logs"]
    end

    subgraph aws["Dịch vụ AWS (ngoài VPC)"]
        direction LR
        ecr["ECR shipfast<br/>immutable tag"]
        ssm["SSM Parameter Store<br/>/shipfast/dev/active_color<br/>/shipfast/dev/COLOR/image_tag<br/>AmazonCloudWatch-shipfast-dev"]
        sm["Secrets Manager<br/>mật khẩu RDS (RDS tự quản)"]
        cw["CloudWatch<br/>Logs /shipfast/dev/app<br/>Metrics · Alarms · Dashboard"]
        s3log["S3 ALB access logs<br/>(SSE-S3)"]
        waf["WAF web ACL<br/>(tuỳ chọn: enable_waf)"]
    end

    user --> inet --> igw --> alb
    waf -. "gắn vào ALB" .-> alb
    alb --> tgb --> asgb
    alb --> tgg --> asgg
    asgb -- ":5432 (app-sg → db-sg)" --> rds
    asgg -- ":5432" --> rds
    asgb -- "ra internet" --> nat --> igw
    asgb -. "kéo layer image" .-> s3ep
    asgb -. "qua NAT" .-> ecr
    asgb -. "qua NAT" .-> ssm
    asgb -. "qua NAT" .-> sm
    asgb -. "log + metric (awslogs, agent)" .-> cw
    alb -. "access log" .-> s3log
    vpc -.-> flow -.-> cw
```

**Đọc sơ đồ:**
- Chỉ **ALB** và **NAT** nằm ở public subnet. EC2 không có IP public, chỉ **đi ra** qua NAT. RDS không ra được internet.
- Chuỗi SG: `alb-sg` → `app-sg` (chỉ nhận 8000 từ alb-sg) → `db-sg` (chỉ nhận 5432 từ app-sg).
- Vào máy bằng **SSM Session Manager**, không có cổng 22.
- Lúc thường: blue 100% / green 0%. Lúc deploy (A5): green được dựng lên, trọng số chuyển 10 → 50 → 100%.

---

## 2. Đường đi của credential và artifact: CI/CD (A4, A5)

```mermaid
flowchart LR
    dev(["Bạn<br/>git push"])

    subgraph gh["GitHub — thuandaohong/DOP-C02"]
        pr["Pull request"]
        main["Nhánh main<br/>(ruleset: bắt buộc PR)"]
        ci["ci.yml<br/>ruff · pytest · build arm64 · Trivy"]
        tfw["terraform.yml<br/>fmt · validate · tflint · checkov"]
        dep["deploy-bluegreen.yml<br/>rollback.yml · destroy.yml"]
        env{{"environment dev<br/>⏸ required reviewer"}}
    end

    subgraph iam["AWS IAM — OIDC provider token.actions.githubusercontent.com"]
        rplan["gha-shipfast-dev-plan<br/>sub = …:pull_request<br/>ReadOnly + khoá state"]
        rpush["gha-shipfast-ecr-push<br/>sub = …:ref:refs/heads/main<br/>chỉ push repo shipfast"]
        rapply["gha-shipfast-dev-apply<br/>sub = …:environment:dev<br/>Admin (lab)"]
    end

    subgraph tgt["Đích trong account shipfast-dev"]
        state[("S3 state<br/>+ lockfile")]
        ecr["ECR shipfast:SHA7"]
        infra["Hạ tầng envs/dev<br/>(sơ đồ 1)"]
    end

    dev --> pr --> ci
    pr --> tfw -- "plan" --> rplan --> state
    rplan -. "comment plan vào PR" .-> pr
    pr -- "merge" --> main
    main --> ci -- "push image" --> rpush --> ecr
    main --> tfw --> env
    ci -- "xong (workflow_run)" --> dep --> env
    env -- "apply / deploy / rollback / destroy" --> rapply --> infra
    rapply --> state
```

**Đọc sơ đồ:**
- Không có access key nào trên GitHub. Mỗi **ngữ cảnh** của job (claim `sub`) assume đúng **một role**, với quyền tối thiểu cho việc đó.
- Mọi thay đổi hạ tầng và mọi lần deploy đều phải qua **cổng duyệt** (environment `dev`).
- Artifact bất biến: image build **một lần**, tag = git SHA, rồi deploy đúng image đó.

---

## 3. Cảnh báo và giám sát (A5, A6)

```mermaid
flowchart LR
    subgraph appal["Alarm ứng dụng (không gửi riêng)"]
        lat["latency p90 > 1s<br/>(3/5 phút)"]
        elb5["ALB 5xx"]
        apperr["app errors<br/>(metric filter trên log)"]
        b5["blue 5xx"]
        g5["green 5xx"]
    end

    subgraph infal["Alarm hạ tầng (gửi thẳng)"]
        cpu["RDS CPU > 80%"]
        disk["RDS free storage < 2 GiB"]
        mem["RAM blue / green > 85%<br/>(CloudWatch Agent)"]
    end

    comp{{"Composite alarm<br/>shipfast-dev-user-facing<br/>(OR)"}}
    evb["EventBridge rule<br/>ASG launch/terminate thất bại"]
    bud["Budget $20/tháng<br/>80% actual · 100% forecast"]
    sns["SNS shipfast-alerts<br/>(bootstrap)"]
    mail(["Email"])
    script["scripts/bluegreen.sh<br/>(đọc alarm 5xx/unhealthy từng màu<br/>→ tự rollback)"]
    dash["Dashboard shipfast-dev<br/>traffic theo màu · 5xx · latency · RAM · RDS"]

    lat & elb5 & apperr & b5 & g5 --> comp --> sns
    cpu & disk & mem --> sns
    evb --> sns
    bud --> sns
    sns --> mail
    b5 & g5 -. "trong lúc deploy" .-> script
```

**Đọc sơ đồ:**
- Một sự cố người dùng thường làm **nhiều alarm kêu cùng lúc**. Composite gộp lại thành **1 email**.
- Alarm 5xx và unhealthy của từng màu vừa là tín hiệu để **script deploy tự rollback**, vừa báo cho bạn qua composite.
- SNS và budget nằm ở `bootstrap`: không bị destroy mỗi tối, email chỉ phải xác nhận một lần.

---

## 4. Tổ chức account và stack Terraform (B2, A1)

```mermaid
flowchart TB
    subgraph org["AWS Organization"]
        mgmt["Management account<br/>billing · Organizations · Identity Center<br/>(SCP không áp lên account này)"]
        subgraph wl["OU Workloads"]
            subgraph oudev["OU Dev"]
                devacc["shipfast-dev"]
            end
            subgraph ouprod["OU Prod"]
                prodacc["shipfast-prod<br/>(dùng từ Phase 2)"]
            end
        end
    end

    sso(["Bạn — IAM Identity Center<br/>(AdministratorAccess 4h · ReadOnly 8h)"])
    sso -- "AWSReservedSSO_* role" --> devacc
    sso --> prodacc

    subgraph stacks["Trong shipfast-dev: 2 stack Terraform tách theo vòng đời"]
        boot["bootstrap — SỐNG LÂU (không destroy)<br/>state bucket · OIDC + 3 role GitHub<br/>ECR · SNS + email · budget"]
        envdev["envs/dev — TẠO/XOÁ MỖI BUỔI<br/>VPC · NAT · ALB · ASG ×2 · RDS<br/>IAM EC2 · alarm · dashboard · WAF"]
        st[("S3 shipfast-tfstate-021785095374<br/>bootstrap/terraform.tfstate<br/>envs/dev/terraform.tfstate")]
    end

    devacc --- stacks
    boot --> st
    envdev --> st
    envdev -. "đọc bằng data source:<br/>ECR repo, SNS topic" .-> boot
```

**Đọc sơ đồ:**
- Account là **ranh giới cách ly mạnh nhất**: thao tác ở dev không đụng được prod.
- `bootstrap` chứa những thứ mà `envs/dev` cần nhưng không được mất khi destroy. `envs/dev` tìm chúng **theo tên** bằng data source.
- Mỗi stack có **một key state riêng** trong cùng một bucket. State được khoá bằng `use_lockfile`.
