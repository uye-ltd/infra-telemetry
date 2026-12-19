# Wrapper around the upstream OpenTelemetry Collector (contrib) running only the docker_stats
# pipeline in config.yaml. The config is baked in and this repository's CI signs the image.
#
# The registry is spelled out so the base image resolves identically on every builder.
FROM docker.io/library/busybox:1.38.0-musl@sha256:d08c8fa1bd2ff48a2e28bab531d5076edf66eed42730a526557206210ebe529c AS busybox

FROM docker.io/otel/opentelemetry-collector-contrib:0.167.0@sha256:f563e1c93442c64c14b6922c9ec92ef611b74af509987e17014e685d64f2b8d0

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-telemetry" \
      org.opencontainers.image.title="uye-docker-stats" \
      org.opencontainers.image.description="Per-container metrics from the read-only Docker API for UYE infra, deployed by the infra-ansible executor"

# The upstream image is distroless; static busybox gives the healthcheck an HTTP client.
COPY --from=busybox /bin/busybox /bin/busybox
COPY config.yaml /etc/otelcol-contrib/config.yaml

# Same uid as docker-proxy, which owns the mode-0600 socket.
USER 473:473

CMD ["--config", "/etc/otelcol-contrib/config.yaml"]
