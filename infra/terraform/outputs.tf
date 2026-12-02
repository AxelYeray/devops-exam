output "alb_dns_name" {
  value = aws_lb.main.dns_name
}

output "base_url" {
  value = local.https ? "https://${var.domain_name}" : "http://${aws_lb.main.dns_name}"
}

output "ecr_repository_url" {
  value = aws_ecr_repository.app_ecs.repository_url
}

output "pipelines" {
  value = [for p in aws_codepipeline.this : p.name]
}

output "ejemplos_curl" {
  value = [for p in ["/health", "/ecs/health", "/lambda/health", "/api/clientes", "/api/clientes/1", "/api/productos", "/api/info", "/api/pedidos", "/api/pedidos/1", "/api/reportes"] :
    "curl -s ${local.https ? "https://${var.domain_name}" : "http://${aws_lb.main.dns_name}"}${p}"
  ]
}
