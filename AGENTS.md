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
tools/run.sh --play --capture /abs/a.png --at 60 --place 21,13 --facing up
tools/run.sh --play --fullscreen --capture /abs/ui.png --at 90 --phase 0.1 --place 21,13 --facing up
tools/run.sh --play --fullscreen --capture /abs/satchel.png --at 60 --inv   # with the satchel open
tools/run.sh --play --fullscreen --capture /abs/work.png --at 10 --place 21,13 --facing up --work
tools/run.sh --bench 40 --probe                        # layout probe, one line per area
```

`--map <id>` starts a review run in another area (`map=` in the game args);
without it a run always begins in the first registered area. `--walk door` holds the
key that area's own portal data says its door opens towards and lets go once the far
side is the world, which is the only way a headless run can show a crossing being
walked. `--phase 0..1` sets the day/night clock (`DayNight.phase`) so one frame can be
seen at day and at night without waiting through the 150 s cycle. `--at N` is a
frame index; captures run under `--fixed-fps 60` so frame N reaches the same
world state every time. `--place x,y --facing <row name>` stands the player
where a capture needs a worker and points them at something: a headless run has
no keyboard, so a shot that is meant to show the aim cursor has to say so. `--inv`
opens the satchel overlay for the shot: a still never presses Tab, so a capture
meant to show the inventory says so, through the same path (`FarmUI.set_open`) the
toggle key takes and only when asked, so every other run never draws it. `--work`
asks the shot to show the work pose: a still never presses a key, so a capture meant
to show the figure answering a verb says so, through the same forwarder the F key
takes (`FarmWork.review_work`), and the pose is the one-shot a landed verb takes —
pair it with an `--at` inside the first third of a second. `--probe`
(headless only, `tools/run.sh --bench 40 --probe`) prints one `PROBE-MAP` line per
area before the `BENCH` line: that area's own door, gate, the direction its door
opens, its `boundary_x`/`far_x`, its lamp count, how many beds, fallow cells and
wild plants it authored, and where its road starts and ends. Any question of the
form "where is this place's door?" is answered by running that line, not by
reading a map's constants or counting a picture: both areas are authored on their
own 0-based grid, so `(2,9)` and `(27,9)` are two different cells that are one
doorway, and only the probe says which is which.

**A still run always draws the sheet's frame 0.** `Actor._physics_process` takes
its idle branch when no key is held, and a headless run never holds one, so
`--facing right` selects the row and the frame stays 0. Two captures of the same
standing worker at different `--at` are therefore identical (measured: the 96x96
cell at `--at 60` and at `--at 75` differ at 0 px). The walk cycle itself is
asserted by the gate, never shown by a still.

**`--place` moves the actor, not the frame.** The camera is clamped to
`0..MAP_TILES*TILE` (`main.gd` sets the four `limit_*` bounds to one area's
own screen), so for a window larger than that screen (960x544) the whole
place is on screen whatever `--place` says: every fullscreen capture put
world cell (cx,cy) at png `(1440+cx*32, 808+cy*32)` and matched the declared
art at exact pixel counts, which is only possible if the mapping never moves.
Measured with the two poses far apart in the same area (`--place 2,9` and
`--place 20,13`): a region away from both actors and both aim rays (world
24..29 × 12..16) came back **AE=0** while the whole map region differed by
7016 px — the difference is the actor and the cursor, never the framing.
Two runs that differ only in `place=` are not a regression pair for anything
outside the actor's own cell and its reach, and panning is not a tool for
showing that two places are apart: a map always fits one viewport.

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
world comes back at `scale 1.000` centred; with the current 30x17 screen that is
`world 0,0 is at png 1440,808` (measured at 3840x2160), and
every crop is a whole number of world pixels.

**Every capture prints its own world→pixel mapping.** When the save succeeds
the screenshot tool prints
`capture: world 0,0 is at png X,Y scale S (world at png 0,0 = …)`, read from the
viewport's real canvas transform. `png = world * scale + offset`: pass **both**
numbers to the pixel probe you use for the shot (a scratch helper under
`/tmp/opencode`, not part of the repo), and multiply world coordinates by
`scale` before adding the offset. A window bigger than one area's screen shows
the whole screen at `scale 1.000`, centred, so a 3840x2160 capture puts world
(0,0) at png (1440,808) = ((3840-960)/2, (2160-544)/2). A smaller window crops
instead and the offset goes negative (`177 -74` for a 1890x1014 one) — `-trim`'s
bounding box says `+177+0` there, which is meaningless for a cropped view and
silently shifts every scan by ~4½ tile rows. Never reuse an offset from an
older shot.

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
project's fault. The run must print a `BENCH` line **and** two `TEST` lines:
`TEST sown watered reaped uprooted ok` (`FarmWork.self_test()`) and
`TEST satchel mirrors store pouch flask basket ok` (`FarmUI.self_test()`, which
runs after the farm check because its basket rows mirror the harvest that check
just made). Both live in the same `accepts("sow")` block of `main.gd`, so a
`map=wood` run still prints `TEST skipped` for both.

The bounded run is also the behaviour test: `FarmWork.self_test()` asserts the
farm rules listed under "Farm rules the gate enforces" and returns the failures
it found, which `main.gd` prints as `ERROR: farm self-test failed: …`. A
screenshot cannot show a rule, so this is where rules live.

Counters on the `BENCH` line are expectations, not diagnostics — check them
instead of assuming: **the counters count one area now**, because each area owns
its own layers and `plant_count()` filters plants by home. `layer_cells=480` is the
farmstead's ground layer and `plants=36` its planted cells (2 of its 3 beds of 6x3,
the fallow plot holding none); `--map wood` prints `layer_cells=510`, `plants=16`
(its understory, exactly its `forage_cells`), `start=wood` and `pouch=0`, because
`_fill_pouch` refuses to fill the hand on ground that does not sow. A layout change
moves only its own area's pair; the wood's litter and road replace ground cells
inside 510, which is why that stays put. `pouch=3 store=30` is the seed store after
the start-of-run fill (33 authored seeds, three spent into the hand — `store`
is `CropField.store_total()` and only moves through `take_seed`/`give_seed`, so a
verb that invents or drops a seed shows up here; a `map=wood` run prints the
unfilled `pouch=0 store=33`). `pool=6` is the light pool's size and it is **one
pool for the whole game**: `GameWorld.light_pool_size()` is
`min(MAX_LIGHTS, max(anchors over every area) + 1)` — the richest area's lamps
plus one reserved slot for the lamp the actor carries — so it reads 6 in **both**
areas, the wood's four slots sit idle rather than the pool shrinking, and
`DayNight` never allocates at a crossing because it re-points the slots it already
owns (`assert(anchors.size() < _lights.size())` is what fails if a place ever
grows more lamps than the pool). So `pool` moves only when the area with the most
lamps changes, while `lights_lit=6` is how many of them fall in the benchmark
camera at night (**the camera follows the player, so a placed run prints its
own count. Measured on the current screen: the farmstead's own spawn → 6,
`--place 2,9` (the paddock's door) → 5, `--place 20,13` (a bed) → 4, and a
`map=wood` run → 3, which is the wood's two mouth lamps plus the carried one.
Judge a placed run's count against where that camera sits, never against this
line**); `dry`/`asleep` count the plants that are thirsty and that are asleep
under that sky. `maps=2 start=farmstead` says the registry has two areas and which
one a run begins in (the first registered): a third map would print `maps=3`, and
a reorder that made the wood the start would print `start=wood` and change what
`_fill_pouch` and the spawn do — that pairing is the reason both numbers are
printed together. `plants`, `lights_lit` and `asleep` went up when the wood and
its two mouth lamps landed, so a change in any of them means the layout, the
stand or the store rule changed. `BENCH` is printed **before** `self_test()`
runs, so these values describe the start of a run: the self-test's own gather
(which adds one seed to `store_total`) never moves them.

`probe=1` prints one `PROBE-MAP` line per area **before** `BENCH`, straight from
what each map authored (`door_cell`, `gateway_cell`, `exit_dir_toward`,
`boundary_x`, `far_x`, the lamp/bed/fallow/forage/road lists and the road's own
ends) — the current map's numbers are what the `BENCH` line's counters add up,
per area, so a place that stopped being authored shows as a zero in its own
row rather than as a smaller total nobody would notice. The line's neighbour
name comes out of the registry, as it does in the self-test, so a renamed area
still prints its own door. Read `door`/`gate` as the same doorway twice: each
area names only its own cell of it.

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
- A `stamp(...)` asked for a tile the manifest does not declare prints
  `WARNING: no such tile in the manifest: <layer>/<name>` and **keeps running**.
  `tools/check.sh` filters `ERROR:`, not `WARNING:`, so an invented name - here
  `grass_base`, `grass_mid`, `grass_patch` - left both screens with an empty
  ground layer and still printed `BENCH` and `TEST ... ok`. Grep the gate log
  for `no such tile` as well as the error filter, and sanity-check `layer_cells`
  against the screen size, not against a remembered number.
- The frame's own rule for shared ground: `MapArea.draw_ground_base()` lays the
  manifest's `names_starting_with("ground", "grass_")` phases over the whole
  screen, and both areas call it first. A map may not name a grass tile: two
  copies of that rule were what made the two areas disagree about their ground.
- Comments in this project are a tab then `#`, no space (`^\t#` everywhere in
  HEAD). Inserting `\t# ` by habit drifts 300 lines from the file's style; the
  308 lines this session added had to be normalised back with one regex.
