#!/usr/bin/env bash
# End-to-end: build the four images and start them one service at a time with Compose
# inside a container talking to a socket proxy (`up -d --no-deps`, in dependency order),
# against a stand-in backend made of the same upstream Prometheus, Loki and Tempo images that
# infra-observability wraps. Then check every collection path, the Docker API allowlist and the
# network isolation.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
run_id="${GITHUB_RUN_ID:-$$}"
project="infra-telemetry-ci-$run_id"
pfx="tel-ci-$run_id"

prometheus_image=docker.io/prom/prometheus:v3.15.0@sha256:efd719c99d83b060d9daefdcf00360461adf279f45ef5391f8d111892118753e
loki_image=docker.io/grafana/loki:3.7.8@sha256:1107dd5274e0ada47e42472b7a7e71f3b2a2fe878878108f3e2f9e51528f0193
tempo_image=docker.io/grafana/tempo:3.1.0@sha256:3076b8dcdfb32fd6bc5ccef85e7b7313e6199b9cb84366257fc17ecb696db5fd
busybox=docker.io/library/busybox:1.37.0-musl@sha256:5cec3fc171c87218698e85a52af7087de727372aae264a787b8112901a5b0092
curl_image=docker.io/curlimages/curl:8.16.0@sha256:463eaf6072688fe96ac64fa623fe73e1dbe25d8ad6c34404a669ad3ce1f104b6
docker_cli=docker.io/library/docker:29.4.3-cli@sha256:51e23845f5caff1e688a2fae003b0c69d635c9200ad544731db1593731df1d3a
socket_proxy=docker.io/tecnativa/docker-socket-proxy@sha256:1f3a6f303320723d199d2316a3e82b2e2685d86c275d5e3deeaf182573b47476
telemetrygen=ghcr.io/open-telemetry/opentelemetry-collector-contrib/telemetrygen:v0.162.0@sha256:5350f77dbc914034321dc7629058e141996c8dc2cdde076d281e573efee1a67e

ingest_net="$pfx-ingest" telemetry_net="$pfx-telemetry"
journal_dir="/tmp/$pfx-journal"
demo="$pfx-demo"
multi="$pfx-multi" first_net="$pfx-a-first" last_net="$pfx-z-last"
fail() { echo "FAIL: $*" >&2; exit 1; }

cleanup() {
  DOCKER_HOST='' docker compose -p "$project" -f "$root/docker/docker-compose.yml" down -v --remove-orphans >/dev/null 2>&1 || true
  docker rm -f "$pfx-prometheus" "$pfx-loki" "$pfx-tempo" "$pfx-proxy" "$pfx-nginx-exporter" "$demo" "$multi" >/dev/null 2>&1 || true
  docker network rm "$telemetry_net" "$ingest_net" "$pfx-deployer" "$first_net" "$last_net" >/dev/null 2>&1 || true
  docker rmi "$pfx-deployer" >/dev/null 2>&1 || true
  docker run --rm -v /tmp:/t "$busybox" rm -rf "/t/$pfx-journal" >/dev/null 2>&1 || true
  if [ "${desktop:-true}" = false ]; then
    docker run --rm -v /var/lib:/l "$busybox" sh -c "rm -f /l/node-exporter/$pfx.prom; rmdir /l/node-exporter" >/dev/null 2>&1 || true
  fi
  rm -f "$root/docker/.env"
}
[ ! -e "$root/docker/.env" ] || fail 'integration test refuses to overwrite docker/.env'
trap cleanup EXIT

# Docker Desktop's VM cannot bind / with rslave and has no journal; Linux (CI, server) uses the
# real defaults. Paths are on the Docker host, so they are prepared through a container.
desktop=false
[[ "$(docker info --format '{{.OperatingSystem}}')" != *"Docker Desktop"* ]] || desktop=true
docker_gid="$(docker run --rm -v /var/run/docker.sock:/s:ro "$busybox" stat -c %g /s)"
if [ "$desktop" = true ] || ! docker run --rm -v /var/log:/l:ro "$busybox" test -d /l/journal; then
  docker run --rm -v /tmp:/t "$busybox" mkdir -p "/t/$pfx-journal"
  journal_path="$journal_dir" journal_gid=65534 real_journal=false
else
  journal_path=/var/log/journal real_journal=true
  journal_gid="$(docker run --rm -v /var/log/journal:/j:ro "$busybox" stat -c %g /j)"
fi

