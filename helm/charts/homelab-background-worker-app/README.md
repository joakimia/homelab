# Homelab background worker chart

Base chart for a long-running worker without a Service or Ingress: a Deployment with optional config folder and Secrets. The [`homelab`](../homelab/README.md) chart uses it for `homelab-discord-bot` (off by default, work in progress).

The worker's output goes to the pod log, so Alloy ships it to Loki.

## Install

Normally included by the `homelab` chart. As its own release: `./scripts/install.sh <release> --values <worker values> --wait`. The values must set `name` and `image`.

## Values

| Value | Default | Purpose |
|---|---|---|
| `namespace` | `hlab-backend-background-worker-apps` | Namespace of the resources (disabled in the platform chart until a worker runs). |
| `name` | required | Resource names and `app.kubernetes.io/name`. |
| `image.repository` / `tag` | required | Worker image. |
| `replicaCount` | `1` | Pods are replaced, not rolled (`Recreate`), so two copies never run at once. |
| `securityContext` | uid 65534, no capabilities, read-only root | `/tmp` is a writable `emptyDir`; `HOME` points there. |
| `probes.startup|readiness|liveness` | exec `kill -0 1` | A worker has no port: the defaults only check that PID 1 runs (the image needs `sh`). Override them when the app has a health file or endpoint. |
| `command` / `args` / `workingDir` | image defaults | Container command, arguments, and working directory. |
| `config.configMap` / `mountPath` | off / `/config` | An existing ConfigMap mounted read-only as a folder (a parent chart can fill it from its files). Updates appear within about a minute, without a restart. |
| `defaultEnv` / `env`, `defaultSecrets` / `secrets` | `HOME=/tmp` | Environment and Secrets, as in the other workload charts. |

The pod mounts no ServiceAccount token: workers here do not use the Kubernetes API.

## Templates

`deployment.yaml`.
