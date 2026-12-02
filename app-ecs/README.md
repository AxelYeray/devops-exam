# app-ecs

Servicio de **clientes y productos** en Node.js (sin dependencias). Se despliega en **Amazon ECS (Fargate)**.

## Contextos

| Método | Ruta | Descripción |
|---|---|---|
| GET | `/health` | Estado del servicio (health check del ALB) |
| GET | `/api/clientes` · `/api/clientes/{id}` | Lista / detalle de clientes |
| GET | `/api/productos` · `/api/productos/{id}` | Lista / detalle de productos |
| GET | `/api/info` | Versión, ambiente, base path, uptime |

## Variables de entorno

| Variable | Default | Uso |
|---|---|---|
| `PORT` | `3000` | Puerto del contenedor |
| `APP_ENV` | `desarrollo` | Ambiente (`desarrollo`, `qa`, `prod`) |
| `BASE_PATH` | *(vacío)* | Prefijo opcional. Con `BASE_PATH=/ecs`, `/ecs/health` y `/health` responden igual |
| `APP_VERSION` | `local` | Commit desplegado (lo pone el pipeline) |

## Ejecutar localmente

```bash
node test.js                          # pruebas
PORT=3000 BASE_PATH=/ecs node server.js
curl localhost:3000/ecs/health

# Con Docker
docker build -t app-ecs .
docker run -p 3000:3000 -e APP_ENV=desarrollo -e BASE_PATH=/ecs app-ecs
```
