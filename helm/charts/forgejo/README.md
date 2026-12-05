# Forgejo chart

Installs [Forgejo](https://forgejo.org/) (Git hosting with issues, pull requests, a package and container registry, and Actions) in `hlab-devtools` at `https://git.homelab.com:8443/`. It wraps the upstream `forgejo-helm` chart, pinned in `Chart.yaml` and `Chart.lock`, with one replica of the rootless image. The database is the in-cluster PostgreSQL (`postgres` chart). The Ingress is this chart's own template. Runners are the separate [`forgejo-runner`](../forgejo-runner/README.md) chart.

Deployed by the RKE2 profile at `https://git.joakimia.dev/` (port 443 through Cloudflare Tunnel). It is the home of the private repositories, images, and CI; the public GitHub repository describes what the homelab runs.

## Install

Installed after `postgres`, whose profile overlay must add the role and database:

```yaml
roles:
  forgejo:
    name: forgejo
    options: [LOGIN]
    passwordSecret:
      name: postgres-forgejo
      key: PASSWORD
databases:
  forgejo:
    owner: forgejo
```

Alone: `./scripts/install.sh --values <profile>/forgejo/values.yaml --wait`. The script runs `helm dependency build` first (`charts/` is ignored by Git). To upgrade, change `version` in `Chart.yaml` (and `image.tag`) and run `helm dependency update`; read the upstream release notes first.

## Secrets

`scripts/install.sh` creates, if missing:

- `forgejo-postgres` (`PASSWORD`): copied from `hlab-database/postgres-forgejo`, which the postgres chart's installer generates. After changing that password, delete `forgejo-postgres` and rerun.
- `forgejo-admin` (`username`, `password`): from `FORGEJO_ADMIN_USERNAME` and `FORGEJO_ADMIN_PASSWORD`, a prompt, or the defaults (`forgejo-admin`, generated password, printed once). With `passwordMode: keepUpdated` the init container sets the password from the Secret on every start; change it there, not in the UI.

Forgejo generates its own secret keys into `app.ini` on the data claim on first start. The values cannot hold the database or admin password: the schema rejects them.

## Using it

- Sign-up is off and nothing is visible without a login (`REQUIRE_SIGNIN_VIEW`). The admin creates users.
- HTTPS only: SSH is off (`DISABLE_SSH`); clone with `https://<host>/<owner>/<repo>.git` and a personal access token. The upstream chart still creates the `forgejo-ssh` Service; nothing listens behind it.
- Container registry: `docker login <host>`, then `docker push <host>/<owner>/<image>:<tag>`. Other package types are listed under `<host>/<owner>/-/packages`.
- Actions: workflows in `.forgejo/workflows/` run on the runners of the `forgejo-runner` chart.

## Limits behind Cloudflare (RKE2)

- **Access.** Cloudflare Access blocks clients without a browser login, so `git`, `docker login`, and the runners' checkouts (which use `ROOT_URL`) only work when the host bypasses Access. Forgejo has its own login, so the host belongs in `public_hosts` in `infratructure/cloudflare/terraform/<env>/terraform.tfvars`.
- **Request size.** Cloudflare's free plan rejects request bodies over 100 MB, so pushing a large image layer through the tunnel fails. Push big images from a runner to the in-cluster Service instead.
- **Pulling private images on the nodes** needs credentials in RKE2's `registries.yaml`. Work in progress: not set up yet.

## Hardening

- Rootless image as uid 1000, all capabilities dropped, read-only root filesystem (temporary files on an `emptyDir` at `/tmp`), listens on 3000. The init containers use the same settings.
- Repositories, packages, LFS, and `app.ini` on one claim (`forgejo-data`), kept on uninstall (`helm.sh/resource-policy: keep`). The upstream chart uses a Deployment with `Recreate`, not a StatefulSet.
- No service account token.

## Values

| Value | Default | Purpose |
|---|---|---|
| `host` | `git.homelab.com` | Ingress hostname; must equal `forgejo.gitea.config.server.DOMAIN`. |
| `ingress.className` | `traefik` | IngressClass of the Ingress. |
| `ingress.tls.enabled` / `clusterIssuer` | `true` / `homelab-ca` | HTTPS with a cert-manager certificate (`forgejo-tls`). |
| `ingress.auth.enabled` / `middleware` | `false` / `authelia@file` | ForwardAuth in front of Forgejo's login; `git` and `docker` cannot pass it. |
| `forgejo.image.tag` | `15.0.12` | Forgejo version (`-rootless` is added). |
| `forgejo.persistence` | 10Gi, `homelab-pvc-storage`, claim `forgejo-data` | Data claim; `longhorn` on RKE2. |
| `forgejo.gitea.config.server.ROOT_URL` | `https://git.homelab.com:8443/` | Public URL; must start with `https://<host>`. |
| `forgejo.gitea.config.database` | `postgres.hlab-database:5432`, database and user `forgejo` | Connection to the postgres chart (directly, not through PgBouncer). |
| `forgejo.gitea.config.service` | registration off, sign-in to view | A private instance. |
| `forgejo.gitea.config.packages` / `actions` | enabled | Registry and Actions. |
| `forgejo.gitea.metrics.enabled` | `true` | `/metrics` on the http port, found through the `prometheus.io/*` pod annotations. |
| `forgejo.gitea.metrics.serviceMonitor.enabled` | `false` | A ServiceMonitor instead, where the Prometheus Operator CRDs exist. |
| `forgejo.resources` | 100m/256Mi, limit 1Gi | |

Upstream values go under `forgejo:` ([reference](https://code.forgejo.org/forgejo-helm/forgejo-helm)). Upstream probe handlers cannot be removed from a parent chart, so startup and liveness keep `tcpSocket`; readiness checks `/api/healthz`.

## Templates

`ingress.yaml`.
