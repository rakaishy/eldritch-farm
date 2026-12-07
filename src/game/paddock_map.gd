class_name PaddockMap
extends MapArea
## The farmstead: one fixed screen of fenced paddock — the cottage that fronts
## it, the deck and hearth against its wall, the beds, the pond the flask walks
## to, and the gate in its west fence. Nothing of the wood is on this screen,
## and nothing of this screen is in the wood: the only shared thing is the door,
## which both places declare at the same cell of their own grid.
##
## This is the only place that answers the sowing keys, because a field is the
## only ground with a planter's rules on it. The other four jobs the farm knows
## are answered here too; `gather` is not, and `FarmWork` refuses that key as
## the ground ("farmstead does not gather here"), not as the plant.
##
## Layout rules this screen holds to, all of them asserted below:
##  - the fence ring is the screen's own edge (x 1..28, rows 1..15), so the
##    player can see where this place ends instead of discovering it by walking
##    into nothing;
##  - the lane runs from the cottage's deck to the gate on `Grid.BOUNDARY_ROW`
##    — the row the wood's road is on, so both sides of the door have cobbles
##    under them and the crossing is a walk, never a jump;
##  - a prop is solid and stands beside the walking line, never in it;
##  - one bed is left fallow so the sowing rules have ground to demonstrate on.

const MAP_ID := "farmstead"

# The ring the player can see ends here. One column beyond it (x=29, row 0,
# row 16) is the untended band: the fence line is what bounds the screen, and
# a strip of grass beyond it is what says the fence is a fence and not a wall.
const RING := Rect2i(1, 1, Grid.MAP_TILES.x - 2, Grid.MAP_TILES.y - 2)

# Walls are three tiles tall (96px) because a house shorter than the actor cell
# reads as a shed the player could pick up; the roof is two more rows, and the
# whole thing stands north of the lane so the deck, the lane and the gate share
# one walking line.
const COTTAGE := Rect2i(15, 4, 8, 3) # walls x 15..22, y 4..6
# The deck is one row of decking against the wall's near foot, wide enough for
# the door to open onto it. The hearth closes its west end against the wall's
# corner; the lane runs west from the boards' leg to this screen's own half of
# the boundary wall, so the route out of the house is one line the player can
# follow without leaving the cobbles.
const PORCH := Rect2i(16, COTTAGE.end.y, 3, 1) # boards x 16..18, y 7
const HEARTH := Vector2i(PORCH.position.x - 1, PORCH.position.y) # (15,7)
const POND := Rect2i(3, 3, 6, 5) # water x 3..8, y 3..7: wilds, inside the fence
const LANE_ROW := Grid.BOUNDARY_ROW
const LANE_FROM := PORCH.position.x + 1 # (17): the lane's EAST end, under the boards' leg
const BED_RECTS: Array[Rect2i] = [
	# Three beds south of the lane, none of them on the walking line, none
	# touching the ring: a bed the player cannot step up to is not a bed.
	Rect2i(3, 12, 6, 3), Rect2i(11, 12, 6, 3), Rect2i(19, 12, 6, 3),
]
# The last bed is tilled but left unplanted: a field already full of crops
# leaves the sow verb nothing to aim at, and bare furrows read as a plot
# waiting for its sower rather than a hole in the render.
const FALLOW_BEDS := 1
const DOOR := Vector2i(Grid.BOUNDARY_X + 1, Grid.BOUNDARY_ROW) # (2,9): one cell inside this screen's own fence
# A 64px post marks the row it is drawn over as solid as well as its base row,
# so the pair that flanks the gate is based a row above and a row below the
# lane rather than at ±1: based at `LANE_ROW - 1` the post would stand IN the
# cobbles and its body would mark the walking line solid - the first attempt
# at this layout asked for a gate the player could not walk through.
const LAMPS: Array[Vector2i] = [
	Vector2i(DOOR.x, LANE_ROW - 1), Vector2i(DOOR.x, LANE_ROW + 2),
]
const SIGN := Vector2i(BED_RECTS[0].end.x, BED_RECTS[0].position.y) # (9,12)
const SPAWN := Vector2i(LANE_FROM, LANE_ROW) # the lane's own end, below the house's front


