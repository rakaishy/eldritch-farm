class_name Actor
extends Sprite2D
## Kinematic grid mover: no physics body, no RigidBody, no CharacterBody. The
## node position IS the feet, which makes it the collision point and the Y-sort
## key at the same time - that single point is what holds the 2.5D read together.

const SPEED := 210.0                   # px/s, always delta-scaled
const ANIM_FPS := 8.0                # stepped pixel timing, never interpolated
const FEET_HALF := Vector2(11, 5)    # the collision box, under the sprite mass

var world: GameWorld = null
var facing_name := "down" # the manifest row name the sprite is showing, read by FarmWork
var held := Vector2.ZERO
 # `walk=door` on the run line: the direction a headless run is holding. A
 # still never presses a key, so a capture meant to show a border crossing
 # has to say so, exactly as `place=` says where to stand and `facing=` which
 # way to look. Read through `_read_input`, so the shot takes the same path
 # a held key takes - turn, walk, ask the door - and not a shortcut around it.
var _anim_time := 0.0
var _row_for: Dictionary = {} # facing name -> row index, from the manifest
var _dir_row := 0
var _frames := 1
var _frame_px := Vector2i.ZERO
var _walk_sheet: Texture2D = null
var _work_sheet: Texture2D = null
var _work_frames := 0
var _working := false
var _work_time := 0.0


func configure(world_ref: GameWorld, sheet: Texture2D, frames: int, frame_px: Vector2i, row_dir: Array[String]) -> void:
	world = world_ref
	assert(sheet != null, "actor sheet missing")
	assert(frames > 1 and frame_px.x > 0 and frame_px.y > 0, "actor frames/frame_px must be real")
	texture = sheet
	_frames = frames
	_frame_px = frame_px
	_walk_sheet = sheet
	hframes = frames
	vframes = maxi(1, int(sheet.get_height() / frame_px.y))
	for index in row_dir.size():
		_row_for[row_dir[index]] = index
	assert(vframes >= _row_for.size(), "walk sheet has fewer rows than row_dir claims")
	# the cell is drawn centred on the node; lifting it by half a frame puts
	# the sprite's feet exactly on position, which the Y-sort then reads.
	offset = Vector2(0, -frame_px.y * 0.5)
	# Where a run begins is the first registered map's own spawn cell: the
	# actor has no coordinate of its own, so moving the start - or choosing a
	# different map to start in - is a change to that map, not to this file.
	# `--place` overrides it afterwards for a capture that needs a worker
	# somewhere specific.
	var start := world_ref.start_map()
	assert(start != null, "no map to stand in")
	position = Grid.feet_px(start.spawn)


func cell() -> Vector2i:
	return Grid.px_cell(position)


func _physics_process(delta: float) -> void:
	if world.transitioning():
		# The screen is changing: the ground under these feet is not decided
		# yet, and a player who kept stepping through the dark would read the
		# two screens as one long sheet panning past. Hold the last frame
		# instead: the walk stops at the line, and the next frame after the
		# swap is an ordinary frame on new ground.
		return
	var wanted := _read_input()
	if wanted.length_squared() <= 0.0:
		if _working:
			# Standing still is not the end of the shot: the work pose runs to
			# its settle and hands the figure back on its own.
			_advance_work(delta)
		else:
			_anim_time = 0.0
			frame = _dir_row * hframes
		return
	_face(wanted)
	_walk(wanted * SPEED * delta)
	if _working:
		_advance_work(delta)
	else:
		_advance_anim(delta)


func _face(wanted: Vector2) -> void:
	var intended := _facing_name(wanted)
	# Which row to draw is an art-availability question; which way the player
	# looks is not. A sheet with three rows mirrors the fourth, and the aim still
	# follows the direction the player pressed, so the two are recorded apart.
	facing_name = intended
	_show_row(intended)


