# Wrapper around Grafana Alloy for the host-level collector. The config is baked in (executor-deployed
# services take no configuration from the host) and this repository's CI signs the image.
#
# The registry is spelled out so the base image resolves identically on every builder.
FROM docker.io/library/busybox:1.38.0-musl@sha256:80e38f9a1b39188b8bdb28879178edb322a4402b081a9aedda1924609decd6f6 AS busybox

FROM docker.io/grafana/alloy:v1.22.0@sha256:9acc2529bc1edb7f5b2bd801dd8334ebc80c158e3a9e5526ecd7c9a273d43189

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
