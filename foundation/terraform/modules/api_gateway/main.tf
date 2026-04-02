# ─────────────────────────────────────────────────────────────
# Amazon API Gateway (HTTP API) + VPC Link
# ─────────────────────────────────────────────────────────────
# Architecture: Client → API Gateway → VPC Link → Internal ALB → ECS
#
# WHY VPC LINK (vs direct HTTP integration):
#   1. Traffic stays within AWS network — lower latency, more secure
#   2. ALB is internal — not directly accessible from internet
#   3. API Gateway is the SOLE public entry point (single front door)
#   4. No risk of clients bypassing API Gateway to hit ALB directly
#   5. AWS-recommended pattern for production workloads
# ─────────────────────────────────────────────────────────────

# ── VPC Link Security Group ──
resource "aws_security_group" "vpc_link" {
  name        = "${var.project_name}-vpc-link-sg"
  description = "Security group for API Gateway VPC Link"
  vpc_id      = var.vpc_id

  egress {
    description = "Allow outbound HTTP to ALB within VPC"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr_block]
  }

  tags = {
    Name    = "${var.project_name}-vpc-link-sg"
    Project = var.project_name
  }
}

# ── VPC Link ──
resource "aws_apigatewayv2_vpc_link" "this" {
  name               = "${var.project_name}-vpc-link"
  security_group_ids = [aws_security_group.vpc_link.id]
  subnet_ids         = var.subnet_ids

  tags = {
    Name    = "${var.project_name}-vpc-link"
    Project = var.project_name
  }
}

# ── HTTP API ──
resource "aws_apigatewayv2_api" "this" {
  name          = "ml-production-api"
  protocol_type = "HTTP"

  tags = {
    Project = var.project_name
  }
}

# ── Integration: ALB via VPC Link ──
resource "aws_apigatewayv2_integration" "alb" {
  api_id             = aws_apigatewayv2_api.this.id
  integration_type   = "HTTP_PROXY"
  integration_uri    = var.alb_listener_arn
  integration_method = "ANY"
  connection_type    = "VPC_LINK"
  connection_id      = aws_apigatewayv2_vpc_link.this.id
}

# ── Route: GET /predict ──
resource "aws_apigatewayv2_route" "predict" {
  api_id    = aws_apigatewayv2_api.this.id
  route_key = "GET /predict"
  target    = "integrations/${aws_apigatewayv2_integration.alb.id}"
}

# ── Default Stage (auto-deploy) ──
resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.this.id
  name        = "$default"
  auto_deploy = true

  tags = {
    Project = var.project_name
  }
}