func turn_to(row_name: String) -> void:
	# Stand still and look: the aim ray and the sprite both follow the name.
	# Split out because _physics_process only calls _face when a key is held, so
	# `--facing up` on a headless capture used to aim the verbs while the figure
	# kept drawing the down row - the four art rows were invisible to a shot.
	assert(_row_for.has(row_name), "facing= must name a row the sheet has")
	facing_name = row_name
	_show_row(row_name)


# Applies the row to the node: the band, and the mirror when the sheet only has
# one of a horizontal pair. Setting the frame here, not only in the idle branch
# of `_physics_process`, keeps "the drawn frame always belongs to the row that
# is showing" an invariant instead of an order dependency - the gate asserts it,
# and a turn that lands without a following physics step used to leave the old
# band drawn while `flip_h` and the aim ray had already moved.
func _show_row(requested: String) -> void:
	var facing := requested
	flip_h = false
	if not _row_for.has(facing):
		# Only a sheet missing this row mirrors its opposite, and only a
		# horizontal pair mirrors cleanly: four rows means no mirroring at all,
		# which is why the art pass drew them.
		var mirrored := _opposite(facing)
		if not _row_for.has(mirrored):
			facing = "down" if _row_for.has("down") else _first_row_name()
		else:
			facing = mirrored
			flip_h = true
	_dir_row = int(_row_for.get(facing, 0))
	frame = _dir_row * hframes


func row_names() -> Array:
	# The facing rows the sheet actually has, in manifest order. FarmWork and
	# the gate iterate this instead of hardcoding a direction list, the same rule
	# the loader follows for frame counts.
	return _row_for.keys()


func set_work_sheet(sheet: Texture2D, frames: int) -> void:
	# The work pose is a second sheet over the same cell and the same rows: the
	# figure answers a landed verb with it for one shot, then the walk sheet
	# takes over again. Held apart from configure() so the resting state and the
	# answer to an action are two declarations, not one overloaded argument.
	assert(sheet != null, "work sheet missing")
	assert(frames > 1, "work frames must be real")
	_work_sheet = sheet
	_work_frames = frames


func play_work() -> void:
	# A verb landed: play wind-up, strike and settle once. A second press while
	# the shot is playing does not restart it - the pose is the answer to an
	# action, and re-arming it on every press would turn a held key into a
	# flicker instead of a motion.
	if _work_sheet == null or _working:
		return
	_working = true
	_work_time = 0.0
	texture = _work_sheet
	hframes = _work_frames
	vframes = maxi(1, int(_work_sheet.get_height() / _frame_px.y))
	frame = _dir_row * hframes


func end_work() -> void:
	# End the shot without waiting it out. The walk sheet is the resting state,
	# and anything that needs the figure standing - the gate's walk-cycle block,
	# a review still that asked for neither pose - asks for it here.
	if not _working:
		return
	_working = false
	texture = _walk_sheet
	hframes = _frames
	vframes = maxi(1, int(_walk_sheet.get_height() / _frame_px.y))
	_anim_time = 0.0
	frame = _dir_row * hframes


func working() -> bool:
	return _working


func _advance_work(delta: float) -> void:
	# Stepped, never interpolated, at the same rate the walk cycle runs: the
	# shot is three frames long, so at 60 fps it lasts a little over a third of
	# a second - long enough to read as a motion, short enough that a field of
	# presses never leaves the figure mid-strike.
	_work_time += delta
	var step := int(_work_time * ANIM_FPS)
	if step >= _work_frames:
		end_work()
		return
	frame = _dir_row * hframes + step


func lamp_glass() -> Vector2:
	# Where the lamp's glass sits inside the drawn cell, relative to the node
	# (which IS the feet): the frame's top-left is node + (-48, -96), and the
	# art puts the glass at columns 61..69, rows 57..63 - so its centre is
	# (+17, -36). A row whose image reads left-facing puts it on the other hand:
	# the sheet's `left` row is mirrored art, and `flip_h` mirrors it at runtime.
	var mirrored := flip_h
	var left_row := int(_row_for.get("left", -1))
	if left_row >= 0 and _dir_row == left_row:
		mirrored = not mirrored
	return Vector2(-18.0, -36.0) if mirrored else Vector2(17.0, -36.0)


