#!/bin/bash
# Re-apply prefs (GPU only visible at runtime), check the GPU, start Blender in
# the background and idle. PID 1 is compose's init.
# SANDBOX_GPU=none skips the GPU check; SANDBOX_HEADLESS=1 runs Blender without
# a window, serving MCP. Unset means NVIDIA with a window.
set -e

gpu=${SANDBOX_GPU:-nvidia}
headless=${SANDBOX_HEADLESS:-0}

cd /workspace  # file dialogs start here

echo "--> [entrypoint] Applying Blender preferences..."
blender --background --python /opt/startup_init.py

if [ "$gpu" = none ]; then
  :
elif [ "$headless" = 1 ]; then
  # Without a display there may be no NVIDIA renderer: ask Cycles instead.
  # Saved preferences keep devices that have since gone, so count only those
  # get_devices_for_type returns: the ones Cycles can see now.
  # A failure is only reported, so the container stays up for diagnosis.
  echo "--> [entrypoint] GPU audit..."
  blender --background --python-exit-code 1 --python-expr "
import bpy
prefs = bpy.context.preferences.addons['cycles'].preferences
names = [d.name for d in prefs.get_devices_for_type('CUDA') if d.type == 'CUDA' and d.use]
print('[GPU Audit] Cycles GPU devices:', ', '.join(names) or 'none')
raise SystemExit(0 if names else 1)
" || echo "[GPU Audit] FAILED: no usable Cycles GPU device, or the check itself failed (see above)."
else
  echo "--> [entrypoint] GPU audit..."
  blender --background --python-expr "import gpu; gpu.init(); print('[GPU Audit] Vendor:', gpu.platform.vendor_get(), '| Renderer:', gpu.platform.renderer_get())"
fi

if [ "$#" -gt 0 ]; then
  exec "$@"
fi

if [ "$headless" = 1 ]; then
  echo "--> [entrypoint] Starting Blender without a window, serving MCP..."
  # The subshell hands Blender over to PID 1, which reaps it if it dies;
  # sleep would leave a zombie that still looks like a running Blender.
  (blender --online-mode --command blender_mcp --host localhost --port "${BLENDER_MCP_PORT:-10800}" &)
else
  echo "--> [entrypoint] Launching Blender (relaunch: make blender)..."
  blender &
fi

exec sleep infinity
