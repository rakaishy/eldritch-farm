class_name GameWorld
extends Node2D
## The placeholder farmstead: one TileMapLayer per entry in
## `assets/manifest.json`, built in manifest order, plus the solid-cell grid the
## actor collides with. This file is a grid test, not art: if these numbers read
## as a farm, the art has something to fill in.

const FARMSTEAD := Rect2i(16, 10, 26, 20) # fenced paddock: x 16..41, y 10..29
const POND := Rect2i(5, 22, 8, 6)         # wilds, outside the fence
# Walls are three tiles tall (96px) because a house shorter than the actor cell
# reads as a shed the player could pick up. base row = 16, so the roof rows are
# 13 (eave) and 12 (ridge) and row 11 stays grass between the roof and the fence.
const COTTAGE := Rect2i(19, 14, 8, 3)     # walls x 19..26, y 14..16
const GATE_X := 22                            # lines up with the door column
# There is no room behind the wall band to walk into, so the plank floor goes
# where the camera can see it: one row of decking against the cottage's south
# wall, east of the lane, with the hearth built into the wall's near corner.
# One row because the wall foot is row 16 and the beds start at row 18 - a
# taller run would sit under a soil cell - and the run stops at the wall's
# right corner so it never crosses the lane column a worker walks up to.
const PORCH := Rect2i(GATE_X + 1, COTTAGE.end.y, 4, 1) # x 23..26, y 17
# The last bed in BED_RECTS is tilled but left unplanted: a field that is already
# full of crops leaves the sow verb nothing to aim at, and bare furrows read as
# a plot waiting for its sower rather than a hole in the render.
const FALLOW_BEDS := 1
const BED_RECTS: Array[Rect2i] = [
	# Two bed rows below the cottage; none of them crosses the lane column.
	Rect2i(17, 18, 4, 3), Rect2i(24, 18, 6, 3), Rect2i(33, 18, 6, 3),
	Rect2i(17, 23, 4, 3), Rect2i(24, 23, 6, 3), Rect2i(33, 23, 6, 3),
]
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
# the player gathers from the road without walking through a trunk.
const WOOD := Rect2i(1, 2, 13, 16)

var kit: AssetKit
var layers: Dictionary = {}              # manifest layer name -> TileMapLayer
var solid: PackedByteArray = PackedByteArray() # 1 byte per cell; no bool array in 4.7
var light_anchors: Array[Vector2] = []   # world px, consumed by DayNight
var beds: Array[Dictionary] = []         # planted rects, consumed by CropField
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
# self-check has to restate.
var road_cells: Array[Vector2i] = []


func build(asset_kit: AssetKit) -> void:
	kit = asset_kit
	solid.resize(Grid.WORLD_TILES.x * Grid.WORLD_TILES.y)
	_build_layers()
	_author_ground()
	_author_water()
	_author_beds()
	_author_fences()
	_author_cottage()
	_author_wood()
	_author_wilds()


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
	# offer a gather verb over grass.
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


func _author_ground() -> void:
	var grass := _names_starting_with("ground", "grass_")
	var ground := layer("ground")
	for y in Grid.WORLD_TILES.y:
		for x in Grid.WORLD_TILES.x:
			var cell := Vector2i(x, y)
			if Grid.contains(POND, cell):
				continue
			_stamp(ground, cell, "ground", grass[_hash(x, y) % grass.size()], false)
	for y in range(LANE_ROWS.x, LANE_ROWS.y):
		var lane_cell := Vector2i(GATE_X, y)
		_stamp(ground, lane_cell, "ground", "path_stone", false)
		road_cells.append(lane_cell)
	# The road to the wood reuses the lane's own cobbles, deliberately: two
	# different ground tiles would read as two different kinds of route, and a
	# player following the cobbles out of the door would have to work out at
	# every junction whether the road continues. It runs along the same row as
	# the door and the patio, west through the opening in the west fence and
	# the trees". The whole route is `_is_road`, which lays the wood's floor
	# around it and `road_cells` lists it for the self-check. The leg stops
	# short of `GATE_X`: that cell is the crossing the lane already lists, so
	# stamping it again is harmless but appending it again makes the list lie
	# about how long the route is, and a list anything iterates as a set of
	# cells has to be a set.
	for x in range(ROAD_END, GATE_X):
		var road_cell := Vector2i(x, YARD_ROW)
		_stamp(ground, road_cell, "ground", "path_stone", false)
		road_cells.append(road_cell)


