# Eldritch Farm — working notes

Godot 4 project at `/home/rakaishy/Projects/eldritch-farm`. Everything below was
established by running this build (`/usr/bin/godot`, `4.7.2.stable.arch_linux`),
not assumed from docs. Re-verify a fact by running it; do not trust memory about
APIs, including this file's, if a run contradicts it.

## How to run it

```
tools/check.sh                                  # verification gate (see below)
tools/run.sh --play                             # real window, all effects
tools/run.sh --bench 90                           # headless logic self-check
tools/run.sh --play --capture /abs/day.png --at 60 --phase 0.85   # real render
```

`--phase 0..1` sets the day/night clock (`DayNight.phase`) so one frame can be
seen at day and at night without waiting through the 150 s cycle. `--at N` is a
frame index; captures run under `--fixed-fps 60` so frame N reaches the same
world state every time.

**Runs are seeded.** `_ready()` calls `seed(1)` before anything is built unless
`seed=N` is passed, because the crop growth timers and the lantern flicker draw
from the global RNG. Two runs with the same `--at`/`--phase` are therefore
**byte-identical**, which is what makes `cmp a.png b.png` and
`magick compare -metric AE` usable as regression tools: AE=0 on a region proves
a change did not touch it.

This box has `DISPLAY=:0`, so windowed runs and captures work here. A window
manager may resize the window; the render then letterboxes or crops (a capture
came back 1890x1012 — a ~2x integer scale of the 960x540 base, still pixel-exact)
and `--resolution 960x540` is only a request.

**Every capture prints its own world→pixel mapping.** When the save succeeds
the screenshot tool prints `capture: world 0,0 is at png X,Y (world at png 0,0 = -X,-Y)`,
read from the viewport's real canvas transform. Use those numbers as `probe.py`'s
last two arguments. Do not reuse `177 479`: that pair is only right when the window
is taller than the 1536x1088 world (letterboxed, centred). When the window was
1890x1014 the mapping was `177 -74` — the view was cropped 74 rows, and `-trim`'s
bounding box said `+177+0`, which is meaningless for a cropped view and silently
shifts every scan by ~4½ tile rows.

## Engine facts verified on this build (4.7)

These all cost a debugging cycle to find. Do not re-guess them.

- `CanvasItem.get_screen_texture()` **does not exist** (zero occurrences in the
  binary). The master screen is `get_viewport().get_texture()`.
- `Image.save_png()` returns an **`Error` enum value**, not a String. Compare with
  `Error.OK`. There is no `OS.error_string()` and no global `error_string()`.
- `SubViewport` has no `render_2d`; the property is `disable_3d` (default false).
- With `--rendering-driver dummy` nothing is rendered: viewport readbacks come
  back `null`, and the driver is only good for exercising game logic (fast,
  quiet). Without it, a headless run asks for Vulkan, fails, and falls back to a
  software 2D window renderer whose surface is 64x64 — captures come back cropped,
  which the screenshot tool rejects rather than writing a useless file.
- `Engine.get_frames_per_second()` reports a misleading `1.0` here. The BENCH line
  measures its own `loop_ms` from `Time.get_ticks_msec()`; that is game-loop cost,
  not GPU frame time. Real frame budgets come from a windowed run.
- `--quit-after N` bounds a run, `--fixed-fps 60` forces deterministic timesteps,
  `--resolution`/`--position` are requests the window manager may override.
- No `PackedBoolArray` (use `PackedByteArray`). `Rect2i`/`Rect2` have neither
  `has()` nor `contains()`; `Rect2.has_point` exists, `Rect2i` bounds are manual.
  `Rect2i` has `position/size/end/get_center` but no `area()`/`as_rect2i()`.
- `uint64` is **not** a type name in GDScript (`Could not find type "uint64"
  in the current scope`). The `seed()` builtin takes an `int` variable implicitly,
  so `var run_seed := 1; seed(run_seed)` compiles and runs.
- `TileMapLayer.get_used_cells_count()` does not exist; use
  `get_used_cells().size()`. `TileSetAtlasSource` uses `texture_region_size`.
- `Light2D` is abstract; there is no `OmniLight2D` — use `PointLight2D`/
  `DirectionalLight2D`. `Object` has no `has_property()`.
- `Transform2D.xform()` and `xform_inv()` **do not exist** in 4.7 ("Cannot find
  member \"xform\" in base \"Transform2D\""). Use the operator: `tf * Vector2.ZERO`.
  Such calls also return an untyped value, so `:=` on them gives "Cannot infer the
  type of …" — declare the variable's type instead.
- `Viewport.get_camera()` returned `null` for a `Camera2D` nested under the actor
  and the stage. The world→screen mapping that works from anywhere in the tree is
  `get_viewport().get_canvas_transform()` (identity basis + the camera translate).
