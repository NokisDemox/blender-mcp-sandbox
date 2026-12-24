# shellcheck shell=bash
# Sourced by the make tests from the checkout root: a temporary HOME, the fake
# host tools and a fake engine state. No container, image, GPU or display.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp"
unset SSH_CONNECTION DISPLAY WAYLAND_DISPLAY XDG_RUNTIME_DIR GPU HEADLESS AI_CONFIG PROJECT_NAME \
    MCP_WAIT_TIMEOUT CONTAINER_ENGINE COMPOSE_ENGINE MAKEFLAGS MFLAGS MAKELEVEL
unset SANDBOX_GPU SANDBOX_HEADLESS BLENDER_MCP_PORT
unset FAKE_NVIDIA FAKE_XHOST FAKE_PORT FAKE_CURRENT_IMAGE FAKE_CYCLES FAKE_RENDERER
export PATH="$PWD/tests/fakes:$PATH"
export FAKE_STATE="$tmp/state" CALLS="$tmp/calls" FAKE_PROC="$tmp/proc"

# Forget the container. $1 (optional): running or stopped; $2: GPU label;
# $3: headless label. No labels means a container made before them.
container() {
    rm -rf "$FAKE_STATE" "$FAKE_PROC"
    mkdir -p "$FAKE_STATE" "$FAKE_PROC"
    : >"$CALLS"
    [ $# -gt 0 ] || return 0
    touch "$FAKE_STATE/exists"
    [ "$1" != running ] || touch "$FAKE_STATE/running"
    echo "${2:-}" >"$FAKE_STATE/gpu"
    echo "${3:-}" >"$FAKE_STATE/headless"
    echo isolated >"$FAKE_STATE/ai"
    echo img1 >"$FAKE_STATE/image"
    created_with DISPLAY=:0
}

# The environment the container was created with, one NAME=value per argument
created_with() {
    printf '%s\n' PATH=/usr/bin "$@" >"$FAKE_STATE/env"
}

# A process in the container: $1: pid; $2: state; rest: command line
process() {
    local pid=$1 state=$2
    shift 2
    mkdir -p "$FAKE_PROC/$pid"
    echo "${1##*/}" >"$FAKE_PROC/$pid/comm"
    echo "$pid (${1##*/}) $state 1 1 1" >"$FAKE_PROC/$pid/stat"
    : >"$FAKE_PROC/$pid/cmdline"
    [ "$state" = Z ] || printf '%s\0' "$@" >"$FAKE_PROC/$pid/cmdline"
}

# Run make with these arguments; keeps its output and status
run() {
    label="make $*"
    : >"$CALLS"
    status=0
    out=$(timeout 30 make --no-print-directory AI_CONFIG=isolated "$@" 2>&1) || status=$?
}
fail() {
    printf '%s: %s\n--- output (status %s)\n%s\n--- calls\n%s\n' \
        "$label" "$1" "$status" "$out" "$(cat "$CALLS")"
    exit 1
}
ok() { [ "$status" -eq 0 ] || fail "failed"; }
refused() { [ "$status" -ne 0 ] || fail "succeeded"; }
says() { grep -qF -- "$1" <<<"$out" || fail "output lacks: $1"; }
silent() { ! grep -qF -- "$1" <<<"$out" || fail "unexpected output: $1"; }
called() { grep -qF -- "$1" "$CALLS" || fail "not called: $1"; }
uncalled() { ! grep -qF -- "$1" "$CALLS" || fail "unexpected call: $1"; }