func _init() -> void:
	id = MAP_ID
	verbs = [
		MapArea.VERB_SOW, MapArea.VERB_WATER, MapArea.VERB_REAP, MapArea.VERB_UPROOT,
	]
	spawn = SPAWN
	# One half of the door, named by this cell alone: the cell the player
	# arrives on in the wood is derived from it (see `MapArea.join_edge`),
	# because both screens draw their face of the same wall at mirrored
	# columns, and `GameWorld._doors_are_two_sided` then requires the wood
	# to call that derived cell its own door. Two hand-typed coordinates
	# for one doorway is how the two halves got out of step.
	join_edge(DOOR, WoodMap.MAP_ID)


func lay_out() -> void:
	# The walked way is authored BEFORE anything that could cover it, and the
	# pond's floor pass then reads the ground layer back (`tile_at("ground",
	# cell) == "path_stone"`) instead of recomputing the lane from a list: a
	# rule that has to be re-derived in a second place is a rule that can
	# drift from the first.
	draw_ground_base()
	_author_lane()
	_author_pond()
	_author_beds()
	_author_fence()
	_author_cottage()
	_check_own_geometry()


func _author_lane() -> void:
	# One cobbled line from the boards to this screen's half of the boundary
	# wall. A second stone tile for a second route reads as two roads; the
	# boards, this lane and the other area's road are one route, and the
	# player can follow it out of the picture into the place beyond the fence.
	# It runs the whole width it needs: `BOUNDARY_X` is where this map's wall
	# stands, so the lane ends at the opening rather than short of it.
	for x in range(boundary_x(), LANE_FROM + 1):
		_stamp_lane(Vector2i(x, LANE_ROW))
	# The deck's leg: two cells that join the boards at the house's door down
	# onto the lane. Without them the lane starts in the middle of a field,
	# which is what makes a path read as a strip somebody painted.
	for y in range(PORCH.position.y + 1, LANE_ROW):
		_stamp_lane(Vector2i(PORCH.position.x + 1, y))


func _stamp_lane(cell: Vector2i) -> void:
	if tile_at("ground", cell) == "path_stone":
		return
	stamp("ground", cell, "path_stone", false)
	road_cells.append(cell)


func _author_pond() -> void:
	# The pond's rectangle is not a cell of ground any more: `clear_ground`
	# takes it out of the ground layer and out of the walkable grid, so a
	# player who walks at the pond stops at the bank instead of wading, and
	# the ground count stays the count of cells one could stand on. The shore
	# ring keeps its grass: a bank tile's transparent land half is where the
	# field shows through, and its `grass_shadow` fringe is what stops the
	# water reading as a hole cut in the field.
	var seen: Dictionary = {}
	for y in range(POND.position.y - 1, POND.end.y + 1):
		for x in range(POND.position.x - 1, POND.end.x + 1):
			var cell := Vector2i(x, y)
			if not Grid.in_map(cell) or seen.has(cell):
				continue
			seen[cell] = true
			if Grid.contains(POND, cell):
				clear_ground(cell)
				var water := "water_deep"
				if hash_xy(cell.x, cell.y) % 2 == 1:
					# Two water phases put their wave dashes at different heights
					# so every pond row's wave is not on one line.
					water = "water_deep_2"
				stamp("water", cell, water, false)
			else:
				var tile := _shore_tile(cell)
				if tile.is_empty():
					continue # a diagonal of the ring touches no water: it is
					# field, and a bank tile with nothing to bank against is
					# the pond growing a corner it does not have
				stamp("water", cell, tile, false)


func _shore_tile(cell: Vector2i) -> String:
	# Neighbour test, not a 47-tile autotile set (still ungenerated): the
	# eight `shore_water_*` names are chosen by which of the four sides have
	# water. Ticks go ACROSS the waterline because the 90-degree rotations
	# would lay an upright tuft on its side.
	var suffix := ""
	if Grid.contains(POND, cell + Vector2i(0, -1)):
		suffix += "n"
	if Grid.contains(POND, cell + Vector2i(1, 0)):
		suffix += "e"
	if Grid.contains(POND, cell + Vector2i(0, 1)):
		suffix += "s"
	if Grid.contains(POND, cell + Vector2i(-1, 0)):
		suffix += "w"
	var tile := "shore_water_" + suffix
	if suffix.is_empty() or kit.source_id("water", tile) < 0:
		if suffix.is_empty():
			return "" # not a bank cell at all: the caller leaves the field
		push_warning("no shore tile for suffix: %s" % suffix)
		return "water_deep"
	return tile


