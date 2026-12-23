# Stages: runtime -> blender, bridge, addon -> final.
# Only `final` depends on the host user and the INSTALL_* toggles, so
# changing them never re-downloads Blender or rebuilds the bridge.

ARG BLENDER_VERSION=5.2.2
ARG MCP_VERSION=1.0.3
# Bump together with the versions (Makefile). Blender: the official
# blender-<version>.sha256 file; MCP: sha256sum of the release zip.
ARG BLENDER_SHA256=84098912789dc450e95697c4184fb8a90acbe5111c2ba4aede3fecb57806a168
ARG MCP_SHA256=a7a9da816192502e5a0a202a396444e266b47d8fc4f74ad4698048bd43040707

# --- runtime: shared base (graphics libs, Python for the bridge venv) ---
FROM ubuntu:24.04 AS runtime
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    python3 \
    libegl1 \
    libgl1 \
    libgl1-mesa-dri \
    mesa-vulkan-drivers \
    libglu1-mesa \
    libwayland-egl1 \
    libwayland-client0 \
    libwayland-cursor0 \
    libxkbcommon0 \
    libxrender1 \
    libx11-xcb1 \
    libxcb1 \
    libxfixes3 \
    libxi6 \
    libxxf86vm1 \
    libxcursor1 \
    libxinerama1 \
    libxrandr2 \
    libdecor-0-0 \
    libsm6 \
    libice6 \
    libdbus-1-3 \
    libasound2t64 \
    && rm -rf /var/lib/apt/lists/*

# No sound device: send ALSA to a null sink instead of erroring
RUN printf 'pcm.!default { type null }\n' > /etc/asound.conf

ENV PATH="/opt/blender:${PATH}"
# Outside $HOME so home mounts don't hide prefs/extensions
ENV BLENDER_USER_RESOURCES=/opt/blender-user

# --- blender: download and unpack (release folder is major.minor) ---
FROM runtime AS blender
ARG BLENDER_VERSION
ARG BLENDER_SHA256
RUN apt-get update && apt-get install -y --no-install-recommends xz-utils \
    && curl -fsSL -o /tmp/blender.tar.xz \
       "https://download.blender.org/release/Blender${BLENDER_VERSION%.*}/blender-${BLENDER_VERSION}-linux-x64.tar.xz" \
    && printf '%s  /tmp/blender.tar.xz\n' "${BLENDER_SHA256}" > /tmp/blender.sha256 \
    && sha256sum -c /tmp/blender.sha256 \
    && mkdir -p /opt/blender \
    && tar -xJf /tmp/blender.tar.xz -C /opt/blender --strip-components=1 \
    && rm /tmp/blender.tar.xz /tmp/blender.sha256

# --- bridge: blender-mcp venv from the pinned tag ---
FROM runtime AS bridge
ARG MCP_VERSION
RUN apt-get update && apt-get install -y --no-install-recommends \
        python3-venv python3-pip git \
    && python3 -m venv /opt/blender-mcp-venv \
    && /opt/blender-mcp-venv/bin/pip install --no-cache-dir \
        "blender-mcp @ git+https://projects.blender.org/lab/blender_mcp.git@v${MCP_VERSION}#subdirectory=mcp" \
    && /opt/blender-mcp-venv/bin/blender-mcp --help

# --- addon: install the MCP extension and bake prefs into /opt/blender-user ---
FROM runtime AS addon
ARG MCP_VERSION
ARG MCP_SHA256
COPY --from=blender /opt/blender /opt/blender
COPY startup_init.py /opt/startup_init.py
RUN curl -fsSL -o /tmp/mcp.zip \
        "https://projects.blender.org/lab/blender_mcp/releases/download/v${MCP_VERSION}/mcp-${MCP_VERSION}.zip" \
    && printf '%s  /tmp/mcp.zip\n' "${MCP_SHA256}" > /tmp/mcp.sha256 \
    && sha256sum -c /tmp/mcp.sha256 \
    && blender --command extension validate /tmp/mcp.zip \
    && blender --command extension install-file -r user_default -e /tmp/mcp.zip \
    && blender --command extension list \
    && blender --background --python /opt/startup_init.py \
    && rm -f /tmp/mcp.zip /tmp/mcp.sha256

# --- final ---
FROM runtime AS final
ARG BLENDER_VERSION
ARG MCP_VERSION

LABEL org.opencontainers.image.title="blender-mcp-sandbox" \
      org.opencontainers.image.description="Blender ${BLENDER_VERSION} with the Blender MCP add-on ${MCP_VERSION}, OpenCode and Claude Code" \
      org.opencontainers.image.source="https://github.com/NokisDemox/blender-mcp-sandbox" \
      org.opencontainers.image.licenses="MIT"

ENV BLENDER_VERSION=${BLENDER_VERSION}

COPY --from=blender /opt/blender /opt/blender
COPY --from=bridge /opt/blender-mcp-venv /opt/blender-mcp-venv
RUN ln -s /opt/blender-mcp-venv/bin/blender-mcp /usr/local/bin/blender-mcp

ARG INSTALL_GIT=1
RUN if [ "${INSTALL_GIT}" = "1" ]; then \
        apt-get update && apt-get install -y --no-install-recommends git less \
        && rm -rf /var/lib/apt/lists/*; \
    else \
        echo "--> Skipping git (INSTALL_GIT=${INSTALL_GIT})"; \
    fi

# Host-matching user, same home path; no sudo (root: make rootshell).
# Not named UID/GID: $UID is read-only in bash.
ARG USER_NAME=blender
ARG USER_UID=1000
ARG USER_GID=1000
ARG USER_HOME=/home/blender

# ubuntu:24.04 ships user "ubuntu" on UID 1000
RUN userdel -r ubuntu 2>/dev/null || true \
    && (getent group "${USER_GID}" >/dev/null || groupadd -g "${USER_GID}" "${USER_NAME}") \
    && useradd -m -d "${USER_HOME}" -u "${USER_UID}" -g "${USER_GID}" -s /bin/bash "${USER_NAME}" \
    && mkdir -p \
        "${USER_HOME}/.claude" \
        "${USER_HOME}/.config/opencode" \
        "${USER_HOME}/.local/share/opencode" \
        "${USER_HOME}/.local/state/opencode" \
        "${USER_HOME}/.cache" \
        "/run/user/${USER_UID}" \
        /workspace \
    && chown -R "${USER_UID}:${USER_GID}" "${USER_HOME}" "/run/user/${USER_UID}" /workspace \
    && chmod 0700 "/run/user/${USER_UID}" \
    && echo '[ -r /opt/shell-banner.sh ] && . /opt/shell-banner.sh' >> "${USER_HOME}/.bashrc"

COPY --from=addon --chown=${USER_UID}:${USER_GID} /opt/blender-user /opt/blender-user

USER ${USER_UID}:${USER_GID}
ENV HOME=${USER_HOME}
ENV PATH="${USER_HOME}/.local/bin:${USER_HOME}/.opencode/bin:${PATH}"
WORKDIR /workspace

# AI clients (empty version = latest)
ARG INSTALL_OPENCODE=1
ARG OPENCODE_VERSION=
RUN if [ "${INSTALL_OPENCODE}" = "1" ]; then \
        curl -fsSL -o /tmp/opencode-install https://opencode.ai/v2/install \
        && VERSION="${OPENCODE_VERSION}" bash /tmp/opencode-install --no-modify-path \
        && rm /tmp/opencode-install \
        && opencode --version; \
    else \
        echo "--> Skipping OpenCode (INSTALL_OPENCODE=${INSTALL_OPENCODE})"; \
    fi

ARG INSTALL_CLAUDE=1
ARG CLAUDE_VERSION=
RUN if [ "${INSTALL_CLAUDE}" = "1" ]; then \
        curl -fsSL -o /tmp/claude-install https://claude.ai/install.sh \
        && bash /tmp/claude-install ${CLAUDE_VERSION} \
        && rm /tmp/claude-install \
        && claude --version; \
    else \
        echo "--> Skipping Claude Code (INSTALL_CLAUDE=${INSTALL_CLAUDE})"; \
    fi

# Last, so script edits don't invalidate the client layers
COPY --chmod=0755 startup_init.py cycles_gpu_check.py entrypoint.sh shell-banner.sh merge_claude_login.py /opt/

ENTRYPOINT ["/opt/entrypoint.sh"]
