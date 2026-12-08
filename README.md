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
- By default the AI clients **get a copy of your host config** (see
  [Host config mode](#host-config-mode-default)). The repo is meant as a
  sandbox for multi-agent, multi-provider Blender development setups.

## Host config mode (default)

With the default `AI_CONFIG=host`, `make up`, `make start` and
`make sync` **copy** your host `~/.claude` and `~/.config/opencode` into
the container's own volumes. The copy goes one way only: the container
never gets write access to your host config. Your agents, skills,
commands, plugins, providers, `CLAUDE.md`, settings and subscriptions
are the same as on the host, with no login step.

- **Logins are shared, not copied.** Your Claude Code login file
  (`~/.claude/.credentials.json`) is the one host file mounted
  read-write, so a token refresh on either side reaches the other and
  neither gets logged out. It holds tokens only, nothing that runs. It's
  mounted only if it exists when the container is created: if you first
  log in to Claude Code on the host later, run `make down && make up`.
  The account fields of `~/.claude.json` are copied in (the container
  keeps its own projects and trust decisions). OpenCode credentials are
  copied in with `opencode auth export` / `opencode auth import`
  (already-present ones are skipped); OpenCode's Claude integration uses
  the shared Claude Code login.
- **Host edits** reach the container at the next `make start`, or right
  away with `make sync`. Host files overwrite the container copies.
  Files you delete on the host stay in the container until you reset
  the volumes (see [Config modes](#config-modes)).
- **Container edits** (new agents, "always allow" rules, installed
  plugins) stay in the container. To keep one, copy it to the host
  yourself, e.g. from `./workspace`.
- **Sessions** started in the container stay in the container.

Not copied: the rest of `~/.claude.json`, OpenCode's `service.json` and
`~/.local/share/opencode` (except the logins, which are imported),
sessions and history, caches, and `node_modules` (OpenCode reinstalls
plugin dependencies). Symlinks in `~/.claude` and `~/.config/opencode`
are followed: what they point to is copied in, even from outside those
dirs.
`~/.gitconfig` is mounted read-only; `make up` creates an empty one if
it's missing.

`AI_CONFIG=isolated` copies and shares nothing: the clients start from
scratch and you log in inside the container (`/login` in Claude Code,
`opencode auth login`); that separate login stays in its volumes. See
[Security model](#security-model) for what each mode protects.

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
make sync              # copy host AI config edits in now (host mode)
make down              # remove the container (logins and sessions are kept)
make help              # all targets
```

## Architecture

```mermaid
flowchart LR
    subgraph host["Host: NVIDIA GPU, Podman, Wayland / X11"]
        gpu["GPU (CDI)"]
        display["Wayland socket<br/>/tmp/.X11-unix (ro)"]
        ws["./workspace"]
        cfg["Host AI config<br/>~/.claude, ~/.config/opencode"]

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
    cfg -->|"copied at start (host mode)"| clients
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
keyring, etc.). When `DISPLAY` is set, `make up` / `make start` grant X
access to your user only (`xhost +SI:localuser:<you>`) and `make stop` /
`make down` revoke it.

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

`$HOME` in the container is the same path as on the host. Every AI
directory is a named volume; no host AI directory is ever mounted. Each
mode has its own set of volumes, so the host-mode copy never ends up in
`isolated`:

| Path in the container | `host` (default) | `isolated` |
|---|---|---|
| `~/.claude` | volume `host-claude-config`, filled from the host | volume `claude-config` |
| `~/.config/opencode` | volume `host-opencode-config`, filled from the host | volume `opencode-config` |
| `~/.local/share/opencode` (sessions, logins) | volume `host-opencode-data`, logins imported from the host | volume `opencode-data` |
| `~/.local/state/opencode` | volume `opencode-state` | same |
| `~/.cache` | volume `ai-cache` | same |
| `~/.claude/.credentials.json` | host file, rw (if it exists at `make up`) | inside `claude-config` |
| `~/.gitconfig` | host file, ro | not mounted |

Switching modes needs a fresh container (`make up` refuses otherwise):

```bash
make down && make up AI_CONFIG=isolated
make down && make up      # back to host; both volume sets are kept
```

Volumes survive `down` and `rebuild`. To reset the host-mode copy
(for example after deleting files on the host), run `make down`,
remove the `<project>_host-*` volumes with `podman volume rm`, then
`make up`. This also deletes the container logins and sessions. `make
purge` (asks first) deletes this project's container, image and the
volumes of both modes, nothing else.

> [!NOTE]
> Containers created before the copy-based host mode mount your host
> config dirs directly. `make sync` refuses to run on them: run
> `make down && make up` once.

## Security model

The container is the boundary. Agents inside it can do anything your
user can do *inside the container*; the question is what reaches the
host.

**Cannot reach the host (any mode):**

- **Your host AI config.** No host AI directory is mounted, so hooks,
  plugins, MCP server entries, `CLAUDE.md`, agents or skills written in
  the container never run on the host or steer host agents. `make sync`
  only copies host to container, and the tar runs separately on each
  side. The one shared file, the Claude Code login, holds tokens only:
  Claude Code reads it as data and refuses symlinks there.
- **The rest of your home**, SSH keys and git credentials. `~/.gitconfig`
  is read-only. There is no sudo, and no ports are published.
- **Blender MCP** (which runs any Python it receives) listens on the
  container's `localhost` only.

**Accepted risks (by design):**

| Risk | Why it exists | Mitigation |
|---|---|---|
| Login tokens can be read and used by anything in the container | Agents need a token to use your subscription; host mode shares the host one | Revoking it logs out the host too. Use `AI_CONFIG=isolated` (separate login, revocable on its own) for untrusted input |
| The container can rewrite the shared Claude Code login file (host mode) | Needed so refreshes reach both sides | Worst case is data, not code: the host gets logged out, or (if overwritten on purpose) signed in to another account. Isolated mode shares nothing |
| Copied config is readable in the container | That's the feature: same agents and settings | Sessions and history are excluded; keep secrets out of config files (use env vars or logins) |
| `./workspace` is read-write from both sides | It's the shared project folder | Treat it like a cloned repo from someone else: review before running things from it on the host (see below) |
| Open outbound network | Agents need providers, docs and package registries | Use `AI_CONFIG=isolated` for untrusted input or unattended runs |
| X11 socket on X11 / XWayland sessions | Fallback display for Blender | Access is granted to your user only, while the container runs |

**`./workspace` is the one shared, writable path.** Anything there that
a host program executes or loads as config can carry code out of the
container:

- `.git/hooks` and `core.fsmonitor` / other command settings in
  `.git/config` of repos in `workspace/` run on host `git` commands. For a
  repo agents could have touched, check them, or run host git with
  `git -c core.hooksPath=/dev/null -c core.fsmonitor=false ...`.
- Project agent configs (`opencode.json`, `.mcp.json`, `.claude/`) apply
  if you start a host agent inside `workspace/`.
- Scripts, add-ons and `.blend` files with auto-run Python execute if you
  run or open them on the host.

The sandbox is built so you don't need to do any of that on the host:
run Blender, add-ons and agents in the container and use the host only
for reviewing, committing and pushing.

## Configuration

Defaults live in the `Makefile`; override them on the command line, e.g.
`make build INSTALL_CLAUDE=0`.

| Variable | Default | Meaning |
|---|---|---|
| `PROJECT_NAME` | `blender_mcp_sandbox` | Compose project, container and image name |
| `BLENDER_VERSION` | `5.2.2` | Blender version |
| `MCP_VERSION` | `1.0.3` | MCP add-on + bridge version |
| `BLENDER_SHA256` | pinned | sha256 of the Blender tarball; bump with `BLENDER_VERSION` |
| `MCP_SHA256` | pinned | sha256 of the MCP add-on zip; bump with `MCP_VERSION` |
| `AI_CONFIG` | `host` | `host` (copy host AI config in) or `isolated` (nothing from the host) |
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

Prints the vendor and renderer Blender sees and exits non-zero unless it
is NVIDIA (`make up` runs it too). `llvmpipe` / `softpipe` means
acceleration failed; check CDI and the display overrides (`make config`).

Ownership: `make shell`, `id` shows your user; `touch /workspace/x` is
owned by you on the host.

### Version bumps

Downloads are checksum-verified, so a version bump needs the matching
hash or the build stops:

- Blender: the `linux-x64.tar.xz` line of
  `https://download.blender.org/release/Blender<major.minor>/blender-<version>.sha256`.
- MCP add-on: `sha256sum` of the `mcp-<version>.zip` release asset.

Update the defaults in the `Makefile`, `compose/base.yml` and
`docker/Dockerfile`, or pass them once:
`make build BLENDER_VERSION=… BLENDER_SHA256=…`.

## Limitations

- NVIDIA only; no AMD or software rendering.
- No audio: ALSA goes to a null sink and OpenCode sounds are off in the
  container.
- Podman tested; Docker untested. Rootless Docker gives wrong file
  ownership (no keep-id).
- Image is about 2.5 GB; locales and docs are not stripped yet.
- AI clients default to latest; pin versions for reproducible images.
- Host mode shares the Claude Code login file through a mount. If the
  host and container logins stop matching (for example after `/logout`
  and a new login on the host, or a Claude Code update that replaces the
  file instead of rewriting it), run `make down && make up`. Log out on
  the host, not in the container: the mounted file can't be deleted there.

## License

MIT - see `LICENSE`.
