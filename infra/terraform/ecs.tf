# ---------------- ECR ----------------
resource "aws_ecr_repository" "app_ecs" {
  name                 = "${local.name}-app-ecs"
  image_tag_mutability = "MUTABLE" # <env>-latest se sobreescribe; el tag de commit es el que se despliega
  force_delete         = true      # examen: permite destruir sin vaciar a mano

  image_scanning_configuration { scan_on_push = true }
}

resource "aws_ecr_lifecycle_policy" "app_ecs" {
  repository = aws_ecr_repository.app_ecs.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Conservar las ultimas 20 imagenes"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 20 }
      action       = { type = "expire" }
    }]
  })
}

# ---------------- Logs ----------------
resource "aws_cloudwatch_log_group" "ecs" {
  name              = "/ecs/${local.name}/app-ecs"
  retention_in_days = var.log_retention_days
}

# ---------------- Cluster / Task / Service ----------------
resource "aws_ecs_cluster" "main" {
  name = "${local.name}-cluster"
  setting {
    name  = "containerInsights"
    value = "enabled"
  }
}

resource "aws_ecs_cluster_capacity_providers" "main" {
  cluster_name       = aws_ecs_cluster.main.name
  capacity_providers = ["FARGATE"]
  default_capacity_provider_strategy {
    capacity_provider = "FARGATE"
    weight            = 1
  }
}

# Task definition "semilla". El pipeline registra revisiones nuevas cambiando solo
# la imagen (imagedefinitions.json); por eso el service ignora task_definition.
resource "aws_ecs_task_definition" "app_ecs" {
  family                   = "${local.name}-app-ecs"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.ecs_cpu
  memory                   = var.ecs_memory
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  # Sin task role: la app no llama a ningún servicio de AWS (mínimo privilegio).

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name         = local.ecs_container_name
    image        = "${aws_ecr_repository.app_ecs.repository_url}:${var.env}-latest"
    essential    = true
    portMappings = [{ containerPort = var.container_port, protocol = "tcp" }]
    environment = [
      { name = "PORT", value = tostring(var.container_port) },
      { name = "APP_ENV", value = var.env },
      { name = "BASE_PATH", value = local.ecs_base_path },
    ]
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.ecs.name
        "awslogs-region"        = var.region
        "awslogs-stream-prefix" = "app-ecs"
      }
    }
    readonlyRootFilesystem = true
  }])
}

resource "aws_ecs_service" "app_ecs" {
  name            = "${local.name}-app-ecs"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.app_ecs.arn
  desired_count   = var.ecs_desired_count
  launch_type     = "FARGATE"

  health_check_grace_period_seconds  = 30
  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200

  # Si la versión nueva no pasa el health check, ECS regresa sola a la anterior.
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  network_configuration {
    subnets          = aws_subnet.public[*].id
    security_groups  = [aws_security_group.ecs.id]
    assign_public_ip = true # ver network.tf: evita NAT; el SG solo permite tráfico del ALB
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.ecs.arn
    container_name   = local.ecs_container_name
    container_port   = var.container_port
  }

  lifecycle {
    ignore_changes = [task_definition] # lo administra CodePipeline
  }

  depends_on = [aws_lb_listener_rule.ecs]
}
