#!/bin/bash
# Every compose file the Makefile passes must open from inside compose/, which is
# where podman-compose 1.3.0 is when it reads them.
set -eu

cd "$(dirname "$0")/.."

# Own HOME and settings, so a direct run never touches the caller's files.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp"
unset SSH_CONNECTION DISPLAY WAYLAND_DISPLAY GPU HEADLESS AI_CONFIG PROJECT_NAME MAKEFLAGS MFLAGS MAKELEVEL

# Stands in for the compose engine; make runs it from the checkout root.
cat >"$HOME/fake-compose" <<'EOF'
#!/bin/bash
cd compose || exit 1
while [ $# -gt 0 ]; do
    if [ "$1" = -f ]; then
        [ -r "$2" ] || { echo "cannot open $2" >&2; exit 1; }
        basename "$2" >>"$HOME/opened"
        shift
    fi
    shift
done
EOF
chmod +x "$HOME/fake-compose"
mkdir -p "$HOME/.claude"
touch "$HOME/.claude/.credentials.json"

# $1: checkout; $2: expected files; rest: make settings
check() {
    local repo=$1 want=$2
    shift 2
    : >"$HOME/opened"
    make -C "$repo" --no-print-directory build COMPOSE_ENGINE="$HOME/fake-compose" "$@" >/dev/null
    local got
    got=$(tr '\n' ' ' <"$HOME/opened")
    [ "$got" = "$want " ] || { echo "make build $* in $repo: opened '$got', want '$want '"; exit 1; }
}

all="base.yml podman.yml wayland.yml x11.yml hostconfig.yml hostlogin.yml"
full=(CONTAINER_ENGINE=podman AI_CONFIG=host DISPLAY=:0 WAYLAND_DISPLAY=wayland-0)
check . "$all" "${full[@]}"
check . "base.yml" CONTAINER_ENGINE=docker AI_CONFIG=isolated

spaced="$tmp/check out"
mkdir "$spaced"
cp -r Makefile compose "$spaced"
check "$spaced" "$all" "${full[@]}"
