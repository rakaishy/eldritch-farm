class_name MapArea
extends Node2D
## One place: its own screen of ground, its own props, its own sky furniture,
## the jobs its ground answers to, and the door that leads to the next place.
##
## An area is a scene, not a rectangle of someone else's world. Every map is
## authored in the same local grid — `0,0` at the top-left of the screen,
## `Grid.MAP_TILES` wide — and only one of them is visible, current, and asked
## about at a time. That is what makes the separation something the player can
## walk through instead of a line drawn on a shared map: there is no coordinate
## that belongs to both places, so the only way between them is the door, and
## the only ground the running game can see is the one the player is on.
##
## What this class owns, because it has to be per place:
##  - the tile layers (ground, water, walls, props) and the solid-cell grid the
##    actor collides with: a second area's ground must not be walkable while
##    the first one is on screen;
##  - `light_anchors`: the lantern pool is one pool, but it lights one place,
##    so it is re-fed from the current map's anchors when the map changes;
##  - `beds` / `fallow_cells` / `forage_cells` / `road_cells`: what is planted
##    and what is walked. A plant record carries the map it belongs to, because
##    (4,11) in the paddock and (4,11) among the trees are different places.
##
## There is no `bounds` any more. A rectangle in a shared survey only meant
## something while two areas were one geography; asking "which map owns this
## cell" was the last question from the old model, and it is gone, so the
## rectangle that answered it is gone with it. What is asked of a place now is
## what is on it: its ground, its doors, its jobs.
##
## What stays in `GameWorld` is the registry and the frame: the deterministic
## hash (two maps must not disagree about the same cell of the survey), the
## manifest readers, which map is current, and the one transition. A map may
## not reach into another map's constants and expect them to match; `join`
## below is the only place two maps are allowed to touch.
##
## Two things about registration order are load-bearing and belong to this
## contract: the FIRST map registered is where a run starts, and a map is only
## ever "the world" while it is current. `GameWorld._check_maps` enforces the
## door pairs; `assert_own_rules` below enforces the rest.
##
## `verbs` are names, not key codes: a map says what its ground is FOR, and
## `FarmWork` alone decides which key that is. `portals` declare one half of a
## door each; the other map declares its half.

const VERB_SOW := "sow"
const VERB_WATER := "water"
const VERB_REAP := "reap"
const VERB_UPROOT := "uproot"
const VERB_GATHER := "gather"
# How far down the facing ray a press reaches. The map asks the same distance
# of its own layout ("is there anywhere to stand and aim from?") and `FarmWork`
# walks that ray when a key is pressed, so the number belongs to the place and
# the verb aliases it rather than writing it twice.
const REACH := 3
# The four facings a press can point along, in the order the aim ray walks them.
const AIM_DIRS: Array[Vector2i] = [
	Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0),
]

var id := ""
var verbs: Array[String] = []
# The cell a run starts on, in this map's own grid. Every map declares one
# because every map may be the one a run starts in; `assert_own_rules` asks that
# it is open, so a map that built something over its own spawn fails at build
# time instead of dropping the player into a wall.
var spawn := Vector2i.ZERO
# Which side of a shared boundary this place is on: the ground a run starts
# in answers false, the ground beyond the wall answers true. Set once by the
# map itself. `draw_boundary` and the two columns below read this instead of
# an argument at each call, which is what stops a face being drawn on the
# wrong side of a wall after a pair is re-ordered or re-aimed.
var far_side := false
# Counted at build time, printed on the BENCH line: the number of cells of
# ground this place actually drew.
var ground_cells := 0

var light_anchors: Array[Vector2] = []
var beds: Array[Dictionary] = []
var fallow_cells: Array[Vector2i] = []
var forage_cells: Array[Vector2i] = []
var road_cells: Array[Vector2i] = []

# cell here -> {"out": the way out, "to": map id, "at": cell in that map}
var portals := {}

var kit: AssetKit
var frame: GameWorld
var _layers := {}
# One bit per cell of this screen: solid cells are where the actor cannot stand.
var _solid := PackedByteArray()


