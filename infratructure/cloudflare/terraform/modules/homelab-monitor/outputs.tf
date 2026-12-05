output "url" {
  description = "Base URL of the Worker: Alertmanager posts to <url>/alertmanager and <url>/heartbeat."
  value       = "https://${local.hostname}"
}

output "webhook_token" {
  description = "Bearer token Alertmanager sends to the Worker (the prometheus chart's Secret)."
  value       = random_password.webhook_token.result
  sensitive   = true
}
