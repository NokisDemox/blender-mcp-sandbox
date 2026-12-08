<div align="center">

# Blender MCP Sandbox

[![Blender 5.2.2](https://img.shields.io/badge/Blender-5.2.2-F5792A?logo=blender&logoColor=white)](https://www.blender.org/)
[![Blender MCP 1.0.3](https://img.shields.io/badge/Blender_MCP-1.0.3-2B2B2B)](https://projects.blender.org/lab/blender_mcp)
[![OpenCode](https://img.shields.io/badge/OpenCode-included-1F2937)](https://opencode.ai/)
[![Claude Code](https://img.shields.io/badge/Claude_Code-included-D97757?logo=claude&logoColor=white)](https://www.anthropic.com/claude-code)
[![Podman](https://img.shields.io/badge/Podman-rootless-892CA0?logo=podman&logoColor=white)](https://podman.io/)
[![NVIDIA](https://img.shields.io/badge/GPU-NVIDIA_CDI-76B900?logo=nvidia&logoColor=white)](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue)](LICENSE)

</div>

GPU-accelerated, rootless container sandbox for **Blender 5.2.2** with the
**Blender MCP add-on 1.0.3**, plus **OpenCode** and **Claude Code** inside
the container, both preconfigured to drive Blender through MCP.

- All Blender work stays in `./workspace` (mounted as `/workspace`).
- Everything runs as a **non-root user matching your host user**, so files
  you create are owned by you. No sudo in the image.
- By default the AI clients **use your host config** (see
  [Host config mode](#host-config-mode-default)). The repo is meant as a
  sandbox for multi-agent, multi-provider Blender development setups.

## Host config mode (default)

With the default `AI_CONFIG=host`, the container mounts your real
`~/.claude`, `~/.config/opencode` and `~/.local/share/opencode`
**read-write**, and `~/.gitconfig` read-only. That means:

- Your logins, providers, agents, skills, MCP servers and sessions work in
  the container as-is, and sessions started there show up on the host.
- Agents in the container **can edit those config dirs**. *This is expected*:
  it is how you set up and tune multi-agent configs from inside the
  sandbox. Nothing else in your home is mounted.
- `make build` / `make up` create the dirs if missing and copy
  `~/.claude.json` to `~/.claude/.claude.json` once (the container sets
  `CLAUDE_CONFIG_DIR=~/.claude`).

Want a container that cannot touch your host config? Use
`AI_CONFIG=isolated` (named volumes, log in once inside). Details in
[Config modes](#config-modes).

## Requirements

- Linux with an NVIDIA GPU, the NVIDIA Container Toolkit and CDI
  configured (`nvidia.com/gpu=all` must resolve).
- **Podman** (rootless) with `podman-compose` or `podman compose`. This is
  the tested setup. Docker with `docker compose` should work but is
  **untested**.
- A Wayland or X11 desktop. Both are supported; tested on KDE Plasma 6
  (Wayland, with XWayland for X11 fallback).

## Quickstart

```bash
make build      # build the image for your user (first time: slow)
make up         # start container + Blender GUI, print GPU audit
make opencode   # OpenCode in /workspace, Blender MCP ready
make claude     # ...or Claude Code
```

Then ask the agent e.g. "create a cube in Blender". For Claude Code,
approve the `blender` project MCP server the first time.

Day to day:

```bash
make stop / start      # pause / resume the same container
make blender           # reopen Blender after closing its window
make shell             # bash as your user in /workspace (prints a status banner)
make shell P=myproj    # ...in /workspace/myproj (also for opencode / claude)
make rootshell         # root shell, see below
make logs              # entrypoint + Blender output
make config            # show the settings and compose files in use
make down              # remove the container (configs and sessions are kept)
make help              # all targets
```

## Architecture

```mermaid
flowchart LR
    subgraph host["Host: NVIDIA GPU, Podman, Wayland / X11"]
        gpu["GPU (CDI)"]
        display["Wayland socket<br/>/tmp/.X11-unix (ro)"]
        ws["./workspace"]
        cfg["AI config<br/>host dirs or volumes"]

        subgraph box["Container: your UID, no sudo, no published ports"]
            init["init (PID 1)"]
            blender["Blender GUI<br/>MCP add-on :10800"]
            bridge["blender-mcp bridge"]
            clients["OpenCode / Claude Code"]
            init --> blender
            clients -- stdio --> bridge
            bridge -- "localhost:10800" --> blender
        end
    end

    gpu --> blender
    display --> blender
    ws <-->|/workspace| blender
    ws <-->|/workspace| clients
    cfg <--> clients
```

The AI client starts the `blender-mcp` bridge, which talks to the add-on
on `localhost:10800` inside the container. The port is **not** published
to the host: all MCP clients run in the container.

## Display (Wayland and X11)

The Makefile picks compose overrides from your session:

| Host variable set | Override | Mounts |
|---|---|---|
| `WAYLAND_DISPLAY` | `compose/wayland.yml` | only the Wayland socket, at `/run/user/<uid>/` |
| `DISPLAY` | `compose/x11.yml` | `/tmp/.X11-unix` (ro) |

Both are added on a Wayland session with XWayland. Only the Wayland
socket is shared, not your whole `$XDG_RUNTIME_DIR` (no D-Bus, PipeWire,
keyring, etc.). When `DISPLAY` is set, `make up` grants X access to your
user only (`xhost +SI:localuser:<you>`) and `make down` revokes it.

## Container user and root access

The image is built with your user name, UID, GID and home path (passed by
the Makefile). On Podman, `userns_mode: keep-id` (`compose/podman.yml`)
maps your UID 1:1, so files in `./workspace` are owned by you.

There is **no sudo**; agents in the container cannot become root. When
*you* need root:

```bash
make rootshell         # exec -u 0 into the running container (host side only)
```

- Root changes (e.g. `apt-get install`) are lost on `make down`. Persist
  them in `docker/Dockerfile`.
- Avoid creating files in `/workspace` as root: they end up owned by a
  subordinate UID (Podman) or root (Docker) on the host.

## Git

`git` is installed by default (`INSTALL_GIT=0` to skip) and uses your
host `~/.gitconfig` in host mode. Use it for **local commits only**. No
SSH keys or credentials are mounted: fetch, pull and push from the host.

## AI clients

Both clients are installed at build time as your user:

```bash
make build INSTALL_CLAUDE=0                               # OpenCode only
make build INSTALL_OPENCODE=0                             # Claude Code only
make build OPENCODE_VERSION=x.y.z CLAUDE_VERSION=x.y.z    # pin versions
```

Empty versions mean "latest at build time". Claude Code self-updates are
disabled (`DISABLE_AUTOUPDATER=1`); update by rebuilding.

The Blender MCP wiring ships in the workspace and is the same in both
modes:

| Client | File | Notes |
|---|---|---|
| OpenCode | `workspace/opencode.json` | Merged on top of your global config; found from any subfolder. |
| Claude Code | `workspace/.mcp.json` | Project MCP file; `make claude P=…` also passes it via `--mcp-config`. |

Other MCP clients can run in the container too: point them at
`/usr/local/bin/blender-mcp` (stdio).

### Config modes

`$HOME` in the container is the same path as on the host. The mode only
decides what backs each directory:

| Path in the container | `host` (default) | `isolated` |
|---|---|---|
| `~/.claude` | host dir, rw | volume `claude-config` |
| `~/.config/opencode` | host dir, rw | volume `opencode-config` |
| `~/.local/share/opencode` (sessions, auth) | host dir, rw | volume `opencode-data` |
| `~/.local/state/opencode` | volume (never shared) | volume |
| `~/.cache` | volume | volume |
| `~/.gitconfig` | host file, ro | not mounted |

`~/.local/state/opencode` holds the OpenCode service registration; sharing
it makes the host and container services kill each other.

Switching modes needs a fresh container (`make up` refuses otherwise):

```bash
make down && make up AI_CONFIG=isolated
make down && make up      # back to host; isolated volumes are kept
```

Volumes survive `down` and `rebuild`. `make purge` (asks first) deletes
this project's container, image and volumes, nothing else.

## Configuration

Defaults live in the `Makefile`; override them on the command line, e.g.
`make build INSTALL_CLAUDE=0`.

| Variable | Default | Meaning |
|---|---|---|
| `PROJECT_NAME` | `blender_mcp_sandbox` | Compose project, container and image name |
| `BLENDER_VERSION` | `5.2.2` | Blender version |
| `MCP_VERSION` | `1.0.3` | MCP add-on + bridge version |
| `AI_CONFIG` | `host` | `host` or `isolated` |
| `INSTALL_GIT` | `1` | Install git |
| `INSTALL_OPENCODE` | `1` | Install OpenCode |
| `INSTALL_CLAUDE` | `1` | Install Claude Code |
| `OPENCODE_VERSION` | latest | Pin OpenCode |
| `CLAUDE_VERSION` | latest | Pin Claude Code |
| `P` | empty | Subfolder of `/workspace` for `shell` / `opencode` / `claude` |

The image user always comes from whoever runs `make`. Run compose through
`make`; invoked directly it falls back to a generic `blender` user
(UID 1000).

### Blender preferences

`docker/startup_init.py` sets: online access on, MCP add-on enabled on
`localhost:10800` with autostart, Cycles on CUDA with GPU devices enabled,
render output `/workspace/renders`. It runs at build and again at every
container start (GPU devices are only visible at runtime). Prefs live in
`/opt/blender-user` inside the image; change them in the script and
`make rebuild`, not by hand.

### Lifecycle

PID 1 is init, not Blender. Closing Blender does **not** stop the
container or AI sessions; `make blender` reopens it. Only one Blender runs
at a time (the add-on owns port 10800).

## Verification

```bash
make audit
```

Expected: an NVIDIA vendor and renderer. `llvmpipe` / `softpipe` means
acceleration failed; check CDI and the display overrides (`make config`).

Ownership: `make shell`, `id` shows your user; `touch /workspace/x` is
owned by you on the host.

## Limitations

- NVIDIA only; no AMD or software rendering.
- No audio: ALSA goes to a null sink and OpenCode sounds are off in the
  container.
- Podman tested; Docker untested. Rootless Docker gives wrong file
  ownership (no keep-id).
- Image is about 2.5 GB; locales and docs are not stripped yet.
- AI clients default to latest; pin versions for reproducible images.

## License

MIT - see `LICENSE`.
