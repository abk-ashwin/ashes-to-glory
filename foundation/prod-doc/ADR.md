# Architectural Decision Records (ADR)

> ADRs capture the key design decisions made for this architecture, the context behind them, and the alternatives that were considered but rejected.

---

## ADR-001: ECS Fargate Over EKS for Container Orchestration

**Status:** Accepted  
**Date:** April 2026  
**Decision Makers:** Staff DevOps Engineer

### Context

We need a container orchestration platform to run containerized microservices in production. The two primary AWS options are:

1. **Amazon ECS with Fargate** — AWS-native, serverless container runtime
2. **Amazon EKS** — Managed Kubernetes

### Decision

**ECS Fargate.**

### Rationale

| Factor | ECS Fargate | EKS |
|--------|------------|-----|
| Operational overhead | Zero. No nodes to manage, patch, or scale. | High. Must manage node groups, upgrade Kubernetes versions quarterly, handle etcd backups, configure RBAC, install and maintain ingress controllers, service meshes, and dozens of add-ons. |
| Learning curve | Low. Task definitions are simple JSON. | Very high. Kubernetes has 50+ resource types, CRDs, Helm charts, operators, and a steep debugging curve. |
| Cost for < 20 services | Lower. Pay only for running tasks. | Higher. EKS control plane costs $0.10/hr ($73/month) regardless of workload size, plus node costs. |
| IAM integration | Native. Task Role and Execution Role built in. | Requires IRSA (IAM Roles for Service Accounts) — an additional abstraction layer. |
| Deployment | CodeDeploy Blue/Green is native. | Requires Argo Rollouts or Flagger — additional tooling to install and maintain. |
| Scaling | Built-in Application Auto Scaling. | Requires Cluster Autoscaler + HPA + Karpenter — three separate scaling mechanisms. |

### When to Reconsider

Migrate to EKS when:
- The organization has > 50 microservices and needs namespace-level multi-tenancy
- Teams need service mesh capabilities (Istio, Linkerd) for advanced traffic management
- The organization has a dedicated Platform Engineering team to maintain the Kubernetes platform
- Workloads need GPU scheduling or custom resource types (CRDs)

### Alternatives Rejected

- **EKS**: Too much operational overhead for < 20 services. The value of Kubernetes portability is theoretical — in practice, teams rarely migrate between cloud providers.
- **AWS App Runner**: Too limited. No VPC Link support, no Blue/Green deployments, limited IAM integration.
- **Lambda**: Not suitable for ML inference workloads that require persistent model loading in memory and have execution times exceeding 15 minutes for batch processing.

---

## ADR-002: GitHub Actions Over Jenkins / GitLab CI for CI/CD

**Status:** Accepted  
**Date:** April 2026

### Context

We need a CI/CD platform that integrates with our GitHub source control and supports multi-environment deployments to AWS.

### Decision

**GitHub Actions.**

### Rationale

| Factor | GitHub Actions | Jenkins | GitLab CI |
|--------|---------------|---------|-----------|
| Infrastructure | Fully managed runners. Zero maintenance. | Self-hosted. Must manage Jenkins server, agents, plugins, upgrades, and security patches. | Requires either GitLab.com or self-hosted GitLab instance. |
| Source control integration | Native — same platform as source code. PR status checks, environment protection rules, and OIDC federation are first-class features. | Requires webhooks, plugins, and manual configuration. | Requires migrating source code to GitLab or using mirroring (adds complexity). |
| OIDC with AWS | Built-in. Configure once in AWS IAM. | Requires custom plugin and manual trust policy setup. | Supported but requires separate GitLab-to-AWS trust configuration. |
| Marketplace | 20,000+ reusable actions for common tasks (Trivy scan, ECR push, ECS deploy). | Plugin ecosystem exists but many plugins are unmaintained and have security vulnerabilities. | Limited template libraries compared to GitHub. |
| Cost | Free for public repos. 2,000 min/month free for private repos. | "Free" software but the EC2 instances, maintenance time, and security patching have real costs. | Free tier available but limited. Premium required for enterprise features. |

### Alternatives Rejected

- **Jenkins**: Unacceptable operational burden. Jenkins is a full-time job — plugin compatibility issues, Groovy pipeline debugging, agent provisioning, and constant security patches. The industry is moving away from self-hosted CI.
- **GitLab CI**: Strong platform but requires either source code migration or repository mirroring. The organization is already standardized on GitHub.
- **AWS CodePipeline + CodeBuild**: Vendor lock-in to AWS. Slower iteration on pipeline changes. No marketplace of reusable actions. YAML-based GitHub Actions workflows are more readable and maintainable than CodePipeline's JSON/CloudFormation definitions.

---

## ADR-003: Blue/Green Deployments Over Rolling Updates for Production

**Status:** Accepted  
**Date:** April 2026

### Context

We need a deployment strategy for production that minimizes user impact during releases and supports instant rollback.

### Decision

