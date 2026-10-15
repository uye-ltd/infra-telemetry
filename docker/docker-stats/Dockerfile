# Wrapper around the upstream OpenTelemetry Collector (contrib) running only the docker_stats
# pipeline in config.yaml. The config is baked in and this repository's CI signs the image.
#
# The registry is spelled out because Buildah does not resolve short names outside its alias table.
FROM docker.io/library/busybox:1.37.0-musl@sha256:5cec3fc171c87218698e85a52af7087de727372aae264a787b8112901a5b0092 AS busybox

FROM docker.io/otel/opentelemetry-collector-contrib:0.162.0@sha256:39923a8e431bd1f57be82411999d389fcfe40857492e4365456d97a4c1f74be6

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-telemetry" \
      org.opencontainers.image.title="uye-docker-stats" \
      org.opencontainers.image.description="Per-container metrics from the read-only Docker API for UYE infra, deployed via infra-runner"

# The upstream image is distroless; static busybox gives the healthcheck an HTTP client.
COPY --from=busybox /bin/busybox /bin/busybox
COPY config.yaml /etc/otelcol-contrib/config.yaml

# Same uid as docker-proxy, which owns the mode-0600 socket.
USER 473:473

CMD ["--config", "/etc/otelcol-contrib/config.yaml"]
