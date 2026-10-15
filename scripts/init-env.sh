#!/usr/bin/env bash
# Create docker/.env from docker/.env.example with this host's docker and systemd-journal GIDs.
# An existing file is kept. The file holds no secrets; Ansible manages it on the server.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
env_file="${TELEMETRY_ENV_FILE:-$root/docker/.env}"
[ ! -f "$env_file" ] || exit 0

# Without a local socket or group (Docker Desktop, macOS) keep 65534, which fails closed.
docker_gid="$(stat -c %g /var/run/docker.sock 2>/dev/null || echo 65534)"
journal_gid="$(getent group systemd-journal 2>/dev/null | cut -d: -f3 || true)"
for gid in "$docker_gid" "${journal_gid:=65534}"; do
  [[ "$gid" =~ ^[0-9]+$ ]] || { echo "unexpected GID '$gid'" >&2; exit 1; }
done
sed -e "s/^DOCKER_GID=.*/DOCKER_GID=$docker_gid/" -e "s/^JOURNAL_GID=.*/JOURNAL_GID=$journal_gid/" \
  "$root/docker/.env.example" > "$env_file"
chmod 0644 "$env_file"
echo "wrote $env_file (DOCKER_GID=$docker_gid JOURNAL_GID=$journal_gid)"
