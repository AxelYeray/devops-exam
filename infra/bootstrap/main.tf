# Bootstrap: recursos compartidos que se crean UNA sola vez (estado local).
#  - Bucket S3 para el estado remoto de Terraform (versionado + cifrado + sin acceso público).
#    El bloqueo usa el lockfile nativo de S3 (use_lockfile = true, Terraform >= 1.10),
#    así que ya no hace falta tabla DynamoDB.
#  - Conexión de CodeConnections con GitHub (la usan los pipelines de los 3 ambientes).
#    Queda en estado PENDING: hay que autorizarla una vez en la consola (ver README).

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

variable "region" {
  type    = string
  default = "us-east-2"
}

variable "project" {
  type    = string
  default = "comercio"
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { Project = var.project, ManagedBy = "terraform", Stack = "bootstrap" }
  }
}

data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "tfstate" {
  bucket = "${var.project}-tfstate-${data.aws_caller_identity.current.account_id}-${var.region}"
  # Protección: no se borra el estado por accidente.
  lifecycle { prevent_destroy = true }
}

resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket                  = aws_s3_bucket.tfstate.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_codeconnections_connection" "github" {
  name          = "${var.project}-github"
  provider_type = "GitHub"
}

output "state_bucket" {
  value = aws_s3_bucket.tfstate.bucket
}

output "github_connection_arn" {
  value = aws_codeconnections_connection.github.arn
}

output "siguiente_paso" {
  value = "Autoriza la conexión en Consola > Developer Tools > Settings > Connections > ${aws_codeconnections_connection.github.name} > Update pending connection"
}