func build(asset_kit: AssetKit, world: GameWorld) -> void:
	kit = asset_kit
	frame = world
	_make_layers()
	_solid.resize(Grid.MAP_TILES.x * Grid.MAP_TILES.y)
	lay_out()
	count_ground()
	assert_own_rules()


# Overridden by every map: the layout of one place, written in that map's own
# grid. The base does nothing, and a map that draws nothing would be a rectangle
# with rules bolted to it — a place the player is told they are in and cannot
# find, which is the complaint this whole split exists to answer.
func lay_out() -> void:
	pass


func _make_layers() -> void:
	for config_value in kit.manifest["layers"]:
		var config: Dictionary = config_value
		# crops are pooled Sprite2D plants, not tilemap cells: growth frames and
		# Y-sort both need sub-tile precision a tile grid cannot give them.
		if not config.has("tiles"):
			continue
		var layer_name: String = String(config["name"])
		var tile_map := TileMapLayer.new()
		# The layer is named after the place it belongs to: two hidden tile
		# layers both called `ground` are a debugging trap waiting to happen.
		tile_map.name = "%s_%s" % [layer_name, id]
		tile_map.tile_set = kit.tile_set_for(layer_name)
		if bool(config.get("y_sort", false)):
			tile_map.y_sort_enabled = true
			# sort key = the bottom edge of the cell, i.e. where the feet are.
			tile_map.y_sort_origin = Grid.TILE
		add_child(tile_map)
		_layers[layer_name] = tile_map


func count_ground() -> void:
	var ground := layer("ground")
	if ground != null:
		# no *_count() in 4.7. This is what the BENCH line prints for the
		# current map: a place that stopped being drawn would show up here.
		ground_cells = ground.get_used_cells().size()


# ---------- the map's own grid ----------
func layer(name: String) -> TileMapLayer:
	return _layers.get(name, null)


func tile_at(layer_name: String, cell: Vector2i) -> String:
	# The name the manifest and the generator both speak, read back from a cell.
	# "is this tilled ground" and "is this the bank" are then answered from the
	# same data the render shows, not from a second copy of the layout in code.
	var tile_map := layer(layer_name)
	if tile_map == null:
		return ""
	var source: int = tile_map.get_cell_source_id(cell)
	if source < 0:
		return ""
	return kit.tile_name(layer_name, source)


func open(cell: Vector2i) -> bool:
	# The one question the actor asks before a step, so it is stated once here:
	# a cell is standable unless something solid was stamped on it (a wall, a
	# prop, a bed of furrows the player aims at rather than walks on) and it
	# is inside this screen. Off the edge there is no ground at all: the far
	# side of a border is another world, and the only way onto it is the door
	# - which is why the walk stops at the fence line even where that line
	# has a gap in it.
	if not Grid.in_map(cell):
		return false
	return _solid[Grid.index(cell)] == 0


func mark_solid(cell: Vector2i) -> void:
	if not Grid.in_map(cell):
		return
	_solid[Grid.index(cell)] = 1


func mark_clear(cell: Vector2i) -> void:
	# The other half of `mark_solid`, and what `clear_ground` does: nothing
	# stands here any more, so the player can stand on it. For the pond that
	# IS the flask rule - water is a place you walk to and stand in - so
	# taking the ground tile away must not also wall the cell off.
	if not Grid.in_map(cell):
		return
	_solid[Grid.index(cell)] = 0


func aimable_from(cell: Vector2i) -> bool:
	# Can a player stand somewhere and point at this cell? Asked the way
	# `FarmWork._find_target` asks it: from an open cell along one of the four
	# facings, no further down the ray than `REACH`. A plant nobody can ever
	# work is scenery, so a map that grows things is asked this of each one
	# at build time - the "I cannot reach it" complaint, decided before the
	# player has to make it.
	for direction in AIM_DIRS:
		for step in range(1, REACH + 1):
			if open(cell + direction * step):
				return true
	return false


func mark_solid_rect(from: Vector2i, to: Vector2i) -> void:
	for y in range(mini(from.y, to.y), maxi(from.y, to.y) + 1):
		for x in range(mini(from.x, to.x), maxi(from.x, to.x) + 1):
			mark_solid(Vector2i(x, y))