# One route, asked one way. The lane out of the door, the opening in the west
# fence and the road into the wood are the same `path_stone` drawing, so
# anything that needs to know "is this the walked way" - laying the wood's
# floor, asserting the road is continuous in a capture - asks this instead
# of copying the row and column numbers a second time.
func _is_road(x: int, y: int) -> bool:
	if y == YARD_ROW:
		return x >= ROAD_END and x <= GATE_X
	return x == GATE_X and y >= LANE_ROWS.x and y < LANE_ROWS.y


func _author_water() -> void:
	var water := layer("water")
	for cell in Grid.cells(POND):
		# Two phases picked by hash. One tile means the wave lines of every pond
		# row sit at the same y and the water reads as a ruled notepad.
		var phase := "water_deep"
		if _hash(cell.x, cell.y) % 2 == 1:
			phase = "water_deep_2"
		_stamp(water, cell, "water", phase, true)
	# A rectangular pond needs the eight shore names the manifest declares, picked
	# by neighbour test. When the 47-tile blob set exists this same test becomes
	# an autotile configuration instead of a lookup.
	for cell in Grid.cells(Rect2i(POND.position - Vector2i.ONE, POND.size + Vector2i(2, 2))):
		if Grid.contains(POND, cell):
			continue
		_stamp(water, cell, "water", _shore_tile(cell), false)


func _shore_tile(cell: Vector2i) -> String:
	var north := Grid.contains(POND, cell + Vector2i(0, -1))
	var east := Grid.contains(POND, cell + Vector2i(1, 0))
	var south := Grid.contains(POND, cell + Vector2i(0, 1))
	var west := Grid.contains(POND, cell + Vector2i(-1, 0))
	if not (north or east or south or west):
		# The ring's own corner: water is only across the diagonal, and a corner
		# piece carries both sides of it.
		if Grid.contains(POND, cell + Vector2i(-1, -1)):
			north = true
			west = true
		elif Grid.contains(POND, cell + Vector2i(1, -1)):
			north = true
			east = true
		elif Grid.contains(POND, cell + Vector2i(-1, 1)):
			south = true
			west = true
		else:
			south = true
			east = true
	# The suffix order has to match the tile names, and the names use the
	# conventional compass pairs (ne, nw, se, sw). Appending in n,e,s,w order
	# built "es" for a south-east corner, which is not a name the manifest declares
	# - the warning was the code disagreeing with the art, not missing art.
	var suffix := ""
	if north:
		suffix += "n"
	if south:
		suffix += "s"
	if east:
		suffix += "e"
	if west:
		suffix += "w"
	var tile := "shore_water_" + suffix
	if kit.source_id("water", tile) < 0:
		push_warning("no shore tile for suffix: %s" % suffix)
		return "water_deep"
	return tile


func _author_beds() -> void:
	var ground := layer("ground")
	var crops := _layer_config("crops")
	var sets: Array = crops["sets"]
	var bed_index := 0
	for bed_rect in BED_RECTS:
		for cell in Grid.cells(bed_rect):
			# tilled rows are walkable to look at but not to walk on: the farm
			# rule is enforced by the grid, not by a sign.
			# Two furrow phases picked by hash: one tile across a 6x3 bed lines
			# every furrow up into one unbroken stripe, which is what made the
			# beds read as rectangles of striped carpet rather than dug ground.
			var soil := "soil_tilled"
			if _hash(cell.x, cell.y) % 2 == 1:
				soil = "soil_tilled_2"
			_stamp(ground, cell, "ground", soil, true)
		if bed_index >= BED_RECTS.size() - FALLOW_BEDS:
			# fallow: the soil is authored, the crop is the player's to choose.
			# The cells are kept as data so a self-check can always find an empty
			# plot to demonstrate the sowing rules on without depending on where
			# the player happens to be standing.
			for fcell in Grid.cells(bed_rect):
				fallow_cells.append(fcell)
			bed_index += 1
			continue
		beds.append({ "rect": bed_rect, "crop": String(sets[bed_index % sets.size()]) })
		bed_index += 1


