variable "bucket_name" {
  description = "S3 bucket name"
  type        = string
}

variable "project_name" {
  description = "Project name for tagging"
  type        = string
}

variable "model_file_path" {
  description = "Local path to the model artifact file to upload"
  type        = string
}