- `python3` `re.sub` replacement strings are **not raw by default**: `\2` in a
  non-raw string is octal 2 - a literal `chr(2)` - and Godot answers the resulting
  syntax error as `Could not parse global class "GameWorld"`, pointing nowhere.
  When a script aborts mid-way, remember `read_text`/`write_text` at the end:
  nothing before the abort was written, so re-apply the whole batch.
- `magick compare -metric AE` writes the metric to **stderr**, so a helper that
  reads only stdout reports `(err)`/empty for every pair; take `stdout or stderr`
  and parse the first token. `%[fx.mean]` also comes back empty for some
  crops - use `-colorspace Gray -resize 1x1! -depth 8 txt:-` and parse the one
  value.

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
  64, so the cell is 32x64, and the tile sheet is 30 parts at **6** columns =
  5 rows (`tiles_sheet_192x320.png`), while the 14-part kit at 7 columns is
  `build_kit_sheet_224x128.png`; the filename stays a geometry assertion the
  loader checks. The column count moves with the part list, and the part count
  is a multiple of it so the contact sheet has no ragged last row - which is
  where a reviewer compares the baselines of the tall parts against each other.
  Growing the tile set (the two `fence_outside_*` faces) moved the column count
  from 7 to 6 and the sheet name with it: a sheet whose name disagrees with its
  pixels is the symptom, so rename the file and the doc line together.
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
  once. Layout probes still passed (the fence rails along the ring's own row
  read continuous `worked_wood` with `timber_mid` at each tile centre), because only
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
- **A map is its own file, on its own grid.** `src/game/map_area.gd` declares
  what a place is: `id`, `verbs` (the job *names* this ground answers to), `spawn`,
  `far_side` (which half of the shared fence this screen draws), and the door it
  declares with `join_edge(cell, other_id)` / `join(from, other, at)` — "this cell
  of my own screen moves you to that map, standing on that cell of theirs". There
  is no `bounds`: a map *is* `Grid.MAP_TILES`, so a place cannot be a rectangle
  inside another place. Verbs are names, never key codes: `FarmWork` alone maps a
  name to a key, so a new map cannot invent a new binding. `src/game/paddock_map.gd`
  (`farmstead`: sow/water/reap/uproot, spawn at `SPAWN` = the lane's own end under
  the house's door) and `src/game/wood_map.gd` (`wood`: gather/water/reap/uproot,
  spawn at `APPROACH` = one cell inside its own wall, on the road, facing the way
  it came in) are the two areas; each owns its own layout authoring (`lay_out`
  calling its own `_author_*` passes, then `_check_own_geometry`) and its own
  rules, and nothing in them knows the other's name. `GameWorld` is the **shared
  frame and a registry**: the map list, `current`, the transition (`enter`,
  `transitioning`, `_draw_only`, `_complete`), the sky and the actor it is
  attached to, and helpers a map calls through (`stamp`, `clear_ground`,
  `hash_xy`, `names_starting_with`, `layer_config`). **First registered map =
  where a run starts**, and one doorway is named by each side's own cell —
  that contract belongs to `MapArea`'s docstring, and
  `GameWorld._check_maps` + `_doors_are_two_sided` assert it (a door whose
  neighbour's derived cell is not that map's own `door_cell()`, a door on a cell
  that is not open, or an area with no lamp at its own mouth fails at build
  time, before the first frame).
- `src/game/grid.gd` is the single source of spatial constants: tile 32, actor
  cell 96 (3 tiles), base viewport 960x540 (deliberately not tile-aligned), and
  **`MAP_TILES` 30x17 - one screen, one area.** There is no shared world rectangle:
  every area is authored in its own 0-based grid, so the only spatial gate is
  `Grid.in_map(cell)`; the wall between two screens is one declaration read two
  ways — `BOUNDARY_X = 1` is the half the *starting* area draws and
  `FAR_BOUNDARY_X = MAP_TILES.x - BOUNDARY_X - 1` (= 28) is the other area's half
  of the same fence, both on `BOUNDARY_ROW = 9`, with `BOUNDARY_TOP`/`BOUNDARY_BOTTOM`
  the untended band every map's own ring stops short of. Which side of a picture
  that wall is on is not a coordinate: it is `MapArea.far_side`, read through
  `boundary_x()`/`far_x()`, which is why `draw_boundary()` takes no parameter
  and a face cannot be drawn on the wrong side. A whole map always
  fits the base viewport, so `--place` can never move the frame: panning is not a
  tool for showing that two places are apart. Y-sort is enabled on the one `Stage`
  container only, and the sort key is the sprite baseline (feet), not the node origin.
  `Grid.stand_cell(feet)` is the cell the player is *on* (the body centre, one row
  above the baseline `px_cell` reads); the map gate asks that, not `Actor.cell()`,
  because a 96px cell spans four rows and the feet decide which one.
