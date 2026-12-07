class_name WoodMap
extends MapArea
## The wood: the other screen, reached by walking west on the cobbles until
## the fence opens. It is authored in its own grid, and it is the far side of
## the same wall: this map's (27,9) is its door and (28,9) its gate, the
## farmstead's (2,9) is its door and (1,9) its gate - one cell of each area's
## own fence, and no cell of one screen is a cell of the other — so the two
## places cannot be drawn, walked or worked at the same time.
##
## What is genuinely different here is `gather`: take the seed and leave the
## plant. Nothing in this screen was planted by the player, so sowing is not a
## job this ground answers to, and `FarmWork` refuses that key as the map
## ("wood does not sow here: this ground works gather, water, reap, uproot"),
## which is a third kind of news beside the sky's and the seed store's. Gather
## is also the only verb that puts a seed back into the store, so the farm's
## account is not one-way: a player who runs out of seed in the paddock walks
## this road and fills the hand from the wild plants.
##
## Layout rules this screen holds to, all asserted below:
##  - the road is the wood's own walked row and it reaches the door: an
##    opening on a row with no path is a gate left open for no reason;
##  - the litter floor covers the stand and asks the road first, so the
##    ground under the trees reads as a different place from the cobbles;
##  - the understory starts at the near edge, so the wood offers something
##    the moment the player steps off the cobbles;
##  - what stands in the wood is decided before anything is planted, because
##    a plant one row in front of a trunk is invisible behind its canopy;
##  - two lit posts flank the door, on this side of the fence.

const MAP_ID := "wood"

# The stand of trees runs from this screen's own far edge up to the column
# before its half of the shared wall. The wall stands at `boundary_x()`, and
# the strip beyond it is grass "beyond the fence" - the same reading the other
# area has on its far side, on whichever side of the picture that is. A wood
# that grew up against the fence would hide the gate in trunks, and a wood
# that stopped short of the far edge would read as a copse in a field.
const STAND_WEST := Grid.MAP_TILES.x - 1 - Grid.FAR_BOUNDARY_X # = Grid.far_edge_x(true)
const STAND := Rect2i(STAND_WEST, Grid.BOUNDARY_TOP,
	Grid.FAR_BOUNDARY_X - STAND_WEST, Grid.MAP_TILES.y - Grid.BOUNDARY_TOP * 2)
const APPROACH := Vector2i(Grid.FAR_BOUNDARY_X - 1, Grid.BOUNDARY_ROW) # (27,9)
const ROAD_ROW := Grid.BOUNDARY_ROW
# The road is one route seen from both ends, so this map's cobbles run from
# its own gateway, under the trees, towards the far edge of the screen. The
# stones stop where the far edge's own wall of trunks stands, because a route
# that ends in open litter is a field the wood does not have; the strip
# beyond the wall is grass, which is where the other place stands. Where the
# route ends is one expression, `_road_far_x`, that both the authoring pass
# and the check read - it is not a constant a second place can restate.

# A 64px post marks the row it draws over as solid too, so the pair that
# flanks the gate is based a row above and two rows below the road: based at
# ROAD_ROW - 1 its own body would stand IN the cobbles and mark the walking
# line solid. Measured in the first attempt at this layout: the gate came back
# unwalkable for no visible reason.
const LAMPS: Array[Vector2i] = [
	Vector2i(APPROACH.x, ROAD_ROW - 1), Vector2i(APPROACH.x, ROAD_ROW + 2),
]

# The mouth stand: a handful of plants the player can reach the instant they
# arrive, on the near side of the trees. A wood whose understory starts
# halfway back is a plot to hunt for, which is the same complaint as a door
# that is hard to find. These cells are authored first so nothing a trunk
# lands on can hide them, and the self-test's gather pose is this cell.
const MOUTH: Array[Vector2i] = [
	# Every cell here is on the side of the door the trees are on - away from
	# this map's own wall - because the ground beyond the wall is grass the
	# player can already see from the gate. Two of the four sit on the door's
	# own north/south rays, which is what `_mouth_reachable` asks: arriving
	# is enough to have something to gather, without a turn into the trees.
	Vector2i(APPROACH.x, APPROACH.y - 3), Vector2i(APPROACH.x - 2, APPROACH.y - 1),
	Vector2i(APPROACH.x - 2, APPROACH.y + 1), Vector2i(APPROACH.x, APPROACH.y + 3),
]

