# Wrapper around Grafana Alloy for the OTLP gateway. The config is baked in (executor-deployed
# services take no configuration from the host) and this repository's CI signs the image.
#
# The registry is spelled out so the base image resolves identically on every builder.
FROM docker.io/library/busybox:1.38.0-musl@sha256:80e38f9a1b39188b8bdb28879178edb322a4402b081a9aedda1924609decd6f6 AS busybox

FROM docker.io/grafana/alloy:v1.22.0@sha256:9acc2529bc1edb7f5b2bd801dd8334ebc80c158e3a9e5526ecd7c9a273d43189

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-telemetry" \
      org.opencontainers.image.title="uye-alloy-gateway" \
      org.opencontainers.image.description="OTLP gateway for UYE applications, deployed by the infra-ansible executor"

# Static busybox gives the healthcheck an HTTP client; the upstream image has none.
COPY --from=busybox /bin/busybox /bin/busybox
COPY config.alloy /etc/alloy/config.alloy

USER 473:473

# The UI and /metrics listen on the container's loopback only: applications on telemetry-net reach
# the OTLP ports, never Alloy's HTTP server. Self-metrics are pushed, not scraped.
CMD ["run", "/etc/alloy/config.alloy", "--storage.path=/var/lib/alloy/data", "--disable-reporting", \
     "--server.http.listen-addr=127.0.0.1:12345"]
