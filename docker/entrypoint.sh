#!/bin/bash
# Re-apply prefs (GPU only visible at runtime), audit GPU, start Blender in
# the background and idle. PID 1 is compose's init.
set -e

cd /workspace  # file dialogs start here

echo "--> [entrypoint] Applying Blender preferences..."
blender --background --python /opt/startup_init.py

echo "--> [entrypoint] GPU audit..."
blender --background --python-expr "import gpu; gpu.init(); print('[GPU Audit] Vendor:', gpu.platform.vendor_get(), '| Renderer:', gpu.platform.renderer_get())"

if [ "$#" -gt 0 ]; then
  exec "$@"
fi

echo "--> [entrypoint] Launching Blender (relaunch: make blender)..."
blender &

exec sleep infinity