# A cell that carries no art on a layer. Every caller asks the same thing
# about different layers ("nothing stands there", "no ground was taken away"),
# so there is one name for it.
func clear_cell(layer_name: String, cell: Vector2i) -> bool:
	return tile_at(layer_name, cell) == ""


func assert_own_rules() -> void:
	assert(not id.is_empty(), "map has no id")
	assert(not verbs.is_empty(), "map %s answers no job" % id)
	var unique := {}
	for verb in verbs:
		assert(not unique.has(verb), "map %s names a job twice" % id)
		unique[verb] = true
	assert(Grid.in_map(spawn), "map %s spawns off its own screen" % id)
	assert(open(spawn), "map %s spawns on ground it made unwalkable" % id)
	assert(not portals.is_empty(), "map %s has no way out" % id)
	var facing := {}
	for cell_value in portals:
		var cell: Vector2i = cell_value
		assert(Grid.in_map(cell), "map %s has a door off its own screen" % id)
		var door: Dictionary = portals[cell]
		assert(not String(door["to"]).is_empty(), "map %s has a door with no destination" % id)
		assert(Grid.in_map(door["at"]), "map %s arrives off the other screen" % id)
		var out: Vector2i = door["out"]
		# A door has to face a way out of the screen: a door that faces a wall
		# is a prop, and a door that faces nothing leaves the walk to guess.
		assert(absi(out.x) + absi(out.y) == 1, "map %s has a door that faces no way" % id)
		assert(not facing.has(out), "map %s has two doors the same way out" % id)
		facing[out] = true
	# A door the player cannot walk to is scenery. Flood the open cells from
	# where a run starts and require the door's own cell to be in that set -
	# the same question the actor's feet ask, asked once at build time, so a
	# prop left in the middle of the route fails as the route being broken
	# rather than as a player's report that they cannot get there.
	assert(walkable_reach(spawn).has(door_cell()),
		"map %s's door cannot be reached from its spawn" % id)
	# Anything a place grows has to be workable from where a player can stand,
	# and the place is asked that of its own cells rather than of a list of
	# coordinates another map would have to keep in step with.
	for cell in forage_cells:
		assert(aimable_from(cell),
			"map %s grows something at %d,%d nothing can be aimed at from" % [
				id, cell.x, cell.y])
	_check_boundary()
	# A place that lays cobbles at all has to lay a route: the list, the tiles
	# under it, and the player's feet are one question asked three ways, and
	# a door the route does not reach is a hole in a fence, not a way out.
	if not road_cells.is_empty():
		_check_road()


# ---------- the door ----------
func join(from: Vector2i, other: String, at: Vector2i) -> void:
	# One half of a door: the cell in THIS map the player stands on to use it,
	# the direction they are walking when they use it, and the cell in the
	# other map they appear on. `GameWorld._check_maps` requires the other map
	# to declare its half, which is what makes the boundary two-sided instead
	# of a one-way corridor.
	#
	# `out` is derived from the door's own cell rather than passed in: the exit
	# of a screen is always the edge the door stands against, and a direction
	# typed by hand next to a cell typed by hand is a pair that can disagree.
	assert(Grid.in_map(from), "door off this screen")
	portals[from] = { "cell": from, "out": outward_from_centre(from), "to": other, "at": at }


func road_first() -> Vector2i:
	if road_cells.is_empty():
		return Grid.NO_CELL
	return Vector2i(road_cells[0])


func road_last() -> Vector2i:
	if road_cells.is_empty():
		return Grid.NO_CELL
	return Vector2i(road_cells[road_cells.size() - 1])


func boundary_x() -> int:
	# Which column of THIS screen the shared wall stands in, asked of the
	# frame: a map never states it. The ring, the wall's own runs, the jambs
	# and the strip of ground beyond the fence all read this.
	return Grid.boundary_x(far_side)


