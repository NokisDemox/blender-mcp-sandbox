#!/bin/bash
# Waiting for the MCP server, relaunching Blender and the audit of each mode.
set -eu

cd "$(dirname "$0")/.."
# shellcheck source=tests/fakes/env.sh
. tests/fakes/env.sh

# --- 'up' and 'start' without a window wait for the server
for target in up start; do
    container stopped none 1
    run "$target" MCP_WAIT_TIMEOUT=5
    ok
    called "exec blender_mcp_sandbox timeout 2 bash -c"
    called "/dev/tcp/localhost/"

    container stopped none 1
    FAKE_PORT=closed run "$target" MCP_WAIT_TIMEOUT=1
    refused
    says "did not answer: see 'make logs'"
    silent "GPU audit"
    uncalled "podman stop"
    uncalled "compose "
    [ -e "$FAKE_STATE/running" ] || fail "container not left running"

    # A window container is not waited for
    container stopped nvidia 0
    DISPLAY=:0 FAKE_PORT=closed run "$target"
    ok
    uncalled /dev/tcp
done
container
FAKE_PORT=closed run up MCP_WAIT_TIMEOUT=1
refused
says "did not answer"
says "The container is still running"

# A container that died while waiting ends the wait at once: one probe only
container stopped none 1
FAKE_PORT=crash run start MCP_WAIT_TIMEOUT=5
refused
says "did not answer: see 'make logs'"
says "The container is no longer running"
silent "still running"
[ "$(grep -c /dev/tcp "$CALLS")" -eq 1 ] || fail "kept polling a dead container"

# The timeout is a whole number of seconds; a leading zero is still decimal
for value in "" abc 5s -1 1.5 "1 2"; do
    container stopped none 1
    run up "MCP_WAIT_TIMEOUT=$value"
    refused
    says "MCP_WAIT_TIMEOUT must be a whole number of seconds"
    uncalled "podman start"
done
container stopped none 1
MCP_WAIT_TIMEOUT='' run up
refused
says "MCP_WAIT_TIMEOUT must be"
container stopped none 1
run up MCP_WAIT_TIMEOUT=08
ok
# MCP_TIMEOUT belongs to Claude Code, in milliseconds: make takes no notice
for value in 30000 abc; do
    container stopped none 1
    MCP_TIMEOUT=$value run up
    ok
    says "(up to 120 s)"
done

# --- 'blender' without a window
server=(blender --online-mode --command blender_mcp --host localhost --port 10800)
launch='exec -d -w /workspace blender_mcp_sandbox sh -c exec blender --online-mode --command blender_mcp --host localhost'

container running none 1
FAKE_PORT=closed run blender
ok
called "$launch"
called "> /tmp/blender-mcp.log 2>&1"

# A dead server, or another background Blender, does not count
container running none 1
process 20 Z "${server[@]}"
process 21 S blender --background --python script.py
FAKE_PORT=closed run blender
ok
called "$launch"

# A live server not listening yet, or anything answering on the port, does
container running none 1
process 20 S "${server[@]}"
FAKE_PORT=closed run blender
ok
says "already running"
uncalled "exec -d"

container running none 1
run blender
ok
says "already running"
uncalled "exec -d"

container running none 1
process 7 S /opt/entrypoint.sh
FAKE_PORT=closed run blender
ok
says "still starting"
uncalled "exec -d"

# --- 'blender' with a window
for labels in "" "nvidia 0"; do
    # shellcheck disable=SC2086
    container running $labels
    process 20 S blender
    run blender
    ok
    says "already running"
    uncalled "exec -d"

    # A closed window leaves a zombie
    # shellcheck disable=SC2086
    container running $labels
    process 20 Z blender
    process 1 S sleep infinity
    run blender
    ok
    called "exec blender > /tmp/blender-gui.log 2>&1"
    uncalled "blender_mcp --host"
done

container stopped none 1
run blender
refused
says "is not running"
uncalled "exec -d"

# --- audit follows the container, not the host or the command line
cycles="blender --background --python-exit-code 1 --python /opt/cycles_gpu_check.py"
renderer="blender --background --python-expr"

container running none 1
FAKE_NVIDIA=ok run audit GPU=nvidia
ok
says "GPU audit skipped"
uncalled "podman exec"
container running none 0
run audit
ok
says "GPU audit skipped"

container running nvidia 1
run audit GPU=none HEADLESS=0
ok
says "Cycles GPU devices: fake-gpu"
called "$cycles"
uncalled "$renderer"
for result in none silent; do
    container running nvidia 1
    FAKE_CYCLES=$result run audit
    refused
    says "GPU audit FAILED"
done

for labels in "" "nvidia 0"; do
    # shellcheck disable=SC2086
    container running $labels
    run audit HEADLESS=1
    ok
    says "[GPU audit] fake | NVIDIA fake"
    called "$renderer"
    uncalled "$cycles"
    # shellcheck disable=SC2086
    container running $labels
    FAKE_RENDERER=llvmpipe run audit
    refused
    says "GPU audit FAILED: not NVIDIA"
done

container stopped nvidia 1
run audit
refused
says "is not running"
uncalled "podman exec"
