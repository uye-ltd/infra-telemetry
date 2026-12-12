# Read-only Docker API for alloy-node, as a unix socket in a shared volume: no TCP listener, no
# network at all (the service runs with network_mode: none).
#
# Unlike tecnativa's group switches, wollomatic/socket-proxy allows requests by method and path
# regex. Only what discovery, logs and cAdvisor need is allowed; in particular
# /containers/{id}/archive and /export (which read files such as /run/secrets/* out of any
# container) and every write method are refused. The policy is baked into this signed image.
FROM docker.io/library/busybox:1.37.0-musl@sha256:5cec3fc171c87218698e85a52af7087de727372aae264a787b8112901a5b0092 AS dirs
RUN mkdir -p /out/run/docker-proxy

FROM docker.io/wollomatic/socket-proxy:1.13.1@sha256:3935b709275e4ec35d6ed5a5c4a1f0d01ed31eec5e7234efc3357ecd47689002

LABEL org.opencontainers.image.source="https://github.com/uye-ltd/infra-telemetry" \
      org.opencontainers.image.title="uye-docker-proxy" \
      org.opencontainers.image.description="Read-only, path-allowlisted Docker API socket for UYE telemetry, deployed by the infra-ansible executor"

# Same owner as alloy-node's copy of the directory: the socket (mode 0600) is shared by uid 473.
COPY --from=dirs --chown=473:473 /out/run/docker-proxy /run/docker-proxy
USER 473:473

CMD ["-proxysocketendpoint=/run/docker-proxy/docker.sock", \
     "-proxysocketendpointfilemode=0600", \
     "-allowGET=^/(v1\\.[0-9]+/)?(_ping|version|info|events|networks|containers/json|containers/[a-zA-Z0-9_.-]+/(json|logs|stats))$", \
     "-allowHEAD=^/(v1\\.[0-9]+/)?_ping$", \
     "-watchdoginterval=300", \
     "-stoponwatchdog", \
     "-shutdowngracetime=5", \
     "-allowhealthcheck", \
     "-logjson"]
