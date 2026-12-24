#!/bin/bash
# The entrypoint's mode branches, run with a fake blender and a fake bpy:
# no image, container engine or GPU.
set -eu

cd "$(dirname "$0")/.."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp"
unset SANDBOX_GPU SANDBOX_HEADLESS BLENDER_MCP_PORT FAKE_SEEN FAKE_USE FAKE_CRASH

mkdir "$tmp/bin"
# Logs each call in one write (the background call runs beside sleep) and runs
# the GPU check's Python against the fake bpy.
cat >"$tmp/bin/blender" <<'EOF'
#!/bin/bash
args="$*"
echo "CALL blender${args:+ ${args%%$'\n'*}}"
if [ "${2:-}" = --python-exit-code ]; then
    script=${@: -1} # the image's /opt holds docker/
    PYTHONPATH="$HOME" python3 -B "docker/${script#/opt/}"
fi
EOF
# Ends the script instead of idling.
cat >"$tmp/bin/sleep" <<'EOF'
#!/bin/bash
echo "CALL sleep $*"
EOF
chmod +x "$tmp/bin/blender" "$tmp/bin/sleep"

# Like Cycles: saved entries stay in `devices` after the hardware has gone, and
# get_devices_for_type returns only what is there now, the CPU included.
cat >"$tmp/bpy.py" <<'EOF'
import os
from types import SimpleNamespace as NS

use = os.environ.get("FAKE_USE", "1") == "1"
saved = NS(type="CUDA", use=use, name="fake-gpu")
cpu = NS(type="CPU", use=True, name="fake-cpu")
seen = [saved, cpu] if os.environ.get("FAKE_SEEN") == "1" else [cpu]


def get_devices_for_type(device_type):
    if os.environ.get("FAKE_CRASH") == "1":
        raise RuntimeError("fake crash")
    return [d for d in seen if d.type in (device_type, "CPU")]


prefs = NS(devices=[saved], refresh_devices=lambda: None,
           get_devices_for_type=get_devices_for_type)
context = NS(preferences=NS(addons={"cycles": NS(preferences=prefs)}))
EOF

# The image's working directory does not exist here.
cd() { :; }
export -f cd

# Run the entrypoint with the given VAR=value settings. The capture returns only
# once the background blender has exited too.
run() {
    label="$*"
    out=$(env "$@" PATH="$tmp/bin:$PATH" timeout 20 bash docker/entrypoint.sh 2>&1) ||
        fail "entrypoint exited with $?"
}
fail() {
    printf '%s: %s\n--- output\n%s\n' "${label:-no variables}" "$1" "$out"
    exit 1
}
has() { grep -qxF -- "$1" <<<"$out" || fail "missing line: $1"; }
lacks() { ! grep -qF -- "$1" <<<"$out" || fail "unexpected: $1"; }

window="--> [entrypoint] Launching Blender (relaunch: make blender)..."
server="CALL blender --online-mode --command blender_mcp --host localhost --port"
renderer="CALL blender --background --python-expr import gpu; gpu.init(); print('[GPU Audit] Vendor:', gpu.platform.vendor_get(), '| Renderer:', gpu.platform.renderer_get())"
cycles="CALL blender --background --python-exit-code 1 --python /opt/cycles_gpu_check.py"
failed="[GPU Audit] FAILED: no usable Cycles GPU device, or the check itself failed (see above)."
prefs="CALL blender --background --python /opt/startup_init.py"

# Neither variable set: preferences, renderer audit, then the window.
run
has "$prefs"
has "$renderer"
has "$window"
has "CALL blender"
has "CALL sleep infinity"
lacks "blender_mcp"
lacks "python-exit-code"
[ "$(grep -nxF -- "$renderer" <<<"$out" | cut -d: -f1)" -lt "$(grep -nxF -- "$window" <<<"$out" | cut -d: -f1)" ] ||
    fail "audit does not come before the window"

run SANDBOX_GPU=none SANDBOX_HEADLESS=1
has "$prefs"
lacks "GPU Audit"
lacks "python-exit-code"
lacks "$window"
has "$server 10800"
has "CALL sleep infinity"

run SANDBOX_GPU=none SANDBOX_HEADLESS=1 BLENDER_MCP_PORT=12345
has "$server 12345"

run SANDBOX_GPU=none SANDBOX_HEADLESS=0
lacks "GPU Audit"
lacks "python-exit-code"
lacks "blender_mcp"
has "$window"
has "CALL blender"

run SANDBOX_GPU=nvidia SANDBOX_HEADLESS=1 FAKE_SEEN=1
has "$cycles"
has "[GPU Audit] Cycles GPU devices: fake-gpu"
lacks "FAILED"
lacks "Renderer:"
has "$server 10800"

# A saved entry for a GPU that is gone, a disabled device and a crashing check
# all fail, and start-up continues.
for setting in FAKE_SEEN=0 FAKE_USE=0 FAKE_CRASH=1; do
    run SANDBOX_GPU=nvidia SANDBOX_HEADLESS=1 FAKE_SEEN=1 "$setting"
    has "$failed"
    has "$server 10800"
    has "CALL sleep infinity"
done

# A command replaces Blender: preferences and audit only, no server.
label="headless with a command"
out=$(env SANDBOX_GPU=none SANDBOX_HEADLESS=1 PATH="$tmp/bin:$PATH" \
    timeout 20 bash docker/entrypoint.sh echo CMD-RAN 2>&1) || fail "entrypoint exited with $?"
has "$prefs"
has "CMD-RAN"
lacks "blender_mcp"
lacks "CALL sleep"
