# terraform init -reconfigure -backend-config=backend/prod.hcl
bucket = "comercio-tfstate-123456789012-us-east-2" # output state_bucket de infra/bootstrap
key    = "comercio/prod/terraform.tfstate"
region = "us-east-2"
