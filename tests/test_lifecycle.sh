#!/bin/bash
# up, start, stop, down, rebuild, purge and xhost on absent, running, stopped
# and unlabelled containers.
set -eu

cd "$(dirname "$0")/.."
# shellcheck source=tests/fakes/env.sh
. tests/fakes/env.sh

ssh="SSH_CONNECTION=a 1 b 2"
grant="xhost +SI:localuser:$(id -un)"
revoke="xhost -SI:localuser:$(id -un)"
start="podman start blender_mcp_sandbox"
# Run make as over SSH with a forwarded display
remote() { export "$ssh" DISPLAY=localhost:10.0; run "$@"; unset SSH_CONNECTION DISPLAY; }

# --- No container: compose creates it with the detected modes
container
FAKE_NVIDIA=ok DISPLAY=:0 run up
ok
called "compose up -d gpu=nvidia headless=0"
called "$grant"
says "[GPU audit] fake | NVIDIA fake"
silent "Waiting for"
uncalled "$start"

container
run up
ok
called "compose up -d gpu=none headless=1"
says "Waiting for the Blender MCP server"
says "GPU audit skipped"
uncalled xhost

# A container without a window gets no X access, whatever DISPLAY says
container
DISPLAY=:0 run up HEADLESS=1
ok
called "compose up -d gpu=none headless=1"
uncalled xhost
container
remote up
ok
called "compose up -d gpu=none headless=1"
uncalled xhost

# A window needs a local display when asked for by name
container
for display in "" localhost:10.0; do
    DISPLAY=$display run up HEADLESS=0
    refused
    says "needs a local display"
    uncalled "compose up"
    uncalled xhost
done
container
WAYLAND_DISPLAY=wayland-0 run up HEADLESS=0
ok
called "compose up -d gpu=none headless=0"

# A failed grant still stops 'up' from creating a window
container
FAKE_XHOST=fail DISPLAY=:0 run up
refused
uncalled "compose up"

# --- Existing containers are started by the engine, never by compose
for state in running stopped; do
    container "$state" none 1
    FAKE_NVIDIA=ok DISPLAY=:0 run up
    ok
    called "$start"
    uncalled "compose "
    uncalled xhost
    says "GPU audit skipped"
    silent "older image"

    container "$state" nvidia 0
    DISPLAY=:0 run up
    ok
    called "$start"
    called "$grant"
    uncalled "compose "
    says "[GPU audit]"

    # Unlabelled: NVIDIA with a window
    container "$state"
    DISPLAY=:0 run up
    ok
    called "$start"
    called "$grant"
    uncalled "compose "
    says "[GPU audit] fake | NVIDIA fake"

    container "$state" nvidia 0
    DISPLAY=:0 run start
    ok
    uncalled "compose "
    called "$start"
    called "$grant"
    silent "GPU audit"

    container "$state" none 1
    run start
    ok
    uncalled "compose "
    called "$start"
    says "Waiting for"
    uncalled xhost
done

# The audit fails 'up' as before
container stopped
FAKE_RENDERER=llvmpipe DISPLAY=:0 run up
refused
uncalled "compose "
says "GPU audit FAILED"

# --- An explicit value cannot change the container
for target in up start; do
    for setting in GPU=nvidia HEADLESS=0; do
        container stopped none 1
        DISPLAY=:0 run "$target" "$setting"
        refused
        says "run 'make down' first"
        uncalled "$start"
        uncalled "compose "
        uncalled xhost
    done
    container running
    run "$target" GPU=none
    refused
    uncalled "compose "
    says "was created with GPU=nvidia"
    container running
    run "$target" HEADLESS=1
    refused
    uncalled "compose "
    says "was created with HEADLESS=0"
    # A matching value is fine
    container stopped none 1
    run "$target" GPU=none HEADLESS=1
    ok
    uncalled "compose "
done

