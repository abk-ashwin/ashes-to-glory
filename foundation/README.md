# Production-Grade ML Model API on AWS

A decoupled, containerized Machine Learning API deployed on AWS using Infrastructure as Code (Terraform).

The application loads model artifacts from S3 at startup and serves predictions via a FastAPI endpoint. The entire stack is provisioned via Terraform modules following AWS best practices.

---

## Architecture

```
Client Request
      │
      ▼
┌─────────────────────┐
│   API Gateway        │  ← Public HTTPS endpoint (sole entry point)
│   (HTTP API)         │
└────────┬────────────┘
         │ VPC Link (private)
         ▼
┌─────────────────────┐
│   Internal ALB       │  ← Not publicly accessible
│   (Application LB)   │
└────────┬────────────┘
         │
         ▼
┌─────────────────────┐
│   ECS Fargate        │  ← Serverless containers
│   (ml-api-task)      │──── Pulls image from ECR
│                      │──── Reads model from S3
└─────────────────────┘
```

### Why Internal ALB + VPC Link?

This project uses the **AWS-recommended production pattern**:

| Aspect | Internet-Facing ALB | Internal ALB + VPC Link ✅ |
|--------|---------------------|---------------------------|
| **Public Exposure** | ALB DNS is public — clients can bypass API Gateway | Only API Gateway is public |
| **Network Path** | API GW → Internet → ALB | API GW → VPC Link → ALB (stays in AWS) |
| **Latency** | Extra internet hop | Lower latency (private network) |
| **Security** | Must restrict ALB SG manually | ALB is inherently private |
| **Best Practice** | Dev/testing | Production workloads |

**Traffic flow:** `Client → API Gateway → VPC Link → Internal ALB → ECS Fargate → S3`

---

## Tech Stack

| Component | Service |
|-----------|---------|
| Application | FastAPI + Uvicorn (Python 3.10) |
| Model Storage | Amazon S3 (encrypted, versioned) |
| Container Registry | Amazon ECR |
| Compute | Amazon ECS (Fargate) |
| Load Balancing | Internal ALB |
| API Management | Amazon API Gateway (HTTP API) |
| Networking | Amazon VPC (2 public subnets, 2 AZs) |
| Security | AWS IAM (least-privilege scoped policies) |
| IaC | Terraform (modular) |

---

## Project Structure

```
foundation/
├── app/
│   ├── main.py                    # FastAPI application
│   ├── requirements.txt           # Python dependencies
│   └── Dockerfile                 # Container definition
├── model-artifacts/
│   └── message.txt                # Mock model artifact (uploaded to S3)
├── terraform/
│   ├── providers.tf               # AWS provider config
│   ├── variables.tf               # Input variables
│   ├── terraform.tfvars           # Your variable values
│   ├── main.tf                    # Root module (orchestrates all modules)
│   ├── outputs.tf                 # Stack outputs
│   ├── backend.tf                 # Remote state (commented out)
│   └── modules/
│       ├── s3/                    # S3 bucket + model upload
│       ├── iam/                   # ECS task & execution roles
│       ├── ecr/                   # ECR repository
│       ├── vpc/                   # VPC, subnets, IGW
│       ├── alb/                   # Internal ALB + target group
│       ├── ecs/                   # ECS cluster, task, service
│       └── api_gateway/           # HTTP API + VPC Link
├── scripts/
│   ├── build_and_push.sh          # Docker build & push to ECR
│   └── deploy.sh                  # Full deployment pipeline
├── .gitignore
├── README.md
└── MANUAL_DEPLOYMENT.md           # Step-by-step manual deployment guide
```

---

## Prerequisites

- **AWS Account** with sufficient IAM permissions
- **AWS CLI** installed and configured (`aws configure`)
- **Docker Desktop** installed and running
- **Terraform** >= 1.5.0 installed
- **Python 3.10+** (for local testing)

## Deployment Guides

This project provides **two deployment paths**:

