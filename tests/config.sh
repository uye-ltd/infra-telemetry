#!/usr/bin/env bash
# Deployment and privilege invariants. Needs the docker CLI for `compose config` (no daemon) and
# python3.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

docker compose --env-file /dev/null -f "$root/docker/docker-compose.yml" config --format json > "$tmp/compose.json"

# The overlay extends infra-runner's deployer service; check it against a stand-in base file.
printf 'services:\n  deployer:\n    image: deployer\n' > "$tmp/runner.yml"
overlay=(docker compose --env-file /dev/null --project-directory "$root" -f "$tmp/runner.yml" -f "$root/deploy/docker-compose.infra-runner.yml")
if "${overlay[@]}" config --format json >/dev/null 2>&1; then
  echo 'overlay must require TELEMETRY_COMPOSE_DIR' >&2; exit 1
fi
TELEMETRY_COMPOSE_DIR=/home/ghrunner/infra-telemetry "${overlay[@]}" config --format json > "$tmp/overlay.json"

python3 - "$root" "$tmp/compose.json" "$tmp/overlay.json" <<'PY'
import json, os, re, sys
root, compose, overlay = sys.argv[1], json.load(open(sys.argv[2])), json.load(open(sys.argv[3]))
services = compose["services"]
expected = {"docker-proxy", "alloy-node", "alloy-gateway", "docker-stats"}
assert set(services) == expected, sorted(services)
assert "secrets" not in compose, "this project has no secrets"

# Host paths each service may see; all read-only, all absolute. The Docker socket only reaches
# docker-proxy, which exposes a filtered copy.
allowed_binds = {
    "docker-proxy": {"/var/run/docker.sock": "/var/run/docker.sock"},
    "alloy-node": {"/proc": "/host/proc", "/sys": "/host/sys", "/": "/host/root",
                   "/var/log/journal": "/var/log/journal"},
}
for name, s in services.items():
    assert s["image"] == f"ghcr.io/uye-ltd/{name}:latest", (name, s["image"])
    assert s["pull_policy"] == "never", name
    assert s.get("cap_drop") == ["ALL"], name
    assert "no-new-privileges:true" in s.get("security_opt", []), name
    assert s.get("read_only") is True, name
    assert s.get("user") == "473:473", f"{name} must run as uid 473"
    assert s.get("mem_limit"), name
    assert s.get("healthcheck", {}).get("test"), name
    assert not s.get("privileged") and not s.get("cap_add") and not s.get("devices"), name
    assert not s.get("ports"), f"{name} must not publish ports"
    binds = {v["source"]: v["target"] for v in s.get("volumes", []) if v["type"] == "bind"}
    assert binds == allowed_binds.get(name, {}), (name, binds)
    for v in s.get("volumes", []):
        if v["type"] == "bind":
            assert v.get("read_only") is True, (name, v)
        if v.get("target") == "/run/docker-proxy":
            assert v["type"] == "volume" and v["source"] == "docker-proxy", (name, v)
            assert bool(v.get("read_only")) == (name != "docker-proxy"), f"{name}: only docker-proxy writes the socket volume"
    for key in s.get("environment") or {}:
        assert not re.search(r"PASSWORD|SECRET|TOKEN|KEY", key), f"{name}: {key}"

assert services["docker-proxy"]["network_mode"] == "none"
assert services["alloy-node"]["network_mode"] == "host" and services["alloy-node"]["pid"] == "host"
assert "cgroup" not in services["alloy-node"], "alloy-node no longer needs the host cgroup namespace"
assert services["alloy-node"]["volumes"][2]["bind"]["propagation"] == "rslave"
assert set(services["alloy-gateway"]["networks"]) == {"telemetry", "ingest"}
assert set(services["docker-stats"]["networks"]) == {"telemetry"}
nets = compose["networks"]
assert nets["telemetry"]["internal"] is True and nets["telemetry"]["name"] == "telemetry-net"
assert nets["telemetry"]["ipam"]["config"][0]["subnet"] == "172.21.1.0/24"
assert nets["ingest"]["external"] is True and nets["ingest"]["name"] == "observability-ingest"
# Fail closed: without docker/.env the proxy cannot read the Docker socket and the journal stays
# unreadable.
assert services["docker-proxy"]["group_add"] == ["65534"]
assert services["alloy-node"]["group_add"] == ["65534"]

mounts = {v["target"]: v["source"] for v in overlay["services"]["deployer"]["volumes"]}
assert mounts["/workspace-telemetry"] == "/home/ghrunner/infra-telemetry"
order = {}
for f in sorted(os.listdir(f"{root}/deploy")):
    if not f.endswith(".plugin"):
        continue
    kv = dict(re.findall(r"^([A-Z0-9_]+)=(.*)$", open(f"{root}/deploy/{f}").read(), re.M))
    name = kv["PLUGIN_NAME"]
    assert f == f"{name}.plugin" and name in expected, f
    assert kv["PLUGIN_COMPOSE_SERVICE"] == name
    assert kv["PLUGIN_COMPOSE_PROJECT"] == "infra-telemetry" == compose["name"]
    assert kv["PLUGIN_COMPOSE_DIR"] == "/workspace-telemetry/docker"
    assert kv["PLUGIN_IMAGE"] == "ghcr.io/${GITHUB_ORG}/" + name + ":latest"
    assert kv["PLUGIN_CERT_IDENTITY"].endswith("/infra-telemetry/.github/workflows/ci.yml@refs/heads/main")
    hook = os.path.normpath(os.path.join(f"{root}/docker", kv["PLUGIN_POST_DEPLOY_0_SCRIPT"]))
    assert os.access(hook, os.X_OK), hook
    targets = [t for t, src in mounts.items() if src.endswith(f"/deploy/{f}")]
    assert len(targets) == 1, (f, targets)
    m = re.fullmatch(r"/plugins/(3[0-9])-" + re.escape(name) + r"\.plugin", targets[0])
    assert m, targets[0]
    order[name] = int(m.group(1))
assert set(order) == expected
# The proxy socket must exist before its consumers; the gateway before docker-stats sends to it.
assert order["docker-proxy"] < order["alloy-gateway"] < order["docker-stats"] < order["alloy-node"], order
PY
echo 'compose, privilege and descriptor checks passed'
