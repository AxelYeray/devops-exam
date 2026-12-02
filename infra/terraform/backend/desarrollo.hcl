# terraform init -reconfigure -backend-config=backend/desarrollo.hcl
bucket = "comercio-tfstate-123456789012-us-east-1" # output state_bucket de infra/bootstrap
key    = "comercio/desarrollo/terraform.tfstate"
region = "us-east-1"
