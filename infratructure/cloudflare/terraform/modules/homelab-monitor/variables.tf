variable "domain" {
  description = "Cloudflare zone the homelab is published under, for example joakimia.dev. Emails come from it."
  type        = string
}

variable "name" {
  description = "Name of the Worker and its KV namespace (account-wide, so unique per environment)."
  type        = string
}

variable "hostname" {
  description = "Subdomain the Worker answers on, without the Access login: Alertmanager posts to https://<hostname>.<domain>/."
  type        = string
  default     = "monitor"
}

variable "alert_email" {
  description = "Where emails go. Cloudflare sends a verification link to it once. Kept out of Git."
  type        = string
  sensitive   = true

  validation {
    condition     = can(regex("^[^@[:space:]]+@[^@[:space:]]+\\.[^@[:space:]]+$", var.alert_email))
    error_message = "alert_email must be one email address."
  }
}

variable "sender_local_part" {
  description = "Emails come from <sender_local_part>@<domain>."
  type        = string
  default     = "alerts"
}

variable "targets" {
  description = "URLs probed on every run. Only 2xx counts as up; redirects are not followed."
  type = list(object({
    name = string
    url  = string
  }))

  validation {
    condition     = alltrue([for target in var.targets : startswith(target.url, "https://")])
    error_message = "Every target url must start with https://."
  }
  validation {
    condition     = length(distinct([for target in var.targets : target.name])) == length(var.targets)
    error_message = "Target names must be unique (they key the stored state)."
  }
}

variable "down_after_minutes" {
  description = "A target, or Alertmanager's heartbeat, must be down this long before an email goes out."
  type        = number
  default     = 30
}

variable "schedule" {
  description = "Cron expression (UTC) for the probe runs."
  type        = string
  default     = "*/5 * * * *"
}

variable "access_client_id" {
  description = "Client ID of the Access service token the probes send to hosts behind the login."
  type        = string
}

variable "access_client_secret" {
  description = "Client secret of that service token."
  type        = string
  sensitive   = true
}
