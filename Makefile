# ---------------------------------------------------------------------------
# User settings
# ---------------------------------------------------------------------------
PROJECT_NAME     ?= blender_mcp_sandbox
BLENDER_VERSION  ?= 5.2.2
MCP_VERSION      ?= 1.0.3
# Bump the sha256s with the versions
BLENDER_SHA256   ?= 84098912789dc450e95697c4184fb8a90acbe5111c2ba4aede3fecb57806a168
MCP_SHA256       ?= a7a9da816192502e5a0a202a396444e266b47d8fc4f74ad4698048bd43040707
AI_CONFIG        ?= host
# GPU: auto, nvidia or none. HEADLESS: auto, 1 (no window) or 0 (window).
# 'auto' keeps an existing container's mode, else looks at this host.
GPU              ?= auto
HEADLESS         ?= auto
# Seconds that 'up' and 'start' wait for the MCP server without a window
MCP_WAIT_TIMEOUT ?= 120

INSTALL_GIT      ?= 1
INSTALL_OPENCODE ?= 1
INSTALL_CLAUDE   ?= 1
OPENCODE_VERSION ?=
CLAUDE_VERSION   ?=
# Subfolder of /workspace for shell / opencode / claude (e.g. P=chair).
P                ?=

# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------
CONTAINER_ENGINE ?= $(shell command -v podman 2>/dev/null || command -v docker 2>/dev/null)
ENGINE_NAME      := $(notdir $(firstword $(CONTAINER_ENGINE)))
ifeq ($(ENGINE_NAME),podman)
COMPOSE_ENGINE   ?= $(shell command -v podman-compose 2>/dev/null || echo "$(CONTAINER_ENGINE) compose")
else
COMPOSE_ENGINE   ?= $(CONTAINER_ENGINE) compose
endif
CONTAINER        := $(PROJECT_NAME)
IMAGE            := $(PROJECT_NAME):latest
WORKDIR          := $(patsubst %/,%,/workspace/$(strip $(P)))
XHOST_USER       := SI:localuser:$(shell id -un)

ifeq ($(filter $(AI_CONFIG),host isolated),)
$(error AI_CONFIG must be 'host' or 'isolated' (got '$(AI_CONFIG)'))
endif
# One word, and one of those listed
ifneq ($(words $(GPU))$(filter-out auto nvidia none,$(GPU)),1)
$(error GPU must be 'auto', 'nvidia' or 'none' (got '$(GPU)'))
endif
ifneq ($(words $(HEADLESS))$(filter-out auto 1 0,$(HEADLESS)),1)
$(error HEADLESS must be 'auto', '1' or '0' (got '$(HEADLESS)'))
endif
# One word of digits: strip them all and nothing may be left
timeout_rest := $(MCP_WAIT_TIMEOUT)
$(foreach d,0 1 2 3 4 5 6 7 8 9,$(eval timeout_rest := $$(subst $d,,$$(timeout_rest))))
ifneq ($(words $(MCP_WAIT_TIMEOUT))$(strip $(timeout_rest)),1)
$(error MCP_WAIT_TIMEOUT must be a whole number of seconds (got '$(MCP_WAIT_TIMEOUT)'))
endif

export PROJECT_NAME BLENDER_VERSION MCP_VERSION BLENDER_SHA256 MCP_SHA256 AI_CONFIG
export INSTALL_GIT INSTALL_OPENCODE INSTALL_CLAUDE OPENCODE_VERSION CLAUDE_VERSION
export HOST_USER := $(shell id -un)
export HOST_UID  := $(shell id -u)
export HOST_GID  := $(shell id -g)
export HOST_HOME := $(HOME)

# Modes. The resolved values have their own names and are not exported, so a
# sub-make resolves them again instead of taking them as explicit.
# These are evaluated on first use only, so 'help' never asks the engine.
CONTAINER_INFO = $(eval CONTAINER_INFO := $$(shell $$(CONTAINER_ENGINE) container inspect -f \
	'found gpu={{ index .Config.Labels "sandbox.gpu" }} headless={{ index .Config.Labels "sandbox.headless" }}' \
	$$(CONTAINER) 2>/dev/null))$(CONTAINER_INFO)