- Tall art lives on the 32px grid: `texture_region_size` is the full PNG size and
  the tile is written from `cell - Vector2i(0, rows - 1)` to keep its base on the
  ground line (`MapArea.stamp()` → `GameWorld.stamp()` does that arithmetic; a map
  calls it, and it writes `solid`/`blockers` on that map's own layer, because
  solidity is per-area now too — `world.open(cell)` is `current.open(cell)`).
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
- `PaddockMap.FALLOW_BEDS = 1` leaves the last bed tilled and empty and exports it
  as that map's `fallow_cells` (18 of them, read back through
  `world.fallow_cells()` = `current.fallow_cells`), so the sowing rules have
  ground to demonstrate on whatever pose the player happens to be standing in.
- A harvest's contents come from the manifest, never from the verb: night crops
  yield hash-picked items (`tooth`/`rune`/`bone`) drawn from the harvest sheet;
  day crops yield their own head, laid on its side (`rotation = PI * 0.5`) as a
  pooled drop sprite that fades over `DROP_SECONDS` (2.5 s) instead of blinking
  off. `CropField.has_item()` proves a yielded name has art behind it.
- **Wildness is manifest data**, not a cell list: every species carries
  `wild: true/false`, and the two marked wild are the night pair.
  `WoodMap._author_stands`/`_author_understory` list the cells they grow in (that
  map's `forage_cells`, 16 of them), `main.gd` fills them through
  `CropField.plant_wild` at an established stage, and `world.grows_wild(cell)`
  reads the **ground layer of the area that is current** — the floor is
  `leaf_litter` there — never a map's rectangle. `world.forage_cells()` is
  `current.forage_cells`, so "can I gather from where I am?" cannot be answered
  about a place that is not on screen. The gate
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
  **in or on the bank of** a water tile refills it free (`_fill_flask` reads
  `world.tile_at("water", actor.cell())` and accepts a `water*` or a `shore_water_*`
  tile) — water is a place you walk to, and the shore is where you can drink.
- **Sowing costs a seed** from a store the player can see. `manifest["seeds"]`
  declares `stock` per species (33 in total — deliberately less than the 36 cells
  the paddock's two planted beds hold, so `out of seeds` is a state the player
  will reach) and `pouch_cap` (3, next to the counts it must not be confused
  with, because "the pouch is full" and "the store is empty" are different
  news). `CropField.take_seed`/`give_seed` are the only moves, `store_total()` is
  on the BENCH line, and `FarmWork.pick_seed` is the only path that spends into
  the hand — the number keys and the start-of-run fill both go through it, because
  a second path would be a second rule. Switching kind returns what the pouch held
  to the store (`pick_seed(other)` is one verb, not two), and a sowing the sky
  **refuses** costs nothing: the seed leaves the pouch only when the ground took
  it, so misreading the sky does not also spend the seed. All four are asserted
  (`store_total` unchanged by a sow/refusal, a refusal that plants and a refusal
  that spends both fail the gate).
- **The context key (`F`) is a forwarder, so the gate asserts it can neither
  bypass nor invent a cost** — the same pose, the same panel, and `F` spends
  exactly what the offered key spends, in three places: (1) at the map's own
  spawn, where the ground below offers no key, `F` refuses and flask, store and
  pouch all stay put; (2) on a ripe wild plant the wood's sky refuses by day, the
  named gather key spends nothing and `F` spends nothing either — a forwarder
  cannot be a bypass; (3) back under the night sky, where the panel offers water
  in gold over the gathered plant, `F` waters it and costs exactly the one flask
  charge the water key charges. The success half (3) is what proves `F` does the
  offering's work, not just its refusals.
- Verbs act along the facing ray: the first plant within `REACH` (3) steps, else
  the first empty tilled cell, and `_is_soil()` reads that back from the ground
  layer of the current area instead of copying the bed layout. One press per action
  (key-edge detection); `J/K/L/;G` are sow/water/reap/uproot/gather and the number
  keys (read from `manifest["seeds"]["hand_keys"]`, not hardcoded) pick the seed
  in hand. The five verb keys live in one `_keys` table that the press handler and
  the readout's legend read from, so a legend naming `J` cannot name a key this
  build would not accept — asserted by `seed_key(day_kind)` round-tripping the
  manifest string. The hint panel's glyph is a different fact: the context key,
  whatever job is offered (the next bullet).
- **`F` is the context key and `Tab`/`I` the satchel, both appended after the
  seed keys and apart from the verbs.** `KEY_CONTEXT` (`F`) is pushed onto `_keys`
  *last* and is deliberately not in `_key_of_verb`, so it answers to no job and
  the legend never names it; `VERB_CHARS` is not extended either, so `F` names no
  job. The panel's glyph well does print it, though: `context_glyph()` returns
  `CONTEXT_CHAR` (`"F"`, build-time-asserted equal to `KEY_CONTEXT`) whenever a job
  is offered and `""` when none is, so the panel answers "which key do I press now"
  with one letter whatever the job while the offered key stays internal. A
  build-time `assert(not _seed_key.has(KEY_CONTEXT))`
  fails if a manifest ever hands out `F` as a seed key, so the one key two things
  answer to is caught at load, not at play. `_press` forwards `F` to
  `_press_context()`, which runs the *same* `_press(_hint_code)` the offered key
  would — the context key decides nothing, so a refusal, a cost or a yield is
  whatever the offered verb makes it — and refuses with "nothing to do here" when
  the panel offers no key. `Tab`/`I` (`FarmUI.TOGGLE_KEYS`) toggle the satchel
  overlay, edge-detected and refused mid-crossing like every other input. Its
  three cost-equivalence asserts are under "Farm rules the gate enforces".
- **A map owns its verbs.** `MapArea.verbs` is a list of job *names* that ground
  answers to — the farmstead has `sow/water/reap/uproot`, the wood
  `gather/water/reap/uproot` — and `FarmWork._verb_open(verb)` is the only
  reader, checked before the aim ray is walked. The two lists share three names
  because those three jobs belong to any ground with plants in it: the wood's
  understory is planted through `CropField.plant_wild`, so a thirsty plant there
  can be watered, a ripe one cut, and any of them cleared (`uproot` is the one
  unconditional verb by rule). Only the verbs that read the *kind* of ground
  differ: sowing needs tilled soil, gathering needs a wild plant. The refusal is
  a third kind of news, worded differently from the sky's (`"%s does not %s
  here: this ground works %s"`, naming the map id and what it does offer) and
  from the store's (`out of seeds`), so the player learns which of the three
  they are answering. A map-level answer is deliberate: a per-cell
  `verb_allowed` hook reads as "broken for that plant", which is not the fact —
  beds are the only tilled ground and the wood the only wild ground, so *where
  the player stands* already decides it. Asserted at two silent poses (the
  wood's `APPROACH` on its own road, the paddock's fallow bed): the other area's
  key must spend nothing (hand, flask, store, plants), must name that ground and
  that job in the status line, and must not be what the panel offers — and the
  readout's legend is parsed back out of `verb_legend()` and checked against
  `here.verbs`, not re-derived by the test.
- The map is asked at `Grid.stand_cell(actor.position)` — the cell the **feet**
  are on (`px_cell(foot + (0,-1))`), never `Actor.cell()`, because a 96px cell
  spans four rows. Measured with the wrong question: a pose whose feet were on
  the wood's worked row (`BOUNDARY_ROW` = 9) reported `cell()` as row 10, inside
  the trees and off the cobbles, so `gather` failed with "no ripe wild plant in
  reach" while the same pose worked in the render at `--place 25,9 --facing up`.
  A test written against `cell()` and a game that reads the feet is one bug that
  looks like another — and the self-test now takes its gather pose by walking
  back off the cobbles cell by cell (`forage_cell + (0, back_step)`, asking
  `world.open` and `_find_target`) instead of naming a row, so the pose cannot
  go stale when a layout moves.
- A map's own grid is the ground you **stand on to work it**, so the walking
  line is part of the layout, not an afterthought: `WoodMap.STAND` deliberately
  stops one column short of `boundary_x()` (the wood may not grow over its own
  gate) and its `road_cells` run from the gateway to where the far edge's trunks
  stand, with `_check_road` requiring cobbles under both sides of the opening.
  Ground outside the stand is the untended band and offers nothing, because
  `grows_wild` and `_is_soil` read the **ground layer**, not a rectangle:
  `--place`d onto `grass_mid` the ground refuses `sow` and `gather` alike.
  `GameWorld._check_maps` requires every area's door cell to be open and to name
  a neighbour whose own door is the derived cell, and `_doors_are_two_sided`
  proves both sides agree; `main.gd` starts a run in the **first** registered
  map and `_fill_pouch` refuses to fill the hand unless that map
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
  that drawing is generator output, not hand art. Every tile the manifest now declares
  is stamped: all 44 — 9 `ground`, 10 `water`, 11 `walls`, 14 `build_kit` — including
  the patio's `floor_32x32`, `hearth_32x32`, the facade's two `window_32x32` cells,
  `barrel_32x32`, and the wood's `leaf_litter`/`leaf_litter_2` floor and
  `tree_dark_32x64`/`tree_bare_32x64` kinds — the litter, tree, fence-face and shore
  families are picked by `GameWorld.names_starting_with`, so a declared name cannot
  go unread, which is how "declared but unused" is made impossible rather than
  policed: growing the kit means drawing the part and stamping it, not adding a
  declaration that nothing reads. A grid-exact bitmap font for the readout is still
  open (~2.3k antialiased blend pixels remain). The gate posts
  already carry
  `lantern_post_32x64` art with their light anchored in the glass; `sign_post`
  is a bed sign and carries no light. Sowing, watering, harvesting, clearing
  beds and gathering wild seed are implemented and asserted by the gate; the
  plant, item, tree, litter and cursor art is still generator output.

## Two screens, one at a time (probed in a capture - keep these)

- Each area is its own screen: 30x17 tiles (960x544 px), authored from 0,0. The
  farmstead's boundary is its `x=1` column (`Grid.BOUNDARY_X`), the wood reads
  the same fence as its `x=28` (`Grid.FAR_BOUNDARY_X`), and the door is one cell
  on `BOUNDARY_ROW` = 9 — `(2,9)` from the farmstead, `(27,9)` from the wood,
  with the gateway cell on the boundary itself (`(1,9)` / `(28,9)`). The door
  opens **left** out of the farmstead and **right** out of the wood, which is
  `MapArea.exit_dir_toward` read from each side's own `boundary_x`, never a
  hand-typed direction. Crossing means standing on your own door and walking
  out: no key, no portal table to keep in step, and `world.enter()` asserts
  the arrival is the far area's own door.
- **Drawing is a separate act from binding.** `GameWorld._draw_only(area)` is the
  one rule for which area is on screen, called at build, at `map=`, and at the
  middle of every crossing. Measured with only the binding in place, a
  `--map wood` run's map region was **AE=2550** against the farmstead's (0.5%
  of the screen: 519 identical pixels at the four points sampled) while its
  BENCH line said `plants=15 start=wood` — logic moved, render did not. The
  two areas as they are now differ by **AE=50162** at day and **27750** at
  night over the same region: that is what two honestly different screens look
  like, so a pair that differs by a few thousand is this bug and not a subtle
  art difference.
- **A crossing is proven by one run of frames, not two runs.** `--walk door`
  holds the direction the current area's own portal data says its door opens,
  and `main.gd` releases it once `world.current` changed. Farmstead → wood
  (`--place 4,9 --walk door --phase 0.5 --at 12,20,28,34,40,44,48,56`): the
  whole-screen mean grey runs 71, 71, 71, 58, 38, 23, **5** (67 of 68 sampled
  rows darker than 8 — the screen is black at frame 48), then 25; the readout's
  legend band is AE=0 against the farmstead's through frame 48 and AE=0 against
  the wood's at frame 56. Wood → farmstead (`--map wood --place 25,9 --walk
  door --at 12,34,48,60`): 61, 49, **4**, then 46 with the farmstead's band.
  So the swap is under the dark, the panel changes on the same frame, and the
  walk stops there. The band is the per-frame area test: it is AE=0 between
  day and night (proven separately), so it reports which area the run is in
  and nothing else.
- **The fade is deterministic, cheap, and the only thing that hides the swap.**
  `src/game/fade.gd` (`TransitionFade`) is a full-screen `CanvasLayer` at
  `z_index = 100` — above the Y-sorted stage, below the HUD's layer — whose
  colour ramps ink → ink (alpha 0 → 1 → 0) over `SECONDS = 0.7` from `delta`
  in `GameWorld._process`. It allocates nothing per frame and is not
  world-anchored, so the letterboxing and the readout's plate are unaffected;
  the black band at frame 48 above is the rule working, not a bug.
  `world.transitioning()` is true for the whole fade: input, walking and the
  verbs are gated on it, which is why the walk ends at the door instead of
  straddling two areas.
- **Nothing is unloaded at a crossing.** Each area keeps its own tile layers,
  solid grid and plants, and `CropField` is deliberately **one** seed store and
  plant table for both maps — a record carries the home map it was planted in
  and `plant_count()` filters by it — because a shared farm store, a shared
  pouch and the player's own hands must survive the door. Measured: the pouch
  / store / flask / basket window of the readout is **AE=0** across a crossing,
  while the legend band above it changes (619 px): the numbers that must not
  move do not move, and the ones that must do.
- **`--map <id>` runs skip the self-test out loud**: `TEST skipped: <id> does
  not sow, the bed rules need paddock ground`. A review run that starts in the
  wood has no fallow plot to answer with, and printing that as a failure would
  be a false alarm; the gate's own run starts in the farmstead and still has
  to print `TEST sown watered reaped uprooted ok`. `start=` on the BENCH line
  is `world.current.id`, so a `map=` run reports the area it actually stands
  in (the skipped run prints `maps=2 start=wood`).
- Proved per side, unmodulated: a whole cell of the farmstead's jamb at (1,8)
  matches `walls/fence_post_v` at **0 of 399** opaque px while the wood's jamb
  at (28,8) matches `walls/fence_outside_post_v` at **0 of 530** (and each
  mismatches the other's art: 306 and 175) — the two faces of the boundary
  are the same wall seen from opposite kinds of ground. The gateway cell reads
  `path_stone` at **AE=0** on both screens at day (1024 of 1024 px at
  (1,9) and at (28,9)). Ask such a claim at the art's opaque px: a 32x32
  cell crop also contains the ground under it, so a whole-cell AE of ~190
  says nothing either way.
- A run's ground layer for an area with no fence line at all: 480 cells for the
  farmstead, 510 for the wood. Those are the current `layer_cells` values — the
  old 1584 belongs to the single-world layout and means nothing now.

## Layout rules the render now satisfies (probed in a capture — keep them)

- A fence is only a fence if the rails continue through **every** tile of the
  run, so `fence_segment`, `fence_segment_v`, `fence_post` and `fence_post_v`
  all draw their rails and a post adds the upright on top. Measured on the
  current screen (`--phase 0.1`, offsets `(1440,808)`): `fence_segment` is exact
  at 1024 of its 1024 opaque px at (3,15), (8,15), (12,15), (16,15), (20,15),
  (26,15) along the ring's near run, and `fence_segment_v` at 256 of 256 at
  (1,3), (1,5), (1,12), (1,14) up this map's own boundary column and at
  (28,3), (28,7), (28,12) up its plain far side. The one ring cell that does
  not read clean is (15,1) — 646 of 1024, and the missing pixels are the roof's
  own shingle colour: the house stands in front of that stretch, which is what
  a building in front of a fence looks like. Ask the rail line, not a whole cell.
- Which uprights go where is one expression, used in two places: `PaddockMap._author_fence`
  puts a vertical post where `(row - RING.position.y) % 5 == 0` along the plain side
  column, and `MapArea.draw_boundary` applies the same rule (`along % 5 == 0`, plus
  the run's own last cell) to the shared wall — so uprights land at rows 1, 6, 11 on
  every vertical run. Measured: 399/399 at (1,6) and (1,11) up this map's boundary
  column and at (28,6), (28,11) up its plain side; the same cells read
  `fence_outside_post_v` at 530/530 on the wood's own screen, and asking the other
  face there comes back 224 of 399 — the face is visible, not decorative. The four
  corners take `fence_post` (both axes) at 527/527 on this screen: `draw_boundary`
  skips a cell the ring already drew, so a corner keeps the ring's upright. Two rails
  with only corner posts read as a wire strung across the paddock. The door gets a
  jamb pair above and below it, and `MapArea._check_boundary` asserts both jambs
  are `ends_with("post_v")` rather than any wall.
- **One door per wall, and it is the one this map declared.** `boundary_openings`
  counts the cells on `boundary_line()` with no wall on them; `_check_boundary`
  requires exactly one, requires it to equal `gateway_cell()`, and then asks each
  side for cobbles and an open cell at `door - out * back` for `back` in −1, 0,
  1 — the opening, the standing cell, the cell behind it. More than one hole is a
  second gate with no path to it; a hole that is not the declared door is a wall
  the player walks through without crossing a threshold. Measured: the farmstead's
  own wall column carries a gap only at (1,9), and the wood's only at (28,9).
- The gate is one cell on the row **both sides already use** — `Grid.BOUNDARY_ROW`
  = 9, which is where the farmstead's lane and the wood's road are the same
  line — so both sides of the door have cobbles under them and the crossing is a
  walk, never a jump. The two halves of the route meet at the wall rather than
  short of it: the lane runs from `LANE_FROM` (17) west to `boundary_x()` (1) and
  the road starts on `boundary_x()` (28) of the other grid. Measured: `path_stone`
  at 1024 of its 1024 opaque px at (1,9), (9,9), (16,9), (17,9) and the leg cell
  (17,8) on one screen, and at (28,9), (20,9), (10,9), (3,9) on the other, at the
  same `--at` — the gateway reads `path_stone` at **AE=0** between the two captures
  at day, which is what "one threshold" looks like in pixels.
- **A walk probe must start dead centre of a cell.** A position at `Grid.feet_px(cell)`
  sits on the baseline, and `px_cell` of a baseline reads the row below: a probe
  meant to test row 9 reported itself at (17,8) and "blocked" for the wrong reason.
  Use `cell * TILE + TILE * 0.5`. The same trap bit the tile probes: `SPAWN` is
  (17,9), and a worker there covers rows 6..9 of columns 15..19, so (17,8) read as
  the actor's own colours until it was measured in a run placed at (10,9).
- **The road is one line, listed once, and walkable.** `road_cells` is per area
  now: 18 cells for the farmstead (x 1..17 on row 9 plus the one-cell leg that
  joins the deck to the lane at (17,8)) and 26 for the wood (x 3..28 on the same
  far end at `_road_far_x()` = `far_x() + 2`). The `--probe` line prints both
  counts and their ends (`road=18 … road_last=(17, 8)`, `road=26 … road_first=(3, 9)`).
  `_check_road` requires the list to be a set (the old range gave 35 entries for 34
  cells), requires `path_stone` under every entry, requires `world.open()` for
  every entry and names the first blocker, then flood-fills from the list's own
  first cell. A path that only *looks* walkable in a still is not a path.
- **Cobbles are not a route if something stands on them.** The bed sign,
  `sign_post` (32x32, solid), sat in the only crossing on the row the west fence
  opens on — the user's "a sign blocks the exit and there is no way into the other
  area" is one bug, not two. `tile_at("ground", …)` still read `path_stone` there,
  so the tile/list/flood checks all passed while the player could not move: solidity
  is not a ground tile, and no amount of tile-checking sees it. It is now authored
  as `Vector2i(BED_RECTS[0].end.x, BED_RECTS[0].position.y)` = **(9,12)** — one cell
  east of the bed's FAR corner (`position.y` is the row away from the camera; larger
  rows are nearer the viewer), off the walking line — never by making signage
  walk-through: a prop you walk through is a decal. Measured in a day capture: (9,9)
  is `path_stone` at 1024 of 1024 while (9,12) matches `sign_post` at 410 of its
  426 opaque px — the 16 that do not are a crop's leaves standing in front of it.
- A sign, a barrel, a hearth, a lamp post and a tree are **solid**, and a solid
  prop stands beside the walking line rather than in it. That is why
  `WoodMap.STAND_WEST` is `far_x() + 1` (the wood may not grow over its own gate)
  and why the mouth lamps are based off the crossing row rather than on it.
- The cottage is 3 wall rows + 2 roof rows with gables that carry both roof rows
  and a chimney stamped on the ridge row so its 64px art pierces the roof. Every
  row is derived from `COTTAGE.size.y`, so making the house taller is one constant
  change: `COTTAGE := Rect2i(15, 4, 8, 3)` gives wall rows 4..6, an eave row at 3
  and a ridge row at 2, with the door column at `COTTAGE.position.x + 3` = 18.
  Measured: `wall_straight` exact at (21,4), (21,5), (21,6), `wall_corner_right`
  exact at (22,5), `roof_ridge` exact at (20,2) and `roof_eave` exact at (20,3).
  It is a **facade**: there is no room behind the wall band to walk into — in this
  projection it would only shrink the band, and the camera could not show it — so
  the hearth and its deck are outdoors.
- **The work patio is a run of `floor_32x32` ground tiles** against the cottage's
  south foot (`PORCH := Rect2i(16, 7, 3, 1)`, boards x 16..18 on row 7): never one
  wide tile (see the engine fact), never a prop — the ground layer is what the feet
  stand on, so the hearth and a worker on the boards sort above it instead of fighting
  the Y-sorted kit. One row tall because the wall foot is row 6 and the beds start
  at row 12. Measured exact at (16,7), (17,7), (18,7); (15,7) is not decking, it is
  the hearth. The deck replaces ground cells, which is why `layer_cells=480` (30×17
  less the pond's 30 cleared cells) does not move when it is added.
- The hearth (`hearth_32x32`, `build_kit` layer, solid) stands at
  `HEARTH := Vector2i(PORCH.position.x - 1, PORCH.position.y)` = **(15,7)**, the
  deck's far end against the wall's corner, so its 32px top edge meets the wall's
  bottom edge: a hearth built against the house is what this projection can show.
  Measured exact at 984 of its 984 opaque px. Its `PointLight2D` is anchored
  **in the firebox** — 20px above the cell's base line, because the flame core is
  rows 9..15 of the 32px art — not at the middle of the object. Proven by ratio at
  the same `--at`, day and night: the hearth cell reads 91 by day and 107 after
  dark (**1.18**), the deck two cells east 93 → 67 (**0.72**, still catching the
  pool's edge), the far field 89 → 30 (**0.34**). A lit cell keeps its brightness
  while the field falls to the grade.
- A window is a **replacement for a wall cell**, exactly as the door is: `window_32x32`
  carries the wall's own planks and seam positions behind its frame, because glazing
  that drew only the glass would punch a hole in the facade and break the plank
  rhythm a wall run depends on. The glazing row is `wall_rows[1]` — the **middle**
  wall row, derived from the same list the wall rows come from: the top row is under
  the eave shadow, the bottom row carries the door and its threshold, and a corner
  cell carries the turn in the wall, where glazing reads as a hole at the end of
  the house. Two panes, at `door_x ± 2` = **(16,5)** and **(20,5)**, so the facade is
  symmetric about the door. Measured in a day capture: 1024 of 1024 opaque px exact
  at both. At night the glass is the **brightest cell on the facade**: 54 by day
  rising to 64 after dark (**1.19**, its own light anchored at `feet_px(pane) + (0,-16)`
  — the glass is the light source, not a lamp drawn inside it) while the wall two
  columns east (18,5) falls 56 → 25 (**0.45**) and the field 89 → 30.
- A worker's 96px cell spans rows `cell.y - 3 .. cell.y`, so per-cell colour counts
  on a wall row must pick a cell with nothing in front of it: a pose at `SPAWN`
  (17,9) puts the actor's `ink` outline over rows 6..9 of columns 15..19, and its
  outline was then counted as the house's. The measurements above are from a run
  placed at (10,9), where rows 4..7 of the facade are clear.
- `barrel_32x32` leans against the wall's **right corner** —
  `Vector2i(COTTAGE.end.x, COTTAGE.end.y - 1)` = **(23,6)** on the wall's own base
  row, measured exact at 540 of its 540 opaque px. A kept thing has to touch a
  building: the same prop in open ground reads as a boulder (a barrel at 32px is a
  brown cylinder with no context). Solid, because a prop walked through is a decal.
  It is also the only art that uses `lit_plank`, the one palette colour nothing else
  drew.
- The pond closes with the eight `shore_water_*` names by neighbour test
  (`_shore_tile`): water through the pond's last row, shore tile starting on the
  row below it. `POND := Rect2i(3, 3, 6, 5)`. The 47-tile blob autotile set is
  still not authored.
- **The water's edge is ground the player can stand next to, not a line to look at.**
  The flask is refilled by standing *in or on the bank of* a water tile, and the
  panel says `stand in water` (the same wording `_fill_flask` accepts) — measured in
  a capture at `--place 13,11 --facing down`, a pose whose target is a bed but whose
  flask is empty: the accent ring is exactly 628 rust px at `--phase 0.1` **and** at
  `--phase 0.9`, because a dry flask is not the sky's fault.
- Every shore tile carries a **bank fringe**: a `grass_shadow` line along its waterline
  plus ticks *across* it. A transparent land half alone made the water stop at a
  bright line and grass begin, which read as a hole cut in the field. Ticks go
  across the waterline because the 90-degree rotations would lay an upright tuft
  on its side.
- Two water phases (`water_deep`, `water_deep_2`, picked by `_hash % 2`) put their
  wave dashes at different heights — measured: `water_deep` exact at (5,5) and
  (6,5), `water_deep_2` exact at (4,6). One tile puts every pond row's wave at the
  same y and the water reads as a lined notepad.
- The pond is legible **after dark** because the water layer is lifted against the
  grade, not because anything is redrawn: `DayNight.MOONLIFT` ramped by the same
  `darkness` the light pool uses. Measured at the same `--at`: the pond cell (5,5)
  reads 63 by day and **35** after dark (ratio **0.56**) while the grass field
  (25,12) falls 89 → 30 (**0.34**) — the water keeps 1.6× more of its day value
  than anything unlit. By day the weight is 0, so `modulate` stays
  `Color(1,1,1)` and a pond crop is `AE=0` against the unmodulated art. Raising
  the lift further makes the pond the brightest mass in the frame and it steals
  the composition from the lantern pools at the gate.
- Two soil phases use the **same furrow heights** and differ only by short erased
  spans (`timber_mid` clamps) that break a furrow open. Offsetting the furrows
  between phases was the first attempt and it read as stacked planks: a bed is only
  believable when each furrow is one straight line across every tile.
- **A thing that is not seen is not a rule.** Both screens stamp every part
  `assets/manifest.json` declares: all 44 tiles — 9 `ground`, 10 `water`, 11
  `walls`, 14 `build_kit` — including the patio's `floor_32x32`, the hearth, the
  facade's two `window_32x32` cells, the `barrel_32x32`, and the wood's
  `leaf_litter`/`leaf_litter_2` floor and
  `tree_dark_32x64`/`tree_bare_32x64` kinds — the litter, tree, fence-face and
  shore families are picked by `GameWorld.names_starting_with`, so a declared name
  cannot go unread, which is how "declared but unused" is made impossible rather
  than policed. Growing the kit means drawing the part and stamping it, not adding
  a declaration that nothing reads.
- The beds are three 6x3 rectangles at rows 12..14 (`BED_RECTS`: x 3..8, 11..16,
  19..24), none of them on the walking line and none touching the ring — a bed
  the player cannot step up to is not a bed. `FALLOW_BEDS = 1` leaves the last one
  (x 19..24, 18 cells) tilled and empty and exports it as `fallow_cells`, so the
  sowing rules have ground to demonstrate on whatever pose the player happens to
  be standing in; bare furrows read as a plot waiting for its sower rather than a
  hole in the render.
- The wood's floor is proven tile-by-tile, not by eye: `leaf_litter_2` is exact
  (1024 of 1024) at (10,6), (5,12) and **(2,9)**, and `leaf_litter` is exact at
  (20,12) — the two phases split by `_hash`, and both are present. (2,9) is on the
  road's own row but west of `_road_far_x()` (3), which is what "the litter covers
  the stand, the road is asked first" looks like. Litter that stopped a row short
  of the cobbles left a band of grass between the path and the trees, and a player
  on the road was standing in the paddock while looking into the wood. The litter
  reads darker than the paddock lawn in the same frame — that contrast, not a
  sign, is what says the ground under the trees is a different place.
- **A screen ends where the trees close in, not where the picture does.** The wood
  adds its far edge's wall of trunks (`far_x()` = x 1, the odd rows of the stand
  except the road's row), because a raw edge of leaf litter at that column reads as
  a crop, and it is the one edge a player can walk to and find nothing at.
  `_check_own_geometry` counts the `tree*` ids in that column (**≥ 4**) and asserts
  no `fence` tile is there on any other row — an edge cannot be fenced and treed
  at once — with every id read from the manifest. Measured in the wood's day
  capture: `tree_bare_32x64`'s **lower 32 rows** match 194-195 of their 287
  opaque px at x=1 rows **2, 6, 10, 12** — one row above the odd base rows the
  pass stamps, because that is where a 64px part is *written*: asking the same
  art at the base rows it stamps (1, 3, 5, 7, 11, 13, 15) comes back only
  27-145 of 287, so the written row is the question to ask, and a trunk is
  never asked at a whole-cell AE (the rest of that cell is litter, and whatever
  grew in front of it). The kind alternates by hash, so a probe asks the one
  the cell reports — `tree_dark` at those four rows comes back 57-62. The row
  the road runs on is skipped, so the route ends on something walkable.
- What stands in the wood is decided **before anything is stamped**:
  `WoodMap._author_stands` builds the trunk list first — edge trunks every other
  row on both edges, back-row trunks along `TRUNK_ROWS` at every fifth column
  with the phase shifted per row so the bands do not line up into alleys, plus
  the named `GROVE` of five — then the hedges, then the understory: a trunk in
  the middle of a forage row reads as a tree growing out of a garden, and a plant
  one row in front of a trunk is invisible behind its canopy. Trunks inside the
  forage bounds block `open()` and there are ≥ 4 of them — asserted.
- The only hedges left in this build are the wood's **back row** and the stand
  around the monolith (`MONOLITH = (23,4)`, ringed by `MONOLITH_RING`): a hedge
  that fills its cell is a wall only where the wood has an edge, and the row that
  used to run across the middle of the stand is the wood's floor now — a hedge with
  nothing behind it is a bush.
- The understory lattice is thinned by `_hash(x, y) % 4 == 0`, jittered by two more
  hash reads, skipped where a trunk stands one row south, and counted up **from the
  near edge** so the wood offers something the moment the player steps off the
  cobbles — an understory that starts halfway back is a plot to hunt for, which is
  the same complaint as a door that is hard to find. Its plants are exactly
  `world.forage_cells()` (16), which is what a wood run's `plants=16` counts.
- **The mouth lamps are two `lantern_post_32x64` flanking the door, and the near
  one stands two rows further out than the north one** (`LANE_ROW - 1` and
  `LANE_ROW + 2`, not ±1): a 64px post draws the row above its base, so based at
  `LANE_ROW + 1` it would stand in the cobbles and put its body over the road —
  measured before the offset the crossing could not be walked at all (`open()` read
  false at the door cell and at both cells flanking it). A cell is solid for the **whole
  bounding rect** of tall art, so a lamp flanking a one-cell gap cannot be placed
  symmetrically. Each area owns its own pair on its own side of the same opening
  (`PaddockMap.LAMPS` at (2,8)/(2,11), `WoodMap.LAMPS` at (27,8)/(27,11)), which is
  why a door is never found in the dark from one side only.
- **The door is legible after dark because of those lamps.** Measured at the same
  `--at`, day and night: the farmstead's gateway (1,9) falls from mean grey 69 to
  49 (**ratio 0.71**) while its own unlit lane at (10,9) falls to 23 (**0.33**); the
  wood's gateway (28,9) holds 48 against its own unlit road (**0.70**). By day all
  those cells measure the same 69, which is what makes the ratio mean "lit" rather
  than "bright tile". A door you can only find by daylight is not a door.
- The self-check finds the door **from the fence, not from a constant**: a cell on
  the boundary column whose two vertical neighbours carry a wall while it carries
  none is the opening, there must be **exactly one** (two holes on the walking row
  is a second gate with no road to it), and its jambs must be `fence_post_v`
  uprights rather than any wall. The road is then required to have cobbles on
  **both sides** of that cell, so a door that is not on the route, or lamps marking
  a fence the road never crosses, fails as itself instead of as a mystery "I can't
  get there".
- **A counted post is not a lit door.** `_check_mouth_lamps` counts the `build_kit`
  `lantern_post_32x64` within two cells of the door rather than on a named row,
  because the authoring deliberately offsets them off the crossing row; then it asks
  each one for its glass in `world.light_anchors` (44px above the base, the same
  arithmetic the authoring writes next to each `lantern_post_32x64` stamp —
  `feet_px(post) + (0,-44)` in both maps' lamp loops), so a prop whose light
  was dropped fails as "the wood's mouth lamps draw a post but light nothing"
  rather than leaving the door dark for the player with the gate still green.
  The scan reads the cell the tall art is **written to**, which for a 64px post
  is one row above the base `_stamp` was asked for, so the base has to be read
  back from the manifest's declared height before the glass is looked for —
  asking at the drawn cell failed with "…light nothing" on a layout that was
  correct (that off-by-one row was the first attempt).
- **The map is its own grid, and that grid is the ground you stand on to work it**,
  so the walking line is part of the layout, not an afterthought: `STAND_WEST =
  far_x() + 1` (the wood may not grow over its own gate) and `STAND` stops at
  `boundary_x() - 1`, so a column of trees cannot wall the player out of the door
  they arrived at. Ground outside what a map authors is the untended band and
  offers nothing, because `grows_wild` and `_is_soil` read the **ground layer**,
  not a rectangle.
- The named props inside the wood — `GROVE`, `MONOLITH`, `MONOLITH_RING`,
  `BOULDERS` — stay whatever the boundaries are: a place is partly what you can
  recognise in it, and `MOUTH` is written as offsets from `APPROACH` so it follows
  the door instead of being checked against a remembered row.
- The hearth's light, the window glass and the mouth lamps are proven by **ratio**
  (same `--at`, same framing, a day and a night capture, the mean grey of a fixed
  crop: `-colorspace Gray -resize 1x1! -depth 8 txt:-`, then parse the one value —
  `%[fx.mean]` is not a usable format here). A lit cell keeps its brightness; the
  field falls to the grade. Ask at a cell nothing else stands in front of.
- Three poses cover every answer the panel can give, because it never draws a
  key this ground refuses (`verb_legend()` lists only `here.verbs`) — the fourth
  kind of news is proven by what that legend omits, not by a new pose. Measured
  on the current layout, panel crop `216x100+12+228` in png space (the layer's
  own offset, not world maths): the run placed at `21,13` facing up at phase
  0.1 stands in the **fallow bed** (`BED_RECTS[2]` is x 19..24, so row 13 is
  inside it and facing up walks the ray onto empty tilled ground) and shows `J`
  with a prompt reading `sow that bed`, its accent ring exactly **628**
  `#E9C155` px and 0 rust; the run at `13,11` facing down has a planted bed
  under the cursor and an empty flask, and shows `K` with `stand in water` in
  **628 rust** px at both `--phase 0.1` and `--phase 0.9` — a dry flask is not
  the sky's fault, and the prompt names the walk `_fill_flask` accepts; the
  wood run at `25,9` facing up counts **628** gold px with `G` after dark and
  **628** rust-family px with the same key by day (they land at `#C14E46` in
  that frame's grade — counted, not inferred), which is one piece of ground
  answering the light differently. A test or a screenshot that stands
  somewhere else is testing a different verb.
- The key glyph goes in the **well the plate draws** (panel-local x 12..46, y 22..60)
  rather than in a box measured from a font, and that is measured: the glyph is now
  the context key `F` whatever job is offered, its ink lands inside the well
  (panel x 25..30, y 35..44 — the same box `J`/`K`/`;` filled), and the prompt's
  first ink pixel is at panel **x=57** — clear of the well. If a prompt
  grows past the ring, resize the plates in the generator (`-size`) and the
  manifest (`px`) together; the same is true of the readout.
- The work pose is a one-shot and is proven by the hand, not by a whole-cell AE.
  `--work` at `--place 21,13 --facing up --phase 0.1` arms it through the same F
  forwarder a landed verb takes; the actor's 96x96 cell (png `2080,1159` at the
  fullscreen 3840x2160 mapping) across `--at 4,10,18,30` puts the working hand
  **high** (wind-up), **low** (strike), **mid** (settle), then **gone** by frame 30
  — back on the walk sheet's idle frame, because the shot hands the figure back on
  its own. Consecutive frames differ (AE > 0 in that cell); the hand's column is the
  working arm, the lamp stays in the near hand throughout.
- Readout band rows are measured, not assumed: in a plate crop (`480x96+12+12`)
  the glyph ink lands at plate rows **11..23, 33..44, 53..62** (1-based) — a 20px
  pitch, 12-row bands — so a refusal line at rows ~72..85 clears the plate's
  `stone_mid` ring (`478x94+1+1`, 1148 px) by 8 rows, and a **fifth** line
  means growing the plate in both places first. Line 1 spans x 10..457; the
  legend line's ink measures **248px** for `farmstead  J sow K water L reap ; uproot`
  and **241px** for `wood  G gather K water L reap ; uproot`, both starting at
  panel x≈10 with ~215px of headroom — that is the room a new map's id and job
  words get before the art has to move. A job name with a space in it would read
  as two entries in that line, so `GameWorld._check_maps` asserts every verb word
  and map id is one word.
- Line 1 proves itself by what does **not** change: between two runs placed
  anywhere in the same area, the head of that band (x 12..392) is `AE=0` while
  the tail (x≥380) differs at ~24 px — only the `player x,y` field moves. The
  `fps` field is the one value that could break a capture pair, so under
  `--fixed-fps` the HUD prints the pinned timestep's rate (`HUD.PINNED_STEP`
  compared against the `delta` it was given) instead of a measured one.
