# ─────────────────────────────────────────────────────────────
# Outputs
# ─────────────────────────────────────────────────────────────

output "api_gateway_invoke_url" {
  description = "API Gateway invoke URL — your public endpoint"
  value       = "${module.api_gateway.api_endpoint}/predict"
}

output "api_gateway_base_url" {
  description = "API Gateway base URL"
  value       = module.api_gateway.api_endpoint
}

output "alb_dns_name" {
  description = "ALB DNS name (internal — not publicly accessible)"
  value       = module.alb.dns_name
}

output "ecr_repository_url" {
  description = "ECR repository URL for Docker push"
  value       = module.ecr.repository_url
}

output "s3_bucket_name" {
  description = "S3 bucket name for model artifacts"
  value       = module.s3.bucket_name
}

output "ecs_cluster_name" {
  description = "ECS cluster name"
  value       = module.ecs.cluster_name
}

output "ecs_service_name" {
  description = "ECS service name"
  value       = module.ecs.service_name
}
