# Prometheus chart

Installs [Prometheus](https://prometheus.io/), [Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/), the Prometheus Operator, kube-state-metrics, and node-exporter in `hlab-observability`. It wraps the upstream [kube-prometheus-stack](https://github.com/prometheus-community/helm-charts/tree/main/charts/kube-prometheus-stack) chart, pinned in `Chart.yaml` and `Chart.lock`, and adds the homelab's alert rules, the Alertmanager configuration, and an Ingress for the UI.

- **Scraping.** ServiceMonitors from upstream cover the API server, kubelets and cAdvisor, CoreDNS, kube-state-metrics, node-exporter, and the stack itself. Pods annotated `prometheus.io/scrape: "true"` (Traefik) are scraped by the extra `kubernetes-pods` job. Prometheus picks up PrometheusRules, ServiceMonitors, PodMonitors, and Probes from every namespace and release.
- **OTLP.** The receiver is on, so Alloy pushes OTLP metrics to `http://prometheus-prometheus:9090/api/v1/otlp`.
- **Services.** Grafana queries `http://prometheus-prometheus:9090` and reads alerts and silences from `http://prometheus-alertmanager:9093`. The Prometheus UI is at `https://prometheus.homelab.com:8443/`. Alertmanager has no Ingress; use Grafana (Alerting) or `kubectl port-forward svc/prometheus-alertmanager 9093`.

Prometheus has no login. With `ingress.auth.enabled` (the MicroK8s overlay), Authelia guards the route. On RKE2, Cloudflare Access guards it.

## Install

Installed by the profiles after `platform`. Alone: `./scripts/install.sh --wait`. The script:

1. runs `helm dependency build` (`charts/` is ignored by Git);
2. applies the operator's CRDs with a server-side apply, since Helm installs a chart's `crds/` only on the first install;
3. creates the `alertmanager-webhook` Secret when `notifications.enabled` is on (from `$ALERTMANAGER_WEBHOOK_TOKEN` or a prompt; `tofu output -raw monitor_webhook_token`);
4. runs `helm upgrade --install`.

To upgrade, change `version` in `Chart.yaml` and run `helm dependency update`.

**Moving from the old standalone chart** (0.1.x): the upgrade replaces the `prometheus-server` StatefulSet with the operator's `prometheus-prometheus-0`, and metrics start over. The old claim `storage-volume-prometheus-server-0` stays until you delete it; the script reminds you.

## Alerts and notifications

- **Upstream default rules** from the kubernetes-mixin, the node-mixin, and the Prometheus and Alertmanager projects, for example `KubePodCrashLooping`, `KubeDeploymentReplicasMismatch`, `TargetDown`, `KubePersistentVolumeFillingUp`, `NodeFilesystemAlmostOutOfSpace`, and the always-firing `Watchdog`. Etcd, the scheduler, the controller manager, and kube-proxy are not scraped (RKE2 and MicroK8s keep them on localhost), so their rules are off too.
- **Homelab rules** in `alerts/*.yaml`, rendered into the `homelab-alerts` PrometheusRule by `templates/prometheusrule.yaml`. The `Homelab*Down` rules are `critical` after 30 minutes: a Deployment, StatefulSet, or DaemonSet with no available pod, or a node that is not Ready. The Traefik rules cover the 5xx rate and certificates that expire within 14 days.
- **Routing**, rendered by `templates/secret.yaml`. Alertmanager reads its configuration from a Secret, which holds no credentials. With `notifications.enabled`, alerts with a severity in `notifications.severities` (default `critical`) are posted to `<url>/alertmanager`. The `Watchdog` is posted to `<url>/heartbeat` every `heartbeatInterval`. Everything else is only shown in Alertmanager and Grafana. The URL is the `homelab-monitor` Cloudflare Worker ([infratructure/cloudflare](../../../infratructure/cloudflare/README.md)). It emails the alerts, and it emails when the heartbeat has stopped for 30 minutes (cluster, Prometheus, or Alertmanager down) or a public URL has been down for 30 minutes.

`tests/check.sh alerts` runs `promtool check rules`, the unit tests in `tests/helm/charts/prometheus/*.promtool.yml`, and `amtool check-config` on each profile's rendered configuration.

## Values

Upstream values go under `kube-prometheus-stack:`. This chart sets:

| Value | Default | Purpose |
|---|---|---|
| `host` | `prometheus.homelab.com` | Ingress hostname. |
| `ingress.tls.enabled` / `clusterIssuer` | `true` / `homelab-ca` | HTTPS with a cert-manager certificate. |
| `ingress.auth.enabled` / `middleware` | `false` / `authelia@file` | Login through Authelia; the route is then HTTPS only. |
| `ingress.backend.service` / `port` | `prometheus-prometheus` / `9090` | Service behind the Ingress. |
| `notifications.enabled` / `url` | `false` / `""` | Send alerts and the heartbeat to the monitor Worker (`https://` URL, required when enabled). |
| `notifications.severities` | `[critical]` | Severities that are emailed. |
| `notifications.heartbeatInterval` | `10m` | How often the `Watchdog` heartbeat is sent. |
| `notifications.tokenSecret` | `alertmanager-webhook` / `token` | Bearer token Secret; also list it in `alertmanager.alertmanagerSpec.secrets`. |
| `fullnameOverride` | `prometheus` | Service names `prometheus-prometheus`, `prometheus-alertmanager`. |
| `prometheus.prometheusSpec.retention` / `retentionSize` | `3d` / `3GB` | Whichever is reached first. |
| `prometheus.prometheusSpec.storageSpec` | 4Gi, `homelab-pvc-storage` | TSDB volume (StatefulSet claim, kept on uninstall). |
| `alertmanager.alertmanagerSpec.storage` | 1Gi, `homelab-pvc-storage` | Silences and notification state. |
| `prometheusOperator.admissionWebhooks.enabled` | `false` | No webhook for the API server to reach, and no certificate Job. |
| `prometheus-node-exporter.namespaceOverride` | `hlab-observability-agents` | Privileged namespace for the node-exporter DaemonSet. |

node-exporter needs `hostNetwork`, `hostPID`, and `hostPath`, which the `baseline` level of `hlab-observability` forbids, so the schema requires `namespaceOverride` to point elsewhere.

## Templates

`ingress.yaml`, `prometheusrule.yaml` (homelab rules from `alerts/`), `secret.yaml` (Alertmanager configuration).
