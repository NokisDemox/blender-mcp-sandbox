#!/bin/bash
# GPU and HEADLESS: validation, detection, the existing container and the
# compose files each combination loads.
set -eu

cd "$(dirname "$0")/.."
# shellcheck source=tests/fakes/env.sh
. tests/fakes/env.sh

# $1: GPU; $2: HEADLESS in the last 'make config'
modes() {
    ok
    says "GPU           $1"
    says "HEADLESS      $2"
    if [ "$1" = nvidia ]; then says /nvidia.yml; else silent /nvidia.yml; fi
    if [ "$2" = 1 ]; then
        silent /x11.yml
        silent /wayland.yml
    fi
}

container
# Detected, all four combinations
FAKE_NVIDIA=ok DISPLAY=:0 run config
modes nvidia 0
says /x11.yml
silent /wayland.yml
FAKE_NVIDIA=ok run config
modes nvidia 1
DISPLAY=:0 run config
modes none 0
run config
modes none 1
WAYLAND_DISPLAY=wayland-0 run config
modes none 0
says /wayland.yml
silent /x11.yml
FAKE_NVIDIA=127 run config
modes none 1
# An SSH session counts as headless, whatever the display
SSH_CONNECTION="a 1 b 2" DISPLAY=:0 WAYLAND_DISPLAY=wayland-0 run config
modes none 1
SSH_CONNECTION="a 1 b 2" DISPLAY=localhost:10.0 FAKE_NVIDIA=ok run config
modes nvidia 1

# Forced against what would be detected, from make and from the environment
for gpu in nvidia none; do
    for headless in 1 0; do
        run config GPU="$gpu" HEADLESS="$headless"
        modes "$gpu" "$headless"
        FAKE_NVIDIA=ok DISPLAY=:0 run config GPU="$gpu" HEADLESS="$headless"
        modes "$gpu" "$headless"
        GPU="$gpu" HEADLESS="$headless" run config
        modes "$gpu" "$headless"
    done
done
# Forced window without any display: no display files, so no empty entries
run config HEADLESS=0
modes none 0
silent /x11.yml
silent /wayland.yml
# Explicit auto is not explicit
FAKE_NVIDIA=ok run config GPU=auto HEADLESS=auto
modes nvidia 1

# Anything else is rejected
for setting in GPU=bad GPU= "GPU=auto none" GPU=% GPU=NVIDIA HEADLESS=bad HEADLESS= HEADLESS=yes HEADLESS=%; do
    run config "$setting"
    refused
    says "${setting%%=*} must be"
done
GPU=0 run config
refused
says "GPU must be"

# An existing container keeps its modes under auto
container stopped none 1
FAKE_NVIDIA=ok DISPLAY=:0 run config
modes none 1
FAKE_NVIDIA=ok DISPLAY=:0 run config GPU=auto HEADLESS=auto
modes none 1
container running nvidia 0
SSH_CONNECTION="a 1 b 2" run config
modes nvidia 0
# An explicit value still wins here ('up' and 'start' refuse it)
run config GPU=none HEADLESS=1
modes none 1
# Without labels: made before them, so NVIDIA with a window
container stopped
SSH_CONNECTION="a 1 b 2" run config
modes nvidia 0

# The container gets the resolved modes, as variables and labels
for line in 'sandbox.gpu=${SANDBOX_GPU:-nvidia}' 'sandbox.headless=${SANDBOX_HEADLESS:-0}' \
    'SANDBOX_GPU=${SANDBOX_GPU:-nvidia}' 'SANDBOX_HEADLESS=${SANDBOX_HEADLESS:-0}'; do
    grep -qF -- "- $line" compose/base.yml || { echo "compose/base.yml lacks $line"; exit 1; }
done
! grep -qiF nvidia.com compose/base.yml || { echo "compose/base.yml still asks for the GPU"; exit 1; }
grep -qF -- "- nvidia.com/gpu=all" compose/nvidia.yml || { echo "compose/nvidia.yml lacks the GPU"; exit 1; }

# 'help' does not need the engine
container running
run help
ok
uncalled podman
