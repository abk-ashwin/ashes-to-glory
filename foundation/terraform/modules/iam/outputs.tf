output "task_role_arn" {
  description = "ARN of the ECS task role (S3 read access)"
  value       = aws_iam_role.ecs_task_role.arn
}

output "execution_role_arn" {
  description = "ARN of the ECS execution role (ECR pull + CloudWatch)"
  value       = aws_iam_role.ecs_execution_role.arn
}
