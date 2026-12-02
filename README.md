# Examen práctico DevOps — AWS CI/CD (CodePipeline · CodeBuild · ECS · Lambda)

**Autor:** Axel Yeray López Sánchez

Dos servicios Node.js detrás de un único **Application Load Balancer**. Cada `git push` despliega automáticamente **solo** el servicio que cambió, en el ambiente de la rama (`desarrollo`, `qa`, `prod`). Toda la infraestructura está en **Terraform** con estado remoto en S3.

| Entrega | Valor |
|---|---|
| Repositorio | `https://github.com/AxelYeray/devops-exam` |
| URL pública (desarrollo) | **http://comercio-desarrollo-alb-1987253217.us-east-2.elb.amazonaws.com** |
| qa / prod | Mismo Terraform con `envs/qa.tfvars` y `envs/prod.tfvars` (`bash scripts/deploy-cloudshell.sh qa`); no se dejaron encendidos para no generar costo |
| Región | `us-east-2` (Ohio) |

> **Nota sobre las aplicaciones.** Los archivos `app-ecs.tar.gz` y `app-lambda.zip` no llegaron con el enunciado. Por eso se construyeron dos servicios equivalentes que cumplen los mismos contratos: Node.js sin dependencias externas, los contextos pedidos, `README.md` propio, variables `BASE_PATH`/`APP_ENV` y handler `index.handler`. Si se entregan los originales, basta con reemplazar el contenido de `app-ecs/` y `app-lambda/`. Los buildspecs, Terraform y pipelines no cambian, siempre que se respeten el puerto (`PORT`) y el handler.

---

