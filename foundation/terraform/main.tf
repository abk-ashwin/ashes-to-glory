# ─────────────────────────────────────────────────────────────
# Root Module — Orchestrates all infrastructure modules
# ─────────────────────────────────────────────────────────────
# Dependency order:
#   S3 → IAM → ECR → VPC → ALB → ECS → API Gateway
# ─────────────────────────────────────────────────────────────

# ── Phase 2: S3 (Model Artifact Storage) ──
module "s3" {
  source = "./modules/s3"

  bucket_name     = var.s3_bucket_name
  project_name    = var.project_name
  model_file_path = "${path.module}/../model-artifacts/message.txt"
}

# ── Phase 2: IAM (Least Privilege Roles) ──
module "iam" {
  source = "./modules/iam"

  project_name  = var.project_name
  s3_bucket_arn = module.s3.bucket_arn
}

# ── Phase 3: ECR (Container Registry) ──
module "ecr" {
  source = "./modules/ecr"

  repository_name = var.ecr_repo_name
  project_name    = var.project_name
}

# ── Phase 4: VPC (Networking) ──
module "vpc" {
  source = "./modules/vpc"

  project_name = var.project_name
}

# ── Phase 4: ALB (Internal Load Balancer) ──
module "alb" {
  source = "./modules/alb"

  project_name   = var.project_name
  vpc_id         = module.vpc.vpc_id
  vpc_cidr_block = module.vpc.vpc_cidr_block
  subnet_ids     = module.vpc.public_subnet_ids
}

# ── Phase 5: ECS (Fargate Compute) ──
module "ecs" {
  source = "./modules/ecs"

  project_name          = var.project_name
  aws_region            = var.aws_region
  vpc_id                = module.vpc.vpc_id
  subnet_ids            = module.vpc.public_subnet_ids
  alb_security_group_id = module.alb.security_group_id
  target_group_arn      = module.alb.target_group_arn
  task_role_arn         = module.iam.task_role_arn
  execution_role_arn    = module.iam.execution_role_arn
  ecr_repository_url    = module.ecr.repository_url
  image_tag             = var.image_tag
  s3_bucket_name        = module.s3.bucket_name
  container_cpu         = var.container_cpu
  container_memory      = var.container_memory

  depends_on = [module.alb]
}

# ── Phase 6: API Gateway (Public Front Door) ──
module "api_gateway" {
  source = "./modules/api_gateway"

  project_name     = var.project_name
  vpc_id           = module.vpc.vpc_id
  vpc_cidr_block   = module.vpc.vpc_cidr_block
  subnet_ids       = module.vpc.public_subnet_ids
  alb_listener_arn = module.alb.listener_arn
}
