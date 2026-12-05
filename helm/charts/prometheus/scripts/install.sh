#!/usr/bin/env bash
# Installs or upgrades Prometheus, Alertmanager, and the Prometheus Operator from the upstream
# kube-prometheus-stack chart pinned in Chart.lock.
# Applies the operator's CRDs first (Helm installs a chart's CRDs only on the first install).
# With notifications.enabled in the values, creates the alertmanager-webhook Secret if missing,
# from $ALERTMANAGER_WEBHOOK_TOKEN or a hidden prompt. OpenTofu creates the token:
#   tofu -chdir=infratructure/cloudflare/terraform/<env> output -raw monitor_webhook_token
# Extra arguments are passed to helm upgrade, for example --values <profile overlay>.
set -euo pipefail
export LC_ALL=C  # English messages from bash and tools, whatever the local language

chart_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
namespace=hlab-observability
# Must match notifications.tokenSecret in values.yaml.
secret_name=alertmanager-webhook
secret_key=token

# Server-side apply: the CRDs are too large for the last-applied annotation of a client-side apply.
apply_crds() {
  crd_file="$(umask 077 && mktemp "${TMPDIR:-/tmp}/prometheus-crds.XXXXXX")"
  trap 'rm -f "$crd_file"' EXIT
  helm template prometheus "$chart_dir" --include-crds --namespace "$namespace" "$@" \
    | awk '/^---/ { if (doc ~ /\nkind: CustomResourceDefinition\n/) print doc; doc = "" } { doc = doc $0 "\n" }
           END { if (doc ~ /\nkind: CustomResourceDefinition\n/) print doc }' > "$crd_file"
  [[ -s "$crd_file" ]] || { echo "No CRDs found in the kube-prometheus-stack chart." >&2; exit 1; }
  echo "Applying the Prometheus Operator CRDs..."
  kubectl apply --server-side --force-conflicts --field-manager=helm -f "$crd_file" >/dev/null
  rm -f "$crd_file"
}

# Creates the webhook token Secret if notifications are on and it is missing; never overwrites
# it. The token goes through a private temporary file (token_file, global for the EXIT trap).
create_secret() {
  local token=${ALERTMANAGER_WEBHOOK_TOKEN:-}
  helm template prometheus "$chart_dir" --namespace "$namespace" "$@" \
    | grep -q "credentials_file: /etc/alertmanager/secrets/$secret_name/" || return 0
  if kubectl get secret "$secret_name" -n "$namespace" >/dev/null 2>&1; then
    echo "Reusing the $secret_name Secret."
    return 0
  fi
  if [[ -z "$token" && -t 0 ]]; then
    read -r -s -p "Webhook token for the monitor Worker (tofu output -raw monitor_webhook_token): " token
    echo >&2
  fi
  [[ -n "$token" ]] || { echo "Set ALERTMANAGER_WEBHOOK_TOKEN (or run in a terminal) to create the $secret_name Secret." >&2; exit 1; }
  token_file="$(umask 077 && mktemp "${TMPDIR:-/tmp}/alertmanager-token.XXXXXX")"
  trap 'rm -f "$token_file"' EXIT
  printf '%s' "$token" > "$token_file"
  kubectl create secret generic "$secret_name" -n "$namespace" --from-file="$secret_key"="$token_file" >/dev/null
  rm -f "$token_file"
  echo "Created the $secret_name Secret."
}

for command in helm kubectl; do
  command -v "$command" >/dev/null || { echo "Required command not found: $command" >&2; exit 1; }
done

for ns in "$namespace" hlab-observability-agents; do
  kubectl get namespace "$ns" >/dev/null || { echo "Namespace $ns is missing; install the platform chart first." >&2; exit 1; }
done

echo "Fetching the upstream kube-prometheus-stack chart..."
helm dependency build "$chart_dir" >/dev/null

apply_crds "$@"
create_secret "$@"
helm upgrade --install prometheus "$chart_dir" --namespace "$namespace" "$@"

# The standalone Prometheus chart (before kube-prometheus-stack) left its data claim behind.
if kubectl get pvc storage-volume-prometheus-server-0 -n "$namespace" >/dev/null 2>&1; then
  echo "Note: the old claim storage-volume-prometheus-server-0 is no longer used. Delete it when you"
  echo "no longer need its metrics: kubectl -n $namespace delete pvc storage-volume-prometheus-server-0"
fi