# ---------- what is planted ----------
func _author_beds() -> void:
	var sets: Array = layer_config("crops")["sets"]
	var bed_index := 0
	for bed_rect in BED_RECTS:
		for cell in Grid.cells(bed_rect):
			# Tilled ground is walkable to look at and to stand between, but the
			# farm's rules are enforced by the verbs, not by a fence around each
			# bed. Two furrow phases picked by hash: one tile across a 6x3 bed
			# lines every furrow up into one unbroken stripe, which is what
			# made the beds read as rectangles of striped carpet rather than dug
			# ground. The two phases keep the SAME furrow heights and differ
			# only by short erased clumps, so each furrow stays one straight
			# line across every tile.
			var soil := "soil_tilled"
			if hash_xy(cell.x, cell.y) % 2 == 1:
				soil = "soil_tilled_2"
			stamp("ground", cell, soil, true)
		if bed_index >= BED_RECTS.size() - FALLOW_BEDS:
			# fallow: the soil is authored, the crop is the player's to choose.
			# The cells are kept as data so a self-check can always find an
			# empty plot to demonstrate the sowing rules on, whatever pose the
			# player happens to be standing in.
			for fcell in Grid.cells(bed_rect):
				fallow_cells.append(fcell)
			bed_index += 1
			continue
		beds.append({ "rect": bed_rect, "crop": String(sets[bed_index % sets.size()]) })
		bed_index += 1


# ---------- the boundary, and the ring that makes it visible ----------
func _author_fence() -> void:
	# A paddock is only fenced if the rails run continuously, so every cell of
	# the outline carries rails - including the posts, whose art repeats them
	# behind the upright. The corners take the heavy upright, and a side run
	# gets one every fifth row: two rails with only corner posts read as a
	# wire strung across the paddock.
	var rail_h := fence_face(false, false)[0]
	var post_h := fence_face(false, false)[1]
	var left := RING.position.x
	var right := RING.end.x - 1
	var top := RING.position.y
	var bottom := RING.end.y - 1
	var rows: Array[int] = [top, bottom]
	for x in range(left, right + 1):
		for row in rows:
			var tile := rail_h
			if x == left or x == right:
				tile = post_h # turns take the upright
			stamp("walls", Vector2i(x, row), tile, true)
	var plain_x := RING.end.x - 1
	if boundary_x() == RING.end.x - 1:
		plain_x = RING.position.x
	for y in range(top + 1, bottom):
		# One side of the ring is the shared wall and belongs to
		# `draw_boundary`; the side away from it is a plain fence, and which
		# column is which follows the frame's boundary, never a literal here.
		# The rails have to run top-to-bottom on a side that runs away from
		# the camera: reusing the horizontal tile there is what made those
		# sides read as a fence that had fallen sideways.
		var rail_v := fence_face(false, true)[0]
		var post_v := fence_face(false, true)[1]
		var is_post := (y - top) % 5 == 0
		var tile_v := rail_v
		if is_post:
			tile_v = post_v
		stamp("walls", Vector2i(plain_x, y), tile_v, true)
	# The side this screen meets its neighbour on IS the boundary wall, and
	# is drawn by one call: jambs at the opening, rails across the rest of
	# the line, and the `fence_*` face because this side is the inside of a
	# tended field. The other area draws the same line from its side in
	# `fence_outside_*`, a heavier face, so the player who has seen this
	# fence recognises the other one whichever way round the pair sits.
	draw_boundary()


