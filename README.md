# infra-telemetry

Telemetry collection for UYE: Grafana Alloy agents for host and container metrics, Docker logs,
journald and OTLP ingest.

```
host ──/proc,/sys,/,journal (ro)──▶ alloy-node (host network, uid 473) ──▶ 127.0.0.1:9090 Prometheus
docker.sock ─▶ docker-proxy ─unix socket (GET allowlist)─┬─▶ alloy-node: logs, discovery ──▶ 127.0.0.1:3100 Loki
                                                         └─▶ docker-stats ─OTLP─┐
apps on telemetry-net ──OTLP :4317/:4318──────────────────▶ alloy-gateway ◀─────┘
                    ◀── scraped by alloy-node (labels)        └─ observability-ingest ─▶ Prometheus / Loki / Tempo
```

Storage, dashboards, alerts and the agent API are in
[infra-observability](https://github.com/uye-ltd/infra-observability).

## Sending telemetry from a service

See [docs/telemetry-contract.md](docs/telemetry-contract.md). In short: logs are automatic.
Join `telemetry-net` and send OTLP to `http://alloy-gateway:4318`, or expose a port with
`uye.telemetry.scrape=true` and `uye.telemetry.port` labels.

## Server setup

Registration is automated by infra-ansible (`playbooks/observability.yml`), after
infra-observability. By hand:

```bash
sudo -u ghrunner bash -c 'INSTALL_DIR=/home/ghrunner/infra-telemetry bash scripts/bootstrap.sh'
# Append ../infra-telemetry/deploy/docker-compose.infra-runner.yml to infra-runner's COMPOSE_FILE,
# set TELEMETRY_COMPOSE_DIR there, then recreate the deployer.
```

Journald must be persistent (`/var/log/journal`). Never build images on the server. See
[AGENTS.md](AGENTS.md) for the privilege model and checks.

## Development

```bash
make test   # config + lint + deployer-style stack test against a stand-in backend
```
