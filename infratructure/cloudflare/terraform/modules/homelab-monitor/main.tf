data "cloudflare_zone" "homelab" {
  filter = {
    name = var.domain
  }
}

locals {
  account_id = data.cloudflare_zone.homelab.account.id
  zone_id    = data.cloudflare_zone.homelab.zone_id
  hostname   = "${var.hostname}.${var.domain}"
  sender     = "${var.sender_local_part}@${var.domain}"
}

# Shared by Alertmanager (the prometheus chart's Secret) and the Worker.
resource "random_password" "webhook_token" {
  length  = 48
  special = false
}

resource "cloudflare_workers_kv_namespace" "state" {
  account_id = local.account_id
  title      = var.name
}

# Turns on Email Routing for the zone and adds its MX and SPF records. A Worker can only send
# from an address in a zone with Email Routing, and only to verified destination addresses.
resource "cloudflare_email_routing_dns" "homelab" {
  zone_id = local.zone_id
}

# Cloudflare emails a verification link to this address; nothing is delivered until it is used.
resource "cloudflare_email_routing_address" "alerts" {
  account_id = local.account_id
  email      = var.alert_email
}

# One module: the logic (monitor.mjs) with the Workers-only entry appended.
resource "cloudflare_workers_script" "monitor" {
  account_id         = local.account_id
  script_name        = var.name
  main_module        = "monitor.mjs"
  content            = "${file("${path.module}/worker/monitor.mjs")}\n${file("${path.module}/worker/entry.mjs")}"
  compatibility_date = "2026-11-01"

  bindings = [
    { type = "kv_namespace", name = "STATE", namespace_id = cloudflare_workers_kv_namespace.state.id },
    { type = "send_email", name = "EMAIL", destination_address = var.alert_email },
    { type = "plain_text", name = "TARGETS", text = jsonencode(var.targets) },
    { type = "plain_text", name = "DOWN_AFTER_MINUTES", text = tostring(var.down_after_minutes) },
    { type = "plain_text", name = "DOMAIN", text = var.domain },
    { type = "plain_text", name = "MAIL_FROM", text = local.sender },
    { type = "secret_text", name = "MAIL_TO", text = var.alert_email },
    { type = "secret_text", name = "WEBHOOK_TOKEN", text = random_password.webhook_token.result },
    { type = "secret_text", name = "ACCESS_CLIENT_ID", text = var.access_client_id },
    { type = "secret_text", name = "ACCESS_CLIENT_SECRET", text = var.access_client_secret },
  ]

  depends_on = [cloudflare_email_routing_dns.homelab, cloudflare_email_routing_address.alerts]
}

resource "cloudflare_workers_cron_trigger" "monitor" {
  account_id  = local.account_id
  script_name = cloudflare_workers_script.monitor.script_name
  schedules   = [{ cron = var.schedule }]
}

# A more specific record than the tunnel's wildcard, so this host goes to the Worker.
resource "cloudflare_workers_custom_domain" "monitor" {
  account_id = local.account_id
  zone_id    = local.zone_id
  hostname   = local.hostname
  service    = cloudflare_workers_script.monitor.script_name
}

# The wildcard Access application would ask Alertmanager to log in. The Worker checks the
# bearer token itself.
resource "cloudflare_zero_trust_access_policy" "public" {
  account_id = local.account_id
  name       = "${var.name} public"
  decision   = "bypass"
  include    = [{ everyone = {} }]
}

resource "cloudflare_zero_trust_access_application" "monitor" {
  account_id = local.account_id
  name       = "Homelab ${var.hostname} (public)"
  type       = "self_hosted"
  domain     = local.hostname
  policies = [
    { id = cloudflare_zero_trust_access_policy.public.id, precedence = 1 },
  ]
}