# --- A stopped window container needs a usable display
for target in up start; do
    for labels in "" "nvidia 0"; do
        # shellcheck disable=SC2086
        container stopped $labels
        run "$target"
        refused
        says "from the desktop"
        says "make down && make up"
        uncalled "$start"
        uncalled "compose "
        # shellcheck disable=SC2086
        container stopped $labels
        remote "$target"
        refused
        uncalled "compose "
        says "no usable display"
        uncalled "$start"
        uncalled xhost
    done
    container stopped nvidia 0
    run "$target" HEADLESS=0
    refused
    uncalled "compose "
    says "no usable display"
    container stopped nvidia 0
    created_with WAYLAND_DISPLAY=wayland-0
    WAYLAND_DISPLAY=wayland-0 run "$target"
    ok
    uncalled "compose "
    container stopped nvidia 0
    FAKE_XHOST=fail DISPLAY=:0 run "$target"
    refused
    uncalled "compose "
    uncalled "$start"
done

# A running one never fails because of the caller's display
for target in up start; do
    container running
    run "$target"
    ok
    uncalled "compose "
    container running
    FAKE_XHOST=fail remote "$target"
    ok
    uncalled "compose "
    container running
    run "$target" HEADLESS=0
    ok
    uncalled "compose "
done

# --- A stopped window container keeps its display settings
# Run make $1 in a session with DISPLAY=$2 and WAYLAND_DISPLAY=$3 (- is unset)
session() {
    [ "$2" = - ] || export DISPLAY="$2"
    [ "$3" = - ] || export WAYLAND_DISPLAY="$3"
    run "$1"
    unset DISPLAY WAYLAND_DISPLAY
}
# Stopped, unlabelled ($1 empty) or labelled, created in session $2, $3
created_in() {
    # shellcheck disable=SC2086
    container stopped $1
    local vars=()
    [ "$2" = - ] || vars+=("DISPLAY=$2")
    [ "$3" = - ] || vars+=("WAYLAND_DISPLAY=$3")
    created_with "${vars[@]}"
}
differs() { # $@: variables that must be named
    local name
    refused
    says "make down && make up"
    for name in "$@"; do says "$name: blender_mcp_sandbox was created with"; done
    uncalled "$start"
    uncalled "compose "
    uncalled xhost
}
for target in up start; do
    for labels in "" "nvidia 0" "none 0"; do
        # The same session is accepted: X11 only, Wayland only, both
        for same in ":0 -" "- wayland-0" ":0 wayland-0"; do
            read -r x w <<<"$same"
            created_in "$labels" "$x" "$w"
            session "$target" "$x" "$w"
            ok
            called "$start"
        done
        # Empty is the same as unset
        created_in "$labels" :0 -
        session "$target" :0 ""
        ok
        created_in "$labels" "" wayland-0
        session "$target" - wayland-0
        ok

        created_in "$labels" :0 -
        session "$target" :1 -
        differs DISPLAY
        says "was created with ':0', this session has ':1'."
        created_in "$labels" - wayland-0
        session "$target" - wayland-1
        differs WAYLAND_DISPLAY
        # Wayland to X11 and back
        created_in "$labels" - wayland-0
        session "$target" :0 -
        differs DISPLAY WAYLAND_DISPLAY
        created_in "$labels" :0 -
        session "$target" - wayland-0
        differs DISPLAY WAYLAND_DISPLAY
        # One of two is gone, or has appeared
        created_in "$labels" :0 wayland-0
        session "$target" :0 -
        differs WAYLAND_DISPLAY
        silent "DISPLAY: blender_mcp_sandbox was created with ':0'"
        created_in "$labels" :0 wayland-0
        session "$target" - wayland-0
        differs DISPLAY
        created_in "$labels" :0 -
        session "$target" :0 wayland-0
        differs WAYLAND_DISPLAY
    done

    # Without a usable display, that message comes first
    created_in "nvidia 0" :0 -
    remote "$target"
    refused
    says "no usable display"
    silent "was created with '"
    uncalled xhost

    # A running container and one without a window are never compared
    created_in "nvidia 0" :0 -
    touch "$FAKE_STATE/running"
    session "$target" :1 wayland-0
    ok
    uncalled ".Config.Env"
    created_in "none 1" - -
    session "$target" :1 wayland-0
    ok
    called "$start"
    uncalled ".Config.Env"

    # Created by 'up', stopped, then used from the same and from another session
    for same in ":0 -" "- wayland-0" ":0 wayland-0"; do
        read -r x w <<<"$same"
        container
        session up "$x" "$w"
        ok
        session stop "$x" "$w"
        ok
        session "$target" "$x" "$w"
        ok
        called "$start"
        session stop "$x" "$w"
        session "$target" :7 "$w"
        differs DISPLAY
    done
