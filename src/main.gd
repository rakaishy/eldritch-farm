extends Node2D
## Entry point. Wiring only: kit -> manifest-driven layers -> farmstead grid ->
## actors, crops, day/night, dev HUD. Behaviour lives under `src/game/`.

var kit: AssetKit
var world: GameWorld
var actor: Actor
var field: CropField
var cycle: DayNight
var work: FarmWork
var hud: HUD
var hud_layer: CanvasLayer
var farm_ui: FarmUI

# `walk=door` on the run line: the area the run was standing in when it was
# asked to leave. Held rather than looked up, because the question it answers
# is "has the crossing this run asked for happened" - once the world is not
# that area, the held key has done its job and lets go, so the frame after
# the swap is a player standing in a doorway rather than one still walking.
var _crossing_from: MapArea = null

var _bench_frames := 0
var _bench_limit := 0
var _bench_started_msec := 0


func _ready() -> void:
	# Two runs must produce the same pixels, or a screenshot diff can never tell
	# a real change from a re-roll: the crop growth timers and the lantern flicker
	# both draw from the global RNG. `seed=` overrides for deliberate variation.
	var seed_value := _arg_value("seed")
	var run_seed := 1
	if not seed_value.is_empty():
		run_seed = maxi(1, seed_value.to_int())
	seed(run_seed)
	kit = AssetKit.new()
	kit.build()

	world = GameWorld.new()
	add_child(world)
	world.build(kit)
	# `map=<id>` stands a review run in another area without walking it out.
	# Nothing else about startup changes: the camera, the pouch and the readout
	# all read `world.current`, so a run that begins on ground that does not
	# sow still does not begin holding a seed it has no key for.
	var start_map := _arg_value("map")
	if not start_map.is_empty():
		world.start_in(start_map)

	# One Y-sorted container for everything with feet, drawn above the tile layers.
	# Only this node has y_sort_enabled; sorting the whole scene is what makes
	# sprites in the grass pop through walls.
	var stage := Node2D.new()
	stage.name = "Stage"
	stage.y_sort_enabled = true
	add_child(stage)

	# The clock comes before the field: which species may grow, be sown or reaped
	# is answered from `darkness`, so the field has to be able to see it.
	cycle = DayNight.new()
	add_child(cycle)
	cycle.build(kit, world.light_pool_size())
	# Art review needs to see the same frame at day and at night without waiting
	# through a 150 s cycle.
	if not _arg_value("phase").is_empty():
		cycle.phase = clampf(float(_arg_value("phase")), 0.0, 1.0)

	field = CropField.new()
	field.name = "Crops"
	stage.add_child(field)
	# The stand knows which place it is in before a single seed is in the
	# ground, so every record written by a bed or a wild cell can name its
	# own map. `all_beds` tags each bed rectangle with the area that drew it.
	field.bind_map(world.current.id)
	field.build(kit, world.all_beds(), cycle)
	# Every area's wild cells are planted, not only the current one's: the
	# wood's stand has to be standing when the player walks out of the
	# paddock, and hiding it while they are away is what `bind_map` does.
	for area_value in world.maps:
		var area: MapArea = area_value
		field.plant_wild(area.forage_cells, area.id)
	field.bind_map(world.current.id)

	actor = Actor.new()
	actor.name = "Player"
	stage.add_child(actor)
	actor.configure(world, kit.actor_sheet, kit.actor_frames, kit.actor_frame_px, kit.actor_row_dir)
	actor.set_work_sheet(kit.actor_work_sheet, kit.actor_work_frames)
	# Art review needs to see the verbs: a headless run has no keyboard, so a
	# capture can be told where to stand and which way to look. `place=` is
	# grid cells, `facing=` takes a row name from the manifest.
	var place := _arg_value("place")
	if not place.is_empty():
		var parts: PackedStringArray = place.split(",")
		assert(parts.size() == 2, "place= expects x,y")
		var cell := Vector2i(int(parts[0]), int(parts[1]))
		# `place=` is the cell in the area the run is standing in, which is
		# `map=`'s when both are given. A cell off that screen is a typo for
		# the other area's coordinates, and saying so is cheaper than a
		# capture of an empty field.
		assert(Grid.in_map(cell), "place= is off the %s screen" % world.current.id)
		actor.position = Grid.feet_px(cell)
	var facing := _arg_value("facing")
	if not facing.is_empty():
		# Turns the figure as well as the aim: a capture that asks for `up` has
		# to draw the up row, or the directional art cannot be reviewed.
		actor.turn_to(facing)
	var walk := _arg_value("walk")
	if not walk.is_empty():
		# `walk=door` asks the run to walk out of the door the area it stands
		# in declares, in the direction that area's portal data says it opens:
		# the same opening the game's own walking uses, and held through the
		# actor's input path rather than around it. A still never presses a
		# key, so a capture meant to show a border crossing has to say so,
		# exactly as `place=` says where to stand and `facing=` which way to
		# look. Only one value exists, so a typo says so instead of quietly
		# standing still while the shot waits for a crossing.
		assert(walk == "door", "walk= expects door")
		var here_area := world.current
		_crossing_from = here_area
		actor.held = Vector2(here_area.portals[here_area.door_cell()]["out"])
	# The lamp the worker carries is art the light pool has to agree with: the
	# glass is authored in the colour PointLight2D uses, so it gets its own
	# slot, moved by the actor each frame and culled like every other light.
	cycle.follow(actor)
	# Everything that answers "which ground am I on" is now wired: the sky
	# re-points its lamps at the current area's anchors, the actor's feet ask
	# that area's solidity, the stand shows that area's plants. Called once
	# here, and again by `enter` under the dark of a border crossing.
	world.attach(cycle, actor, field)

	var camera := Camera2D.new()
	camera.limit_left = 0
	camera.limit_top = 0
	camera.limit_right = Grid.MAP_TILES.x * Grid.TILE
	camera.limit_bottom = Grid.MAP_TILES.y * Grid.TILE
	camera.position = actor.position
	actor.add_child(camera)

	# The player's hands: what a key press does to the ground in front of them.
	work = FarmWork.new()
	work.name = "FarmWork"
	add_child(work)
	work.build(kit, world, actor, field, cycle)

	# The readout belongs to the screen, not to the field. As a child of this
	# world node it slid across the farmstead with the camera and took the
	# CanvasModulate with it, which is what made the text unreadable at night;
	# its own CanvasLayer keeps it pinned to the top-left corner and outside the
	# grade. Position is in viewport pixels, so a capture finds it at the same
	# png coordinates whatever the camera is doing.
	hud_layer = CanvasLayer.new()
	hud_layer.layer = 10
	add_child(hud_layer)
	# A CanvasLayer's children are not placed by a transform they can inherit
	# usefully: `position` cannot be assigned ("Invalid assignment of property …
	# on a base object of type "CanvasLayer""), and the layer's own placement is
	# `offset`, a Vector2 that translates every child of the layer at once. That
	# is the single place the readout's corner is decided; the Label and the plate
	# only offset within it.
	hud_layer.offset = Vector2(12, 12)
	hud = HUD.new()
	hud.position = Vector2(8, 6) # the plate insets by the same, so the text starts inside it
	# setup before add_child: attaching a node runs its `_ready()` immediately,
	# and `_ready()` is where the plate gets built from the kit.
	hud.setup(kit, cycle, actor, field, work)
	hud_layer.add_child(hud)

	# The inventory and the affordance hint belong to the same screen-space layer
	# for the same reason: they have to stay legible while the field goes dark,
	# and they have to stay where the player is looking at the cursor. Stacked
	# below the readout at fixed UI offsets, so nothing here depends on the
	# window size or on where the camera happens to be.
	farm_ui = FarmUI.new()
	farm_ui.setup(kit, field, work)
	hud_layer.add_child(farm_ui)

	# A run that starts with an empty pouch spends its frames in a state the
	# player has never seen, and the gate would be asserting a farm with nothing
	# to plant. The rules do not care where a seed came from, so the pouch is
	# filled through the same `pick_seed()` a number key goes through.
	_fill_pouch()

	# `inv=1` opens the satchel for a capture: a still run has no keyboard, so a
	# shot meant to show the inventory has to say so, the way `place=` says where
	# to stand and `facing=` which way to look. It opens through the same path
	# the Tab/I toggle takes, so the capture shows what a player pressing the key
	# would see - and only when asked, so every other run never draws it. It is
	# asked after the pouch is filled, so the first drawn state is the filled one
	# rather than the empty one a frame later corrects.
	var inv := _arg_value("inv")
	if not inv.is_empty():
		assert(inv == "1", "inv= expects 1")
		farm_ui.set_open(true)

	# `work=1` asks the run to show the work pose: a still never presses a key,
	# so a capture meant to show the figure answering a verb has to say so, the
	# way `place=` says where to stand and `inv=` says to open the satchel. It
	# goes through the same forwarder the F key takes - aim, hint, offered key -
	# so the shot is the one-shot a landed verb takes, and a pose with nothing
	# offered simply plays nothing. It is asked after the pouch is filled, so
	# the offered job is one the run can actually land.
	var work_shot := _arg_value("work")
	if not work_shot.is_empty():
		assert(work_shot == "1", "work= expects 1")
		work.review_work()

	_bench_limit = int(_arg_value("bench"))
	if not _arg_value("capture").is_empty() or not _arg_value("stem").is_empty():
		add_screenshot_tool()


