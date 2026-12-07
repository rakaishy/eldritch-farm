class_name GameWorld
extends Node2D
## The registry of places, the frame that keeps them alike, and the one
## transition between them.
##
## A map is its own scene, so nothing is shared here that a place could
## sensibly own: each `MapArea` carries its own tile layers, solid grid,
## lantern anchors, beds and doors. What is genuinely not a place's own is
## what lives here — the list of areas and which one is current, the
## deterministic hash every layout is cut with, the manifest readers a map
## asks through, the rule that a door is two-sided, and the fade that hides
## the swap. Two areas never answer a question about the same cell at
## run time, because only one of them is the world at a time: `current` is
## the only ground the game can see, and a cell means different places in
## different maps.
##
## Registration order is load-bearing: the FIRST map registered is where a
## run starts (`start_map`), and every other area is reached only by
## walking through a declared door. That is the whole of the separation the
## player asked for — one fixed screen per area, and a walk between them.
##
## What used to be here and is gone: the shared tile layers, the world-sized
## survey the camera ranged over, `is_road`, and the seam constants the two
## layouts shared (`FARMSTEAD`, `WOOD`, `GATE_X`, `WEST_GATE`, `YARD_ROW`).
## They existed only because one drawing surface made two areas into one
## geography. A map now owns its own ground, its own walked way, and its own
## side of the fence, and the only numbers they share are the ones `join`
## declares: which cell opens, which way out it opens, where you appear. There is
## no world-sized grid either: `Grid.MAP_TILES` is the only sheet any layout is
## cut from, and a cell means a different place in each map.
##
## What is NOT here either, and why: the sky (`DayNight`) and the player's
## work (`FarmWork`) are separate nodes; this class only keeps the handle
## `attach` gives it, because crossing a border has to re-light the lantern
## pool from the new place's anchors. A map is asked nothing about the
## weather.

var kit: AssetKit

var maps: Array[MapArea] = []
var current: MapArea = null

# Injected by `main.gd` after both exist: a border crossing re-lights, so the
# registry has to be able to tell the sky which place it is now lighting.
var cycle: DayNight = null
var actor: Actor = null
var crops: CropField = null

var fade: TransitionFade = null
# The crossing that is playing: {"to": map, "at": cell}. Empty between doors.
var _crossing := {}
var _swapped := false


func build(asset_kit: AssetKit) -> void:
	kit = asset_kit
	_build_maps()
	_check_maps()
	current = start_map()
	assert(current != null, "no maps registered")
	# One area visible at a time. The one rule for which area the screen
	# shows is _draw_only: build, `map=`, and under a crossing all call it.
	_draw_only(current)
	_make_fade()


func attach(day_night: DayNight, who: Actor, planted: CropField) -> void:
	# Three things follow the ground: the sky (which lamps burn), the actor
	# (which cells its feet may enter), the stand (which plants are standing
	# here at all). `main.gd` injects them once, after every node exists, and
	# `bind_map` below is the only place that re-answers the question when the
	# answer changes.
	cycle = day_night
	actor = who
	crops = planted
	bind_map()


func _make_fade() -> void:
	# Built after the maps so it draws above them, and its own z_index is
	# what puts it above every sprite in the world. The HUD's CanvasLayer
	# stays above this one: the player keeps reading the counters and the
	# map line through a border crossing.
	fade = TransitionFade.new()
	fade.name = "Transition"
	add_child(fade)
	fade.build()


# ---------- one place at a time ----------
func map_by_id(map_id: String) -> MapArea:
	for map in maps:
		if map.id == map_id:
			return map
	return null


func start_map() -> MapArea:
	# Where a run stands when it starts: the first registered map's own spawn
	# cell. `Actor` reads this instead of carrying a coordinate of its own, so
	# a new first map moves where the player begins without a second edit.
	return maps[0] if not maps.is_empty() else null


# The frame's answers, always about the place the player is in. Every caller
# below reads `current`, so "what is under the cursor" and "what is on
# screen" cannot drift apart the way two maps on one grid let them.
func open(cell: Vector2i) -> bool:
	return current.open(cell)


func tile_at(layer_name: String, cell: Vector2i) -> String:
	return current.tile_at(layer_name, cell)


func clear_cell(layer_name: String, cell: Vector2i) -> bool:
	return current.clear_cell(layer_name, cell)


