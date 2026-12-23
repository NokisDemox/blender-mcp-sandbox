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

export PROJECT_NAME BLENDER_VERSION MCP_VERSION BLENDER_SHA256 MCP_SHA256 AI_CONFIG
export INSTALL_GIT INSTALL_OPENCODE INSTALL_CLAUDE OPENCODE_VERSION CLAUDE_VERSION
export HOST_USER := $(shell id -un)
export HOST_UID  := $(shell id -u)
export HOST_GID  := $(shell id -g)
export HOST_HOME := $(HOME)

# base + engine + display + mode
# Absolute paths: podman-compose 1.3.0 changes directory before opening the files.
# Quoted, as the checkout path may have spaces. Assumes make runs from the repo root.
COMPOSE_DIR   := $(CURDIR)/compose
COMPOSE_FILES := -f "$(COMPOSE_DIR)/base.yml"
ifeq ($(ENGINE_NAME),podman)
COMPOSE_FILES += -f "$(COMPOSE_DIR)/podman.yml"
endif
ifneq ($(WAYLAND_DISPLAY),)
COMPOSE_FILES += -f "$(COMPOSE_DIR)/wayland.yml"
endif
ifneq ($(DISPLAY),)
COMPOSE_FILES += -f "$(COMPOSE_DIR)/x11.yml"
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

COMPOSE_CMD := COMPOSE_PROJECT_NAME=$(PROJECT_NAME) $(COMPOSE_ENGINE) $(COMPOSE_FILES)

define require_running
	@$(CONTAINER_ENGINE) container inspect -f '{{.State.Running}}' $(CONTAINER) 2>/dev/null | grep -q true \
		|| { echo "$(CONTAINER) is not running: run 'make up' or 'make start'."; exit 1; }
endef

define run_interactive
	$(require_running)
	@$(CONTAINER_ENGINE) exec -it -e TERM -w $(WORKDIR) $(CONTAINER) $1
endef

# $1: + or -
define xhost_user
	@if [ -n "$$DISPLAY" ] && command -v xhost >/dev/null; then xhost $1$(XHOST_USER) >/dev/null; fi
endef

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

## Create and start the container, then audit the GPU
up:
ifeq ($(AI_CONFIG),host)
	@touch $(HOME)/.gitconfig
endif
	@current=$$($(CONTAINER_ENGINE) container inspect -f '{{ index .Config.Labels "sandbox.ai-config" }}' $(CONTAINER) 2>/dev/null); \
	if [ -n "$$current" ] && [ "$$current" != "$(AI_CONFIG)" ]; then \
		echo "$(CONTAINER) was created with AI_CONFIG=$$current: run 'make down' first."; exit 1; \
	fi
	$(call xhost_user,+)
	$(COMPOSE_CMD) up -d
	@$(MAKE) --no-print-directory sync
	@$(MAKE) --no-print-directory audit

## Start the existing container
start:
	$(call xhost_user,+)
	$(CONTAINER_ENGINE) start $(CONTAINER)
	@$(MAKE) --no-print-directory sync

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
	$(CONTAINER_ENGINE) stop $(CONTAINER)
	$(call xhost_user,-)

## Remove the container (volumes with logins and sessions are kept)
down:
	$(COMPOSE_CMD) down
	$(call xhost_user,-)

## Rebuild the image without cache and recreate the container
rebuild: down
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
	@echo "blender       $(BLENDER_VERSION), MCP $(MCP_VERSION)"
	@echo "install       git=$(INSTALL_GIT) opencode=$(INSTALL_OPENCODE)$(if $(OPENCODE_VERSION),@$(OPENCODE_VERSION)) claude=$(INSTALL_CLAUDE)$(if $(CLAUDE_VERSION),@$(CLAUDE_VERSION))"
	@echo "display       wayland=$(or $(WAYLAND_DISPLAY),-) x11=$(or $(DISPLAY),-)"
	@echo 'compose       $(COMPOSE_FILES)'

#@ Work inside the container

## Relaunch the Blender GUI (log: /tmp/blender-gui.log)
blender:
	$(require_running)
	@if $(CONTAINER_ENGINE) exec $(CONTAINER) sh -c 'grep -qsx blender /proc/[0-9]*/comm'; then \
		echo "Blender is already running."; \
	else \
		$(CONTAINER_ENGINE) exec -d -w /workspace $(CONTAINER) sh -c 'exec blender > /tmp/blender-gui.log 2>&1'; \
	fi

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

## GPU audit: fails unless Blender renders on NVIDIA (llvmpipe = failure)
audit:
	$(require_running)
	@out=$$($(CONTAINER_ENGINE) exec $(CONTAINER) blender --background --python-expr \
		"import gpu; gpu.init(); print('[GPU audit]', gpu.platform.vendor_get(), '|', gpu.platform.renderer_get())" \
		2>&1 | grep '^\[GPU audit\]'); \
	echo "$${out:-[GPU audit] no output from Blender}"; \
	case "$$out" in *NVIDIA*) ;; *) echo "GPU audit FAILED: not NVIDIA. Check CDI and 'make config'."; exit 1 ;; esac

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