func far_x() -> int:
	# This screen's own far edge: the end away from the wall, where the
	# ground a place owns runs up to and the player can walk towards.
	return Grid.far_edge_x(far_side)


func outward_from_centre(cell: Vector2i) -> Vector2i:
	var centre := Grid.MAP_TILES / 2
	var outward := cell - centre
	if absi(outward.x) >= absi(outward.y):
		return Vector2i(signi(outward.x), 0)
	return Vector2i(0, signi(outward.y))


func portal_to(other: String) -> Dictionary:
	# The half of a door this map declares: the cell it stands on, the way out,
	# and the cell it appears on over there. Every question about a doorway
	# reads this one entry, so the parts cannot drift apart. {} means this
	# ground has no way to that place - which a map answers as a refusal.
	for cell_value in portals:
		if String(portals[cell_value]["to"]) == other:
			return portals[cell_value]
	return {}


func door_toward(other: String) -> Vector2i:
	# The one door here that leads to `other`. One door per pair is a rule of
	# this build (a second gate between the same two places would need a
	# different answer here), so the question is asked, not assumed away.
	var entry := portal_to(other)
	if entry.is_empty():
		return Grid.NO_CELL
	return Vector2i(entry["cell"])


func arrival_toward(other: String) -> Vector2i:
	# Where this map says the player appears when they use this door: standing
	# in the other screen's own doorway, on its walked way.
	var entry := portal_to(other)
	if entry.is_empty():
		return Grid.NO_CELL
	return Vector2i(entry["at"])


func exit_dir_toward(other: String) -> Vector2i:
	# The direction to walk to leave this screen for `other`: derived from the
	# door's own cell (see `join`), so a map never states which edge of its
	# own fence an opening is on, and the walk and the door agree by
	# construction. Zero means "there is no way out that way".
	var entry := portal_to(other)
	if entry.is_empty():
		return Vector2i.ZERO
	return Vector2i(entry["out"])


func gateway_cell() -> Vector2i:
	# The cell of THIS screen the boundary wall stands in at its opening: the
	# door plus the way out. Both maps draw their face of the wall in this
	# cell's column, and both are asked for cobbles in the opening, which is
	# what turns two holes in two fences into one doorway seen from two sides.
	# It is also the line a walk crosses to leave: the actor's own step is
	# tested against it (`door_between`), so the door, the wall, the road and
	# the crossing are one cell.
	var door := door_cell()
	if door == Grid.NO_CELL:
		return Grid.NO_CELL
	return door + outward_from_centre(door)


func join_edge(cell: Vector2i, map_id: String) -> void:
	# The doorway to another area, stated once: this map names the cell it puts
	# the player on before the crossing, and the cell they appear on in the
	# other screen is DERIVED - the two areas draw their faces of the same
	# wall at mirrored columns (`Grid.BOUNDARY_X` / `Grid.FAR_BOUNDARY_X`),
	# so the other side's door is this door's mirror in the same grid.
	#
	# Derived rather than asked for: `_build_maps` configures a map before the
	# next one exists, so "what does that map call its door?" is not yet a
	# question that can be answered here. It IS answered later, by
	# `GameWorld._doors_are_two_sided`, which requires each side to name the
	# other's door cell - so a layout that moves one half of the boundary
	# fails as the half that moved, with the mirror named.
	assert(not portals.has(cell), "map %s declares %d,%d twice" % [id, cell.x, cell.y])
	var arrival := cell
	var out := outward_from_centre(cell)
	if out.x != 0:
		arrival.x = Grid.MAP_TILES.x - 1 - cell.x
	else:
		arrival.y = Grid.MAP_TILES.y - 1 - cell.y
	assert(arrival != cell, "map %s mirrors its own door onto itself" % id)
	join(cell, map_id, arrival)


func door_cell() -> Vector2i:
	# The one cell of this screen that leads somewhere else. This build crosses
	# one border, so a place with two doors would make the question "which
	# door did I just use?" unanswerable for the transition, and a place with
	# none has already failed in `assert_own_rules`.
	assert(portals.size() == 1, "map %s has %d doors: this build crosses one border" % [
		id, portals.size()])
	for cell_value in portals:
		return Vector2i(cell_value)
	return Grid.NO_CELL


