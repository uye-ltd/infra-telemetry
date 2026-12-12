# Wrapper around Grafana Alloy for the OTLP gateway. The config is baked in (executor-deployed
# services take no configuration from the host) and this repository's CI signs the image.
#
# The registry is spelled out so the base image resolves identically on every builder.
FROM docker.io/library/busybox:1.37.0-musl@sha256:5cec3fc171c87218698e85a52af7087de727372aae264a787b8112901a5b0092 AS busybox

FROM docker.io/grafana/alloy:v1.20.1@sha256:2aa2099af76c0098d4af7a4d6e48f86cb66dc1a000222ad927a1c67c6542d13f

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