**AWS CodeDeploy Blue/Green for production. ECS Rolling Updates for dev and staging.**

### Rationale

**Rolling updates** replace containers one at a time. During the rollout window (which can last several minutes), both old and new code versions serve traffic simultaneously. This creates:
- **Compatibility risk**: If the new version changes an API response format, some users get the old format and others get the new format during the rollout
- **Database migration risk**: If the new code requires a database schema change, the old containers may crash when they encounter new columns/tables
- **Slow rollback**: Rolling back requires deploying the previous version as a new rolling update — another several-minute process

**Blue/Green deployments** solve all three:
1. A completely new set of containers (Green) is provisioned alongside the existing ones (Blue)
2. Both sets are running simultaneously, but only Blue receives traffic
3. Traffic shifts gradually: 10% → 50% → 100% over a configurable period (default: 15 minutes)
4. CloudWatch alarms monitor the Green tasks during the shift. If error rate > 1% or latency > 2s, traffic is instantly shifted back to Blue (< 30 seconds)
5. Rollback is a target group flip, not a new deployment

### Trade-offs Accepted

- Blue/Green requires 2x compute capacity during the deployment window (both Blue and Green running). This increases cost by a small amount (~$0.50/deployment for Fargate).
- Blue/Green adds CodeDeploy as an additional AWS service to configure and monitor.

For production workloads serving real users, these trade-offs are trivially acceptable compared to the risk of a bad rolling update.

---

## ADR-004: Private Subnets + VPC Endpoints Over Public Subnets for Compute

**Status:** Accepted  
**Date:** April 2026

### Context

ECS Fargate tasks need network access to:
1. Pull container images from ECR
2. Download model artifacts from S3
3. Ship logs to CloudWatch Logs
4. Fetch secrets from Secrets Manager

The simplest approach is to place tasks in public subnets with `assign_public_ip = true`. This grants internet access for all of the above.

### Decision

**Private subnets + VPC Endpoints (PrivateLink).**

### Rationale

This design eliminates the entire class of "publicly-addressable compute" attacks:

| Threat | Public Subnet | Private Subnet + VPC Endpoints |
|--------|--------------|-------------------------------|
| Direct internet attack on container IP | Possible (only security group protects) | Impossible (no public IP, no internet route) |
| Data exfiltration via internet | Container can reach any internet host | Container can only reach VPC Endpoints — no internet path exists |
| Accidental security group misconfiguration | Opens container to the internet | Opens container to the VPC only (still isolated) |

**VPC Endpoints** create private network paths from your subnets directly to AWS services:

| Endpoint Type | Services | Traffic Path |
|--------------|----------|-------------|
| Gateway Endpoint (free) | S3, DynamoDB | Route table entry — no ENI, no cost |
| Interface Endpoint ($0.01/hr) | ECR, CloudWatch Logs, Secrets Manager, KMS | ENI in your subnet — traffic stays on AWS backbone |

**NAT Gateway** is placed in the public subnet for any outbound internet access that tasks genuinely need (e.g., calling a third-party API). It allows outbound connections but blocks all inbound — one-way street only.

### Cost Impact

| Component | Monthly Cost (us-east-1) |
|-----------|------------------------|
| NAT Gateway (per AZ) | ~$32/month + $0.045/GB processed |
| VPC Endpoint (interface, per AZ) | ~$7.30/month per endpoint |
| 4 Interface Endpoints × 3 AZs | ~$87.60/month |

Total additional cost: ~$150/month. For a production workload, this is negligible compared to the security posture improvement.

### Alternatives Rejected

- **Public subnets with security groups only**: Insufficient defense in depth. A single misconfigured security group rule exposes compute to the internet.
- **AWS PrivateLink only (no NAT)**: Would work if tasks never need to reach the public internet. In practice, some third-party APIs (e.g., payment processors, external ML model APIs) require outbound internet access.

---

## ADR-005: OpenSearch + Grafana Over CloudWatch-Only Observability

**Status:** Accepted  
**Date:** April 2026

### Context

We need logging, metrics, and dashboards to monitor production health, debug incidents, and track SLOs.

### Decision

**Three-tier observability: CloudWatch (collection) → OpenSearch (log analytics) → Managed Grafana (visualization).**

### Rationale

CloudWatch is the collection layer — every AWS service natively ships logs and metrics to CloudWatch. However, CloudWatch alone is insufficient for production operations:

| Capability | CloudWatch Only | CloudWatch + OpenSearch + Grafana |
|------------|----------------|----------------------------------|
| Log search | Insights queries (limited syntax, 15-min granularity) | Full-text search, regex, aggregations, sub-second granularity |
| Log dashboards | Basic widgets, no auto-refresh | Real-time dashboards, auto-refresh every 5s |
| Anomaly detection | CloudWatch Anomaly Detection (limited to metrics) | OpenSearch ML-based anomaly detection on log patterns |
| Multi-source dashboards | CloudWatch metrics only | CloudWatch + OpenSearch + X-Ray + custom Prometheus in one dashboard |
| SLO tracking | Manual calculation | Built-in Grafana SLO plugin with error budget burn-rate alerts |
| Team RBAC | AWS IAM (coarse-grained) | Grafana org/team roles (fine-grained, editor vs viewer) |

