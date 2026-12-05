# Local LLM (work in progress)

**Status: plan and first charts; nothing is deployed.** The nodes do not have the memory or GPU for a useful model yet. This note records the intended setup so the pieces fit when hardware arrives.

## Goal

A model running in the RKE2 cluster that I talk to mainly through Discord, and later local agents that use the same model. Everything stays inside the cluster: the inference server is never published through the Cloudflare Tunnel.

```text
Discord ◀──gateway (outbound 443)── discord-bot (llmcord) ──HTTP /v1──▶ homelab-llm (llama.cpp or vLLM)
                                                                          │ model cache on a PVC
agents (later) ──HTTP /v1────────────────────────────────────────────────┘
```

## Pieces

| Piece | Chart | Status |
|---|---|---|
| Inference server, OpenAI-compatible `/v1` on port 8080 | [`homelab-llm`](../../../helm/charts/homelab-llm/README.md) | Renders and is tested; llama.cpp verified locally in Docker (non-root, read-only root). Not in a profile. |
| Discord bot ([llmcord](https://github.com/jakobdylanc/llmcord)) | `homelab-discord-bot` alias in [`homelab`](../../../helm/charts/homelab/README.md) | Renders and is tested; off. Needs an image built into the Forgejo registry. |
| Agents | [`homelab-ai-agent`](../../../helm/charts/homelab-ai-agent/README.md) | Scaffold. |

## Inference engine

- **Start on CPU with llama.cpp** (`engine: llama-cpp`): quantized GGUF models (4-bit) run in RAM. A Qwen3 8B model at Q4 needs about 6 GB and answers slowly but usefully; small models (Qwen3 0.6B–4B) fit easily.
- **Move to vLLM with a GPU** (`engine: vllm`): faster, batches parallel requests, serves full-precision or AWQ/FP8 weights. Needs an NVIDIA GPU on a node, the NVIDIA GPU Operator (driver, container toolkit, device plugin, `nvidia` RuntimeClass) on RKE2, and `gpu.count`.
- Ollama would also work (it serves `/v1` too), but llama.cpp gives the same CPU path with pinned images and plain flags.

## Models to try

- **Qwen3** (Alibaba, Apache 2.0): sizes from 0.6B to 235B (mixture of experts); the 4B–14B models fit a single consumer GPU or, quantized, a CPU node with enough RAM.
- **Amazon Ergo** (released 2026-12-01, open weights on Hugging Face; commercial use is allowed, and only large hosted services need a separate agreement): a 1.1T-parameter mixture-of-experts model with 55B active parameters, built for agentic coding, with vLLM support. It needs data-center GPUs, far beyond this homelab; try it through a hosted API, or wait for smaller variants.

## Constraints

- **Network:** the LLM Service accepts traffic only from the bot and agents (NetworkPolicy); the bot needs egress to Discord (443) and to the LLM Service. No Ingress for either.
- **Storage:** model files live on the StatefulSet claim (`/models`), kept on uninstall; Longhorn when the model must survive a node loss, `homelab-pvc-storage` otherwise.
- **Secrets:** the Discord bot token and an optional Hugging Face token are Kubernetes Secrets created by the install scripts, never values.

## Later

- Observability: scrape the inference server's `/metrics` (tokens, latency, queue), a Grafana dashboard, and OTLP traces from agents to Alloy and Tempo.
- Management: a model registry or download job, and possibly a gateway (for example LiteLLM) in front of several models.
- Agents: workers built on `homelab-background-worker-app` or `homelab-cron-job` that call `/v1` and use tools with narrow RBAC.
