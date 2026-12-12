# Wrapper around Grafana Alloy for the host-level collector. The config is baked in (executor-deployed
# services take no configuration from the host) and this repository's CI signs the image.
#
# The registry is spelled out so the base image resolves identically on every builder.
FROM docker.io/library/busybox:1.37.0-musl@sha256:5cec3fc171c87218698e85a52af7087de727372aae264a787b8112901a5b0092 AS busybox

FROM docker.io/grafana/alloy:v1.20.1@sha256:2aa2099af76c0098d4af7a4d6e48f86cb66dc1a000222ad927a1c67c6542d13f

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-telemetry" \
      org.opencontainers.image.title="uye-alloy-node" \
      org.opencontainers.image.description="Host, container and journal collector for UYE infra, deployed by the infra-ansible executor"

# Static busybox gives the healthcheck an HTTP client; the upstream image has none.
COPY --from=busybox /bin/busybox /bin/busybox
COPY config.alloy /etc/alloy/config.alloy

# docker-proxy creates its unix socket in a volume mounted here. Both images ship the directory
# owned by uid 473, so whichever container initialises the empty volume gives it that owner.
RUN mkdir -p /run/docker-proxy && chown 473:473 /run/docker-proxy && chmod 0700 /run/docker-proxy

# uid 473 (alloy) needs no capabilities: host metrics, cgroups and the journal are readable
# through read-only mounts and the journal group; Docker access is the proxy socket it owns.
USER 473:473

# The HTTP listen address is set in docker-compose.yml: loopback on the host network.
CMD ["run", "/etc/alloy/config.alloy", "--storage.path=/var/lib/alloy/data", "--disable-reporting"]
