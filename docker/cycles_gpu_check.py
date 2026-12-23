"""Report the Cycles GPU devices available now; exit 1 if there are none.

Usage: ``blender --background --python-exit-code 1 --python /opt/cycles_gpu_check.py``.
Run by the entrypoint and ``make audit`` without a window, where there may be no
NVIDIA renderer to query. Saved preferences keep devices that have since gone,
so only those returned by ``get_devices_for_type`` count.
"""

import bpy

prefs = bpy.context.preferences.addons["cycles"].preferences
names = [
    device.name
    for device in prefs.get_devices_for_type("CUDA")
    if device.type == "CUDA" and device.use
]
print("[GPU Audit] Cycles GPU devices:", ", ".join(names) or "none")
if not names:
    raise SystemExit(1)
