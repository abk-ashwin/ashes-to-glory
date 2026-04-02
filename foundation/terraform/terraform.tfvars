# ─────────────────────────────────────────────────────────────
# Variable Values — Update before running terraform apply
# ─────────────────────────────────────────────────────────────

aws_region     = "us-east-1"
aws_account_id = "<AWS_ACCOUNT_ID>"   # ← Replace with your 12-digit AWS Account ID
project_name   = "ml-api"
s3_bucket_name = "model-weights-and-general-purpose"
ecr_repo_name  = "containerized-models"
image_tag      = "0.0.1"
container_cpu  = 512
container_memory = 1024