func walkable_reach(from: Vector2i) -> Dictionary:
	# Flood over the cells the actor could stand on, from any cell the caller
	# names. `assert_own_rules` uses it to ask whether the door can be reached
	# at all; the self-test uses the same set to name the first cell of a
	# route that is broken, so the claim is one function, not two.
	var reached := {}
	var queue: Array[Vector2i] = [from]
	var dirs: Array[Vector2i] = [
		Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
	]
	while not queue.is_empty():
		var here: Vector2i = queue.pop_back()
		if reached.has(here):
			continue
		reached[here] = true
		for step in dirs:
			var next: Vector2i = here + step
			if open(next):
				queue.append(next)
	return reached


func _check_boundary() -> void:
	# The boundary is one wall seen from two screens, so each place is asked
	# to seal it with exactly one opening, and to make that opening the door
	# it declared. More than one hole is a second gate with no path to it,
	# which is the same complaint in the other direction as a door that
	# cannot be reached; a hole that is not the door is a wall the player
	# walks through into the other place without crossing a threshold.
	var door := door_cell()
	assert(door != Grid.NO_CELL, "%s has no single door to check" % id)
	var gate := gateway_cell()
	var out := gate - door # the way this place's door opens out of its screen
	var openings := boundary_openings()
	assert(openings.size() == 1, "%s's boundary has %d openings, not one" % [id, openings.size()])
	assert(openings[0] == gate, "%s's opening is not its door" % id)
	# The jambs are the heavy uprights, not just any rail: two rails with only
	# corner posts read as a wire strung across a field, and the gap it leaves
	# does not look like something somebody built a way through.
	for side in PackedInt32Array([-1, 1]):
		var jamb := tile_at("walls", gate + Vector2i(0, side))
		assert(jamb.ends_with("post_v"), "%s's door has no jamb at %d,%d" % [
			id, gate.x, gate.y + side])
	# The door has to be on the walked line, not just in the wall: cobbles in
	# the opening, and cobbles on the approach this map walks to it. Each side
	# draws its own half of that line, which is why both are asked.
	# Typed on purpose: an untyped `for back in [-1, 0, 1]` makes `out * back`
	# a Variant and `door - ...` stops inferring (see the GDScript traps).
	for back in PackedInt32Array([-1, 0, 1]):
		# The opening, the standing cell, the cell behind it: a gate with nothing
		# standing in front of it is a gap in a fence rather than a door,
		# and a road that stops one cell short leaves the player short of
		# the threshold they were promised. Each side draws its own half
		# of the line, which is why both cells are asked of each place.
		var cell := door - out * back
		assert(Grid.in_map(cell), "%s's approach leaves this screen" % id)
		assert(tile_at("ground", cell) == "path_stone",
			"%s's door has no cobbles at %d,%d" % [id, cell.x, cell.y])
		assert(open(cell), "%s's doorway at %d,%d is stood in" % [id, cell.x, cell.y])
	_check_mouth_lamps()


# The cells this place draws its half of the boundary wall on: the column its
# own door opens onto, over the rows every map's ring uses (`BOUNDARY_TOP..
# BOUNDARY_BOTTOM`). Asked from the door, so the two faces of one wall cannot
# be authored at different columns, and bounded by the frame's ring rows so the
# wall ends where the tended ground ends on either screen.
func boundary_line() -> Array[Vector2i]:
	var door := door_cell()
	assert(door != Grid.NO_CELL, "%s has no door to place its wall on" % id)
	var out := outward_from_centre(door)
	assert(out.x != 0,
		"%s meets its neighbour along a row: this frame's wall runs north-south" % id)
	var found: Array[Vector2i] = []
	for y in range(Grid.BOUNDARY_TOP, Grid.BOUNDARY_BOTTOM + 1):
		var cell := Vector2i(door.x + out.x, y)
		assert(Grid.in_map(cell), "%s's boundary leaves this screen" % id)
		found.append(cell)
	return found


