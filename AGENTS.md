# AGENTS.md

## Commits

After each sufficiently large, meaningful change, stop and give the user a ready-to-use commit
message. Never run `git commit`; the user commits manually.

## Ownership

Telemetry collection for the single UYE server. Everything that needs access to the host or the
Docker API lives here; storage, queries, dashboards and alerts live in infra-observability.

| Service | Image | Role |
|---|---|---|
| `docker-proxy` | wollomatic/socket-proxy wrapper | Read-only, path-allowlisted Docker API as a unix socket |
| `alloy-gateway` | Grafana Alloy wrapper | OTLP entry point on `telemetry-net` → Prometheus, Loki, Tempo |
| `docker-stats` | OpenTelemetry Collector contrib wrapper | Per-container metrics (docker_stats receiver) → OTLP → gateway |
| `alloy-node` | Grafana Alloy wrapper | Host metrics, probes, Docker logs, journal, app scraping → loopback ports |

The service-facing contract (labels, `telemetry-net`, OTLP endpoint, scrape labels, `job` values)
is `docs/telemetry-contract.md`. infra-observability's alert rules and dashboards depend on the
`job` values and labels there; change both repos together.

## Delivery

CI never deploys. On `main`, GitHub-hosted jobs build four images with docker buildx, push
SHA tags and cosign-sign their digests. `promote` verifies all four before moving any `latest`.
The infra-ansible executor (`playbooks/telemetry.yml`) verifies
`infra-telemetry/.github/workflows/ci.yml@refs/heads/main` and that each image's
`org.opencontainers.image.revision` label equals the commit SHA, then deploys docker-proxy,
alloy-gateway, docker-stats and alloy-node in that order, after infra-observability, whose
`observability-ingest` network alloy-gateway joins as external. The executor deploys images and
Compose files copied by Ansible, not a server checkout.

## Privilege model

The collector is the only part of the observability stack that sees the host. Keep each grant
minimal and keep `tests/config.sh` in sync with it.

- **Every service** runs as uid 473 with `cap_drop: ALL`, `no-new-privileges`, a read-only root
  filesystem, a memory limit and no published ports. There are no secrets in this project.
- **docker-proxy** is the only service that sees `/var/run/docker.sock` (read-only, through
  `group_add: DOCKER_GID`). It runs with `network_mode: none`. It serves a mode-0600 unix socket
  in the `docker-proxy` volume, allowing only `GET` on `_ping|version|info|events|networks|
  containers/json|containers/<id>/(json|logs|stats)` and `HEAD _ping`. `archive`, `export`,
  `images` and every write method are refused, so file reads such as other containers'
  `/run/secrets` are impossible. The policy is baked into the signed image's `CMD`.
  tecnativa's group switches, used elsewhere, cannot express this.
- **alloy-node** uses `network_mode: host` (interface counters, probes on 127.0.0.1, direct
  reach to containers on `telemetry-net`) and `pid: host`. It gets read-only bind mounts of
  `/proc`, `/sys`, `/` (rslave) and the journal, plus `group_add: JOURNAL_GID`. Its HTTP server
  listens on `127.0.0.1:12345` only.
- **alloy-gateway** joins only `telemetry-net` (internal, `172.21.1.0/24`) and the external
  `observability-ingest` (internal). Its HTTP server listens on the container loopback, so
  applications reach the OTLP ports and nothing else.
- **docker-stats** joins only `telemetry-net` and mounts the proxy socket read-only.

Host bind mounts are allowed only as absolute, read-only system paths. The Docker daemon resolves
absolute sources on the host, so they behave the same wherever Compose runs. Relative binds depend on the Compose working directory
and are forbidden.

`DOCKER_GID` and `JOURNAL_GID` default to 65534 (nogroup), which fails closed. Ansible or
`scripts/init-env.sh` writes the host's values into `docker/.env` (mode 0644, no secrets).

## Why docker-stats instead of cAdvisor

The server's Docker 29 uses the containerd snapshotter (`Driver: overlayfs`). For that driver,
cAdvisor's Docker factory requires the containerd socket, which is root-equivalent and has no
read-only proxy. The OpenTelemetry docker_stats receiver needs only the Docker API stats endpoint
behind docker-proxy. It is not available in Alloy (neither engine), hence the separate Collector
image. Its metrics are `container_*` with `job="docker-stats"` (for example
`container_cpu_usage_nanoseconds_total`, `container_memory_usage_total_bytes`,
`container_restarts_total`).

## Config notes

- Alloy exporter targets carry `job="integrations/<name>"`, which overrides `job_name`. Set
  `job` with a `discovery.relabel` rule before scraping (see `alloy-node/config.alloy`).
- App scraping keeps exactly one target per container: `telemetry-net` only, and `keepequal`
  between `__meta_docker_port_private` and the `uye.telemetry.port` label. Discovery needs
  `match_first_network = false`; otherwise a container whose first network by name is another one
  is not scraped.
- `job="node"` also carries the metrics that host jobs write to `/var/lib/node-exporter/*.prom`
  (textfile collector). infra-ansible owns the directory; files must be readable for uid 473.
- `loki.source.docker` replays a container's whole log on first sight; `stage.drop` removes
  lines older than 167 h, which Loki would reject.
- Prometheus derives `job` from OTLP `service.name`. docker-stats sets `service.name` and copies
  container resource attributes onto data points.
- Alloy configs must stay `alloy fmt`-formatted (tabs); the check enforces it.

## Checks and local commands

```bash
make test-config     # tests/config.sh, validate-configs.sh, promote-images.sh
make lint            # shellcheck, hadolint, actionlint, zizmor (digest-pinned images)
make test-stack      # builds images; starts services one by one against a stand-in backend (~2 min)
make init build up   # local stack (needs infra-observability's ingest network)
```

- `tests/config.sh`: exact host bind mounts per service, read-only flags, uid,
  capabilities, network modes, socket-volume write access, fail-closed GIDs.
- `tests/validate-configs.sh`: `alloy validate` and `alloy fmt` for both configs, and
  `otelcol-contrib validate`, each from its base image.
- `tests/stack.sh` runs Compose inside a container against a tecnativa proxy, one
  `up --no-deps` per service followed by a health wait. It checks every `job` in the contract, port
  and network de-duplication, Docker logs, OTLP for all three signals, Docker API allowlist responses (403
  `archive`/`export`/`images`, 405 writes, other uids refused) and `telemetry-net` isolation.
  On Docker Desktop it substitutes `/etc` for `/` and a temporary journal (no rslave, no
  journald); CI on Linux also checks root filesystem metrics and the journal.