func ground_cells() -> int:
	# The BENCH line's count for the place a run is in. It is per-area now
	# because the ground is: a map that stopped being drawn would show up here
	# rather than hiding behind a shared total.
	return current.ground_cells


# What is planted and what is walked, in the place the player is in. These are
# the current map's own lists, so nothing that reads them can ask a question of
# the wrong place: a bed list is only ever fed to the sowing rules of the ground
# that has beds, and `accepts` is the same answer the readout's legend prints.
func beds() -> Array[Dictionary]:
	return current.beds


func all_beds() -> Array[Dictionary]:
	# Every map's beds, each entry naming the place it was authored in, because
	# the stand is planted once for the whole game and then asked which place
	# it stands in (see `CropField`). `main.gd` feeds this to `CropField.build`
	# before any map is the current one, so a plant in the wood exists while
	# the player is in the paddock - it is just not aimed at, watered, or
	# counted there.
	var out: Array[Dictionary] = []
	for area_value in maps:
		var area: MapArea = area_value
		for bed in area.beds:
			var entry: Dictionary = bed.duplicate()
			entry["map"] = area.id
			out.append(entry)
	return out


func light_pool_size() -> int:
	# One pool for the whole game, sized for the place with the most lamps plus
	# the one the worker carries. `DayNight` never allocates at a border crossing
	# because of this: it re-points the slots it already owns.
	var most := 0
	for area_value in maps:
		var area: MapArea = area_value
		most = maxi(most, area.light_anchors.size())
	return most + 1


func start_in(map_id: String) -> void:
	# `map=<id>` on the run line: the review wants to stand in the wood, not
	# walk there. No fade - a run that begins in a place never crossed into it
	# - and the rest of startup (`_fill_pouch`, the camera) reads `current`,
	# so a run that starts on ground that does not sow does not start holding
	# a seed it has no key for, exactly as the default start does.
	var area := map_by_id(map_id)
	assert(area != null, "map=%s is not an area this build knows" % map_id)
	current = area
	# A review run that begins in an area has to be shown that area:
	# binding alone moves the logic and leaves the render where it was,
	# which is what made a `map=wood` capture measure the paddock.
	_draw_only(area)
	bind_map()


func fallow_cells() -> Array[Vector2i]:
	return current.fallow_cells


func forage_cells() -> Array[Vector2i]:
	return current.forage_cells


func road_cells() -> Array[Vector2i]:
	return current.road_cells


func accepts(job: String) -> bool:
	return current.accepts(job)


func layer(name: String) -> TileMapLayer:
	# The current place's layer. DayNight asks this for the water it lifts
	# under a moonlit sky, and a place with no water (the wood) gets null and
	# lifts nothing, which is correct rather than an error to handle.
	return current.layer(name)


func bind_map() -> void:
	# Tell the things that follow the sky and the ground which place is now
	# the world. Called once at attach and once under the dark of every
	# crossing, so there is exactly one moment where a map stops being the
	# ground and another becomes it - the same moment the picture swaps.
	# `start_in` runs before either exists, and `attach` always re-binds, so
	# the guard is not a hedge: there is no state where one of them is
	# standing in a place it has never been told about.
	if cycle != null:
		cycle.bind_map(current)
	if crops != null:
		crops.bind_map(current.id)




func grows_wild(cell: Vector2i) -> bool:
	# What the render shows, read from the ground layer of the place the player
	# is standing in: the wood grows things because its floor is leaf litter
	# here. Asking the current map is what makes the question mean "can I
	# gather from where I am" instead of "is this cell inside a wood's
	# rectangle", which is the difference between a rule and a fence.
	return current.tile_at("ground", cell).begins_with("leaf_litter")


# ---------- the border ----------
func enter(map_id: String, at: Vector2i) -> void:
	# Called by the actor when it steps past a door line. The world does not
	# change at the moment of the request: the fade closes first, and the
	# swap happens under the dark, at the middle of the animation. A player
	# who kept walking while the picture moved would read the two screens
	# as one long sheet panning past, which is the thing this is for.
	var to := map_by_id(map_id)
	assert(to != null, "a door leads to no map: %s" % map_id)
	assert(Grid.in_map(at), "a door arrives off the screen it leads to")
	assert(to.open(at), "%s's door lands on ground it made unwalkable" % map_id)
	assert(to.portals.has(at), "%s's door lands somewhere other than its door" % map_id)
	_crossing = { "to": to, "at": at }
	_swapped = false
	fade.play()