# ---------- the cottage ----------
func _author_cottage() -> void:
	var left := COTTAGE.position.x
	var right := COTTAGE.end.x - 1
	var base := COTTAGE.end.y - 1
	var door_x := COTTAGE.position.x + 3 # (18): the door column the deck opens onto
	# Every row is derived from the building's own height, so making the house
	# taller is one constant change, not a set of magic row numbers.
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
			if x == door_x and row == base:
				tile = "door_32x64" # 64px art on one cell; stamp keeps its base
			# A closed building blocks its whole footprint: an actor that reaches
			# a cell under the roof otherwise reads as standing on top of it.
			stamp("build_kit", Vector2i(x, row), tile, true)
	# Glazing is the MIDDLE wall row, derived from the same list the wall rows
	# come from: the top row is under the eave shadow, the bottom row carries
	# the door and its threshold, and a corner cell carries the turn in the
	# wall, where a window reads as a hole at the end of the house.
	var glazing_row: int = wall_rows[1]
	for offset in [-2, 2]:
		var pane := Vector2i(door_x + offset, glazing_row)
		# A window replaces the wall cell it sits on, exactly as the door does:
		# the part carries the wall's own planks behind its frame, so glazing
		# cannot punch a hole in the facade or break the plank rhythm.
		stamp("build_kit", pane, "window_32x32", true)
		# The glass is the light source, not a lamp painted inside it: the
		# anchor is at the centre of the panes (half a tile above the cell's
		# base line), the same rule as the lantern glass and the hearth core.
		light_anchors.append(Grid.feet_px(pane) + Vector2(0, -16))
	for x in range(left - 1, right + 2):
		# Both roof rows fill their whole cell; the gable ends close the roof
		# above the wall corners and are 64px so one part carries both rows with
		# its base kept on the eave line by `stamp`.
		if x == left or x == right:
			var gable := "roof_gable_left_32x64"
			if x == right:
				gable = "roof_gable_right_32x64"
			stamp("build_kit", Vector2i(x, eave), gable, true)
			continue
		stamp("build_kit", Vector2i(x, eave), "roof_eave", true)
		stamp("build_kit", Vector2i(x, ridge), "roof_ridge", true)
	# The chimney is stamped on the ridge row so its 64px art starts a row
	# higher: it pierces the roof instead of sitting flush with it.
	stamp("build_kit", Vector2i(left + 1, ridge), "chimney_32x64", true)
	for deck_x in range(PORCH.position.x, PORCH.end.x):
		# The deck is stamped on the GROUND layer, never the build kit: the
		# ground layer is what the feet stand on, so the hearth and any worker
		# on the boards draw above them instead of fighting the Y-sorted kit
		# for order. A run of 32px tiles, not one wide tile (a TileMapLayer
		# draws its neighbours over the tile). Walkable: a porch you cannot
		# stand on is a painting of a porch.
		stamp("ground", Vector2i(deck_x, PORCH.position.y), "floor_32x32", false)
	# The hearth closes the deck's west end against the wall's corner, so its
	# 32px top edge meets the wall's bottom edge: a fire built against the
	# house is what this projection can show. The light goes in the firebox
	# (20px above the cell's base line: the flame core is rows 9..15 of the
	# art), never at the middle of the object.
	stamp("build_kit", HEARTH, "hearth_32x32", true)
	light_anchors.append(Grid.feet_px(HEARTH) + Vector2(0, -20))
	# A barrel is a thing the farm keeps, so it leans against the wall's right
	# corner on the wall's own base row. Out in the open the same prop reads
	# as a brown rock. Solid, because a prop you walk through is a decal.
	stamp("build_kit", Vector2i(right + 1, base), "barrel_32x32", true)
	for cell in LAMPS:
		var post: Vector2i = cell
		stamp("build_kit", post, "lantern_post_32x64", true)
		# The glass of a 64px post sits 44px above its base. A lamp that only
		# draws a post is a prop, not a lit door: the wood's mouth lamps are
		# checked for their glass in the same way, because a door the player
		# can only find by daylight is not a door.
		light_anchors.append(Grid.feet_px(post) + Vector2(0, -44))
	# A sign is a solid prop, so it stands beside the bed and clear of the
	# lane: the cell east of the bed's FAR corner (`position.y` is the row
	# away from the camera). The lane is the row the gate opens on, and a
	# sign on it is the obstruction the player reports as "there is no way
	# into the other area" - a prop is never made walk-through to fix that.
	stamp("build_kit", SIGN, "sign_post", true)


