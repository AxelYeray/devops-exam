env                     = "prod"
branch                  = "prod"
vpc_cidr                = "10.30.0.0/16"
require_manual_approval = true
ecs_desired_count       = 2

# Llenar con tus datos (no son secretos):
github_repo           = "AxelYeray/devops-exam"
github_connection_arn = "arn:aws:codeconnections:us-east-1:123456789012:connection/REEMPLAZAR"

# Opcional HTTPS (dejar vacío para usar solo el DNS del ALB):
domain_name    = ""
hosted_zone_id = ""
