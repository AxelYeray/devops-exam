# Imagen desde ECR Public (espejo oficial de Docker Hub) para evitar el rate limit
# de Docker Hub en CodeBuild.
FROM public.ecr.aws/docker/library/node:24-alpine

# El pipeline pasa el commit: queda visible en /health y /api/info.
ARG APP_VERSION=local
ENV NODE_ENV=production \
    PORT=3000 \
    APP_VERSION=${APP_VERSION}

WORKDIR /app
COPY package.json server.js ./

# Correr como usuario sin privilegios (el usuario "node" ya viene en la imagen).
USER node

EXPOSE 3000

# Healthcheck del contenedor (ECS también puede usarlo); el ALB usa /health por su lado.
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD wget -qO- http://127.0.0.1:${PORT}/health || exit 1

CMD ["node", "server.js"]
