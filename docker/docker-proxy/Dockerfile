# Read-only Docker API for alloy-node, as a unix socket in a shared volume: no TCP listener, no
# network at all (the service runs with network_mode: none).
#
# Unlike tecnativa's group switches, wollomatic/socket-proxy allows requests by method and path
# regex. Only what discovery, logs and cAdvisor need is allowed; in particular
# /containers/{id}/archive and /export (which read files such as /run/secrets/* out of any
# container) and every write method are refused. The policy is baked into this signed image.
FROM docker.io/library/busybox:1.38.0-musl@sha256:d08c8fa1bd2ff48a2e28bab531d5076edf66eed42730a526557206210ebe529c AS dirs
RUN mkdir -p /out/run/docker-proxy

FROM docker.io/wollomatic/socket-proxy:1.14.0@sha256:fead157c4de4092461267092be49c993c2e6dd296a54c89ed04b8c870016b045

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
