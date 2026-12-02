# ALB: único punto de entrada. Enruta por ruta (path-based routing).
#
#   /api/clientes*  /api/productos*  /api/info*  /ecs/*     -> TG ECS (ip, /health)
#   /api/pedidos*   /api/reportes*   /lambda/*              -> TG Lambda (alias "live")
#   /health                                                 -> respuesta fija del ALB con
#                                                              las rutas de health de cada servicio
#   cualquier otra                                          -> 404 JSON
#
# /health distinguible: /ecs/health y /lambda/health. Las apps usan BASE_PATH
# (/ecs, /lambda) para quitar el prefijo, así no se toca su lógica.

resource "aws_lb" "main" {
  name               = "${local.name}-alb"
  load_balancer_type = "application"
  internal           = false
  security_groups    = [aws_security_group.alb.id]
  subnets            = aws_subnet.public[*].id
  drop_invalid_header_fields = true
}

# ---------------- Target groups ----------------
resource "aws_lb_target_group" "ecs" {
  name                 = "${local.name}-ecs"
  target_type          = "ip"
  port                 = var.container_port
  protocol             = "HTTP"
  vpc_id               = aws_vpc.main.id
  deregistration_delay = 15

  health_check {
    path                = "/health"
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

resource "aws_lb_target_group" "lambda" {
  name        = "${local.name}-lambda"
  target_type = "lambda"

  health_check {
    enabled             = true
    path                = "/health"
    matcher             = "200"
    interval            = 35
    timeout             = 30
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

# El ALB solo puede invocar el alias "live", y solo desde este target group.
resource "aws_lambda_permission" "alb" {
  statement_id  = "AllowExecutionFromALB"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.app.function_name
  qualifier     = aws_lambda_alias.live.name
  principal     = "elasticloadbalancing.amazonaws.com"
  source_arn    = aws_lb_target_group.lambda.arn
}

resource "aws_lb_target_group_attachment" "lambda" {
  target_group_arn = aws_lb_target_group.lambda.arn
  target_id        = aws_lambda_alias.live.arn
  depends_on       = [aws_lambda_permission.alb]
}

# ---------------- Listeners ----------------
locals {
  not_found_body = jsonencode({ error = "Ruta no encontrada", contextos = ["/api/clientes", "/api/productos", "/api/info", "/api/pedidos", "/api/reportes", "/ecs/health", "/lambda/health"] })
}

# Puerto 80: si hay dominio, redirige a HTTPS; si no, es el listener principal.
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = local.https ? "redirect" : "fixed-response"

    dynamic "redirect" {
      for_each = local.https ? [1] : []
      content {
        protocol    = "HTTPS"
        port        = "443"
        status_code = "HTTP_301"
      }
    }

    dynamic "fixed_response" {
      for_each = local.https ? [] : [1]
      content {
        content_type = "application/json"
        status_code  = "404"
        message_body = local.not_found_body
      }
    }
  }
}

resource "aws_lb_listener" "https" {
  count             = local.https ? 1 : 0
  load_balancer_arn = aws_lb.main.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate_validation.main[0].certificate_arn

  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "application/json"
      status_code  = "404"
      message_body = local.not_found_body
    }
  }
}

locals {
  main_listener_arn = local.https ? aws_lb_listener.https[0].arn : aws_lb_listener.http.arn
}

# ---------------- Reglas por contexto ----------------
resource "aws_lb_listener_rule" "ecs" {
  listener_arn = local.main_listener_arn
  priority     = 10

  condition {
    path_pattern {
      values = ["/api/clientes*", "/api/productos*", "/api/info*", "${local.ecs_base_path}/*"]
    }
  }

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.ecs.arn
  }
}

resource "aws_lb_listener_rule" "lambda" {
  listener_arn = local.main_listener_arn
  priority     = 20

  condition {
    path_pattern {
      values = ["/api/pedidos*", "/api/reportes*", "${local.lambda_base_path}/*"]
    }
  }

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.lambda.arn
  }
}

resource "aws_lb_listener_rule" "health_index" {
  listener_arn = local.main_listener_arn
  priority     = 30

  condition {
    path_pattern { values = ["/health"] }
  }

  action {
    type = "fixed-response"
    fixed_response {
      content_type = "application/json"
      status_code  = "200"
      message_body = jsonencode({ ambiente = var.env, ecs = "${local.ecs_base_path}/health", lambda = "${local.lambda_base_path}/health" })
    }
  }
}
