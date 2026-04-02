# Manual Deployment Guide: Production-Grade ML Model API on AWS

A complete, step-by-step guide to building and deploying a containerized FastAPI application on AWS — from an empty folder to a live API endpoint. Every action is performed manually via the AWS Console and CLI.

---

## Architecture Overview

```mermaid
flowchart TB
    subgraph CLIENT ["☁️ INTERNET"]
        User["👤 Client / Browser"]
    end

    subgraph AWS ["AWS Cloud (us-east-1)"]
        subgraph APIGW ["API Gateway"]
            HttpApi["HTTP API<br/><i>ml-production-api</i><br/>HTTPS endpoint"]
        end

        subgraph IAM_BLOCK ["IAM"]
            TaskRole["EcsS3ReadRole<br/><i>Task Role</i>"]
            ExecRole["Execution Role<br/><i>ECR pull + CW logs</i>"]
        end

        subgraph VPC ["VPC: ml-network (10.0.0.0/16)"]
            IGW["Internet Gateway"]

            subgraph AZ1 ["Availability Zone 1 (us-east-1a)"]
                PubSub1["Public Subnet 1<br/>10.0.0.0/24"]
            end

            subgraph AZ2 ["Availability Zone 2 (us-east-1b)"]
                PubSub2["Public Subnet 2<br/>10.0.1.0/24"]
            end

            ALB["Application Load Balancer<br/><i>ml-api-alb (Internet-facing)</i><br/>Port 80 HTTP"]
            TG["Target Group<br/><i>ml-api-tg (IP type)</i><br/>Health: GET /health"]

            subgraph ECS ["ECS Cluster: ml-serving-cluster"]
                Service["ECS Service<br/><i>ml-api-service</i><br/>Desired: 1 task"]
                Task["Fargate Task<br/><i>ml-api-task</i><br/>0.5 vCPU / 1 GB<br/>Public IP: ON"]
                Container["Container<br/><i>dummy-api-container</i><br/>FastAPI on port 80"]
            end
        end

        subgraph STORAGE ["Storage & Registry"]
            S3["S3 Bucket<br/><i>model-weights-and-general-purpose</i><br/>message.txt"]
            ECR["ECR Repository<br/><i>containerized-models</i><br/>Image tag: 0.0.1"]
        end

        CW["CloudWatch Logs<br/><i>/ecs/ml-api</i>"]
    end

    User -->|"1. HTTPS GET /predict"| HttpApi
    HttpApi -->|"2. HTTP forward"| ALB
    ALB --> TG
    TG -->|"3. Route to healthy target"| Container
    Container -->|"4. Read model on startup"| S3
    Task -->|"Pull image on deploy"| ECR
    Task -->|"Write logs"| CW
    TaskRole -.->|"Grants S3 access"| Task
    ExecRole -.->|"Grants ECR + CW access"| Task
    IGW --- PubSub1
    IGW --- PubSub2
    ALB --- PubSub1
    ALB --- PubSub2
    Task --- PubSub1

    style CLIENT fill:#1a1a2e,stroke:#e94560,color:#fff
    style AWS fill:#0d1117,stroke:#58a6ff,color:#fff
    style VPC fill:#161b22,stroke:#3fb950,color:#fff
    style ECS fill:#1c2333,stroke:#f0883e,color:#fff
    style STORAGE fill:#1c2333,stroke:#a371f7,color:#fff
    style APIGW fill:#1c2333,stroke:#f778ba,color:#fff
    style IAM_BLOCK fill:#1c2333,stroke:#d29922,color:#fff
    style AZ1 fill:#21262d,stroke:#484f58,color:#8b949e
    style AZ2 fill:#21262d,stroke:#484f58,color:#8b949e
```

### AWS Services — What Each One Does

| # | Service | Resource Name | Role in This Architecture |
|---|---------|---------------|--------------------------|
| 1 | **API Gateway** | `ml-production-api` | The **public front door**. Provides a managed HTTPS endpoint. Clients never talk to the ALB directly — all traffic enters here. Handles TLS termination, rate limiting, and routing. |
| 2 | **ALB** | `ml-api-alb` | **Traffic distributor**. Receives HTTP requests from API Gateway, runs health checks against the containers, and forwards traffic to healthy ECS tasks via the target group. |
| 3 | **ECS Fargate** | `ml-serving-cluster` | **Serverless compute engine**. Runs your Docker container without managing any EC2 instances. Fargate automatically provisions and scales the underlying infrastructure. |
| 4 | **ECR** | `containerized-models` | **Private Docker registry**. Stores your container images. ECS pulls the image from here when launching a new task. |
| 5 | **S3** | `model-weights-and-general-purpose` | **Model artifact storage**. Holds the model weights file (`message.txt`). The container downloads this on startup — decoupling model data from application code. |
| 6 | **VPC** | `ml-network` | **Isolated network**. Your private cloud network with 2 public subnets across 2 availability zones, an internet gateway, and route tables. All compute resources live here. |
| 7 | **IAM** | `EcsS3ReadRole` + Execution Role | **Permission system**. The Task Role lets the container read from S3. The Execution Role lets ECS pull images from ECR and write to CloudWatch. Follows least-privilege principle. |
| 8 | **CloudWatch** | `/ecs/ml-api` | **Logging & monitoring**. Captures all container stdout/stderr output. Essential for debugging startup failures and runtime errors. |


**What you'll build:**
- A FastAPI app that loads a mock model file from S3 on startup and serves predictions
- A fully containerized deployment pipeline using Docker and ECR
- Production networking with VPC, ALB, and API Gateway


## Table of Contents

