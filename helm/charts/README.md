# Helm charts

All charts the homelab can use. A cluster profile in `../deployment/<env>/<cluster>/` decides which of them are deployed. The UTM development profile ([README](../deployment/dev/local-microk8s-cluster-dev/README.md)) deploys:

| Chart | Namespace | What it does |
|---|---|---|
| [`platform`](platform/README.md) | `default` | Namespaces, Pod Security labels, NetworkPolicies, StorageClass. Always first. |
| [`cert-manager`](cert-manager/README.md) | `hlab-platform` | Upstream cert-manager 1.21.2; issues the Ingress certificates. |
| [`cert-issuers`](cert-issuers/README.md) | `hlab-platform` | `homelab-ca` ClusterIssuer backed by a local CA that the Mac trusts; optional Let's Encrypt issuers. |
| [`traefik`](traefik/README.md) | `hlab-networking` | Ingress controller on host ports 8080 (HTTP) and 8443 (HTTPS). |
| [`postgres`](postgres/README.md) | `hlab-database` | PostgreSQL with a PVC; creates `postgres-credentials`. |
| [`pgbouncer`](pgbouncer/README.md) | `hlab-database` | Connection pool on 6432. |
| [`pgadmin`](pgadmin/README.md) | `hlab-frontend-apps` | pgAdmin on 5050, `https://pgadmin.homelab.com:8443/`. |
| [`homelab`](homelab/README.md) | `hlab-frontend-apps`, `hlab-tools` | The homelab's own apps from the base charts: the homepage (`https://homepage.homelab.com:8443/`) and a daily cleanup of old Failed pods and finished Jobs. |
| [`authelia`](authelia/README.md) | `hlab-platform` | Login portal, `https://auth.homelab.com:8443/` (MicroK8s profile only). |
| [`prometheus`](prometheus/README.md) | `hlab-observability` | Upstream kube-prometheus-stack: Prometheus, Alertmanager, the operator, kube-state-metrics, node-exporter in `hlab-observability-agents`; upstream and homelab alert rules; 3 days of metrics. |
| [`grafana-loki`](grafana-loki/README.md) | `hlab-observability` | Upstream Loki, one pod with filesystem storage; 3 days of logs. |
| [`grafana-tempo`](grafana-tempo/README.md) | `hlab-observability` | Upstream Tempo, single binary; 3 days of traces. |
| [`grafana-alloy`](grafana-alloy/README.md) | `hlab-observability` | Upstream Alloy: pod logs and Kubernetes events to Loki, OTLP to Prometheus, Loki, and Tempo. |
| [`grafana`](grafana/README.md) | `hlab-observability` | Upstream Grafana, `https://grafana.homelab.com:8443/`, with Prometheus, Alertmanager, Loki, and Tempo as data sources and the Homelab dashboards (nodes, workloads, logs and events). |

The [RKE2 development profile](../deployment/dev/homelab-rke2-cluster-dev/README.md) is deployed on Proxmox and adds:

| Chart | Namespace | What it does |
|---|---|---|
| [`local-path-provisioner`](local-path-provisioner/README.md) | `hlab-storage` | Node-local volumes for `homelab-pvc-storage` on clusters without a storage addon. |
| [`longhorn`](longhorn/README.md) | `hlab-storage` | Upstream Longhorn, opt-in `longhorn` StorageClass with two replicas. |
| [`authentik`](authentik/README.md) | `hlab-platform` | Upstream authentik identity provider on the in-cluster PostgreSQL, `https://authentik.joakimia.dev/`. |
| [`cloudflared`](cloudflared/README.md) | `hlab-networking` | Cloudflare Tunnel connector: `*.joakimia.dev` from Cloudflare to Traefik. |
| [`forgejo`](forgejo/README.md) | `hlab-devtools` | Upstream Forgejo: private Git, packages, and container registry at `https://git.joakimia.dev/` (own login, no Access), on the in-cluster PostgreSQL. |
| [`forgejo-runner`](forgejo-runner/README.md) | `hlab-ci-runners` | Forgejo Actions runner with a Docker-in-Docker sidecar (privileged namespace). |
| [`argo-cd`](argo-cd/README.md) | `hlab-gitops` | Upstream Argo CD 3.6, `https://argocd.joakimia.dev/` behind Access. |
| [`argo-cd-apps`](argo-cd-apps/README.md) | `hlab-gitops` | ApplicationSet: one Application per release in the profile's `deploy-set.json`, synced from `main`. |

In this profile, `cert-issuers` also adds the `letsencrypt` and `letsencrypt-staging` ClusterIssuers (DNS-01 through Cloudflare), and every Ingress uses `letsencrypt` with a `*.joakimia.dev` host. Alertmanager (`prometheus` chart) sends critical alerts and a heartbeat to the Cloudflare monitor Worker, which sends the emails.

The UTM and Proxmox profiles deploy the charts listed above. The other directories are not deployed:

- **Local LLM (work in progress, waiting for hardware):** [`homelab-llm`](homelab-llm/README.md) (OpenAI-compatible inference server: llama.cpp on CPU, vLLM on a GPU; renders and is tested) and the `homelab-discord-bot` entry in the `homelab` chart (off by default). [`homelab-ai-agent`](homelab-ai-agent/README.md) is a scaffold. Design: [docs/architecture-overview/local-llm](../../docs/architecture-overview/local-llm/README.md).
- The rest are scaffolds.

## Base charts

Small generic charts that the `homelab` chart includes as local dependencies, each under an alias:

| Chart | What it makes |
|---|---|
| [`homelab-static-web-app`](homelab-static-web-app/README.md) | Caddy serving files from the values, with Service and Ingress. |
| [`homelab-cron-job`](homelab-cron-job/README.md) | CronJob running a shell script, with optional cluster-wide RBAC. |
| [`homelab-shared-pvc`](homelab-shared-pvc/README.md) | PersistentVolumeClaim kept on uninstall, for files several workloads share. |
| [`homelab-background-worker-app`](homelab-background-worker-app/README.md) | A long-running worker without Service or Ingress (the Discord bot). |
| [`homelab-job`](homelab-job/README.md) | Scaffold: a one-off Job. |

## How a chart is laid out

```text
<chart>/
  Chart.yaml
  values.yaml           # every default the chart needs
  values.schema.json    # Helm validates values against it before rendering
  README.md
  scripts/install.sh    # creates the chart's Secrets, then helm upgrade --install
  templates/            # one file per Kubernetes resource
  <extra>/              # chart files such as dashboards/ or alerts/, in their own folder
```

Each template starts with `required` checks for the values it uses, for example `{{- $_ := required "image.tag is required" .Values.image.tag -}}`.

Workload charts share these values:

- `probes.startup|readiness|liveness`: full Kubernetes probes with a named port.
- `defaultEnv` (`ENV_VAR: value`) and `defaultSecrets` (`<purpose>: {name, env: {ENV_VAR: key}}`): what the chart needs; all required.
- `env` and `secrets`: empty in the chart. Profile overlays override or add entries here; Secrets you add must be created by hand. Installs fail if a Secret or key is missing.

## How it is deployed

`scripts/install.sh [helm flags]` installs one chart. The profile's `deploy.sh` runs these scripts in the order of its `deploy-set.json`, adding the profile's `<chart>/values.yaml` overlay and flags such as `--wait`. From the Mac, the profile's `install.sh debian@<vm-ip>` copies the charts to the VM and deploys there, while `deploy.sh debian@<vm-ip>` deploys from the Mac against the VM's API. See [`../README.md`](../README.md) for the `deploy-set.json` format.
