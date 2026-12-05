#!/usr/bin/env bash
# Installs or upgrades the homelab release: the homelab's own apps from the base charts.
# Resources use the namespaces in the values; the release record is kept in default.
# Extra arguments are passed to helm upgrade, for example --values <profile overlay>.
# With homelab-discord-bot.enabled (work in progress), it also creates the discord-bot Secret if
# missing, from $DISCORD_BOT_TOKEN or a hidden prompt.
set -euo pipefail
export LC_ALL=C  # English messages from bash and tools, whatever the local language

chart_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Must match homelab-discord-bot.namespace and defaultSecrets.discord in values.yaml.
bot_namespace=hlab-backend-background-worker-apps
bot_secret=discord-bot
bot_key=token

# Creates the Discord bot token Secret if the values turn on the bot and it is missing; never
# overwrites it. The token goes through a private temporary file (token_file, global for the
# EXIT trap), not the command line.
create_discord_secret() {
  local token=${DISCORD_BOT_TOKEN:-}
  helm template homelab "$chart_dir" "$@" | grep -q 'name: DISCORD_BOT_TOKEN' || return 0
  kubectl get namespace "$bot_namespace" >/dev/null || { echo "Namespace $bot_namespace is missing; enable it in the platform chart first." >&2; exit 1; }
  if kubectl get secret "$bot_secret" -n "$bot_namespace" >/dev/null 2>&1; then
    echo "Reusing the $bot_secret Secret."
    return 0
  fi
  if [[ -z "$token" && -t 0 ]]; then
    read -r -s -p "Discord bot token (Developer Portal, Bot tab): " token
    echo >&2
  fi
  [[ -n "$token" ]] || { echo "Set DISCORD_BOT_TOKEN (or run in a terminal) to create the $bot_secret Secret." >&2; exit 1; }
  token_file="$(umask 077 && mktemp "${TMPDIR:-/tmp}/discord-token.XXXXXX")"
  trap 'rm -f "$token_file"' EXIT
  printf '%s' "$token" > "$token_file"
  kubectl create secret generic "$bot_secret" -n "$bot_namespace" --from-file="$bot_key"="$token_file" >/dev/null
  rm -f "$token_file"
  echo "Created the $bot_secret Secret."
}

for command in helm kubectl; do
  command -v "$command" >/dev/null || { echo "Required command not found: $command" >&2; exit 1; }
done

for namespace in hlab-frontend-apps hlab-tools; do
  kubectl get namespace "$namespace" >/dev/null || { echo "Namespace $namespace is missing; install the platform chart first." >&2; exit 1; }
done

# The homepage used to be its own release; Helm will not adopt resources another release owns.
if helm status homepage --namespace hlab-frontend-apps >/dev/null 2>&1; then
  echo "The old homepage release still owns the homepage resources. Remove it first (the page is down until this install finishes):" >&2
  echo "  helm uninstall homepage --namespace hlab-frontend-apps" >&2
  exit 1
fi

echo "Packaging the base charts..."
helm dependency build "$chart_dir" >/dev/null

create_discord_secret "$@"
helm upgrade --install homelab "$chart_dir" --namespace default "$@"