func _author_fences() -> void:
	var walls := layer("walls")
	var left := FARMSTEAD.position.x
	var right := FARMSTEAD.end.x - 1
	var top := FARMSTEAD.position.y
	var bottom := FARMSTEAD.end.y - 1
	# A paddock is only fenced if the rails run continuously, so every tile of
	# the outline carries rails - including the posts, whose art repeats them
	# behind the upright. The gate is one cell on the lane's own side, with a
	# heavy jamb either side: a three-cell hole reads as a fence that fell down,
	# and an opening on a side with no path reads as a gate left open for no reason.
	var rows: Array[int] = [top, bottom]
	for x in range(left, right + 1):
		for row in rows:
			if row == bottom and x == GATE_X:
				continue # the lane's door
			var tile := "fence_segment"
			if x == left or x == right:
				tile = "fence_post" # turns take the heavy upright
			elif row == bottom and absi(x - GATE_X) == 1:
				tile = "fence_post" # gate jambs too
			_stamp(walls, Vector2i(x, row), "walls", tile, true)
	var sides: Array[int] = [left, right]
	for y in range(top + 1, bottom):
		# Two rails with only corner posts read as a wire strung across the
		# paddock, so the column gets its heavy upright every fifth row, which
		# is how a real fence line spaces its posts.
		var is_post := (y - top) % 5 == 0
		for x in sides:
			if x == left and y == WEST_GATE.y:
				continue # the wood's door: the road runs through this opening
			var side_tile := "fence_segment_v"
			if is_post or absi(y - WEST_GATE.y) == 1:
				# The gate gets a heavy jamb above and below the opening, for
				# the same reason the south gate does: an opening whose ends are
				# ordinary rails reads as a fence with a plank missing rather
				# than a door somebody built.
				side_tile = "fence_post_v"
			# The paddock's left and right sides run away from the camera, so
			# their rails have to run top-to-bottom. Reusing the horizontal tile
			# there is what made those two sides read as a fence that had fallen
			# sideways.
			_stamp(walls, Vector2i(x, y), "walls", side_tile, true)
	# The hedge row that used to run across (2,4)..(14,4) is the wood's floor now:
	# see `_author_wood`, which puts hedges where they enclose something. A hedge
	# with nothing behind it is a bush, and that is why the only hedges left in
	# this build are the wood's back row and the stand around the monolith.


