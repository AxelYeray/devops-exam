#!/usr/bin/env bash
# Uso: ./scripts/smoke-test.sh http://<alb-dns>
# Verifica que cada contexto responda 200 y que /ecs y /lambda sean servicios distintos.
set -u
BASE="${1:?Uso: $0 <url-base>}"
fail=0
for p in /health /ecs/health /lambda/health /api/clientes /api/clientes/1 /api/productos /api/productos/1 /api/info /api/pedidos /api/pedidos/1 /api/reportes /api/reportes/ventas-mensuales; do
  code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE$p")
  printf '%-36s %s\n' "$p" "$code"
  [ "$code" = "200" ] || fail=1
done
curl -s "$BASE/ecs/health"    | grep -q '"servicio":"app-ecs"'    || { echo "ECS health no identifica al servicio"; fail=1; }
curl -s "$BASE/lambda/health" | grep -q '"servicio":"app-lambda"' || { echo "Lambda health no identifica al servicio"; fail=1; }
[ $fail -eq 0 ] && echo "SMOKE TEST OK" || { echo "SMOKE TEST FALLÓ"; exit 1; }
