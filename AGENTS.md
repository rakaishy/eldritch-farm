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
tools/run.sh --play --capture /abs/a.png --at 60 --place 36,27 --facing up
tools/run.sh --play --fullscreen --capture /abs/ui.png --at 90 --phase 0.1 --place 33,25 --facing up
```

`--phase 0..1` sets the day/night clock (`DayNight.phase`) so one frame can be
seen at day and at night without waiting through the 150 s cycle. `--at N` is a
frame index; captures run under `--fixed-fps 60` so frame N reaches the same
world state every time. `--place x,y --facing <row name>` stands the player
where a capture needs a worker and points them at something: a headless run has
no keyboard, so a shot that is meant to show the aim cursor has to say so.

**A still run always draws the sheet's frame 0.** `Actor._physics_process` takes
its idle branch when no key is held, and a headless run never holds one, so
`--facing right` selects the row and the frame stays 0. Two captures of the same
standing worker at different `--at` are therefore identical (measured: the 96x96
cell at `--at 60` and at `--at 75` differ at 0 px). The walk cycle itself is
asserted by the gate, never shown by a still.

**`--place` moves the actor, not the frame.** The camera is clamped by its own
`limit_*` bounds, so for a window larger than the 1536x1088 world the view centre
pins to world (768,582) whatever `--place` says: `--place 30,27` and `--place 44,27`
came back pixel-identical while the actor was drawing nothing, which is what made
that bug look like a framing problem. Two runs that differ only in `place=` are
not a regression pair for anything outside the actor's own cell.

**Runs are seeded.** `_ready()` calls `seed(1)` before anything is built unless
`seed=N` is passed, because the crop growth timers and the lantern flicker draw
from the global RNG. Two runs with the same `--at`/`--phase` are therefore
**byte-identical**, which is what makes `cmp a.png b.png` and
`magick compare -metric AE` usable as regression tools: AE=0 on a region proves
a change did not touch it.

This box has `DISPLAY=:0`, so windowed runs and captures work here. A window
manager may resize the window; the render then letterboxes or crops (a capture
came back 1890x1012 — a ~2x integer scale of the 960x540 base, still pixel-exact)
and `--resolution 960x540` is only a request. **`--play` without `--fullscreen`
came back 456x494 on this compositor** — smaller than the 960x540 base, which
`src/tools/screenshot_tool.gd` rejects rather than writing a useless file
(`WARNING: capture: render is 456x494, below the 960x540 base viewport`). Use
`tools/run.sh --play --fullscreen`: the display is 3840x2160, so the 1536x1088
world comes back at `scale 1.000` centred, `world 0,0 is at png 1152,536`, and
every crop is a whole number of world pixels.

**Every capture prints its own world→pixel mapping.** When the save succeeds
the screenshot tool prints
`capture: world 0,0 is at png X,Y scale S (world at png 0,0 = …)`, read from the
viewport's real canvas transform. `png = world * scale + offset`: pass **both**
numbers to `probe.py` and multiply world coordinates by `scale` before adding the
offset. A window bigger than the 1536x1088 world shows the whole world at
`scale 1.000`, centred, so a 1890x2046 capture put world (0,0) at png (177,479)
= ((1890-1536)/2, (2046-1088)/2). A smaller window crops instead and the offset
goes negative (`177 -74` for a 1890x1014 one) — `-trim`'s bounding box says
`+177+0` there, which is meaningless for a cropped view and silently shifts every
scan by ~4½ tile rows. Never reuse an offset from an older shot.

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
  `Rect2i` has `position/size/end/get_center` but no `area()`/`as_rect2i()`, and
  `end` is `position + size` - **exclusive on both axes**, so a one-row rect's
  `end.y` is the row below it (that is how the hearth stamp landed under the
  deck while `tile_at` still reported the deck).
- `uint64` is **not** a type name in GDScript (`Could not find type "uint64"
  in the current scope`). The `seed()` builtin takes an `int` variable implicitly,
  so `var run_seed := 1; seed(run_seed)` compiles and runs.
- `TileMapLayer.get_used_cells_count()` does not exist; use
  `get_used_cells().size()`. `TileSetAtlasSource` uses `texture_region_size`.
- A tile whose `texture_region_size` is **wider** than `tile_size` still occupies
  one cell, and its extra columns land on the neighbouring cell of that layer.
  Where that neighbour is filled, the neighbour wins - so on the ground layer,
  which fills every cell, only the part of the art inside the base cell survives
  while `tile_at` keeps reporting the wide tile's name. Measured with
  `floor_64x32`: the cell read `floor_64x32`, the capture showed grass where the
  deck should have continued, and the deck strip held 341 plank pixels where four
  `floor_32x32` tiles hold 1888. Tall art is different only because `_stamp()`
  writes it from `cell - Vector2i(0, rows - 1)`, so the rows above the base
  belong to that same write and no separate filled cell draws over them (see the
  tall-art note below).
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
- `Vector2i.NONE` **does not exist** ("Cannot find member "NONE" in base
  "Vector2i""), and `Vector2i.ZERO` is a real cell, so a sentinel is needed for
  "aimed at nothing". World cells are 0-based, hence
  `const NO_CELL := Vector2i(-1, -1)` in `grid.gd` (one definition, because an
  aim cursor that means "nothing" and a door list that means "no door" are the
  same absence; `farm_work.gd` keeps `const NO_CELL := Grid.NO_CELL` as an alias
  so its aim code stays readable).
- `Packed*Array` has **no `pop_back()`** (plain `Array` does). Delete with
  `arr.remove_at(arr.size() - 1)` — order does not matter for the plant tables,
  so the code swaps the removed slot to the end first.
- Assigning a `Packed*Array` to another variable does **not** snapshot it here:
  `var saved = field.stock` then emptying `field.stock` cell by cell emptied
  `saved` with it (the self-test's restore printed `store_total 0` after
  the loop). Snapshot the seed store by reading it — `stock_of(index)` per species
  — and put it back through the same mutator the game uses (`give_seed`).
  That also keeps the snapshot honest: it can only contain what the store's own
  rules allow.
- `Transform2D.get_scale()` **does** exist. It is how `screenshot_tool.gd` prints
  the stretch factor a capture was rendered at, which the pixel probes need.
- `Label.text_modulate` **does not exist** in this build ("Identifier
  "text_modulate" not declared in the current scope"). `self_modulate` is the
  replacement and also the safe half: it tints only that node's own drawing, so
  a plate child keeps the value it was authored with. (`strings /usr/bin/godot
  | grep -c text_modulate` → 0 while `self_modulate` → 2 is how the absence was
  checked without guessing.)
- `CanvasLayer.position` cannot be assigned ("Invalid assignment of property
  "position" … on a base object of type "CanvasLayer""); a layer's own placement
  is `offset` (a `Vector2`), which translates every child of the layer at once.
- `TextureRect.STRETCH_DISABLE` is a Godot 3 name — "Cannot find member
  "STRETCH_DISABLE" in base "TextureRect"". This build's "draw at natural size"
  value is `TextureRect.STRETCH_KEEP`.
- A `Sprite2D` plate on the readout made the bounded run end with
  `WARNING: 1 RID of type "CanvasItem" was leaked` plus
  `ERROR: Decal Atlas: 1 textures were not removed from the atlas` and
  `Aborted (core dumped)` at exit — the same image declared as a `TextureRect`
  produces neither report. The gate's error filter was deliberately **not**
  widened for it.
- A node in a `CanvasLayer` is not world-mapped: a capture finds it at its
  layer's `offset` in viewport pixels whatever the camera is doing, so the
  readout's plate lands at png (12,12) regardless of `--place` or `--phase`,
  while everything in the world still needs `world * scale + offset`.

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
project's fault. The run must print a `BENCH` line **and** a
`TEST sown watered reaped uprooted ok` line.

The bounded run is also the behaviour test: `FarmWork.self_test()` asserts the
farm rules listed under "Farm rules the gate enforces" and returns the failures
it found, which `main.gd` prints as `ERROR: farm self-test failed: …`. A
screenshot cannot show a rule, so this is where rules live.

Counters on the `BENCH` line are expectations, not diagnostics — check them
instead of assuming: `layer_cells=1584` counts only `world.layer("ground")`, so
fence, building, prop and water changes must not move it (the wood's litter floor
and the road replace ground cells, which is why it stayed put); `plants=95` is
every cell of the five planted beds plus the wood's understory — 78 bed cells
(the fallow plot, `GameWorld.FALLOW_BEDS = 1`, holds none) and 17 wild plants,
which are exactly `world.forage_cells`; `pouch=3 store=65` is the seed store
after the start-of-run fill (68 authored seeds, three spent into the hand — `store`
is `CropField.store_total()` and only moves through `take_seed`/`give_seed`, so a
verb that invents or drops a seed shows up here). `pool=8` is the light pool's
size (seven fixed anchors plus one reserved slot for the lamp the actor carries)
and `lights_lit=5` is how many of them fall in the benchmark camera at night
(**the camera follows the player, so a placed run prints its own count**: measured
from the same build, `--place 10,17` and `--place 15,17` → 6, the default spawn
`--place 24,26` → 5, `--place 33,25` → 4. The recorded number is the
spawn's; judge a placed run's count against where that camera sits, never
against this line);
`dry`/`asleep` count the plants that are thirsty and that are asleep under that
sky. `maps=2 start=farmstead` says the registry has two areas and which one a
run begins in (the first registered): a third map would print `maps=3`, and a
reorder that made the wood the start would print `start=wood` and change what
`_fill_pouch` and the spawn do — that pairing is the reason both numbers are
printed together. `plants`, `pool`, `lights_lit` and `asleep` went up when the
wood and its two mouth lamps landed, so a change in any of them means the layout,
the stand or the store rule changed. `BENCH` is printed **before** `self_test()`
runs, so these values describe the start of a run: the self-test's own gather
(which adds one seed to `store_total`) never moves them.

`--import` does not parse a tool script attached from code, so after editing
one of those run `godot --path . --headless --check-only --script
src/tools/screenshot_tool.gd` by hand.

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
- GDScript does **not scope a `for` variable to its loop**: rename the variable
  in one `for` header and a later statement that still reads the old name compiles
  and silently binds to an *earlier* loop's leftover value. Hit here while adding
  the gather pose: `stand_cell = cell` after a renamed loop reasoned about a plant
  that was not there (`stage_of(-1) = -1`, no error). When a value has to outlive
  the loop that found it, give it its own name declared before the loops
  (`var stand_cell := Vector2i.ZERO`), which also makes the intent reviewable.

## Art generator traps (`tools/gen_style_bible.sh`)

- Run it with output **redirected to a file** (`>/tmp/opencode/gen.log 2>…`), never
  piped into `head`/`tail`: SIGPIPE kills `magick` mid-command and the tile is
  left a blank canvas. The generator aborts on a failed assertion, so `rc=0` plus
  an empty stderr is the only clean signal.
- This ImageMagick build rejects `-opacity` inside a `-draw` chain
  (`unrecognized option '-opacity'`) and the command still exits 0, which is
  how a fully transparent tile got written. Use a palette colour
  (`-fill "$(get timber_dark)"`) for a half-tone line.
- Vector draws (`ellipse`, `circle`, `polygon`) **antialias** in this build,
  and `-define draw:vector-anti-aliasing=none` does not turn it off. Where the
  curve crosses pixels that are already drawn, the edge colours leave the palette
  (measured on the barrel head: one `ellipse` over the stave colours came back
  with 20 distinct colours, none of them in the palette; over a transparent
  canvas the same draw is clean, which is why the crops look fine). A round
  form that has to stay palette-exact is stepped from one-pixel rows.
- Helpers are strict: `speckle FILE N C1 C2 C3` needs all five arguments
  (`set -u` → `line 70: $5: unbound variable`, and nothing after that line runs).
  Pass three ramp colours and control subtlety with `N`.
- `montage -geometry` must name the cell, and the cell is the largest input on
  **each axis** — the tile sheet's inputs are all 32 wide but the tall art is
  64, so the cell is 32x64 and a 7-column tile sheet comes out 224x256
  (`tiles_sheet_224x256.png` is 28 parts at 7 columns, `build_kit_sheet_224x128.png`
  is 14 parts at 7) and the filename stays a geometry assertion the loader
  checks. The column count moves with the part list, and the part count is a
  multiple of it so the contact sheet has no ragged last row - which is where a
  reviewer compares the baselines of the tall parts against each other.
- The manifest check asserts every declared tile exists, is non-blank
  (`%[mean] > 0`) and matches its declared size; a missing or blank tile fails
  the generator instead of showing up as a hole in a render.
- The generator is byte-reproducible, and that is a tested property, not a hope.
  `speckle` seeds its RNG from the tile's own name (`cksum`), and the last step
  re-encodes every PNG with `-define png:exclude-chunks=all`. `$RANDOM` was the
  first version: it reshuffled ~14 px of every grass, soil and water tile on
  each run, so a re-sync read as a layout regression in every capture diff.
  `-strip` does **not** fix it — the time-stamped chunk survives, and
  `palette/master_palette_1280x40.png` was still moving with it; only
  `exclude-chunks=all` removed it. Prove it by running the generator twice and
  comparing `md5sum` over the scratch tree (53/53 match).
- The seeded RNG has two silent failure modes, both hit here. Never call it as
  `x=$(rnd_below 32)`: command substitution runs the function in a subshell, so
  the state it advances is thrown away and every call returns the same number —
  40 speckle points collapsed onto one pixel and every tile lost its texture
  (`grass_0.png` went from 100 speckle px across 3 colours to 64 across 2, which
  is how the bug was caught: **count colours**, a speckled tile with 2 colours
  instead of 3 is the degenerate case). And taking a raw counter `% 32` walks
  low bits with period 32, which lays the points on a diagonal. `rnd_below`
  therefore hashes `(name, call index)`, reads the value from mid-word bits
  (`>> 8`), and returns it in `$RND` for the caller to read in the parent shell.
- Because the speckle seed source changed, the committed art tree was regenerated
  once. Layout probes still passed (the fence rails at world row 10 read
  continuous `worked_wood` with `timber_mid` at each tile centre), because only
  speckle positions moved — expect that one-time churn in any commit that changes
  how art is generated. It happened twice for exactly that reason: the seeded
  rewrite, then the fix for the degenerate generator above.

## Shape of the project

- `assets/manifest.json` is the **only** source of layer, tile, frame-count and
  frame-size data. Nothing may hardcode an asset path, frame count or frame size;
  `src/game/asset_kit.gd` reads the manifest and asserts that the geometry matches
  what the filenames claim (`walk_sheet_6f_576x96.png` ⇒ 6 frames of 96x96).
- Placeholder art is generated in a scratch folder and **synced** into `assets/` by
  `tools/sync_assets.sh`; never author generated art inside the project. `KEEP` in
  that script reserves names for hand-edited art.
- **A map is its own file.** `src/game/map_area.gd` declares what a place is:
  `id`, `bounds` (its own rectangle of the shared grid), `verbs` (the job *names*
  this ground answers to), `spawn`, and `portals` — `join(cell, map_id, cell)`
  entries say "this cell moves you to that map, standing there". Verbs are
  names, never key codes: `FarmWork` alone maps a name to a key, so a new map
  cannot invent a new binding. `src/game/paddock_map.gd` (`farmstead`: sow/water/
  reap/uproot, spawn on the patio) and `src/game/wood_map.gd` (`wood`:
  gather/water/reap/uproot, spawn at `APPROACH` = one cell west of the gate) are
  the two areas; each owns its own layout authoring (`_author_layout` and friends)
  and its own rules, and nothing in them knows the other's name. `GameWorld` is
  the **shared frame and a registry**: the tile layers, the sky seam constants
  (`FARMSTEAD`/`WOOD`/`GATE_X`/`YARD_ROW`/`WEST_GATE`), the helpers a map calls
  through (`stamp`, `mark_solid`, `clear_ground`, `hash_xy`, `layer_config`,
  `kit`, `names_starting_with`, `is_road`), and `map_at`/`map_by_id`/
  `start_map`/`_build_maps`/`_check_maps`. **First registered map = where a run
  starts; the LAST one wins any cell both claim** — that contract belongs to
  `MapArea`'s docstring, and `_check_maps` asserts it (two maps claiming a cell
  the other is not reachable from, or a portal onto nothing, fails the gate).
- `src/game/grid.gd` is the single source of spatial constants: tile 32, actor cell
  96 (3 tiles), base viewport 960x540 (deliberately not tile-aligned), world
  48x34 tiles. Y-sort is enabled on the one `Stage` container only, and the sort
  key is the sprite baseline (feet), not the node origin. `Grid.stand_cell(feet)`
  is the cell the player is *on* (the body centre, one row above the baseline
  `px_cell` reads); the map gate asks that, not `Actor.cell()`, because a 96px
  cell spans four rows and the feet decide which one.
- Tall art lives on the 32px grid: `texture_region_size` is the full PNG size and
  the tile is written from `cell - Vector2i(0, rows - 1)` to keep its base on the
  ground line (`GameWorld.stamp()` does that arithmetic; a map calls it, and it
  also writes `solid`/`blockers` for the world, because solidity is shared).
- Crops are pooled `Sprite2D` plants driven by growth-stage frames, not tilemap
  cells, so they get sub-tile placement for Y-sort and growth.
- Day/night is palette re-index + `CanvasModulate` + a capped, culled
  `PointLight2D` pool. Never redraw art for a time of day;
  `mood/night_variant_960x540.png` is the offline proof.
- World layout is deterministic (`GameWorld.hash_xy(x, y)` — maps read the seam
  hash through the shared frame so two maps can never disagree about the same
  cell), so screenshot diffs stay meaningful.

## Farm rules the gate enforces (keep them)

What a plant does is data, not code: `manifest.json["layers"][crops]["species"]`
carries `id`, `set` (which growth sheet), `phase` (`day`/`night`), `stage_seconds`
and `yield`, where `yield` is either `self` or item names from the `harvest`
layer. Nothing in `src/` names a species, a sheet, or a frame count.

- A stage only advances once that stage has been **watered**: a thirsty plant's
  timer does not move, and `water()` credits `WATER_HEAD_START` (34%) of the
  span, so the stage still takes its full span but starts closer. A plant that
  is asleep in the wrong sky does not grow either; it keeps the stage it reached.
- Day species root and reap only while the sky is up, night species only after
  dark. `CropField.can_sow()` is the single player-facing gate — the verbs, the
  HUD and the self-test all call it, so there is no second rule to drift from.
  `DayNight.is_dark()` (`darkness >= 0.5`) plus `sky_word()` are the one night
  test the whole game shares.
- Authored beds plant through rule-free `_plant(cell, kind, true)`, so a night
  capture can still show crops and the beds arrive watered and staggered; only
  the public verbs (`sow`/`water`/`harvest`/`uproot`) apply the rules. `uproot`
  is deliberately the only unconditional verb: a bed can always be cleared.
- `GameWorld.FALLOW_BEDS = 1` leaves the last bed tilled and empty and exports
  `world.fallow_cells`, so the sowing rules have ground to demonstrate on.
- A harvest's contents come from the manifest, never from the verb: night crops
  yield hash-picked items (`tooth`/`rune`/`bone`) drawn from the harvest sheet;
  day crops yield their own head, laid on its side (`rotation = PI * 0.5`) as a
  pooled drop sprite that fades over `DROP_SECONDS` (2.5 s) instead of blinking
  off. `CropField.has_item()` proves a yielded name has art behind it.
- **Wildness is manifest data**, not a cell list: every species carries
  `wild: true/false`, and the two marked wild are the night pair.
  `WoodMap._author_wood` lists the cells they grow in (`world.forage_cells` —
  that list belongs to the shared frame, filled by whichever map grows things),
  `main.gd` fills them through `CropField.plant_wild` at an established stage,
  and `world.grows_wild(cell)` — which reads the **ground layer**, not a map's
  bounds — is what the wood's ground reads as. The gate
  asserts `forage_cells ⊆ grows_wild()` and that a bed cell is not, so neither
  list can drift from the other, and nothing in `src/` names a wood species.
- **Gathering is not reaping.** `KEY_GATHER` (`G`) takes a seed *from* a
  standing wild plant: `CropField.gather()` leaves it rooted, drops it to
  `frames - 2` (`_dropped_stage`) and leaves it thirsty, and spends exactly
  one seed through `give_seed()`. It is gated by `ripe()` **and** `awake()`,
  so the wood is worked after dark and the panel refuses the key in rust by
  day. A bed crop refuses it outright — a crop the player sowed is reaped, and
  two words for one verb read as two rules. Asserted both ways: a gather the
  sky refused costs nothing and changes nothing; a gather it allowed moves
  `store_total()` by exactly +1 and leaves the plant at `frames - 2`.
- The flask holds `FLASK_CAP` (3) charges and every watering costs one; standing
  **in** a water tile refills it free (`_fill_flask` reads
  `world.tile_at("water", actor.cell())`) — water is a place you walk to.
- **Sowing costs a seed** from a store the player can see. `manifest["seeds"]`
  declares `stock` per species (68 in total — deliberately less than the 78 planted
  cells, so `out of seeds` is a state the player will reach) and `pouch_cap` (3,
  next to the counts it must not be confused with, because "the pouch is full" and
  "the store is empty" are different news). `CropField.take_seed`/`give_seed` are
  the only moves, `store_total()` is on the BENCH line, and `FarmWork.pick_seed`
  is the only path that spends into the hand — the number keys and the start-of-run
  fill both go through it, because a second path would be a second rule. Switching
  kind returns what the pouch held to the store (`pick_seed(other)` is one verb,
  not two), and a sowing the sky **refuses** costs nothing: the seed leaves the
  pouch only when the ground took it, so misreading the sky does not also spend
  the seed. All four are asserted (`store_total` unchanged by a sow/refusal, a
  refusal that plants and a refusal that spends both fail the gate).
- Verbs act along the facing ray: the first plant within `REACH` (3) steps, else
  the first empty tilled cell, and `_is_soil()` reads that back from the ground
  layer instead of copying the bed layout. One press per action (key-edge
  detection); `J/K/L/;G` are sow/water/reap/uproot/gather and the number keys
  pick the seed in hand. The five verb keys live in one `_keys` table that
  both the press handler and the panel's glyph read from, so a prompt naming
  `J` cannot name a key this build would not accept.
- **A map owns its verbs.** `MapArea.verbs` is a list of job *names* that ground
  answers to — the farmstead has `sow/water/reap/uproot`, the wood
  `gather/water/reap/uproot` — and `FarmWork._verb_open(verb)` is the only reader,
  checked before the aim ray is walked. The refusal is a third kind of news,
  worded differently from the sky's (`"%s does not %s here: this ground works %s"`,
  naming the map id and what it does offer) and from the store's
  (`out of seeds`), so the player learns which of the three they are answering.
  A map-level answer is deliberate: a per-cell `verb_allowed` hook reads as
  "broken for that plant", which is not the fact — beds are the only tilled
  ground and the wood the only wild ground, so *where the player stands* already
  decides it. Asserted at two silent poses (`WoodMap.APPROACH`, the fallow plot):
  the other area's key must spend nothing (hand, flask, store, plants), must name
  that ground and that job in the status line, and must not be what the panel
  offers — and the readout's legend is parsed back out of `verb_legend()` and
  checked against `here.verbs`, not re-derived by the test.
- The map is asked at `Grid.stand_cell(actor.position)` — the cell the **feet**
  are on (`px_cell(foot + (0,-1))`), never `Actor.cell()`, because a 96px cell
  spans four rows. Measured with the wrong question: the self-test stood at
  `feet_px(6,17)` and its `cell()` reported row 18, outside the wood, so
  `gather` failed with "no ripe wild plant in reach" while the very same pose
  worked in the render at `--place 6,17 --facing up` (row 17 is the cobbles
  outside the wood, the row the wood was authored to be worked from). A test
  written against `cell()` and a game that reads the feet is one bug that looks
  like another.
- A map's `bounds` cover the ground you **stand on to work it**, not only the
  art it draws: `WoodMap.bounds` is `WOOD` plus one row above and below and
  the apron up to `WEST_GATE.x`, because the road row is the approach.
  Claimed grass still offers nothing, because `grows_wild` and `_is_soil` read
  the **ground layer**, not a map's rectangle — measured at (15,17): it reads
  `leaf_litter` and refuses `sow`. `GameWorld._check_maps` requires the two
  areas to name the same door cell from both sides and a portal's target map
  and cell to exist and be open; `main.gd` starts a run in the **first**
  registered map and `_fill_pouch` refuses to fill the hand unless that map
  `accepts(VERB_SOW)`, so a run that begins on ground which does not sow does
  not begin holding a seed it has no key for.
- The aim cursor asks in the palette: `harvest_gold` brackets where a verb would
  work under this sky, `rust_red` where the sky refuses. Verified by comparing
  the aimed cell's colour histogram at `--phase 0.1` with `--phase 0.9`: the
  same 68-pixel stroke mass is gold-tinted by day and rust-tinted by dark.
- The cursor is a child of `FarmWork`, which is attached after the Y-sorted
  `Stage`: tree order puts the mark on top. A `z_index` on a child of the tile
  layers cannot lift it out of that subtree.

## Performance rules this project is held to

60+ FPS target, ≤16.6 ms per frame. No allocations in per-frame loops; cache node
references at `_ready()` time; multiply by `delta`, never assume a frame step;
object-pool the crops and lights; cull lights to the view rectangle
(`Rect2.has_point`) and skip work for off-screen entities. Verify the cost by
measuring, not by reasoning — the BENCH line's `loop_ms` covers game logic and
submission only.

## Deliberately deferred

- **Seed collecting from the beds**: reaping a crop the player sowed does not yet
  put that plant's seed back into the store. Gathering in the wood **does** —
  `CropField.give_seed()` already has a caller there and the gate asserts the
  store moves by exactly one, so the bed pass extends a rule instead of writing
  one. Until it lands the beds only ever spend, `out of seeds` is a state the
  player answers by walking the road to the wood and gathering, and the store
  only ever grows from the wild half of the farm.
- **Palette-LUT day/night shader**: a per-pixel nearest-of-32 search over
  960x540 does not obviously fit the frame budget. Left as a measurement, not
  implemented. Measure before adopting; `CanvasModulate` is the current path.
- **47-tile water autotile set** for pond shores: ungenerated and unwired.
- **Real art**: hand-corrected tiles and the rest of the building kit. The 4
  directional walk rows are drawn now (`characters[0].rows` + `frame_px` in the
  manifest drive the loader, and the figure is palette-exact in a capture), but
  that drawing is generator output, not hand art. Every part the manifest now declares is
  stamped: 28 tiles and all 14 kit parts, including the patio's `floor_32x32`,
  `hearth_32x32`, the facade's two `window_32x32` cells, `barrel_32x32`, and
  the wood's `leaf_litter`/`leaf_litter_2` floor and `tree_dark_32x64`/`tree_bare_32x64`
  kinds — the litter and tree families are picked by
  `GameWorld.names_starting_with`, so
  a declared name cannot go unread, which is how "declared but unused" is
  made impossible rather than policed.
  growing the kit means drawing the part and stamping it, not adding a
  declaration that nothing reads. A grid-exact bitmap font for the
  readout is still open (~2.3k antialiased blend pixels remain). The gate posts
  already carry
  `lantern_post_32x64` art with their light anchored in the glass; `sign_post`
  is a bed sign and carries no light. Sowing, watering, harvesting, clearing
  beds and gathering wild seed are implemented and asserted by the gate; the
  plant, item, tree, litter and cursor art is still generator output.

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
- The west gate is one cell at `WEST_GATE` on the **road's own row** (`YARD_ROW`
  = 17 — the same row the cottage door and the patio already share), with a
  `fence_post_v` jamb above and below it. An opening on a side with no path is
  a gate left open for no reason, and this is the only way into the wood, so
  it gets the same jamb-and-lantern treatment the south gate gets. Measured at
  `--place 10,17 --facing left`: the vertical rail run stops at row 16 and
  resumes at row 18, and the cobbles run through the gap.
- **The map boundary lands on the gate cell, and the readout says so.** The
  farmstead owns `WEST_GATE` (16,17) — the opening is the paddock's door — and
  the wood owns everything west of it, including the one-cell approach at
  `WoodMap.APPROACH` (15,17). Measured at the same `--at`/`--phase`, five poses
  along the road and two working poses inside the trees: `--place 15,17` reads
  `wood` in the readout's legend band, and (16,17), (17,17), (18,17), the fallow
  plot (33,25) and the bed column (26,21) all read `farmstead` — that band is
  `AE=0` across all five, `AE=0` across the three wood poses too (the approach
  and the interior at both `--phase 0.1` and `--phase 0.9`), and **619 px**
  between any wood pose and any farmstead pose. So the boundary is the x=16
  column, the readout names it, and the line is that ground's own job list
  rather than a second list someone could keep in step: crossing the fence is
  where the verbs change, and the player can see which side they are on
  without counting tiles. `WoodMap.bounds`
  is deliberately `WOOD` **plus the apron to `WEST_GATE.x` and one row above
  and below** (`x 1..15, y 2..19`): the row the road runs on is where you stand
  to work the trees, and the self-test's gather pose and the capture pose both
  stood there while the map said "not here" — a bounds that covered only the
  art would make the wood refuse the only job it has. Claimed grass still
  offers nothing: `grows_wild` and `_is_soil` read the ground layer, not a map's
  rectangle, and a probe of that apron says what it is — (15,12) reads `grass_mid`
  and (15,17) reads the road's own `stone_shadow`. Claimed grass and claimed
  cobbles are neither soil nor a wild plant, so the ground would refuse there
  even if the map did not: the map's answer is a second wall in front of a rule
  that already keeps the apron quiet, not a replacement for it.
- The road to it reuses the **lane's own `path_stone`**, asked one way through
  `GameWorld.is_road(x, y)` (the frame answers it, because both the road's legs
  and the wood's floor have to ask the same question) and listed exactly once per
  cell as `world.road_cells`: the
  lane column at `GATE_X` (rows 17..30) plus the yard row from `ROAD_END`(2)
  up to but **not** including `GATE_X`, because that cell is the crossing both
  legs share and a list anything iterates as a set of cells has to be a set
  (measured with the old range: 35 entries, 34 cells). The route therefore
  spans x 2..22 on row 17 and down to row 30. A second stone tile for a
  second route reads as two roads; one cobbled line from the cottage door,
  west through the gate and into the trees is the route, and it is what the
  user's "where is the door?" asks for. Every declared cell is `path_stone`,
  the list has no duplicates, and the whole thing is flood-reachable from its
  own ends — the gate asserts all three, because a path that only *looks*
  walkable in a still is not. **Cobbles are not a route if something stands
  on them**: the user's "a sign blocks the west-side exit and there is no
  transition into the other area" is one bug, not two — the bed sign,
  `sign_post` (32x32, solid) at `BED_RECTS[0].position + (1,-1)` = **(18,17)**,
  sat in the only crossing on the row the west fence opens on. `tile_at("ground",
  ...)` still read `path_stone` there, so the tile/list/flood assertions all
  passed while the player could not move: solidity is not a ground tile, and
  no amount of tile-checking sees it. Fixed by moving the sign to
  `Vector2i(BED_RECTS[0].end.x, BED_RECTS[0].position.y)` = (21,18) — one cell
  east of the bed's FAR corner (`position.y` is the row away from the camera;
  larger rows are nearer the viewer), off the walking line — never by making
  signage walk-through: a prop you walk through is a decal. The gate now asks
  `world.open()` for
  **every** `road_cells` entry and names the first blocker, then walks the
  route with the actor's own `_walk`: from `GATE_X+1` — the patio boards
  beside the door, where the player's first step out of the house lands,
  while `GATE_X` itself is the lane's cobbles — west until inside `WOOD`,
  back east onto cobbles, and it asserts the walk actually stood in the
  gate cell (a walk that slipped around the fence found a different, unlit
  way). Measured before the fix, the solid-cell probe printed `18,17`.
- A sign is a **solid prop, so it stands beside the bed, not in front of the
  lane**, and that is proven in a capture: at `--place 24,17 --facing left`,
  cells (10,17), (16,17) and (18,17) are all `AE=0` against
  `assets/tiles/path_stone.png` — the cobbles run unbroken through the gate
  and the old sign cell is road again — while (21,18) draws the sign's own
  art at its exact counts (55 `#3C281C`, 268 `#A8794C`, 87 `#E9E2CF`) over
  grass, i.e. it is still in the world, just out of the way. The same framing
  at `--phase 0.9` keeps the door legible after dark, which is the mouth-lamp
  measurement already recorded below (`(16,17)` holds 45 of its 69 day value
  while the wood's road and the field fall to a third) — the sign move did not
  change it, and it is re-measured here because the framing changed.
- The self-check finds the wood's door **from the fence, not from a
  constant**: a cell on `YARD_ROW` whose two vertical neighbours carry a wall
  while it carries none is the opening, there must be **exactly one** (two
  holes on the road's row is a second gate with no road to it), and its
  jambs must be `fence_post_v` uprights rather than any wall. The road is
  then required to have cobbles on **both sides** of that cell, so a door
  that is not on the route, or lamps marking a fence the road never crosses,
  fails as itself instead of as a mystery "I can't get there". The wood's
  mouth lamps are counted **around** the door (`build_kit` `lantern_post_32x64`
  within two cells of it) rather than on a named row, because the authoring
  deliberately offsets them off the crossing row — a lamp is solid and its
  bounding rect marks the row it draws over as solid too, so a symmetric
  pair based on the crossing row walls the door it flanks. **A counted post is
  not a lit door**, so each lamp found is then asked for its glass in
  `world.light_anchors` (44px above the base, the same arithmetic `WoodMap._author_wood`
  writes): a prop whose light was dropped fails as "the wood's mouth lamps draw
  a post but light nothing" rather than leaving the door dark for the player
  with the gate still green. The scan reads the cell the tall art is **written
  to**, which for a 64px post is one row above the base `_stamp` was asked for,
  so the base has to be read back from the manifest's declared height before
  the glass is looked for — asking at the drawn cell failed with "…light nothing"
  on a layout that was correct (that off-by-one row was the first attempt).
- **A walk probe must start dead centre of a cell.** A position at
  `Grid.feet_px(cell)` sits on the baseline, and `px_cell` of a baseline reads
  the row below: a probe meant to test row 17 reported itself at (21,18) and
  "blocked" for the wrong reason. Use `cell * TILE + TILE * 0.5`.
- The wood is `WOOD := Rect2i(1, 2, 13, 16)` and its floor is a **ground
  tile** — `leaf_litter`, `leaf_litter_2`, phase picked by `_hash(x, y) %
  litter.size()` — stamped over the whole rect *including the row the road
  runs on*, with `GameWorld.is_road` asked first. Litter that stopped a row short of
  the cobbles left a band of grass between the path and the trees, and a
  player on the road was standing in the paddock while looking into the wood
  (the pair follows the soil-pair rule: same speckle rhythm, differ only by
  short erased spans, or the ground rules itself into lines).
- What stands in the wood is decided **before anything is stamped**: `WoodMap._author_wood`
  builds the `tree` list first (edge trunks every other row on both edges,
  back-row trunks at x 3,6,9,12 with one at `x + 1` on `near`, plus a hardcoded
  `grove` of five), then the hedges, then the understory, because a trunk in
  the middle of a forage row reads as a tree growing out of a garden and a
  plant one row in front of a trunk is invisible behind its canopy. Trunks
  inside the forage bounds block `open()` and there are ≥ 4 of them — asserted.
- The only hedges left in this build are the wood's **back row** and the stand
  around the monolith: a hedge that fills its cell is a wall only where the
  wood has an edge, and the row that used to run across `(2,4)..(14,4)` is
  the wood's floor now (a hedge with nothing behind it is a bush).
- The understory lattice is thinned by `_hash(x, y) % 4 == 0` and jittered by
  two more hash reads, skipped where a trunk stands one row south, and counted
  up **from the near edge** (`for y in range(near - 1, back - 1, -3)`) so the
  wood offers something the moment the player steps off the cobbles — an
  understory that starts halfway back is a plot to hunt for, which is the same
  complaint as a door that is hard to find. 17 plants: `plants=95` is the 78
  bed cells plus exactly `world.forage_cells`.
- The mouth lamps are two `lantern_post_32x64` at `FARMSTEAD.position.x - 1`,
  flanking the gate on the wood side, and **the south one stands a row further
  out than the north one** (`YARD_ROW - 1` and `YARD_ROW + 2`, not ±1): a
  64px post draws the row above its base, so based at `YARD_ROW + 1` it would
  stand in the cobbles and put its body over the road. Measured before the
  offset, `open(15,17)` was false and (15,16)/(15,18) were solid too, so
  column 15 could not be crossed at all. This is a model limit worth knowing:
  a cell is solid for the **whole bounding rect** of tall art, so a lamp
  flanking a one-cell gap cannot be placed symmetrically.
- The door is legible **after dark** because of those two lamps: their anchors
  are (496,500) and (496,596) — `Grid.feet_px(post) + (0,-44)`, the glass, not
  the middle of the prop. Measured at the same `--at`, day and night, at
  `--place 10,17 --facing left`: the gate cell (16,17) falls from mean 68.8
  by day to 45.3 at night (**ratio 0.66**) while the wood's own road at (12,17)
  and the far field fall to 22.5/22.8 (**0.33**). By day all three measure
  the same 68.8, which is what makes the ratio mean "lit" rather than "bright
  tile". A door you can only find by daylight is not a door.
- The wood's floor is proven tile-by-tile, not by eye: cell crops at
  `32x32+$((1152+cx*32))+$((536+cy*32))` (offsets from that run's own
  `capture:` line) compare `AE=0` against the art at (10,17) and (3,17)
  `path_stone`, (10,12) `leaf_litter`, (2,16) `leaf_litter_2` and (1,17)
  `leaf_litter`. The last one is on the road's row but west of `ROAD_END`,
  which is what "the litter covers the rect, the road is asked first" looks
  like. The litter reads darker than the paddock lawn in the same frame —
  that contrast, not a sign, is what says the ground under the trees is a
  different place.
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
  and a chimney stamped on the ridge row so its 64px art pierces the roof. It is
  a **facade**: there is no room behind the wall band to walk into, so the hearth
  and its deck are outdoors. An interior was considered and rejected - in this
  projection it would only shrink the wall band, and the camera could not show it.
- The work patio is a **run of `floor_32x32` ground tiles** against the
  cottage's south wall, east of the lane (x 23..26, row 17): never one wide tile
  (see the engine fact), never a prop (the ground layer is what the feet stand
  on, so the hearth and a worker on the boards sort above it instead of fighting
  the Y-sorted kit). One row tall because the wall foot is row 16 and the beds
  start at row 18; the run starts at `GATE_X + 1` so the lane's cobbles keep
  running unbroken to the door, and it stops at the wall's right corner. Planking
  has to touch a building: the first placement out in the grass straddled the
  paddock's west fence and left the fire outside the paddock. `layer_cells=1584`
  still holds, because the deck replaces ground cells.
- The hearth (`hearth_32x32`, `build_kit` layer, art under `props/`, solid)
  stands on the deck cell at the wall's near corner, so its 32px top edge meets
  the wall's bottom edge: a hearth built against the house is what this
  projection can show. Its `PointLight2D` is anchored **in the firebox** - 20px
  above the cell's base line, because the flame core is rows 9..15 of the 32px
  art - not at the middle of the object. The fire is three colours hottest at
  the core
  (`hearth_orange` → `harvest_gold` → `lantern_amber`) and the masonry is only
  a back plate, two jambs, a grate and a stone pad: the first 32px attempt was a
  full stone block with a fire drawn inside, which read as "a wall box with a
  small fire in a window" at game scale.
- A window is a **replacement for a wall cell**, exactly as the door is: `window_32x32`
  carries the wall's own planks and seam positions behind its frame, because
  glazing that drew only the glass would punch a hole in the facade and break
  the plank rhythm a wall run depends on. The glazing row is the **middle**
  wall row (`wall_rows[1]`), derived from the same list the wall rows come
  from: the top row is under the eave shadow, the bottom row carries the door
  and its threshold, and a corner cell carries the turn in the wall, where
  glazing reads as a hole at the end of the house. One window either side of
  the door column, so the facade is symmetric about it. The glass is one flat
  `ink` colour with a **diagonal** sheen and two `lantern_amber` pixels low in
  each lower pane: a filled pane of sky colour read as a blue panel, not glass
  (measured in an 8x review crop), and the amber is the same colour the
  `PointLight2D` uses, so the glass is the light source rather than a lamp drawn
  inside it. Proven at cell (20,15) in a day capture: 190 `ink`, 26
  `water_mid2`, 8 `lantern_amber`, 24 `chisel_hi` pixels - exactly the counts
   `assets/props/window_32x32.png` draws, which is what "unmodulated" means here.
   At night the glass is the **brightest** cell on the facade: mean grey 84, against
   33 two cells east (a wall cell with no light) and 15 in the far field, where
   those cells read 54/58/15 by day. The light lifts the pane *above* its own
   daylight value while everything outside its radius falls to the grade - that
   is the proof the light is in the glass and not painted into it.
   Measuring a cell by hand: crop `32x32+X+Y` with `X = 177 + cell.x*32`,
   `Y = -74 + cell.y*32` for the current 1890x1014 capture (the offsets come
   from the run's own `capture: world 0,0 is at png ...` line, never from a
   remembered value), and take the mean with `-colorspace Gray -resize 1x1!
   -depth 8 txt:-`: `%[fx.mean]` is not a usable token in this ImageMagick.
- `barrel_32x32` leans against the wall's **right corner** on the wall's own
  base row. A kept thing has to touch a building: the same prop in open ground
  reads as a boulder (a barrel at 32px is a brown cylinder with no context).
  Solid, because a prop walked through is a decal. It is also the only art
  that uses `lit_plank`, the one palette colour nothing else drew.
- The light pool's size is `min(MAX_LIGHTS, anchors + 1)`: one slot is reserved
  for the lamp the actor carries (`DayNight.follow(actor)`), so the pool is
  `pool=8` now that there are seven fixed anchors. That slot re-reads
  `_mover.position + _mover.lamp_glass()` every frame and is culled by the same
  test as everything else - one pool slot, no allocation, and the offset comes
  from the actor because which hand holds the glass follows the drawn row.
  `lights_lit` is the on-screen count *while the sky is dark*: the pool has a
  second gate, `darkness > 0.0`. A lantern does not burn at noon, and an
  enabled light lifts every pixel in its radius by ~5% even at `--phase 0.1`,
  which turned a whole capture into blends and made per-cell counts disagree with
  the art for reasons that had nothing to do with the art (measured: `ink` came
  back `#0e1013` and `lantern_amber` `#ffc360`). `lights_lit=5` in BENCH is the
  benchmark camera at night; a day capture's `lights_lit` is 0 by construction.
- A worker's 96px cell spans rows `cell.y - 3 .. cell.y`, so an actor standing
  on row 17 covers the wall rows 14..16. Per-cell colour counts on a wall row
  must pick a cell with nothing in front of it, or the actor's `ink` outline is
  counted as glass (measured: the window behind the worker read 199 `ink`
  pixels and 3 of the 26 sheen pixels, the unobstructed one read the exact
  art counts).
- A hearth light is proven by ratio, not by eye: same `--at`, same framing, a
  day and a night capture, and the mean grey of a 96x96 crop is compared
  (`-colorspace Gray -resize 1x1! -depth 8 txt:`, then parse the one value -
  `%[fx.mean]` is not a usable format here). Measured: night/day is **1.04** on
  the hearth cell (26,17), **0.35** two cells east, **0.34** in the far field.
  A lit cell keeps its brightness; the field falls to the grade.
- `--place 24,17 --facing down` is the patio framing: a worker on the boards
  with the fire at their right and the wall above it (that run's offset was
  `(177,-74)`; the same framing measured later came back `(177,-76)`, so read the
  offset off the run you are holding, as always). The hearth is in the capture
  at world `(832,544)`.
- The actor is proven in the render by **frame identity**, not by eye. Crop the
  capture at the actor's cell (`png x = cell.x*32 - 32 + offset.x`, `y = cell.y*32
  - 64 + offset.y`, 96x96) and compare it with every 96x96 cell of the walk
  sheet. Measured at `--place 12,12 --facing right`: the crop matches the `right`
  row and only that row, and the `down`/`left` captures match only their own
  rows - `--facing` really swaps the drawn art. 1977 opaque sheet pixels in the
  crop, 0 outside the palette.
- Which frame matched is the match with the **largest painted set**. A frame
  painting fewer pixels also "matches", because only its own pixels are checked:
  `right f0` (1977 px) and `right f3` (1897 px) both matched and the two differ
  at exactly 80 leg pixels, so the drawn frame is the 1977-px one. State the
  painted-set size next to a match or the claim is ambiguous.
- A walk cycle whose frames repeat is invisible in a contact sheet, so the
  **generator** asserts it: each row's 6 cells are hashed and a repeat fails the
  run. The first stride table (`STRIDE=(0 4 7 4 0 -4)`, `BOB=(0 -1 -2 -1 0 -1)`)
  made the `down` row's frames 0/4 and 1/3 byte-identical - 6 slots, 4 distinct
  pictures, and the walk stutters. `STRIDE=(1 4 7 -1 -4 -7)` / `BOB=(0 -1 -2 0
  -1 -2)` gives every frame a unique (split, drop) pair, and the body is lowest
  exactly where the legs are furthest apart. Verified: 24 cells, 24 distinct
  hashes.
- The gate asserts what a still cannot show (`FarmWork.self_test`): `turn_to`
  each row name puts the sprite on that row's frame band, four rows select four
  different bands, standing still holds frame 0, and `_advance_anim` steps all 6
  frames without repeating one. `_show_row` now also sets
  `frame = _dir_row * hframes`, so "the drawn frame belongs to the row that is
  showing" is an invariant of the node rather than an ordering accident - that is
  the defect the band assertion found.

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

- A change to what is planted is proven by a pair of captures at the same
  `--place`, `--at` and `--phase`: identical framing, so the two shots can be
  cropped at the same png coordinates and compared pixel-for-pixel with no world
  maths. Removing the last bed's measured `AE=0` on a crop of a planted bed (nothing
  else moved) while the fallow plot went from 51 distinct colours to 7 — crops
  gone, bare soil left. Use the colour count as well as `AE`: a smaller number
  of colours is what "the plants were removed" looks like.
- A capture whose window is larger than the 1536x1088 world comes back at
  `scale 1.000` with the world centred, so a crop is a whole number of world
  pixels and `AE` is exact. That is the framing to use for regression pairs;
  a cropped window still works but the offset goes negative.

- The dev readout is an opaque plate under a `Label`, inside its own
  `CanvasLayer`, and it needs **both** mechanisms. Measured before: at
  `--phase 0.9` the glyphs fell to `srgb(70,75,93)` because they were on the
  world canvas and took the night grade with the field, and their first glyph
  began at png (186,491) = world (9,12) because a world-canvas `Label` slides
  with the camera. Measured after: the plate's ink bbox is `x 14..489 y 14..105`
  whatever `--place`/`--facing` say, its frame is exactly the authored
  `stone_mid` ring (1148 px) plus the `night_base` ring (1140 px), and glyph
  cores are exactly `parchment` `#e9e2cf` at day **and** at night
  (`graded_glyphs=0` at both). Text colour is `self_modulate` +
  `palette_hex("parchment")`; never `text_modulate` (it does not exist here).
- Plate size is measured, not guessed. The theme's default label metrics draw
  16px glyph bands on a 26px pitch — four lines would need 528×120, half the
  base viewport. The HUD overrides `font_size` to 13, which measures 13px bands
  on a 21px pitch and a widest line of 455px, so the plate is
  `hud_panel_480x96.png`: text inset 8px, 25px clear of the right edge. The
  manifest declares those pixels and `AssetKit._build_ui()` asserts them; the
  plate is a `TextureRect` with `STRETCH_KEEP` at 1:1, positioned `(-8,-6)`
  relative to the label so it never stretches and the glyphs never touch the
  frame. If the readout grows a longer line, resize the plate in both places
  (generator `-size` + manifest `px`) rather than letting it clip.
- The readout prints **three lines always, and a fourth only when a key was
  refused** (`hud.gd` appends `"\n" + _work.status` when `not _work.status_ok`):
  the counters line (`fps/phase/sky word/lights/plants (stage)/player x,y`), then
  `map id + the key legend for that map`, then the pouch/store line, then the
  refusal. There is no placeholder on the fourth band — an idle run simply has an
  unused band, which is why the plate's declared height covers four.
- Band rows are measured, not assumed. In a plate crop (`480x96+12+12`) the
  glyph ink lands at plate rows **10..22, 32..43, 52..61** — a 20px pitch, 12-row
  bands — so the refusal line lands at rows ~72..85. The plate's `stone_mid`
  ring is `478x94+1+1` (1148 px, inner edge row 93), so a fourth line clears the
  frame by 8 rows and a **fifth** means growing the plate in both places first
  (generator `-size` + manifest `px`). Measured line widths inside the plate:
  line 1 spans x 10..457, the legend line `farmstead  J sow K water L reap ;
  uproot` is 248px of ink (`248x12+10+2` in its band) and the wood's
  `wood  G gather K water L reap ; uproot` is 241px (`241x10+9+2`), both starting
  at plate x≈10 with ~215px of headroom — that is the room a new map's id and
  job words get before the art has to move. A job name with a space in it would
  read as two entries in that line, so `GameWorld._check_maps` asserts every
  verb word is one word and the map id too.
- Proving the split in the readout: crop **the legend band** (`480x14+12+42` in
  the full capture) and compare. It is `AE=0` across five farmstead poses —
  the gate cell (16,17), the yard cell (17,17), east of the gate (18,17), the
  fallow plot (33,25), the bed column (26,21) — and `AE=0` across three wood
  poses — the approach (15,17), and the interior at `--phase 0.1` and at
  `--phase 0.9` — while any wood pose is **619 px** from any farmstead pose.
  So the boundary is the x=16 column, the line is that ground's job list rather
  than a re-drawing of it, and the wood's day/night pair is itself the proof
  that `self_modulate` keeps the glyphs out of the night grade the field falls
  into (a stronger claim than counting parchment px, and it needs no palette
  knowledge). Line 1 differs between two poses **only in its last field**
  (`player x,y`): the head of that band (x<380) is `AE=0` and the tail (x≥380)
  is 13 px. The pouch/store line is `AE=0` across the boundary — crossing a
  fence costs no seed and spends no flask, so those numbers must not move; if
  they ever did, that is a leak, not a display change.
- `tools/run.sh` fixes the window at `--resolution 960x540` unless `--fullscreen`
  is passed, and the window manager decides what that becomes: on this compositor
  a plain `--play` window now comes back **456x494** - smaller than the base, so
  `src/tools/screenshot_tool.gd` refuses to write it - while `--fullscreen` returns
  3840x2160 with world (0,0) at png (1152,536) at scale 1.000. Any per-cell
  measurement must take its offsets from the `capture: world 0,0 is at png ...`
  line that run printed, or it silently samples another cell - a crop offset from a
  different window size produced a confident wrong count twice. A `-crop` with an
  out-of-range offset does not error: it returns a partial tile, so a cell count
  that does not sum to 32x32 is the symptom of this mistake.
- A `CanvasLayer` is placed in **UI space**: `layer.offset` is in window pixels,
  not world ones, so the panel lands at png (12,12) whatever the camera does —
  that is what makes the readout camera-independent. Whether it covers the image
  or a letterbox bar depends on the window: measured at 1890x2046 the world
  begins at png (177,479) and the panel sits in the bar; measured at 1890x936
  the world begins at png (177,-76) and the panel sits over the grass. Its own
  pixels are identical in both (the authored rings, 1148 + 1140, and pure
  `parchment` glyphs), which is the whole point of the plate. Acceptable for a
  dev readout; if this ever becomes game UI, anchor it to the content rect
  instead of a fixed corner.
- The player's two panels live in that **same** layer and inherit its `(12,12)`
  offset, so `FarmUI.INV_AT = (0, 104)` and `HINT_AT = (0, 216)` are measured from
  that corner — one plate height (96) plus an 8px gutter — and the panels land at
  png (12,116) and (12,228) whatever the camera, the sky or `--place` says. Do not
  add window-size math to them: measured, the whole inventory panel is **byte-identical**
  (`AE=0`) between a day and a night capture at the same `--at`, so nothing in that
  column takes the night grade. Stacking is fixed; nothing in this UI is
  window-relative.
- The inventory panel (`inv_panel_216x100.png`) puts its numbers **under** the
  art: seed icons from `manifest["seeds"]["icon"]` at `INV_AT + (8, 8)` on a
  pitch of `frame_px.x + 8` (the pitch is the frame width plus an 8px gutter, so
  resizing the art moves the row by itself), the per-species count 4px under each
  icon, then the `stone_mid` rule the plate draws at row 52, and the pouch line
  (`pouch 3/3 wheat`) under that rule — the store's counts and the pouch's number
  are kept apart by the art, not by wording. Proven in a capture: at each of the
  five slots the pixels equal **that species'** `assets/seeds/seed_<id>_16x16.png`
  (0 mismatch over its 124 opaque px) and mismatch each other icon by exactly 12
  px — its accent colour — which is what shows the row really is five different
  drawings rather than one icon tinted five ways. The `hand_ring_24x24.png`'s
  188 opaque px match at `icon.position - (4, 4)` for exactly one slot, the one
  the pouch holds; the ring's ground is transparent so the icon stays readable
  under it. That move is the whole "switching seed is visible" affordance.
- The affordance panel answers in the **same colour as the cursor**:
  `FarmWork.hint_tint` is a palette name (`harvest_gold`/`rust_red`), and that
  string selects both the brackets' `modulate` and the plate texture
  (`_kit.ui_hint_panel[tint]`), so the two cannot be out of step. The plates
  differ **only** in the ring, so switching them changes the answer and nothing
  else. Measured at `--phase 0.1`: the panel's outer band is 0 px different from
  the authored `hint_panel_harvest_gold_216x100.png` (all 628 ring px exact);
  at `--phase 0.9` the same crop is 0 px different from `hint_panel_rust_red…`
  and exactly `#C14E46` (628 px). A capture of the panel *is* a check of the
  cursor's colour rule. **Compare the ring, not the whole plate**: at the wood's
  gather pose (`--place 6,17 --facing up --phase 0.9`) a whole-panel crop is
  261 px off `hint_panel_harvest_gold_216x100.png` and 401 off the rust one —
  the difference is the prompt text and the key glyph, which the authored art
  does not carry — while the accent count is 628 `#E9C155` and **0** `#C14E46`.
  The same pose at `--phase 0.1` is the mirror image: 628 `#C14E46`, 0 gold,
  which is the wood answering "the light" in the same colour the cursor uses.
- The key glyph goes in the **well the plate draws** (panel-local x 12..46,
  y 22..60, `night_base` + `ink`), so the key cell's size comes from art rather
  than from measuring a font: the glyph label sits at `HINT_AT + (24, 30)` and the
  prompt starts at `HINT_AT + (56, 30)`. Measured in three captures: the glyph's
  ink is inside the well every time (x 23..26 for `;`, 25..32 for `K`, 23..26
  for `J`; y 34..46), and the prompt's first ink pixel is at panel-local x=56 —
  clear of the well — every time. If a prompt line grows past 173px, resize the
  plates in the generator (`-size`) and the manifest (`px`) together.
- Four poses are worth re-shooting whenever the affordance changes, because each
  one puts a *different* verb under the cursor: `--place 33,25 --facing up --phase
  0.1` stands in the **fallow plot** (`BED_RECTS[5]` is x 33..38, y 23..25, so
  row 25 is its last row and facing up walks the ray onto empty tilled cells) and
  the panel says `J` + `sow that bed` in gold; `--place 26,21 --facing up --phase
  0.1` points at a plant that is neither ripe nor thirsty and says `;` + `clear it`
  in gold; the same place at `--phase 0.9` says `K` + `waits for the light` in rust;
  `--place 6,17 --facing up --phase 0.9` stands **on the cobbles outside the wood**
  with a wild plant under the cursor and says `G` + `gather its seed` in gold —
  measured 628 `#E9C155` ring px and 0 rust, prompt ink x 57..146, the glyph's ink
  x 25..31 inside the well. At `--phase 0.1` that same pose is refused in rust
  (628 `#C14E46`, 0 gold): the wood's crops are the night pair, so the wood is
  worked after dark. The `waits for …` line is the longest prompt in the game now
  (ink to x=164, still clear of the 173px limit) because it names the sky in the
  same words the sowing refusal uses — the panel (`_hint_word`) and the refusal
  (the `_do_sow` message) both call `FarmWork._wants_sky`, and a second wording
  of one rule reads as two rules.
  A test or screenshot that stands somewhere else is testing a different verb —
  this is also why `self_test()` walks one column along before it checks an
  empty-pouch state: the cell it just sowed is now a plant, so the pose has to
  move (`plot[1]`) or the "empty pouch" test would be testing plant verbs.
- The readout's `fps` field is the one value that can break a capture pair:
  the measured rate jitters an 8×9 glyph block inside the plate between runs,
  so under `--fixed-fps` the HUD prints the pinned timestep's rate instead
  (`HUD.PINNED_STEP` compared against the `delta` it is given). With that in
  place, two runs at the same `--at`/`--phase`/`--place` are **byte-identical**
  (`cmp` clean), which is what the "Runs are seeded" claim needs to stay true.
  Do not reintroduce a wall-clock or measured-rate value into the HUD text.

## Still open in the placeholder render

- Beds and the pond depend on the generator's ramps: `soil_tilled`/`soil_tilled_2`
  stay inside the mid soil ramp, water stays inside the mid water ramp. Any ramp
  edit that leaves that range re-appears as near-black stripes in the capture.
- The readout uses the theme's built-in font: glyph cores come back as pure
  `parchment`, edges as antialiased blends, so it is legible in a capture without
  being pixel-art type. A grid-exact bitmap font is not authored yet.
- The character is a drawn figure now: 4 rows × 6 frames, every cell distinct,
  palette-exact in the render (0 off-palette opaque pixels, 0 half-alpha edges).
  What is still open is craft, not structure: no separate idle pose (standing
  reuses stride frame 0), one pose per direction with no secondary action (no
  watering or reaping frames), and no shading beyond the three-tone ramp the
  palette allows. A real pass would draw those, not redraw the sheet's geometry.