# A host job's metric file. Docker Desktop mounts /etc instead of /, so only Linux checks it.
if [ "$desktop" = false ]; then
  docker run --rm -v /var/lib:/l "$busybox" \
    sh -c "mkdir -p /l/node-exporter && echo 'host_job_up 1' > /l/node-exporter/$pfx.prom && chmod 644 /l/node-exporter/$pfx.prom"
fi

# --- Stand-in backend: the same upstream stores, on an internal ingest network.
docker network create --internal --subnet "${TEST_INGEST_SUBNET:-10.251.0.0/24}" "$ingest_net" >/dev/null
# alloy-node reaches Prometheus and Loki on host loopback ports, as on the server. Publishing needs
# a non-internal network, so they start on the default bridge and then join the ingest network.
# Fixed ports from a per-run random base: Docker Desktop does not expose Docker-assigned ports to
# host-network containers, and a fixed port can stay reserved for a while after a previous run.
prom_port=$((40000 + RANDOM % 20000))
loki_port=$((prom_port + 1))
nginx_exporter_port=$((prom_port + 2))
docker run -d --name "$pfx-prometheus" -p "127.0.0.1:$prom_port:9090" "$prometheus_image" \
  --config.file=/etc/prometheus/prometheus.yml --web.enable-remote-write-receiver --web.enable-otlp-receiver >/dev/null
docker network connect --alias prometheus "$ingest_net" "$pfx-prometheus"
docker run -d --name "$pfx-loki" -p "127.0.0.1:$loki_port:3100" "$loki_image" -config.file=/etc/loki/local-config.yaml >/dev/null
docker network connect --alias loki "$ingest_net" "$pfx-loki"
docker run -d --name "$pfx-tempo" --network "$ingest_net" --network-alias tempo \
  -v "$root/tests/fixtures/tempo.yml:/etc/tempo.yml:ro" "$tempo_image" -config.file=/etc/tempo.yml >/dev/null

# Stand in for the Ansible-managed NGINX exporter on the host loopback.
docker run -d --name "$pfx-nginx-exporter" -p "127.0.0.1:$nginx_exporter_port:8080" "$busybox" \
  sh -c 'mkdir -p /w; printf "nginx_up 1\nnginx_http_requests_total 42\n" > /w/metrics; exec httpd -f -p 8080 -h /w' >/dev/null

{
  printf 'DOCKER_GID=%s\nJOURNAL_GID=%s\nJOURNAL_PATH=%s\n' "$docker_gid" "$journal_gid" "$journal_path"
  printf 'PROMETHEUS_REMOTE_WRITE_URL=http://127.0.0.1:%s/api/v1/write\n' "$prom_port"
  printf 'LOKI_PUSH_URL=http://127.0.0.1:%s/loki/api/v1/push\n' "$loki_port"
  printf 'NGINX_EXPORTER_ADDRESS=127.0.0.1:%s\n' "$nginx_exporter_port"
  printf 'OBSERVABILITY_INGEST_NET=%s\nTELEMETRY_NET=%s\nTELEMETRY_SUBNET=%s\n' "$ingest_net" "$telemetry_net" "${TEST_SUBNET:-10.251.1.0/24}"
  printf 'ALLOY_NODE_LISTEN=127.0.0.1:52346\n'
  printf 'DOCKER_PROXY_TAG=ci\nALLOY_NODE_TAG=ci\nALLOY_GATEWAY_TAG=ci\nDOCKER_STATS_TAG=ci\n'
  if [ "$desktop" = true ]; then printf 'HOST_ROOT_SOURCE=/etc\nHOST_ROOT_PROPAGATION=rprivate\n'; fi
} > "$root/docker/.env"

# --- Compose runs in a container against a socket proxy, one service at a time with --no-deps.
DOCKER_HOST='' docker compose -p "$project" -f "$root/docker/docker-compose.yml" build
# The Compose container reaches its proxy over a private network.
docker network create --subnet "${TEST_DEPLOYER_SUBNET:-10.251.2.0/24}" "$pfx-deployer" >/dev/null
docker run -d --name "$pfx-proxy" --network "$pfx-deployer" -v /var/run/docker.sock:/var/run/docker.sock:ro \
  -e CONTAINERS=1 -e NETWORKS=1 -e IMAGES=1 -e VOLUMES=1 -e POST=1 -e DELETE=1 -e INFO=1 "$socket_proxy" >/dev/null
