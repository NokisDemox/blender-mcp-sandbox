# shellcheck shell=bash
# Banner + prompt prefix, interactive shells only.
case $- in *i*) ;; *) return ;; esac

if timeout 1 bash -c "exec 3<>/dev/tcp/127.0.0.1/${BLENDER_MCP_PORT:-10800}" 2>/dev/null; then
  _sandbox_mcp="up"
else
  _sandbox_mcp="down (make blender)"
fi

_sandbox_tools=""
for _sandbox_bin in git opencode claude; do
  command -v "$_sandbox_bin" >/dev/null && _sandbox_tools="$_sandbox_tools $_sandbox_bin"
done

printf '\033[1;36m[blender-mcp-sandbox]\033[0m Blender %s | MCP :%s %s | AI_CONFIG=%s | tools:%s\n' \
  "${BLENDER_VERSION:-?}" "${BLENDER_MCP_PORT:-10800}" "$_sandbox_mcp" \
  "${SANDBOX_AI_CONFIG:-?}" "${_sandbox_tools:- none}"
unset _sandbox_mcp _sandbox_tools _sandbox_bin

PS1="\[\033[1;36m\](sandbox)\[\033[0m\] ${PS1}"
