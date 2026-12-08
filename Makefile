# ---------------------------------------------------------------------------
# User settings
# ---------------------------------------------------------------------------
PROJECT_NAME     ?= blender_mcp_sandbox
BLENDER_VERSION  ?= 5.2.2
MCP_VERSION      ?= 1.0.3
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

export PROJECT_NAME BLENDER_VERSION MCP_VERSION AI_CONFIG
export INSTALL_GIT INSTALL_OPENCODE INSTALL_CLAUDE OPENCODE_VERSION CLAUDE_VERSION
export HOST_USER := $(shell id -un)
export HOST_UID  := $(shell id -u)
export HOST_GID  := $(shell id -g)
export HOST_HOME := $(HOME)

# base + engine + display + mode
COMPOSE_FILES := -f compose/base.yml
ifeq ($(ENGINE_NAME),podman)
COMPOSE_FILES += -f compose/podman.yml
endif
ifneq ($(WAYLAND_DISPLAY),)
COMPOSE_FILES += -f compose/wayland.yml
endif
ifneq ($(DISPLAY),)
COMPOSE_FILES += -f compose/x11.yml
endif
ifeq ($(AI_CONFIG),host)
COMPOSE_FILES += -f compose/hostconfig.yml
export CLAUDE_CONFIG_SRC   := $(HOME)/.claude
export OPENCODE_CONFIG_SRC := $(HOME)/.config/opencode
export OPENCODE_DATA_SRC   := $(HOME)/.local/share/opencode
endif

COMPOSE_CMD := COMPOSE_PROJECT_NAME=$(PROJECT_NAME) $(COMPOSE_ENGINE) $(COMPOSE_FILES)

define require_running
	@$(CONTAINER_ENGINE) container inspect -f '{{.State.Running}}' $(CONTAINER) 2>/dev/null | grep -q true \
		|| { echo "$(CONTAINER) is not running: run 'make up' or 'make start'."; exit 1; }
endef

define run_interactive
	$(require_running)
	@$(CONTAINER_ENGINE) exec -it -e TERM -w $(WORKDIR) $(CONTAINER) $1
endef

# Pre-create host dirs (else owned by root); seed ~/.claude/.claude.json once
define prepare_host_config
	@mkdir -p $(HOME)/.claude $(HOME)/.config/opencode $(HOME)/.local/share/opencode
	@touch $(HOME)/.gitconfig
	@[ -f $(HOME)/.claude/.claude.json ] || cp $(HOME)/.claude.json $(HOME)/.claude/.claude.json 2>/dev/null || true
endef

.DEFAULT_GOAL := help
.PHONY: build up start stop down rebuild ps logs config blender shell rootshell opencode claude audit purge help

#@ Lifecycle

## Build the image
build:
ifeq ($(AI_CONFIG),host)
	$(prepare_host_config)
endif
	$(COMPOSE_CMD) build

## Create and start the container, then audit the GPU
up:
ifeq ($(AI_CONFIG),host)
	$(prepare_host_config)
endif
	@current=$$($(CONTAINER_ENGINE) container inspect -f '{{ index .Config.Labels "sandbox.ai-config" }}' $(CONTAINER) 2>/dev/null); \
	if [ -n "$$current" ] && [ "$$current" != "$(AI_CONFIG)" ]; then \
		echo "$(CONTAINER) was created with AI_CONFIG=$$current: run 'make down' first."; exit 1; \
	fi
	@if [ -n "$$DISPLAY" ] && command -v xhost >/dev/null; then xhost +$(XHOST_USER) >/dev/null; fi
	$(COMPOSE_CMD) up -d
	@$(MAKE) --no-print-directory audit

## Start the existing container
start:
	$(CONTAINER_ENGINE) start $(CONTAINER)

## Stop the container (kept)
stop:
	$(CONTAINER_ENGINE) stop $(CONTAINER)

## Remove the container (volumes and host configs are kept)
down:
	$(COMPOSE_CMD) down
	@if [ -n "$$DISPLAY" ] && command -v xhost >/dev/null; then xhost -$(XHOST_USER) >/dev/null; fi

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
	@echo "compose       $(COMPOSE_FILES)"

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

## GPU audit (vendor/renderer as seen by Blender)
audit:
	@$(CONTAINER_ENGINE) exec $(CONTAINER) blender --background --python-expr \
		"import gpu; gpu.init(); print('[GPU audit]', gpu.platform.vendor_get(), '|', gpu.platform.renderer_get())" \
		| grep '^\[GPU audit\]'

## Delete this project's container, image and named volumes (asks first)
purge:
	@printf 'Delete container, image %s and the named volumes (isolated logins)? [y/N] ' "$(IMAGE)"; \
		read ans; [ "$$ans" = y ] || [ "$$ans" = Y ] || { echo "Aborted."; exit 1; }
	$(COMPOSE_CMD) down -v
	-$(CONTAINER_ENGINE) rmi -f $(IMAGE)

## Show this help
help:
	@echo "Usage: make <target> [VAR=value]   (settings: make config)"
	@awk '/^#@/ { printf "\n\033[1;33m%s\033[0m\n", substr($$0, 4) } \
		/^## / { msg = substr($$0, 4) } \
		/^[a-z-]+:/ && msg { sub(":.*", "", $$1); printf "  \033[36m%-10s\033[0m %s\n", $$1, msg; msg = "" }' $(MAKEFILE_LIST)
