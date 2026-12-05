# Offline tests of the homelab-monitor module with a mocked Cloudflare provider (see
# homelab-edge.tftest.hcl). The Worker's logic is tested in homelab-monitor.test.mjs.

mock_provider "cloudflare" {
  mock_data "cloudflare_zone" {
    defaults = {
      zone_id = "zone-id"
      account = { id = "account-id", name = "test" }
    }
  }
  mock_resource "cloudflare_workers_kv_namespace" {
    defaults = {
      id = "kv-id"
    }
  }
}

variables {
  domain               = "example.dev"
  name                 = "homelab-monitor-test"
  alert_email          = "owner@example.net"
  access_client_id     = "client-id"
  access_client_secret = "client-secret"
  targets = [
    { name = "homepage", url = "https://example.dev/" },
    { name = "grafana", url = "https://grafana.example.dev/api/health" },
  ]
}

run "worker_has_its_bindings_and_schedule" {
  module {
    source = "../modules/homelab-monitor"
  }

  command = apply

  assert {
    condition     = { for binding in cloudflare_workers_script.monitor.bindings : binding.name => binding.type } == { STATE = "kv_namespace", EMAIL = "send_email", TARGETS = "plain_text", DOWN_AFTER_MINUTES = "plain_text", DOMAIN = "plain_text", MAIL_FROM = "plain_text", MAIL_TO = "secret_text", WEBHOOK_TOKEN = "secret_text", ACCESS_CLIENT_ID = "secret_text", ACCESS_CLIENT_SECRET = "secret_text" }
    error_message = "The Worker needs KV, send_email, its settings, and the tokens as secrets."
  }
  assert {
    condition     = one([for binding in cloudflare_workers_script.monitor.bindings : binding.destination_address if binding.name == "EMAIL"]) == "owner@example.net"
    error_message = "send_email may only send to the alert address."
  }
  assert {
    condition     = one([for binding in cloudflare_workers_script.monitor.bindings : binding.namespace_id if binding.name == "STATE"]) == "kv-id"
    error_message = "STATE must be the module's KV namespace."
  }
  assert {
    condition     = jsondecode(one([for binding in cloudflare_workers_script.monitor.bindings : binding.text if binding.name == "TARGETS"])) == jsondecode(jsonencode(var.targets))
    error_message = "TARGETS must be the targets as JSON."
  }
  assert {
    condition     = one([for binding in cloudflare_workers_script.monitor.bindings : binding.text if binding.name == "MAIL_FROM"]) == "alerts@example.dev" && one([for binding in cloudflare_workers_script.monitor.bindings : binding.text if binding.name == "DOWN_AFTER_MINUTES"]) == "30"
    error_message = "Emails come from alerts@<domain>, after 30 minutes by default."
  }
  assert {
    condition     = one([for binding in cloudflare_workers_script.monitor.bindings : binding.text if binding.name == "WEBHOOK_TOKEN"]) == random_password.webhook_token.result && length(random_password.webhook_token.result) == 48
    error_message = "The Worker checks the generated webhook token."
  }
  assert {
    condition     = strcontains(cloudflare_workers_script.monitor.content, "export function createWorker") && strcontains(cloudflare_workers_script.monitor.content, "export default createWorker(EmailMessage)")
    error_message = "The script is monitor.mjs with entry.mjs appended."
  }
  assert {
    condition     = cloudflare_workers_cron_trigger.monitor.schedules[0].cron == "*/5 * * * *" && cloudflare_workers_cron_trigger.monitor.script_name == "homelab-monitor-test"
    error_message = "The probes run every 5 minutes."
  }
}

run "monitor_host_bypasses_access_and_email_is_routed" {
  module {
    source = "../modules/homelab-monitor"
  }

  command = apply

  assert {
    condition     = cloudflare_workers_custom_domain.monitor.hostname == "monitor.example.dev" && cloudflare_workers_custom_domain.monitor.service == "homelab-monitor-test"
    error_message = "The Worker answers on monitor.<domain>."
  }
  assert {
    condition     = cloudflare_zero_trust_access_application.monitor.domain == "monitor.example.dev" && cloudflare_zero_trust_access_policy.public.decision == "bypass"
    error_message = "monitor.<domain> must bypass the wildcard Access login; the Worker checks its own token."
  }
  assert {
    condition     = cloudflare_email_routing_address.alerts.email == "owner@example.net" && cloudflare_email_routing_dns.homelab.zone_id == "zone-id"
    error_message = "Email Routing must be on for the zone, with the alert address as a destination."
  }
  assert {
    condition     = output.url == "https://monitor.example.dev"
    error_message = "url is the base URL Alertmanager posts to."
  }
}

run "targets_must_use_https" {
  module {
    source = "../modules/homelab-monitor"
  }

  command = plan

  variables {
    targets = [{ name = "homepage", url = "http://example.dev/" }]
  }

  expect_failures = [var.targets]
}

run "target_names_must_be_unique" {
  module {
    source = "../modules/homelab-monitor"
  }

  command = plan

  variables {
    targets = [
      { name = "homepage", url = "https://example.dev/" },
      { name = "homepage", url = "https://homepage.example.dev/" },
    ]
  }

  expect_failures = [var.targets]
}