container_label    = $(patsubst $1=%,%,$(filter $1=%,$(CONTAINER_INFO)))
CONTAINER_EXISTS   = $(filter found,$(CONTAINER_INFO))
# A container without labels predates them: NVIDIA with a window
CONTAINER_GPU      = $(if $(CONTAINER_EXISTS),$(or $(call container_label,gpu),nvidia))
CONTAINER_HEADLESS = $(if $(CONTAINER_EXISTS),$(or $(call container_label,headless),0))

HOST_GPU      = $(eval HOST_GPU := $$(if $$(shell nvidia-smi -L >/dev/null 2>&1 && echo ok),nvidia,none))$(HOST_GPU)
HOST_HEADLESS = $(if $(SSH_CONNECTION),1,$(if $(strip $(WAYLAND_DISPLAY)$(DISPLAY)),0,1))

# Explicit value, then the existing container, then the host
GPU_EXPLICIT      := $(filter-out auto,$(strip $(GPU)))
HEADLESS_EXPLICIT := $(filter-out auto,$(strip $(HEADLESS)))
GPU_MODE      = $(or $(GPU_EXPLICIT),$(CONTAINER_GPU),$(HOST_GPU))
HEADLESS_MODE = $(or $(HEADLESS_EXPLICIT),$(CONTAINER_HEADLESS),$(HOST_HEADLESS))

# A forwarded X display (e.g. localhost:10.0) cannot serve the container
USABLE_DISPLAY := $(strip $(WAYLAND_DISPLAY)$(filter :%,$(DISPLAY)))

# base + engine + GPU + display + mode
# Absolute paths: podman-compose 1.3.0 changes directory before opening the files.
# Quoted, as the checkout path may have spaces. Assumes make runs from the repo root.
COMPOSE_DIR   := $(CURDIR)/compose
COMPOSE_FILES = -f "$(COMPOSE_DIR)/base.yml"
ifeq ($(ENGINE_NAME),podman)
COMPOSE_FILES += -f "$(COMPOSE_DIR)/podman.yml"
endif
COMPOSE_FILES += $(if $(filter nvidia,$(GPU_MODE)),-f "$(COMPOSE_DIR)/nvidia.yml")
ifneq ($(WAYLAND_DISPLAY),)
COMPOSE_FILES += $(if $(filter 0,$(HEADLESS_MODE)),-f "$(COMPOSE_DIR)/wayland.yml")
endif
ifneq ($(DISPLAY),)
COMPOSE_FILES += $(if $(filter 0,$(HEADLESS_MODE)),-f "$(COMPOSE_DIR)/x11.yml")
endif
ifeq ($(AI_CONFIG),host)
COMPOSE_FILES += -f "$(COMPOSE_DIR)/hostconfig.yml"
# Separate volumes per mode
export CLAUDE_CONFIG_SRC   := host-claude-config
export OPENCODE_CONFIG_SRC := host-opencode-config
export OPENCODE_DATA_SRC   := host-opencode-data
# Shared Claude login (only if it exists)
ifneq ($(wildcard $(HOME)/.claude/.credentials.json),)
COMPOSE_FILES += -f "$(COMPOSE_DIR)/hostlogin.yml"
endif
endif

# Not copied by sync (relative paths)
CLAUDE_SYNC_EXCLUDES   := .credentials.json .claude.json projects sessions history.jsonl \
	backups cache downloads state statsig todos shell-snapshots debug file-history session-env ide telemetry
OPENCODE_SYNC_EXCLUDES := node_modules service.json

COMPOSE_CMD = COMPOSE_PROJECT_NAME=$(PROJECT_NAME) SANDBOX_GPU=$(GPU_MODE) SANDBOX_HEADLESS=$(HEADLESS_MODE) \
	$(COMPOSE_ENGINE) $(COMPOSE_FILES)

# Shell command: succeeds if the container is running
running = $(CONTAINER_ENGINE) container inspect -f '{{.State.Running}}' $(CONTAINER) 2>/dev/null | grep -q true