# Where the trunks stand. Decided before the understory: a trunk in the middle
# of a forage row reads as a tree growing out of a garden, and a plant one row
# in front of a trunk is invisible behind its canopy. The bands leave the
# road row and the mouth clear, so the route and the near ground stay open,
# and they leave the monolith stand clear too: a trunk against a standing
# stone reads as one object, not two.
const TRUNK_ROWS: Array[int] = [3, 6, 13]
const TRUNK_STEP := 5 # every fifth column, offset per row so the rows do not
# line up into an avenue: an avenue of trunks reads as an orchard.
const GROVE: Array[Vector2i] = [
	Vector2i(25, 8), Vector2i(26, 7), Vector2i(25, 12), Vector2i(26, 13),
]

# Hedges are a wall only where the wood has an edge, so the only hedge ROWS
# here are the stand's far boundary (the row the frame ends on) and the ring
# around the monolith: a hedge with nothing behind it is a bush, and the row
# that used to run across the middle of the map is this map's floor now.
const HEDGE_ROWS: Array[int] = [STAND.position.y]

# The monolith: one standing stone the trees grow around, with its own hedge
# ring and two boulders at its feet. `monolith_32x64` and `stone_small` are
# declared art, and a declared part nothing stamps is dead art -- so the wood
# raises them, and the ring is what makes the stone a PLACED thing rather than
# a rock that happens to be tall. Its 64px art is written one row north, so
# the ring is the three cells that art does not cover: a hedge across the
# head would read as a stone growing out of a hedge.
const MONOLITH := Vector2i(23, 4)
const MONOLITH_RING: Array[Vector2i] = [
	Vector2i(MONOLITH.x - 1, MONOLITH.y), Vector2i(MONOLITH.x + 1, MONOLITH.y),
	Vector2i(MONOLITH.x, MONOLITH.y + 1),
]
const BOULDERS: Array[Vector2i] = [
	Vector2i(MONOLITH.x + 2, MONOLITH.y + 1), Vector2i(MONOLITH.x - 2, MONOLITH.y + 1),
]


func _init() -> void:
	id = MAP_ID
	verbs = [
		MapArea.VERB_GATHER, MapArea.VERB_WATER, MapArea.VERB_REAP, MapArea.VERB_UPROOT,
	]
	# A run that starts here stands at the wood's own door, on the road,
	# facing the way it came in. `main.gd` only starts a run in the FIRST
	# registered map, so this spawn is what a `--map wood` demonstration uses;
	# `assert_own_rules` asks that the cell is open, so a layout that built
	# something over its own door fails at build time.
	spawn = APPROACH
	# The wood is the ground BEYOND the wall: its face of the fence is the
	# heavier one, its half of the boundary stands on its own far column, and
	# the strip of grass the player sees from the gate belongs to the other
	# place. One value states all of that, and `boundary_x`, `far_x` and
	# `draw_boundary` read it.
	far_side = true
	# The wood's half of the door: the cell of its own grid the wall's opening
	# stands in. The way out is derived from the door's own cell - away from
	# this screen's centre - so each side opens out of its own place, and
	# neither map states a direction.
	join_edge(APPROACH, PaddockMap.MAP_ID)


func lay_out() -> void:
	# The road is authored before the floor, exactly as the paddock authors its
	# lane first: the litter pass then asks the ground layer which cells are
	# walked instead of re-deriving the road from a list of its own.
	draw_ground_base()
	_author_road()
	_author_litter()
	_author_stands()
	_author_fence()
	_author_understory()
	_check_own_geometry()


