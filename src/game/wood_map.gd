class_name WoodMap
extends MapArea
## The wood: the second place on the farm, and the one the player reaches by
## walking west on the cobbles until the fence opens.
##
## This map exists because the ground here is worked by different rules. Nothing
## in it was planted by the player, so sowing is not a job this ground answers
## to: `verbs` names the ones it does, and `FarmWork` refuses the rest as the
## map rather than as the sky or the seed table. What is genuinely different
## here is `gather` - take the seed and leave the plant - which is the only verb
## that puts a seed back into the store, and the reason the farm's store is not
## a one-way account.
##
## The layout rule that makes this a place and not scenery: the road is the
## wood's near row, so the treeline stands one row north of the cobbles, the
## understory starts at the near edge rather than halfway back, and two lit posts
## flank the opening in the fence. A second area with no opening the player can
## find from where they stand reads as a hill painted beyond the fence.

const MAP_ID := "wood"

# The stand itself is the frame's seam constant (`GameWorld.WOOD`): x 1..13,
# y 2..17, north-west of the paddock, clear of the pond (its shore ring starts
# at row 21) and clear of the west fence at column 16. The wood's south row IS
# the road, so the trees stand one row north of the cobbles and the player
# gathers from the road without walking through a trunk.
const APPROACH := Vector2i(GameWorld.WEST_GATE.x - 1, GameWorld.YARD_ROW)


func _init() -> void:
	id = MAP_ID
	# The stand, widened to the fence line its door is in, and south to the row
	# the mouth lamps stand on: every cell the wood's own art draws on belongs
	# to it (the south lamp is BASED at `YARD_ROW + 2` and its 64px body
	# covers that row and the one above it), and so does the strip of grass
	# outside that fence, because that is where a player stands while they
	# gather the stand's near row. Answering "where am I" at the fence the
	# player can see, rather than somewhere among the trees, is what makes
	# two areas feel like two places. Registered second, which is what gives
	# it that overlap (see `map_area.gd`). Several cells inside this
	# rectangle are grass and not litter - the shoulder, the cobbles, the
	# apron - and `GameWorld.grows_wild` reads the GROUND, not these bounds,
	# so the wood offers nothing to gather there: a map may be bigger than
	# the stand it covers, and the self-check asks the two questions apart.
	bounds = Rect2i(GameWorld.WOOD.position, Vector2i(
		GameWorld.WEST_GATE.x - GameWorld.WOOD.position.x,
		GameWorld.WOOD.size.y + 2))
	verbs = [
		MapArea.VERB_GATHER, MapArea.VERB_WATER, MapArea.VERB_REAP, MapArea.VERB_UPROOT,
	]
	# The cobbles inside the trees: a run that started here would stand on the
	# walked way, which is the ground this map is entered on.
	spawn = Vector2i(6, GameWorld.YARD_ROW)
	# The other half of the farmstead's door. `GameWorld._check_maps` requires
	# the two maps to name each other's cell, so a route that stops at the
	# fence cannot be drawn.
	join(APPROACH, PaddockMap.MAP_ID, GameWorld.WEST_GATE)


func author(world: GameWorld) -> void:
	_author_floor(world)
	var trunks := _author_trunks(world)
	_author_understory(world, trunks)
	_author_lamps(world)


func _author_floor(world: GameWorld) -> void:
	var litter := world.names_starting_with("ground", "leaf_litter")
	assert(litter.size() > 1, "the wood needs two litter phases")
	# The wood's floor is a ground tile, not a prop: the player walks on it, and
	# the Y-sorted trees and wild plants sort against it the way a worker sorts
	# against the deck. The two phases are picked by hash for the same reason
	# the soil pair is - one litter tile rules the fallen matter into lines.
	# The floor covers the whole stand including the row the road runs on, with
	# the cobbles asked about first: leaf litter that stopped a row short of
	# the path would leave a band of grass between the cobbles and the trees,
	# and a player standing on the road would be standing on the paddock's
	# ground while looking into the wood.
	var stand := GameWorld.WOOD
	for y in range(stand.position.y, stand.position.y + stand.size.y):
		for x in range(stand.position.x, stand.position.x + stand.size.x):
			if world.is_road(x, y):
				continue
			world.stamp("ground", Vector2i(x, y),
				litter[world.hash_xy(x, y) % litter.size()], false)


