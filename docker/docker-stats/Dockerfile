# Wrapper around the upstream OpenTelemetry Collector (contrib) running only the docker_stats
# pipeline in config.yaml. The config is baked in and this repository's CI signs the image.
#
# The registry is spelled out so the base image resolves identically on every builder.
FROM docker.io/library/busybox:1.38.0-musl@sha256:80e38f9a1b39188b8bdb28879178edb322a4402b081a9aedda1924609decd6f6 AS busybox

FROM docker.io/otel/opentelemetry-collector-contrib:0.166.0@sha256:3e18fe04181de50bdd72e23ad4a4d6214b54351e63d496f1c58127cc4541ad7f

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-telemetry" \
      org.opencontainers.image.title="uye-docker-stats" \
      org.opencontainers.image.description="Per-container metrics from the read-only Docker API for UYE infra, deployed by the infra-ansible executor"

# The upstream image is distroless; static busybox gives the healthcheck an HTTP client.
COPY --from=busybox /bin/busybox /bin/busybox
COPY config.yaml /etc/otelcol-contrib/config.yaml

# Same uid as docker-proxy, which owns the mode-0600 socket.
USER 473:473

CMD ["--config", "/etc/otelcol-contrib/config.yaml"]
