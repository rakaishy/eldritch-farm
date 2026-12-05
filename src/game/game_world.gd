class_name GameWorld
extends Node2D
## The shared frame the maps are drawn on, and the registry that knows which
## map the player is standing on. It is a grid test, not art: if these numbers
## read as a farm, the art has something to fill in.
##
## What stays here is what cannot belong to one place: the tile layers every
## area draws into, the solid-cell grid the actor collides with, the deterministic
## hash that keeps two runs identical, the ground the frame lays down before
## anyone is asked what it is FOR, and the road that joins one area to the next.
## What lives in a map (`map_area.gd` and its subclasses) is the layout of one
## place and the jobs its ground answers to. A map that wanted its own camera,
## its own sky or its own Y-sort would be a different game: one `Stage`, one
## `DayNight`, one light pool and one sorted world serve every map here, which
## is why an area draws into these layers instead of carrying its own.
##
## `layer_cells` on the BENCH line counts this frame's ground layer only, so it
## moves when the frame's base or a map erases ground, not when a map paints
## over it. The frame lays grass over the whole survey and a map's ground
## replaces it; `clear_ground` is the one way a map takes ground away, which is
## how the pond keeps its cell count honest.

# ---------- the seam ----------
# These constants are the join between the areas, not the interior of either: the
# fence line one area ends at, the row the road runs on, the columns the cobbles
# stop at. A map derives its own rectangle from them, so the answer to "where
# does one place end" is one set of numbers the self-check can also ask about.
const FARMSTEAD := Rect2i(16, 10, 26, 20) # fenced paddock: x 16..41, y 10..29
const GATE_X := 22                            # lines up with the door column
const LANE_ROWS := Vector2i(17, 31) # path rows 17..30: door, gate, one row out
# The wood is the second area the player can reach, and a second area needs a
# door that can be seen from where they stand: one gate in the west fence, on
# the same row as the cottage door and the yard, with cobbles that run from
# the lane, through that opening, and on into the trees. A gate with no road
# to it is the failure the paddock's own gate was written against, so the
# road is authored as one straight leg: nothing to misread, and the bend
# out of the fence line is where the eye finds the opening.
const YARD_ROW := 17 # the row the door, the patio and the west gate all share
const WEST_GATE := Vector2i(FARMSTEAD.position.x, YARD_ROW)
const ROAD_END := 2 # cobbles run from the lane west to this column, inside the wood
# x 1..13, y 2..17: north-west of the paddock, clear of the pond (its shore
# ring starts at row 21) and clear of the west fence at column 16. The wood's
# south row IS the road, so the trees stand one row north of the cobbles and
# the player gathers from the road without walking through a trunk. The wood's
# own map widens this rectangle west-to-east to the gate column, because the
# strip outside the fence the door opens onto is the ground a player is standing
# on while they gather; `WoodMap` owns that widening, not this constant.
const WOOD := Rect2i(1, 2, 13, 16)

var kit: AssetKit
var layers: Dictionary = {} # manifest layer name -> TileMapLayer
var solid: PackedByteArray = PackedByteArray() # 1 byte per cell; no bool array in 4.7
var light_anchors: Array[Vector2] = [] # world px, consumed by DayNight
var beds: Array[Dictionary] = [] # planted rects, consumed by CropField
# The unplanted bed, as cells: the sowing rules need ground to demonstrate them
# on, and a self-check should not depend on where the player happens to stand.
var fallow_cells: Array[Vector2i] = []
# The wood's wild plants are cells too. `forage_cells` is the list this pass
# could reach - where the wood has something growing - and the question "is the
# thing under the cursor wild" is answered from the ground layer, the same way
# `_is_soil` is, so neither has to be restated in the self-check.
var forage_cells: Array[Vector2i] = []
# The walked way, as cells: the lane out of the door and the road to the wood
# are one drawing, and "is there a route to that opening" is a question about
# cells, not about a rectangle - which is why it is a list and not a rule the
# self-check has to restate. It is the frame's, not either map's, because a
# route is exactly the thing that crosses a border.
var road_cells: Array[Vector2i] = []
# The areas, in registration order. Two facts about that order are the contract
# of `map_area.gd`: the first map registered is where a run starts, and the
# last one registered owns any cell an earlier one also claims.
var maps: Array[MapArea] = []


