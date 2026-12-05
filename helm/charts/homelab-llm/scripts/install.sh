#!/usr/bin/env bash
# Work in progress: installs or upgrades the local LLM inference server (homelab-llm). Not in
# any profile's deploy-set.json yet; run it by hand once a node has the memory (or GPU) for it.
# Extra arguments are passed to helm upgrade, for example --values <profile overlay>.
set -euo pipefail
export LC_ALL=C  # English messages from bash and tools, whatever the local language

chart_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
namespace=hlab-ai

usage() {
  echo "Usage: $0 --values <overlay with model.id> [helm flags]" >&2
  exit 2
}

[[ $# -ge 1 ]] || usage
[[ "$1" != -h && "$1" != --help ]] || usage

for command in helm kubectl; do
  command -v "$command" >/dev/null || { echo "Required command not found: $command" >&2; exit 1; }
done

kubectl get namespace "$namespace" >/dev/null || { echo "Namespace $namespace is missing; enable it in the platform chart first." >&2; exit 1; }

helm upgrade --install homelab-llm "$chart_dir" --namespace "$namespace" "$@"