func _road_far_x() -> int:
	# Where this map's half of the route stops: two columns inside its own
	# far edge, which is where the far edge's wall of trunks stands, so the
	# route ends AT something the player could walk up to rather than in
	# open ground. Authoring and the check both read this one expression.
	return far_x() + 2


func _author_road() -> void:
	# The same `path_stone` tile the other area's lane uses, asked from this
	# map's own grid: two stone tiles would read as two roads, and one
	# cobbled line that ends at a gate the player can see is the route. The
	# road starts ON the opening's own column (`boundary_x()`): an opening
	# with no stones in it is a gap in a fence rather than a gate, and
	# `MapArea._check_boundary` asks each screen for cobbles under its own
	# half of the threshold. It then runs away from the wall, under the
	# trees, to `_road_far_x`; the strip beyond the fence belongs to the
	# other place and is grass here.
	for x in range(_road_far_x(), boundary_x() + 1):
		var cell := Vector2i(x, ROAD_ROW)
		stamp("ground", cell, "path_stone", false)
		road_cells.append(cell)


func _author_litter() -> void:
	# The wood's floor is a GROUND tile, not a prop: the feet stand on it, so
	# a worker under the trees sorts above it the way the ground asks for.
	# It covers the stand INCLUDING the row the road runs on, and asks the
	# layer which cells are walked first: litter that stopped a row short of
	# the cobbles left a band of grass between the path and the trees, and a
	# player on the road was standing in the paddock while looking into the
	# wood. Two phases follow the soil-pair rule: same speckle rhythm,
	# differing only by short erased spans, or the ground rules itself into
	# lines.
	var litter := names_starting_with("ground", "leaf_litter")
	assert(not litter.is_empty(), "the wood has no litter in the manifest")
	for y in range(Grid.MAP_TILES.y):
		# The floor runs under this map's own wall and up to the screen's far
		# edge: grass only beyond the fence, on either side of it.
		for x in range(far_x(), boundary_x() + 1):
			var cell := Vector2i(x, y)
			if tile_at("ground", cell) == "path_stone":
				continue # the road answers first, everywhere it exists
			var tile := litter[hash_xy(x, y) % litter.size()]
			stamp("ground", cell, tile, false)


# ---------- what stands ----------
func _author_stands() -> void:
	# Trunks first, then hedges, then the understory: order is a rule here,
	# because the understory pass asks this list to stay out of the trees.
	var trunks: Array[Vector2i] = []
	for x in range(STAND.position.x, STAND.end.x, 2):
		# The stand's own north and south rows take a trunk every fourth
		# column, starting from its edge: a screen that ends in open grass
		# with one tree in it reads as a park, and the wood has to look like
		# it continues past the frame on every side it can be seen from.
		if (x - STAND.position.x) % 4 == 0:
			trunks.append(Vector2i(x, STAND.position.y))
			trunks.append(Vector2i(x, STAND.end.y - 1))
	for y in range(STAND.position.y, STAND.end.y, 2):
		# The far edge of the screen gets the same treatment as its top and
		# bottom: a line of trunks one column inside the frame, so the wood
		# ends where the trees close in rather than where the picture does.
		# A raw edge of leaf litter reads as a crop, and it is the one edge
		# the player can walk to and find nothing at. The road's own row stays
		# open, because the route out of the door has to end in something a
		# player could keep walking towards, not in a trunk.
		if y == ROAD_ROW:
			continue
		trunks.append(Vector2i(far_x(), y))
	for row in TRUNK_ROWS:
		var offset: int = (row * 7) % TRUNK_STEP
		for x in range(STAND.position.x + 1 + offset, STAND.end.x, TRUNK_STEP):
			trunks.append(Vector2i(x, row))
	for cell in GROVE:
		trunks.append(cell)
	# Trees, hedges and the standing stone are the `walls` layer: that is where
	# the manifest declares their art (the same layer the fence lives on, since
	# both are vertical scenery on the 32 grid). `stamp` looks a name up in the
	# layer it is asked for, so asking a tree from the build kit would push
	# "no such tile" and leave this wood with nothing standing in it.
	for cell in trunks:
		var kind := "tree_bare_32x64"
		if hash_xy(cell.x * 3, cell.y * 5) % 2 == 0:
			kind = "tree_dark_32x64"
		stamp("walls", cell, kind, true)
	var hedge := names_starting_with("walls", "hedge")
	assert(not hedge.is_empty(), "the wood has no hedge in the manifest")
	for row in HEDGE_ROWS:
		for x in range(STAND.position.x, STAND.end.x):
			# A hedge that fills its cell is a wall, so it stays where the
			# wood has an edge. It never crosses the boundary column: the
			# fence is the boundary, and a hedge in front of the gate is
			# the obstruction the player reads as "there is no way out".
			stamp("walls", Vector2i(x, row), hedge[hash_xy(x, row) % hedge.size()], true)
	# The monolith, its ring, its boulders - asked for in that order, so no
	# smaller part is ever drawn over the stone's base. The row the 64px art
	# writes to belongs to the stone itself: a hedge across its head would read
	# as a stone growing out of a hedge.
	stamp("walls", MONOLITH, "monolith_32x64", true)
	for cell in MONOLITH_RING:
		stamp("walls", cell, hedge[hash_xy(cell.x, cell.y) % hedge.size()], true)
	for cell in BOULDERS:
		stamp("walls", cell, "stone_small", true)
	# The mouth stand is data, not scenery: these are the cells the game fills
	# with wild plants, and the nearest thing the player can gather on arrival.
	for cell in MOUTH:
		forage_cells.append(cell)