# Draw that wall from this side, then the door in it: rails run continuously
# (a fence with gaps is a hedge), the heavy upright takes the line's ends and
# every fifth cell so a long side does not read as a wire, and the face is
# chosen by which side of the fence the player is standing on - `fence_*`
# looks out over the field, `fence_outside_*` is the heavier face the ground
# beyond the fence shows, so a player who has seen one recognises the other.
# `draw_door` is asked here rather than by the map, so no place can stamp a
# wall and forget the hole in it, and the opening it leaves is the cell
# `_check_boundary` then finds.


# ---------- the ground every place starts from ----------
func draw_ground_base() -> void:
	# The grass the manifest declares, laid over the whole screen before any
	# place draws its own floor on top of it. A map may not name a grass tile:
	# the first version of this pass asked for `grass_base` and `grass_mid`,
	# which the manifest does not declare, and both screens came back with an
	# empty ground layer plus a warning per cell - the whole field went away
	# quietly, because stamping a name that is not in the manifest prints a
	# warning rather than failing the run.
	var grass := names_starting_with("ground", "grass_")
	assert(not grass.is_empty(), "the manifest declares no grass to lay a screen with")
	for y in range(Grid.MAP_TILES.y):
		for x in range(Grid.MAP_TILES.x):
			stamp("ground", Vector2i(x, y), grass[hash_xy(x, y) % grass.size()], false)


func draw_boundary() -> void:
	# This place's half of the shared wall: the door in it, then the line
	# running through the rows its own ring uses, in the face this side of
	# the fence shows. The opening, the uprights and the face all come from
	# the same two facts - where this map's door is, and which side of a
	# boundary it is on - so no map can draw a wall and forget the hole in
	# it, or give its neighbour the face that belongs to it.
	var door := door_cell()
	assert(door != Grid.NO_CELL, "%s has no door to draw a wall around" % id)
	var gate := gateway_cell()
	assert(gate != Grid.NO_CELL, "%s's door opens nowhere" % id)
	draw_door(door, outward_from_centre(door), far_side)
	var names := fence_face(far_side, true)
	var line := boundary_line()
	var first := line[0]
	for cell in line:
		if cell == gate:
			continue # the opening: nothing stands in it, and cobbles run through it
		if not clear_cell("walls", cell):
			continue # the opening's jambs, and any corner the ring drew first
		var tile := names[0]
		var along: int = cell.y - first.y
		if along % 5 == 0 or cell == line[line.size() - 1]:
			tile = names[1] # uprights every fifth cell and at the end
		stamp("walls", cell, tile, true)


func boundary_openings() -> Array[Vector2i]:
	# The clear cells of the wall this place draws: any hole in it is an
	# opening, which is why the wall's own extent is what is scanned - asking
	# the whole perimeter of the screen finds the untended band at the edges
	# and reports a field the fence was built around as a hole in it.
	var found: Array[Vector2i] = []
	for cell in boundary_line():
		if clear_cell("walls", cell):
			found.append(cell)
	return found


func _check_mouth_lamps() -> void:
	# A door the player can only find in daylight is not a door, so each place
	# is asked for at least two lamp posts counted AROUND its opening - read
	# from the build kit rather than from the list the authoring keeps - and
	# then for their glass in `light_anchors`, which is what the night actually
	# uses. A post whose light was dropped fails as the dark gate the player
	# complains about, not as a decoration that went missing.
	#
	# The scan reads the cell the tall art is WRITTEN to, which for a 64px
	# post is one row above the base `stamp` was asked for, so the base is
	# read back through the height the manifest declares before the glass is
	# looked for (44px above the base, the same arithmetic the authoring
	# writes). Asking at the drawn cell instead failed with "lights nothing"
	# on a layout that was right.
	var door := door_cell()
	var drawn: Array[Vector2i] = []
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			var cell := door + Vector2i(dx, dy)
			if tile_at("build_kit", cell) == "lantern_post_32x64":
				drawn.append(cell)
	assert(drawn.size() >= 2, "%s's door has no lamp at its mouth" % id)
	var post_px := kit.art_size("build_kit", "lantern_post_32x64")
	assert(post_px.y >= Grid.TILE,
		"%s's mouth lamps name a prop the manifest does not size" % id)
	var post_rows: int = maxi(1, int(ceil(float(post_px.y) / Grid.TILE)))
	var lit := 0
	for drawn_cell in drawn:
		var base: Vector2i = drawn_cell + Vector2i(0, post_rows - 1)
		if light_anchors.has(Grid.feet_px(base) + Vector2(0, -44)):
			lit += 1
	assert(lit >= 2, "%s's mouth lamps draw a post but light nothing" % id)


