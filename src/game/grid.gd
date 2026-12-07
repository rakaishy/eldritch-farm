class_name Grid
extends Node
## Shared spatial constants.
##
## A place is its own screen: `MAP_TILES` is the grid every map is authored on
## and the extent of every tile layer, so a cell means a different ground in
## each map and only the current one is ever asked. What is genuinely shared is
## the wall between two screens: it is declared twice, as `BOUNDARY_X` on the
## ground of the area a run starts in and `FAR_BOUNDARY_X` on the ground of the
## area beyond it, and a door half is one cell of each side's own fence on the
## same `BOUNDARY_ROW`. Which side of a screen that wall is on is a property of
## the pair, not of either map: `boundary_x` and `far_edge_x` answer it from the
## one constant, so an area's own layout rectangles - which belong to that area,
## never here - can extend away from the wall without anyone restating which
## edge of the screen is which. A constant in the frame that a map is asked to
## agree with is what made the old world-sized grid impossible to split.
##
## The base viewport is intentionally NOT an integer multiple of TILE (960/32 = 30,
## 540/32 = 16.875): a viewport smaller than the map is cropped at the world's
## origin rather than centred in an infinite void, so a camera range is a real
## limit that can be tested (see `CameraRig`).
const TILE := 32
const MAP_TILES := Vector2i(30, 17) # one place's screen; the world is no bigger than that
const ACTOR_CELL := Vector2i(96, 96) # 3 tiles: full sprite extent
const VIEW := Vector2i(960, 540) # 4:3, deliberately not tile-aligned

const BOUNDARY_X := 1 # the half of the shared fence the starting area draws. The wood
# lies WEST of the paddock, so that wall is the paddock's own west edge; the
# far half of the same wall, and every map's own far screen edge, are both
# derived from this one number, which is what keeps a layout that extends away
# from the wall from restating which edge of a screen is which.
const FAR_BOUNDARY_X := MAP_TILES.x - BOUNDARY_X - 1 # 28: the far area's half of the same wall
const BOUNDARY_ROW := 9 # the row the only opening in that fence is on, from either side
const BOUNDARY_TOP := 1 # every map's own ring stops one untended band short of
const BOUNDARY_BOTTOM := MAP_TILES.y - 2 # the screen's edge, and the boundary wall
# — runs that same line on both screens: the wall ends where the tended ground
# — ends, so the band reads as country beyond a fence whichever side the player
# — is standing on. `draw_boundary` and `_check_boundary` ask these two, which
# — is why the pair lives with the frame rather than in one map's file.
const NO_CELL := Vector2i(-1, -1) # sentinel: a Vector2i cannot carry null


static func in_map(cell: Vector2i) -> bool:
	# The whole of "is this cell part of the place being drawn": one screen,
	# so anything outside it is the space behind the camera, not a cell some
	# other place owns. Asking a map for a cell outside its own screen used
	# to index another area's grid and answer for ground the player could not
	# see, which is how a prop in one place blocked a walk in another.
	return cell.x >= 0 and cell.y >= 0 and cell.x < MAP_TILES.x and cell.y < MAP_TILES.y


static func boundary_x(far: bool) -> int:
	# Which column of THIS screen the shared wall stands in. A map is asked
	# whether it is the ground beyond that wall; the answer is the same on
	# every frame, and every wall, jamb, lamp, opening and road question in
	# the project reads its column from here rather than from a literal.
	return BOUNDARY_X if not far else FAR_BOUNDARY_X


static func far_edge_x(far: bool) -> int:
	# The column at the OPPOSITE end of the screen from that wall: the edge
	# a place's own ground extends to, the far edge of the frame the player
	# can walk towards, and the end of any route that runs away from the
	# door. Derived from `boundary_x` on purpose - the two ends of a screen
	# are one fact, and a map that restates either can put its fence and its
	# trees on the same column.
	return MAP_TILES.x - 1 - boundary_x(far)


static func contains(rect: Rect2i, cell: Vector2i) -> bool:
	# Rect2i has no `has`/`contains` in this build and its `end` is exclusive
	# on both axes, which a hand-written bound got wrong often enough that
	# every layout question in this project goes through here.
	return cell.x >= rect.position.x and cell.y >= rect.position.y \
		and cell.x < rect.end.x and cell.y < rect.end.y


static func cells(rect: Rect2i) -> Array[Vector2i]:
	# Every cell of a rectangle, in one list a layout or a test can walk. A
	# hand-written double loop over `range(rect.position.y, rect.end.y)` is
	# the same thing, and the row of a nested loop is a variable a later
	# statement can still read (see the GDScript trap note), so the shape
	# that can leak is not the one used here.
	var found: Array[Vector2i] = []
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			found.append(Vector2i(x, y))
	return found


static func px_cell(px: Vector2) -> Vector2i:
	return Vector2i(int(floor(px.x / TILE)), int(floor(px.y / TILE)))


static func cell_center(cell: Vector2i) -> Vector2:
	return Vector2(cell.x * TILE + TILE * 0.5, cell.y * TILE + TILE * 0.5)


static func feet_px(cell: Vector2i) -> Vector2:
	# Feet rest one pixel above the cell's bottom edge: the sprite baseline is
	# the bottom row, and the ground a foot stands on is the cell itself.
	return Vector2(cell.x * TILE + TILE * 0.5, (cell.y + 1) * TILE - 1)


static func stand_cell(feet: Vector2) -> Vector2i:
	# The cell the player is ON, which is not the cell `px_cell` reports:
	# `feet_px` puts the baseline at the bottom edge of the standing cell, and
	# a point exactly on that edge reads as the row below. The body then spans
	# three rows upward, which is why the map gate asks this and never
	# `Actor.cell()` (whose 96px origin is one row above the feet).
	return px_cell(feet + Vector2(0, -1))


static func index(cell: Vector2i) -> int:
	# One bit per cell of one screen (see `MapArea._solid`). Sizing, ordering
	# and lookup are the same arithmetic, so they cannot drift apart.
	return cell.y * MAP_TILES.x + cell.x


static func cell_from_index(i: int) -> Vector2i:
	return Vector2i(i % MAP_TILES.x, int(i / MAP_TILES.x))


static func is_start_of_row(x: int) -> bool:
	return x % TILE == 0