# What stands in the wood is decided before anything is stamped, because a stamp
# covers a cell and the trees, the hedges and the forage rows must not land on
# each other: a tree in the middle of a forage row reads as a trunk growing out
# of a garden, and a plant in front of a trunk is invisible behind its canopy.
# The trunks are returned so the understory can be asked about them - one list,
# read once, instead of a second guess about where the trees are.
func _author_trunks(world: GameWorld) -> Dictionary:
	var walls := "walls"
	var tree_kinds := world.names_starting_with(walls, "tree_")
	assert(tree_kinds.size() > 1, "the wood needs two tree kinds")
	var stand := GameWorld.WOOD
	var back := stand.position.y
	var near := stand.position.y + stand.size.y - 2 # the row above the road
	var tree: Array[Vector2i] = []
	for y in range(stand.position.y + 1, near + 1, 2):
		# the wood's own fence line, on both edges: a wood with no edge at all
		# floats into the grass, and the trunk line is what says the ground
		# under it is a different place
		tree.append(Vector2i(stand.position.x, y))
		tree.append(Vector2i(stand.position.x + stand.size.x - 1, y))
	for x in range(stand.position.x + 2, stand.position.x + stand.size.x - 1, 3):
		tree.append(Vector2i(x, back)) # the back of the stand, on its own top row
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
		# eldritch half. Tall art is stamped from its own base cell; `stamp`
		# writes the rows above.
		world.stamp(walls, cell,
			tree_kinds[world.hash_xy(cell.x, cell.y) % tree_kinds.size()], true)
	for x in range(stand.position.x + 1, stand.position.x + stand.size.x - 1):
		var cell := Vector2i(x, back)
		if planted.has(cell):
			continue # the trunk does the job there
		# A hedge is a length of boundary, so it is stamped where the wood has
		# an edge. It fills its cell top to bottom, so a lone hedge between two
		# trunks would read as a bush rather than a wall; along the back row it
		# is a wall, and it is the same reason a fence line gets a post every
		# fifth row rather than only at the ends.
		world.stamp(walls, cell, "hedge", true)
	return planted


func _author_understory(world: GameWorld, trunks: Dictionary) -> void:
	var stand := GameWorld.WOOD
	var back := stand.position.y
	var near := stand.position.y + stand.size.y - 2
	# The understory: the gaps between the trunks and the road. A plant is only
	# listed where nothing stands and nothing stands in front of it - a tree one
	# row south draws its canopy over this cell, and a crop that cannot be seen
	# is a crop that cannot be gathered. Then a hash thins it and jitters the
	# lattice, because an even grid of plants at even spacing is what a BED
	# looks like, and this is the half of the farm nobody planted. The lattice
	# says how thick the understory is; the hash decides that the same wood is
	# the same stand every run, which is what keeps a capture pair a fair
	# comparison. It is counted up FROM the near edge, because the wood has
	# to offer something to the player the moment they step off the cobbles:
	# an understory that only starts halfway back is a plot to hunt for, which
	# is the same complaint as a door that is hard to find.
	var seen: Dictionary[Vector2i, bool] = {}
	for y in range(near - 1, back - 1, -3):
		for x in range(stand.position.x + 2, stand.position.x + stand.size.x - 1, 2):
			if world.hash_xy(x, y) % 4 == 0:
				continue
			var cell := Vector2i(x + world.hash_xy(x, y) % 2, y + world.hash_xy(y, x) % 2)
			if seen.has(cell) or trunks.has(cell) or trunks.has(cell + Vector2i(0, 1)):
				continue
			# The self-check re-reads this from the ground layer rather than
			# trusting this loop, which is what keeps `grows_wild` honest.
			seen[cell] = true
			world.forage_cells.append(cell)


func _author_lamps(world: GameWorld) -> void:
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
	for post in [
		Vector2i(GameWorld.FARMSTEAD.position.x - 1, GameWorld.YARD_ROW - 1),
		Vector2i(GameWorld.FARMSTEAD.position.x - 1, GameWorld.YARD_ROW + 2)]:
		world.stamp("build_kit", post, "lantern_post_32x64", true)
		world.light_anchors.append(Grid.feet_px(post) + Vector2(0, -44))