func _author_cottage() -> void:
	var build_kit := layer("build_kit")
	var left := COTTAGE.position.x
	var right := COTTAGE.end.x - 1
	var base := COTTAGE.end.y - 1
	# Every row is derived from the building's own height, so making the house
	# taller is one constant change, not a set of magic row numbers. Three wall
	# rows under two roof rows is the ratio that reads as a house at this scale:
	# with two wall rows the eaves sit below the actor's shoulders and the whole
	# thing read as a roof sitting on a plinth.
	var wall_rows: Array[int] = []
	for row in range(base - COTTAGE.size.y + 1, base + 1):
		wall_rows.append(row)
	var eave := base - COTTAGE.size.y
	var ridge := eave - 1
	for row in wall_rows:
		for x in range(left, right + 1):
			var tile := "wall_straight"
			if x == left:
				tile = "wall_corner_left"
			elif x == right:
				tile = "wall_corner_right"
			if x == GATE_X and row == base:
				tile = "door_32x64" # 64px tall art on one cell; _stamp lifts it
			# A closed building blocks its whole footprint. An actor that reaches
			# a cell under the roof otherwise reads as standing on top of it.
			_stamp(build_kit, Vector2i(x, row), "build_kit", tile, true)
	# The glazing row is the middle wall row, derived from the same list the
	# wall rows come from. The top row is under the eave shadow, the bottom
	# row is where the door and its threshold are, and a corner cell carries
	# the turn in the wall: glazing there reads as a hole at the end of the
	# house. One window either side of the door column.
	var glazing_row: int = wall_rows[1]
	for offset in [-2, 2]:
		var pane := Vector2i(GATE_X + offset, glazing_row)
		# A window replaces the wall cell it sits on, exactly as the door does,
		# so the part carries the wall's own planks around its frame and glazing
		# cannot put a hole in the facade.
		_stamp(build_kit, pane, "build_kit", "window_32x32", true)
		# The glass is the light source: the anchor sits at the centre of the
		# panes, half a tile above the cell's base line - the same rule as the
		# lantern glass and the hearth firebox, never the middle of the prop.
		light_anchors.append(Grid.feet_px(pane) + Vector2(0, -16))
	for x in range(left - 1, right + 2):
		# Both roof rows fill their whole cell: the pass that "floated" had a
		# ridge tile with ten transparent rows on top and an eave that was only a
		# triangle.
		if x == left or x == right:
			# Gable ends close the roof above the wall corners, and they are
			# 64px tall so one part carries both roof rows with its base kept
			# on the eave line by _stamp.
			var gable := "roof_gable_left_32x64"
			if x == right:
				gable = "roof_gable_right_32x64"
			_stamp(build_kit, Vector2i(x, eave), "build_kit", gable, true)
			continue
		_stamp(build_kit, Vector2i(x, eave), "build_kit", "roof_eave", true)
		_stamp(build_kit, Vector2i(x, ridge), "build_kit", "roof_ridge", true)
	# The chimney is stamped on the ridge row, so its 64px art starts a row
	# higher: it pierces the roof instead of sitting flush with it, which is
	# what a stack on the near slope of a roof looks like from this angle.
	_stamp(build_kit, Vector2i(left + 1, ridge), "build_kit", "chimney_32x64", true)
	# The deck is stamped on the **ground** layer, never the build kit: the ground
	# layer is what the feet stand on, so the hearth and any worker standing on
	# the boards draw above them instead of fighting the Y-sorted kit for order.
	# It is a run of 32px tiles rather than one wide tile: a TileMapLayer draws
	# its neighbours over the tile, so a 64px-wide floor painted one cell and
	# vanished under the next (measured: the cell read `floor_64x32`, the capture
	# showed grass). Walkable (is_solid = false), because a porch you cannot
	# stand on is a painting of a porch.
	for deck_x in range(PORCH.position.x, PORCH.end.x):
		_stamp(layer("ground"), Vector2i(deck_x, PORCH.position.y), "ground", "floor_32x32", false)
	# The hearth is the fire the light used to come nowhere near: the door cell
	# had a bare anchor because "the hearth reads as being inside" was the best
	# story available. Now there is a fire, and it is built against the wall's
	# near corner - its 32px top edge meets the wall's bottom edge, which is
	# what an outdoor hearth leaning on a house looks like from this angle. The
	# light goes in the firebox, not at the middle of the object: the flame core
	# is rows 9..15 of the 32px art, which is 20px above the ground line of the
	# cell.
	var hearth_cell := Vector2i(PORCH.end.x - 1, PORCH.position.y)
	_stamp(build_kit, hearth_cell, "build_kit", "hearth_32x32", true)
	light_anchors.append(Grid.feet_px(hearth_cell) + Vector2(0, -20))
	# A barrel is a thing the farm keeps, so it leans against the building: the
	# cell just east of the wall's right corner, on the wall's own base row.
	# Out in the open the same prop reads as a brown rock. Solid, because a prop
	# you walk through is a decal.
	_stamp(build_kit, Vector2i(right + 1, base), "build_kit", "barrel_32x32", true)
	var gate_posts: Array[int] = [GATE_X - 2, GATE_X + 2]
	for post in gate_posts:
		var cell := Vector2i(post, FARMSTEAD.end.y - 1)
		_stamp(build_kit, cell, "build_kit", "lantern_post_32x64", true)
		# the glass of a 64px post sits 44px above its base, and the light has to
		# come from the glass, not the middle of the prop
		light_anchors.append(Grid.feet_px(cell) + Vector2(0, -44))
	# A bed gets a sign, not a light, and the sign stands one cell east of the
	# bed's FAR corner (row `position.y` is the row away from the camera;
	# larger rows are nearer the viewer) rather than in front of it: a prop is
	# solid, and the cell above the bed is the row the road, the patio and the
	# door all share, so signage there is the obstruction the player reports
	# as "there is no way into the other area".
	_stamp(build_kit, Vector2i(BED_RECTS[0].end.x, BED_RECTS[0].position.y), "build_kit", "sign_post", true)


