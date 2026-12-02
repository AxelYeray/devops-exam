data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  name       = "${var.project}-${var.env}"
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
  azs        = slice(data.aws_availability_zones.available.names, 0, 2)
  https      = var.domain_name != ""

  ecs_container_name = "app-ecs"
  ecs_base_path      = "/ecs"
  lambda_base_path   = "/lambda"
}