func build(asset_kit: AssetKit) -> void:
	kit = asset_kit
	solid.resize(Grid.WORLD_TILES.x * Grid.WORLD_TILES.y)
	_build_layers()
	_author_frame()
	_author_road()
	_build_maps()
	for map in maps:
		map.author(self)
	_check_maps()


# ---------- the registry ----------
func _build_maps() -> void:
	# Registration order is load-bearing, so it is written here rather than
	# implied by a folder listing: the farmstead first (a run starts on its
	# ground, where the sowing rules live), the wood second (it owns the strip
	# the west fence opens onto, which the farmstead's survey also covers).
	_add_map(PaddockMap.new())
	_add_map(WoodMap.new())


func _add_map(map: MapArea) -> void:
	assert(not map.id.is_empty(), "a map has no id to refuse a verb as")
	assert(not map.id.contains(" "), "%s has a space in its name" % map.id)
	for name_value in map.verbs:
		var job := String(name_value)
		assert(not job.is_empty(), "%s names an empty job" % map.id)
		# One word, and not one this build cannot key: the readout's legend
		# and the refusal sentence are both built by reading the list back
		# out, so a job name with a space in it would be two words there.
		assert(not job.contains(" "), "%s names a job with a space in it" % map.id)
	if map.portals.is_empty():
		# A map with no door is an island. That may be true of a future area,
		# so it is not an error - but it has to be a decision, and the only
		# way to reach it is to be told which map.
		push_warning("%s has no portal: it cannot be reached" % map.id)
	add_child(map)
	maps.append(map)


func map_at(cell: Vector2i) -> MapArea:
	# Where a cell is. Later registrations win an overlap - the wood takes the
	# strip the fence opens onto, so "where am I" changes at the fence the player
	# can see rather than somewhere among the trees. Null is only ever a cell
	# outside the survey, which `Grid.in_world` already answers.
	var found: MapArea = null
	for map in maps:
		if Grid.contains(map.bounds, cell):
			found = map
	return found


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


func _check_maps() -> void:
	# The build's own promise, checked at build time like every other claim
	# here: the areas are named, their jobs are jobs this game can do, every
	# cell of the survey is somewhere, a spawn is standable ground inside its
	# own map, and a door leads to a map that is registered and leads back.
	# A map that moved a building over its own spawn or forgot the other half
	# of a gate fails as itself here, not as a player who cannot get there.
	var seen_ids: Dictionary = {}
	var covered := PackedByteArray()
	covered.resize(Grid.WORLD_TILES.x * Grid.WORLD_TILES.y)
	var known_jobs := _known_jobs()
	for map in maps:
		assert(not seen_ids.has(map.id), "two maps are named %s" % map.id)
		seen_ids[map.id] = true
		assert(map.bounds.size.x > 0 and map.bounds.size.y > 0,
			"%s claims no cells" % map.id)
		assert(Grid.in_world(map.bounds.position)
			and Grid.in_world(map.bounds.end - Vector2i.ONE),
			"%s reaches outside the survey" % map.id)
		for cell in Grid.cells(map.bounds):
			covered[Grid.index(cell)] = 1
		for job_value in map.verbs:
			var job := String(job_value)
			assert(known_jobs.has(job), "%s names a job nothing can do: %s" % [map.id, job])
		assert(Grid.in_world(map.spawn) and open(map.spawn),
			"%s's spawn is not open ground" % map.id)
		assert(Grid.contains(map.bounds, map.spawn),
			"%s's spawn is outside its own bounds" % map.id)
	for cell in Grid.cells(Rect2i(Vector2i.ZERO, Grid.WORLD_TILES)):
		assert(covered[Grid.index(cell)] == 1,
			"the survey has a cell no map claims: %d,%d" % [cell.x, cell.y])
		assert(map_at(cell) != null, "no map answers for %d,%d" % [cell.x, cell.y])
	for map in maps:
		for from_value in map.portals:
			var from: Vector2i = from_value
			var portal: Dictionary = map.portals[from_value]
			var other := map_by_id(String(portal["to"]))
			assert(other != null, "%s's door leads to no map: %s" % [map.id, portal["to"]])
			assert(Grid.contains(map.bounds, from),
				"%s's door at %d,%d is outside its own bounds" % [map.id, from.x, from.y])
			assert(Grid.contains(other.bounds, Vector2i(portal["at"])),
				"%s's door lands outside %s" % [map.id, other.id])
			assert(other.portals.has(Vector2i(portal["at"])),
				"%s's door at %d,%d has no door on the other side" % [map.id, from.x, from.y])
			var back: Dictionary = other.portals[Vector2i(portal["at"])]
			assert(String(back["to"]) == map.id and Vector2i(back["at"]) == from,
				"%s and %s do not name each other's cell" % [map.id, other.id])
			assert(open(from) and open(Vector2i(portal["at"])),
				"%s's door at %d,%d is not walkable" % [map.id, from.x, from.y])


