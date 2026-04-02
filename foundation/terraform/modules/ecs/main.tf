# ─────────────────────────────────────────────────────────────
# ECS Cluster, Task Definition, Service
# ─────────────────────────────────────────────────────────────

# ── CloudWatch Log Group ──
resource "aws_cloudwatch_log_group" "ecs" {
  name              = "/ecs/${var.project_name}"
  retention_in_days = 30

  tags = {
    Project = var.project_name
  }
}

# ── ECS Cluster ──
resource "aws_ecs_cluster" "this" {
  name = "ml-serving-cluster"

  tags = {
    Name    = "ml-serving-cluster"
    Project = var.project_name
  }
}

# ── ECS Container Security Group ──
resource "aws_security_group" "ecs" {
  name        = "ecs-container-sg"
  description = "Allow HTTP from ALB only"
  vpc_id      = var.vpc_id

  ingress {
    description     = "HTTP from ALB"
    from_port       = 80
    to_port         = 80
    protocol        = "tcp"
    security_groups = [var.alb_security_group_id]
  }

  egress {
    description = "Allow all outbound (ECR pull, S3 access)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name    = "${var.project_name}-ecs-sg"
    Project = var.project_name
  }
}

# ── Task Definition ──
resource "aws_ecs_task_definition" "this" {
  family                   = "ml-api-task"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.container_cpu
  memory                   = var.container_memory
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

  tags = {
    Project = var.project_name
  }
}

# ── ECS Service ──
resource "aws_ecs_service" "this" {
  name            = "${var.project_name}-service"
  cluster         = aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.this.arn
  desired_count   = 1
  launch_type     = "FARGATE"

  # Grace period: ignore ALB health check failures during startup
  # while the container downloads model artifacts from S3
  health_check_grace_period_seconds = 120

  network_configuration {
    subnets          = var.subnet_ids
    security_groups  = [aws_security_group.ecs.id]
    assign_public_ip = true # Required for Fargate in public subnets to pull ECR images
  }

  load_balancer {
    target_group_arn = var.target_group_arn
    container_name   = "dummy-api-container"
    container_port   = 80
  }

  tags = {
    Project = var.project_name
  }
}