# ---------- what this screen promises about itself ----------
func _check_own_geometry() -> void:
	# These are the claims the render makes and a screenshot cannot answer: the
	# fence is continuous, the walking line is clear from the deck to the gate
	# and through the gate, the props that stand on the ground do not block
	# the only route between the two places, and the ground the verbs read
	# (soil, water, bank) is where the lists say it is.
	var lane_row := LANE_ROW
	for x in range(boundary_x(), LANE_FROM + 1):
		var cell := Vector2i(x, lane_row)
		assert(tile_at("ground", cell) == "path_stone", "the lane is broken at %d,%d" % [cell.x, cell.y])
		assert(open(cell), "something stands on the lane at %d,%d" % [cell.x, cell.y])
	assert(open(DOOR), "the gate is not walkable")
	assert(open(SPAWN), "the spawn is not on the lane")
	# The deck feeds the lane: without the leg the lane starts in a field.
	var leg := Vector2i(PORCH.position.x + 1, LANE_ROW - 1)
	assert(tile_at("ground", leg) == "path_stone", "the deck does not reach the lane")
	assert(open(leg), "something stands on the deck's leg")
	for cell_value in road_cells:
		var cell: Vector2i = cell_value
		assert(open(cell), "a road cell is blocked")
	assert(road_cells.size() == _unique_cells(road_cells).size(), "road_cells has a duplicate")
	# Ring continuity: a gate is a gap in a run that is otherwise unbroken,
	# so every cell of the outline that is not the door must carry rails,
	# and the boundary column in particular must be walled everywhere except
	# its one opening (which `MapArea._check_boundary` then names as the door).
	var left := RING.position.x
	var right := RING.end.x - 1
	var top := RING.position.y
	var bottom := RING.end.y - 1
	for x in range(left, right + 1):
		for row in [top, bottom]:
			var cell := Vector2i(x, row)
			if cell == DOOR:
				continue
			assert(not clear_cell("walls", cell), "the fence has a gap at %d,%d" % [cell.x, cell.y])
	for y in range(top + 1, bottom):
		if y == DOOR.y:
			continue
		for x in [left, right]:
			assert(not clear_cell("walls", Vector2i(x, y)), "the fence has a gap at %d,%d" % [x, y])
	var others := 0
	for y in range(top + 1, bottom):
		if not clear_cell("walls", Vector2i(Grid.BOUNDARY_X, y)):
			others += 1
	assert(others >= (bottom - top) - 3,
		"the boundary fence does not run the full height of the screen")
	# Beds: soil under every planted cell, and the fallow plot really is bare
	# ground the player can aim at.
	var planted := 0
	for bed_value in beds:
		var bed: Dictionary = bed_value
		for cell in Grid.cells(bed["rect"]):
			assert(_is_soil(cell), "a bed cell has no furrows under it")
			planted += 1
	assert(planted > 0, "no planted bed")
	for cell in fallow_cells:
		assert(_is_soil(cell), "the fallow plot has no furrows")
	assert(not fallow_cells.is_empty(), "no fallow plot to sow into")
	# The pond: water where the rectangle is, and the walkable count already
	# excludes it, because `clear_ground` marked the cells clear.
	var pond_cells := Grid.cells(POND).size()
	var watered := 0
	for cell in Grid.cells(POND):
		if tile_at("water", cell).begins_with("water_deep"):
			watered += 1
	assert(watered == pond_cells, "the pond does not close")
	assert(open(Vector2i(POND.get_center())), "the pond is walkable")


func _is_soil(cell: Vector2i) -> bool:
	# Read back from the ground layer, never from a copy of the bed layout:
	# the verbs ask the same question the render answers, so a bed the player
	# is offered must be soil the layer has.
	return tile_at("ground", cell).begins_with("soil_tilled")


func _unique_cells(cells: Array[Vector2i]) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for cell in cells:
		var seen := false
		for other in out:
			if other == cell:
				seen = true
		if not seen:
			out.append(cell)
	return out