define require_running
	@$(running) || { echo "$(CONTAINER) is not running: run 'make up' or 'make start'."; exit 1; }
endef

define run_interactive
	$(require_running)
	@$(CONTAINER_ENGINE) exec -it -e TERM -w $(WORKDIR) $(CONTAINER) $1
endef

# X access for the container's user, for containers with a window.
# A failed grant is only fatal if the container still has to be started.
xhost_grant = @if [ -n "$$DISPLAY" ] && command -v xhost >/dev/null; then \
	xhost +$(XHOST_USER) >/dev/null || $(running); fi
revoke_cmd = if [ -n "$$DISPLAY" ] && command -v xhost >/dev/null; then \
	xhost -$(XHOST_USER) >/dev/null || echo "Note: could not revoke the X access; ignored."; fi
xhost_revoke = @$(revoke_cmd)

# The engine can stop a container and still report an error (failed cleanup),
# so the state decides. X access is revoked either way.
stop_container = @status=0; $(CONTAINER_ENGINE) stop $(CONTAINER) || status=$$?; \
	$(if $(filter 0,$(CONTAINER_HEADLESS)),$(revoke_cmd);) \
	[ "$$status" -eq 0 ] || \
	case "$$($(CONTAINER_ENGINE) container inspect -f '{{.State.Status}}' $(CONTAINER) 2>/dev/null)" in \
		exited|stopped) echo "Note: the container did stop; the engine's error above is only a warning." ;; \
		*) exit "$$status" ;; \
	esac

# An explicit mode ($2) cannot change the existing container's ($3); $1: name
refuse_change = @[ -z "$2" ] || [ "$2" = "$3" ] \
	|| { echo "$(CONTAINER) was created with $1=$3: run 'make down' first."; exit 1; }

# A stopped window container keeps the display settings it was created with.
# They are read from its environment; compose passes each one only if it is
# set, so unset and empty are the same.
check_display = @[ "$(CONTAINER_HEADLESS)" != 0 ] || $(running) || { \
	env=$$($(CONTAINER_ENGINE) container inspect -f '{{range .Config.Env}}{{println .}}{{end}}' $(CONTAINER)) || exit 1; \
	differs=; \
	for name in DISPLAY WAYLAND_DISPLAY; do \
		was=$$(printf '%s\n' "$$env" | sed -n "s/^$$name=//p"); \
		now=$$(printenv "$$name"); \
		[ "$$was" = "$$now" ] || { differs=1; \
			echo "$$name: $(CONTAINER) was created with '$${was:-unset}', this session has '$${now:-unset}'."; }; \
	done; \
	[ -z "$$differs" ] || { \
		echo "Run 'make down && make up' to recreate it for this session."; \
		exit 1; }; }

# Before 'up' or 'start' on an existing container
define check_existing
	$(call refuse_change,GPU,$(GPU_EXPLICIT),$(CONTAINER_GPU))
	$(call refuse_change,HEADLESS,$(HEADLESS_EXPLICIT),$(CONTAINER_HEADLESS))
	@[ "$(CONTAINER_HEADLESS)" != 0 ] || [ -n "$(USABLE_DISPLAY)" ] || $(running) || { \
		echo "$(CONTAINER) was created with a window, and there is no usable display here."; \
		echo "Run 'make $@' from the desktop, or 'make down && make up' to recreate it without a window."; \
		exit 1; }
	$(check_display)
endef

require_window_display = @[ "$(HEADLESS_EXPLICIT)" != 0 ] || [ -n "$(USABLE_DISPLAY)" ] || { \
	echo "HEADLESS=0 needs a local display (WAYLAND_DISPLAY, or DISPLAY starting with ':')."; \
	echo "Run from the desktop, or leave HEADLESS unset."; exit 1; }

# 'up' starts an existing container as it is: compose could recreate it
image_notice = @used=$$($(CONTAINER_ENGINE) container inspect -f '{{.Image}}' $(CONTAINER)); \
	new=$$($(CONTAINER_ENGINE) image inspect -f '{{.Id}}' $(IMAGE) 2>/dev/null); \
	[ -z "$$new" ] || [ "$$used" = "$$new" ] \
	|| echo "Note: $(CONTAINER) still uses an older image: run 'make down && make up' to use the new one."