func _check_road() -> void:
	# Cobbles are only a route if a player can walk them, and that is the same
	# claim in both areas, so it is asked once: the list is a set of cells
	# (a cell counted twice makes the length a lie about how long the walk
	# is), every cell of it carries `path_stone`, nothing stands on any of
	# them (solidity is not a ground tile, so tile-checking alone never sees
	# a prop left in the walking line - which is exactly the complaint
	# "there is no way into the other area"), and the whole line connects.
	# Which end is which is read from the cells themselves, so the check
	# follows the layout instead of copying it.
	assert(not road_cells.is_empty(), "%s lists a road with nothing in it" % id)
	var cobbled: Dictionary[Vector2i, bool] = {}
	var lo := Vector2i(4096, 4096)
	for cell_value in road_cells:
		var cell: Vector2i = cell_value
		assert(tile_at("ground", cell) == "path_stone",
			"%s's road is not cobbles at %d,%d" % [id, cell.x, cell.y])
		assert(open(cell), "%s's route is stood in at %d,%d" % [id, cell.x, cell.y])
		cobbled[cell] = true
		lo = Vector2i(mini(lo.x, cell.x), mini(lo.y, cell.y))
	assert(road_cells.size() == cobbled.size(),
		"%s's road lists %d cells for %d cobbles, so it is not a set" % [
			id, road_cells.size(), cobbled.size()])
	# Seeded from a cobble that exists, not from the corner of the road's
	# bounding box: an L-shaped lane has a corner that is grass, and a flood
	# that starts there reports one more cell reached than there are stones.
	var queue: Array[Vector2i] = [road_cells[0]]
	var reached: Dictionary[Vector2i, bool] = {}
	var dirs: Array[Vector2i] = [
		Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
	]
	while not queue.is_empty():
		var here: Vector2i = queue.pop_back()
		if reached.has(here):
			continue
		reached[here] = true
		for step in dirs:
			if cobbled.has(here + step):
				queue.append(here + step)
	assert(reached.size() == cobbled.size(),
		"%s's road is broken: only %d of %d cobbles connect" % [
			id, reached.size(), cobbled.size()])

# Did this step go through a door? Asked as a step, not a position, because
# the actor moves in px and the world changes at a line: the boundary between
# the door cell and the ground beyond it. The cell is where the opening is;
# the line is where the world changes.
func door_between(from: Vector2, to: Vector2) -> Dictionary:
	if from == to:
		return {}
	var moved := Vector2i(signi(to.x - from.x), signi(to.y - from.y))
	for cell_value in portals:
		var door: Dictionary = portals[cell_value]
		var out := Vector2i(door["out"])
		if out != moved:
			continue # a step sideways to the opening is not a crossing of it
		var cell := Vector2i(cell_value)
		var line := Vector2(cell + out) * Grid.TILE \
			+ Vector2(Grid.TILE * 0.5, Grid.TILE * 0.5)
		var before := (from - line).dot(Vector2(out))
		var after := (to - line).dot(Vector2(out))
		if before >= 0.0 or after < 0.0:
			continue # this step did not pass the line
		# Still inside the opening's own width, plus half a tile of
		# forgiveness: a player walks along a path, not along a laser.
		var side := (to - line).dot(Vector2(-out.y, out.x))
		if absf(side) < Grid.TILE * 1.5:
			return door
	return {}


# ---------- what a map asks the frame to do ----------
func stamp(layer_name: String, cell: Vector2i, tile: String, is_solid: bool) -> void:
	frame.stamp(self, layer_name, cell, tile, is_solid)


