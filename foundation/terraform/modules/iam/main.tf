# ─────────────────────────────────────────────────────────────
# IAM Roles for ECS (Least Privilege)
# ─────────────────────────────────────────────────────────────

# Shared trust policy — allows ECS tasks to assume these roles
data "aws_iam_policy_document" "ecs_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

# ── ECS Task Role (application-level: S3 read access) ────────
resource "aws_iam_role" "ecs_task_role" {
  name               = "EcsS3ReadRole"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume_role.json

  tags = {
    Name    = "EcsS3ReadRole"
    Project = var.project_name
  }
}

# Scoped inline policy — only this specific bucket
data "aws_iam_policy_document" "s3_read" {
  statement {
    sid    = "AllowS3BucketRead"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:ListBucket",
    ]
    resources = [
      var.s3_bucket_arn,
      "${var.s3_bucket_arn}/*",
    ]
  }
}

resource "aws_iam_role_policy" "ecs_task_s3" {
  name   = "ecs-task-s3-read-policy"
  role   = aws_iam_role.ecs_task_role.id
  policy = data.aws_iam_policy_document.s3_read.json
}

# ── ECS Execution Role (infra-level: ECR pull + CloudWatch) ──
resource "aws_iam_role" "ecs_execution_role" {
  name               = "${var.project_name}-ecs-execution-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume_role.json

  tags = {
    Name    = "${var.project_name}-ecs-execution-role"
    Project = var.project_name
  }
}

resource "aws_iam_role_policy_attachment" "ecs_execution" {
  role       = aws_iam_role.ecs_execution_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}
