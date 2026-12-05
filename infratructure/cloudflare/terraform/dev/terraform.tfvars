domain         = "joakimia.dev"
tunnel_name    = "homelab-rke2-cluster-dev"
origin_service = "https://traefik.hlab-networking.svc.cluster.local:8443"
# authentik and git (Forgejo): their own logins, and clients without a browser (OIDC calls,
# git over HTTPS, docker login, runner checkouts) cannot pass an Access login.
public_hosts = ["homepage", "authentik", "git"]
# https://joakimia.dev/ shows the homepage (its Ingress has joakimia.dev as an extra host).
public_apex = true
# Probed from Cloudflare every 5 minutes (the homelab-monitor Worker); hosts behind Access get
# the probe service token.
monitor_targets = [
  { name = "homepage", url = "https://joakimia.dev/" },
  { name = "grafana", url = "https://grafana.joakimia.dev/api/health" },
  { name = "prometheus", url = "https://prometheus.joakimia.dev/-/ready" },
  { name = "argocd", url = "https://argocd.joakimia.dev/healthz" },
  { name = "forgejo", url = "https://git.joakimia.dev/api/healthz" },
]