# Docker CLI with Compose, plus bash.
printf 'FROM %s\nRUN apk add --no-cache bash\n' "$docker_cli" | docker build -q -t "$pfx-deployer" - >/dev/null
deployer() {
  docker run --rm --network "$pfx-deployer" -v "$root:/workspace-telemetry:ro" -e "DOCKER_HOST=tcp://$pfx-proxy:2375" \
    "$pfx-deployer" "$@"
}
for _ in {1..30}; do deployer docker info >/dev/null 2>&1 && break; sleep 1; done
for service in docker-proxy alloy-gateway docker-stats alloy-node; do
  deployer docker compose --project-name "$project" --project-directory /workspace-telemetry/docker up -d --no-deps "$service"
  for _ in {1..40}; do
    id="$(deployer docker ps -q --filter "label=com.docker.compose.project=$project" --filter "label=com.docker.compose.service=$service")"
    [ -z "$id" ] || [ "$(deployer docker inspect "$id" --format '{{.State.Health.Status}}')" != healthy ] || break
    sleep 3
  done
  [ -n "${id:-}" ] && [ "$(deployer docker inspect "$id" --format '{{.State.Health.Status}}')" = healthy ] || fail "$service did not become healthy"
done

for id in $(docker ps -q --filter "label=com.docker.compose.project=$project"); do
  [ -z "$(docker port "$id")" ] || fail "$(docker inspect "$id" --format '{{.Name}}') publishes ports"
done

# --- An application following docs/telemetry-contract.md.
docker run -d --name "$demo" --network "$telemetry_net" --expose 8080 --expose 9999 \
  --label com.docker.compose.project=ci-demo --label com.docker.compose.service=web \
  --label uye.telemetry.scrape=true --label uye.telemetry.port=8080 --label uye.telemetry.job=demo \
  "$busybox" sh -c 'echo "demo started"; mkdir -p /w; printf "demo_up 1\n" > /w/metrics; exec httpd -f -p 8080 -h /w' >/dev/null

# The same on three networks: telemetry-net is neither first nor last by name.
docker network create "$first_net" >/dev/null
docker network create "$last_net" >/dev/null
docker create --name "$multi" --network "$first_net" --expose 8080 --expose 9999 \
  --label com.docker.compose.project=ci-demo --label com.docker.compose.service=multi \
  --label uye.telemetry.scrape=true --label uye.telemetry.port=8080 \
  "$busybox" sh -c 'echo "multi started"; mkdir -p /w; printf "multi_up 1\n" > /w/metrics; exec httpd -f -p 8080 -h /w' >/dev/null
docker network connect "$telemetry_net" "$multi"
docker network connect "$last_net" "$multi"
docker start "$multi" >/dev/null

prom() { curl -s "http://127.0.0.1:$prom_port/api/v1/query" --data-urlencode "query=$1"; }
series() { prom "$1" | jq '.data.result | length'; }
loki() { curl -s -G "http://127.0.0.1:$loki_port/loki/api/v1/query_range" --data-urlencode "query=$1" --data-urlencode limit=5 \
  | jq '.data.result | length'; }
eventually() {  # eventually <description> <command...>
  for _ in {1..40}; do "${@:2}" && return 0; sleep 3; done
  fail "$1"
}
has() { [ "$(series "$1")" -ge 1 ]; }
has_logs() { [ "$(loki "$1")" -ge 1 ]; }

eventually 'host metrics (job="node") missing' has 'node_load1{job="node"}'
eventually 'probe results (job="blackbox") missing' has 'probe_success{job="blackbox", probe="edge"}'
eventually 'NGINX exporter metrics missing' \
  has '(up{job="nginx"} == 1) and (nginx_up{job="nginx"} == 1) and nginx_http_requests_total{job="nginx"}'
eventually 'Alloy self-metrics missing' has 'alloy_build_info{job="alloy", instance="alloy-gateway"} and on() alloy_build_info{job="alloy", instance="alloy-node"}'
eventually 'docker-stats metrics for the demo container missing' \
  has "container_memory_usage_total_bytes{job=\"docker-stats\", name=\"$demo\", compose_project=\"ci-demo\", compose_service=\"web\"}"
eventually 'labelled app on telemetry-net was not scraped' has "demo_up{job=\"demo\", instance=\"$demo\", compose_project=\"ci-demo\"}"
[ "$(series 'demo_up')" -eq 1 ] || fail 'app scraped more than once (port de-duplication)'
eventually 'demo container logs missing' has_logs "{job=\"docker\", container=\"$demo\", compose_project=\"ci-demo\", compose_service=\"web\"} |= \"demo started\""

# Several networks must neither hide a container nor collect it more than once.
eventually 'labelled app with other networks besides telemetry-net was not scraped' \
  has "multi_up{job=\"multi\", instance=\"$multi\", compose_project=\"ci-demo\"}"
