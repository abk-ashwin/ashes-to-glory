# ─────────────────────────────────────────────────────────────
# Remote State Backend (Optional)
# ─────────────────────────────────────────────────────────────
# Uncomment and configure to store Terraform state in S3.
# You must first create the S3 bucket and DynamoDB table manually.
#
# terraform {
#   backend "s3" {
#     bucket         = "your-terraform-state-bucket"
#     key            = "ml-api/terraform.tfstate"
#     region         = "us-east-1"
#     dynamodb_table = "terraform-lock"
#     encrypt        = true
#   }
# }