- `OS.get_env()` and `OS.get_process_args()` do not exist. Read startup args from
  `OS.get_cmdline_args()` (before `--`) and `OS.get_cmdline_user_args()` (after
  `--`); `src/main.gd` checks both, which is why `bench=`/`capture=` work either
  way.
- `-s`/`--script` needs a `.gd` (a `.tscn` gives "Can't load script"); a plain
  `.gd` with only `_init()` runs with no frame, so `get_tree()`/`get_viewport()`
  are unavailable there — probe scripts need `_ready()` and a scene whose root
  node type matches the script's base class.

## Verification gate

`tools/check.sh` runs two steps, because neither alone is enough:

1. `--import` parses/compiles every script. `--check-only --script f.gd` **cannot
   resolve cross-file `class_name` types** and reports false "Could not find type
   X" errors, so it is never the gate; treat "Cannot infer the type of …" as a
   cascade of those.
2. A bounded headless run (`--rendering-driver dummy --quit-after N -- bench=N`).
   API mistakes that only happen at runtime (missing methods, bad tile ids, wrong
   resource types) never show up in a compile check, and `--import` does **not**
   parse scripts a run would load lazily — a tool script attached from code is
   only parsed when it is loaded.

Both steps fail the gate on any `SCRIPT ERROR` / `Parse Error` / unexpected `ERROR:`.
A Vulkan/swapchain line is expected on a GPU-less box; anything else is the
project's fault. The run must print a `BENCH` line.

After editing GDScript, re-run `--import` once so
`.godot/global_script_class_cache.cfg` is populated; without it the gate reports
bogus cross-file type errors.

## GDScript traps hit here

- Untyped `for x in [..]` literals break inference. Use typed locals (`Array[int]`,
  `Array[Vector2i]`) or `Packed*Array`.
- `String.split()` returns a `PackedStringArray`, which will **not** satisfy an
  `Array[String]` export. Rebuild the list with the right element type.
- `add_child(node)` runs that node's `_ready()` immediately, so `set_script()` and
  every `set("export_name", …)` must happen **before** attaching it.
- `@export var NAME: int = 8` — Java-style `@export int NAME = 8` is a parse error.
- A `ViewportTexture` must be created lazily (first use), not in `_ready()`: doing
  it in `_ready()` fails with error 32, "group pending removal from the group graph".

## Art generator traps (`tools/gen_style_bible.sh`)

- Run it with output **redirected to a file** (`>/tmp/opencode/gen.log 2>…`), never
  piped into `head`/`tail`: SIGPIPE kills `magick` mid-command and the tile is
  left a blank canvas. The generator aborts on a failed assertion, so `rc=0` plus
  an empty stderr is the only clean signal.
- This ImageMagick build rejects `-opacity` inside a `-draw` chain
  (`unrecognized option '-opacity'`) and the command still exits 0, which is
  how a fully transparent tile got written. Use a palette colour
  (`-fill "$(get timber_dark)"`) for a half-tone line.
- Helpers are strict: `speckle FILE N C1 C2 C3` needs all five arguments
  (`set -u` → `line 70: $5: unbound variable`, and nothing after that line runs).
  Pass three ramp colours and control subtlety with `N`.
- `montage -geometry` must name the cell size of the **largest** input, so a
  sheet with 32 and 64px art comes out as a 64px grid (`tiles_sheet_224x256.png`
  for 23 tiles) and the filename stays a geometry assertion the loader checks.
- The manifest check asserts every declared tile exists, is non-blank
  (`%[mean] > 0`) and matches its declared size; a missing or blank tile fails
  the generator instead of showing up as a hole in a render.

## Shape of the project

- `assets/manifest.json` is the **only** source of layer, tile, frame-count and
  frame-size data. Nothing may hardcode an asset path, frame count or frame size;
  `src/game/asset_kit.gd` reads the manifest and asserts that the geometry matches
  what the filenames claim (`walk_sheet_6f_576x96.png` ⇒ 6 frames of 96x96).
- Placeholder art is generated in a scratch folder and **synced** into `assets/` by
  `tools/sync_assets.sh`; never author generated art inside the project. `KEEP` in
  that script reserves names for hand-edited art.
- `src/game/grid.gd` is the single source of spatial constants: tile 32, actor cell
  96 (3 tiles), base viewport 960x540 (deliberately not tile-aligned), world
  48x34 tiles. Y-sort is enabled on the one `Stage` container only, and the sort
  key is the sprite baseline (feet), not the node origin.
- Tall art lives on the 32px grid: `texture_region_size` is the full PNG size and
  the tile is written from `cell - Vector2i(0, rows - 1)` to keep its base on the
  ground line (`GameWorld._stamp()` does that arithmetic).
