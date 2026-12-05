# Homelab chart

The homelab's own apps in one release, built from the homelab base charts. Each app is a local dependency under an alias in `Chart.yaml`, configured under that alias in `values.yaml`:

| Alias | Base chart | Namespace | What it does |
|---|---|---|---|
| `homelab-frontend` | [`homelab-static-web-app`](../homelab-static-web-app/README.md) | `hlab-frontend-apps` | Start page at `https://homepage.homelab.com:8443/`. |
| `homelab-periodic-cleanup` | [`homelab-cron-job`](../homelab-cron-job/README.md) | `hlab-tools` | Daily at 03:30 UTC: deletes leftovers older than 7 days. |
| `homelab-shared-pvc` | [`homelab-shared-pvc`](../homelab-shared-pvc/README.md) | `hlab-filestore` | Shared claim; off by default, on (Longhorn, `ReadWriteMany`) in the RKE2 profile. |
| `homelab-discord-bot` | [`homelab-background-worker-app`](../homelab-background-worker-app/README.md) | `hlab-backend-background-worker-apps` | Work in progress, off: Discord front end for the local LLM. |

Files the apps use live in this chart, not in the values: `static-assets/` holds the homepage files (flat names; served within about a minute of an upgrade, without a restart; `.html` files are templates, so `index.html` lists the enabled homepage links), `scripts/periodic-cleanup.sh` the cleanup script, and `config/discord-bot.yaml` the Discord bot's settings (a template of the `homelab-discord-bot` values). `templates/configmap.yaml` puts them in ConfigMaps, which the base charts mount through `filesConfigMap` and `scriptConfigMap`.

Another app is one more alias of a base chart. Charts that wrap upstream software (Traefik, PostgreSQL, Grafana, …) stay separate releases.

## Periodic cleanup

`scripts/periodic-cleanup.sh`: in namespaces with the platform chart's `homelab.jamundsen.local/tier` label, the job deletes Failed pods that no Job owns (for example evicted pods) and finished Jobs that no CronJob owns, once they are older than `RETENTION_DAYS`. CronJobs keep their own history (`successfulJobsHistoryLimit`).

It does not touch metrics, logs, or traces: Prometheus (3 days), Loki (72h), and Tempo (72h) enforce their own retention, and deleting their files from outside would corrupt them. The job's own output is in Loki (`{namespace="hlab-tools", app="periodic-cleanup"}`), and its status is in Prometheus (`kube_cronjob_status_last_successful_time{cronjob="periodic-cleanup"}`, `kube_job_status_failed`).

Set `DRY_RUN: true` in `homelab-periodic-cleanup.defaultEnv` to only list what would be deleted. To run it now: `kubectl -n hlab-tools create job --from=cronjob/periodic-cleanup cleanup-now`.

## Discord bot (work in progress)

`homelab-discord-bot` runs [llmcord](https://github.com/jakobdylanc/llmcord): it answers Discord messages (DMs, or mentions in allowed channels) with the local model from [`homelab-llm`](../homelab-llm/README.md). It connects out to Discord's gateway and needs no Service or Ingress. It is off until the LLM runs. To turn it on:

1. Create a Discord application and bot in the Developer Portal, turn on "Message Content Intent", and invite the bot to your server.
2. llmcord publishes no image: build one from its `Dockerfile` and push it to the private Forgejo registry; set `image.repository` and `tag`.
3. In the profile overlay set `enabled: true`, `discord.allowedUserIds` (quoted IDs; with none llmcord would answer everyone), and `llm.model` (the name `homelab-llm` serves).
4. Run `scripts/install.sh` with `DISCORD_BOT_TOKEN` set (or answer the prompt): it creates the `discord-bot` Secret once.

llmcord rereads `config.yaml` on every message, so changes to the values apply after an upgrade without a restart. Verified so far: the image runs as uid 65534 with a read-only root, reads the rendered config, and stops at the Discord login without a real token.

## Install

Installed by the profiles after pgAdmin. Alone: `./scripts/install.sh --wait`. The script packages the base charts into `charts/` (`helm dependency build`; ignored by Git), so changes to a base chart take effect on the next install. The release record is kept in `default`; the resources use the namespaces above, which the platform chart creates.

The homepage used to be its own `homepage` release. Helm does not adopt resources another release owns, so remove that release once before the first install (the page is down until the install finishes); the script stops and says so:

```sh
helm uninstall homepage --namespace hlab-frontend-apps
```

## Values

| Value | Default | Purpose |
|---|---|---|
| `homelab-frontend.filesConfigMap` | `homepage-static-assets` | ConfigMap made from `static-assets/`. |
| `homelab-frontend.siteName` | `joakimia homelab` | Name in the start page's title, header, and footer. The page is public. |
| `homelab-frontend.links.<id>` | the UIs in both profiles; `longhorn` off | `title`, `url`, `enabled` of each link on the start page; a profile overrides fields by key or adds links. |
| `homelab-frontend.adminLinks.<id>` | `{}`; Proxmox in the RKE2 profile | `title`, `url`, `enabled`, and `how` (steps) for admin UIs outside the cluster, reached over Tailscale; shown in their own Admin section. `tests/check.sh charts` does not require an Ingress for them. |
| `homelab-frontend.ingress.catchAll` | `true` | `http://<node-ip>:8080/` opens the homepage too; off with `ingress.auth`. |
| `homelab-periodic-cleanup.enabled` | `true` | Install the cleanup CronJob. |
| `homelab-periodic-cleanup.scriptConfigMap` | `periodic-cleanup-script` | ConfigMap made from `scripts/periodic-cleanup.sh`. |
| `homelab-periodic-cleanup.schedule` | `30 3 * * *` | When it runs (UTC). |
| `homelab-periodic-cleanup.defaultEnv` | `RETENTION_DAYS: 7`, `DRY_RUN: false`, `NAMESPACE_LABEL` | What it deletes. |
| `homelab-periodic-cleanup.rbac.clusterRules` | list namespaces; list and delete pods and Jobs | Its ClusterRole. |
| `homelab-shared-pvc.enabled` | `false` | Create the shared claim. |
| `homelab-discord-bot.enabled` | `false` | Install the Discord bot (needs `image`, `discord.allowedUserIds`, `llm.model`). |
| `homelab-discord-bot.discord.allowedUserIds` / `adminUserIds` / `allowedChannelIds` | `[]` | Who may use the bot, who may switch models, and in which channels. Quote each ID. |
| `homelab-discord-bot.llm.baseUrl` / `model` / `systemPrompt` | `homelab-llm` Service / required / short prompt | The OpenAI-compatible endpoint and model llmcord uses. |

## Templates

`configmap.yaml` (the homepage files, the cleanup script, and the Discord bot settings). The rest comes from the base charts.
