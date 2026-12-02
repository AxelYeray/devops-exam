#!/usr/bin/env bash
# Despliegue desde AWS CloudShell (no requiere instalar nada en tu PC).
# Uso:  bash scripts/deploy-cloudshell.sh [desarrollo|qa|prod]
# Fase 1 crea el bucket de estado y la conexión con GitHub (bootstrap).
# Si la conexión está PENDING, autorízala en la consola y vuelve a correr el script.
set -euo pipefail
ENV="${1:-desarrollo}"
REGION="${AWS_REGION:-us-east-2}"
TF_VERSION="1.13.4"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# El home de CloudShell es de 1 GB: los providers van a /tmp (una sola copia).
export TF_PLUGIN_CACHE_DIR="${TF_PLUGIN_CACHE_DIR:-/tmp/tfcache}"; mkdir -p "$TF_PLUGIN_CACHE_DIR"

if ! command -v terraform >/dev/null; then
  echo ">> Instalando Terraform $TF_VERSION en ~/bin"
  mkdir -p ~/bin && cd /tmp
  curl -sSfLo tf.zip "https://releases.hashicorp.com/terraform/${TF_VERSION}/terraform_${TF_VERSION}_linux_amd64.zip"
  unzip -o -q tf.zip -d ~/bin && rm tf.zip
  export PATH="$HOME/bin:$PATH"
fi
terraform version -json | grep -m1 terraform_version || true

echo ">> Fase 1: bootstrap (estado remoto + conexión GitHub)"
cd "$ROOT/infra/bootstrap"
terraform init -input=false >/dev/null
terraform apply -auto-approve -input=false -var "region=$REGION"
BUCKET=$(terraform output -raw state_bucket)
CONN=$(terraform output -raw github_connection_arn)

STATUS=$(aws codeconnections get-connection --connection-arn "$CONN" --query Connection.ConnectionStatus --output text --region "$REGION")
if [ "$STATUS" != "AVAILABLE" ]; then
  echo
  echo "============================================================"
  echo " La conexión con GitHub está $STATUS."
  echo " Autorízala: Consola > Developer Tools > Settings > Connections"
  echo " > comercio-github > Update pending connection > Install/elige AxelYeray."
  echo " Después vuelve a correr: bash scripts/deploy-cloudshell.sh $ENV"
  echo "============================================================"
  exit 0
fi

echo ">> Fase 2: stack $ENV"
cd "$ROOT/infra/terraform"
sed -i "s|^bucket *=.*|bucket = \"$BUCKET\"|" "backend/$ENV.hcl"
sed -i "s|^github_connection_arn *=.*|github_connection_arn = \"$CONN\"|" "envs/$ENV.tfvars"
terraform init -input=false -reconfigure -backend-config="backend/$ENV.hcl"
terraform validate
terraform apply -auto-approve -input=false -var-file="envs/$ENV.tfvars" -var "region=$REGION"

echo
terraform output
echo ">> Los pipelines arrancan solos; en ~5-8 min corre: bash scripts/smoke-test.sh \$(terraform -chdir=$ROOT/infra/terraform output -raw base_url)"