- The inventory panel (`inv_panel_216x100.png`) puts its numbers **under** the art:
  seed icons from `manifest["seeds"]["icon"]` at `INV_AT + (8, 8)` on a pitch of
  `frame_px.x + 8` (so resizing the art moves the row by itself), the per-species
  count 4px under each icon, then the `stone_mid` rule at row 52, then the pouch
  line — the store's counts and the pouch's number are kept apart by art, not
  wording. Proven in the current build: at each of the five slots the pixels equal
  **that species'** `assets/seeds/seed_<id>_16x16.png` (124 of 124 opaque px) and
  mismatch each other's art at exactly 12 px — its accent colour — while
  `hand_ring_24x24.png`'s 188 opaque px match at `icon.position - (4, 4)` for
  exactly one slot, the one the pouch holds. The ring's ground is transparent,
  so the icon stays readable under it: that move is the whole "switching seed is
  visible" affordance.
- The satchel overlay (`inv_overlay_216x264.png`, opened with `Tab`/`I` or
  `--inv`) is a window over the field, not part of the left column, and it is
  proven in a fullscreen `--inv` capture the way every plate here is. It lands at
  png **(372,138)** — the layer's own (12,12) offset plus `OVERLAY_AT (360,126)`,
  which centres the 216x264 plate in the 960x540 design viewport ((960-216)/2,
  (540-264)/2) — so like the readout (12,12), the seed panel (12,116) and the
  hint panel (12,228) it sits at a raw png coordinate whatever the window or the
  camera. On the plate: title at (8,8), the five seed icons at (8,28) on the
  manifest's own pitch, counts 4px under them, two `stone_mid` rules at rows 76
  and 132, then the pouch (8,84) and flask (8,104) lines, then the basket rows at
  (8, 138+20*i) growing on demand. Measured in the day capture: the border and
  both rules read `stone_mid` and all **1356** of the plate's `stone_mid` px
  match, the empty interior is `ink`, and the whole-box AE against the art
  (**1316**) is exactly the label/icon/ring footprint. The overlay is the
  **only** thing a `--inv` run changes: against the no-`--inv` twin the overlay
  box is AE=**13450** while the HUD column, the world to the right and the strips
  above and below are all AE=**0**, so the whole screen differs at exactly the
  box. The seed row copies the always-on panel's geometry from the manifest — all
  five icons match their `seed_<id>_16x16.png` at **124 of 124** opaque px in
  *both* plates, the count and pouch bands are AE=**0** against the panel's, and
  the hand ring matches at **188/188** over the held seed and **0/188** over the
  next slot. It is unmodulated like the rest of the HUD: the overlay box is
  AE=**0** between day and night while the map under it changes at AE=**84707**,
  and the readout's legend band is AE=**0** open vs closed. The basket is the one
  section a still cannot show full, because a capture run carries no `bench=` and
  starts with an empty basket — the row-0 band is **0** parchment px, the honest
  empty state — so the rows' growth and their tally are proven by the gate's
  satchel self-test instead, which runs after the farm check has left the basket
  holding a day crop's species id *and* a night crop's item name (two distinct
  names, so the row count is a real assertion, not a 0==0) and reads both plates
  back against the live model.
