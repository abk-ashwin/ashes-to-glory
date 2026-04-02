#!/bin/bash
# ─────────────────────────────────────────────────────────────
# Full Deployment Orchestrator
# ─────────────────────────────────────────────────────────────
# Deploys infrastructure via Terraform, builds & pushes Docker
# image, then forces ECS service redeployment.
#
# Usage:
#   ./scripts/deploy.sh [IMAGE_TAG]
#   ./scripts/deploy.sh 0.0.2
# ─────────────────────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
TERRAFORM_DIR="${PROJECT_ROOT}/terraform"

IMAGE_TAG="${1:-0.0.1}"
AWS_REGION="${AWS_REGION:-us-east-1}"

echo "══════════════════════════════════════════════════════════"
echo "  Full Deployment Pipeline"
echo "  Image Tag: ${IMAGE_TAG}"
echo "══════════════════════════════════════════════════════════"

# ── Step 1: Terraform Init & Apply (Infrastructure) ──
echo ""
echo "─── Step 1/4: Terraform Init ───"
cd "${TERRAFORM_DIR}"
terraform init

echo ""
echo "─── Step 2/4: Terraform Apply ───"
terraform apply -auto-approve -var="image_tag=${IMAGE_TAG}"

# ── Step 2: Build & Push Docker Image ──
echo ""
echo "─── Step 3/4: Build & Push Docker Image ───"
bash "${SCRIPT_DIR}/build_and_push.sh" "${IMAGE_TAG}"

# ── Step 3: Force ECS Redeployment ──
echo ""
echo "─── Step 4/4: Force ECS Service Redeployment ───"
ECS_CLUSTER=$(terraform output -raw ecs_cluster_name)
ECS_SERVICE=$(terraform output -raw ecs_service_name)

aws ecs update-service \
  --cluster "${ECS_CLUSTER}" \
  --service "${ECS_SERVICE}" \
  --force-new-deployment \
  --region "${AWS_REGION}" \
  --no-cli-pager

echo ""
echo "══════════════════════════════════════════════════════════"
echo "  ✓ Deployment Complete!"
echo ""
echo "  API Gateway URL:"
terraform output -raw api_gateway_invoke_url
echo ""
echo "══════════════════════════════════════════════════════════"