func _process(_delta: float) -> void:
	cycle.focus = actor.position
	if _crossing_from != null and world.current != _crossing_from:
		# The far side is the world: the held key has done its job. Letting
		# go here is what keeps the frames after the swap still - the
		# transition animation is still opening when the area changes, and a
		# player who kept stepping would be a different pose in every shot
		# of one crossing, which is not a thing the review can compare.
		actor.held = Vector2.ZERO
		_crossing_from = null
	if _bench_limit <= 0:
		return
	_bench_frames += 1
	if _bench_frames == 1:
		_bench_started_msec = Time.get_ticks_msec()
	if _bench_frames < _bench_limit:
		return
	# Headless self-check: proves the layers built, the pool culled, and the
	# entity counts are what the world actually authored. `loop_ms` is the average
	# wall-clock cost per frame measured here, not a GPU frame time: the headless
	# driver skips compositing, so read it as the budget the game logic and
	# submission get, and take the real frame budget from a windowed run.
	# `Engine.get_frames_per_second()` reports a misleading 1.0 here.
	var elapsed := Time.get_ticks_msec() - _bench_started_msec
	# `pouch`/`store` are expectations of the seeded run, not diagnostics: they
	# are how the BENCH line proves sowing really spends something (the store is
	# below what the manifest declared, and never above the pouch cap) instead of
	# the counters being decoration next to a rule that quietly still passes.
	# `maps`/`start` are the same kind of expectation for the split: the number
	# of areas the frame registered and the one a run starts in. A map that
	# stopped being authored would drop this line before it dropped a plant.
	# `layer_cells`, `plants` and `lights_lit` count only the place the run
	# is standing in: with one screen per area, a total across two screens is
	# a number the player can never see, and a map that stopped drawing would
	# hide inside such a total.
	if _arg_value("probe") == "1":
		for map in world.maps:
			# "the other area" comes out of the registry, as it does in the
			# self-test: a line that typed the neighbour's name would print
			# `out=(0, 0)` for a door that exists after a rename, and a third
			# area would not be probed at all.
			var other: MapArea = null
			for candidate in world.maps:
				if candidate.id != map.id:
					other = candidate
					break
			var out := Vector2i.ZERO
			if other != null:
				out = map.exit_dir_toward(other.id)
			# `beds`/`fallow`/`forage` are here because they are what the
			# `plants=` field adds up, per area: a place that stopped being
			# authored shows up as a zero in its own row, not as a smaller
			# total the player would never notice.
			print("PROBE-MAP %s door=%s gate=%s out=%s boundary_x=%d far_x=%d lamps=%d beds=%d fallow=%d forage=%d road=%d road_first=%s road_last=%s" % [
				map.id, str(map.door_cell()), str(map.gateway_cell()), str(out),
				map.boundary_x(), map.far_x(), map.light_anchors.size(), map.beds.size(),
				map.fallow_cells.size(), map.forage_cells.size(), map.road_cells.size(),
				str(map.road_first()), str(map.road_last())])
	print("BENCH frames=%d loop_ms=%.2f plants=%d lights_lit=%d pool=%d layer_cells=%d maps=%d start=%s pouch=%d store=%d basket=%d flask=%d dry=%d asleep=%d" % [
		_bench_frames,
		float(elapsed) / maxf(1.0, float(_bench_frames - 1)),
		field.plant_count(),
		cycle.lit_count,
		cycle.pool_size(),
		world.layer("ground").get_used_cells().size(), # no *_count() in 4.7
		world.maps.size(),
		# the area this run actually stands on: `map=` overrides the
		# registered default, and a field that named the default instead would
		# describe a run the player did not start.
		world.current.id,
		work.hand_count,
		field.store_total(),
		field.basket_count(),
		work.flask,
		field.thirsty_count,
		field.asleep_count,
	])
	# The day/night rules are the part of this pass no screenshot can show, so
	# they are asserted on the live nodes as part of the gate. A failure prints
	# an `ERROR:` line, which is what the gate already treats as a broken run.
	# The self-check works beds, and beds are the paddock's ground: a review
	# run that begins in an area which does not sow has no fallow plot to
	# answer with, so saying so is honest and calling that a failure is not.
	# The gate starts in the paddock, where the full check does run.
	if not world.current.accepts("sow"):
		print("TEST skipped: %s does not sow, the bed rules need paddock ground"
			% world.current.id)
		return
	var failures := work.self_test()
	if failures.is_empty():
		print("TEST sown watered reaped uprooted ok")
	else:
		print("ERROR: farm self-test failed: " + " | ".join(failures))
	# The satchel runs after the farm rules, because its basket rows mirror the
	# harvest the farm check just made: a menu that states no rule still has to
	# state the numbers true, and the way to know that is to read them back off
	# the live nodes - the same way the farm rules are read back off the plants.
	var ui_failures := farm_ui.self_test()
	if ui_failures.is_empty():
		print("TEST satchel mirrors store pouch flask basket ok")
	else:
		print("ERROR: satchel self-test failed: " + " | ".join(ui_failures))
	get_tree().quit()