### Cost Consideration

OpenSearch and Managed Grafana add cost (~$200-400/month for a small cluster). This is justified because:
- A single production incident that takes 30 extra minutes to debug due to poor tooling costs more in engineering time than a year of OpenSearch hosting
- SLO tracking prevents over-engineering (spending resources on 99.999% uptime when 99.9% is the actual business requirement)

---

## ADR-006: OIDC Federation Over Static IAM Access Keys for CI/CD Authentication

**Status:** Accepted  
**Date:** April 2026

### Context

GitHub Actions workflows need AWS credentials to deploy infrastructure and push container images. The traditional approach is to store `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` as GitHub Secrets.

### Decision

**GitHub OIDC federation with AWS IAM `AssumeRoleWithWebIdentity`.**

### Rationale

| Factor | Static IAM Keys | OIDC Federation |
|--------|----------------|-----------------|
| Credential lifetime | Permanent until manually rotated | 15 minutes per workflow run |
| Rotation | Manual. Teams often forget. | Automatic. New credentials every run. |
| Blast radius of leak | Full access until key is revoked | Credentials expire in 15 minutes |
| Auditability | CloudTrail shows "terraform-ci-user made this call" | CloudTrail shows "GitHub repo X, branch Y, workflow Z made this call" |
| Per-environment scoping | Requires separate IAM users per environment | IAM trust policy conditions: `sub: repo:org/repo:ref:refs/heads/main` limits which branches can assume which roles |

### Implementation

1. Create an IAM OIDC Identity Provider for `token.actions.githubusercontent.com`
2. Create IAM Roles per environment (dev, staging, prod) with trust policies scoped to specific repos and branches
3. GitHub Actions workflow uses `aws-actions/configure-aws-credentials@v4` with `role-to-assume`

No secrets stored anywhere. No keys to rotate. No risk of leaked credentials.

---

## ADR-007: Trunk-Based Development Over GitFlow

**Status:** Accepted  
**Date:** April 2026

### Context

The team needs a branching strategy for microservice development.

### Decision

**Trunk-Based Development** with short-lived feature branches (< 24 hours).

### Rationale

GitFlow was designed for software with versioned releases (v1.0, v2.0). Cloud-native microservices deploy continuously. GitFlow introduces:
- Long-lived `develop` and `release` branches that diverge from `main` and require painful merges
- Cherry-pick workflows for hotfixes that are error-prone
- A cognitive overhead of 5 branch types (main, develop, feature, release, hotfix)

Trunk-Based Development:
- One branch matters: `main`
- Feature branches are short-lived (< 24 hours) and small (< 400 lines of diff)
- Merge to main = deploy to dev (automatically)
- Promote to staging/prod via manual approval gates

Google, Meta, Netflix, and Spotify all use variants of trunk-based development. The industry consensus is clear: smaller, more frequent merges reduce risk and increase delivery velocity.

### Trade-off

Trunk-based development requires feature flags for incomplete features that are merged to `main` but not yet ready for users. This adds a small amount of complexity but is outweighed by the elimination of merge conflicts and long-lived branches.

---

## ADR-008: Multi-Account AWS Strategy Over Single Account

**Status:** Accepted  
**Date:** April 2026

### Context

We need to manage dev, staging, and production environments.

### Decision

**Separate AWS accounts per environment** under an AWS Organization.

### Rationale

| Factor | Single Account | Multi-Account |
|--------|---------------|---------------|
| Blast radius | A misconfigured IAM policy or Terraform `destroy` in dev can affect production | Environments are physically isolated. A dev mistake cannot touch prod. |
| Cost attribution | Requires extensive tagging to separate dev vs prod costs | Each account has its own billing — cost attribution is automatic and exact. |
| IAM boundary | Complex IAM policies needed to prevent dev roles from accessing prod resources | Account boundary IS the permission boundary. No IAM policy in the dev account can reference a prod resource. |
| Service limits | Shared across all environments. A load test in staging can exhaust limits that production needs. | Per-account service limits. Staging load tests cannot impact production. |
| Compliance | Auditors must verify that dev IAM roles truly cannot access prod data | Account isolation satisfies compliance requirements by default. |

### Implementation

- **AWS Organizations** manages all accounts centrally
- **AWS SSO (IAM Identity Center)** provides single sign-on across accounts
- **Service Control Policies (SCPs)** enforce organization-wide guardrails (e.g., "no resources outside us-east-1", "no public S3 buckets")
- Terraform uses `provider` aliases with different `assume_role` configurations per environment

---

*End of ADR document. New ADRs should be appended with the next sequential number.*
