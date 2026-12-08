"""Idempotent Blender prefs bootstrap, run at build and every container start.

Usage: ``blender --background --python /opt/startup_init.py``.
Sets online access, enables the MCP add-on (localhost:10800, autostart),
CUDA/OptiX devices (no GPU = CPU fallback, not a failure), render output
``/workspace/renders``, then saves userprefs. Exits 1 on any failure.
"""

import os

import bpy

WORKSPACE_DIR = "/workspace"
RENDER_OUTPUT_DIR = os.path.join(WORKSPACE_DIR, "renders")

# Extension "mcp" installed into the "user_default" repository at build.
MCP_ADDON_MODULE = "bl_ext.user_default.mcp"
MCP_HOST = "localhost"
MCP_PORT = 10800

_failures = []


def _ok(msg):
    print("[startup_init] OK: " + msg)


def _fail(msg):
    print("[startup_init] FAIL: " + msg)
    _failures.append(msg)


def _configure_online_access():
    system = bpy.context.preferences.system
    if not hasattr(system, "use_online_access"):
        _fail("preferences.system has no use_online_access attribute")
        return
    system.use_online_access = True
    _ok("online access enabled (bpy.app.online_access applies on next launch)")


def _mcp_addon_enabled():
    return MCP_ADDON_MODULE in bpy.context.preferences.addons


def _enable_mcp_addon():
    if _mcp_addon_enabled():
        _ok("MCP add-on already enabled as '%s'" % MCP_ADDON_MODULE)
        return
    try:
        bpy.ops.preferences.addon_enable(module=MCP_ADDON_MODULE)
    except Exception as ex:  # noqa: BLE001 - report and fail loudly
        _fail("enabling MCP add-on '%s' raised %r" % (MCP_ADDON_MODULE, ex))
        return
    if not _mcp_addon_enabled():
        _fail("MCP add-on '%s' still not enabled" % MCP_ADDON_MODULE)
        return
    _ok("MCP add-on enabled as '%s'" % MCP_ADDON_MODULE)


def _configure_mcp_prefs():
    if not _mcp_addon_enabled():
        _fail("cannot set MCP prefs, add-on not enabled")
        return
    addon_prefs = bpy.context.preferences.addons[MCP_ADDON_MODULE].preferences
    try:
        addon_prefs.host = MCP_HOST
        addon_prefs.port = MCP_PORT
        addon_prefs.use_autostart = True
    except Exception as ex:  # noqa: BLE001 - report and fail loudly
        _fail("setting MCP prefs raised %r" % (ex,))
        return
    _ok(
        "MCP prefs host=%s port=%d autostart=%s"
        % (addon_prefs.host, addon_prefs.port, addon_prefs.use_autostart)
    )


def _configure_cycles_cuda():
    cycles = bpy.context.preferences.addons.get("cycles")
    if cycles is None:
        _fail("cycles add-on not found in preferences")
        return
    cprefs = cycles.preferences
    try:
        cprefs.compute_device_type = "CUDA"
    except Exception as ex:  # noqa: BLE001 - report and fail loudly
        _fail("setting compute_device_type=CUDA raised %r" % (ex,))
        return
    _ok("cycles compute device type = %s" % cprefs.compute_device_type)
    try:
        if hasattr(cprefs, "refresh_devices"):
            cprefs.refresh_devices()
        enabled = 0
        for device in list(cprefs.devices):
            if device.type in {"CUDA", "OPTIX"}:
                device.use = True
                enabled += 1
                print("[startup_init] GPU device enabled: %s (%s)" % (device.name, device.type))
        if enabled:
            _ok("%d CUDA/OPTIX device(s) enabled" % enabled)
        else:
            print("[startup_init] NOTE: no CUDA/OPTIX devices visible, CPU fallback kept")
    except Exception as ex:  # noqa: BLE001 - report and fail loudly
        _fail("enabling GPU devices raised %r" % (ex,))


def _configure_workspace():
    try:
        os.makedirs(RENDER_OUTPUT_DIR, exist_ok=True)
    except Exception as ex:  # noqa: BLE001 - report and fail loudly
        _fail("creating %s raised %r" % (RENDER_OUTPUT_DIR, ex))
        return
    filepaths = bpy.context.preferences.filepaths
    if not hasattr(filepaths, "render_output_directory"):
        _fail("preferences.filepaths has no render_output_directory attribute")
        return
    filepaths.render_output_directory = RENDER_OUTPUT_DIR
    _ok("render output directory = %s" % RENDER_OUTPUT_DIR)


def _save_userpref():
    try:
        bpy.ops.wm.save_userpref()
    except Exception as ex:  # noqa: BLE001 - report and fail loudly
        _fail("save_userpref raised %r" % (ex,))
        return
    _ok("userpref saved")


_configure_online_access()
_enable_mcp_addon()
_configure_mcp_prefs()
_configure_cycles_cuda()
_configure_workspace()
_save_userpref()

if _failures:
    print("[startup_init] %d FAILURE(S)" % len(_failures))
    raise SystemExit(1)
print("[startup_init] all good")
