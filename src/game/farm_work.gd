class_name FarmWork
extends Node2D
## The player's hands. Movement is the actor's business; this node decides what a
## key press does to the ground in front of the player, and refuses with a reason
## when the farm says no. One press is one action: keys are edge-detected, so
## holding a key down does not clear a bed in six frames.
##
## Four verbs, and the rules that make them a farm instead of a button:
##   sow      only into tilled ground, only an empty cell, and only a species whose
##            phase matches the sky (a moonlily refuses the daylight, wheat refuses
##            the dark)
##   water    only a plant that is awake and not yet ripe; costs a flask charge,
##            and the bank fills the flask for free
##   reap     only a ripe plant, and only under its own sky; what comes up in the
##            hand is the manifest's `yield`, not something this file invents
##   uproot   the one unconditional verb: a bed can always be cleared
##
## Growth itself is gated the same way (see CropField), so the night half of the
## field is only alive at night: tending it is a thing the day forces you to do.

const KEY_SOW := KEY_J
const KEY_WATER := KEY_K
const KEY_REAP := KEY_L
const KEY_UPROOT := KEY_SEMICOLON
const REACH := 3 # how far down the row a press reaches
const FLASK_CAP := 3
# 4.7 has no `Vector2i.NONE`, and world cells are 0-based, so a negative pair
# is the only value that can never name a real cell: it means "aimed at nothing".
const NO_CELL := Vector2i(-1, -1)

const MODE_PLANTED := 0 # nearest plant in the ray
const MODE_EMPTY_SOIL := 1 # nearest tilled, unplanted cell in the ray

var kit: AssetKit
var world: GameWorld
var actor: Actor
var field: CropField
var cycle: DayNight

var hand := 0 # which species the number keys select, in manifest order
var flask := 0
var status := "choose a seed with 1-%d"
var status_ok := false

var _aim_offsets: Dictionary = {} # facing name -> cell offset, from row_dir
var _keys: Array[int] = []
var _held: PackedByteArray = PackedByteArray()
var _aim := NO_CELL
var _cursor: Sprite2D = null


func build(asset_kit: AssetKit, world_ref: GameWorld, actor_ref: Actor,
	field_ref: CropField, cycle_ref: DayNight) -> void:
	kit = asset_kit
	world = world_ref
	actor = actor_ref
	field = field_ref
	cycle = cycle_ref
	# Aiming follows the same row names the walk sheet declares, so a sheet with
	# three rows never aims where there is no facing.
	for name_value in kit.actor_row_dir:
		var name := String(name_value)
		_aim_offsets[name] = _offset_for(name)
	_keys = [KEY_SOW, KEY_WATER, KEY_REAP, KEY_UPROOT]
	_held.resize(_keys.size())
	_build_cursor()


func _offset_for(name: String) -> Vector2i:
	match name:
		"down":
			return Vector2i(0, 1)
		"up":
			return Vector2i(0, -1)
		"left":
			return Vector2i(-1, 0)
		"right":
			return Vector2i(1, 0)
	return Vector2i.ZERO


func _build_cursor() -> void:
	if not kit.fx.has("cursor_32x32"):
		push_warning("no cursor fx in the manifest; aiming has no outline")
		return
	_cursor = Sprite2D.new()
	_cursor.texture = kit.fx["cursor_32x32"]
	# A child of this node, not of the stage: FarmWork is attached to the tree
	# after the Y-sorted Stage, so tree order puts the mark on top of the
	# characters. `z_index` alone does not do it - a child of the tile layers
	# stays under the whole stage subtree no matter what value it carries.
	add_child(_cursor)


func _process(_delta: float) -> void:
	_fill_flask()
	_read_hand()
	_read_keys()
	_update_aim()


func _read_hand() -> void:
	# The number keys are the seed in hand. Species order and count come from the
	# manifest, so adding a crop adds a key rather than editing this file.
	for index in mini(9, field.species_count()):
		if Input.is_key_pressed(KEY_1 + index):
			hand = index
			return