define up_existing
	$(check_existing)
	$(if $(filter 0,$(CONTAINER_HEADLESS)),$(xhost_grant))
	$(image_notice)
	$(CONTAINER_ENGINE) start $(CONTAINER)
endef

define up_new
	$(require_window_display)
	$(if $(filter 0,$(HEADLESS_MODE)),$(xhost_grant))
	$(COMPOSE_CMD) up -d
endef

# Shell command: succeeds if the MCP port answers inside the container
mcp_answers = $(CONTAINER_ENGINE) exec $(CONTAINER) timeout 2 bash -c \
	'exec 3<>"/dev/tcp/localhost/$${BLENDER_MCP_PORT:-10800}"' 2>/dev/null

wait_for_mcp = @echo "--> Waiting for the Blender MCP server (up to $(MCP_WAIT_TIMEOUT) s)..."; \
	end=$$(expr $$(date +%s) + $(MCP_WAIT_TIMEOUT)); \
	until $(mcp_answers); do \
		$(running) || { \
			echo "The MCP server did not answer: see 'make logs'. The container is no longer running."; \
			exit 1; }; \
		[ "$$(date +%s)" -lt "$$end" ] || { \
			echo "The MCP server did not answer: see 'make logs', or try 'make blender'. The container is still running."; \
			exit 1; }; \
		sleep 1; \
	done

# Zombies do not count: a closed window stays as one under PID 1's sleep
relaunch_gui = @if $(CONTAINER_ENGINE) exec $(CONTAINER) sh -c 'grep -qs "^[0-9]* (blender) [^ZX]" /proc/[0-9]*/stat'; then \
		echo "Blender is already running."; \
	else \
		$(CONTAINER_ENGINE) exec -d -w /workspace $(CONTAINER) sh -c 'exec blender > /tmp/blender-gui.log 2>&1'; \
	fi

# Never a second server: not while the entrypoint is about to launch one, nor
# with one already there (a zombie has an empty command line)
relaunch_server = @if $(CONTAINER_ENGINE) exec $(CONTAINER) sh -c 'grep -qsx entrypoint.sh /proc/[0-9]*/comm'; then \
		echo "The container is still starting and launches the MCP server itself."; \
	elif $(CONTAINER_ENGINE) exec $(CONTAINER) sh -c 'grep -qszx "blender_mc[p]" /proc/[0-9]*/cmdline' \
		|| $(mcp_answers); then \
		echo "The Blender MCP server is already running."; \
	else \
		$(CONTAINER_ENGINE) exec -d -w /workspace $(CONTAINER) sh -c \
			'exec blender --online-mode --command blender_mcp --host localhost --port "$${BLENDER_MCP_PORT:-10800}" > /tmp/blender-mcp.log 2>&1'; \
	fi

audit_skipped = @echo "GPU audit skipped: $(CONTAINER) was created with GPU=none."

# Without a window there may be no NVIDIA renderer: ask Cycles
audit_cycles = @out=$$($(CONTAINER_ENGINE) exec $(CONTAINER) blender --background --python-exit-code 1 \
		--python /opt/cycles_gpu_check.py 2>&1); status=$$?; \
	line=$$(printf '%s\n' "$$out" | grep '^\[GPU Audit\]'); \
	echo "$${line:-[GPU Audit] no output from Blender}"; \
	[ "$$status" -eq 0 ] && [ -n "$$line" ] \
	|| { echo "GPU audit FAILED: no usable Cycles GPU device. Check CDI and 'make config'."; exit 1; }

audit_renderer = @out=$$($(CONTAINER_ENGINE) exec $(CONTAINER) blender --background --python-expr \
		"import gpu; gpu.init(); print('[GPU audit]', gpu.platform.vendor_get(), '|', gpu.platform.renderer_get())" \
		2>&1 | grep '^\[GPU audit\]'); \
	echo "$${out:-[GPU audit] no output from Blender}"; \
	case "$$out" in *NVIDIA*) ;; *) echo "GPU audit FAILED: not NVIDIA. Check CDI and 'make config'."; exit 1 ;; esac