func _known_jobs() -> Dictionary:
	# Every job any map may name. `MapArea.VERB_*` is the vocabulary; a name
	# outside it means the map invented a job `FarmWork` has no key for, which
	# is a silent dead rule rather than an error, so it is checked once here.
	return {
		MapArea.VERB_SOW: true, MapArea.VERB_WATER: true, MapArea.VERB_REAP: true,
		MapArea.VERB_UPROOT: true, MapArea.VERB_GATHER: true,
	}


# ---------- the frame ----------
func open(cell: Vector2i) -> bool:
	if not Grid.in_world(cell):
		return false
	return solid[Grid.index(cell)] == 0


func layer(name: String) -> TileMapLayer:
	return layers[name]


func tile_at(layer_name: String, cell: Vector2i) -> String:
	# The name the manifest and the generator both speak, read back from a cell.
	# "is this tilled ground" and "is this the bank" are then answered from the
	# same data the render shows, not from a second copy of the layout in code.
	if not layers.has(layer_name) or not Grid.in_world(cell):
		return ""
	var source: int = layers[layer_name].get_cell_source_id(cell)
	if source < 0:
		return ""
	return kit.tile_name(layer_name, source)


func grows_wild(cell: Vector2i) -> bool:
	# The same shape of answer as `tile_at` gives for soil and water: the cell
	# grows wild plants because the ground layer under it is leaf litter, which
	# is the only place the wood's floor is drawn. `forage_cells` says where this
	# pass could reach; this says what the render shows, and the self-check asks
	# both, so a wood that stopped being drawn would fail rather than quietly
	# offer a gather verb over grass. This is a question about the ground, not
	# about a map's rectangle: a map may be bigger than the stand it covers.
	return tile_at("ground", cell).begins_with("leaf_litter")


func _build_layers() -> void:
	for layer_value in kit.manifest["layers"]:
		var config: Dictionary = layer_value
		# crops are pooled Sprite2D plants, not tilemap cells: growth frames and
		# Y-sort both need sub-tile precision a tile grid cannot give them.
		if not config.has("tiles"):
			continue
		var name: String = String(config["name"])
		var tile_map := TileMapLayer.new()
		tile_map.name = name
		tile_map.tile_set = kit.tile_set_for(name)
		if bool(config.get("y_sort", false)):
			tile_map.y_sort_enabled = true
			# sort key = the bottom edge of the cell, i.e. where the feet are.
			tile_map.y_sort_origin = Grid.TILE
		add_child(tile_map)
		layers[name] = tile_map


