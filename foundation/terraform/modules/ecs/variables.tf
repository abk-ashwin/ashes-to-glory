variable "project_name" {
  description = "Project name for resource naming"
  type        = string
}

variable "aws_region" {
  description = "AWS region for CloudWatch logs"
  type        = string
}

variable "vpc_id" {
  description = "VPC ID"
  type        = string
}

variable "subnet_ids" {
  description = "Subnet IDs for ECS tasks"
  type        = list(string)
}

variable "alb_security_group_id" {
  description = "ALB security group ID (for ECS ingress rule source)"
  type        = string
}

variable "target_group_arn" {
  description = "ALB target group ARN"
  type        = string
}

variable "task_role_arn" {
  description = "ECS task role ARN (S3 access)"
  type        = string
}

variable "execution_role_arn" {
  description = "ECS execution role ARN (ECR pull + CloudWatch)"
  type        = string
}

variable "ecr_repository_url" {
  description = "ECR repository URL"
  type        = string
}

variable "image_tag" {
  description = "Docker image tag to deploy"
  type        = string
}

variable "s3_bucket_name" {
  description = "S3 bucket name (passed as env var to container)"
  type        = string
}

variable "container_cpu" {
  description = "CPU units for the task"
  type        = number
}

variable "container_memory" {
  description = "Memory in MiB for the task"
  type        = number
}
