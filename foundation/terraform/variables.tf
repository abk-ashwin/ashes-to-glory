# ─────────────────────────────────────────────────────────────
# Input Variables
# ─────────────────────────────────────────────────────────────

variable "aws_region" {
  description = "AWS region for all resources"
  type        = string
  default     = "us-east-1"
}

variable "aws_account_id" {
  description = "AWS Account ID (used for ECR image URI)"
  type        = string
}

variable "project_name" {
  description = "Project name used for resource naming and tagging"
  type        = string
  default     = "ml-api"
}

variable "s3_bucket_name" {
  description = "S3 bucket name for model artifacts"
  type        = string
  default     = "model-weights-and-general-purpose"
}

variable "ecr_repo_name" {
  description = "ECR repository name"
  type        = string
  default     = "containerized-models"
}

variable "image_tag" {
  description = "Docker image tag to deploy"
  type        = string
  default     = "0.0.1"
}

variable "container_cpu" {
  description = "Fargate task CPU units (1 vCPU = 1024)"
  type        = number
  default     = 512
}

variable "container_memory" {
  description = "Fargate task memory in MiB"
  type        = number
  default     = 1024
}