- Crops are pooled `Sprite2D` plants driven by growth-stage frames, not tilemap
  cells, so they get sub-tile placement for Y-sort and growth.
- Day/night is palette re-index + `CanvasModulate` + a capped, culled
  `PointLight2D` pool. Never redraw art for a time of day;
  `mood/night_variant_960x540.png` is the offline proof.
- World layout is deterministic (`GameWorld._hash(x, y)`), so screenshot diffs stay
  meaningful.

## Performance rules this project is held to

60+ FPS target, ≤16.6 ms per frame. No allocations in per-frame loops; cache node
references at `_ready()` time; multiply by `delta`, never assume a frame step;
object-pool the crops and lights; cull lights to the view rectangle
(`Rect2.has_point`) and skip work for off-screen entities. Verify the cost by
measuring, not by reasoning — the BENCH line's `loop_ms` covers game logic and
submission only.

## Deliberately deferred

- **Palette-LUT day/night shader**: a per-pixel nearest-of-32 search over
  960x540 does not obviously fit the frame budget. Left as a measurement, not
  implemented. Measure before adopting; `CanvasModulate` is the current path.
- **47-tile water autotile set** for pond shores: ungenerated and unwired.
- **Real art**: hand-corrected tiles, 4 directional walk rows
  (`characters[0].rows` + `frame_px` in the manifest already drive the loader),
  the ~40-part building kit, lantern props instead of the `sign_post` light
  anchors, and picking/harvest for `crop_field.gd` (stages stop at harvest-ready).

## Layout rules the render now satisfies (probed in a capture — keep them)

- A fence is only a fence if the rails continue through **every** tile of the
  run, so `fence_segment`, `fence_segment_v`, `fence_post` and `fence_post_v`
  all draw their rails and a post adds the upright on top. Verified by probing
  the rail line at world rows 10 and 29: continuous `worked_wood` with a
  `timber_mid` stake at each tile centre and the heavy upright only at turns
  and gate jambs.
- The gate is one cell at `GATE_X` on the **lane's own row** (`bottom`) — an
  opening on a side with no path reads as a gate left open for no reason. The
  lane's cobbles continue through that opening to one row outside the fence
  (`LANE_ROWS` is end-exclusive, so `Vector2i(17, 31)` = rows 17..30; probing
  the column shows stone through row 30 and grass from row 31).
- Side runs get a `fence_post_v` every fifth row: two rails with only corner
  posts read as a wire strung across the paddock.
- The pond closes with the eight `shore_water_*` names by neighbour test
  (`_shore_tile`): water through the pond's last row, shore tile starting on the
  row below it. The 47-tile blob autotile set is still not authored.
- Every shore tile carries a **bank fringe**: a `grass_shadow` line drawn along
  its waterline plus ticks *across* it. A transparent land half alone made the
  water stop at a bright line and grass begin, which read as a hole cut in the
  field. Ticks go across the waterline because the 90-degree rotations would
  lay an upright tuft on its side.
- Two water phases (`water_deep`, `water_deep_2`, picked by `_hash % 2`) put their
  wave dashes at different heights. One tile puts every pond row's wave at the
  same y and the water reads as a lined notepad.
- Two soil phases use the **same furrow heights** and differ only by short
  erased spans (`timber_mid` clumps) that break a furrow open. Offsetting the
  furrows between phases was the first attempt and it read as stacked planks: a
  bed is only believable when each furrow is one straight line across every tile.
- The cottage is 3 wall rows + 2 roof rows with gables that carry both roof rows
  and a chimney stamped on the ridge row so its 64px art pierces the roof.

- Day/night is a grade plus a **moonlift on the water layer only**. Multiplying
  everything by `GRADE_NIGHT` puts `water_mid` and `grass_mid` both near 20/8-bit,
  so the pond vanished in a night capture. `DayNight.MOONLIFT` (measured: 1.45/1.60/1.95)
  lifts the water layer against the grade, ramped by the same `darkness` factor
  the light pool uses, so at day the weight is 0 and `modulate` stays
  `Color(1,1,1)` — proved by `AE=0` on a pond crop. Raising the lift further
  makes the pond the brightest mass in the frame and it steals the composition
  from the lantern pools at the gate.
- No tile layer, prop or crop is re-authored for a time of day. `modulate` and
  the light pool are the only night-time knobs.

## Still open in the placeholder render

- Beds and the pond depend on the generator's ramps: `soil_tilled`/`soil_tilled_2`
  stay inside the mid soil ramp, water stays inside the mid water ramp. Any ramp
  edit that leaves that range re-appears as near-black stripes in the capture.
- HUD panel draws, but its text is not legible in a capture.
- The character sheet is placeholder work (4 direction rows × 6 frames exist
  as geometry; the drawing is not real art yet).