eventually 'multi-network container logs missing' has_logs "{job=\"docker\", container=\"$multi\"} |= \"multi started\""
sleep 65  # a full minute of scrapes and discovery rounds, so duplicates would be visible
for app in "$demo" "$multi"; do
  [ "$(series "up{instance=\"$app\"} == 1")" -eq 1 ] || fail "$app does not have exactly one working target"
  # Two targets with equal labels would share one series but double its samples.
  scrapes="$(prom "count_over_time(up{instance=\"$app\"}[1m])" | jq -r '.data.result[0].value[1]')"
  [ "$scrapes" -le 3 ] || fail "$app is scraped more often than every 30 s ($scrapes times in a minute)"
done
# Loki drops exact repeats, so ask Alloy itself: one log reader per container.
readers="$(docker run --rm --network host "$curl_image" -s \
  http://127.0.0.1:52346/api/v0/web/components/loki.source.docker.containers)"
for app in "$demo" "$multi"; do
  count="$(jq --arg id "$(docker inspect "$app" --format '{{.Id}}')" \
    '[.debugInfo[] | select(.name == "targets_info") | .body[] | select(.name == "id" and .value.value == $id)] | length' <<< "$readers")"
  [ "$count" -eq 1 ] || fail "$app has $count log readers"
done
if [ "$desktop" = false ]; then
  eventually 'root filesystem metrics missing' has 'node_filesystem_size_bytes{job="node", mountpoint="/"}'
  eventually 'metric file of a host job missing' has 'host_job_up{job="node"}'
fi
if [ "$real_journal" = true ]; then
  eventually 'host journal missing' has_logs '{job="journal"}'
fi

# --- Applications' OTLP through alloy-gateway.
gen() { docker run --rm --network "$telemetry_net" "$telemetrygen" "$@" --otlp-endpoint alloy-gateway:4317 --otlp-insecure --service ci-otlp >/dev/null 2>&1; }
gen traces --traces 3
gen metrics --metrics 3
gen logs --logs 3 --body 'ci otlp line'
has_traces() {
  docker run --rm --network "$ingest_net" "$curl_image" -s -G http://tempo:3200/api/search \
    --data-urlencode 'q={resource.service.name="ci-otlp"}' | jq -e '.traces | length > 0' >/dev/null
}
eventually 'OTLP metrics did not reach Prometheus' has '{job="ci-otlp"}'
eventually 'OTLP logs did not reach Loki' has_logs '{service_name="ci-otlp"} |= "ci otlp line"'
eventually 'OTLP traces did not reach Tempo' has_traces

# --- Docker API allowlist: discovery reads work; file reads, writes and other users do not.
cid="$(docker inspect "$demo" --format '{{.Id}}')"
api() {  # api <uid> <method> <path> -> HTTP status, 000 when the socket refuses the connection
  docker run --rm -u "$1" -v "${project}_docker-proxy:/run/docker-proxy:ro" "$curl_image" \
    -s -o /dev/null -w '%{http_code}' -X "$2" --unix-socket /run/docker-proxy/docker.sock "http://docker$3" || true
}
[ "$(api 473:473 GET /v1.47/containers/json)" = 200 ] || fail 'proxy refuses container listing'
[ "$(api 473:473 GET "/v1.47/containers/$cid/archive?path=/etc")" = 403 ] || fail 'proxy allows reading container files'
[ "$(api 473:473 GET "/v1.47/containers/$cid/export")" = 403 ] || fail 'proxy allows container export'
[ "$(api 473:473 POST "/v1.47/containers/$cid/stop")" = 405 ] || fail 'proxy allows writes'
[ "$(api 473:473 GET /v1.47/images/json)" = 403 ] || fail 'proxy allows image listing'
[ "$(api 1000:1000 GET /_ping)" = 000 ] || fail 'another uid can use the proxy socket'

# --- telemetry-net isolation: OTLP only, no backend, no Alloy UI, no internet.
probe() { docker run --rm --network "$telemetry_net" "$busybox" nc -z -w 3 "${1%:*}" "${1#*:}" >/dev/null 2>&1; }
probe alloy-gateway:4318 || fail 'telemetry-net cannot reach the OTLP port (probe is broken)'
for target in alloy-gateway:12345 prometheus:9090 loki:3100 tempo:4318 1.1.1.1:443; do
  if probe "$target"; then fail "telemetry-net reaches $target"; fi
done

echo 'Collectors start one by one; host, container, app, log and OTLP paths reach the backend'
