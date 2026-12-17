#!/usr/bin/env bash
# Exercise the built image's command with a loopback-only streaming provider.
set -euo pipefail
image=${1:-localhost/claudio-pi:dev}
# OpenShell copies the image workspace before mounting it, without group 0.
podman run --rm -i --user 23456:23456 --network none --entrypoint python3 "$image" - <<'PY'
from pathlib import Path
import shutil

assert Path.home() == Path("/sandbox")
workspace = Path("/tmp/seeded-workspace")
shutil.copytree("/sandbox", workspace, symlinks=True)
assert (workspace / ".pi/agent/models.json").is_file()
print("PASS: workspace readable by arbitrary UID/GID")
PY

entrypoint=$(podman image inspect --format '{{json .Config.Entrypoint}}' "$image")
podman run --rm -i --user 23456:0 --network none --entrypoint python3 "$image" - "$entrypoint" "${INSTALL_MAPT:-false}" <<'PY'
import json
import os
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import subprocess
import sys
import threading
import tempfile
import shutil

assert os.getuid() != 0
# Podman needs an XDG directory owned by this arbitrary OpenShift UID.
with tempfile.TemporaryDirectory() as cfg:
    subprocess.run(["podman", "--version"], env=dict(os.environ, XDG_CONFIG_HOME=cfg),
                   check=True, stdout=subprocess.DEVNULL)
for tool in ("pi", "git", "jq", "skopeo", "curl"):
    subprocess.run([tool, "--version"], check=True, stdout=subprocess.DEVNULL)

for tool in "kubectl kubectl-ka gh glab yq tkn kustomize uv acli gws aws gcloud".split():
    assert shutil.which(tool), tool
mapt = Path("/usr/local/share/productization-skills/productization-plugin/skills/mapt-provisioner")
assert mapt.is_dir() == (sys.argv[2] == "true")
assert mapt.is_dir() == bool(shutil.which("mapt")) == bool(shutil.which("pulumi"))
assert mapt.is_dir() == (Path.home() / ".pulumi/plugins").is_dir()
subprocess.run(["pip3", "check"], check=True)
subprocess.run(["gcloud", "version"], stdout=subprocess.DEVNULL, check=True)
assert os.access(Path.home() / ".config/gcloud", os.W_OK)

# Run the unmodified ITS listing script against two archived test runs.
script = Path("/usr/local/share/productization-skills/productization-plugin/skills/"
              "konflux-its-analyzer/scripts/get_failed_pipelineruns.sh")
with tempfile.TemporaryDirectory() as tmp:
    kubectl = Path(tmp) / "kubectl"
    rows = [{"metadata": {"name": name, "creationTimestamp": "2026-01-15T12:00:00Z"},
             "status": {"conditions": [{"type": "Succeeded", "status": state}]}}
            for name, state in [("passed", "True"), ("failed", "False")]]
    kubectl.write_text('#!/bin/sh\n[ "$1 $2 $3" = "ka get pipelineruns" ] || exit 2\n'
                       'echo \'' + json.dumps({"items": rows}) + "'\n")
    kubectl.chmod(0o700)
    env = dict(os.environ, PATH=tmp + ":" + os.environ["PATH"],
               KUBECONFIG="/dev/null", KUBEARCHIVE_HOST="https://offline.invalid")
    listing = subprocess.check_output(["bash", script, "fixture", "2026-01-15"], env=env)
    assert [r["name"] for r in json.loads(listing)] == ["failed"]

class Mock(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        assert body["stream"] and body["model"] == "cb-inkling-2-small"
        assert body.get("reasoning_effort") == "high"
        assert body.get("thinking_token_budget") == 16384, list(body)
        assert body.get("max_tokens", 0) == 32768, body.get("max_tokens")
        assert "unattended automation job" in json.dumps(body["messages"])
        assert "konflux-its-analyzer" in json.dumps(body["messages"])
        if self.server.deny:
            self.send_error(403, "Access Denied")
            return
        assert ("mapt-provisioner" in json.dumps(body["messages"])) == mapt.is_dir()
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        for delta, finish in [({"role":"assistant", "content":"fixture-ok"}, None), ({}, "stop")]:
            event = {"id":"test", "model":"fixture", "object":"chat.completion.chunk",
                     "choices":[{"index":0, "delta":delta, "finish_reason":finish}]}
            self.wfile.write(f"data: {json.dumps(event)}\n\n".encode())
        self.wfile.write(b"data: [DONE]\n\n")

server = HTTPServer(("127.0.0.1", 0), Mock)
server.deny = False
threading.Thread(target=server.serve_forever, daemon=True).start()
agent = Path.home() / ".pi/agent"
config = agent / "models.json"
models = json.loads(config.read_text())
provider = models["providers"]["models-corp"]
provider.update(baseUrl=f"http://127.0.0.1:{server.server_port}/v1", apiKey="offline-fixture")
config.unlink()
config.write_text(json.dumps(models))
cmd = json.loads(sys.argv[1]) + ["Report status."]
result = subprocess.run(cmd, stdout=subprocess.PIPE, text=True, timeout=30, check=True)
events = [json.loads(line) for line in result.stdout.splitlines()]
assert any(e["type"] == "agent_end" and "fixture-ok" in json.dumps(e) for e in events), events[-1:]
assert not list((agent / "sessions").rglob("*.jsonl"))
server.deny = True
failed = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
assert failed.returncode != 0
assert any(json.loads(line).get("message", {}).get("stopReason") == "error"
           for line in failed.stdout.splitlines())
print(f"PASS: 403 fails closed, non-root CLI checks, skill discovery, {len(events)} JSON events, no saved session")
PY
