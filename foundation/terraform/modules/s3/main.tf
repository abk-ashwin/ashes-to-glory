# ─────────────────────────────────────────────────────────────
# S3 Bucket for Model Artifacts
# ─────────────────────────────────────────────────────────────

resource "aws_s3_bucket" "model_artifacts" {
  bucket        = var.bucket_name
  force_destroy = true

  tags = {
    Name    = var.bucket_name
    Project = var.project_name
  }
}

resource "aws_s3_bucket_versioning" "model_artifacts" {
  bucket = aws_s3_bucket.model_artifacts.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "model_artifacts" {
  bucket = aws_s3_bucket.model_artifacts.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "model_artifacts" {
  bucket = aws_s3_bucket.model_artifacts.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "model_file" {
  bucket = aws_s3_bucket.model_artifacts.id
  key    = "message.txt"
  source = var.model_file_path
  etag   = filemd5(var.model_file_path)

  tags = {
    Project = var.project_name
  }
}
