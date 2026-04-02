#!/bin/bash
# ─────────────────────────────────────────────────────────────
# Build and Push Docker Image to Amazon ECR
# ─────────────────────────────────────────────────────────────
# Usage:
#   ./scripts/build_and_push.sh [IMAGE_TAG]
#   ./scripts/build_and_push.sh 0.0.2
# ─────────────────────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# Configuration
AWS_REGION="${AWS_REGION:-us-east-1}"
IMAGE_TAG="${1:-0.0.1}"
ECR_REPO="containerized-models"

echo "══════════════════════════════════════════════════════════"
echo "  Build & Push to ECR"
echo "══════════════════════════════════════════════════════════"

# Get AWS Account ID
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
ECR_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${ECR_REPO}"

echo "  Account ID : ${AWS_ACCOUNT_ID}"
echo "  Region     : ${AWS_REGION}"
echo "  ECR URI    : ${ECR_URI}"
echo "  Image Tag  : ${IMAGE_TAG}"
echo "══════════════════════════════════════════════════════════"

# Step 1: Authenticate Docker to ECR
echo ""
echo "→ Authenticating Docker to ECR..."
aws ecr get-login-password --region "${AWS_REGION}" \
  | docker login --username AWS --password-stdin \
    "${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"

# Step 2: Build the Docker image
echo ""
echo "→ Building Docker image..."
docker build -t "${ECR_REPO}" "${PROJECT_ROOT}/app"

# Step 3: Tag the image
echo ""
echo "→ Tagging image as ${ECR_URI}:${IMAGE_TAG}..."
docker tag "${ECR_REPO}:latest" "${ECR_URI}:${IMAGE_TAG}"

# Step 4: Push to ECR
echo ""
echo "→ Pushing image to ECR..."
docker push "${ECR_URI}:${IMAGE_TAG}"

echo ""
echo "══════════════════════════════════════════════════════════"
echo "  ✓ Successfully pushed ${ECR_URI}:${IMAGE_TAG}"
echo "══════════════════════════════════════════════════════════"