- The readout's `fps` field is the one value that can break a capture pair, so
  under `--fixed-fps` the HUD prints the pinned rate; with that in place two runs
  at the same `--at`/`--phase`/`--place` are **byte-identical** (`cmp` clean),
  which is what the "runs are seeded" claim needs. Do not put a wall-clock or
  measured-rate value into the HUD text.

## Still open in the placeholder render

- Beds and the pond depend on the generator's ramps: `soil_tilled`/`soil_tilled_2`
  stay inside the mid soil ramp, water stays inside the mid water ramp. Any ramp
  edit that leaves that range re-appears as near-black stripes in the capture.
- The readout uses the theme's built-in font: glyph cores come back as pure
  `parchment`, edges as antialiased blends, so it is legible in a capture without
  being pixel-art type. A grid-exact bitmap font is not authored yet.
- The character is two drawn sheets now: the walk sheet (4 rows × 6 frames, the
  resting state) and a work sheet (4 rows × 3 frames — wind-up, strike, settle —
  the one-shot a landed verb plays), every cell distinct and palette-exact in the
  render (0 off-palette opaque pixels, 0 half-alpha edges). The work shot steps at
  the walk cycle's rate and hands the figure back on its own; a refusal never arms
  it, and `--work` drives it through the same forwarder the F key takes. What is
  still open is craft, not structure: no separate idle pose (standing reuses the
  walk sheet's stride frame 0), one work pose shared by every verb (no per-verb
  watering or reaping frames), and no shading beyond the three-tone ramp the
  palette allows. A real pass would draw those, not redraw the sheets' geometry.
