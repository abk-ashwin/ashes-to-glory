# Terraform Masterclass — From Zero to Production

*Taught through your own ML API codebase*

---

## Chapter 0: What is Terraform and Why Does It Exist?

### The Problem

You just deployed your ML API to AWS. It required creating an S3 bucket, two IAM roles, an ECR repository, a VPC, subnets, an internet gateway, route tables, security groups, an ALB, a target group, a listener, an ECS cluster, a task definition, a service, an API Gateway, a VPC Link, routes, and stages.

You did some of this by hand through the AWS Console. Now imagine:

- Your teammate asks: *"What exactly did you create?"* — You don't remember every setting.
- Your manager says: *"Recreate this in a staging environment."* — You'd have to click through 50+ screens again.
- Something breaks at 2 AM: *"What changed?"* — No audit trail of manual clicks.
- You leave the company: *"How do we rebuild this?"* — Tribal knowledge walks out the door.

### The Solution

**Terraform** is an Infrastructure as Code (IaC) tool. Instead of clicking through the AWS Console, you **describe your infrastructure in code files**, and Terraform creates it for you.

Think of it like this:

| Without Terraform | With Terraform |
|---|---|
| Click through AWS Console | Write `.tf` files |
| No record of what you did | Git history of every change |
| "It works on my account" | Same code → same infrastructure, every time |
| Manual cleanup (forget something → you pay for it) | `terraform destroy` → everything gone |
| 45 minutes of clicking | `terraform apply` → 3 minutes |

### The Mental Model

Terraform is a **declarative** tool. You don't tell it *how* to create things (step 1, step 2, step 3). You tell it *what* you want to exist, and it figures out the how.

```
You write:  "I want an S3 bucket named X with versioning enabled"
Terraform:  "OK, I'll call the AWS API to create that bucket and enable versioning"
```

If the bucket already exists, Terraform won't try to create it again. If you change the versioning setting in your code, Terraform will update just that setting. If you remove the bucket from your code, Terraform will delete it from AWS.

This is the core principle: **your `.tf` files are the single source of truth for what infrastructure should exist.**

---

## Chapter 1: HCL — The Language

Terraform uses its own language called **HCL** (HashiCorp Configuration Language). It's not a general-purpose programming language — it's specifically designed to describe infrastructure.

### The Building Block: `block_type "label" "name" { ... }`

Every piece of Terraform code follows this structure. Let's look at a real example from your codebase:

```hcl
# From: modules/vpc/main.tf

resource "aws_vpc" "this" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name    = "ml-api-vpc"
    Project = "ml-api"
  }
}
```

Breaking this down:

| Part | Value | Meaning |
|------|-------|---------|
| Block type | `resource` | This is a cloud resource to create |
| Type label | `"aws_vpc"` | The kind of resource (an AWS VPC) |
| Local name | `"this"` | Your nickname for it within Terraform (your choice) |
| `{ ... }` | The body | Configuration arguments |

### The Four Block Types You'll Use Daily

```mermaid
graph LR
    A[resource] -->|"Creates cloud infrastructure"| AWS
    B[variable] -->|"Accepts input values"| TF[Terraform Config]
    C[output] -->|"Exposes values to parent/user"| TF
    D[data] -->|"Reads existing infrastructure"| AWS
```

**1. `resource`** — Creates, updates, or deletes a real AWS resource.
```hcl
resource "aws_s3_bucket" "model_artifacts" {
  bucket = "model-weights-and-general-purpose"
}
```

**2. `variable`** — An input parameter (like a function argument).
```hcl
variable "bucket_name" {
  description = "S3 bucket name"
  type        = string
}
```

**3. `output`** — An exposed return value (like a function return).
```hcl
output "bucket_arn" {
  value = aws_s3_bucket.model_artifacts.arn
}
```

**4. `data`** — Reads information from AWS without creating anything.
```hcl
data "aws_availability_zones" "available" {
  state = "available"
}
```

### How to Reference Things

This is the single most important syntax rule in Terraform:

```
<block_type>.<local_name>.<attribute>
```

Examples from your codebase:

