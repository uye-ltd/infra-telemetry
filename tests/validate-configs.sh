#!/usr/bin/env bash
# Validate every baked config with the exact upstream image its wrapper uses. Needs a Docker
# daemon; no images are built.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"

# The last FROM line is the single source of truth for each tool's version.
base() { sed -n 's/^FROM \(docker\.io\/[^ ]*\)$/\1/p' "$root/docker/$1/Dockerfile" | tail -n 1; }
alloy_node="$(base alloy-node)" alloy_gateway="$(base alloy-gateway)" otelcol="$(base docker-stats)"
[ "$alloy_node" = "$alloy_gateway" ] || { echo 'alloy-node and alloy-gateway must use the same Alloy' >&2; exit 1; }
for image in "$alloy_node" "$otelcol" "$(base docker-proxy)"; do
  [[ "$image" == *@sha256:* ]] || { echo "unpinned base image: '$image'" >&2; exit 1; }
done

run() { docker run --rm --network none "$@"; }
for service in alloy-node alloy-gateway; do
  config="$root/docker/$service/config.alloy"
  run -v "$config:/etc/alloy/config.alloy:ro" "$alloy_node" validate /etc/alloy/config.alloy
  # alloy fmt prints the canonical form; any difference is a formatting error.
  if ! run -v "$config:/etc/alloy/config.alloy:ro" "$alloy_node" fmt /etc/alloy/config.alloy | diff -u "$config" -; then
    echo "$service/config.alloy is not alloy-fmt formatted" >&2; exit 1
  fi
done
run -v "$root/docker/docker-stats/config.yaml:/etc/otelcol-contrib/config.yaml:ro" "$otelcol" \
  validate --config=/etc/otelcol-contrib/config.yaml
echo 'Alloy and OpenTelemetry Collector configs are valid and formatted'