func _process(delta: float) -> void:
	if _crossing.is_empty():
		return
	fade.advance(delta)
	if not _swapped and fade.crossed():
		_complete(_crossing)
		_swapped = true
	if not fade.started():
		# The animation is over: the world is the new one, and the frame
		# after this one is an ordinary frame again.
		_crossing = {}
		_swapped = false


func transitioning() -> bool:
	# Movement, verbs and the aim ray all ask this: while the screen is
	# changing, the ground the player is on is not decided.
	return fade.started()


func _draw_only(area: MapArea) -> void:
	# One area visible at a time. The others stay in the tree - the player
	# walks back, and building a scene on demand would be a stutter at the
	# one moment the game is asking the player to believe two places are
	# apart. Hiding is the separation; it is not a trick of framing, so it
	# has exactly one caller-level rule: called at build, at `map=`, and
	# under every crossing. A review run whose logic moved while its
	# render did not is the same defect seen from the other side.
	for map in maps:
		map.visible = map == area


func _complete(crossing: Dictionary) -> void:
	var to: MapArea = crossing["to"]
	var at: Vector2i = crossing["at"]
	for map in maps:
		map.visible = map == current or map == to
	# The old place goes away in the same instant the new one appears. Under
	# the dark at its fullest, that is invisible, and it is the whole of
	# what makes two areas separate scenes rather than two rectangles.
	current = to
	_draw_only(current)
	# The player arrives standing on the other side's door, on the walked
	# way, facing the way they were already walking.
	actor.position = Grid.feet_px(at)
	# The frame's own bind: the sky needs to know which water to lift and
	# the field needs to know which stand belongs to this screen. Doing only
	# half of it is what made a crossing show the other place's crops.
	bind_map()


# ---------- what the maps ask the frame to do ----------
func stamp(map: MapArea, layer_name: String, cell: Vector2i, tile: String, is_solid: bool) -> void:
	var tile_map := map.layer(layer_name)
	if tile_map == null:
		push_warning("no such layer in the manifest: %s" % layer_name)
		return
	var source := kit.source_id(layer_name, tile)
	if source < 0:
		push_warning("no such tile in the manifest: %s/%s" % [layer_name, tile])
		return
	var size := kit.art_size(layer_name, tile)
	var cols: int = maxi(1, int(ceil(float(size.x) / Grid.TILE)))
	var rows: int = maxi(1, int(ceil(float(size.y) / Grid.TILE)))
	var origin := cell - Vector2i(0, rows - 1)
	tile_map.set_cell(origin, source, Vector2i.ZERO)
	if not is_solid:
		return
	for dy in rows:
		for dx in cols:
			map.mark_solid(origin + Vector2i(dx, dy))


func clear_ground(map: MapArea, cell: Vector2i) -> void:
	# A map floods ground another of its own passes filled: the pond takes the
	# cells it covers back out of the ground layer, so the ground count stays
	# the count of cells a player could stand on, not the count of cells the
	# frame was asked about. The shore ring keeps its grass: a bank tile's
	# transparent land half is where the field shows through.
	var ground := map.layer("ground")
	if ground == null or not Grid.in_map(cell):
		return
	ground.erase_cell(cell)
	map.mark_clear(cell)


func hash_xy(x: int, y: int) -> int:
	# Deterministic: a place has to look identical on every run, or a screenshot
	# diff can never tell a real change from a re-roll. Asked in survey
	# coordinates, so two maps cut from the same sheet agree about the same
	# cell while they are being authored.
	var h: int = x * 73856011 + y * 19349663
	h ^= h >> 13
	h ^= h >> 7
	return h & 0x7fffffff


func layer_config(name: String) -> Dictionary:
	for config in kit.manifest["layers"]:
		if String(config["name"]) == name:
			return config
	return {}


## Art names declared for one layer, in manifest order. A map asks this for
## the families it varies over (litter, tree kinds) so a name that stops
## being declared cannot quietly go unread.
func names_starting_with(layer_name: String, prefix: String) -> Array[String]:
	var out: Array[String] = []
	for tile_value in layer_config(layer_name).get("tiles", []):
		var name := String(tile_value)
		if name.begins_with(prefix):
			out.append(name)
	return out


