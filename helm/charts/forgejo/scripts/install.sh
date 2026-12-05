#!/usr/bin/env bash
# Installs or upgrades Forgejo from the upstream chart pinned in Chart.lock.
# Creates forgejo-admin if missing: the admin user name and password from
# $FORGEJO_ADMIN_USERNAME and $FORGEJO_ADMIN_PASSWORD, else a prompt in a terminal (Enter =
# default or generated), else the default. Copies the database password from the postgres
# chart's Secret into forgejo-postgres if missing.
# Extra arguments are passed to helm upgrade, for example --values <profile overlay>.
set -euo pipefail
export LC_ALL=C  # English messages from bash and tools, whatever the local language

chart_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
namespace=hlab-devtools
# Must match forgejo.gitea.admin.existingSecret and the secretKeyRef in
# forgejo.gitea.additionalConfigFromEnvs in values.yaml.
secret_name=forgejo-admin
db_secret_name=forgejo-postgres
# Must match roles.forgejo.passwordSecret in the postgres profile overlay.
postgres_namespace=hlab-database
postgres_secret_name=postgres-forgejo

# Prints $<key>, else typed input (hidden with "hidden"), else the default. Prompts go to stderr.
secret_value() {
  local key=$1 label=$2 default=$3 hidden=${4:-} value=''
  if [[ -n "${!key:-}" ]]; then
    printf '%s' "${!key}"
    return 0
  fi
  if [[ -t 0 ]]; then
    if [[ "$hidden" == hidden ]]; then
      read -r -s -p "$label (Enter = generate): " value
      echo >&2
    else
      read -r -p "$label [$default]: " value
    fi
  fi
  printf '%s' "${value:-$default}"
}

# Creates the admin Secret if it is missing; never overwrites it. Prints the login once.
create_secret() {
  local username password generated
  if kubectl get secret "$secret_name" -n "$namespace" >/dev/null 2>&1; then
    echo "Reusing the $secret_name Secret."
    return 0
  fi
  echo "Creating the $secret_name Secret (first install)."
  # "admin" is reserved in Forgejo.
  username="$(secret_value FORGEJO_ADMIN_USERNAME "Forgejo admin user name" forgejo-admin)"
  generated="$(openssl rand -hex 24)"
  password="$(secret_value FORGEJO_ADMIN_PASSWORD "Forgejo admin password" "$generated" hidden)"
  kubectl create secret generic "$secret_name" -n "$namespace" \
    --from-literal=username="$username" \
    --from-literal=password="$password" >/dev/null
  if [[ "$password" == "$generated" ]]; then
    echo "Created $secret_name. Forgejo admin login: $username / $password"
  else
    echo "Created $secret_name. Forgejo admin login: $username with the password you chose."
  fi
}

# Copies the forgejo role's password from the postgres chart's Secret if it is missing.
copy_db_secret() {
  local password
  if kubectl get secret "$db_secret_name" -n "$namespace" >/dev/null 2>&1; then
    echo "Reusing the $db_secret_name Secret."
    return 0
  fi
  password="$(kubectl get secret "$postgres_secret_name" -n "$postgres_namespace" -o jsonpath='{.data.PASSWORD}' 2>/dev/null | openssl base64 -d -A || true)"
  if [[ -z "$password" ]]; then
    echo "Secret $postgres_namespace/$postgres_secret_name (key PASSWORD) is missing; add roles.forgejo and databases.forgejo to the postgres overlay and deploy postgres first." >&2
    exit 1
  fi
  kubectl create secret generic "$db_secret_name" -n "$namespace" --from-literal=PASSWORD="$password" >/dev/null
  echo "Created $db_secret_name from $postgres_namespace/$postgres_secret_name."
}

for command in helm kubectl openssl; do
  command -v "$command" >/dev/null || { echo "Required command not found: $command" >&2; exit 1; }
done

kubectl get namespace "$namespace" >/dev/null || { echo "Namespace $namespace is missing; install the platform chart with namespaces.devtools.enabled=true first." >&2; exit 1; }

copy_db_secret
create_secret
echo "Fetching the upstream Forgejo chart..."
helm dependency build "$chart_dir" >/dev/null

helm upgrade --install forgejo "$chart_dir" --namespace "$namespace" "$@"
