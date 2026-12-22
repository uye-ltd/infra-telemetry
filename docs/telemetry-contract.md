# Telemetry contract

How a service on the UYE server gets its logs, metrics and traces into infra-observability.
Nothing in this repo needs to change when a service follows it.

## Logs: automatic

Every container's stdout/stderr is collected through the Docker API and stored in Loki with:

| Label | Value |
|---|---|
| `job` | `docker` |
| `container` | container name |
| `compose_project`, `compose_service` | Compose labels, when present |
| `stream` | `stdout` or `stderr` |

Write one JSON object per line where you can. Loki detects `level`/`severity` (as
`detected_level`), and fields are queried with `| json`. Never log secrets: logs are readable by
every Grafana viewer and agent token. Do not invent log labels. Labels are fixed above to keep Loki
low-cardinality; everything else stays in the line.

## Network: join `telemetry-net`

```yaml
services:
  api:
    networks: [default, telemetry]
networks:
  telemetry:
    name: telemetry-net
    external: true
```

`telemetry-net` is internal: it carries telemetry only and gives no route to the internet or to
the backend. infra-telemetry must be deployed before a service that declares it external.

## Traces, metrics and logs over OTLP

Send OTLP to the gateway:

```yaml
    environment:
      OTEL_EXPORTER_OTLP_ENDPOINT: http://alloy-gateway:4318   # or grpc on :4317
      OTEL_EXPORTER_OTLP_PROTOCOL: http/protobuf
      OTEL_SERVICE_NAME: api
      OTEL_RESOURCE_ATTRIBUTES: service.namespace=<project>,deployment.environment.name=production
```

- **Traces** go to Tempo. Tempo's metrics-generator derives RED metrics and the service graph.
- **Metrics** go to Prometheus. `service.name` becomes `job`; `service.name`,
  `service.namespace`, `service.instance.id` and `deployment.environment.name` are promoted to
  labels. Other resource attributes are in `target_info`.
- **Logs** go to Loki, with attributes as structured metadata. Use this or stdout, not both, or
  every line is stored twice.

Put `trace_id` into stdout JSON logs too: Grafana links log lines to traces through it.

## Prometheus scraping

To be scraped instead of pushing, a container must be on `telemetry-net` (other networks
do not matter), **expose** the port (`EXPOSE` in the Dockerfile or `expose:` in Compose), and set labels:

```yaml
    expose: ["9100"]
    labels:
      uye.telemetry.scrape: "true"
      uye.telemetry.port: "9100"          # must be an exposed port
      uye.telemetry.path: /metrics        # optional, default /metrics
      uye.telemetry.job: postgres         # optional, default: the Compose service name
```

alloy-node scrapes every 30 s from the host network, directly on the container's
`telemetry-net` address. `instance` is the container name; `compose_project` is added. Keep
metric label cardinality bounded: no user IDs, request IDs or raw paths.

Each service owner manages its exporter. Typical cases are postgres_exporter (with
`pg_monitor`) in infra-postgres, the RabbitMQ `rabbitmq_prometheus` plugin (port 15692)
in infra-rabbitmq, and mongodb_exporter in infra-mongodb.

The edge role in infra-ansible installs the NGINX exporter on the host loopback.
Setting `NGINX_EXPORTER_ADDRESS=127.0.0.1:9113` in the alloy-node environment makes
it scrape `/metrics` every 30 seconds with `job="nginx"`. An empty address disables
this target for local installs without the exporter.

## Collected without opt-in

| Source | `job` | Notes |
|---|---|---|
| Host CPU, memory, disks, filesystems, network | `node` | node_exporter collectors via `/host/proc`, `/host/sys`, `/host/root` |
| Per-container CPU, memory, network, block I/O, PIDs, restarts, uptime | `docker-stats` | `name` = container; `compose_project`, `compose_service` |
| HTTP probes | `blackbox` | `probe="edge"` (`/healthz`) |
| Host journal | `journal` (Loki) | `unit`, `level`, `syslog_identifier` |
| Collector self-metrics | `alloy` | `instance` = `alloy-node` or `alloy-gateway` |

infra-observability's alert rules and dashboards rely on these `job` values and labels. Change
them only together with that repo.