func _author_frame() -> void:
	var grass := names_starting_with("ground", "grass_")
	var ground := layer("ground")
	for y in Grid.WORLD_TILES.y:
		for x in Grid.WORLD_TILES.x:
			stamp("ground", Vector2i(x, y), grass[hash_xy(x, y) % grass.size()], false)


func _author_road() -> void:
	var ground := layer("ground")
	for y in range(LANE_ROWS.x, LANE_ROWS.y):
		var lane_cell := Vector2i(GATE_X, y)
		stamp("ground", lane_cell, "path_stone", false)
		road_cells.append(lane_cell)
	# The road to the wood reuses the lane's own cobbles, deliberately: two
	# different ground tiles would read as two different kinds of route, and a
	# player following the cobbles out of the door would have to work out at
	# every junction whether the road continues. It runs along the same row as
	# the door and the patio, west through the opening in the west fence and
	# into the trees. The whole route is `_is_road`, which lays the wood's floor
	# around it and `road_cells` lists it for the self-check. The leg stops
	# short of `GATE_X`: that cell is the crossing the lane already lists, so
	# stamping it again is harmless but appending it again makes the list lie
	# about how long the route is, and a list anything iterates as a set of
	# cells has to be a set.
	for x in range(ROAD_END, GATE_X):
		var road_cell := Vector2i(x, YARD_ROW)
		stamp("ground", road_cell, "path_stone", false)
		road_cells.append(road_cell)


# One route, asked one way. The lane out of the door, the opening in the west
# fence and the road into the wood are the same `path_stone` drawing, so
# anything that needs to know "is this the walked way" - laying the wood's
# floor, asserting the road is continuous in a capture - asks this instead
# of copying the row and column numbers a second time.
func is_road(x: int, y: int) -> bool:
	if y == YARD_ROW:
		return x >= ROAD_END and x <= GATE_X
	return x == GATE_X and y >= LANE_ROWS.x and y < LANE_ROWS.y


# ---------- what a map asks the frame to do ----------
# The verbs a map writes its ground with. `stamp` is the one way to place art
# (and mark the footprint solid, which is what makes a prop a prop); `clear_ground`
# is the one way to take ground away; `hash_xy` is the deterministic noise;
# `names_starting_with` and `layer_config` read the manifest so no file may
# hardcode a tile name's spelling or a count.
func stamp(layer_name: String, cell: Vector2i, tile: String, is_solid: bool) -> void:
	var tile_map := layer(layer_name)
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
			_mark_solid(origin + Vector2i(dx, dy))


func clear_ground(cell: Vector2i) -> void:
	# A map floods ground the frame has already filled: the pond takes the cells
	# it covers back out of the ground layer, so the ground count stays the
	# count of cells a player could stand on rather than the count of cells
	# the frame was asked about. The shore ring keeps its grass: a bank tile's
	# transparent land half is where the field shows through.
	var ground := layer("ground")
	if ground == null or not Grid.in_world(cell):
		return
	ground.erase_cell(cell)
	if Grid.in_world(cell):
		solid[Grid.index(cell)] = 0


func hash_xy(x: int, y: int) -> int:
	# Deterministic: the world has to look identical on every run, or a screenshot
	# diff can never tell a real change from a re-roll.
	var h: int = x * 73856011 + y * 19349663
	h ^= h >> 13
	h ^= h >> 7
	return h & 0x7fffffff


func layer_config(name: String) -> Dictionary:
	for config in kit.manifest["layers"]:
		if String(config["name"]) == name:
			return config
	return {}


func names_starting_with(layer_name: String, prefix: String) -> Array[String]:
	var out: Array[String] = []
	for tile_value in layer_config(layer_name).get("tiles", []):
		if String(tile_value).begins_with(prefix):
			out.append(String(tile_value))
	return out


func _mark_solid(cell: Vector2i) -> void:
	if Grid.in_world(cell):
		solid[Grid.index(cell)] = 1