done
# stop and down never compare
for target in stop down; do
    created_in "nvidia 0" :0 -
    session "$target" :1 wayland-0
    ok
    uncalled ".Config.Env"
done

# --- A new image is only announced
container running none 1
FAKE_CURRENT_IMAGE=img2 run up
ok
says "older image: run 'make down && make up'"
uncalled "compose "

# --- AI_CONFIG mismatch is still refused
container running none 1
run up AI_CONFIG=host
refused
says "was created with AI_CONFIG=isolated"
uncalled "$start"

# --- stop and down work in every mode, with no display and over SSH
for labels in "" "nvidia 0" "nvidia 1" "none 0" "none 1"; do
    for target in stop down; do
        # shellcheck disable=SC2086
        container running $labels
        run "$target"
        ok
        [ "$target" = down ] || uncalled "compose "
        uncalled xhost
        uncalled x11.yml
        uncalled wayland.yml
        # shellcheck disable=SC2086
        container running $labels
        FAKE_XHOST=fail remote "$target" GPU=none HEADLESS=1
        ok
        [ "$target" = down ] || uncalled "compose "
        if [ "${labels#* }" = 1 ]; then uncalled xhost; else called "$revoke"; fi
    done
done
container running nvidia 0
DISPLAY=:0 run stop
ok
uncalled "compose "
called "podman stop blender_mcp_sandbox"
called "$revoke"
container running none 1
DISPLAY=:0 run down
ok
called "compose down"
uncalled xhost

# With no container to read, 'down' takes back a grant a failed 'up' may have left
container
DISPLAY=:0 run down
ok
called "$revoke"

# --- The engine's stop reports an error
unset FAKE_STOP FAKE_STATUS
note="the container did stop"
# Stopped all the same: a warning. X access is revoked for a window only.
for labels in "" "nvidia 0" "nvidia 1" "none 0" "none 1"; do
    for state in exited stopped; do
        # shellcheck disable=SC2086
        container running $labels
        FAKE_STOP=cleanup FAKE_STATUS=$state DISPLAY=:0 run stop
        ok
        says "Error: fake cleanup failure"
        says "$note"
        if [ "${labels#* }" = 1 ]; then uncalled xhost; else called "$revoke"; fi
    done
done
# A failed revoke stays non-fatal
container running nvidia 0
FAKE_STOP=cleanup FAKE_XHOST=fail DISPLAY=:0 run stop
ok
says "could not revoke"
says "$note"
# Still running, not fully stopped, or unknown: an error, X access revoked anyway
for case in "stuck " "cleanup paused" "cleanup stopping" "cleanup unreadable"; do
    read -r stop state <<<"$case"
    container running nvidia 0
    FAKE_STOP=$stop FAKE_STATUS=$state DISPLAY=:0 run stop
    refused
    says "Error: fake $stop failure"
    silent "$note"
    called "$revoke"
done
# No container
container
DISPLAY=:0 run stop
refused
says "no such container"
silent "$note"
uncalled xhost
# A normal stop prints the command and nothing else, and asks for no state
container running nvidia 0
DISPLAY=:0 run stop
ok
[[ $out == *"podman stop blender_mcp_sandbox" && $out != *$'\n'* ]] || fail "unexpected output"
uncalled "State.Status"
called "$revoke"

# 'start' with nothing to start
container
DISPLAY=:0 run start
refused
uncalled "compose "
says "run 'make up'"
uncalled xhost

# --- rebuild chooses the modes again
container running nvidia 0
remote rebuild
ok
called "compose down"
called "compose build --no-cache"
called "compose up -d gpu=none headless=1"

container running none 1
FAKE_NVIDIA=ok DISPLAY=:0 run rebuild
ok
called "compose up -d gpu=nvidia headless=0"

# Explicit values reach its 'up'; an impossible one removes nothing
container running nvidia 0
run rebuild GPU=nvidia HEADLESS=1
ok
called "compose up -d gpu=nvidia headless=1"
container running nvidia 0
run rebuild HEADLESS=0
refused
uncalled "compose "

# --- purge of a window container with no display
container running
run purge <<<y
ok
called "compose down -v"
uncalled x11.yml
uncalled wayland.yml