| Guide | Method | Best For |
|-------|--------|----------|
| **[Manual Deployment Guide](MANUAL_DEPLOYMENT.md)** | AWS Console + CLI | Learning, understanding each service |
| **Terraform (below)** | Infrastructure as Code | Automation, reproducibility, production |

---

## Terraform Deployment

### Step 1: Configure Variables

Edit `terraform/terraform.tfvars` and replace the placeholder:

```hcl
aws_account_id = "123456789012"   # ← Your 12-digit AWS Account ID
```

### Step 2: Deploy Infrastructure

```bash
cd terraform

# Initialize Terraform
terraform init

# Preview changes
terraform plan

# Apply infrastructure
terraform apply
```

This creates: S3 bucket, IAM roles, ECR repo, VPC, ALB, ECS cluster, and API Gateway.

### Step 3: Build & Push Docker Image

```bash
# Make the script executable
chmod +x scripts/build_and_push.sh

# Build and push (default tag: 0.0.1)
./scripts/build_and_push.sh

# Or specify a custom tag
./scripts/build_and_push.sh 0.0.2
```

### Step 4: Force ECS Redeployment

After pushing a new image, force ECS to pull the latest:

```bash
aws ecs update-service \
  --cluster ml-serving-cluster \
  --service ml-api-service \
  --force-new-deployment \
  --region us-east-1
```

### Step 5: Test the API

```bash
# Get the API Gateway URL from Terraform output
terraform -chdir=terraform output api_gateway_invoke_url

# Test the endpoint
curl https://<API_ID>.execute-api.us-east-1.amazonaws.com/predict
```

Expected response:
```json
{"status": "success", "prediction": "{\"prediction\": \"Hello from the production cloud!\"}"}
```

### One-Command Deploy

Use the deploy script for a full end-to-end deployment:

```bash
chmod +x scripts/deploy.sh
./scripts/deploy.sh 0.0.1
```

---

## Security Design

### Least-Privilege IAM

| Role | Permissions | Scope |
|------|-------------|-------|
| `EcsS3ReadRole` (Task Role) | `s3:GetObject`, `s3:ListBucket` | Only the specific model bucket |
| `ECS Execution Role` | ECR pull, CloudWatch logs | AWS managed policy |

### Network Security

| Security Group | Inbound Rule | Source |
|---------------|-------------|--------|
| `alb-internal-sg` | HTTP :80 | VPC CIDR (10.0.0.0/16) |
| `ecs-container-sg` | HTTP :80 | ALB security group only |
| `vpc-link-sg` | — | Outbound HTTP :80 to VPC |

### S3 Hardening

- ✅ Block All Public Access
- ✅ Server-Side Encryption (AES256)
- ✅ Versioning enabled
- ✅ Scoped IAM policies (not `S3ReadOnlyAccess`)

---

## Terraform Outputs

After `terraform apply`, you'll see:

| Output | Description |
|--------|-------------|
| `api_gateway_invoke_url` | Your public API endpoint |
| `alb_dns_name` | Internal ALB DNS (not publicly accessible) |
| `ecr_repository_url` | ECR URI for Docker push |
| `s3_bucket_name` | S3 bucket name |
| `ecs_cluster_name` | ECS cluster name |
| `ecs_service_name` | ECS service name |

---

## Cleanup

To destroy all resources and stop incurring charges:

```bash
cd terraform
terraform destroy
```

---

## Troubleshooting

| Issue | Cause | Solution |
|-------|-------|----------|
| S3 404 Not Found | File key mismatch (Windows may append `.txt.txt`) | Verify exact S3 key in AWS Console |
| ECR 403 Forbidden | IAM user lacks ECR push permissions | Add ECR inline policy to IAM user |
| ECS CREATE_FAILED | Missing `AWSServiceRoleForECS` | Run `aws iam create-service-linked-role --aws-service-name ecs.amazonaws.com` |
| ECS Task i/o timeout | No public IP or missing IGW route | Ensure `assign_public_ip = true` and route table has `0.0.0.0/0 → IGW` |
| API Gateway 500 | VPC Link or ALB misconfigured | Check VPC Link status and ALB listener health |
