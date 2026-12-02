env                     = "desarrollo"
branch                  = "desarrollo"
vpc_cidr                = "10.10.0.0/16"
require_manual_approval = false
ecs_desired_count       = 1

# Llenar con tus datos (no son secretos):
github_repo           = "AxelYeray/devops-exam"
github_connection_arn = "arn:aws:codeconnections:us-east-2:123456789012:connection/REEMPLAZAR"

# Opcional HTTPS (dejar vacío para usar solo el DNS del ALB):
domain_name    = ""
hosted_zone_id = ""
