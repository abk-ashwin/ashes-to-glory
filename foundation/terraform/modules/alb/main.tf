# ─────────────────────────────────────────────────────────────
# Application Load Balancer (Internal)
# ─────────────────────────────────────────────────────────────
# The ALB is INTERNAL — only reachable via VPC Link from API Gateway.
# This is the AWS-recommended production pattern:
#   Client → API Gateway → VPC Link → Internal ALB → ECS
# ─────────────────────────────────────────────────────────────

# ── ALB Security Group ──
resource "aws_security_group" "alb" {
  name        = "alb-internal-sg"
  description = "Allow HTTP from within VPC (VPC Link traffic)"
  vpc_id      = var.vpc_id

  ingress {
    description = "HTTP from VPC (API Gateway VPC Link)"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr_block]
  }

  egress {
    description = "Allow all outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name    = "${var.project_name}-alb-sg"
    Project = var.project_name
  }
}

# ── Application Load Balancer ──
resource "aws_lb" "this" {
  name               = "${var.project_name}-alb"
  internal           = true
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = var.subnet_ids

  tags = {
    Name    = "${var.project_name}-alb"
    Project = var.project_name
  }
}

# ── Target Group (IP-based for Fargate) ──
resource "aws_lb_target_group" "this" {
  name        = "${var.project_name}-tg"
  port        = 80
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "ip"

  health_check {
    enabled             = true
    path                = "/health"
    port                = "traffic-port"
    protocol            = "HTTP"
    healthy_threshold   = 3
    unhealthy_threshold = 3
    timeout             = 10
    interval            = 30
    matcher             = "200"
  }

  tags = {
    Name    = "${var.project_name}-tg"
    Project = var.project_name
  }
}

# ── Listener: HTTP:80 → forward to target group ──
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }
}