func _author_wilds() -> void:
	var walls := layer("walls")
	var monolith := Vector2i(Grid.WORLD_TILES.x - 4, 8)
	_stamp(walls, monolith, "walls", "monolith_32x64", true)
	var offsets: Array[Vector2i] = [Vector2i(-3, 3), Vector2i(2, 6), Vector2i(-6, 11)]
	for offset in offsets:
		var cell := monolith + offset
		if Grid.in_world(cell):
			_stamp(walls, cell, "walls", "stone_small", true)
	for x in range(28, 44, 2):
		for y in range(2, 6):
			if _hash(x, y) % 5 == 0:
				_stamp(walls, Vector2i(x, y), "walls", "hedge", true)


# ---------- the wood: the second area, and the road that says so ----------
# A second place the player can reach is only a place if they can see how to get
# there. The paddock already has one gate and one lane, and a second area with
# no opening the player can find from where they stand reads as scenery painted
# beyond the fence, which is exactly what the user's report said. So this pass
# authors three things as one gesture: an opening in the west fence on the same
# row the door and the yard already share, cobbles of the same tile the lane
# uses running through that opening and on into the trees, and the wood's own
# ground under it. The road is the wood's near row, so the treeline stands one
# row north of the cobbles: the player gathers from the road without walking
# through a trunk, and the lit posts flank the opening the way the south gate's
# posts do.
func _author_wood() -> void:
	var ground := layer("ground")
	var walls := layer("walls")
	var build_kit := layer("build_kit")
	var litter := _names_starting_with("ground", "leaf_litter")
	var tree_kinds := _names_starting_with("walls", "tree_")
	assert(litter.size() > 1 and tree_kinds.size() > 1,
		"the wood needs two litter phases and two tree kinds")
	var back := WOOD.position.y
	var near := WOOD.position.y + WOOD.size.y - 2 # the row above the road

	# The wood's floor is a ground tile, not a prop: the player walks on it, and
	# the Y-sorted trees and wild plants sort against it the way a worker sorts
	# against the deck. The two phases are picked by hash for the same reason
	# the soil pair is - one litter tile rules the fallen matter into lines.
	# The floor covers the whole rect including the row the road runs on, with
	# the cobbles asked about first: leaf litter that stopped a row short of
	# the path would leave a band of grass between the cobbles and the trees,
	# and a player standing on the road would be standing on the paddock's
	# ground while looking into the wood.
	for y in range(WOOD.position.y, WOOD.position.y + WOOD.size.y):
		for x in range(WOOD.position.x, WOOD.position.x + WOOD.size.x):
			if _is_road(x, y):
				continue
			_stamp(ground, Vector2i(x, y), "ground",
					litter[_hash(x, y) % litter.size()], false)

	# What stands in it is decided before anything is stamped, because a stamp
	# covers a cell and the trees, the hedges and the forage rows must not
	# land on each other: a tree in the middle of a forage row reads as a
	# trunk growing out of a garden, and a plant in front of a trunk is
	# invisible behind its own canopy.
	var tree: Array[Vector2i] = []
	for y in range(WOOD.position.y + 1, near + 1, 2):
		# the wood's own fence line, on both edges: a wood with no edge at all
		# floats into the grass, and the trunk line is what says the ground
		# under it is a different place
		tree.append(Vector2i(WOOD.position.x, y))
		tree.append(Vector2i(WOOD.position.x + WOOD.size.x - 1, y))
	for x in range(WOOD.position.x + 2, WOOD.position.x + WOOD.size.x - 1, 3):
		tree.append(Vector2i(x, back)) # the back of the stand, on the wood's own top row
		tree.append(Vector2i(x + 1, near))
	var grove: Array[Vector2i] = [
		Vector2i(4, 6), Vector2i(10, 4), Vector2i(7, 8), Vector2i(4, 12), Vector2i(11, 10),
	]
	for cell in grove:
		tree.append(cell)

	var planted: Dictionary[Vector2i, bool] = {}
	for cell in tree:
		if not Grid.in_world(cell) or planted.has(cell):
			continue
		planted[cell] = true
		# Two kinds, alternated by the same hash that picks the ground phase: a
		# stand of one shape reads as a plantation, and the bare one carries the
		# eldritch half. Tall art is stamped from its own base cell; `_stamp`
		# writes the rows above.
		_stamp(walls, cell, "walls",
				tree_kinds[_hash(cell.x, cell.y) % tree_kinds.size()], true)
	for x in range(WOOD.position.x + 1, WOOD.position.x + WOOD.size.x - 1):
		var cell := Vector2i(x, back)
		if planted.has(cell):
			continue # the trunk does the job there
		# A hedge is a length of boundary, so it is stamped where the wood has
		# an edge. It fills its cell top to bottom, so a lone hedge between two
		# trunks would read as a bush rather than a wall; along the back row it
		# is a wall, and it is the same reason a fence line gets a post every
		# fifth row rather than at the ends.
		_stamp(walls, cell, "walls", "hedge", true)

	# The understory: the gaps between the trunks and the road. A plant is only
	# listed where nothing stands and nothing stands in front of it - a tree one
	# row south draws its canopy over this cell, and a crop that cannot be seen
	# is a crop that cannot be gathered. Then a hash thins it and jitters the
	# lattice, because an even grid of plants at even spacing is what a BED looks
	# like, and this is the half of the farm nobody planted. The lattice says
	# how thick the understory is; the hash decides that the same wood is the
	# same stand every run, which is what keeps a capture pair a fair
	# comparison. It is counted up FROM the near edge, because the wood has
	# to offer something to the player the moment they step off the cobbles:
	# an understory that only starts halfway back is a plot to hunt for,
	# which is the same complaint as a door that is hard to find.
	var seen: Dictionary[Vector2i, bool] = {}
	for y in range(near - 1, back - 1, -3):
		for x in range(WOOD.position.x + 2, WOOD.position.x + WOOD.size.x - 1, 2):
			if _hash(x, y) % 4 == 0:
				continue
			var cell := Vector2i(x + _hash(x, y) % 2, y + _hash(y, x) % 2)
			if seen.has(cell) or planted.has(cell) or planted.has(cell + Vector2i(0, 1)):
				continue
			# The self-check re-reads this from the ground layer rather than
			# trusting this loop, which is what keeps `grows_wild` honest.
			seen[cell] = true
			forage_cells.append(cell)

	# The door: two lit posts flanking the opening in the west fence, on the
	# grass just outside it so the road runs between them. A gate with nothing
	# on either side of it reads as a plank missing from the fence; the same
	# jamb-and-lantern logic the south gate uses, and the light goes in the
	# glass 44px above the base, not at the middle of the prop.
	#
	# The south post stands a row FURTHER out than the north one, and that is
	# not symmetry for its own sake: a 64px post draws the row above its base,
	# so a post based at `YARD_ROW + 1` would stand in the cobbles and put its
	# own body over the road - the two of them would pinch the walking line
	# shut at the very place it is supposed to be easiest to walk through.
	# Measured before the offset: `open(15,17)` was false, and with (15,16)
	# and (15,18) solid too there was no way past column 15 at all.
	for post in [Vector2i(FARMSTEAD.position.x - 1, YARD_ROW - 1),
			Vector2i(FARMSTEAD.position.x - 1, YARD_ROW + 2)]:
		_stamp(build_kit, post, "build_kit", "lantern_post_32x64", true)
		light_anchors.append(Grid.feet_px(post) + Vector2(0, -44))


# `cell` is the BASE cell (the one the feet stand on). Art taller or wider than
# the grid is written from its top-left cell so the bottom edge stays on the base
# cell, which is what the Y-sort rule depends on.
func _stamp(tile_map: TileMapLayer, cell: Vector2i, layer_name: String, tile: String, is_solid: bool) -> void:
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


func _mark_solid(cell: Vector2i) -> void:
	if Grid.in_world(cell):
		solid[Grid.index(cell)] = 1


func _layer_config(name: String) -> Dictionary:
	for config in kit.manifest["layers"]:
		if String(config["name"]) == name:
			return config
	return {}


func _names_starting_with(layer_name: String, prefix: String) -> Array[String]:
	var out: Array[String] = []
	for tile_value in _layer_config(layer_name).get("tiles", []):
		if String(tile_value).begins_with(prefix):
			out.append(String(tile_value))
	return out


func _hash(x: int, y: int) -> int:
	# Deterministic: the world has to look identical on every run, or a screenshot
	# diff can never tell a real change from a re-roll.
	var h: int = x * 73856011 + y * 19349663
	h ^= h >> 13
	h ^= h >> 7
	return h & 0x7fffffff