| Reference | Meaning |
|-----------|---------|
| `aws_vpc.this.id` | The ID of the VPC resource named "this" |
| `aws_s3_bucket.model_artifacts.arn` | The ARN of the S3 bucket resource named "model_artifacts" |
| `var.project_name` | The value of the variable named "project_name" |
| `data.aws_availability_zones.available.names` | The AZ names from the data source |

For `resource` blocks, you drop the word `resource` and use the type directly:
- ✅ `aws_vpc.this.id`
- ❌ `resource.aws_vpc.this.id`

For `variable` blocks, you use the short alias `var`:
- ✅ `var.project_name`
- ❌ `variable.project_name`

For `data` blocks, you keep the word `data`:
- ✅ `data.aws_availability_zones.available.names[0]`

---

## Chapter 2: The 3-File Convention

Every Terraform module (including the root) follows a standard file layout. Open your `modules/s3/` directory — it's the simplest module and a perfect example:

```
modules/s3/
├── main.tf          # The actual resources
├── variables.tf     # Input parameters
└── outputs.tf       # Return values
```

> [!IMPORTANT]
> These filenames are a **convention**, not a requirement. Terraform doesn't care what you name your `.tf` files — it reads ALL `.tf` files in a directory as one big configuration. But every professional Terraform project uses this convention because it makes code instantly navigable. A senior engineer opening any module expects to find `main.tf`, `variables.tf`, and `outputs.tf`.

### Think of a Module Like a Function

If you're an experienced engineer, this analogy will click immediately:

```python
# Python function
def create_s3_bucket(bucket_name: str, project_name: str, model_file_path: str) -> tuple[str, str]:
    # ... create the bucket, upload the file ...
    return bucket_name, bucket_arn
```

```
Terraform module equivalent:

variables.tf  →  function parameters    (bucket_name, project_name, model_file_path)
main.tf       →  function body          (the resource creation logic)
outputs.tf    →  return values           (bucket_name, bucket_arn)
```

Let's see this in your actual S3 module:

