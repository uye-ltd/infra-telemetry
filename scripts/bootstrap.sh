#!/usr/bin/env bash
# Prepare a fresh server checkout and its docker/.env. infra-runner performs the verified initial
# deploy; this script never builds or pulls images.
set -euo pipefail

repo=https://github.com/uye-ltd/infra-telemetry.git
install_dir="${INSTALL_DIR:-$HOME/infra-telemetry}"
for tool in git docker getent; do
  command -v "$tool" >/dev/null || { echo "$tool is required" >&2; exit 1; }
done
docker compose version >/dev/null

if [ -d "$install_dir/.git" ]; then
  git -C "$install_dir" pull --ff-only origin main
else
  git clone "$repo" "$install_dir"
fi
cd "$install_dir"

scripts/init-env.sh
docker compose -f docker/docker-compose.yml config --quiet

cat <<EOT
Checkout and docker/.env are ready at $install_dir.
infra-observability must be registered first: alloy-gateway joins its observability-ingest network.
In infra-runner/.env, append ../infra-telemetry/deploy/docker-compose.infra-runner.yml to
COMPOSE_FILE (after the infra-observability overlay) and set TELEMETRY_COMPOSE_DIR=$install_dir.
Then run 'docker compose up -d --no-deps deployer' in infra-runner. The deployer verifies all
four signed images and starts docker-proxy, alloy-gateway, docker-stats and alloy-node in order.
EOT