# ---------- the two maps, and the promise their borders make ----------
func _build_maps() -> void:
	# One map is one file: a place's layout, its verbs and its doors are
	# authored there, not added to a switch in this class. Each draws into
	# its own layers, so nothing in either one has to know the other exists
	# except at the door, where `join` names the same cell from both sides.
	for map in [PaddockMap.new(), WoodMap.new()]:
		register(map)


func register(map: MapArea) -> void:
	assert(map is MapArea, "a map is not a MapArea")
	assert(not map.id.is_empty(), "map has no id")
	assert(map.id.find(" ") < 0, "map id contains a space")
	for job_value in map.verbs:
		var job := String(job_value)
		# A job with a space in it would be two words in the readout's legend
		# and in the refusal sentence, both of which read the list back out.
		assert(not job.is_empty(), "%s names an empty job" % map.id)
		assert(not job.contains(" "), "%s names a job with a space in it" % map.id)
	# set_script before add_child: attaching a node runs `_ready()` at once,
	# and a TileMapLayer that builds before its script is in place is a half
	# a map. (These maps are class_name scripts, so nothing to inject - the
	# order of the two calls below is what would matter if that changed.)
	map.build(kit, self)
	add_child(map)
	maps.append(map)




func _check_maps() -> void:
	# The build's own promise, checked at build time like every other claim
	# here: the areas are named and distinct, their jobs are jobs this game
	# can do, every place has a standable spawn and a way out, and every
	# door is two-sided and lands on the other side's own door.
	var seen_ids: Dictionary = {}
	var known_jobs := _known_jobs()
	for map in maps:
		assert(not seen_ids.has(map.id), "two maps are named %s" % map.id)
		seen_ids[map.id] = true
		assert(map.ground_cells > 0, "%s drew no ground" % map.id)
		for job_value in map.verbs:
			var job := String(job_value)
			assert(known_jobs.has(job), "%s names a job nothing can do: %s" % [map.id, job])
		for other in maps:
			if other.id == map.id:
				continue
			# Every pair of places in this build is reachable: two areas the
			# player cannot walk between are two games, not one farm.
			var from := map.door_toward(other.id)
			assert(from != Grid.NO_CELL, "%s has no way to %s" % [map.id, other.id])
	assert(maps.size() == seen_ids.size(), "map ids are not unique")
	# Checked after every layout has been authored, so the door cells are known
	# to both sides: an assertion that reads one side of a door while the other
	# has not been written yet would pass by accident.
	_doors_are_two_sided()


func _doors_are_two_sided() -> void:
	# Asked once per pair. `map_area.gd` declares one half of a door each;
	# this is where the halves are checked against each other, because a
	# route that stops at the fence is a corridor, and the player who
	# cannot get back is the one who asks "where is the door?".
	for map in maps:
		for from_value in map.portals:
			var from: Vector2i = from_value
			var door: Dictionary = map.portals[from_value]
			var other := map_by_id(String(door["to"]))
			assert(other != null, "%s's door leads to no map: %s" % [map.id, door["to"]])
			assert(Grid.in_map(from), "%s's door is off its own screen" % map.id)
			assert(other.door_toward(map.id) != Grid.NO_CELL,
				"%s's door at %d,%d has no door on the other side" % [map.id, from.x, from.y])
			# Arrival is inside the other place, not on its border: a player
			# who appears exactly on the line they came through has not
			# arrived anywhere, and the next step back would cross again.
			var at: Vector2i = door["at"]
			assert(other.open(at), "%s's door lands outside %s" % [map.id, other.id])
			assert(other.portals.has(at),
				"%s's door lands somewhere other than %s's own door" % [map.id, other.id])
			# The two doors open AT each other: one fence line, so the farmstead
			# opens west and the wood opens east, and one step through that
			# line is the whole crossing in either direction. Two places that
			# opened the same way would be screens offset along one road,
			# not two places meeting at a gate.
			assert(other.exit_dir_toward(map.id) == -Vector2i(door["out"]),
				"%s and %s do not open at each other" % [map.id, other.id])


func _known_jobs() -> Dictionary:
	# Every job any map may name. `MapArea.VERB_*` is the vocabulary; a name
	# outside it means the map invented a job `FarmWork` has no key for, which
	# is a silent dead rule rather than an error, so it is checked once here.
	return {
		MapArea.VERB_SOW: true, MapArea.VERB_WATER: true, MapArea.VERB_REAP: true,
		MapArea.VERB_UPROOT: true, MapArea.VERB_GATHER: true,
	}