func _read_keys() -> void:
	for index in _keys.size():
		var down := Input.is_key_pressed(_keys[index])
		if not down:
			_held[index] = 0
			continue
		if _held[index] != 0:
			continue # one press, one action
		_held[index] = 1
		_act(_keys[index])


func _act(key: int) -> void:
	match key:
		KEY_SOW:
			_do_sow()
		KEY_WATER:
			_do_water()
		KEY_REAP:
			_do_reap()
		KEY_UPROOT:
			_do_uproot()


func _aim_offset() -> Vector2i:
	if not _aim_offsets.has(actor.facing_name):
		return Vector2i.ZERO
	return _aim_offsets[actor.facing_name]


func _update_aim() -> void:
	_aim = _find_aim()
	if _cursor == null:
		return
	var show := _aim != NO_CELL
	_cursor.visible = show
	if not show:
		return
	_cursor.position = Grid.cell_px(_aim) + Vector2(Grid.TILE * 0.5, Grid.TILE * 0.5)
	# The brackets ask in the palette: gold where a verb would work here under
	# this sky, rust where the sky refuses. That single cue is what lets the
	# player learn the rule without reading a message: a moonlily seed in hand
	# turns the brackets rust at midday.
	var index := field.index_at(_aim)
	var willing := false
	if index >= 0:
		willing = field.awake(index)
	elif hand < field.species_count():
		willing = field.is_night_kind(hand) == cycle.is_dark()
	_cursor.modulate = Color.html(kit.palette_hex(
		"harvest_gold" if willing else "rust_red"))


func _find_aim() -> Vector2i:
	# The first plant in front of you, else the first empty tilled cell: tending
	# what is already there is the common case, and a plot fills from the near
	# edge on its own.
	var planted := _find_target(MODE_PLANTED)
	if planted != NO_CELL:
		return planted
	return _find_target(MODE_EMPTY_SOIL)


func _find_target(mode: int) -> Vector2i:
	var offset := _aim_offset()
	if offset == Vector2i.ZERO:
		return NO_CELL
	var base := actor.cell()
	for step in range(1, REACH + 1):
		var cell: Vector2i = base + offset * step
		if not Grid.in_world(cell):
			break
		var planted := field.index_at(cell) >= 0
		if mode == MODE_PLANTED:
			if planted:
				return cell
		else:
			if not planted and _is_soil(cell):
				return cell
	return NO_CELL


func _is_soil(cell: Vector2i) -> bool:
	# Read back from the render: the cell is tilled because the ground layer
	# says so. A second copy of the bed layout in code would be free to drift.
	return world.tile_at("ground", cell).begins_with("soil")


func _do_sow() -> void:
	var cell := _find_target(MODE_EMPTY_SOIL)
	if cell == NO_CELL:
		_refuse("no empty soil in reach")
		return
	if hand >= field.species_count():
		_refuse("no such seed")
		return
	if not field.can_sow(hand):
		# the seed is legal, the sky is not: this is the whole teaching moment of
		# the pass, so the message names the species and the sky it wants.
		var wants := "the dark" if field.is_night_kind(hand) else "the light"
		_refuse("%s takes root in %s, not here" % [field.species_id(hand), wants])
		return
	if field.sow(cell, hand):
		status_ok = true
		status = "sowed %s at %d,%d: it waits for water" % [field.species_id(hand), cell.x, cell.y]
	else:
		_refuse("the seed will not take")


func _do_water() -> void:
	var cell := _find_target(MODE_PLANTED)
	if cell == NO_CELL:
		_refuse("nothing growing in reach")
		return
	var index := field.index_at(cell)
	if field.ripe(index):
		_refuse("%s is ripe: reap it" % field.species_id(field.kind_of(index)))
		return
	if not field.awake(index):
		_refuse("%s is asleep in %s" % [field.species_id(field.kind_of(index)), cycle.sky_word()])
		return
	if flask <= 0:
		_refuse("flask is dry: stand at the bank")
		return
	if not field.water(index):
		_refuse("nothing to water there")
		return
	flask -= 1
	status_ok = true
	status = "watered %s at %d,%d (flask %d)" % [
		field.species_id(field.kind_of(index)), cell.x, cell.y, flask]


