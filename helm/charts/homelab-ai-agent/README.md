# Homelab AI agent chart

**Status: scaffold, work in progress.** Nothing is implemented; the files here are empty placeholders.

Meant for local agentic workflows: workers that call the local LLM ([`homelab-llm`](../homelab-llm/README.md)) through its OpenAI-compatible endpoint, run tools, and keep state in PostgreSQL. Planned:

- Likely an alias of [`homelab-background-worker-app`](../homelab-background-worker-app/README.md) (long-running agents) or [`homelab-cron-job`](../homelab-cron-job/README.md) (scheduled ones) in the `homelab` chart, rather than a chart of its own.
- Observability: traces and metrics over OTLP to Alloy, so agent runs and LLM calls show up in Tempo and Prometheus; token counts and latency from the inference server's `/metrics`.
- Only the RBAC and network access each agent's tools need.

See the [local LLM design note](../../../docs/architecture-overview/local-llm/README.md).
