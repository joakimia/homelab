# Dev environment: *.joakimia.dev through a tunnel to the RKE2 cluster on Proxmox.
module "homelab_edge" {
  source = "../modules/homelab-edge"

  domain         = var.domain
  tunnel_name    = var.tunnel_name
  origin_service = var.origin_service
  public_hosts   = var.public_hosts
  access_emails  = [for email in split(",", var.access_emails) : trimspace(email) if trimspace(email) != ""]
  public_apex    = var.public_apex
}

# Probes the hosts from outside and emails alert_email: a host down for 30 minutes, a lost
# Alertmanager heartbeat, and every notification Alertmanager forwards.
module "homelab_monitor" {
  source = "../modules/homelab-monitor"

  domain               = var.domain
  name                 = "homelab-monitor-dev"
  alert_email          = var.alert_email
  targets              = var.monitor_targets
  access_client_id     = module.homelab_edge.probe_client_id
  access_client_secret = module.homelab_edge.probe_client_secret
}