func _do_reap() -> void:
	var cell := _find_target(MODE_PLANTED)
	if cell == NO_CELL:
		_refuse("nothing growing in reach")
		return
	var index := field.index_at(cell)
	if not field.ripe(index):
		_refuse("%s is stage %d/%d: not ready" % [
			field.species_id(field.kind_of(index)),
			field.stage_of(index), field.frames - 1])
		return
	if not field.awake(index):
		_refuse("%s will not come up in %s" % [
			field.species_id(field.kind_of(index)), cycle.sky_word()])
		return
	var taken := field.harvest(index)
	if taken.is_empty():
		_refuse("it will not come up")
		return
	status_ok = true
	status = "reaped %s at %d,%d: it was holding %s" % [
		field.species_id(field.kind_of(index)), cell.x, cell.y, String(taken["name"])]


func _do_uproot() -> void:
	var cell := _find_target(MODE_PLANTED)
	if cell == NO_CELL:
		_refuse("nothing there to clear")
		return
	var index := field.index_at(cell)
	var name := field.species_id(field.kind_of(index))
	if not field.uproot(index):
		_refuse("it will not come loose")
		return
	status_ok = true
	status = "uprooted the %s at %d,%d" % [name, cell.x, cell.y]


func _refuse(text: String) -> void:
	status_ok = false
	status = text


func _fill_flask() -> void:
	# Standing on the bank is all it takes: water is a place you go to, not a
	# key you press, and it keeps the pond load-bearing for both halves of the
	# field.
	if flask >= FLASK_CAP:
		return
	var tile := world.tile_at("water", actor.cell())
	if tile.begins_with("shore") or tile.begins_with("water"):
		flask = FLASK_CAP


