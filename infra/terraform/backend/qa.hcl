# terraform init -reconfigure -backend-config=backend/qa.hcl
bucket = "comercio-tfstate-123456789012-us-east-1" # output state_bucket de infra/bootstrap
key    = "comercio/qa/terraform.tfstate"
region = "us-east-1"