# Host dir $1 -> container dir $2, excluding $3 (one-way)
copy_into_container = { [ ! -d "$1" ] || tar -C "$1" -h --anchored $(addprefix --exclude=./,$3) -cf - . \
	| $(CONTAINER_ENGINE) exec -i $(CONTAINER) tar -C "$2" -xf -; }

# Claude account fields + OpenCode credentials
copy_logins_into_container = { \
	{ [ ! -f "$(HOME)/.claude.json" ] || $(CONTAINER_ENGINE) exec -i $(CONTAINER) \
		python3 -I /opt/merge_claude_login.py "$(HOST_HOME)/.claude/.claude.json" < "$(HOME)/.claude.json"; } \
	&& { ! command -v opencode >/dev/null || ! $(CONTAINER_ENGINE) exec $(CONTAINER) sh -c 'command -v opencode' >/dev/null \
		|| opencode auth export | $(CONTAINER_ENGINE) exec -i $(CONTAINER) opencode auth import --standalone >/dev/null; }; }

.DEFAULT_GOAL := help
.PHONY: build up start stop down rebuild ps logs config sync blender shell rootshell opencode claude audit purge help

#@ Lifecycle

## Build the image
build:
	$(COMPOSE_CMD) build

## Create or start the container, then audit the GPU
up:
ifeq ($(AI_CONFIG),host)
	@touch $(HOME)/.gitconfig
endif
	@current=$$($(CONTAINER_ENGINE) container inspect -f '{{ index .Config.Labels "sandbox.ai-config" }}' $(CONTAINER) 2>/dev/null); \
	if [ -n "$$current" ] && [ "$$current" != "$(AI_CONFIG)" ]; then \
		echo "$(CONTAINER) was created with AI_CONFIG=$$current: run 'make down' first."; exit 1; \
	fi
	$(if $(CONTAINER_EXISTS),$(up_existing),$(up_new))
	@$(MAKE) --no-print-directory sync
	$(if $(filter 1,$(HEADLESS_MODE)),$(wait_for_mcp))
	@$(MAKE) --no-print-directory audit

## Start the existing container
start:
	@[ -n "$(CONTAINER_EXISTS)" ] || { echo "$(CONTAINER) does not exist: run 'make up'."; exit 1; }
	$(check_existing)
	$(if $(filter 0,$(CONTAINER_HEADLESS)),$(xhost_grant))
	$(CONTAINER_ENGINE) start $(CONTAINER)
	@$(MAKE) --no-print-directory sync
	$(if $(filter 1,$(CONTAINER_HEADLESS)),$(wait_for_mcp))

## Copy host AI config into the container again (host mode, one-way)
sync:
	$(require_running)
	@mode=$$($(CONTAINER_ENGINE) container inspect -f '{{ index .Config.Labels "sandbox.ai-config" }}' $(CONTAINER)); \
	[ "$$mode" = host ] || { echo "--> AI_CONFIG=$$mode: no host config to copy."; exit 0; }; \
	claude_mount=$$($(CONTAINER_ENGINE) container inspect -f '{{ range .Mounts }}{{ if eq .Destination "$(HOST_HOME)/.claude" }}{{ .Type }}{{ end }}{{ end }}' $(CONTAINER)); \
	[ "$$claude_mount" = volume ] || { echo "$(CONTAINER) mounts host config dirs (older layout): run 'make down && make up'."; exit 1; }; \
	echo "--> Copying host AI config into the container (one-way; Claude login shared, sessions separate)"; \
	$(call copy_into_container,$(HOME)/.claude,$(HOST_HOME)/.claude,$(CLAUDE_SYNC_EXCLUDES)) \
	&& $(call copy_into_container,$(HOME)/.config/opencode,$(HOST_HOME)/.config/opencode,$(OPENCODE_SYNC_EXCLUDES)) \
	&& $(copy_logins_into_container)

## Stop the container (kept)
stop:
	@echo '$(CONTAINER_ENGINE) stop $(CONTAINER)'
	$(stop_container)

