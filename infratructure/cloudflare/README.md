# Cloudflare

OpenTofu code for what the homelab uses in Cloudflare: a tunnel into the cluster, the wildcard DNS record, the Access login, an API token for cert-manager, and a monitor Worker that emails you when something is down. The dev environment is applied; its state is in R2, and `cd.yml` plans on pull requests and applies on merge to `main`.

```text
Browser ─HTTPS─▶ Cloudflare edge (*.<domain> certificate, Access login)
                     │  tunnel: cloudflared in the cluster connects out, no open ports at home
                     ▼
                 cloudflared pod ─HTTPS─▶ Traefik :8443 ─▶ Ingress for the requested host
```

| Folder | What it is |
|---|---|
| `terraform/modules/homelab-edge/` | Tunnel with one `*.<domain>` rule to Traefik, proxied wildcard CNAME, Access application for every subdomain (login with a one-time PIN sent to `access_emails`, or the probe service token), a bypass for `public_hosts`, optionally the bare domain (`public_apex`), and the cert-manager DNS-01 token. |
| `terraform/modules/homelab-monitor/` | The `homelab-monitor` Worker on `monitor.<domain>` (see [Monitor](#monitor)), its KV namespace, cron trigger, and Email Routing for the zone. |
| `terraform/dev/` | `joakimia.dev` → the RKE2 cluster (`homelab-rke2-cluster-dev`). The homepage and Authentik (its own login) are public; `https://joakimia.dev/` also shows the homepage. |

`joakimia.com` (prod) is not started. Add it as `terraform/prod/`, a copy of `dev/` with its own `terraform.tfvars` and state path.

## What the code does not create

Do these once in the Cloudflare dashboard:

1. Add the zone (`joakimia.dev`) and point the registrar to Cloudflare's name servers.
2. Open Zero Trust once. Choose a team name and the Free plan (up to 50 users). Terraform adds the One-time PIN login method.
3. Create the API token Terraform runs with (My Profile → API Tokens → Custom token):
   - Account: **Cloudflare Tunnel: Edit**, **Access: Apps and Policies: Edit**, **Access: Organizations, Identity Providers, and Groups: Edit**, **Access: Service Tokens: Edit**, **API Tokens: Edit**, **Workers Scripts: Edit**, **Workers KV Storage: Edit**, **Email Routing Addresses: Edit**
   - Zone `joakimia.dev`: **Zone: Read**, **DNS: Edit**, **Zone Settings: Edit** (turns on Email Routing)

   Keep it outside Git, for example in your password manager. The token can create other tokens, so treat it like an admin password.

4. Create the R2 bucket for the state: R2 → Create bucket `joakimia-homelab-tfstate` (private, no public access).
5. Create an R2 API token (R2 → Manage API tokens): **Object Read & Write**, only for that bucket. Keep its Access Key ID and Secret Access Key (the S3 credentials).
6. For CI, create a second API token like the one in step 3, but **without IP filtering** (GitHub's runners have changing addresses). Keep your IP-restricted token for the Mac.

## Use

Versions: OpenTofu 1.13.9 (`mise.toml`), Cloudflare provider 5.28.1 (`.terraform.lock.hcl`).

Put the tokens and your Access address in `.env.local` at the repository root (ignored by Git, `chmod 600`):

```sh
CLOUDFLARE_API_TOKEN=...                      # the token from step 3
CLOUDFLARE_ACCESS_EMAILS=you@example.com      # who may log in through Access, comma-separated
CLOUDFLARE_ALERT_EMAIL=you@example.com        # where the monitor sends its emails
R2_ACCESS_KEY_ID=...                          # the R2 token from step 5
R2_SECRET_ACCESS_KEY=...
```

`terraform/deploy.sh` loads `.env.local` when it exists, maps the names to what `tofu` reads, and runs `tofu` in the environment's folder:

```sh
infratructure/cloudflare/terraform/deploy.sh dev plan    # writes and prints ./.local/cloudflare/dev.tfplan
infratructure/cloudflare/terraform/deploy.sh dev apply   # applies exactly that plan
infratructure/cloudflare/terraform/deploy.sh dev init    # only init, for tofu output and other commands
```

The state is in R2 (`cloudflare/dev.tfstate` in the bucket) and holds the tunnel token and the cert-manager token. A `.tflock` object next to it locks it during plan and apply. The plan file holds secrets too; it is written under `.local/` (ignored) and deleted after apply.

**Moving from the local state (once):** with the R2 variables set, run `deploy.sh dev migrate`. It copies `.local/cloudflare/dev.tfstate` to R2 (`tofu init -migrate-state`). Then run `deploy.sh dev plan`, which should show no changes, and keep the old file as a backup until you are sure.

If a `*` record already exists in the zone, apply fails. Delete the record, or import it: `tofu import 'module.homelab_edge.cloudflare_dns_record.wildcard' '<zone_id>/<record_id>'`.

Then give the cluster the two secrets. The chart install scripts read them from the environment, or ask for them when you run a profile install from a terminal. `tofu output` reads the state from R2: run `deploy.sh dev init` first, and export the R2 keys as `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` in the folder `terraform/dev/`:

```sh
export TUNNEL_TOKEN="$(tofu output -raw tunnel_token)"                         # cloudflared chart
export CLOUDFLARE_DNS_API_TOKEN="$(tofu output -raw cert_manager_api_token)"   # cert-issuers chart
export ALERTMANAGER_WEBHOOK_TOKEN="$(tofu output -raw monitor_webhook_token)"  # prometheus chart (Alertmanager to the monitor)
```

## CI

`.github/workflows/cd.yml` runs `deploy.sh` for dev when files under `infratructure/cloudflare/` change:

- **Pull request** from this repository: plan, shown in the job summary. Forks get no secrets, so their PRs are skipped.
- **Push to `main`**, or a manual run on `main`: plan and apply. Only one apply runs at a time.

Both jobs use the GitHub environment `dev` and its secrets `CLOUDFLARE_API_TOKEN` (the CI token from step 6), `CLOUDFLARE_ACCESS_EMAILS`, `CLOUDFLARE_ALERT_EMAIL`, `R2_ACCESS_KEY_ID`, and `R2_SECRET_ACCESS_KEY`. Environment secrets need `environment: dev` on the job, so the PR plan uses the environment too:

- Keep **Deployment branches** at "No restriction", or PR plans cannot read the secrets.
- Do not add **Required reviewers**, or every PR plan waits for approval as well. Merging to `main` is the approval. For a gate on apply only, add a second environment for plans with a read-only token.

The plan job runs code from the PR branch with the secrets. In a public repository only people with write access can open PRs from branches here; keep it that way.

Plans do not show the addresses (`access_emails` and `alert_email` are sensitive) or the token outputs, and `deploy.sh` masks each address in the logs.

## Monitor

The `homelab-monitor` Worker watches the homelab from outside, so it also notices when the whole cluster or the home connection is down. It emails `CLOUDFLARE_ALERT_EMAIL`:

```text
Cron (every 5 min) ─▶ Worker ─HTTPS─▶ monitor_targets (Access service token for hosts behind the login)
Alertmanager ─POST /heartbeat (Watchdog, every ~10 min)─▶ Worker ─▶ email when silent for 30 min
Alertmanager ─POST /alertmanager (alerts)──────────────▶ Worker ─▶ email right away
```

- **Probes.** Each URL in `monitor_targets` (`terraform.tfvars`) is fetched every 5 minutes. Only 2xx is up; redirects are not followed, so a redirect to the Access login counts as down. After 30 minutes down (`down_after_minutes`) one email goes out, and one more when the host is back.
- **Heartbeat.** Alertmanager sends its always-firing `Watchdog` alert to `/heartbeat`. No heartbeat for 30 minutes means the cluster, Prometheus, or Alertmanager is down, and you get one email.
- **Alerts.** Alertmanager forwards notifications to `/alertmanager`; the rules themselves wait (`for: 30m`), so the Worker emails at once.
- Both paths need `Authorization: Bearer <monitor_webhook_token>`. Wrong token: 401; other paths: 404. `monitor.<domain>` bypasses the Access login (Alertmanager cannot log in), and the token is the protection.
- Emails come from `alerts@<domain>` through Email Routing, which this code turns on for the zone. That adds Cloudflare's MX and SPF records to `joakimia.dev`. The Worker can only send to the verified destination address.

**Once after the first apply:** Cloudflare emails a verification link to `CLOUDFLARE_ALERT_EMAIL`. Open it, or no email is delivered. The probe service token expires after a year; after that, every target behind Access reports down, so mark it for replacement in `terraform/dev/` (`deploy.sh dev init`, then `tofu taint module.homelab_edge.cloudflare_zero_trust_access_service_token.probe`) and run `deploy.sh dev plan` and `apply`.

The Free plan covers this: 100,000 Worker requests a day, cron triggers, 50 outbound requests per run, and 1,000 KV writes a day. The Worker therefore writes its state (one key for down targets, one for the heartbeat) only when something changes, and the heartbeat at most every 5 minutes.

The logic is in `worker/monitor.mjs` and tested with Node (`tests/check.sh terraform`); `worker/entry.mjs` is appended to it at upload.

## Things to know

- The free edge certificate covers `joakimia.dev` and one level below it (`grafana.joakimia.dev`). Deeper names (`grafana.lab.joakimia.dev`) need Advanced Certificate Manager.
- Every host goes through Cloudflare, also from the home network: the wildcard record points to the tunnel. `https://<host>:8443/` straight to the node still works with a hosts entry.
- cloudflared verifies Traefik's certificate for the requested host (`match_sn_ito_host`). Until cert-manager has issued the Let's Encrypt certificate, that host returns 502.
- More specific Access applications win, so `public_hosts` bypass the wildcard login. Everything else, including new apps, is behind the login by default.
- Cloudflare limits request bodies to 100 MB on the Free plan (uploads through pgAdmin, for example).
