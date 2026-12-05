# forgejo-runner chart

Runs [Forgejo Actions](https://forgejo.org/docs/latest/user/actions/) runners for the [`forgejo`](../forgejo/README.md) chart in `hlab-ci-runners`. Each replica is a StatefulSet pod with three containers:

- `register` (init): registers the runner once with the token from `forgejo-runner-registration`, named after the pod. The `.runner` file on the pod's claim keeps the registration across restarts.
- `runner`: `forgejo-runner daemon`, non-root (uid 1000), all capabilities dropped, read-only root filesystem. It reads `config.yml` from the chart's ConfigMap.
- `dind`: a Docker daemon (privileged) that runs the job containers. It listens on 2376 with TLS; the client certificate it generates is shared with the runner through an `emptyDir`, so other pods cannot use it.

The privileged sidecar is why the namespace has `podSecurityEnforce: privileged`: a job can do anything the Docker daemon can, so run only workflows you trust.

## Install

Installed after `forgejo`. Create a registration token in Forgejo under Site administration > Actions > Runners > Create new runner, then: `FORGEJO_RUNNER_TOKEN=<token> ./scripts/install.sh --values <profile>/forgejo-runner/values.yaml --wait`. Without the variable, the script asks in a terminal.

To register again (for example after deleting the runner in Forgejo), delete the pod's claim (`data-forgejo-runner-<n>`) and the pod.

## Secrets

`scripts/install.sh` creates `forgejo-runner-registration` (key `token`) if missing, from `FORGEJO_RUNNER_TOKEN` or a hidden prompt. It is needed only to register; the runner then uses the token in its `.runner` file.

## Jobs

- `runner.labels` maps `runs-on` names to job images, for example `docker:docker://node:22-bookworm`. Labels in `config.yml` override those stored at registration, so changing them needs no new registration.
- Jobs get no Docker socket (`container.docker_host: "-"`).
- Images and build layers live in an `emptyDir` (`dind.storage.sizeLimit`) and are gone after a restart. The action cache is on the claim.
- The runner talks to the in-cluster Service (`FORGEJO_INSTANCE_URL`), but `actions/checkout` clones from Forgejo's `ROOT_URL`. Behind Cloudflare Access that host must bypass the login (see the forgejo chart).
- Push images from a job to the in-cluster registry Service to stay under Cloudflare's 100 MB request limit.

## Values

| Value | Default | Purpose |
|---|---|---|
| `namespace` / `name` | `hlab-ci-runners` / `forgejo-runner` | |
| `image.tag` | `13.3.0` | forgejo-runner version. |
| `replicaCount` | `1` | Runners; each registers with the same token. |
| `resources` | 25m/64Mi, limit 256Mi | Runner container. |
| `securityContext` / `podSecurityContext` | non-root, read-only, no capabilities / `fsGroup: 1000` | The schema refuses a privileged runner. |
| `probes.*` | `test -s /data/.runner` | The runner has no HTTP endpoint. |
| `runner.capacity` / `timeout` / `labels` | `1` / `3h` / node 22 images | Rendered into `config.yml`. |
| `persistence.storageClass` / `size` | `homelab-pvc-storage` / `2Gi` | `.runner` and the action cache. |
| `dind.image.tag` | `29.10.1-dind` | Docker daemon. |
| `dind.resources` | 100m/256Mi, limit 4Gi | Jobs run inside this container's limit. |
| `dind.storage.sizeLimit` | `20Gi` | `emptyDir` for images and layers. |
| `dind.probes.*` | `docker info` | |
| `defaultEnv` | instance URL and Docker TLS settings | Required. |
| `defaultSecrets.registration` | `forgejo-runner-registration` → `FORGEJO_RUNNER_TOKEN` | Required. |

## Templates

`configmap.yaml`, `statefulset.yaml`, `_helpers.tpl` (the shared env and Secret helper).