func clear_ground(cell: Vector2i) -> void:
	frame.clear_ground(self, cell)


func hash_xy(x: int, y: int) -> int:
	# The frame's noise, so two maps cut from the same survey cannot disagree
	# about the same cell while they are being authored.
	return frame.hash_xy(x, y)


func names_starting_with(layer_name: String, prefix: String) -> Array[String]:
	return frame.names_starting_with(layer_name, prefix)


func layer_config(name: String) -> Dictionary:
	return frame.layer_config(name)


# The two faces of one fence, by their exact manifest names. These are data
# and not a prefix with a word inserted: the outside face's rail is
# `fence_outside_v`, which is NOT `fence_` + `segment_v`, and a name built
# wrong draws nothing at all (`stamp` only warns), which is how the wood
# came back with uprights and no rails between them. The horizontal pair is
# only ever asked by a map's own ring; this frame's shared wall runs north-
# south, so the `_v` pair is what the boundary calls.
const FENCE_INSIDE := {
	"rail_v": "fence_segment_v", "post_v": "fence_post_v",
	"rail_h": "fence_segment", "post_h": "fence_post",
}
const FENCE_OUTSIDE := {
	"rail_v": "fence_outside_v", "post_v": "fence_outside_post_v",
}

# The face's rail and upright names, asked of the manifest by name: art a
# map would like to draw that was never drawn fails here instead of leaving
# a half-built fence in the render.
func fence_face(far: bool, vertical: bool) -> Array[String]:
	var chosen: Dictionary = FENCE_OUTSIDE if far else FENCE_INSIDE
	var rail := String(chosen["rail_v" if vertical else "rail_h"])
	var post := String(chosen["post_v" if vertical else "post_h"])
	var declared := names_starting_with("walls", "fence")
	assert(declared.has(rail), "%s draws no %s art" % [id, rail])
	assert(declared.has(post), "%s draws no %s art" % [id, post])
	return [rail, post]


# ---------- the boundary the player can see ----------
# Both areas draw their OWN face of the SAME fence line, from their own side.
# That is the whole of the transition's art: an opening in this screen's wall,
# its jambs and rails, and the cobbles running through it - and the same
# treatment from the other side in that area's heavier face. Each area also
# lights its own half of the gate (the farmstead's `LAMPS`, the wood's): a
# door only one place can find after dark would read as a way out of one
# place and a wall to the other. A player who has learned what the boundary
# looks like from one place recognises it from the other, which is what makes
# arriving feel like the other half of one journey rather than a different
# game.
#
# The door cell itself carries no art on purpose: the opening has to stay
# open, and a leaf painted across it is a gate the player cannot walk through.
func draw_door(cell: Vector2i, dir: Vector2i, far: bool) -> void:
	assert(dir != Vector2i.ZERO, "a door has to face somewhere")
	assert(Grid.in_map(cell), "door off this screen")
	# A wall faced east or west runs north-south, and only that kind of run
	# has vertical rails in this art set.
	var vertical := dir.x != 0
	assert(vertical,
		"%s meets its neighbour along a row: this frame's wall runs north-south" % id)
	var names := fence_face(far, true)
	var post := names[1]
	var line := cell + dir # the column the fence itself occupies
	var run := Vector2i(0, 1) if vertical else Vector2i(1, 0)
	# Typed on purpose: an untyped `for side in [-1, 1]` makes `run * side` a
	# Variant and the whole function stops inferring (see GDScript traps).
	var sides := PackedInt32Array([-1, 1])
	# The jamb pair, and only that: a hole whose ends are ordinary rails reads
	# as a fence with a plank missing, not as a door somebody built. The
	# runs either side of the opening belong to the wall's own author (the
	# ring, or `draw_boundary`), so a door never decides where a fence ends.
	for side in sides:
		stamp("walls", line + run * side, post, true)


func accepts(verb: String) -> bool:
	# A map that does not name a job does not answer the key for it, whatever
	# the plant, the sky or the seed in the hand would otherwise allow.
	return verbs.has(verb)
