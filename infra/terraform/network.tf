# Red: VPC con 2 subredes públicas en 2 AZ (el ALB exige al menos 2 AZ).
#
# Decisión de costo: las tareas Fargate van en subred pública con IP pública para
# poder descargar la imagen de ECR sin NAT Gateway (~32 USD/mes por AZ).
# NO quedan expuestas: su security group solo acepta el puerto del contenedor
# desde el SG del ALB. En producción real se moverían a subredes privadas con
# NAT o VPC endpoints (ecr.api, ecr.dkr, s3, logs).

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name}-vpc" }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name}-igw" }
}

resource "aws_subnet" "public" {
  count                   = length(local.azs)
  vpc_id                  = aws_vpc.main.id
  cidr_block              = cidrsubnet(var.vpc_cidr, 8, count.index)
  availability_zone       = local.azs[count.index]
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.name}-public-${local.azs[count.index]}" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }
  tags = { Name = "${local.name}-public-rt" }
}

resource "aws_route_table_association" "public" {
  count          = length(aws_subnet.public)
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# ---------------- Security groups (mínimo necesario) ----------------
# | SG   | Dirección | Puerto         | Origen/Destino | Por qué                               |
# | alb  | entrada   | 80             | 0.0.0.0/0      | HTTP público (redirige a 443 si hay dominio) |
# | alb  | entrada   | 443            | 0.0.0.0/0      | HTTPS público (solo si hay dominio)    |
# | alb  | salida    | container_port | SG ecs         | El ALB solo habla con las tareas       |
# | ecs  | entrada   | container_port | SG alb         | Nadie más llega al contenedor          |
# | ecs  | salida    | 443            | 0.0.0.0/0      | Pull de ECR/S3 y envío a CloudWatch    |
# Lambda no usa SG: no está en la VPC y el ALB la invoca por la API de Lambda.

resource "aws_security_group" "alb" {
  name        = "${local.name}-alb"
  description = "ALB publico"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-alb" }
}

resource "aws_security_group" "ecs" {
  name        = "${local.name}-ecs"
  description = "Tareas ECS: solo desde el ALB"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-ecs" }
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTP desde Internet"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_ingress_rule" "alb_https" {
  count             = local.https ? 1 : 0
  security_group_id = aws_security_group.alb.id
  description       = "HTTPS desde Internet"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "alb_to_ecs" {
  security_group_id            = aws_security_group.alb.id
  description                  = "Hacia las tareas ECS"
  referenced_security_group_id = aws_security_group.ecs.id
  ip_protocol                  = "tcp"
  from_port                    = var.container_port
  to_port                      = var.container_port
}

resource "aws_vpc_security_group_ingress_rule" "ecs_from_alb" {
  security_group_id            = aws_security_group.ecs.id
  description                  = "Puerto del contenedor solo desde el ALB"
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = var.container_port
  to_port                      = var.container_port
}

resource "aws_vpc_security_group_egress_rule" "ecs_https" {
  security_group_id = aws_security_group.ecs.id
  description       = "HTTPS saliente: ECR, S3 (capas) y CloudWatch Logs"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}
