#!/bin/bash
# Run every tests/test_*.sh, each with its own empty HOME and without the
# caller's display, SSH or mode settings. Prints the output of failures only.
set -u

cd "$(dirname "$0")/.." || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

passed=0
failed=0
for t in tests/test_*.sh; do
    home="$tmp/$(basename "$t" .sh)"
    mkdir -p "$home"
    if env -u SSH_CONNECTION -u DISPLAY -u WAYLAND_DISPLAY -u GPU -u HEADLESS \
        -u AI_CONFIG -u PROJECT_NAME -u MAKEFLAGS -u MFLAGS -u MAKELEVEL \
        HOME="$home" bash "$t" >"$home.log" 2>&1; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        echo "FAIL $t"
        sed 's/^/  /' "$home.log"
    fi
done

echo "tests: $passed passed, $failed failed"
[ "$failed" -eq 0 ] && [ "$passed" -gt 0 ]
