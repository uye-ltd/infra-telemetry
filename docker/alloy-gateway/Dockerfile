# Wrapper around Grafana Alloy for the OTLP gateway. The config is baked in (executor-deployed
# services take no configuration from the host) and this repository's CI signs the image.
#
# The registry is spelled out so the base image resolves identically on every builder.
FROM docker.io/library/busybox:1.38.0-musl@sha256:d08c8fa1bd2ff48a2e28bab531d5076edf66eed42730a526557206210ebe529c AS busybox

FROM docker.io/grafana/alloy:v1.23.0@sha256:b209f37fad4426ba7ce4bc9911a5b4db3d369502543558845c7d3699fd48fb74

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
