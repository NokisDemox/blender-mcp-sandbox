# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- GPU-accelerated, rootless container sandbox for Blender `5.2.2`
  (NVIDIA CDI) with the Blender MCP add-on `1.0.3` on `localhost:10800`
  inside the container. The port is not published: all MCP clients run in
  the container.
- Wayland and X11 support via automatic compose overrides
  (`compose/wayland.yml` when `WAYLAND_DISPLAY` is set, `compose/x11.yml`
  when `DISPLAY` is set). Only the Wayland socket is mounted, not the
  whole `$XDG_RUNTIME_DIR`. `make up` grants X11 access to the current
  user only (`xhost +SI:localuser:<user>`); `make down` revokes it.
  Tested on KDE Plasma 6.
- `docker/startup_init.py`: idempotent Blender prefs bootstrap (online
  access, MCP add-on with autostart, Cycles CUDA, render output in
  `/workspace/renders`), applied at build and at every container start.
  Prefs and the MCP extension live in `/opt/blender-user`
  (`BLENDER_USER_RESOURCES`), owned by the container user.
- Blender runs in the background under `init: true` (not PID 1); closing
  it keeps the container and `make blender` relaunches it.
- Multi-stage image build: Blender download, MCP bridge and add-on stages
  are cached independently of the user and `INSTALL_*` settings; build
  tools stay out of the final image.
- MCP bridge (`blender-mcp`) built from the pinned `MCP_VERSION` tag
  (pip + venv) at `/usr/local/bin/blender-mcp`.
- OpenCode and Claude Code in the image, each optional
  (`INSTALL_OPENCODE` / `INSTALL_CLAUDE`) and pinnable
  (`OPENCODE_VERSION` / `CLAUDE_VERSION`), wired to Blender via
  `workspace/opencode.json` and `workspace/.mcp.json`.
- git in the image (`INSTALL_GIT`, default on) for local commits;
  push/pull stay on the host.
- `AI_CONFIG=host` (default): shares host `~/.claude`,
  `~/.config/opencode`, `~/.local/share/opencode` (rw) and `~/.gitconfig`
  (ro). `AI_CONFIG=isolated`: named volumes instead.
- Non-root container user matching the host user (name, UID, GID, home;
  Podman `keep-id`), no sudo; `make rootshell` for host-side root access.
- Status banner and `(sandbox)` prompt in interactive container shells
  (Blender version, MCP state, AI config mode, installed tools).
- `Makefile` targets: `build`, `up`, `start`, `stop`, `down`, `rebuild`,
  `ps`, `logs`, `config`, `blender`, `shell`, `rootshell`, `opencode`,
  `claude`, `audit`, `purge`, `help`; `P=` opens shells/clients in a
  `/workspace` subfolder. `purge` asks first and removes only this
  project's container, image and volumes. Podman-first with Docker
  fallback (Docker untested).
- ALSA default output goes to a null sink and OpenCode attention sounds
  are off in the container (no audio device), so no ALSA errors in the TUI.

[unreleased]: https://github.com/NokisDemox/blender-mcp-sandbox/compare/main...dev