func _fill_pouch() -> void:
	# A run that starts with an empty pouch spends its frames in a state the
	# player has never reached, and the panels would show two numbers nobody
	# plays with. The pouch is filled through the same `pick_seed()` a number
	# key goes through - a second path that spent seeds would be a second rule.
	# Which kind is asked of the rules twice over: the ground the player starts
	# on must sow at all (`accepts(VERB_SOW)` - a run that began in a place
	# that does not sow would otherwise start holding a seed it has no key
	# for), and `can_sow` plus the store is the sky's rule. A hardcoded
	# species here would be a rule of its own. The pose is left alone on
	# purpose: `--place` and the camera belong to the run, and sowing is
	# the gate's job, not the start state's.
	if not world.accepts(MapArea.VERB_SOW):
		return
	var kind := -1
	for index in field.species_count():
		if field.can_sow(index) and field.stock_of(index) > 0:
			kind = index
			break
	if kind < 0:
		push_warning("no seed this sky can spend: the run starts with an empty pouch")
		return
	work.pick_seed(kind)


func add_screenshot_tool() -> void:
	var script: Resource = load("res://src/tools/screenshot_tool.gd")
	if script == null:
		push_warning("screenshot: script missing")
		return
	var tool := Node2D.new()
	tool.set_script(script)
	tool.name = "ScreenshotTool"
	# Set the exports before `add_child`: adding it to the tree runs `_ready()`,
	# which frees the node when it has nothing to capture.
	var tool_frames: Array[int] = []
	var requested := _arg_value("at")
	if requested.is_empty():
		# Default: one image a second and a half in, once the camera has settled.
		tool_frames = [90]
	else:
		for value in requested.split(","):
			tool_frames.append(int(value))
	tool.set("at_frame", tool_frames)
	var paths: Array[String] = []
	for value in _arg_value("capture").split(",", false):
		paths.append(value)
	# `String.split()` returns a PackedStringArray, which will not satisfy an
	# `Array[String]` export, so the list is rebuilt with the right element type.
	tool.set("out_paths", paths)
	if not _arg_value("stem").is_empty():
		tool.set("stem", _arg_value("stem"))
	add_child(tool)


func _arg_value(key: String) -> String:
	# Accepts both spellings: `bench=120` before `--`, or after it in the user
	# arguments that tools/run.sh appends.
	for argument in OS.get_cmdline_args():
		if argument.begins_with(key + "="):
			return argument.trim_prefix(key + "=")
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with(key + "="):
			return argument.trim_prefix(key + "=")
	return ""
