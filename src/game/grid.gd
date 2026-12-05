class_name Grid
## The only place spatial constants live. Generated art, `assets/manifest.json`
## and the code all key off these numbers; anything else that hardcodes 32 or 96
## is a bug. `build()` in AssetKit asserts the manifest agrees.

const TILE := 32
const ACTOR_CELL := 96
const VIEW := Vector2i(960, 540)
const WORLD_TILES := Vector2i(48, 34)
# "no cell" is not a cell: world cells are 0-based, so the sentinel lives one
# outside the grid on both axes. One definition, because an aimed cursor that
# means "nothing" and a door list that means "no door" are the same absence, and
# `Vector2i.ZERO` is a real corner of the farm.
const NO_CELL := Vector2i(-1, -1)


static func cell_px(cell: Vector2i) -> Vector2:
	return Vector2(cell.x * TILE, cell.y * TILE)


static func feet_px(cell: Vector2i) -> Vector2:
	return Vector2(cell.x * TILE + TILE * 0.5, cell.y * TILE + TILE)


static func px_cell(px: Vector2) -> Vector2i:
	return Vector2i(floori(px.x / TILE), floori(px.y / TILE))


# The row a figure is standing IN. A sprite's feet sit on the baseline of the
# cell it is drawn in, so `feet_px(cell)` is exactly the boundary between that
# cell and the row below and `px_cell` of it reads the row below - which is
# how a probe meant to test row 17 reported itself at (21,18) and "blocked"
# for the wrong reason. Anything asking who the player is standing on has to
# lift by one pixel: at a door, the row is the whole question.
static func stand_cell(px: Vector2) -> Vector2i:
	return px_cell(px + Vector2(0, -1))


static func index(cell: Vector2i) -> int:
	return cell.y * WORLD_TILES.x + cell.x


# The inverse of index(). A plant record stores one int for its cell (that is the
# cheapest thing to keep in a parallel array), so anything that wants to show or
# reach that plant has to be able to read the int back.
static func cell_from_index(cell_index: int) -> Vector2i:
	return Vector2i(cell_index % WORLD_TILES.x, int(cell_index / WORLD_TILES.x))


static func cells(rect: Rect2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for y in rect.size.y:
		for x in rect.size.x:
			out.append(Vector2i(rect.position.x + x, rect.position.y + y))
	return out


static func in_world(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 \
		and cell.x < WORLD_TILES.x and cell.y < WORLD_TILES.y


# 4.7 has no point-containment helper on Rect2i (neither `has` nor
# `contains`); Rect2 does have `has_point`.
static func contains(rect: Rect2i, cell: Vector2i) -> bool:
	return cell.x >= rect.position.x and cell.x < rect.end.x \
		and cell.y >= rect.position.y and cell.y < rect.end.y