func _author_understory() -> void:
	# Counted UP from the near edge so the wood offers something as soon as
	# the player steps off the cobbles, then thinned by the same hash the
	# floor uses and jittered by two more reads: an even lattice of wild
	# plants reads as a planted bed, which is exactly what this map is NOT.
	var rows: Array[int] = [ROAD_ROW + 2, ROAD_ROW + 1, ROAD_ROW - 2, ROAD_ROW - 3]
	for row in rows:
		if row < STAND.position.y or row >= STAND.end.y:
			continue
		for x in range(STAND.position.x, STAND.end.x):
			var jitter := hash_xy(x * 5, row * 11) % 4
			if (x + jitter) % 4 != 0:
				continue
			var cell := Vector2i(x + jitter, row)
			if not Grid.in_map(cell) or forage_cells.has(cell):
				continue
			if _trunk_one_row_south(cell):
				continue # a plant in front of a trunk is invisible behind it
			if not clear_cell("walls", cell):
				continue # the stone's ring and its boulders are not ground to grow in
			forage_cells.append(cell)


func _trunk_one_row_south(cell: Vector2i) -> bool:
	# A trunk's own base cell, or the row its tall art is written to, both
	# hide a plant one row north of it - as do the hedge rows and the
	# stone, which is why the question is asked of the `walls` layer: that is
	# where every part of this screen's vertical scenery is declared, so one
	# question covers all of it.
	for offset in [-1, 0]:
		if not clear_cell("walls", cell + Vector2i(0, offset)):
			return true
	return false


func _author_fence() -> void:
	# The same boundary the farmstead draws, from the outside: `fence_outside_*`
	# is a heavier face, and the jamb pair and the continuous rails come from
	# the same call both maps use. Two mouth lamps stand with it, on this
	# side, so the door is legible after dark from either screen - a door the
	# player can only find by daylight is not a door.
	draw_boundary()
	for cell in LAMPS:
		var post: Vector2i = cell
		stamp("build_kit", post, "lantern_post_32x64", true)
		light_anchors.append(Grid.feet_px(post) + Vector2(0, -44))


