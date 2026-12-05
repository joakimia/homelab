#!/usr/bin/env bash
# Installs or upgrades the forgejo-runner release (Forgejo Actions runners with Docker-in-Docker).
# Creates forgejo-runner-registration if missing, with the registration token from
# $FORGEJO_RUNNER_TOKEN, else a hidden prompt in a terminal. Get the token in Forgejo under
# Site administration > Actions > Runners > Create new runner.
# Extra arguments are passed to helm upgrade, for example --values <profile overlay>.
set -euo pipefail
export LC_ALL=C  # English messages from bash and tools, whatever the local language

chart_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
namespace=hlab-ci-runners
# Must match defaultSecrets.registration in values.yaml.
secret_name=forgejo-runner-registration
secret_key=token

# Creates the Secret if it is missing; never overwrites it. The token goes through a private
# temporary file, not the command line (kubectl cannot always open /dev/stdin, e.g. over SSH).
# token_file is global for the EXIT trap.
create_secret() {
  local token=${FORGEJO_RUNNER_TOKEN:-}
  if kubectl get secret "$secret_name" -n "$namespace" >/dev/null 2>&1; then
    echo "Reusing the $secret_name Secret."
    return 0
  fi
  if [[ -z "$token" && -t 0 ]]; then
    read -r -s -p "Forgejo runner registration token (Site administration > Actions > Runners): " token
    echo >&2
  fi
  [[ -n "$token" ]] || { echo "Set FORGEJO_RUNNER_TOKEN (or run in a terminal) to create the $secret_name Secret." >&2; exit 1; }
  token_file="$(umask 077 && mktemp "${TMPDIR:-/tmp}/forgejo-runner-token.XXXXXX")"
  trap 'rm -f "$token_file"' EXIT
  printf '%s' "$token" > "$token_file"
  kubectl create secret generic "$secret_name" -n "$namespace" --from-file="$secret_key"="$token_file" >/dev/null
  rm -f "$token_file"
  echo "Created the $secret_name Secret."
}

for command in helm kubectl; do
  command -v "$command" >/dev/null || { echo "Required command not found: $command" >&2; exit 1; }
done

kubectl get namespace "$namespace" >/dev/null || { echo "Namespace $namespace is missing; install the platform chart with namespaces.ciRunners.enabled=true first." >&2; exit 1; }

create_secret
helm upgrade --install forgejo-runner "$chart_dir" --namespace "$namespace" "$@"