- [Phase 0: Prerequisites](#phase-0-prerequisites)
- [Phase 1: Application Code](#phase-1-application-code)
- [Phase 2: Local Docker Testing](#phase-2-local-docker-testing)
- [Phase 3: S3 — Model Artifact Storage](#phase-3-s3--model-artifact-storage)
- [Phase 4: IAM — Roles & Policies](#phase-4-iam--roles--policies)
- [Phase 5: ECR — Container Registry](#phase-5-ecr--container-registry)
- [Phase 6: VPC — Networking](#phase-6-vpc--networking)
- [Phase 7: ALB — Application Load Balancer](#phase-7-alb--application-load-balancer)
- [Phase 8: ECS — Compute (Fargate)](#phase-8-ecs--compute-fargate)
- [Phase 9: API Gateway — The Front Door](#phase-9-api-gateway--the-front-door)
- [Phase 10: Testing & Verification](#phase-10-testing--verification)
- [Phase 11: Troubleshooting](#phase-11-troubleshooting)
- [Phase 12: Cleanup](#phase-12-cleanup)

---

## Phase 0: Prerequisites

### Required Tools

| Tool | Minimum Version | Purpose |
|------|----------------|---------|
| AWS Account | — | Administrator access (or sufficient IAM permissions) |
| AWS CLI | v2.x | Interact with AWS from terminal |
| Docker Desktop | Latest | Build and run containers locally |
| Python | 3.10+ | Local development and testing |

### Verify Your Setup

Open a terminal and run these commands. Every one must succeed before proceeding:

```bash
# AWS CLI — must return your IAM user/role details
aws sts get-caller-identity

# AWS Region — confirm you're targeting us-east-1
aws configure get region
# If not us-east-1, run: aws configure set region us-east-1

# Docker — must show the Docker version
docker --version

# Docker daemon — must show running containers (even if empty)
docker ps

# Python
python --version
```

> **Note:** If `aws sts get-caller-identity` fails, run `aws configure` and enter your Access Key ID, Secret Access Key, region (`us-east-1`), and output format (`json`).

---

## Phase 1: Application Code

Create a project folder and the following 4 files inside it.

```
foundation/
├── app/
│   ├── main.py
│   ├── requirements.txt
│   └── Dockerfile
└── model-artifacts/
    └── message.txt
```

### 1.1 Create the Mock Model Artifact

This file simulates model prediction output. In production, this would be actual model weights (`.pt`, `.h5`, `.pkl`, etc.).

**File: `model-artifacts/message.txt`**

```json
{"prediction": "Hello from the production cloud!"}
```

> **Windows Users:** Be careful with file extensions. Windows Explorer may hide the `.txt` extension, causing the file to actually be named `message.txt.txt`. To verify:
> 1. Open File Explorer → View → check "File name extensions"
> 2. Or run in PowerShell: `Get-ChildItem model-artifacts/`

### 1.2 Create requirements.txt

**File: `app/requirements.txt`**

```
fastapi
uvicorn
boto3
```

| Package | Purpose |
|---------|---------|
| `fastapi` | Web framework for building the API |
| `uvicorn` | ASGI server to run FastAPI |
| `boto3` | AWS SDK for Python — used to download files from S3 |

### 1.3 Create the FastAPI Application

**File: `app/main.py`**

```python
"""
Production-Grade ML Prediction API
Loads model artifacts from S3 on startup and serves predictions via FastAPI.
"""

from fastapi import FastAPI
from fastapi.responses import JSONResponse
import boto3
import os
from contextlib import asynccontextmanager

# ── Configuration ──
MODEL_DATA = {}
BUCKET_NAME = os.getenv("BUCKET_NAME", "model-weights-and-general-purpose")
FILE_KEY = "message.txt"


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Load model artifacts from S3 on startup, cleanup on shutdown."""
    print(f"Connecting to S3 to download '{FILE_KEY}' from '{BUCKET_NAME}'...")
    s3 = boto3.client("s3")

    local_file_path = "/tmp/message.txt"
    s3.download_file(BUCKET_NAME, FILE_KEY, local_file_path)

    with open(local_file_path, "r") as f:
        MODEL_DATA["message"] = f.read().strip()
    print("Model loaded successfully into memory!")

    yield

    MODEL_DATA.clear()
    print("Model data cleared. Shutdown complete.")


app = FastAPI(
    title="ML Prediction API",
    description="Production-grade ML Model API served via AWS Fargate",
    version="0.0.1",
    lifespan=lifespan,
)


@app.get("/predict")
async def predict():
    """Return the loaded model prediction."""
    return {"status": "success", "prediction": MODEL_DATA.get("message")}


@app.get("/health")
async def health():
    """Health check endpoint for ALB target group."""
    if MODEL_DATA.get("message"):
        return {"status": "healthy"}
    return JSONResponse(status_code=503, content={"status": "unhealthy"})
```

**How it works:**
1. On startup, the `lifespan` function runs — it connects to S3 and downloads `message.txt`
2. The file content is loaded into the `MODEL_DATA` dictionary (stored in memory)
3. `GET /predict` returns the loaded data
4. `GET /health` returns 200 if data is loaded, 503 otherwise (used by ALB health checks)
5. On shutdown, `MODEL_DATA` is cleared

**Key design decisions:**
- `BUCKET_NAME` is read from an environment variable (set in the ECS task definition later)
- The `/health` endpoint is separate from `/predict` — health checks won't return model data
- S3 download happens at startup, not per-request (model is cached in memory)

### 1.4 Create the Dockerfile

**File: `app/Dockerfile`**

```dockerfile
FROM python:3.10-slim

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY main.py .

EXPOSE 80

CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "80"]
```

| Instruction | Explanation |
|-------------|-------------|
| `FROM python:3.10-slim` | Base image — slim variant is smaller (~150MB vs ~900MB for full) |
| `WORKDIR /app` | All subsequent commands execute inside `/app` |
| `COPY requirements.txt .` | Copy deps file first (Docker layer caching optimization) |
| `RUN pip install ...` | Install Python dependencies — `--no-cache-dir` reduces image size |
| `COPY main.py .` | Copy app code (after deps so code changes don't reinstall deps) |
| `EXPOSE 80` | Document that the container listens on port 80 |
| `CMD [...]` | Start uvicorn on `0.0.0.0:80` — `0.0.0.0` binds to all network interfaces |

---

## Phase 2: Local Docker Testing

Before deploying to AWS, verify the container works locally. Since S3 is not available locally, we'll test that the container builds and runs correctly.

### 2.1 Build the Docker Image

```bash
cd app
docker build -t containerized-models .
```

Expected output ends with:
```
Successfully tagged containerized-models:latest
```

### 2.2 Run the Container Locally

Since the app tries to connect to S3 on startup (which will fail locally without AWS credentials), we'll create a quick local test by passing AWS credentials into the container. If you want to skip S3 and just verify the container starts:

**Option A: Test with S3 access (requires valid AWS credentials)**

```bash
docker run -d \
  --name ml-api-test \
  -p 8080:80 \
  -e AWS_ACCESS_KEY_ID=$(aws configure get aws_access_key_id) \
  -e AWS_SECRET_ACCESS_KEY=$(aws configure get aws_secret_access_key) \
  -e AWS_DEFAULT_REGION=us-east-1 \
  -e BUCKET_NAME=model-weights-and-general-purpose \
  containerized-models
```

> **Important:** This only works if the S3 bucket already exists and has `message.txt` uploaded (Phase 3). If you haven't created the bucket yet, skip to Phase 3, create the bucket, then come back here.

**Option B: Verify the image builds and starts (S3 will fail, but container is valid)**

```bash
docker run -d --name ml-api-test -p 8080:80 containerized-models
```

Check logs:
```bash
docker logs ml-api-test
```

If S3 is not set up, you'll see an S3 error — that's expected at this stage.

### 2.3 Test the Endpoints (Option A only)

```bash
# Health check
curl http://localhost:8080/health
# Expected: {"status": "healthy"}

# Prediction
curl http://localhost:8080/predict
# Expected: {"status": "success", "prediction": "{\"prediction\": \"Hello from the production cloud!\"}"}
```

### 2.4 Cleanup Local Container

```bash
docker stop ml-api-test
docker rm ml-api-test
```

---

## Phase 3: S3 — Model Artifact Storage

### 3.1 Create the S3 Bucket

1. Open the **AWS Console** → Search for **S3** → Click **S3**
2. Click **Create bucket**
3. Configure:

| Setting | Value |
|---------|-------|
| Bucket name | `model-weights-and-general-purpose` |
| AWS Region | US East (N. Virginia) us-east-1 |
| Object Ownership | ACLs disabled (recommended) |
| Block all public access | ✅ **Checked** (ON) |
| Bucket Versioning | **Enable** |
| Default encryption | Server-side encryption with Amazon S3 managed keys (SSE-S3) |
| Bucket Key | Enable |

4. Click **Create bucket**

### 3.2 Upload the Model Artifact

1. Click into the newly created bucket `model-weights-and-general-purpose`
2. Click **Upload**
3. Click **Add files** → Select `model-artifacts/message.txt` from your local machine
4. Leave all other settings as default
5. Click **Upload**

### 3.3 Verify the Upload (Critical!)

After uploading, you should see `message.txt` in the bucket's object list.

**Verify the exact key:**
1. Click on `message.txt` in the object list
2. Look at the **Key** field — it must be exactly `message.txt` (not `message.txt.txt`, not `model-artifacts/message.txt`)
3. The key is **case-sensitive** — `Message.txt` ≠ `message.txt`

> **Why this matters:** The FastAPI app has `FILE_KEY = "message.txt"`. If the S3 key doesn't match exactly, you'll get a `404 Not Found` error when the container starts. This is the #1 most common error (see Troubleshooting).

**Verify via CLI:**
```bash
aws s3 ls s3://model-weights-and-general-purpose/
# Expected output: 2026-04-02 ... message.txt
```

---

## Phase 4: IAM — Roles & Policies

You need two IAM roles. Understanding the difference is critical:

| Role | Used By | Purpose |
|------|---------|---------|
| **ECS Task Role** | Your application code (inside the container) | Allows the app to access AWS services (S3) |
| **ECS Execution Role** | ECS infrastructure (outside, before your container starts) | Allows ECS to pull images from ECR and write logs to CloudWatch |

### 4.1 Create ECS Task Role (EcsS3ReadRole)

1. Open **AWS Console** → Search for **IAM** → Click **IAM**
2. In the left sidebar, click **Roles** → **Create role**
3. **Trusted entity type:** AWS service
4. **Use case:** Select **Elastic Container Service** → then select **Elastic Container Service Task**
5. Click **Next**
6. **Do NOT attach any managed policies.** Click **Next** (we'll add a scoped inline policy instead)
7. **Role name:** `EcsS3ReadRole`
8. Click **Create role**

Now add the inline S3 policy:

9. Click into the newly created `EcsS3ReadRole`
10. Go to the **Permissions** tab → Click **Add permissions** → **Create inline policy**
11. Click the **JSON** tab and paste this policy:

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Sid": "AllowS3BucketRead",
            "Effect": "Allow",
            "Action": [
                "s3:GetObject",
                "s3:ListBucket"
            ],
            "Resource": [
                "arn:aws:s3:::model-weights-and-general-purpose",
                "arn:aws:s3:::model-weights-and-general-purpose/*"
            ]
        }
    ]
}
```

12. Click **Next**
13. **Policy name:** `ecs-task-s3-read-policy`
14. Click **Create policy**

> **Why inline policy instead of `AmazonS3ReadOnlyAccess`?** The managed policy `AmazonS3ReadOnlyAccess` grants read access to **every S3 bucket in your account**. The inline policy above only allows access to this specific bucket — this is the principle of **least privilege**.

### 4.2 Create ECS Execution Role (ml-api-ecs-execution-role)

1. **IAM** → **Roles** → **Create role**
2. **Trusted entity type:** AWS service
3. **Use case:** Select **Elastic Container Service** → then select **Elastic Container Service Task**
4. Click **Next**
5. Search for and select: `AmazonECSTaskExecutionRolePolicy`
6. Click **Next**
7. **Role name:** `ml-api-ecs-execution-role`
8. Click **Create role**

### 4.3 Create ECS Service-Linked Role (if needed)

This role is required by ECS to manage resources in your VPC. It may already exist if you've used ECS before.

```bash
aws iam create-service-linked-role --aws-service-name ecs.amazonaws.com
```

If you get an error saying the role already exists, that's fine — skip this step.

### 4.4 Verify Roles

```bash
# Verify task role
aws iam get-role --role-name EcsS3ReadRole --query 'Role.Arn' --output text
# Expected: arn:aws:iam::<ACCOUNT_ID>:role/EcsS3ReadRole

# Verify execution role
aws iam get-role --role-name ml-api-ecs-execution-role --query 'Role.Arn' --output text
# Expected: arn:aws:iam::<ACCOUNT_ID>:role/ml-api-ecs-execution-role
```

---

## Phase 5: ECR — Container Registry

### 5.1 Create ECR Repository

1. Open **AWS Console** → Search for **ECR** → Click **Elastic Container Registry**
2. Click **Create repository**
3. Configure:

| Setting | Value |
|---------|-------|
| Visibility | **Private** |
| Repository name | `containerized-models` |
| Tag immutability | **Mutable** |
| Scan on push | **Enabled** |

4. Click **Create repository**
5. Note the **URI** shown — it will look like: `<ACCOUNT_ID>.dkr.ecr.us-east-1.amazonaws.com/containerized-models`

### 5.2 IAM Permissions for Docker Push

Your local IAM user needs ECR push permissions. If your user has `AdministratorAccess`, skip this. Otherwise, add this inline policy to your IAM user:

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Action": "ecr:GetAuthorizationToken",
            "Resource": "*"
        },
        {
            "Effect": "Allow",
            "Action": [
                "ecr:BatchCheckLayerAvailability",
                "ecr:InitiateLayerUpload",
                "ecr:UploadLayerPart",
                "ecr:CompleteLayerUpload",
                "ecr:PutImage",
                "ecr:BatchGetImage"
            ],
            "Resource": "arn:aws:ecr:us-east-1:<ACCOUNT_ID>:repository/containerized-models"
        }
    ]
}
```

Replace `<ACCOUNT_ID>` with your 12-digit AWS account ID.

### 5.3 Build, Tag, and Push the Image

Run these commands from the directory containing your `app/` folder:

```bash
# Step 1: Get your AWS Account ID
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
echo "Account ID: $AWS_ACCOUNT_ID"

# Step 2: Authenticate Docker to ECR
aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin \
  ${AWS_ACCOUNT_ID}.dkr.ecr.us-east-1.amazonaws.com

# Step 3: Build the Docker image (from the app directory)
docker build -t containerized-models ./app

# Step 4: Tag the image for ECR
docker tag containerized-models:latest \
  ${AWS_ACCOUNT_ID}.dkr.ecr.us-east-1.amazonaws.com/containerized-models:0.0.1

# Step 5: Push to ECR
docker push ${AWS_ACCOUNT_ID}.dkr.ecr.us-east-1.amazonaws.com/containerized-models:0.0.1
```

### 5.4 Verify the Push

1. Go to **ECR** in the Console → Click `containerized-models`
2. You should see an image with tag `0.0.1`
3. Note the full **Image URI**: `<ACCOUNT_ID>.dkr.ecr.us-east-1.amazonaws.com/containerized-models:0.0.1`

You'll need this exact URI in the ECS task definition.

---

## Phase 6: VPC — Networking

### 6.1 Create VPC with Subnets

1. Open **AWS Console** → Search for **VPC** → Click **VPC**
2. Click **Create VPC**
3. Select **VPC and more** (this auto-creates subnets, IGW, and route tables)
4. Configure:

| Setting | Value |
|---------|-------|
| Name tag auto-generation | `ml-network` |
| IPv4 CIDR block | `10.0.0.0/16` |
| IPv6 CIDR block | No IPv6 CIDR block |
| Tenancy | Default |
| Number of Availability Zones | **2** |
| Number of public subnets | **2** |
| Number of private subnets | **0** |
| NAT gateways | **None** |
| VPC endpoints | **None** |
| DNS hostnames | **Enable** |
| DNS resolution | **Enable** |

5. Click **Create VPC**

AWS will create:
- 1 VPC (`ml-network-vpc`)
- 2 public subnets (one per AZ, e.g., `us-east-1a` and `us-east-1b`)
- 1 Internet Gateway (attached to the VPC)
- 1 Route table with `0.0.0.0/0 → igw-xxx` route
- Both subnets associated with the route table

### 6.2 Verify the VPC

**Verify the Route Table:**
1. In the VPC dashboard, click **Route tables** in the left sidebar
2. Find the route table associated with `ml-network`
3. Click it → **Routes** tab
4. Confirm there is a route: `0.0.0.0/0` → `igw-xxxx` (Internet Gateway)

If this route is missing, your ECS tasks will not be able to reach the internet (ECR pull and S3 access will fail with i/o timeout).

**Verify DNS settings:**
1. Click **Your VPCs** in the left sidebar
2. Select `ml-network-vpc`
3. Confirm: **DNS hostnames** = Enabled, **DNS resolution** = Enabled

---

## Phase 7: ALB — Application Load Balancer

### 7.1 Create the ALB Security Group

1. **VPC Console** → **Security Groups** (left sidebar) → **Create security group**
2. Configure:

| Setting | Value |
|---------|-------|
| Security group name | `alb-public-sg` |
| Description | `Allow HTTP from the internet to ALB` |
| VPC | Select `ml-network-vpc` |

3. **Inbound rules** → Click **Add rule**:

| Type | Protocol | Port range | Source | Description |
|------|----------|------------|--------|-------------|
| HTTP | TCP | 80 | `0.0.0.0/0` | Allow HTTP from anywhere |

4. **Outbound rules** — Keep the default (All traffic, `0.0.0.0/0`)
5. Click **Create security group**
6. **Note the Security Group ID** (e.g., `sg-0abc123...`) — you'll need it when creating the ECS security group

### 7.2 Create the Target Group

1. **EC2 Console** → **Target Groups** (left sidebar, under Load Balancing) → **Create target group**
2. Configure:

| Setting | Value |
|---------|-------|
| Target type | **IP addresses** |
| Target group name | `ml-api-tg` |
| Protocol | HTTP |
| Port | 80 |
| IP address type | IPv4 |
| VPC | Select `ml-network-vpc` |
| Protocol version | HTTP1 |

3. **Health check settings:**

| Setting | Value |
|---------|-------|
| Health check protocol | HTTP |
| Health check path | `/health` |
| Port | Traffic port |
| Healthy threshold | 3 |
| Unhealthy threshold | 3 |
| Timeout | 10 seconds |
| Interval | 30 seconds |
| Success codes | 200 |

4. Click **Next**
5. **Do NOT register any targets** — ECS will register them automatically
6. Click **Create target group**

### 7.3 Create the Application Load Balancer

1. **EC2 Console** → **Load Balancers** (left sidebar) → **Create load balancer**
2. Select **Application Load Balancer** → **Create**
3. **Basic configuration:**

| Setting | Value |
|---------|-------|
| Load balancer name | `ml-api-alb` |
| Scheme | **Internet-facing** |
| IP address type | IPv4 |

4. **Network mapping:**

| Setting | Value |
|---------|-------|
| VPC | Select `ml-network-vpc` |
| Availability Zones | Select **both** AZs and their public subnets |

5. **Security groups:**
   - Remove the default security group
   - Select `alb-public-sg`

6. **Listeners and routing:**

| Setting | Value |
|---------|-------|
| Protocol | HTTP |
| Port | 80 |
| Default action | Forward to → select `ml-api-tg` |

7. Click **Create load balancer**
8. Wait for the ALB state to change from `provisioning` to `active` (takes 2-3 minutes)
9. **Note the DNS name** (e.g., `ml-api-alb-123456789.us-east-1.elb.amazonaws.com`) — you'll test this after ECS is running

---

## Phase 8: ECS — Compute (Fargate)

### 8.1 Create the ECS Cluster

1. Open **AWS Console** → Search for **ECS** → Click **Elastic Container Service**
2. Click **Create cluster**
3. Configure:

| Setting | Value |
|---------|-------|
| Cluster name | `ml-serving-cluster` |
| Infrastructure | **AWS Fargate (serverless)** — ensure it's checked |

4. Click **Create**

> If cluster creation fails with "Unable to assume the service linked role", see Phase 4.3 — you need to create the ECS service-linked role first.

### 8.2 Create the Task Definition

1. **ECS Console** → **Task definitions** (left sidebar) → **Create new task definition**
2. Configure:

**Task definition configuration:**

| Setting | Value |
|---------|-------|
| Task definition family | `ml-api-task` |
| Launch type | **AWS Fargate** |
| Operating system/Architecture | **Linux/X86_64** |
| CPU | **0.5 vCPU** |
| Memory | **1 GB** |
| Task role | Select `EcsS3ReadRole` |
| Task execution role | Select `ml-api-ecs-execution-role` |

**Container – 1:**

| Setting | Value |
|---------|-------|
| Container name | `dummy-api-container` |
| Image URI | `<ACCOUNT_ID>.dkr.ecr.us-east-1.amazonaws.com/containerized-models:0.0.1` |
| Essential container | Yes |
| Port mappings | Container port: `80`, Protocol: TCP, App protocol: HTTP |

**Environment variables** (expand "Environment variables" section):

| Key | Value | Value type |
|-----|-------|-----------|
| `BUCKET_NAME` | `model-weights-and-general-purpose` | Value |

**Logging** (expand "Log collection" section):
- Use log collection: **Checked**
- awslogs-group: `/ecs/ml-api` (auto-created)
- awslogs-region: `us-east-1`
- awslogs-stream-prefix: `ecs`

3. Click **Create**

### 8.3 Create the ECS Security Group

Before creating the service, create a security group for the ECS containers:

1. **VPC Console** → **Security Groups** → **Create security group**
2. Configure:

| Setting | Value |
|---------|-------|
| Security group name | `ecs-container-sg` |
| Description | `Allow HTTP from ALB only` |
| VPC | Select `ml-network-vpc` |

3. **Inbound rules** → Click **Add rule**:

| Type | Protocol | Port range | Source | Description |
|------|----------|------------|--------|-------------|
| Custom TCP | TCP | 80 | **Select the `alb-public-sg` security group** | HTTP from ALB only |

> **Critical:** The source must be the ALB security group (`alb-public-sg`), NOT `0.0.0.0/0`. This ensures only the ALB can reach the containers.

4. **Outbound rules** — Keep the default (All traffic, `0.0.0.0/0`)
   - The containers need outbound access to: pull images from ECR, download files from S3, write logs to CloudWatch
5. Click **Create security group**

### 8.4 Create the ECS Service

1. **ECS Console** → Click into `ml-serving-cluster`
2. Under the **Services** tab → Click **Create**
3. Configure:

**Environment:**

| Setting | Value |
|---------|-------|
| Compute options | **Launch type** |
| Launch type | **FARGATE** |
| Platform version | LATEST |

**Deployment configuration:**

| Setting | Value |
|---------|-------|
| Application type | **Service** |
| Task definition → Family | `ml-api-task` |
| Revision | LATEST |
| Service name | `ml-api-service` |
| Desired tasks | `1` |

**Networking:**

| Setting | Value |
|---------|-------|
| VPC | Select `ml-network-vpc` |
| Subnets | Select **both** public subnets |
| Security group | Remove default, select `ecs-container-sg` |
| Public IP | **Turned ON** |

> **⚠️ PUBLIC IP MUST BE ON.** This is the most critical networking setting. Without a public IP, the Fargate task cannot reach the internet, which means it cannot:
> - Pull the Docker image from ECR
> - Download the model file from S3
> - Write logs to CloudWatch
>
> The task will fail with: `dial tcp <IP>:443: i/o timeout`

**Load balancing:**

| Setting | Value |
|---------|-------|
| Load balancer type | **Application Load Balancer** |
| Load balancer | Select `ml-api-alb` |
| Container | `dummy-api-container 80:80` |
| Target group | **Use an existing target group** |
| Target group name | `ml-api-tg` |
| Health check grace period | `120` seconds |

> **Why 120 seconds grace period?** On startup, the container downloads model data from S3. The ALB health check may fire before the download completes and get a 503 response. Without a grace period, ECS will kill the task thinking it's unhealthy, creating an infinite restart loop. The 120s grace period tells ECS to ignore health check failures during this startup window.

4. Click **Create**

### 8.5 Verify the Deployment

1. Stay in `ml-serving-cluster` → Click the **Tasks** tab
2. Wait for the task status to transition: `PROVISIONING` → `PENDING` → `RUNNING`
3. This typically takes 1-3 minutes

If the task goes to `STOPPED` instead of `RUNNING`:
- Click on the stopped task
- Check the **Stopped reason** field
- Check **Logs** tab for container output
- See the Troubleshooting section below

### 8.6 Test via ALB

Once the task is `RUNNING`, test the ALB endpoint:

```bash
# Get the ALB DNS name from EC2 → Load Balancers → ml-api-alb
curl http://ml-api-alb-<RANDOM>.us-east-1.elb.amazonaws.com/predict
```

Expected response:
```json
{"status": "success", "prediction": "{\"prediction\": \"Hello from the production cloud!\"}"}
```

Test the health check:
```bash
curl http://ml-api-alb-<RANDOM>.us-east-1.elb.amazonaws.com/health
```

Expected response:
```json
{"status": "healthy"}
```

> **If you get a 502 Bad Gateway:** The target may not be healthy yet. Wait 1-2 minutes and try again. Check the target group → Targets tab to see if the target is `healthy` or still `initial`.

---

## Phase 9: API Gateway — The Front Door

API Gateway adds a clean HTTPS endpoint in front of your ALB. Benefits: managed TLS, rate limiting, API keys, custom domains, and usage plans.

### 9.1 Create the HTTP API

1. Open **AWS Console** → Search for **API Gateway** → Click **API Gateway**
2. Click **Create API**
3. Under **HTTP API** → Click **Build**
4. **Create and configure integrations:**
   - Click **Add integration**
   - Integration type: Select **Application Load Balancer**
   - Choose the ALB: Select `ml-api-alb` and its listener (HTTP:80)
5. **API name:** `ml-production-api`
6. Click **Next**

### 9.2 Configure Routes

1. On the **Configure routes** page:
   - Method: `GET`
   - Resource path: `/predict`
   - Integration target: Select the ALB integration you just created
2. Click **Next**

### 9.3 Configure Stages

1. Stage name: `$default`
2. Auto-deploy: **Enabled**
3. Click **Next**

### 9.4 Review and Create

1. Review all settings
2. Click **Create**

### 9.5 Get the Invoke URL

1. After creation, you'll see the **Invoke URL** on the API details page
2. It will look like: `https://<API_ID>.execute-api.us-east-1.amazonaws.com`
3. **This is your production API endpoint**

### 9.6 Test the API Gateway Endpoint

```bash
curl https://<API_ID>.execute-api.us-east-1.amazonaws.com/predict
```

Expected response:
```json
{"status": "success", "prediction": "{\"prediction\": \"Hello from the production cloud!\"}"}
```

**Congratulations!** You now have a fully deployed ML API on AWS:
```
Client → API Gateway (HTTPS) → ALB (HTTP) → ECS Fargate → S3
```

---

## Phase 10: Testing & Verification

Test each layer independently to confirm the full chain works:

### Layer-by-Layer Testing

```bash
# 1. Test ALB directly (HTTP)
curl http://<ALB_DNS_NAME>/predict
curl http://<ALB_DNS_NAME>/health

# 2. Test API Gateway (HTTPS)
curl https://<API_ID>.execute-api.us-east-1.amazonaws.com/predict

# 3. Check ECS task status
aws ecs describe-services \
  --cluster ml-serving-cluster \
  --services ml-api-service \
  --query 'services[0].{DesiredCount:desiredCount,RunningCount:runningCount,Status:status}' \
  --output table

# 4. Check target health
aws elbv2 describe-target-health \
  --target-group-arn <TARGET_GROUP_ARN> \
  --output table

# 5. Check container logs
aws logs tail /ecs/ml-api --since 10m --follow

# 6. Verify S3 object exists
aws s3 ls s3://model-weights-and-general-purpose/message.txt
```

### Expected Results

| Test | Expected Result |
|------|----------------|
| ALB `/predict` | `{"status": "success", "prediction": "..."}` |
| ALB `/health` | `{"status": "healthy"}` |
| API Gateway `/predict` | Same as ALB but over HTTPS |
| ECS service status | RunningCount: 1, Status: ACTIVE |
| Target health | State: healthy |
| Container logs | "Model loaded successfully into memory!" |

---

## Phase 11: Troubleshooting

### 11.1 S3 404 Not Found

```
botocore.exceptions.ClientError: An error occurred (404) when calling the HeadObject operation: Not Found
```

**Cause:** The S3 key doesn't match `FILE_KEY` in `main.py`.

**Fix:**
1. Go to S3 → Click into the bucket → Click on the file
2. Check the **Key** field — it must be exactly `message.txt`
3. Windows often appends a hidden `.txt` extension → file becomes `message.txt.txt`
4. Update `FILE_KEY` in `main.py` to match the exact S3 key, or re-upload the file with the correct name

### 11.2 ECR 403 Forbidden (Docker Push)

```
unexpected status from HEAD request to .../manifests/... 403 Forbidden
```

**Cause:** Your local IAM user lacks ECR push permissions.

**Fix:** Attach the inline policy from Phase 5.2 to your IAM user, then re-authenticate:
```bash
aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin \
  <ACCOUNT_ID>.dkr.ecr.us-east-1.amazonaws.com
```

### 11.3 ECS Cluster CREATE_FAILED

```
Unable to assume the service linked role... AWSServiceRoleForECS
```

**Cause:** The ECS service-linked role doesn't exist yet.

**Fix:**
```bash
aws iam create-service-linked-role --aws-service-name ecs.amazonaws.com
```

Then retry creating the cluster.

### 11.4 ECS Task i/o Timeout (PENDING → STOPPED)

```
CannotPullContainerError: pull image manifest: dial tcp 44.213.79.104:443: i/o timeout
```

**Cause:** The Fargate task cannot reach the internet. Two possible reasons:

**Fix 1: Public IP not enabled**
1. Go to ECS → Cluster → Service → Update
2. Under Networking, ensure **Public IP** is **TURNED ON**

**Fix 2: Route table missing IGW route**
1. Go to VPC → Route Tables → Find the route table for your subnets
2. Check the Routes tab — there must be: `0.0.0.0/0 → igw-xxxx`
3. If missing: Edit routes → Add route → Destination: `0.0.0.0/0`, Target: Internet Gateway → Select your IGW

### 11.5 ALB 502 Bad Gateway

**Cause:** The ALB cannot reach a healthy target.

**Diagnosis:**
1. Go to EC2 → Target Groups → `ml-api-tg` → Targets tab
2. Check the target status:
   - `initial` → Wait 30-90 seconds for the health check to complete
   - `unhealthy` → Check the health check path and the container logs
   - `unused` → No targets registered — check if the ECS service is configured with this target group
   - `draining` → Target is being deregistered

**Common fixes:**
- Ensure the ECS task is `RUNNING` (not `STOPPED` or `PENDING`)
- Ensure the container is listening on port 80
- Ensure the health check path (`/health`) returns HTTP 200
- Check that `ecs-container-sg` allows inbound TCP 80 from `alb-public-sg`

### 11.6 ECS Task Stops Immediately (Health Check Loop)

**Symptoms:** Task starts, runs for 30-90 seconds, then stops. A new task starts and the cycle repeats.

**Cause:** The ALB health check fails before the app finishes loading the S3 model. ECS kills the task.

**Fix:** Increase the health check grace period:
1. Go to ECS → Cluster → Service → Update
2. Set **Health check grace period** to `120` seconds

### 11.7 API Gateway 500 Internal Server Error

**Cause:** The API Gateway ALB integration is misconfigured.

**Diagnosis:**
1. Verify the ALB is `active` (EC2 → Load Balancers)
2. Verify the ALB listener exists on port 80
3. Verify the integration in API Gateway points to the correct ALB and listener
4. Test the ALB directly with `curl` — if that works, the issue is in API Gateway config

### 11.8 Container Starts but S3 Download Fails

```
botocore.exceptions.NoCredentialsError: Unable to locate credentials
```

**Cause:** The ECS task role is not attached or doesn't have S3 permissions.

**Fix:**
1. Go to ECS → Task Definitions → `ml-api-task`
2. Verify **Task role** is set to `EcsS3ReadRole` (not the Execution role)
3. Go to IAM → Roles → `EcsS3ReadRole` → Permissions tab
4. Verify the inline policy allows `s3:GetObject` on the correct bucket ARN

---

## Phase 12: Cleanup

Delete resources in **reverse dependency order** to avoid errors:

### Step-by-Step Console Cleanup

| Order | Service | Resource | Action |
|-------|---------|----------|--------|
| 1 | API Gateway | `ml-production-api` | Delete API |
| 2 | ECS | `ml-api-service` (inside `ml-serving-cluster`) | Update desired count to 0, then delete service |
| 3 | ECS | `ml-serving-cluster` | Delete cluster |
| 4 | ECS | `ml-api-task` | Deregister all revisions |
| 5 | EC2 | `ml-api-alb` | Delete load balancer |
| 6 | EC2 | `ml-api-tg` | Delete target group |
| 7 | VPC | `ecs-container-sg` | Delete security group |
| 8 | VPC | `alb-public-sg` | Delete security group |
| 9 | VPC | `ml-network-vpc` | Delete VPC (auto-deletes subnets, IGW, route tables) |
| 10 | ECR | `containerized-models` | Delete repository (select "Delete images" when prompted) |
| 11 | S3 | `model-weights-and-general-purpose` | Empty bucket first, then delete bucket |
| 12 | IAM | `EcsS3ReadRole` | Delete role |
| 13 | IAM | `ml-api-ecs-execution-role` | Delete role |
| 14 | CloudWatch | `/ecs/ml-api` | Delete log group |

### CLI Cleanup (Alternative)

```bash
# 1. Delete API Gateway
API_ID=$(aws apigatewayv2 get-apis --query "Items[?Name=='ml-production-api'].ApiId" --output text)
aws apigatewayv2 delete-api --api-id $API_ID

# 2. Delete ECS Service (set desired count to 0 first)
aws ecs update-service --cluster ml-serving-cluster --service ml-api-service --desired-count 0
aws ecs delete-service --cluster ml-serving-cluster --service ml-api-service --force

# 3. Delete ECS Cluster
aws ecs delete-cluster --cluster ml-serving-cluster

# 4. Deregister Task Definition
aws ecs deregister-task-definition --task-definition ml-api-task:1

# 5. Delete ALB
ALB_ARN=$(aws elbv2 describe-load-balancers --names ml-api-alb --query 'LoadBalancers[0].LoadBalancerArn' --output text)
aws elbv2 delete-load-balancer --load-balancer-arn $ALB_ARN

# 6. Delete Target Group (wait ~30s after ALB deletion)
sleep 30
TG_ARN=$(aws elbv2 describe-target-groups --names ml-api-tg --query 'TargetGroups[0].TargetGroupArn' --output text)
aws elbv2 delete-target-group --target-group-arn $TG_ARN

# 7-8. Delete Security Groups
ALB_SG=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=alb-public-sg" --query 'SecurityGroups[0].GroupId' --output text)
ECS_SG=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=ecs-container-sg" --query 'SecurityGroups[0].GroupId' --output text)
aws ec2 delete-security-group --group-id $ECS_SG
aws ec2 delete-security-group --group-id $ALB_SG

# 9. Delete VPC (must delete subnets, IGW, route tables first — or use the console)
# Easiest via Console: VPC → Select ml-network-vpc → Actions → Delete VPC

# 10. Delete ECR Repository
aws ecr delete-repository --repository-name containerized-models --force

# 11. Delete S3 Bucket
aws s3 rb s3://model-weights-and-general-purpose --force

# 12-13. Delete IAM Roles (must remove policies first)
aws iam delete-role-policy --role-name EcsS3ReadRole --policy-name ecs-task-s3-read-policy
aws iam delete-role --role-name EcsS3ReadRole

aws iam detach-role-policy --role-name ml-api-ecs-execution-role \
  --policy-arn arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy
aws iam delete-role --role-name ml-api-ecs-execution-role

# 14. Delete CloudWatch Log Group
aws logs delete-log-group --log-group-name /ecs/ml-api
```

> **Verify everything is cleaned up:**
> ```bash
> # Check for remaining resources
> aws ecs list-clusters
> aws ecr describe-repositories
> aws s3 ls
> aws elbv2 describe-load-balancers
> ```

---

## Summary

You have just built and deployed a production-grade ML API on AWS from scratch:

| Component | Resource | Purpose |
|-----------|----------|---------|
| Application | FastAPI + Uvicorn | Serves predictions from loaded model |
| Model Storage | S3 bucket | Decouples model artifacts from application code |
| Container Registry | ECR | Stores Docker images privately |
| Compute | ECS Fargate | Runs containers serverlessly |
| Load Balancing | ALB | Distributes traffic, health checks |
| API Management | API Gateway | HTTPS endpoint, the public front door |
| Networking | VPC | Isolated network with internet access |
| Security | IAM | Least-privilege roles for S3 and ECR access |

### Network Request Flow

The numbered steps below trace a single API request from client to response:

```
 ① Client sends HTTPS request
    curl https://<API_ID>.execute-api.us-east-1.amazonaws.com/predict
                            │
                            ▼
 ② API Gateway terminates TLS, forwards HTTP to ALB
    API Gateway ──HTTP:80──▶ ALB (ml-api-alb)
                            │
                            ▼
 ③ ALB checks target group for healthy targets
    ALB ──▶ Target Group (ml-api-tg) ──▶ healthy Fargate task IP
                            │
                            ▼
 ④ Request hits the FastAPI container on port 80
    ECS Task ──▶ Container (dummy-api-container) ──▶ GET /predict
                            │
                            ▼
 ⑤ FastAPI returns the prediction from memory (loaded from S3 at startup)
    {"status": "success", "prediction": "..."}
                            │
                            ▼
 ⑥ Response flows back through the chain
    Container ──▶ ALB ──▶ API Gateway ──▶ Client (HTTPS response)
```

### Security Group Chain

Traffic is restricted at every layer through chained security groups:

```
Internet (0.0.0.0/0)
    │
    ▼  Port 80 allowed
┌──────────────┐
│ alb-public-sg │ ← ALB security group: inbound HTTP from anywhere
└──────┬───────┘
       │
       ▼  Port 80 allowed (source: alb-public-sg)
┌──────────────────┐
│ ecs-container-sg  │ ← ECS security group: inbound ONLY from ALB
└──────┬───────────┘
       │
       ▼  All outbound allowed (ECR pull, S3 download, CW logs)
    Internet
```