**[variables.tf](file:///c:/Users/ashwi/practice/ashes-to-glory/foundation/terraform/modules/s3/variables.tf)** — The inputs:
```hcl
variable "bucket_name" {
  description = "S3 bucket name"
  type        = string
}

variable "project_name" {
  description = "Project name for tagging"
  type        = string
}

variable "model_file_path" {
  description = "Local path to the model artifact file to upload"
  type        = string
}
```

**[main.tf](file:///c:/Users/ashwi/practice/ashes-to-glory/foundation/terraform/modules/s3/main.tf)** — The logic:
```hcl
resource "aws_s3_bucket" "model_artifacts" {
  bucket        = var.bucket_name        # ← uses the variable
  force_destroy = true

  tags = {
    Name    = var.bucket_name
    Project = var.project_name           # ← uses the variable
  }
}

resource "aws_s3_object" "model_file" {
  bucket = aws_s3_bucket.model_artifacts.id   # ← references another resource
  key    = "message.txt"
  source = var.model_file_path                # ← uses the variable
  etag   = filemd5(var.model_file_path)       # ← built-in function
}
```

**[outputs.tf](file:///c:/Users/ashwi/practice/ashes-to-glory/foundation/terraform/modules/s3/outputs.tf)** — The return values:
```hcl
output "bucket_name" {
  description = "Name of the S3 bucket"
  value       = aws_s3_bucket.model_artifacts.bucket
}

output "bucket_arn" {
  description = "ARN of the S3 bucket"
  value       = aws_s3_bucket.model_artifacts.arn
}
```

---

## Chapter 3: The Root Module — The Orchestrator

Your root directory (`foundation/terraform/`) is special. It's the **root module** — the entry point that wires all child modules together.

### Root-Level Files You Have

| File | Purpose |
|------|---------|
| [providers.tf](file:///c:/Users/ashwi/practice/ashes-to-glory/foundation/terraform/providers.tf) | Tells Terraform which cloud provider to use and how to authenticate |
| [variables.tf](file:///c:/Users/ashwi/practice/ashes-to-glory/foundation/terraform/variables.tf) | Global input variables for the entire project |
| [terraform.tfvars](file:///c:/Users/ashwi/practice/ashes-to-glory/foundation/terraform/terraform.tfvars) | Actual values for those variables |
| [main.tf](file:///c:/Users/ashwi/practice/ashes-to-glory/foundation/terraform/main.tf) | Calls and wires together all child modules |
| [outputs.tf](file:///c:/Users/ashwi/practice/ashes-to-glory/foundation/terraform/outputs.tf) | Surfaces useful values to the terminal after `terraform apply` |
| [backend.tf](file:///c:/Users/ashwi/practice/ashes-to-glory/foundation/terraform/backend.tf) | Where Terraform stores its state file |

### providers.tf — "Who am I talking to?"

```hcl
terraform {
  required_version = ">= 1.5.0"         # Minimum Terraform CLI version

  required_providers {
    aws = {
      source  = "hashicorp/aws"          # Download the AWS provider plugin
      version = "~> 5.0"                 # Any 5.x version (not 6.0)
    }
  }
}

provider "aws" {
  region = var.aws_region                # Which AWS region to create resources in
}
```

**What's a provider?** Terraform itself doesn't know how to talk to AWS. The **provider** is a plugin that translates your HCL code into AWS API calls. Think of it like a database driver — Terraform is the ORM, the provider is the driver.

**Version constraints explained:**

| Syntax | Meaning | Example |
|--------|---------|---------|
| `= 5.0.0` | Exactly this version | Only 5.0.0 |
| `>= 5.0` | This version or newer | 5.0, 5.1, 6.0, 7.0... |
| `~> 5.0` | Pessimistic constraint | 5.x only (5.0, 5.1, 5.99, but NOT 6.0) |

`~>` is the one you'll use 99% of the time. It allows minor/patch updates but prevents breaking major version changes.

### variables.tf + terraform.tfvars — "What are the knobs?"

**variables.tf** declares what inputs exist:
```hcl
variable "aws_region" {
  description = "AWS region for all resources"
  type        = string
  default     = "us-east-1"              # ← optional default
}

variable "aws_account_id" {
  description = "AWS Account ID"
  type        = string                   # ← no default = REQUIRED
}

variable "container_cpu" {
  description = "Fargate task CPU units"
  type        = number                   # ← typed as number, not string
  default     = 512
}
```

**terraform.tfvars** supplies the actual values:
```hcl
aws_region     = "us-east-1"
aws_account_id = "<AWS_ACCOUNT_ID>"
project_name   = "ml-api"
s3_bucket_name = "model-weights-and-general-purpose"
image_tag      = "0.0.1"
container_cpu  = 512
```

> [!TIP]
> Terraform automatically loads `terraform.tfvars`. If you name the file something else (e.g., `prod.tfvars`), you must pass it explicitly: `terraform apply -var-file="prod.tfvars"`. This is how teams manage multiple environments — `dev.tfvars`, `staging.tfvars`, `prod.tfvars`.

### main.tf — "Wire it all together"

This is the most important file. It calls each module and passes data between them:

```hcl
# ── S3 (creates the bucket) ──
module "s3" {
  source          = "./modules/s3"
  bucket_name     = var.s3_bucket_name
  project_name    = var.project_name
  model_file_path = "${path.module}/../model-artifacts/message.txt"
}

# ── IAM (creates roles that need the S3 bucket ARN) ──
module "iam" {
  source        = "./modules/iam"
  project_name  = var.project_name
  s3_bucket_arn = module.s3.bucket_arn        # ← S3 output feeds into IAM input
}
```

Notice: `module.s3.bucket_arn` — this is how modules communicate. The S3 module **outputs** its bucket ARN, and the IAM module **consumes** it as a variable. This creates an **implicit dependency**: Terraform knows it must create S3 before IAM.

---

## Chapter 4: The Dependency Graph

This is where Terraform's real power lies. When you run `terraform apply`, Terraform doesn't blindly create resources top-to-bottom. It builds a **Directed Acyclic Graph (DAG)** of dependencies and creates things in the right order, parallelizing where possible.

### Your Project's Dependency Graph

```mermaid
graph TD
    S3["module.s3<br/><i>S3 Bucket</i>"]
    IAM["module.iam<br/><i>IAM Roles</i>"]
    ECR["module.ecr<br/><i>ECR Repo</i>"]
    VPC["module.vpc<br/><i>VPC + Subnets</i>"]
    ALB["module.alb<br/><i>Load Balancer</i>"]
    ECS["module.ecs<br/><i>Fargate Service</i>"]
    APIGW["module.api_gateway<br/><i>API Gateway</i>"]

    S3 --> IAM
    VPC --> ALB
    VPC --> ECS
    VPC --> APIGW
    IAM --> ECS
    ECR --> ECS
    ALB --> ECS
    ALB --> APIGW

    style S3 fill:#2d333b,stroke:#a371f7,color:#fff
    style IAM fill:#2d333b,stroke:#d29922,color:#fff
    style ECR fill:#2d333b,stroke:#a371f7,color:#fff
    style VPC fill:#2d333b,stroke:#3fb950,color:#fff
    style ALB fill:#2d333b,stroke:#58a6ff,color:#fff
    style ECS fill:#2d333b,stroke:#f0883e,color:#fff
    style APIGW fill:#2d333b,stroke:#f778ba,color:#fff
```

Terraform derives these dependencies **automatically** from your references:

| In this module... | ...you reference... | So Terraform knows... |
|---|---|---|
| `module.iam` | `module.s3.bucket_arn` | IAM depends on S3 |
| `module.alb` | `module.vpc.vpc_id` | ALB depends on VPC |
| `module.ecs` | `module.iam.task_role_arn` | ECS depends on IAM |
| `module.ecs` | `module.ecr.repository_url` | ECS depends on ECR |
| `module.ecs` | `module.alb.target_group_arn` | ECS depends on ALB |

**What does this mean in practice?** When you run `terraform apply`:
1. S3, ECR, and VPC are created **simultaneously** (no dependencies between them)
2. IAM waits for S3; ALB waits for VPC
3. ECS waits for IAM, ECR, and ALB (all three must complete first)
4. API Gateway waits for ALB and VPC

### Explicit Dependencies (`depends_on`)

Sometimes Terraform can't detect a dependency from references alone. That's when you use `depends_on`:

```hcl
# From your modules/ecs main.tf (root main.tf, line 68)
module "ecs" {
  source = "./modules/ecs"
  # ... variables ...

  depends_on = [module.alb]    # ← "Don't start ECS until ALB is fully ready"
}
```

> [!NOTE]
> `depends_on` is a last resort. Terraform already infers dependencies from references (e.g., `target_group_arn = module.alb.target_group_arn`). Using `depends_on` on top of that is "belt and suspenders" — sometimes necessary for resources that have hidden dependencies not expressed through attributes.

---

## Chapter 5: Resources In Depth

Let's study a complex resource from your codebase — the ECS task definition in [modules/ecs/main.tf](file:///c:/Users/ashwi/practice/ashes-to-glory/foundation/terraform/modules/ecs/main.tf):

```hcl
resource "aws_ecs_task_definition" "this" {
  family                   = "ml-api-task"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.container_cpu       # 512
  memory                   = var.container_memory    # 1024
  task_role_arn            = var.task_role_arn
  execution_role_arn       = var.execution_role_arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([
    {
      name      = "dummy-api-container"
      image     = "${var.ecr_repository_url}:${var.image_tag}"
      essential = true

      portMappings = [
        {
          containerPort = 80
          protocol      = "tcp"
        }
      ]

      environment = [
        {
          name  = "BUCKET_NAME"
          value = var.s3_bucket_name
        }
      ]

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.ecs.name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "ecs"
        }
      }
    }
  ])
}
```

### Key Concepts Visible Here

**1. Nested Blocks** — `runtime_platform { ... }` is a sub-block. It's HCL's way of grouping related settings.

**2. String Interpolation** — `"${var.ecr_repository_url}:${var.image_tag}"` embeds variable values inside a string. The syntax is `${expression}`.

**3. Built-in Functions** — `jsonencode()` converts an HCL map/list into a JSON string. Terraform has dozens of built-in functions:

| Function | Example from Your Code | What It Does |
|----------|----------------------|--------------|
| `jsonencode()` | Container definitions | HCL object → JSON string |
| `filemd5()` | `etag = filemd5(var.model_file_path)` in S3 module | MD5 hash of a local file |
| `cidrsubnet()` | `cidrsubnet(var.vpc_cidr, 8, count.index)` in VPC module | Calculates subnet CIDR ranges |

**4. Cross-Resource References** — `aws_cloudwatch_log_group.ecs.name` references the CloudWatch log group created earlier in the same file. This creates a dependency: the task definition waits for the log group.

---

## Chapter 6: Data Sources — Reading Without Creating

Your VPC module uses a **data source**:

```hcl
data "aws_availability_zones" "available" {
  state = "available"
}
```

This doesn't create anything. It **queries** AWS to find out which availability zones are available in your region. You then use the results:

```hcl
resource "aws_subnet" "public" {
  count             = 2
  availability_zone = data.aws_availability_zones.available.names[count.index]
  # count.index=0 → "us-east-1a"
  # count.index=1 → "us-east-1b"
}
```

Your IAM module also uses a data source for policy documents:

```hcl
data "aws_iam_policy_document" "ecs_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}
```

This doesn't create a policy — it **generates a JSON policy document** in Terraform's memory. The generated JSON is then consumed by the role:

```hcl
resource "aws_iam_role" "ecs_task_role" {
  name               = "EcsS3ReadRole"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume_role.json
}
```

> [!TIP]
> **Why use `aws_iam_policy_document` instead of writing raw JSON?** Three reasons: (1) Terraform validates the policy at `plan` time — typos are caught before apply. (2) You can interpolate variables into it. (3) It's readable HCL instead of escaped JSON strings.

---

## Chapter 7: Looping with `count`

Your VPC module creates 2 subnets without writing the block twice:

```hcl
resource "aws_subnet" "public" {
  count = 2

  vpc_id            = aws_vpc.this.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, count.index)     # "10.0.0.0/24", "10.0.1.0/24"
  availability_zone = data.aws_availability_zones.available.names[count.index]  # "us-east-1a", "us-east-1b"

  tags = {
    Name = "${var.project_name}-public-${count.index + 1}"         # "ml-api-public-1", "ml-api-public-2"
  }
}
```

When `count = 2`, Terraform creates:
- `aws_subnet.public[0]` — first subnet
- `aws_subnet.public[1]` — second subnet

`count.index` gives you the current iteration number (0-based).

To reference these subnets later, you use the **splat expression** `[*]`:

```hcl
# In outputs.tf
output "public_subnet_ids" {
  value = aws_subnet.public[*].id     # Returns a list: ["subnet-abc", "subnet-def"]
}
```

The `[*]` syntax means "give me this attribute from ALL instances".

---

## Chapter 8: State — Terraform's Memory

### What is State?

When you run `terraform apply`, Terraform creates resources in AWS. But how does it know what it already created? How does it know what to update vs. create vs. delete?

The answer: **state**.

After every `apply`, Terraform writes a file called `terraform.tfstate`. This JSON file is a snapshot of everything Terraform manages — resource IDs, attributes, dependencies, everything.

```
terraform.tfstate = "Here's what I created last time and what AWS told me about each resource"
```

### The State Lifecycle

```mermaid
sequenceDiagram
    participant You
    participant Terraform
    participant State as terraform.tfstate
    participant AWS

    You->>Terraform: terraform plan
    Terraform->>State: Read last known state
    Terraform->>AWS: Refresh — query real state of each resource
    Terraform->>Terraform: Compare (code vs. real state)
    Terraform->>You: Show plan (what will change)

    You->>Terraform: terraform apply
    Terraform->>AWS: Create/update/delete resources
    AWS->>Terraform: Return new resource IDs & attributes
    Terraform->>State: Write updated state
    Terraform->>You: Apply complete!
```

### Why State Matters

| Operation | Without State | With State |
|-----------|--------------|------------|
| `terraform apply` (2nd time) | Creates duplicates! | Knows what exists, only changes diffs |
| `terraform destroy` | Doesn't know what to delete | Deletes exactly what it created |
| Rename a resource in code | Creates new + orphans old | Detects the rename (with `moved` block) |

### Local vs. Remote State

Your project currently uses **local state** — the `terraform.tfstate` file sits in your project directory.

Your [backend.tf](file:///c:/Users/ashwi/practice/ashes-to-glory/foundation/terraform/backend.tf) has a commented-out **remote backend**:

```hcl
# terraform {
#   backend "s3" {
#     bucket         = "your-terraform-state-bucket"
#     key            = "ml-api/terraform.tfstate"
#     region         = "us-east-1"
#     dynamodb_table = "terraform-lock"
#     encrypt        = true
#   }
# }
```

> [!WARNING]
> **Never commit `terraform.tfstate` to Git.** It often contains sensitive data (database passwords, secret ARNs, etc.). For solo projects, local state is fine. For teams, always use a remote backend (S3 + DynamoDB) so the state is shared and locked. The DynamoDB table provides **state locking** — preventing two people from running `apply` simultaneously and corrupting the state.

---

## Chapter 9: The Module Contract Pattern

Your codebase follows a professional pattern I call the **Module Contract**. Each module is a self-contained unit with a clear interface. Let's trace a complete data flow through your system.

### The Data Flow: How `s3_bucket_arn` Travels Through 4 Files

```mermaid
graph LR
    A["modules/s3/main.tf<br/><code>resource aws_s3_bucket</code>"] -->|".arn attribute"| B["modules/s3/outputs.tf<br/><code>output bucket_arn</code>"]
    B -->|"module.s3.bucket_arn"| C["root main.tf<br/><code>module iam { s3_bucket_arn = ... }</code>"]
    C -->|"var.s3_bucket_arn"| D["modules/iam/variables.tf<br/><code>variable s3_bucket_arn</code>"]
    D -->|"var.s3_bucket_arn"| E["modules/iam/main.tf<br/><code>resources = [var.s3_bucket_arn]</code>"]

    style A fill:#2d333b,stroke:#a371f7,color:#fff
    style B fill:#2d333b,stroke:#3fb950,color:#fff
    style C fill:#2d333b,stroke:#58a6ff,color:#fff
    style D fill:#2d333b,stroke:#d29922,color:#fff
    style E fill:#2d333b,stroke:#f0883e,color:#fff
```

**Step 1** — S3 module creates the bucket → AWS returns the ARN (`arn:aws:s3:::model-weights-and-general-purpose`)

**Step 2** — S3 module outputs the ARN:
```hcl
# modules/s3/outputs.tf
output "bucket_arn" {
  value = aws_s3_bucket.model_artifacts.arn
}
```

**Step 3** — Root module reads the output and passes it to IAM:
```hcl
# root main.tf
module "iam" {
  source        = "./modules/iam"
  s3_bucket_arn = module.s3.bucket_arn      # ← connects S3 output to IAM input
}
```

**Step 4** — IAM module receives it as a variable:
```hcl
# modules/iam/variables.tf
variable "s3_bucket_arn" {
  description = "ARN of the S3 bucket for scoped IAM policy"
  type        = string
}
```

**Step 5** — IAM module uses it in the policy:
```hcl
# modules/iam/main.tf
resources = [
  var.s3_bucket_arn,           # "arn:aws:s3:::model-weights-and-general-purpose"
  "${var.s3_bucket_arn}/*",    # "arn:aws:s3:::model-weights-and-general-purpose/*"
]
```

> [!IMPORTANT]
> **This is the #1 pattern that separates junior from senior Terraform engineers.** Modules should NEVER hardcode values that come from other modules. Data always flows: `resource attribute → output → module call → variable → resource argument`. The root module is the **wiring layer** — it connects outputs to inputs. The child modules never know about each other.

---

## Chapter 10: The Plan → Apply Workflow

### The Three Commands You'll Use Daily

**1. `terraform init`** — Run once per project (or after adding providers/modules)
```
Downloads the AWS provider plugin
Initializes the backend (state storage)
Downloads any external modules
```

**2. `terraform plan`** — Preview what will happen (read-only, safe)
```
Reads your .tf files
Reads the current state
Queries AWS for real resource status
Shows you: "Here's what I would create/update/delete"
```

**3. `terraform apply`** — Execute the changes (destructive!)
```
Runs a plan first
Asks for confirmation
Makes the API calls to AWS
Updates the state file
```

### Reading a Plan Output

When you ran `terraform apply`, you saw output like this:
```
module.s3.aws_s3_bucket.model_artifacts: Creating...
module.vpc.aws_vpc.this: Creating...
module.ecr.aws_ecr_repository.this: Creating...
```

The symbols in a plan mean:

| Symbol | Color | Meaning |
|--------|-------|---------|
| `+` | Green | **Create** — new resource |
| `~` | Yellow | **Update in-place** — modify existing resource |
| `-/+` | Red/Green | **Replace** — destroy and recreate (forced replacement) |
| `-` | Red | **Destroy** — delete resource |

### `terraform destroy` — The Nuclear Option

```bash
terraform destroy
```

This deletes **everything** Terraform manages. It reads the state file and systematically removes every resource in reverse dependency order. You used it to clean up your infrastructure.

---

## Chapter 11: Your Complete Module Map

Here is your entire Terraform codebase mapped out as a system:

```
foundation/terraform/
│
├── providers.tf          ← "Talk to AWS, in us-east-1, using provider v5.x"
├── backend.tf            ← "Store state locally (remote S3 commented out)"
├── variables.tf          ← "These are the knobs for the whole project"
├── terraform.tfvars      ← "Here are the actual values for those knobs"
├── main.tf               ← "Wire all 7 modules together"
├── outputs.tf            ← "Print these URLs/names after apply"
│
└── modules/
    ├── s3/               ← Bucket + versioning + encryption + file upload
    │   ├── main.tf           4 resources
    │   ├── variables.tf      3 inputs:  bucket_name, project_name, model_file_path
    │   └── outputs.tf        2 outputs: bucket_name, bucket_arn
    │
    ├── iam/              ← Task role (S3 access) + Execution role (ECR/CW access)
    │   ├── main.tf           1 data source + 4 resources
    │   ├── variables.tf      2 inputs:  project_name, s3_bucket_arn
    │   └── outputs.tf        2 outputs: task_role_arn, execution_role_arn
    │
    ├── ecr/              ← Docker image registry + lifecycle policy
    │   ├── main.tf           2 resources
    │   ├── variables.tf      2 inputs:  repository_name, project_name
    │   └── outputs.tf        3 outputs: repository_url, repository_arn, repository_name
    │
    ├── vpc/              ← VPC + 2 public subnets + IGW + route table
    │   ├── main.tf           1 data source + 5 resources
    │   ├── variables.tf      2 inputs:  project_name, vpc_cidr
    │   └── outputs.tf        3 outputs: vpc_id, vpc_cidr_block, public_subnet_ids
    │
    ├── alb/              ← Internal ALB + target group + listener + security group
    │   ├── main.tf           4 resources
    │   ├── variables.tf      4 inputs:  project_name, vpc_id, vpc_cidr_block, subnet_ids
    │   └── outputs.tf        5 outputs: alb_arn, dns_name, target_group_arn, listener_arn, security_group_id
    │
    ├── ecs/              ← Cluster + task def + service + security group + log group
    │   ├── main.tf           5 resources
    │   ├── variables.tf      12 inputs: (everything — this module consumes from all others)
    │   └── outputs.tf        3 outputs: cluster_name, service_name, task_definition_arn
    │
    └── api_gateway/      ← HTTP API + VPC Link + integration + route + stage
        ├── main.tf           6 resources
        ├── variables.tf      5 inputs:  project_name, vpc_id, vpc_cidr_block, subnet_ids, alb_listener_arn
        └── outputs.tf        2 outputs: api_endpoint, api_id
```

**Total:** 7 modules, 21 `.tf` files, ~32 resources, 1 production ML API.

---

## Chapter 12: Production Best Practices

As a Staff Engineer, here's what I'd look for in a code review of your Terraform:

### ✅ What Your Codebase Does Right

| Practice | Where You Do It |
|----------|----------------|
| **Modular architecture** | 7 focused modules, each with a single responsibility |
| **Least-privilege IAM** | S3 policy scoped to specific bucket ARN, not `*` |
| **Data source for assume role policy** | `aws_iam_policy_document` instead of inline JSON |
| **Consistent tagging** | Every resource tagged with `Project` and `Name` |
| **Provider version pinning** | `~> 5.0` prevents breaking upgrades |
| **Terraform version pinning** | `>= 1.5.0` ensures feature compatibility |
| **outputs for cross-module communication** | Clean data flow through the module contract |
| **Lifecycle policy on ECR** | Keeps only last 10 images to control costs |
| **S3 versioning + encryption** | Defense in depth for model artifacts |
| **`force_destroy = true`** | Allows `terraform destroy` to clean up non-empty buckets |

### 🔧 What a Staff Engineer Would Improve

| Area | Current | Recommended |
|------|---------|-------------|
| **State** | Local `terraform.tfstate` | Remote S3 backend with DynamoDB locking |
| **Sensitive outputs** | None marked | Mark role ARNs as `sensitive = true` |
| **Variable validation** | None | Add `validation` blocks (e.g., region must match `us-east-*`) |
| **Environments** | Single env | Separate state per environment using workspaces or directory structure |
| **CI/CD** | Manual `apply` | GitHub Actions: `plan` on PR, `apply` on merge |

---

## Chapter 13: Essential Commands Cheat Sheet

| Command | What It Does | When to Use |
|---------|-------------|-------------|
| `terraform init` | Download providers, init backend | First time, or after adding modules |
| `terraform plan` | Preview changes (dry run) | Before every apply |
| `terraform apply` | Create/update infrastructure | When you're ready to deploy |
| `terraform destroy` | Delete all managed resources | Cleanup / teardown |
| `terraform fmt` | Auto-format all `.tf` files | Before every commit |
| `terraform validate` | Check syntax without AWS access | Quick sanity check |
| `terraform output` | Show outputs without re-applying | Get URLs, ARNs, etc. |
| `terraform state list` | List all resources in state | Debugging |
| `terraform state show <resource>` | Show details of one resource | Debugging |
| `terraform import <resource> <id>` | Import existing AWS resource into state | Adopting manual resources |
| `terraform graph` | Generate dependency graph (DOT format) | Understanding dependencies |

---

## Chapter 14: The Mental Model Summary

```
┌──────────────────────────────────────────────────────────────┐
│                    YOU WRITE .tf FILES                        │
│                                                              │
│   variables.tf  →  "What inputs do I accept?"                │
│   main.tf       →  "What resources do I create?"             │
│   outputs.tf    →  "What values do I expose?"                │
│   providers.tf  →  "Which cloud am I targeting?"             │
│   backend.tf    →  "Where do I store my memory?"             │
│   *.tfvars      →  "Here are the actual input values"        │
└──────────────────────┬───────────────────────────────────────┘
                       │
                       ▼
┌──────────────────────────────────────────────────────────────┐
│                  TERRAFORM ENGINE                             │
│                                                              │
│   1. Parse all .tf files                                     │
│   2. Build dependency graph                                  │
│   3. Read current state                                      │
│   4. Diff (desired state vs actual state)                    │
│   5. Generate plan                                           │
│   6. Execute plan (on apply)                                 │
│   7. Update state                                            │
└──────────────────────┬───────────────────────────────────────┘
                       │
                       ▼
┌──────────────────────────────────────────────────────────────┐
│                    AWS CLOUD                                  │
│                                                              │
│   Real resources are created, updated, or destroyed          │
│   via AWS API calls made by the provider plugin              │
└──────────────────────────────────────────────────────────────┘
```

**That's it.** Everything in Terraform is a variation of:
1. **Declare** what you want (resources, modules)
2. **Parameterize** it (variables)
3. **Connect** things together (references, outputs)
4. **Let Terraform figure out** the order, the API calls, and the state tracking

You now have the complete mental framework. The rest is learning specific AWS resource types — and you do that by reading the [Terraform AWS Provider docs](https://registry.terraform.io/providers/hashicorp/aws/latest/docs) as you need them.
