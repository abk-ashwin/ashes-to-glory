variable "project_name" {
  description = "Project name for resource naming"
  type        = string
}

variable "vpc_id" {
  description = "VPC ID"
  type        = string
}

variable "vpc_cidr_block" {
  description = "VPC CIDR block for security group rules"
  type        = string
}

variable "subnet_ids" {
  description = "Subnet IDs for the VPC Link"
  type        = list(string)
}

variable "alb_listener_arn" {
  description = "ARN of the ALB HTTP listener"
  type        = string
}
