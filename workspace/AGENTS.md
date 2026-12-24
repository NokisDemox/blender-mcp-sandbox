# Working in the Blender sandbox

First run `env | grep '^SANDBOX_'`. A rule section below applies only when the
variable has the value in its title. Otherwise ignore it.

## If `SANDBOX_GPU=none` (no GPU)

- Do not render unless the user asks. This includes the MCP tools
  `render_viewport_to_path` and `render_thumbnail_to_path`.
- Check results by inspecting data with `bpy` (objects, dimensions, materials).
- If a render is needed: Cycles on CPU, low resolution, few samples, one frame.
  EEVEE works but was much slower in a small test.

## If `SANDBOX_HEADLESS=1` (Blender has no window)

- Do not use the MCP screenshot tools (`get_screenshot_of_*`) or the tools that
  switch tabs or jump to objects in the interface (`jump_to_*`).
- The scene lives only in the running Blender: save the `.blend` in `/workspace`
  after each relevant change.
- Separate `blender --background --python script.py` runs (and the `*_for_cli`
  MCP tools) are fine. They work on the saved file, not on the live scene, and
  must not start a second MCP server.