# ---------- what this screen promises about itself ----------
func _check_own_geometry() -> void:
	# The route, the ground it is worked by, and the lit door: the three
	# things a player asks about when they arrive in a place they cannot
	# see the whole of.
	assert(open(APPROACH), "the wood's door is not walkable")
	assert(spawn == APPROACH, "a run that starts here does not start at the door")
	var walked := 0
	for x in range(_road_far_x(), boundary_x() + 1):
		var cell := Vector2i(x, ROAD_ROW)
		assert(tile_at("ground", cell) == "path_stone", "the road is broken")
		assert(open(cell), "something stands on the road")
		walked += 1
	assert(road_cells.size() == walked,
		"the wood's road is not the line from its own door to its far edge")
	# A screen edge the player can walk to with nothing at it is a missing
	# boundary, and this is the one edge that is not a wall: the wood ends
	# where its trees close in, so the far column has to carry them.
	var far_line := 0
	var far_column := far_x()
	for row in range(Grid.MAP_TILES.y):
		var edge := Vector2i(far_column, row)
		if tile_at("walls", edge).begins_with("tree"):
			far_line += 1
		elif row != Grid.BOUNDARY_ROW:
			assert(not tile_at("walls", edge).begins_with("fence"),
				"the wood's far edge is fenced and treed at once")
	assert(far_line >= 4, "the wood's far edge ends in open ground")
	var litter_cells := 0
	for cell in forage_cells:
		assert(grows_wild_here(cell), "a forage cell is not on the wood's floor")
		assert(aimable_from(cell),
			"a forage cell has nowhere to stand and aim from: %d,%d" % [cell.x, cell.y])
		litter_cells += 1
	assert(litter_cells >= 6, "the wood's understory is too thin to gather from")
	for cell in MOUTH:
		assert(forage_cells.has(cell), "the mouth stand was not planted")
	assert(_mouth_reachable(), "nothing to gather within reach of the door")
	# Trunks must actually block: a prop the player walks through is a decal.
	# Counted from the layer the trunks are drawn on, so the check follows
	# whatever the planting pass decided instead of redrawing its grid here
	# and drifting from it (which is how a layout edit reads as a broken rule).
	var trees := names_starting_with("walls", "tree")
	assert(not trees.is_empty(), "the wood has no tree in the manifest")
	var standing := 0
	for y in range(STAND.position.y, STAND.end.y):
		for x in range(STAND.position.x, STAND.end.x):
			var drawn := tile_at("walls", Vector2i(x, y))
			if not trees.has(drawn):
				continue
			assert(not open(Vector2i(x, y)),
				"a trunk is walk-through at %d,%d" % [x, y])
			standing += 1
	assert(standing >= 4, "the wood has too few trunks to read as a wood")
	# The boundary itself is NOT re-checked here: `MapArea._check_boundary`
	# asks both screens the same question about the same line - exactly one
	# opening, at the door that place declared, with heavy jambs, cobbles up
	# to it on both sides, and at least two lamp posts at its mouth that
	# carry a light anchor. A claim stated once is a claim both maps have to
	# answer, which is what keeps the two ends of the door in step.


func grows_wild_here(cell: Vector2i) -> bool:
	# What the render shows, read from the ground layer: the wood grows things
	# because its floor is leaf litter. A map's rectangle is not the test -
	# claimed grass offers nothing either - so the question is asked of the
	# ground, the same way `FarmWork` asks it of the cell under the cursor.
	return tile_at("ground", cell).begins_with("leaf_litter")


func _mouth_reachable() -> bool:
	# The self-test's pose: stood at the door and looking north, one of the
	# cells within REACH has to carry a wild plant. Asserted here so a layout
	# edit that moves the understory away from the gate fails as the layout,
	# not as a gather test that cannot find a plant.
	# Asked the same way a press asks: from an open cell along one of the four
	# facings, within REACH. The door's own rays are the ones the MOUTH stand
	# fills, so "arriving is enough" stays true without naming a direction.
	for direction in AIM_DIRS:
		for step in range(1, REACH + 1):
			if forage_cells.has(APPROACH + direction * step):
				return true
	return false
