# app-lambda

Servicio de **pedidos y reportes** en Node.js (sin dependencias). Se despliega en **AWS Lambda** (handler `index.handler`) detrás del ALB.

## Contextos

| Método | Ruta | Descripción |
|---|---|---|
| GET | `/health` | Estado del servicio (health check del target group Lambda) |
| GET | `/api/pedidos` · `/api/pedidos/{id}` | Lista / detalle de pedidos |
| GET | `/api/reportes` · `/api/reportes/{id}` | Reportes (`ventas-mensuales`, `pedidos-por-estado`) |

## Variables de entorno

| Variable | Default | Uso |
|---|---|---|
| `APP_ENV` | `desarrollo` | Ambiente |
| `BASE_PATH` | *(vacío)* | Prefijo opcional. Con `BASE_PATH=/lambda`, `/lambda/health` y `/health` responden igual |
| `APP_VERSION` | versión publicada de Lambda | Si no se define, usa `AWS_LAMBDA_FUNCTION_VERSION` |

## Ejecutar localmente

```bash
node test.js
node -e "require('./index').handler({httpMethod:'GET',path:'/api/pedidos'}).then(r=>console.log(r))"
```

La respuesta incluye `statusDescription` e `isBase64Encoded`, que el ALB exige en targets Lambda.
También acepta eventos de API Gateway HTTP API / Function URL (`rawPath`).