func self_test() -> PackedStringArray:
	# The day/night rules are the part of this pass that cannot be seen in a
	# screenshot, and they are the part most likely to be broken quietly by an
	# art or palette edit. So they are asserted here, against the real species
	# table and the real fallow plot, on the real nodes.
	var fails: PackedStringArray = []
	var was_phase := cycle.phase
	var day_kind := -1
	var night_kind := -1
	for index in field.species_count():
		if field.species_phase(index) == "day" and day_kind < 0:
			day_kind = index
		elif field.species_phase(index) == "night" and night_kind < 0:
			night_kind = index
	if day_kind < 0 or night_kind < 0:
		fails.append("the manifest has no day species and no night species")
		return fails
	var plot: Array[Vector2i] = world.fallow_cells
	if plot.is_empty():
		fails.append("no fallow plot to sow into")
		return fails

	# --- daylight ------------------------------------------------------------
	cycle.phase = 0.10
	cycle._process(0.0)
	if field.can_sow(night_kind):
		fails.append("a night species would root in daylight")
	if not field.can_sow(day_kind):
		fails.append("a day species refused the daylight")
	var cell := plot[0]
	var before := field.plant_count()
	if not field.sow(cell, day_kind):
		fails.append("sowing a day species in daylight failed")
	elif field.plant_count() != before + 1:
		fails.append("the plant count did not go up")
	else:
		var index := field.index_at(cell)
		if not field.needs_water(index):
			fails.append("a sown seed did not ask for water")
		if not field.water(index):
			fails.append("watering a sown seed failed")
		field.force_ripe(index)
		if not field.ripe(index) or not field.awake(index):
			fails.append("a ripe day plant is not harvestable by day")
		var taken: Dictionary = field.harvest(index)
		if taken.is_empty():
			fails.append("harvesting a ripe day plant took nothing")
		elif int(field.basket.get(String(taken["name"]), 0)) < 1:
			fails.append("the basket did not count the harvest")
		if field.index_at(cell) >= 0:
			fails.append("the harvested cell is still occupied")
	# --- the aim ray ------------------------------------------------------
	# A verb has to land on the ground the worker is looking at, so the test
	# stands the actor where a worker would stand and checks what the ray hits.
	var pose := actor.position
	var facing := actor.facing_name
	actor.position = Grid.feet_px(Vector2i(18, 22))
	actor.facing_name = "up"
	var aim := _find_aim()
	if aim != Vector2i(18, 20):
		fails.append("the aim ray did not reach the bed in front of the worker")
	elif field.index_at(aim) < 0:
		fails.append("the aim ray missed the plant it was pointed at")
	# The bank is all it takes to refill: the test stands the worker in the
	# pond's edge and checks the flask comes full without a verb being pressed.
	actor.position = Grid.feet_px(Vector2i(12, 24))
	if not world.tile_at("water", actor.cell()).is_empty():
		var dry := flask
		_fill_flask()
		if flask <= dry:
			fails.append("standing in the bank did not fill the flask")
	else:
		fails.append("the pond's edge is not where the layout says it is")

	# --- darkness -----------------------------------------------------------
	cycle.phase = 0.85
	cycle._process(0.0)
	if field.can_sow(day_kind):
		fails.append("a day species would root after dark")
	if not field.can_sow(night_kind):
		fails.append("a night species refused the dark")
	if not field.sow(cell, night_kind):
		fails.append("sowing a night species after dark failed")
	else:
		var night_index := field.index_at(cell)
		if not field.awake(night_index):
			fails.append("a night species is asleep in the dark")
		field.force_ripe(night_index)
		var held: Dictionary = field.harvest(night_index)
		if held.is_empty():
			fails.append("harvesting a ripe night plant took nothing")
		elif not field.has_item(String(held["name"])):
			fails.append("the night harvest yielded an item the manifest lacks")
	if field.index_at(cell) >= 0:
		fails.append("the night harvest left a plant behind")
	if not field.sow(plot[1], night_kind):
		fails.append("a night sowing in the fallow plot failed")
	elif not field.uproot(field.index_at(plot[1])):
		# uproot is the one verb with no phase rule: a bed can always be cleared,
		# and the cell has to come free so the same ground can be sown again.
		fails.append("uprooting a plant failed")
	elif field.index_at(plot[1]) >= 0:
		fails.append("uprooting left the cell occupied")
	# --- the walk cycle ------------------------------------------------------
	# A capture cannot show any of this: a headless run holds no key, so
	# `_physics_process` always takes its idle branch, and every still frame draws
	# frame 0 of one row. The row bands, the idle pose and the stride cycle are
	# therefore asserted here rather than shown in a shot.
	var rows := actor.row_names()
	if rows.size() < 4:
		fails.append("the walk sheet has fewer than four facing rows")
	var bands := {}
	for row_name in rows:
		actor.turn_to(String(row_name))
		if actor.frame % actor.hframes != 0:
			fails.append("turning to a row left the sprite mid-stride")
		bands[int(actor.frame / actor.hframes)] = true
	if bands.size() != rows.size():
		fails.append("two facing rows select the same sprite row")
	actor._physics_process(0.0)
	if actor.frame % actor.hframes != 0:
		fails.append("standing still does not hold the idle frame")
	var steps := {}
	for index in actor.hframes:
		actor._advance_anim(1.0 / Actor.ANIM_FPS)
		var step := actor.frame % actor.hframes
		if step < 0 or step >= actor.hframes:
			fails.append("the walk cycle left its own frame band")
		steps[step] = true
	if steps.size() != actor.hframes:
		fails.append("the walk cycle repeats a frame while walking")
	actor.position = pose
	actor.facing_name = facing
	cycle.phase = was_phase
	cycle._process(0.0)
	return fails