## Índice
1. [Arquitectura](#1-arquitectura)
2. [Repositorio: decisión y estructura](#2-repositorio-decisión-y-estructura)
3. [CodeBuild](#3-codebuild)
4. [CodePipeline](#4-codepipeline)
5. [ECS y Lambda](#5-ecs-y-lambda)
6. [Enrutamiento por contextos](#6-enrutamiento-por-contextos)
7. [Puertos y security groups](#7-puertos-y-security-groups)
8. [IAM con mínimo privilegio](#8-iam-con-mínimo-privilegio)
9. [Ramas, PRs y ambientes](#9-ramas-prs-y-ambientes)
10. [Pasos para reproducir el despliegue](#10-pasos-para-reproducir-el-despliegue)
11. [Ejemplos curl](#11-ejemplos-curl)
12. [Evidencias](#12-evidencias)
13. [Problemas encontrados y cómo se resolvieron](#13-problemas-encontrados-y-cómo-se-resolvieron)
14. [Pregunta: ¿cómo atacarías la liberación en desarrollo, qa y prod?](#14-pregunta-cómo-atacarías-la-liberación-en-desarrollo-qa-y-prod)

---

## 1. Arquitectura

```
                               GitHub (monorepo)
                 ramas: desarrollo ── qa ── prod   (+ feature/*)
                                    │ push (CodeConnections)
                                    │ filtro por carpeta: app-ecs/**  |  app-lambda/**
                 ┌──────────────────┴───────────────────┐
                 ▼                                      ▼
   CodePipeline <env>-app-ecs              CodePipeline <env>-app-lambda
   Source → Build → [Aprobación*] → Deploy Source → Build → [Aprobación*] → Deploy
              │                       │               │                       │
        CodeBuild:              ECS deploy       CodeBuild:             CodeBuild:
        test + docker build     (imagedefs.json) test + zip             update-code →
        push ECR :<commit>            │                                 publish-version →
              │                       │                                 alias "live"
              ▼                       │                                       │
        Amazon ECR ───────────────────┘                                       │
        (logs de build → CloudWatch /codebuild/...)                           │
                                                                              │
                         Internet                                             │
                            │ 80 (→443 si hay dominio)                        │
                            ▼                                                 │
           ┌────────────────────────────────────┐                             │
           │  Application Load Balancer (1 por  │                             │
           │  ambiente, 2 AZ, subred pública)   │                             │
           └──┬──────────────────┬──────────────┘                             │
   /api/clientes* /api/productos*  /api/pedidos* /api/reportes*                │
   /api/info*  /ecs/*              /lambda/*                                   │
              │                    │                                          │
              ▼                    ▼                                          │
   TG ip :3000 (hc /health)   TG lambda (hc /health) ──► Lambda alias "live" ◄┘
              │                                         nodejs24.x, index.handler
              ▼                                         logs → /aws/lambda/...
   ECS Fargate service (≥1 tarea, circuit breaker + rollback)
   SG: solo :3000 desde SG del ALB · logs → /ecs/<env>/app-ecs

   /health (raíz) → respuesta fija del ALB que indica /ecs/health y /lambda/health
   * Aprobación manual solo en prod
```

Cada ambiente es un stack de Terraform independiente, con su propia VPC, ALB, cluster, función, ECR, pipelines y archivo de estado. Lo único compartido es el bucket del estado y la conexión con GitHub (`infra/bootstrap`).

## 2. Repositorio: decisión y estructura

**Git en GitHub (no CodeCommit).** CodeCommit volvió a estar disponible para clientes nuevos en noviembre de 2025, así que era una opción válida. Se eligió GitHub por estas razones:

- **Pull Requests con reglas de protección.** GitHub tiene revisiones obligatorias, *required status checks*, CODEOWNERS y bloqueo de *force-push*, que son la base de la estrategia de ramas que pide el examen.
- **Acceso del evaluador.** Basta con invitarlo como colaborador. Con CodeCommit habría que crearle un usuario o rol IAM en la cuenta.
- **Integración nativa con CodePipeline.** Se conecta mediante **AWS CodeConnections**: no hay tokens personales ni credenciales guardadas en el repo, y los pipelines V2 pueden filtrar por rama y por carpeta.

**Monorepo.** Se eligió un solo repositorio para los dos servicios y la infraestructura:

- Los dos servicios forman un mismo producto detrás de un mismo ALB. Un cambio de ruta en el ALB y el código que la atiende viajan en el mismo PR.
- Cada pipeline solo se dispara con cambios en su carpeta (`app-ecs/**` o `app-lambda/**`). Así se conserva la independencia de despliegue, que es lo que normalmente justifica tener un repositorio por servicio.
- Hay una sola estrategia de ramas, un solo flujo de PRs y una sola historia que revisar.

```
.
├── app-ecs/                 # Servicio ECS: server.js, Dockerfile, buildspec.yml, test.js, README.md
├── app-lambda/              # Servicio Lambda: index.js, buildspec.yml, buildspec-deploy.yml, test.js, README.md
├── infra/
│   ├── bootstrap/           # Bucket de estado (S3 + lockfile) y conexión GitHub. Se aplica una vez.
│   └── terraform/           # Stack por ambiente: red, SG, ALB, ECR, ECS, Lambda, IAM, CodeBuild, CodePipeline, DNS
│       ├── envs/            # desarrollo.tfvars · qa.tfvars · prod.tfvars
│       └── backend/         # desarrollo.hcl · qa.hcl · prod.hcl (key de estado por ambiente)
├── scripts/                 # smoke-test.sh / smoke-test.ps1
├── docs/evidencias/         # Capturas
└── .github/                 # CODEOWNERS, plantilla de PR
```

## 3. CodeBuild

| Proyecto | Buildspec | Qué hace | Logs |
|---|---|---|---|
| `<env>-ecs-build` | `app-ecs/buildspec.yml` | Corre las pruebas, ejecuta `docker build` y lo etiqueta con el **commit corto** (inmutable) y con `<env>-latest`. Hace push a ECR y genera `imagedefinitions.json` | `/codebuild/comercio-<env>-ecs-build` |
| `<env>-lambda-build` | `app-lambda/buildspec.yml` | Corre las pruebas y genera `function.zip` como artefacto | `/codebuild/comercio-<env>-lambda-build` |
| `<env>-lambda-deploy` | `buildspec-deploy.yml` | Ejecuta `update-function-code`, espera a que termine, hace `publish-version` y mueve el alias `live`. Al final corre un smoke test invocando el alias | `/codebuild/comercio-<env>-lambda-deploy` |

- **Etiquetado:** la imagen que se despliega siempre lleva el tag del commit (por ejemplo `:a1b2c3d4`). `latest` nunca se usa para desplegar. El commit llega desde el pipeline como `#{SourceVariables.CommitId}`, se mete en la imagen como `APP_VERSION` y se puede ver en `/api/info`.
- **Imagen base:** se toma de `public.ecr.aws/docker/library/node:24-alpine` y no de Docker Hub, para evitar su límite de descargas en CodeBuild.

## 4. CodePipeline

Hay dos pipelines **V2** por ambiente (`comercio-<env>-app-ecs` y `comercio-<env>-app-lambda`):

| Etapa | app-ecs | app-lambda |
|---|---|---|
| Source | GitHub vía CodeConnections, rama = ambiente | igual |
| Build | CodeBuild `ecs-build` | CodeBuild `lambda-build` |
| Aprobación | solo `prod` (manual) | solo `prod` (manual) |
| Deploy | Acción **Amazon ECS** con `imagedefinitions.json` | CodeBuild `lambda-deploy` (versión + alias) |

El **trigger** se dispara con un push a la rama del ambiente que modifique `app-ecs/**` o `app-lambda/**`. Un cambio en un servicio no redespliega el otro, y no se necesita intervención manual (salvo la aprobación en prod, que es intencional).

## 5. ECS y Lambda

**ECS (Fargate):**
- Un cluster con Container Insights y un service con `desired_count` 1 (2 en prod).
- *Deployment circuit breaker* con **rollback automático**: si la versión nueva no pasa el health check, ECS regresa sola a la anterior.
- El contenedor corre como usuario `node`, con *read-only root filesystem* y sin task role, porque la app no llama a ningún servicio de AWS.
- Los logs van a CloudWatch en `/ecs/comercio-<env>/app-ecs` (driver `awslogs`).
- Terraform crea la task definition "semilla". Después, cada despliegue lo hace el pipeline, por eso el service tiene `ignore_changes = [task_definition]`.

**Lambda:**
- Runtime `nodejs24.x` con handler `index.handler`. Es el runtime GA más reciente; `nodejs26.x` sigue en *public preview* y AWS no lo recomienda para producción. Se cambia con la variable `lambda_runtime`.
- Se expone por el ALB mediante un **target group tipo Lambda** que apunta al **alias `live`**. Cada despliegue publica una versión inmutable y mueve el alias, así que el rollback consiste en regresar el alias a la versión anterior.
- El permiso `lambda:InvokeFunction` se otorga solo al target group del ALB y solo sobre el alias.
- Los logs van a `/aws/lambda/comercio-<env>-app-lambda`.

## 6. Enrutamiento por contextos

**Health distinguible:** se usa un prefijo por servicio. Las apps reciben `BASE_PATH` (`/ecs` y `/lambda`) y quitan ese prefijo antes de enrutar, sin cambiar su lógica.

| Ruta en el ALB | Destino | Notas |
|---|---|---|
| `/health` | Respuesta fija del ALB | `{"ambiente":"…","ecs":"/ecs/health","lambda":"/lambda/health"}` |
| `/ecs/health` | ECS | `{"status":"ok","servicio":"app-ecs",…}` |
| `/lambda/health` | Lambda | `{"status":"ok","servicio":"app-lambda",…}` |
| `/api/clientes`, `/api/clientes/{id}` | ECS | regla `/api/clientes*` |
| `/api/productos`, `/api/productos/{id}` | ECS | regla `/api/productos*` |
| `/api/info` | ECS | versión, ambiente, uptime |
| `/api/pedidos`, `/api/pedidos/{id}` | Lambda | regla `/api/pedidos*` |
| `/api/reportes`, `/api/reportes/{id}` | Lambda | ids: `ventas-mensuales`, `pedidos-por-estado` |
| `/ecs/*`, `/lambda/*` | ECS / Lambda | cualquier contexto con prefijo, por ejemplo `/lambda/api/pedidos` |
| cualquier otra | Respuesta fija 404 | lista los contextos válidos |

Los target groups hacen su health check contra **`/health`**: ECS cada 15 s y Lambda cada 35 s.

## 7. Puertos y security groups

| SG | Dirección | Puerto | Origen / destino | Por qué |
|---|---|---|---|---|
| `alb` | entrada | 80 | 0.0.0.0/0 | HTTP público (redirige a 443 si hay dominio) |
| `alb` | entrada | 443 | 0.0.0.0/0 | HTTPS (solo se crea si hay dominio) |
| `alb` | salida | 3000 | SG `ecs` | El ALB solo habla con las tareas |
| `ecs` | entrada | 3000 | SG `alb` | Nadie más puede llegar al contenedor |
| `ecs` | salida | 443 | 0.0.0.0/0 | Descargar la imagen de ECR/S3 y enviar logs a CloudWatch |

- **Lambda no tiene SG:** no corre dentro de la VPC y el ALB la invoca por la API de Lambda.
- **Por qué las tareas tienen IP pública:** se pusieron en subredes públicas para no pagar un NAT Gateway (unos 32 USD al mes por AZ). Siguen sin estar expuestas, porque su SG solo acepta el puerto 3000 desde el SG del ALB. En un entorno real irían en subredes privadas con NAT o VPC endpoints.
- **HTTPS (opcional):** si se define `domain_name` y `hosted_zone_id`, Terraform crea el certificado ACM validado por DNS, el registro A alias en Route 53, el listener 443 con `ELBSecurityPolicy-TLS13-1-2-2021-06` y la redirección 80 → 443 (301).

## 8. IAM con mínimo privilegio

| Rol | Puede | Sobre |
|---|---|---|
| `ecs-exec` | Descargar la imagen y escribir logs | solo el repositorio ECR y el log group del servicio |
| `lambda` | Escribir logs | solo su log group |
| `cb-ecs` | Hacer push a ECR y leer/escribir artefactos | solo su repositorio ECR y el bucket de artefactos |
| `cb-lambda-build` | Leer/escribir artefactos | solo el bucket de artefactos |
| `cb-lambda-deploy` | `UpdateFunctionCode`, `PublishVersion`, `UpdateAlias`, `InvokeFunction` | solo la función del ambiente |
| `pipeline` | Iniciar builds, actualizar el service de ECS, `PassRole` | proyectos y service del ambiente; `PassRole` solo del rol `ecs-exec` y solo hacia `ecs-tasks` |

- Los *trust policies* incluyen la condición `aws:SourceAccount`.
- Solo se usa `Resource: *` donde la API no acepta ARN de recurso: `ecr:GetAuthorizationToken` y `ecs:RegisterTaskDefinition`.
- **No hay credenciales en el repo.** GitHub se conecta por CodeConnections, y `.gitignore` excluye `*.pem`, `.env`, `*.tfstate` y archivos de credenciales.

## 9. Ramas, PRs y ambientes

```
feature/xyz ──PR──► desarrollo ──PR (release)──► qa ──PR (release)──► prod
                         │                         │                     │
                  despliega en DEV          despliega en QA       aprobación manual
                  APP_ENV=desarrollo        APP_ENV=qa            → despliega en PROD
                                                                   APP_ENV=prod
hotfix/xyz ──PR──► prod   (después back-merge prod → qa → desarrollo)
```

| Rama | Nace de | Entra por | Aprobaciones | Protección en GitHub |
|---|---|---|---|---|
| `feature/*` | `desarrollo` | push directo | — | — |
| `desarrollo` | — | PR desde `feature/*` | 1 revisor | sin push directo, *status checks* obligatorios, historia lineal |
| `qa` | — | PR desde `desarrollo` | 1 revisor + QA | sin push directo, sin force-push |
| `prod` | — | PR desde `qa` (o `hotfix/*`) | 2 revisores (CODEOWNERS) + aprobación manual en CodePipeline | sin push directo, sin force-push, sin borrado, *admins included* |

Cada rama despliega su propio ambiente: los archivos `infra/terraform/envs/<env>.tfvars` fijan `branch = env` y `APP_ENV = env` en ECS y Lambda.

**Configurar la protección en GitHub** (Settings → Branches → Add rule, para `desarrollo`, `qa` y `prod`):
- *Require a pull request before merging*, con el número de aprobaciones de la tabla y *Require review from Code Owners* en `prod`.
- *Dismiss stale approvals when new commits are pushed*.
- *Require conversation resolution*.
- *Do not allow bypassing the above settings*. Desactivar *Allow force pushes* y *Allow deletions*.

## 10. Pasos para reproducir el despliegue

**Requisitos:**
- AWS CLI v2 configurado con un usuario o rol que tenga permisos para crear la infraestructura (`aws sts get-caller-identity` debe funcionar).
- Terraform ≥ 1.10.
- Git y una cuenta de GitHub.

En Windows todos los comandos funcionan en PowerShell igual que abajo, cambiando `\` por `` ` `` en los saltos de línea.

```bash
# 0. Clonar y subir el repo a GitHub con las ramas de ambiente
git init && git add . && git commit -m "Infra y servicios iniciales"
git branch -M desarrollo
git remote add origin https://github.com/AxelYeray/devops-exam.git
git push -u origin desarrollo
git push origin desarrollo:qa desarrollo:prod

# 1. Bootstrap (una sola vez): bucket de estado + conexión con GitHub
cd infra/bootstrap
terraform init && terraform apply
#   → Consola AWS > Developer Tools > Settings > Connections > comercio-github
#     > "Update pending connection" > autorizar la GitHub App sobre el repo.
#   → Copiar los outputs state_bucket y github_connection_arn.

# 2. Llenar datos (no son secretos)
#   infra/terraform/backend/<env>.hcl  → bucket = <state_bucket>
#   infra/terraform/envs/<env>.tfvars  → github_repo, github_connection_arn

# 3. Desplegar cada ambiente
cd ../terraform
terraform init -reconfigure -backend-config=backend/desarrollo.hcl
terraform validate
terraform plan  -var-file=envs/desarrollo.tfvars -out=dev.tfplan
terraform apply dev.tfplan
#   Al crearse, los pipelines arrancan solos: construyen la imagen, la suben a ECR
#   y despliegan. En unos 5 a 8 minutos el target group de ECS queda healthy.

# Repetir con qa y prod (cada uno usa su propio estado):
terraform init -reconfigure -backend-config=backend/qa.hcl   && terraform apply -var-file=envs/qa.tfvars
terraform init -reconfigure -backend-config=backend/prod.hcl && terraform apply -var-file=envs/prod.tfvars

# 4. Verificar
terraform output base_url
./scripts/smoke-test.sh $(terraform output -raw base_url)        # o .\scripts\smoke-test.ps1 <url>

# 5. Probar el CD: cualquier cambio en app-ecs/ o app-lambda/ en la rama desarrollo
git checkout -b feature/prueba desarrollo
# ... editar ... → PR a desarrollo → merge → solo corre el pipeline del servicio tocado
```

**Rollback:**
- **ECS:** `aws ecs update-service --cluster comercio-<env>-cluster --service comercio-<env>-app-ecs --task-definition comercio-<env>-app-ecs:<revisión anterior>`. Si el health check falla, el circuit breaker hace el rollback por su cuenta.
- **Lambda:** `aws lambda update-alias --function-name comercio-<env>-app-lambda --name live --function-version <versión anterior>`.
- **Por Git:** hacer `git revert` y PR. El pipeline despliega la versión revertida.

**Destruir** (solo cuando el evaluador lo indique): `terraform destroy -var-file=envs/<env>.tfvars` por ambiente.

## 11. Ejemplos curl

```bash
ALB=http://comercio-desarrollo-alb-1987253217.us-east-2.elb.amazonaws.com
```

```bash
curl -s $ALB/health                # índice: dónde está el health de cada servicio
curl -s $ALB/ecs/health            # {"status":"ok","servicio":"app-ecs","ambiente":"desarrollo","version":"a1b2c3d4"}
curl -s $ALB/lambda/health         # {"status":"ok","servicio":"app-lambda","ambiente":"desarrollo","version":"3"}

curl -s $ALB/api/clientes          # ECS
curl -s $ALB/api/clientes/1        # ECS
curl -s $ALB/api/productos         # ECS
curl -s $ALB/api/productos/2       # ECS
curl -s $ALB/api/info              # ECS: versión desplegada, ambiente, uptime

curl -s $ALB/api/pedidos           # Lambda
curl -s $ALB/api/pedidos/1         # Lambda
curl -s $ALB/api/reportes          # Lambda
curl -s $ALB/api/reportes/ventas-mensuales

curl -si $ALB/api/clientes | grep -i x-service   # cabecera X-Service indica qué servicio respondió
```

## 12. Evidencias

Guardar las capturas en `docs/evidencias/`:

| Evidencia | Archivo |
|---|---|
| Pipeline `app-ecs` exitoso (Source → Build → Deploy en verde) | `docs/evidencias/pipeline-ecs.png` |
| Pipeline `app-lambda` exitoso | `docs/evidencias/pipeline-lambda.png` |
| Servicio ECS con tareas *Running* y despliegue *Completed* | `docs/evidencias/ecs-service.png` |
| Target group ECS en estado *healthy* | `docs/evidencias/tg-ecs-healthy.png` |
| Target group Lambda en estado *healthy* | `docs/evidencias/tg-lambda-healthy.png` |
| Logs de CodeBuild en CloudWatch | `docs/evidencias/codebuild-logs.png` |
| Salida del smoke test | `docs/evidencias/smoke-test.png` |

![Pipeline ECS](docs/evidencias/pipeline-ecs.png)
![Pipeline Lambda](docs/evidencias/pipeline-lambda.png)
![ECS service](docs/evidencias/ecs-service.png)
![TG ECS](docs/evidencias/tg-ecs-healthy.png)
![TG Lambda](docs/evidencias/tg-lambda-healthy.png)

## 13. Problemas encontrados y cómo se resolvieron

| Problema | Causa | Solución |
|---|---|---|
| No se recibieron `app-ecs.tar.gz` ni `app-lambda.zip` | Faltaban en el enunciado | Se construyeron servicios equivalentes con los mismos contextos y contratos, con pruebas propias (`node test.js`) |
| Había que distinguir `/health` de los dos servicios detrás del mismo ALB | Ambas apps exponen `/health` | Prefijo por servicio (`/ecs`, `/lambda`) con `BASE_PATH`, más una respuesta fija del ALB en `/health` que indica dónde está cada uno |
| Lambda detrás del ALB devolvía 502 | El ALB exige `statusDescription` e `isBase64Encoded` en la respuesta | La respuesta de la función incluye esos campos y una prueba los verifica |
| El primer despliegue de ECS no tenía imagen en ECR | Terraform crea el service antes de que exista la imagen | La task definition semilla apunta a `<env>-latest`. El pipeline V2 arranca al crearse y publica esa imagen. `ignore_changes` evita que Terraform pise lo que despliega el pipeline |
| Límite de descargas de Docker Hub en CodeBuild | CodeBuild comparte IPs entre cuentas | Imagen base desde ECR Public |
| El pipeline no conectaba con GitHub | La conexión de CodeConnections se crea en estado *PENDING* | Se autoriza una vez en la consola (paso 1) |
| Un cambio en un servicio redesplegaba el otro | Un trigger por rama dispara todos los pipelines | Pipelines V2 con filtro `file_paths` por carpeta |
| Rollback de Lambda lento y manual | `$LATEST` no tiene historial | Versiones inmutables con alias `live` y el ALB apuntando al alias |
| La cuenta solo permite `us-east-2` | La cuenta de AWS está asignada a Ohio; CloudShell y la consola rechazan `us-east-1` | Región por defecto cambiada a `us-east-2` en variables, backends y script |
| Despliegue sin instalar nada local | No había AWS CLI/Terraform en la PC | `scripts/deploy-cloudshell.sh`: instala Terraform en AWS CloudShell, hace bootstrap y aplica el stack del ambiente |
| `no space left on device` en CloudShell | El home de CloudShell tiene 1 GB y el provider de AWS pesa ~700 MB (se descargaba dos veces: bootstrap y stack) | `TF_PLUGIN_CACHE_DIR=/tmp/tfcache` (el disco de `/tmp` es más grande) y una sola copia compartida del provider |
| El script salía con código 141 | `terraform version \| head -1` con `set -o pipefail` → SIGPIPE | Se reemplazó por `terraform version -json \| grep ... \|\| true` |
| Primera ejecución del pipeline: `PermissionError ... Unable to use Connection` | El pipeline V2 arranca al crearse y la política IAM recién creada aún no se propagaba (consistencia eventual de IAM) | Se relanzó con `aws codepipeline start-pipeline-execution`; la segunda corrida pasó. Mejora: un `time_sleep` en Terraform entre la política y el pipeline |
| Conexión GitHub quedó `PENDING` | CodeConnections exige un handshake manual en consola | Se autorizó en la consola eligiendo la instalación existente de *AWS Connector for GitHub* |

## 14. Pregunta: ¿cómo atacarías la liberación en desarrollo, qa y prod?

El principio es **"construir una vez, promover el mismo artefacto"**: en cada ambiente sube más la exigencia de control y baja la velocidad, pero el proceso es el mismo y está automatizado. La promoción ocurre por Pull Request, de modo que Git es la fuente de verdad y la bitácora de quién liberó qué y cuándo.

### Desarrollo: rapidez y retroalimentación
- **Qué entra:** cada `feature/*` sale de `desarrollo` y vuelve por PR. El PR corre las pruebas unitarias y `terraform plan` como *status checks*; sin checks en verde no hay merge.
- **Cómo se despliega:** el merge dispara el pipeline del servicio tocado y despliega sin aprobación manual.
- **Infraestructura:** infra mínima (1 tarea, logs con retención corta). Se puede romper y se arregla rápido.
- **Objetivo:** integrar seguido (PRs pequeños, varias veces al día) para que los conflictos y errores aparezcan temprano.

### QA: estabilidad y validación
- **Cuándo se promueve:** por PR `desarrollo → qa` cuando hay un conjunto de cambios listo (por ejemplo al cierre de sprint). El PR describe qué incluye y lo aprueba QA.
- **Qué se valida:**
  - Pruebas funcionales y de regresión contra el ALB de QA: el smoke test de `scripts/` como mínimo, y en un siguiente paso pruebas de integración en una acción de *test* del pipeline después del deploy.
  - Verificación de logs y métricas en CloudWatch.
- **Infraestructura:** igual que prod en forma (mismo Terraform, otros `tfvars`), para que "funciona en QA" sí signifique algo.
- **Si falla:** se corrige en `desarrollo` y se vuelve a promover. **Nunca** se parcha directo en `qa`.

### Producción: control y reversibilidad
- **Cuándo se promueve:** por PR `qa → prod` con 2 aprobaciones (CODEOWNERS), en una ventana acordada. Se etiqueta el release (`git tag vX.Y.Z`) para tener un punto exacto al cual regresar.
- **Aprobación manual en CodePipeline:** la etapa queda entre Build y Deploy. Quien aprueba ve el commit y confirma que es el mismo que pasó QA.
- **Despliegue seguro:**
  - **ECS:** *rolling* con `minimum_healthy_percent = 100` (no se pierde capacidad) y circuit breaker con rollback automático si la nueva versión no pasa `/health`.
  - **Lambda:** versión inmutable con alias. El siguiente paso es desplegar con CodeDeploy **canary** (10 % por 5 min) con alarmas de errores 5XX que reviertan solas.
  - **Para ECS:** el equivalente es **blue/green** con CodeDeploy (dos target groups, tráfico de prueba y luego el cambio).
- **Después del deploy:**
  - Smoke test automático y revisión de alarmas (5XX del ALB, *unhealthy hosts*, errores y *throttles* de Lambda).
  - Si algo falla, el rollback se hace en minutos (sección 10).
- **Hotfix:** `hotfix/*` sale de `prod`, entra por PR con el mismo rigor y después se hace *back-merge* a `qa` y `desarrollo` para que el arreglo no se pierda en la siguiente liberación.

### Mejora siguiente: un solo artefacto para los tres ambientes
Hoy cada ambiente reconstruye desde su rama. Como el commit es el mismo tras el merge, el código es idéntico, pero la imagen se construye tres veces. La mejora es tener un ECR compartido y que la promoción a QA y prod **re-etiquete** la imagen ya probada (`:a1b2c3d4` → `:qa`, `:prod`) en lugar de construirla de nuevo. Así lo que llega a prod es binariamente lo que pasó QA.

### Separación de cuentas
En una organización real cada ambiente viviría en su propia cuenta de AWS (AWS Organizations), con pipelines *cross-account* y SCPs. Así un error en desarrollo no puede tocar producción. En este examen se usa una sola cuenta con recursos separados por nombre, VPC, estado y roles IAM.