## Remove the container (volumes with logins and sessions are kept)
# Revoke unless it is known to have no window: a failed 'up' may leave a grant
down:
	$(COMPOSE_CMD) down
	$(if $(filter 1,$(CONTAINER_HEADLESS)),,$(xhost_revoke))

## Rebuild the image without cache and recreate the container
rebuild:
	$(require_window_display)
	@$(MAKE) --no-print-directory down
	$(COMPOSE_CMD) build --no-cache
	@$(MAKE) --no-print-directory up

## Show the container status
ps:
	$(CONTAINER_ENGINE) ps -a --filter "name=$(CONTAINER)"

## Follow the container log
logs:
	$(CONTAINER_ENGINE) logs -f $(CONTAINER)

## Print the settings in use
config:
	@echo "engine        $(ENGINE_NAME) ($(COMPOSE_ENGINE))"
	@echo "container     $(CONTAINER) (image $(IMAGE))"
	@echo "user          $(HOST_USER) $(HOST_UID):$(HOST_GID) $(HOST_HOME)"
	@echo "AI_CONFIG     $(AI_CONFIG)"
	@echo "GPU           $(GPU_MODE)"
	@echo "HEADLESS      $(HEADLESS_MODE)"
	@echo "blender       $(BLENDER_VERSION), MCP $(MCP_VERSION)"
	@echo "install       git=$(INSTALL_GIT) opencode=$(INSTALL_OPENCODE)$(if $(OPENCODE_VERSION),@$(OPENCODE_VERSION)) claude=$(INSTALL_CLAUDE)$(if $(CLAUDE_VERSION),@$(CLAUDE_VERSION))"
	@echo "display       wayland=$(or $(WAYLAND_DISPLAY),-) x11=$(or $(DISPLAY),-)"
	@echo 'compose       $(COMPOSE_FILES)'

#@ Work inside the container

## Relaunch Blender: the window, or the MCP server without one
blender:
	$(require_running)
	$(if $(filter 1,$(CONTAINER_HEADLESS)),$(relaunch_server),$(relaunch_gui))

## Bash as your user in /workspace[/P]
shell:
	$(call run_interactive,/bin/bash)

## Root shell (changes are lost on 'down')
rootshell:
	$(require_running)
	@$(CONTAINER_ENGINE) exec -it -u 0 -e TERM -w /workspace $(CONTAINER) /bin/bash

## OpenCode in /workspace[/P]
opencode:
	$(call run_interactive,opencode)

## Claude Code in /workspace[/P]
claude:
	$(call run_interactive,claude$(if $(strip $(P)), --mcp-config /workspace/.mcp.json))

#@ Maintenance

## GPU audit of the container's mode (skipped with GPU=none)
audit:
	$(require_running)
	$(if $(filter none,$(CONTAINER_GPU)),$(audit_skipped),$(if $(filter 1,$(CONTAINER_HEADLESS)),$(audit_cycles),$(audit_renderer)))

## Delete this project's container, image and named volumes (asks first)
purge:
	@printf 'Delete container, image %s and the named volumes (container logins and sessions)? [y/N] ' "$(IMAGE)"; \
		read ans; [ "$$ans" = y ] || [ "$$ans" = Y ] || { echo "Aborted."; exit 1; }
	$(COMPOSE_CMD) down -v
	@vols=$$($(CONTAINER_ENGINE) volume ls -q --filter label=com.docker.compose.project=$(PROJECT_NAME)); \
		[ -z "$$vols" ] || $(CONTAINER_ENGINE) volume rm $$vols
	-$(CONTAINER_ENGINE) rmi -f $(IMAGE)

## Show this help
help:
	@echo "Usage: make <target> [VAR=value]   (settings: make config)"
	@awk '/^#@/ { printf "\n\033[1;33m%s\033[0m\n", substr($$0, 4) } \
		/^## / { msg = substr($$0, 4) } \
		/^[a-z-]+:/ && msg { sub(":.*", "", $$1); printf "  \033[36m%-10s\033[0m %s\n", $$1, msg; msg = "" }' $(MAKEFILE_LIST)