func _facing_name(wanted: Vector2) -> String:
	# The oblique read has four directions, so a pressed diagonal resolves to the
	# axis that moved further, and the row name comes from the manifest's row_dir.
	var vertical := "down" if wanted.y > 0.0 else "up"
	var horizontal := "right" if wanted.x > 0.0 else "left"
	var candidates: Array[String] = [vertical, horizontal]
	if absf(wanted.x) > absf(wanted.y):
		candidates = [horizontal, vertical]
	for name in candidates:
		if _row_for.has(name):
			return name
	return candidates[0]


func _opposite(facing: String) -> String:
	match facing:
		"down":
			return "up"
		"up":
			return "down"
		"left":
			return "right"
		"right":
			return "left"
	return facing


func _first_row_name() -> String:
	if _row_for.is_empty():
		return "down"
	return String(_row_for.keys()[0])


func _walk(step: Vector2) -> void:
	# axis-separated so brushing a wall never kills forward motion. At 60 fps a
	# 210 px/s step is 3.5px, well under half a tile, so no swept test is needed.
	var before := position
	if _feet_clear(position + Vector2(step.x, 0.0)):
		position.x += step.x
	if _feet_clear(Vector2(position.x, position.y) + Vector2(0.0, step.y)):
		position.y += step.y
	# One place's screen, not a shared world: the edge of the map is where this
	# place ends. `open()` already refuses a cell off the grid, so this clamp
	# only stops a player who walked to the boundary's own opening.
	position.x = clampf(position.x, 0.0, Grid.MAP_TILES.x * Grid.TILE)
	position.y = clampf(position.y, 0.0, Grid.MAP_TILES.y * Grid.TILE)
	_ask_door(before, position)


func _ask_door(from: Vector2, to: Vector2) -> void:
	# The step passed the line of an opening this map declares, so the walk
	# has left this place. `GameWorld.enter` starts the fade; the actual swap
	# happens under the dark at the middle of it, not here.
	var door := world.current.door_between(from, to)
	if door.is_empty():
		return
	world.enter(String(door["to"]), door["at"])


func _feet_clear(px: Vector2) -> bool:
	# A foot stands on one cell: the sprite's baseline is the ground line, so
	# the box that answers "can I stand here" sits just above that line, inside
	# the cell the player is on, and never reaches the row nearer the camera.
	# Asking that row would make the player collide with everything they are
	# standing in front of (Y-sort already draws those over them), and it made
	# a one-cell gateway unwalkable: the jamb below the opening is nearer the
	# camera than the foot, so the gate blocked its own gate and no walk could
	# ever cross the border.
	return _open(px + Vector2(-FEET_HALF.x, -1.0)) \
		and _open(px + Vector2(FEET_HALF.x, -1.0)) \
		and _open(px + Vector2(-FEET_HALF.x, -1.0 - FEET_HALF.y)) \
		and _open(px + Vector2(FEET_HALF.x, -1.0 - FEET_HALF.y))


func _open(px: Vector2) -> bool:
	return world.open(Grid.px_cell(px))


func _advance_anim(delta: float) -> void:
	_anim_time += delta
	var step: int = int(_anim_time * ANIM_FPS) % _frames
	frame = _dir_row * hframes + step


func _read_input() -> Vector2:
	# Raw keys on purpose: the Input Map is project settings, and inventing
	# actions here would leave the shipped build with keys nobody bound.
	if held != Vector2.ZERO:
		# The run line's held direction answers first: a still that asked to
		# cross a border is asking for this, and no key is pressed for it.
		return held
	var direction := Vector2.ZERO
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		direction.x += 1.0
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		direction.x -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		direction.y += 1.0
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		direction.y -= 1.0
	return direction if direction == Vector2.ZERO else direction.normalized()
