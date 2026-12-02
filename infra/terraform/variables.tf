variable "region" {
  type    = string
  default = "us-east-1"
}

variable "project" {
  type    = string
  default = "comercio"
}

variable "env" {
  description = "Ambiente; también es el nombre de la rama que lo despliega."
  type        = string
  validation {
    condition     = contains(["desarrollo", "qa", "prod"], var.env)
    error_message = "env debe ser desarrollo, qa o prod."
  }
}

variable "vpc_cidr" {
  type    = string
  default = "10.10.0.0/16"
}

# ---------- Repositorio / CI-CD ----------
variable "github_repo" {
  description = "Repositorio en formato usuario/repo"
  type        = string
}

variable "branch" {
  description = "Rama que dispara los pipelines de este ambiente"
  type        = string
}

variable "github_connection_arn" {
  description = "ARN de la conexión CodeConnections (sale de infra/bootstrap)"
  type        = string
}

variable "require_manual_approval" {
  description = "Agrega una etapa de aprobación manual antes de Deploy (prod)"
  type        = bool
  default     = false
}

variable "codebuild_image" {
  type    = string
  default = "aws/codebuild/amazonlinux-x86_64-standard:5.0"
}

# ---------- ECS ----------
variable "container_port" {
  type    = number
  default = 3000
}

variable "ecs_cpu" {
  type    = number
  default = 256
}

variable "ecs_memory" {
  type    = number
  default = 512
}

variable "ecs_desired_count" {
  type    = number
  default = 1
}

# ---------- Lambda ----------
variable "lambda_runtime" {
  description = "Runtime GA más reciente de Node.js en Lambda (nodejs26.x sigue en preview)"
  type        = string
  default     = "nodejs24.x"
}

# ---------- Dominio (opcional) ----------
variable "domain_name" {
  description = "FQDN, ej. dev.api.midominio.com. Vacío = solo HTTP con el DNS del ALB."
  type        = string
  default     = ""
}

variable "hosted_zone_id" {
  description = "ID de la hosted zone de Route 53 donde vive domain_name"
  type        = string
  default     = ""
}

variable "log_retention_days" {
  type    = number
  default = 14
}
