# Production-Grade DevOps Architecture

**Standard:** MAANG / Enterprise  
**Stack:** AWS-native + GitHub Actions GitOps  
**Author:** Staff DevOps Engineer  
**Last Updated:** April 2026

---

## Table of Contents

1. [Architecture Overview](#architecture-overview)
2. [Layer 1: GitOps & Developer Workflow](#layer-1-gitops--developer-workflow)
3. [Layer 2: CI/CD Pipeline](#layer-2-cicd-pipeline--github-actions)
4. [Layer 3: Artifact Storage & Infrastructure State](#layer-3-artifact-storage--infrastructure-state)
5. [Layer 4: Edge Networking & Security Perimeter](#layer-4-edge-networking--security-perimeter)
6. [Layer 5: VPC, Compute & Service Mesh](#layer-5-vpc-compute--service-mesh)
7. [Layer 6: Data Tier](#layer-6-data-tier)
8. [Layer 7: Observability](#layer-7-observability--logging-metrics-tracing-alerting)
9. [Cost Optimization Strategy](#cost-optimization-strategy)
10. [Disaster Recovery](#disaster-recovery)

---

## Architecture Overview

This architecture follows the **Defense in Depth** principle — seven discrete layers, each independently hardened, so that a failure or breach at any single layer cannot cascade beyond its boundary.

```
User Request Flow:
──────────────────
Browser → Route53 → CloudFront → WAF/Shield → API Gateway → VPC Link
→ Internal ALB → Target Group → ECS Fargate (Private Subnet)
→ Data Tier (Aurora/Redis/DynamoDB)

Deployment Flow:
────────────────
Developer → GitHub PR → GitHub Actions CI/CD → ECR → ECS Blue/Green

Observability Flow:
───────────────────
All Services → CloudWatch Logs/Metrics → OpenSearch + Grafana + X-Ray
→ CloudWatch Alarms → SNS → PagerDuty/Slack
```

---

## Layer 1: GitOps & Developer Workflow

### Components

| Component | Service | Justification |
|-----------|---------|---------------|
| Source Control | **GitHub** (Multi-repo) | Industry standard. Native integration with GitHub Actions. Each microservice gets its own repo for independent deployment lifecycles. |
| Branch Strategy | **Trunk-Based Development** | Google, Meta, and Netflix all use trunk-based dev. Short-lived feature branches (< 1 day) merge to `main`. Reduces merge hell and increases deployment frequency. |
| Code Review | **CODEOWNERS + Branch Protection** | Enforces 2+ reviewer approvals. `CODEOWNERS` files auto-assign domain experts. No direct pushes to `main`. All status checks must pass before merge. |
| Pre-commit | **Pre-commit hooks** | Runs linters, formatters, and secret scanners locally before code even reaches GitHub. Shifts errors left. |
| Infrastructure Repo | **Dedicated Terraform Repo** | Separation of application code from infrastructure code. Follows GitOps — the Git repository IS the source of truth for what infrastructure exists. |
| Environment Strategy | **Separate AWS Accounts** | AWS Well-Architected best practice. `dev`, `staging`, and `prod` each get their own AWS account under an AWS Organization. Blast radius is contained per environment. Per-environment `.tfvars` files drive configuration. |

### Why Trunk-Based Development Over GitFlow?

GitFlow was designed for packaged software with explicit release cycles (v1.0, v2.0). Modern cloud-native microservices deploy continuously — sometimes 50+ times per day. Trunk-based development eliminates:
- Long-lived branches that diverge and cause painful merges
- Release branches that require cherry-picks
- The "integration hell" phase before releases

### Why OIDC Federation Over Static AWS Keys?

GitHub Actions supports **OpenID Connect (OIDC) federation** with AWS. Instead of storing `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` as GitHub Secrets (which can leak, never expire, and are shared), OIDC:
- Generates **short-lived, temporary credentials** (15 minutes) for each pipeline run
- Uses AWS IAM's `AssumeRoleWithWebIdentity` — no static secrets stored anywhere
- Each environment gets its own IAM role with scoped permissions

---

## Layer 2: CI/CD Pipeline — GitHub Actions

### Pipeline Stages (9 Stages)

| Stage | Name | Trigger | Tools | Purpose |
|-------|------|---------|-------|---------|
| 1 | **Lint** | Every PR | Ruff, ESLint, `terraform fmt`, hadolint | Catches style issues, formatting errors, and Dockerfile anti-patterns before human review |
| 2 | **Test** | Every PR | pytest, jest, coverage | Unit + integration tests. Enforces >80% code coverage. Fails the PR if coverage drops |
| 3 | **Security Scan** | Every PR | Trivy (container CVEs), Snyk (dependency vulnerabilities), tfsec (Terraform misconfigurations) | Shift-left security. Catches known CVEs in base images, vulnerable npm/pip packages, and insecure Terraform patterns (e.g., open security groups) |
| 4 | **Build** | On merge to main | Docker (multi-stage) | Builds production container images. Multi-stage builds minimize image size. Runs as non-root user inside the container |
| 5 | **Push** | On merge to main | AWS ECR | Tags images with Git SHA (not `latest`). Enables ECR image scanning. Optionally signs images with Cosign for supply chain security |
| 6 | **Terraform Plan** | On merge to main | Terraform | Runs `terraform plan` and posts the diff as a PR comment. Includes Infracost for cost estimation so reviewers can see the dollar impact of infrastructure changes |
| 7 | **Deploy Dev** | Auto on merge | Terraform + ECS | Automatically deploys to the `dev` environment. Uses ECS rolling updates. No manual gate |
| 8 | **Deploy Staging** | Manual approval | Terraform + ECS | Requires a senior engineer to approve via GitHub Environment protection rules. Runs smoke tests and k6 load tests after deployment |
| 9 | **Deploy Prod** | Manual approval | CodeDeploy Blue/Green | Requires 2 approvals. Uses AWS CodeDeploy Blue/Green deployment to gradually shift traffic (10% → 50% → 100%). Automatic rollback if CloudWatch alarms fire during the shift |

### Why Blue/Green Over Rolling Updates for Production?

Rolling updates replace containers one-at-a-time. During the rollout, both the old and new versions serve traffic simultaneously. If the new version has a subtle bug (e.g., a database schema mismatch), it's already handling real user requests by the time you detect it.

Blue/Green creates an entirely new set of containers (Green) alongside the existing ones (Blue). Traffic is shifted gradually using weighted target groups. If anything goes wrong, 100% of traffic is instantly routed back to Blue — zero user impact, zero data corruption. The rollback is a DNS/target-group flip, not a new deployment.

### Why Trivy + Snyk + tfsec (Three Security Scanners)?

Each tool covers a different attack surface:
- **Trivy**: Scans your Docker *image layers* for known OS-level CVEs (e.g., a vulnerable `openssl` in your base image)
- **Snyk**: Scans your *application dependencies* (e.g., a vulnerable version of `requests` in `requirements.txt`)
- **tfsec**: Scans your *Terraform code* for security misconfigurations (e.g., an S3 bucket with public access, an unencrypted RDS instance)

No single tool covers all three. Using all three creates a defense-in-depth security pipeline.

---

## Layer 3: Artifact Storage & Infrastructure State

| Component | Service | Justification |
|-----------|---------|---------------|
| Container Registry | **Amazon ECR** | Native ECS integration. Built-in image scanning. Lifecycle policies auto-delete old images (keeps costs down). Private by default — no public image exposure. |
| Terraform State | **S3 + DynamoDB** | S3 stores the state file (versioned + server-side encrypted with KMS). DynamoDB provides state locking — prevents two engineers from running `terraform apply` simultaneously and corrupting the state. |
| Model Artifacts | **S3 Buckets** | ML model weights, training data, and static assets stored in S3 with versioning. Lifecycle policies transition old versions to S3 Glacier for cost savings. |
| Secrets | **AWS Secrets Manager** | Stores database credentials, API keys, and third-party tokens. Supports automatic rotation (e.g., rotate DB password every 30 days without downtime). ECS tasks fetch secrets at runtime via `valueFrom` in the task definition — secrets never baked into images. |
| Encryption Keys | **AWS KMS** | Customer-managed keys (CMK) per service. All data encrypted at rest — S3, RDS, EBS, Secrets Manager, CloudWatch Logs. Key rotation enabled. Audit trail via CloudTrail shows who decrypted what and when. |

### Why Secrets Manager Over SSM Parameter Store?

Both can store secrets. The critical differences:
- Secrets Manager supports **automatic rotation** with Lambda functions — critical for database credentials in production
- Secrets Manager has **cross-account sharing** — necessary when dev/staging/prod are separate AWS accounts
- SSM Parameter Store's free tier is sufficient for non-sensitive config values; Secrets Manager is for actual secrets that need rotation and audit

---

## Layer 4: Edge Networking & Security Perimeter

| Component | Service | Justification |
|-----------|---------|---------------|
| DNS | **Route 53** | Programmatic DNS with health checks. Supports latency-based routing (route users to the nearest region), weighted routing (canary deployments at the DNS level), and automatic failover to a standby region. |
| CDN | **CloudFront** | Global edge cache. Terminates TLS at 450+ edge locations worldwide. Reduces latency for API responses that can be cached. Enforces TLS 1.3 minimum. Geo-restriction blocks traffic from embargoed countries. |
| Firewall | **AWS WAF** | Layer 7 firewall attached to CloudFront and API Gateway. Pre-built managed rule groups cover OWASP Top 10 (SQL injection, XSS, SSRF). Custom rate limiting (e.g., max 1000 requests/minute per IP). IP reputation lists block known botnets. |
| DDoS Protection | **AWS Shield Advanced** | Layer 3/4/7 DDoS mitigation. Automatic detection and inline mitigation. 24/7 access to the AWS DDoS Response Team (DRT). Cost protection — AWS credits you for scaling costs caused by a DDoS attack. |
| TLS Certificates | **ACM** (AWS Certificate Manager) | Free, auto-renewing TLS certificates. Wildcard support (`*.company.com`). No manual certificate management — eliminates the risk of expired certificates causing outages. |
| API Management | **API Gateway HTTP API v2** | Managed API layer with built-in throttling, quotas, and request validation. Native integration with Cognito for JWT-based authorization. Sub-millisecond overhead. |
| Authentication | **Cognito** | Managed user pool with OAuth 2.0 / OIDC. Issues JWT tokens verified by API Gateway — your backend code never handles authentication logic. Supports MFA, social login (Google, GitHub), and SAML federation for enterprise SSO. |

### Why CloudFront in Front of API Gateway?

API Gateway alone can handle HTTPS and throttling. CloudFront adds:
1. **Global edge caching** — API responses with `Cache-Control` headers are served from edge locations, reducing origin load and latency by 10-50x
2. **WAF integration** — WAF can only be attached to CloudFront or ALB, not directly to API Gateway HTTP APIs
3. **Custom domain + TLS** — CloudFront provides a single global endpoint with your custom domain and ACM certificate
4. **Shield Advanced** — DDoS protection is most effective at the edge, before traffic reaches your VPC

### Why Cognito Over a Custom Auth Service?

Building authentication is one of the most dangerous things an engineering team can do. A single bug in token generation, password hashing, or session management can expose all user data. Cognito:
- Is SOC 2, ISO 27001, and HIPAA compliant out of the box
- Handles password hashing (SRP protocol), MFA, account recovery, and token refresh
- Scales to millions of users without infrastructure changes
- Frees your engineering team to focus on business logic, not security plumbing

---

## Layer 5: VPC, Compute & Service Mesh

### Network Architecture

```
VPC (10.0.0.0/16)
├── Public Subnets (10.0.0.0/24, 10.0.1.0/24, 10.0.2.0/24)
│   ├── NAT Gateway (outbound internet for private subnets)
│   ├── Internet Gateway
│   └── VPC Link ENI (API Gateway tunnel entry point)
│
└── Private Subnets (10.0.10.0/24, 10.0.11.0/24, 10.0.12.0/24)
    ├── Internal ALB (no public IP)
    ├── ECS Fargate Tasks (no public IP, no internet ingress)
    ├── RDS Aurora (isolated, no internet access)
    └── VPC Endpoints (S3, ECR, CloudWatch — PrivateLink)
```

| Component | Service | Justification |
|-----------|---------|---------------|
| Compute | **ECS Fargate** | Serverless containers — no EC2 instances to patch. Auto-scaling from 2 to 20 tasks based on CPU/request count. Each task gets its own ENI with a private IP — micro-segmentation at the network level. |
| Load Balancer | **Internal ALB** | `internal = true` — no public IP, invisible to the internet. Only reachable via VPC Link. Supports path-based routing for multiple microservices behind a single ALB. |
| Health Checks | **Target Group** | Pings `/health` every 30 seconds. Only routes traffic to containers that return HTTP 200. Automatically deregisters crashed containers. Controls the Blue/Green traffic shift — if the Green target group fails health checks, CodeDeploy aborts the deployment. |
| Auto Scaling | **Application Auto Scaling** | Target tracking on CPU utilization (target: 60%) and ALB request count per target (target: 500 req/task). Scale-in cooldown prevents flapping. Min capacity of 2 ensures high availability even at zero traffic. |
| Deployment | **CodeDeploy Blue/Green** | Creates a full parallel environment. Shifts traffic 10% → 50% → 100% over 15 minutes. CloudWatch alarm triggers automatic rollback if error rate exceeds 1% during the shift. |
| Private Connectivity | **VPC Endpoints (PrivateLink)** | ECS tasks in private subnets cannot reach the internet. VPC Endpoints create private network paths to AWS services (ECR for image pulls, S3 for model downloads, CloudWatch for log shipping). Traffic never touches the public internet. |
| Network Security | **Security Groups** | Least-privilege firewall rules: ALB only accepts traffic from VPC Link SG. ECS only accepts traffic from ALB SG. RDS only accepts traffic from ECS SG. No `0.0.0.0/0` ingress rules anywhere. |

### Why Private Subnets + VPC Endpoints Over Public Subnets?

In your current MVP, ECS tasks run in public subnets with `assign_public_ip = true`. This works but has a fundamental security weakness: the tasks have public IP addresses, making them theoretically reachable from the internet (only the security group stands between them and an attacker).

In the production architecture:
- ECS tasks run in **private subnets** with no public IP and no route to an internet gateway
- Outbound internet (for pulling external dependencies) goes through a **NAT Gateway** in a public subnet — which allows outbound connections but blocks all inbound
- AWS service access (ECR, S3, CloudWatch) uses **VPC Endpoints** — traffic stays entirely within the AWS backbone network
- The **only** way traffic reaches ECS is through the VPC Link → Internal ALB path

This means even if an attacker compromises a security group rule, there is no network path from the internet to your containers. Defense in depth.

### Why 3 Availability Zones?

AWS ALBs require subnets in at least 2 AZs. Using 3 AZs provides:
- **N+1 redundancy**: If one AZ goes down (rare but happens), 2/3 of your capacity survives
- **Even distribution**: ECS Fargate spreads tasks across AZs automatically
- **Aurora compliance**: Multi-AZ Aurora requires 3 AZs for the 6-copy storage architecture

---

## Layer 6: Data Tier

| Component | Service | Justification |
|-----------|---------|---------------|
| Relational DB | **RDS Aurora PostgreSQL** | 5x throughput of standard PostgreSQL. 6 copies of data across 3 AZs. Automatic failover in < 30 seconds. Read replicas for scaling read-heavy ML prediction logging. Serverless v2 option auto-scales compute based on load. |
| Cache | **ElastiCache Redis** | Sub-millisecond response times. Caches frequent ML predictions, reducing compute costs. Session store for stateless microservices. Cluster mode for horizontal scaling. |
| NoSQL | **DynamoDB** | Single-digit millisecond reads at any scale. On-demand capacity mode — pay per request, no capacity planning. Global Tables for multi-region replication. Ideal for API rate limiting counters, feature flags, and user preferences. |
| Message Queue | **SQS + SNS** | Decouples microservices. SQS provides exactly-once processing with dead-letter queues (DLQ) for failed messages. SNS enables fan-out — one event triggers multiple consumers. Used for async ML batch inference, notifications, and audit logging. |
| Event Bus | **EventBridge** | Central event router for cross-service orchestration. Scheduled rules replace cron jobs (e.g., nightly model retraining). Schema registry validates event payloads. CloudTrail integration logs every event for compliance. |

### Why Aurora Over Standard RDS PostgreSQL?

Aurora's storage engine replicates data 6 ways across 3 AZs and continuously backs up to S3. This means:
- **RPO (Recovery Point Objective):** Near-zero — continuous backup, not point-in-time snapshots
- **RTO (Recovery Time Objective):** < 30 seconds — automatic failover to a read replica
- **Standard RDS failover:** 60-120 seconds with possible data loss since the replica may lag behind

For a production ML API that logs every prediction for audit compliance, Aurora's durability guarantee is non-negotiable.

---

## Layer 7: Observability — Logging, Metrics, Tracing, Alerting

### The Three Pillars + Alerting

| Pillar | Service | What It Captures |
|--------|---------|-----------------|
| **Logging** | CloudWatch Logs → OpenSearch | Container stdout/stderr, API Gateway access logs, VPC Flow Logs, ALB access logs. Streamed to OpenSearch for full-text search, anomaly detection, and dashboard creation. |
| **Metrics** | CloudWatch Metrics → Managed Grafana | CPU utilization, memory usage, request latency (P50/P95/P99), 5XX error rates, target group healthy host count, cache hit ratios. Grafana dashboards provide real-time visualization with SLI/SLO burn-rate alerts. |
| **Tracing** | AWS X-Ray | End-to-end request tracing across API Gateway → ALB → ECS → S3/Aurora. Service map visualizes inter-service dependencies. Latency breakdown shows exactly where time is spent (e.g., 10ms in API GW, 200ms in Python code, 50ms in Aurora query). |
| **Alerting** | CloudWatch Alarms → SNS → PagerDuty/Slack/OpsGenie | Composite alarms combine multiple signals (e.g., "5XX rate > 1% AND healthy host count < 2"). SNS fans out to PagerDuty (pages on-call engineer), Slack (notifies the team channel), and OpsGenie (escalation if not acknowledged in 15 minutes). |

### Key Alarms (Non-Negotiable)

| Alarm | Threshold | Severity | Action |
|-------|-----------|----------|--------|
| ECS CPU > 70% for 5 min | 70% | Warning | Auto-scaling should handle it; alert if it doesn't |
| ALB 5XX Rate > 1% for 3 min | 1% | Critical | Page on-call. Triggers CodeDeploy rollback if during deployment |
| API Gateway P99 Latency > 2s | 2 seconds | Critical | Page on-call. Check X-Ray traces for bottleneck |
| Target Group Healthy Hosts < 2 | 2 | Critical | Page on-call. Potential AZ failure or bad deployment |
| Aurora CPU > 80% | 80% | Warning | Scale read replicas or investigate slow queries |
| DLQ Messages > 0 | 1 message | Warning | Investigate failed async processing |

### Security Monitoring

| Service | Purpose |
|---------|---------|
| **GuardDuty** | ML-based threat detection. Analyzes VPC Flow Logs, CloudTrail, and DNS logs for anomalies (e.g., crypto-mining on ECS, credential exfiltration, unusual API calls from unexpected geolocations). |
| **Security Hub** | Aggregates findings from GuardDuty, Inspector, and Macie into a single dashboard. Runs automated compliance checks against CIS AWS Benchmarks and AWS Foundational Security Best Practices. |
| **CloudTrail** | Logs every AWS API call made by every IAM entity. Essential for incident response ("Who deleted the production database at 3 AM?") and compliance audits (SOC 2, HIPAA). Multi-region trail stored in a separate, locked-down S3 bucket with Object Lock (immutable). |

### Why OpenSearch Instead of Just CloudWatch Logs Insights?

CloudWatch Logs Insights is excellent for ad-hoc queries but has limitations:
- No persistent dashboards with auto-refresh
- Limited to simple query patterns — no complex aggregations over time
- No anomaly detection on log patterns
- 15-minute minimum granularity for metric filters

OpenSearch provides:
- **Real-time log dashboards** that auto-refresh every 5 seconds
- **Full-text search** across millions of log lines in seconds
- **Anomaly detection** — ML-based alerting when log patterns deviate from baseline
- **Correlation** — join logs from multiple services to trace a single request

### Why Managed Grafana Over CloudWatch Dashboards?

CloudWatch Dashboards are functional but limited:
- Only display CloudWatch metrics (no OpenSearch data, no custom Prometheus metrics)
- Limited visualization types (no heatmaps, no topology maps)
- No SLO burn-rate tracking
- No team-based RBAC for dashboard access

Managed Grafana provides:
- **Multi-datasource**: Unified dashboards pulling from CloudWatch, OpenSearch, X-Ray, and Prometheus simultaneously
- **SLI/SLO tracking**: Built-in burn-rate calculation and error budget tracking
- **Rich visualizations**: Heatmaps, histograms, topology maps, and custom panels
- **Alerting**: Grafana can trigger its own alerts independent of CloudWatch, with flexible notification channels

---

## Cost Optimization Strategy

| Strategy | Service | Estimated Savings |
|----------|---------|-------------------|
| Fargate Spot | ECS dev/staging environments | 70% on compute |
| S3 Intelligent Tiering | Model artifacts | 30-50% on storage |
| Reserved Instances | Aurora production | 40-60% on database |
| Savings Plans | Fargate production | 20-50% on compute |
| Lifecycle Policies | ECR images, CloudWatch Logs | Prevents unbounded growth |
| NAT Gateway sharing | Single NAT GW per AZ | Avoids per-service NAT costs |

---

## Disaster Recovery

| Tier | RPO | RTO | Strategy |
|------|-----|-----|----------|
| **Tier 1: Multi-AZ** (Default) | Near-zero | < 1 min | ECS tasks spread across 3 AZs. Aurora auto-failover. ALB health checks. |
| **Tier 2: Cross-Region** (If required) | < 1 hour | < 30 min | Aurora Global Database. S3 Cross-Region Replication. Route 53 failover routing. ECR replication. |
| **Tier 3: Full DR** (Regulated industries) | < 15 min | < 15 min | Active-Active multi-region. DynamoDB Global Tables. CloudFront origin failover. |

---

## Summary

This architecture provides:

- **Zero-trust security** at every layer (WAF → API Gateway Auth → VPC isolation → Security Groups → Encryption at rest)
- **Zero-downtime deployments** via Blue/Green with automatic rollback
- **Sub-100ms latency** via CloudFront edge caching + ElastiCache + Aurora
- **Auto-scaling from 2 to 20 containers** based on real-time metrics
- **Complete audit trail** via CloudTrail + VPC Flow Logs + API Gateway access logs
- **SLO-driven alerting** with PagerDuty escalation for P99 latency and error rates
- **GitOps-driven infrastructure** where every change is a reviewed, approved, audited pull request
