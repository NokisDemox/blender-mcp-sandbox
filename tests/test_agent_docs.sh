#!/bin/bash
# The agent instructions shipped in workspace/ can be committed, and nothing
# else new there can. Their meaning is not tested.
set -eu

cd "$(dirname "$0")/.."

fail() {
    echo "$1"
    exit 1
}

# $1: path; succeeds if the ignore rules match it. --no-index: also for tracked files.
ignored() {
    local status=0
    git check-ignore --no-index -q "$1" || status=$?
    [ "$status" -le 1 ] || fail "git check-ignore failed on $1"
    [ "$status" -eq 0 ]
}

for file in workspace/AGENTS.md workspace/CLAUDE.md; do
    [ -f "$file" ] || fail "missing: $file"
    ! ignored "$file" || fail "ignored: $file"
done
ignored workspace/some-user-file.md || fail "workspace/ no longer ignores user files"

grep -qx '@AGENTS.md' workspace/CLAUDE.md || fail "CLAUDE.md does not import AGENTS.md"
for variable in SANDBOX_GPU=none SANDBOX_HEADLESS=1; do
    grep -qF "$variable" workspace/AGENTS.md || fail "AGENTS.md lacks: $variable"
done
