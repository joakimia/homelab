# Homelab LLM chart

**Status: work in progress, not deployed.** The chart renders and is tested, but no profile installs it: the nodes do not have the memory or GPU for a useful model yet. See the [local LLM design note](../../../docs/architecture-overview/local-llm/README.md).

An OpenAI-compatible inference server for one local model, as a StatefulSet in `hlab-ai`:

- `engine: llama-cpp` (default): the [llama.cpp](https://github.com/ggml-org/llama.cpp) server on CPU with a quantized GGUF model.
- `engine: vllm`: [vLLM](https://github.com/vllm-project/vllm) on an NVIDIA GPU (`gpu.count`), for larger models and parallel requests.

Both serve `/v1/chat/completions`, `/v1/models`, `/health`, and Prometheus `/metrics` on port 8080. The Service is cluster-internal: `http://homelab-llm.hlab-ai.svc.cluster.local:8080/v1`. There is no Ingress, and the server must never be published through the Cloudflare Tunnel (it has no login). The first start downloads the model from Hugging Face into the claim, so the startup probe allows an hour.

## Install

Not in any `deploy-set.json`. Once the `hlab-ai` namespace exists (platform chart) and a node fits the model: `./scripts/install.sh --values <overlay> --wait`, with an overlay that sets at least `model.id`.

Gated models need a Hugging Face token: create a Secret (for example `huggingface-token`, key `token`) and add it under `secrets` with `env: {HF_TOKEN: token}`.

## Values

| Value | Default | Purpose |
|---|---|---|
| `namespace` / `name` | `hlab-ai` / `homelab-llm` | Namespace and resource names. |
| `engine` | `llama-cpp` | `llama-cpp` or `vllm`; the chart builds the engine's arguments. `vllm` needs `gpu.count` ≥ 1. |
| `image.repository` / `tag` | `ghcr.io/ggml-org/llama.cpp` / `server-v1.1.1` | Change with `engine` (`vllm/vllm-openai`, or a `server-cuda-*` llama.cpp tag for a GPU). |
| `resources` | 2 CPU, 8Gi, limit 16Gi | Size to the model; a 4-bit 8B model needs about 6Gi. |
| `gpu.count` / `runtimeClassName` | `0` / `""` | `nvidia.com/gpu` limit and the GPU Operator's RuntimeClass (`nvidia`). |
| `securityContext` / `podSecurityContext` | uid 65534, read-only root / `fsGroup: 65534` | Verified for llama.cpp; not yet for vLLM. |
| `probes.*` | `/health` on `http` | Startup allows 360 × 10 s for the first download. |
| `service.port` | `8080` | Container and Service port (1024 or higher). |
| `model.id` | required | llama.cpp: GGUF repo with optional `:<quant>` (`Qwen/Qwen3-8B-GGUF:Q4_K_M`); vLLM: repo id (`Qwen/Qwen3-8B`). |
| `model.servedName` | `""` (= `id`) | Model name clients send. |
| `model.contextSize` | `8192` | Context window; memory grows with it. |
| `storage.storageClassName` / `size` | `homelab-pvc-storage` / `50Gi` | Model cache claim (`/models`), kept on uninstall. |
| `shmSize` | `2Gi` | `/dev/shm` in RAM, needed by vLLM. |
| `extraArgs` | `[]` | More engine arguments, one item each (llama-server takes `--flag value`, not `--flag=value`). |
| `defaultEnv` | `HOME`, `HF_HOME`, `LLAMA_CACHE` | Caches on the claim; `HOME` on `/tmp`. |

## Templates

`statefulset.yaml`, `service.yaml` (with `prometheus.io/scrape` annotations).
