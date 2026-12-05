class_name FarmWork
extends Node2D
## The player's hands. Movement is the actor's business; this node decides what a
## key press does to the ground in front of the player, and refuses with a reason
## when the farm says no. One press is one action: keys are edge-detected, so
## holding a key down does not clear a bed in six frames.
##
## Four verbs, and the rules that make them a farm instead of a button:
##   sow      only into tilled ground, only an empty cell, only a species whose
##            phase matches the sky (a moonlily refuses the daylight, wheat refuses
##            the dark) - and only while the pouch still holds a seed
##   water    only a plant that is awake and not yet ripe; costs a flask charge,
##            and the bank fills the flask for free
##   reap     only a ripe plant, and only under its own sky; what comes up in the
##            hand is the manifest's `yield`, not something this file invents
##   uproot   the one unconditional verb: a bed can always be cleared
##
## Growth itself is gated the same way (see CropField), so the night half of the
## field is only alive at night: tending it is a thing the day forces you to do.
##
## Two containers make the verbs cost something: the flask (FLASK_CAP) and the
## seed pouch (`pouch_cap` in the manifest's seeds section, deliberately the same
## size). A spent pouch is a state the farm is allowed to say no about.
##
## This node also answers the question the player is actually asking: not "what
## happened" (that is `status`) but "what can I do right now, and which key is
## it". `hint_key`/`hint_text`/`hint_ok` are that answer, computed from the
## same `_find_aim()` and the same rule calls the verbs use, so the affordance
## the UI shows and the verb that runs cannot drift apart - and the self-test
## presses the key the hint named and requires it to work.

const KEY_SOW := KEY_J
const KEY_WATER := KEY_K
const KEY_REAP := KEY_L
const KEY_UPROOT := KEY_SEMICOLON
# The wood's verb. It is the only key that puts a seed INTO the store, and it
# only works on a plant the manifest says grows wild - so the whole "the store
# is out" state has a way out that is not walking to the sign and picking a
# different seed, which is what the deferred seed-collecting pass was written
# against.
const KEY_GATHER := KEY_G
const REACH := 3 # how far down the row a press reaches
const FLASK_CAP := 3
# 4.7 has no `Vector2i.NONE`, and world cells are 0-based, so a negative pair
# is the only value that can never name a real cell. That sentinel belongs to
# `Grid`, the file that decides what a cell is; this name is an alias for it so
# the aim code stays readable and there is no second value to keep in step (the
# first draft defined it here and `map_area.gd` asked `Grid` for it, which is
# two definitions of the same thing that could drift apart silently).
const NO_CELL := Grid.NO_CELL

const MODE_PLANTED := 0 # nearest plant in the ray
const MODE_EMPTY_SOIL := 1 # nearest tilled, unplanted cell in the ray

var kit: AssetKit
var world: GameWorld
var actor: Actor
var field: CropField
var cycle: DayNight

# The pouch: which seed is in hand, and how many of it. It starts empty on
# purpose - the first thing the affordance layer has to teach is which number
# key to press, and a pouch that arrived pre-filled would hide that.
var hand_kind := -1 # species index in the pouch, -1 = no seed chosen
var hand_count := 0
var flask := 0
var status := "" # what the last press did, or why it was refused
var status_ok := false

# The affordance, for the panel to show: the key to press and what it does here.
# `hint_key` is the character from the manifest (a digit) or the verb letter, so
# the panel can print exactly what the engine reads. `hint_ok` is what picks the
# plate's ring colour, which is the same gold/rust language the cursor uses.
var hint_on := false
var hint_key := ""
var hint_text := ""
var hint_ok := false
var hint_tint := TINT_NO # the plate to draw, by palette name (see `ui.hint_panels`)

var _aim_offsets: Dictionary = {} # facing name -> cell offset, from row_dir
var _keys: Array[int] = [] # every key this node watches, verbs then seed keys
var _char_code: Dictionary = {} # character -> key code, inverted from VERB_CHARS
var _seed_key: Dictionary = {} # key code -> species index
var _kind_key: PackedInt32Array = PackedInt32Array() # species index -> key code
var _held: PackedByteArray = PackedByteArray()
var _aim := NO_CELL
var _aim_index := -1 # plant index at the aimed cell, -1 = nothing planted
var _cursor: Sprite2D = null
var _hint_id := -1 # state signature; only rebuild the strings when it moves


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
	# `_key_char` prints a key for the panel and `_key_code` has to accept what
	# it printed, so both come from one table: `VERB_CHARS` is inverted here
	# rather than hand-written a second time in `_key_code`, which is how a
	# prompt naming `J` can be pressed back as `KEY_SOW` and be a bug at all.
	for code_value in VERB_CHARS:
		_char_code[String(VERB_CHARS[code_value])] = int(code_value)
	_keys = [KEY_SOW, KEY_WATER, KEY_REAP, KEY_UPROOT, KEY_GATHER]
	assert(VERB_NAMES.size() == 5 and _keys.size() >= 5,
		"verb names and verb keys are out of step")
	for index in VERB_NAMES.size():
		# The map's job name and this build's key are joined here and nowhere
		# else, so a refusal can name the job the player asked for and the panel
		# can name the key this build would actually accept (see `_key_char`).
		_key_of_verb[VERB_NAMES[index]] = _keys[index]
	# The seed keys come from the manifest's `hand_keys` string, one character per
	# species in the same order the crops layer lists them, so a species added to
	# the manifest adds a key here and a row in the inventory panel at the same
	# time. A character this node cannot map to a key, or a seed key that collides
	# with a verb key, fails the run rather than becoming an unreachable crop.
	var hand_keys := String(kit.manifest["seeds"].get("hand_keys", ""))
	assert(hand_keys.length() == field.species_count(),
		"hand_keys needs one key per species")
	for index in hand_keys.length():
		var code := _key_code(hand_keys.substr(index, 1))
		assert(code != KEY_NONE, "hand_keys has a key this build cannot name")
		assert(not _keys.has(code), "a seed key collides with a verb key")
		_seed_key[code] = index
		_kind_key.append(code)
		_keys.append(code)
	assert(_seed_key.size() == field.species_count(),
		"seed keys and species are out of step")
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
	_read_keys()
	_update_aim()
	_update_hint()


func _key_code(ch: String) -> int:
	# One character -> the engine's key code: verbs come from the inverted
	# `VERB_CHARS` table, digits are contiguous in the KEY_ enum, and anything
	# else returns KEY_NONE so build() can name the manifest as the thing at
	# fault instead of leaving an unreachable crop. The self-test checks the
	# mapping round-trips against `_key_char`, which is what makes reading keys
	# off data safe rather than lucky.
	if ch.length() != 1:
		return KEY_NONE
	if _char_code.has(ch):
		return int(_char_code[ch])
	if ch >= "0" and ch <= "9":
		return KEY_0 + (ch.unicode_at(0) - "0".unicode_at(0))
	return KEY_NONE


func _read_keys() -> void:
	# One press, one action: keys are edge-detected, so holding a key down does
	# not clear a bed in six frames. Seed keys go through the same gate as verbs,
	# which is what stops a held number key from emptying the store in a second.
	for index in _keys.size():
		var down := Input.is_key_pressed(_keys[index])
		if not down:
			_held[index] = 0
			continue
		if _held[index] != 0:
			continue
		_held[index] = 1
		_press(_keys[index])


func _press(key: int) -> void:
	if _seed_key.has(key):
		pick_seed(int(_seed_key[key]))
		return
	var verb := _verb_name(key)
	if not verb.is_empty() and not _verb_open(verb):
		# The ground the player is standing on has no rule for that job, so
		# nothing is spent: not the flask, not a seed, not the plant. The message
		# names the place and what that place does work, because a player who
		# pressed `J` among the trees needs to know where the beds are. That is
		# deliberately not the sky's wording (`_wants_sky`) or the store's
		# ("out of seeds"): three different refusals the player can act on.
		_refuse("%s does not %s here: this ground works %s" % [
			map_id(), verb, _verb_words()])
		return
	match key:
		KEY_SOW:
			_do_sow()
		KEY_WATER:
			_do_water()
		KEY_REAP:
			_do_reap()
		KEY_UPROOT:
			_do_uproot()
		KEY_GATHER:
			_do_gather()


# `pick_seed` is public because it is a verb: the number keys go through it, and
# a run that starts with a seed in the pouch reaches for the same one rather than
# inventing a second path that spends seeds.
func pick_seed(kind: int) -> void:
	# A number key chooses the seed in the pouch and fills the pouch from the
	# store, up to `pouch_cap`. Switching kind puts the seeds you were holding
	# back into the store instead of destroying them, so the inventory a player
	# is looking at stays true whatever key they press.
	if kind < 0 or kind >= field.species_count():
		return
	if hand_kind != kind and hand_count > 0:
		for _step in hand_count:
			field.give_seed(hand_kind)
	hand_kind = kind
	hand_count = 0
	while hand_count < field.pouch_cap and field.take_seed(kind):
		hand_count += 1
	if hand_count == 0:
		_refuse("no %s seed left in the store" % field.species_id(kind))


func _aim_offset() -> Vector2i:
	if not _aim_offsets.has(actor.facing_name):
		return Vector2i.ZERO
	return _aim_offsets[actor.facing_name]


func _update_aim() -> void:
	_aim = _find_aim()
	_aim_index = -1
	if _aim != NO_CELL:
		_aim_index = field.index_at(_aim)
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
	var willing := false
	if _aim_index >= 0:
		willing = field.awake(_aim_index)
	elif hand_kind >= 0:
		willing = field.is_night_kind(hand_kind) == cycle.is_dark()
	_cursor.modulate = Color.html(kit.palette_hex(TINT_YES if willing else TINT_NO))


# ---------- the affordance: which key does something here ----------
# The same rule calls the verbs make, run in the order the player would try them.
# Nothing here decides a rule of its own: a state is named by a call to
# `can_sow`/`ripe`/`awake`/`needs_water`, so the panel cannot promise something
# the verb then refuses. The self-test presses the key this chose and requires
# the outcome to agree with `hint_ok`.
const H_NONE := 0 # nothing aimed at: the panel stays hidden
const H_REAP := 1
const H_WATER := 2
const H_DRY := 3 # the plant wants water, the flask does not have it
const H_CLEAR := 4
const H_WAIT := 5 # a real verb is aimed at it, the sky will not allow it
const H_SOW := 6
const H_REFILL := 7 # the pouch is empty, the store is not
const H_EMPTY := 8 # no seed anywhere: the farm is out
const H_SEED := 9 # a wild plant with seed in it: the wood's verb works here

# The two answers, named by the palette rather than by an index. The aim cursor
# tints with these, and the manifest keys its two hint plates by them, so the
# mark on the ground and the panel beside the cursor cannot disagree about
# whether this key would work here.
const TINT_YES := "harvest_gold"
const TINT_NO := "rust_red"

const VERB_CHARS := {
	KEY_J: "J", KEY_K: "K", KEY_L: "L", KEY_SEMICOLON: ";", KEY_G: "G",
}

# A job is named by the map that can do it, and keyed by this node. The two facts
# stay separate on purpose: `MapArea.VERB_*` says what a kind of ground is FOR
# (`sow`, `gather`, ...), and this table is the only place that decides which key
# answers to that name. A map that carried key codes would be a second source of
# truth about the controls, and the panel already reads one. The order matches
# `_keys`'s verb section, and `_init` asserts it, so the name a refusal prints
# is the name of the key the player just pressed.
const VERB_NAMES: Array[String] = [
	MapArea.VERB_SOW, MapArea.VERB_WATER, MapArea.VERB_REAP, MapArea.VERB_UPROOT,
	MapArea.VERB_GATHER,
]

var _key_of_verb := {} # verb name -> the key this build answers it with

var _hint_state := H_NONE
var _hint_code := KEY_NONE
var _hint_kind := -1


func _update_hint() -> void:
	var state := H_NONE
	var code := KEY_NONE
	var kind := -1
	if _aim_index >= 0:
		# Aimed at a plant: the verb is picked the way the player would.
		kind = field.kind_of(_aim_index)
		if field.ripe(_aim_index) and field.is_wild_kind(kind) and _verb_open(MapArea.VERB_GATHER):
			# A wild plant was never sowed and nobody is going to reap it: the
			# thing it is FOR is the seed it carries, so that is the key offered
			# when it has set seed. A wild plant short of ripe still takes the
			# ordinary verbs below, because water and clearing work on it.
			code = KEY_GATHER
			state = H_SEED if field.awake(_aim_index) else H_WAIT
		elif field.ripe(_aim_index) and _verb_open(MapArea.VERB_REAP):
			code = KEY_REAP
			state = H_REAP if field.awake(_aim_index) else H_WAIT
		elif not field.awake(_aim_index) and _verb_open(MapArea.VERB_WATER):
			code = KEY_WATER
			state = H_WAIT
		elif field.needs_water(_aim_index) and _verb_open(MapArea.VERB_WATER):
			code = KEY_WATER
			state = H_WATER if flask > 0 else H_DRY
		elif _verb_open(MapArea.VERB_UPROOT):
			code = KEY_UPROOT
			state = H_CLEAR
		# A map that names none of these jobs leaves the panel hidden, which is
		# the same decision as its refusal of the keys - see `_verb_open`.
	elif _aim != NO_CELL and hand_count > 0 and hand_kind >= 0 and _verb_open(MapArea.VERB_SOW):
		code = KEY_SOW
		state = H_SOW if field.can_sow(hand_kind) else H_WAIT
		kind = hand_kind
	elif _aim != NO_CELL and _verb_open(MapArea.VERB_SOW):
		# Aimed at open soil with nothing usable in the pouch. Two answers live
		# here: a number key when the store still holds something (a refill -
		# the number keys are not jobs, so asking them of the map would be a
		# rule the map has no part in) and `J`/`out of seeds` when it does
		# not. The second one IS the sowing key, which is why the whole branch
		# is asked of the ground: a panel that tells a player to hold a seed
		# here is promising this ground will sow, and the map's refusal says
		# it will not. In this build the branch is also unreachable in the
		# wood for a second, independent reason - `_aim` only names a tilled
		# cell and the wood has none - but that is a fact about the layout,
		# not a rule, so the gate is what makes the panel's promise hold.
		var pick := -1
		if hand_kind >= 0 and field.stock_of(hand_kind) > 0:
			pick = hand_kind
		else:
			pick = _kind_with_stock()
		if pick >= 0:
			code = _kind_key[pick]
			state = H_REFILL
			kind = pick
		else:
			code = KEY_SOW
			state = H_EMPTY
	var id := (state * 65536) + (_aim.x + _aim.y * 64) * 16 + maxi(0, kind)
	if id == _hint_id:
		return # same state: no new strings, no new allocations
	_hint_id = id
	_hint_state = state
	_hint_code = code
	_hint_kind = kind
	hint_on = state != H_NONE
	if not hint_on:
		hint_key = ""
		hint_text = ""
		hint_ok = false
		hint_tint = TINT_NO
		return
	hint_key = _key_char(code)
	# One source for both: the plate's ring colour and the boolean the self-test
	# checks are the same decision, so a panel that promises gold while the verb
	# refuses cannot be built.
	var willing := state != H_DRY and state != H_WAIT and state != H_EMPTY
	hint_ok = willing
	hint_tint = TINT_YES if willing else TINT_NO
	hint_text = _hint_word(state, kind)


func _hint_word(state: int, kind: int) -> String:
	match state:
		H_REAP:
			return "reap it"
		H_WATER:
			return "water it"
		H_DRY:
			return "stand in water"
		H_CLEAR:
			return "clear it"
		H_SOW:
			return "sow that bed"
		H_REFILL:
			return "take that seed"
		H_EMPTY:
			return "out of seeds"
		H_SEED:
			# The wood's answer, in the same register as the others: what the
			# key does to the thing under the cursor.
			return "gather its seed"
		H_WAIT:
			# Names the sky that crop belongs to, which is the rule being taught,
			# and it is the same words the sowing refusal uses: two phrasings of
			# one rule read as two rules.
			return "waits for %s" % _wants_sky(kind)
	return ""


func _kind_with_stock() -> int:
	for index in field.species_count():
		if field.stock_of(index) > 0:
			return index
	return -1


func _map() -> MapArea:
	# The map the player is standing on, asked when it is asked. There is no
	# cached "current map": the walk sets nothing, so the answer changes the
	# frame the feet cross the gate, and a run that is told where to stand
	# (`--place`) or moved by the self-test stays honest without a bookkeeping
	# step that could be forgotten. One dictionary read, no allocation.
	return world.map_at(Grid.stand_cell(actor.position))


func map_id() -> String:
	# Where the player is, for the readout. Named by the map, never by a
	# coordinate the HUD would have to know about.
	var map := _map()
	return map.id if map != null else "?"


func verb_legend() -> String:
	# The readout's key legend, built from the two tables that decide the
	# controls and the rules: the map's job list and this node's key table. It
	# is short of a key the ground does not answer, so the line cannot name a
	# key this build would refuse - which is the same agreement the hint panel
	# has with the map, stated in the dev readout instead.
	var map := _map()
	if map == null:
		return ""
	var parts: Array[String] = []
	for verb in map.verbs:
		var code := int(_key_of_verb.get(String(verb), KEY_NONE))
		if code == KEY_NONE:
			continue
		parts.append("%s %s" % [_key_char(code), String(verb)])
	return " ".join(parts)


func _verb_words() -> String:
	# What this ground IS for, in the map's own order, for the refusal above.
	var words: Array[String] = []
	var map := _map()
	if map == null:
		return "nothing"
	for verb in map.verbs:
		words.append(String(verb))
	return ", ".join(words)


func _verb_name(code: int) -> String:
	for verb in VERB_NAMES:
		if int(_key_of_verb[verb]) == code:
			return verb
	return "" # a seed key: not a job, always accepted


func _verb_open(verb: String) -> bool:
	# The one reader of a map's `verbs`. The panel asks it before it draws an
	# answer and a key press asks it before it spends a key, so the ground that
	# is silent about a job is also the ground that refuses its key - a prompt
	# for a key this place would not answer is the defect that claim prevents.
	# Asked where the player stands, not where the cursor points: you work the
	# ground your feet are on, which is what makes the gate a threshold the
	# player can feel rather than a rule about a plant they can barely see.
	var map := _map()
	return map != null and map.accepts(verb)


func _key_char(code: int) -> String:
	# What the panel prints has to be what the player presses, so the character
	# comes from the same table the key codes were built from.
	if _seed_key.has(code):
		return String(kit.manifest["seeds"].get("hand_keys", "")).substr(
			int(_seed_key[code]), 1)
	return String(VERB_CHARS.get(code, ""))


func seed_key(kind: int) -> int:
	if kind < 0 or kind >= _kind_key.size():
		return KEY_NONE
	return int(_kind_key[kind])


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
	if hand_kind < 0 or hand_count <= 0:
		# no seed in the pouch: this is not an error so much as the next thing
		# the player has to do, so the message names the key that does it.
		var pick := _kind_with_stock()
		if pick < 0:
			_refuse("the store is out of seed")
		else:
			_refuse("no seed in the pouch: press %s" % _key_char(_kind_key[pick]))
		return
	if not field.can_sow(hand_kind):
		# the seed is legal, the sky is not: this is the whole teaching moment of
		# the pass, so the message names the species and the sky it wants.
		_refuse("%s takes root in %s, not here" % [
			field.species_id(hand_kind), _wants_sky(hand_kind)])
		return
	if field.sow(cell, hand_kind):
		# The seed leaves the pouch only when the ground took it. A sowing that
		# failed for another reason does not quietly cost the player a seed.
		hand_count -= 1
		status_ok = true
		status = "sowed %s at %d,%d: it waits for water" % [
			field.species_id(hand_kind), cell.x, cell.y]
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


func _do_gather() -> void:
	# The wood's verb: take the seed, leave the plant. This is the only press that
	# puts a seed INTO the store, so it is the answer to "the store is out" that
	# does not need a new rule - the store's own `give_seed` is still the only
	# place a seed can be invented.
	var cell := _find_target(MODE_PLANTED)
	if cell == NO_CELL:
		_refuse("nothing growing in reach")
		return
	var index := field.index_at(cell)
	var kind := field.kind_of(index)
	if not field.is_wild_kind(kind):
		# A bed crop is something the player sowed and can reap; "gather" would
		# ask them to do the wood's job in a bed, so the refusal names the verb
		# that works there rather than inventing a fourth answer.
		_refuse("%s is a bed crop: reap it" % field.species_id(kind))
		return
	if not field.ripe(index):
		_refuse("%s holds no seed yet" % field.species_id(kind))
		return
	if not field.awake(index):
		_refuse("%s sets seed in %s" % [field.species_id(kind), _wants_sky(kind)])
		return
	if field.gather(index).is_empty():
		_refuse("it will not let go of its seed")
		return
	status_ok = true
	status = "gathered from the %s at %d,%d: the store holds %d" % [
		field.species_id(kind), cell.x, cell.y, field.store_total()]


func _wants_sky(kind: int) -> String:
	# One phrasing for "which sky this species belongs to", shared by the sowing
	# refusal and this one: two wordings of the same rule read as two rules.
	return "the dark" if field.is_night_kind(kind) else "the light"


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
	# --- the pouch: sowing costs a seed, and the panel promises a key --------
	# This is the whole point of the pass: an action that can run out, and an
	# affordance that names the key that will work. Asserted as an invariant
	# rather than as a script - the character the panel shows is mapped back to
	# a key code and pressed, and the world has to change the way it said it
	# would. A hint that promises more than the verb does fails here.
	var hand_keys := String(kit.manifest["seeds"]["hand_keys"])
	if seed_key(day_kind) != _key_code(hand_keys.substr(day_kind, 1)):
		fails.append("a seed key does not round-trip from the manifest")
	elif _key_char(KEY_SOW) != "J" or _key_char(KEY_UPROOT) != ";":
		fails.append("the affordance would print a key other than the one it reads")
	var store_before := field.stock_of(day_kind)
	_press(_key_code(hand_keys.substr(day_kind, 1)))
	if hand_kind != day_kind or hand_count <= 0:
		fails.append("a number key did not put this seed in the pouch")
	elif hand_count != field.pouch_cap:
		# Exactly the cap, from a store that has more than enough: less would
		# mean the pouch is silently smaller than the manifest says, more would
		# mean the rule that sowing costs something has no teeth.
		fails.append("a number key did not fill the pouch to the manifest cap")
	elif field.stock_of(day_kind) != store_before - hand_count:
		fails.append("the pouch did not come out of the store")
	# Stand inside the fallow plot and look down it: every cell the ray can
	# reach is tilled and empty, so the only thing a key could do is sow.
	var pose_b := actor.position
	var facing_b := actor.facing_name
	actor.position = Grid.feet_px(plot[0] + Vector2i(0, 2))
	actor.facing_name = "up"
	_update_aim()
	_update_hint()
	if not hint_on or hint_key != "J" or not hint_ok:
		fails.append("the affordance did not offer to sow over open soil")
	var plants_before := field.plant_count()
	var store_total_before := field.store_total()
	var pouch_before := hand_count
	_press(_key_code(hint_key))
	if field.plant_count() != plants_before + 1:
		fails.append("the key the panel named did not plant anything")
	elif hand_count != pouch_before - 1:
		fails.append("sowing did not spend the seed it was holding")
	elif field.store_total() != store_total_before:
		fails.append("sowing moved seeds somewhere the store does not count")
	# An empty pouch is the state the farm says no about. The panel has to ask
	# for the number, not for J, and J has to be the press that changes nothing.
	# Move one column along first: the cell just sowed is now a plant, and a
	# test about an empty pouch aimed at a plant would be a test about the
	# plant's verbs instead. The pose is restored at the end of the block, as
	# the block above already does.
	actor.position = Grid.feet_px(plot[1] + Vector2i(0, 2))
	actor.facing_name = "up"
	_update_aim()
	hand_count = 0
	_update_hint()
	if hint_key == "J" or not hint_ok:
		# The panel must ask for a number, and it must say that number works:
		# an empty pouch is a refill, not a sowing, and the refill is not
		# something the farm refuses.
		fails.append("an empty pouch was shown as a sowing, not a refill")
	elif _key_code(hint_key) != _key_code(hand_keys.substr(day_kind, 1)):
		fails.append("the refill key the panel named is not this seed's key")
	var plants_mid := field.plant_count()
	_press(KEY_SOW)
	if field.plant_count() != plants_mid:
		fails.append("an empty pouch still sowed")
	var store_now := field.stock_of(day_kind)
	_press(_key_code(hint_key))
	if hand_count <= 0 or field.stock_of(day_kind) != store_now - hand_count:
		fails.append("the refill key did not draw the pouch from the store")
	# No seed anywhere: the store and the pouch both spent. This is the only
	# state in which the farm cannot plant, and the panel has to say so rather
	# than offer J and fail silently. A `Packed*Array` has no `dup()`, and
	# assigning one does not copy it in this build either: emptying the store
	# cell by cell emptied the snapshot with it, which is what made the restore
	# come back as zero. So the snapshot is read out with `stock_of` and put
	# back with `give_seed` - the same calls the pouch uses.
	var saved_store := PackedInt32Array()
	for index in field.species_count():
		saved_store.append(field.stock_of(index))
	for index in field.species_count():
		while field.take_seed(index):
			pass
	hand_count = 0
	_update_hint()
	if hint_ok or not hint_text.contains("out of seeds"):
		fails.append("an empty store was not named as empty")
	elif field.plant_count() != plants_mid:
		fails.append("the empty-store state still planted something")
	for index in field.species_count():
		for _seed in int(saved_store[index]):
			field.give_seed(index)
	# The empty-pouch refill must come back now that the store is back.
	_press(_key_code(hand_keys.substr(day_kind, 1)))
	if hand_count <= 0:
		fails.append("a full store did not refill the pouch")
	actor.position = pose_b
	actor.facing_name = facing_b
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
	# --- the wood's verb, pointed at the wrong kind of plant ----------------
	# The gather key only works on a plant the manifest says grows wild, so the
	# same press over a bed crop has to refuse and name the verb that belongs
	# there. Asserted at the pose the aim ray above just proved, because a
	# test about the wrong-key branch aimed at empty ground would be a test
	# about nothing.
	var bed_aim := field.index_at(aim)
	if bed_aim < 0:
		fails.append("the bed pose has no plant to refuse a gather for")
	else:
		_update_aim()
		_update_hint()
		if hint_key == "G":
			fails.append("the panel offered the wood's verb over a bed crop")
		var store_bed := field.store_total()
		_press(_key_code("G"))
		if field.store_total() != store_bed:
			fails.append("a gather in a bed invented a seed")
		elif field.index_at(aim) != bed_aim:
			fails.append("a gather in a bed moved the crop it was pointed at")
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
	# --- the refusal, in the sky's own words --------------------------------
	# Same ground, same seed in hand, a sky that will not take it: the panel
	# still names J and says what the sowing waits for, and J really does
	# nothing. This is the day/night rule reaching the player without a lecture.
	# The column just cleared above is the one to aim down: it is empty soil,
	# so the only thing the panel could offer is the sowing the sky refuses.
	var plants_dark := field.plant_count()
	actor.position = Grid.feet_px(plot[1] + Vector2i(0, 2))
	actor.facing_name = "up"
	_update_aim()
	_update_hint()
	if hint_ok or hint_key != "J" or not hint_text.contains(_wants_sky(hand_kind)):
		fails.append("the panel did not name the sky the sowing waits for")
	_press(KEY_SOW)
	if field.plant_count() != plants_dark:
		fails.append("a sowing the panel refused still planted")
	elif hand_count <= 0:
		# A refusal costs nothing: the seed leaves the pouch only when the
		# ground took it, so a player who misreads the sky does not also lose
		# the seed. This is the other half of "sowing costs a seed".
		fails.append("a sowing the panel refused spent a seed")
	# --- the wood: a door that can be walked through, and the road to it ----
	# The second area is only a second area if the player can get there and
	# find something to act on, and neither half of that can be shown by one
	# still frame: the route is a line across two areas, and gathering is a
	# verb that moves a seed into a store the player is reading. Asserted as
	# tiles the render draws, the same shape `_is_soil` is checked with, so a
	# layout edit that quietly removes the opening or a stretch of cobbles fails
	# here instead of becoming another report that the wood is hard to find.
	# The door is a hole in the fence line, read from the fence itself rather
	# than from a constant: the walls layer runs a vertical line of fence along
	# one column, and the cell of that column on the road's row whose two
	# neighbours carry a wall while it carries none is the opening. If the
	# fence closes up no door is found and this says so; if it moves, the test
	# follows it. More than one hole on the road's row is a second gate with
	# no road to it, which is the same complaint in the other direction.
	var door_cols: Array[int] = []
	for x in range(Grid.WORLD_TILES.x):
		var above := world.tile_at("walls", Vector2i(x, world.YARD_ROW - 1))
		var below := world.tile_at("walls", Vector2i(x, world.YARD_ROW + 1))
		if above.is_empty() or below.is_empty():
			continue
		if not world.tile_at("walls", Vector2i(x, world.YARD_ROW)).is_empty():
			continue
		door_cols.append(x)
	if door_cols.size() != 1:
		fails.append("the road crosses %d fences on its own row, not one" % door_cols.size())
	var west_door := Vector2i(world.WEST_GATE.x, world.YARD_ROW)
	if door_cols.size() == 1:
		west_door = Vector2i(door_cols[0], world.YARD_ROW)
		if not world.open(west_door):
			fails.append("the wood's door is not something the player can walk through")
		# The jambs are the heavy uprights, not just any wall: a run of two
		# rails with only corner posts reads as a wire strung across the
		# paddock, and the gap it leaves is not a gate.
		for jamb_y in [world.YARD_ROW - 1, world.YARD_ROW + 1]:
			if world.tile_at("walls", Vector2i(west_door.x, jamb_y)) != "fence_post_v":
				fails.append("the wood's door has no jamb at %d,%d" % [
					west_door.x, jamb_y])
	# The wood is entered after dark and the wood's plants are the night pair,
	# so the road has to be lit at its mouth. Measured in a capture: the gate
	# cell falls from mean 68.8 by day to 45.3 at night, a ratio of 0.66,
	# while the wood's own road and the far field fall to 0.33 - and both are
	# 68.8 by day, which is what makes that ratio mean "lit" and not "bright
	# tile". Re-measure if this ever moves.
	# Flanking the opening, not standing in it: a lamp is solid, so a post
	# based on the crossing row would put its own body in the road (tall art
	# marks the row it draws over as solid as well as its base, which is why
	# the two posts here are deliberately NOT mirror images of each other).
	# Counted in the cells around the door rather than by a named row, so the
	# check follows whichever offset the layout needs.
	var mouth_cells: Array[Vector2i] = []
	for scan_y in range(world.YARD_ROW - 2, world.YARD_ROW + 3):
		for scan_x in range(west_door.x - 2, west_door.x + 3):
			if world.tile_at("build_kit", Vector2i(scan_x, scan_y)) == "lantern_post_32x64":
				mouth_cells.append(Vector2i(scan_x, scan_y))
	# A counted post is not a lit door: the loop above reads the drawn prop, while
	# `light_anchors` is what the night actually uses, so a post whose light was
	# dropped has to fail as the door going dark for the player rather than leave
	# it unlit with the gate green. The scan finds the cell the art is WRITTEN
	# to, one row above the base `_stamp` was asked for, so the base is read back
	# using the height the manifest declares for this tile before the glass is
	# looked for (44px above the base - the same arithmetic the authoring writes).
	var post_px := kit.art_size("build_kit", "lantern_post_32x64")
	if mouth_cells.size() < 2:
		fails.append("the wood's road has no lamp at its mouth")
	elif post_px.y < Grid.TILE:
		# A name the manifest does not size reads as one cell tall, which would
		# blame a light for the layout's mistake, so it fails as itself.
		fails.append("the wood's mouth lamps name a prop the manifest does not size")
	else:
		var post_rows: int = maxi(1, int(ceil(float(post_px.y) / Grid.TILE)))
		var lit_mouth := 0
		for drawn in mouth_cells:
			var lamp_base := drawn + Vector2i(0, post_rows - 1)
			if world.light_anchors.has(Grid.feet_px(lamp_base) + Vector2(0, -44)):
				lit_mouth += 1
		if lit_mouth < 2:
			fails.append("the wood's mouth lamps draw a post but light nothing")
	if world.road_cells.size() < 12:
		fails.append("there is no route worth calling a road")
	# The route as a walk, not as a rectangle: flood the cobbles from one end
	# and require the far end to be reachable, so a gap anywhere in the line
	# - the lane, the yard row, or the leg into the trees - fails as the bug
	# the player actually complains about. Which end is which is read from the
	# cells themselves, so the test follows the layout rather than copying it.
	var road_here: Dictionary[Vector2i, bool] = {}
	var lo := Vector2i(4096, 4096)
	for road_cell in world.road_cells:
		if world.tile_at("ground", road_cell) != "path_stone":
			fails.append("a road cell is not cobbles at %d,%d" % [road_cell.x, road_cell.y])
		# Cobbles are not a route if something stands on them: the player's
		# complaint is "there is no way into the other area", and a solid prop
		# in the walking line is exactly that. Solidity is not a ground tile, so
		# no amount of tile-checking sees it - the cell has to be asked about
		# as a place to stand, and the first blocker named, not just counted.
		elif not world.open(road_cell):
			fails.append("the route is stood in at %d,%d, so it is not a way through" % [
				road_cell.x, road_cell.y])
		road_here[road_cell] = true
		lo = Vector2i(mini(lo.x, road_cell.x), mini(lo.y, road_cell.y))
	# The list is a set of cells or it is not a route: a cell counted twice
	# makes the length a lie about how long the walk is, and every consumer
	# that iterates it treats it as a set, so the count is asserted rather
	# than assumed. (The duplicate this found was the lane's own crossing cell
	# being appended by both legs.)
	if world.road_cells.size() != road_here.size():
		fails.append("the route lists %d cells for %d cobbles, so it is not a set" % [
			world.road_cells.size(), road_here.size()])
	var west_end := Vector2i(lo.x, world.YARD_ROW)
	var reached: Dictionary[Vector2i, bool] = {}
	var queue: Array[Vector2i] = [west_end]
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	while not queue.is_empty():
		var here: Vector2i = queue.pop_back()
		if reached.has(here):
			continue
		reached[here] = true
		for step in dirs:
			if road_here.has(here + step):
				queue.append(here + step)
	if reached.size() != road_here.size():
		fails.append("the road is broken: only %d of %d cobbles are reachable" % [
			reached.size(), road_here.size()])
	# A door is on the route or it is a hole in a fence somewhere else. Neither
	# the door's own cell nor the lamps' columns say which, so the test asks
	# for cobbles on both sides of it - a crossing has a road running through
	# it - and the walk below then proves the player can use it.
	if not road_here.has(Vector2i(west_door.x - 1, west_door.y)) \
			or not road_here.has(Vector2i(west_door.x + 1, west_door.y)):
		fails.append("the wood's door is not on the road: the cobbles do not continue through it")
	# The route is then walked by the thing that walks: `open()` per cell says
	# every cell is passable on its own, and the flood says they form a line,
	# but the player's feet test a BOX across cell boundaries, so a one-cell
	# door with a solid jamb either side can still be a wall in practice. Only
	# the actor's own `_walk` knows that, so the transition is asserted by
	# walking it - out of the paddock, into the wood, and back - and a layout
	# edit that pinches the door fails here instead of in a player's report.
	var walk_pose := actor.position
	var walk_facing := actor.facing_name
	# Start on the patio boards beside the door (`GATE_X + 1`), which is where
	# the player's first step out of the house lands - `GATE_X` itself is the
	# lane's cobbles, so the walk from here crosses the deck and then the whole
	# cobbled line: a prop anywhere on it has to stop the test, not only one
	# beside the gate. Dead centre of the cell, because a position on a cell
	# boundary samples the row next to it and tests a road the player is not
	# standing on.
	actor.position = Vector2(
		(world.GATE_X + 1) * Grid.TILE + Grid.TILE * 0.5,
		world.YARD_ROW * Grid.TILE + Grid.TILE * 0.5)
	var step_px := Actor.SPEED / 60.0 # one frame's step at the run's fixed fps
	var into_wood := false
	var walked := 0
	var saw_gate := false
	while walked < 900 and not into_wood:
		actor._walk(Vector2(-step_px, 0.0))
		walked += 1
		# The route has to go through the authored opening, not leak around a
		# fence: if the walk never stood in the gate cell it found some other
		# way through, which is a different (and unlit) way.
		if actor.cell() == west_door:
			saw_gate = true
		into_wood = Grid.contains(world.WOOD, actor.cell())
	if not into_wood:
		fails.append("walking west from the door never reaches the wood: stopped at %d,%d" % [
			actor.cell().x, actor.cell().y])
	elif not saw_gate:
		fails.append("the walk into the wood did not pass through its gate")
	var back_out := false
	walked = 0
	while walked < 900 and not back_out:
		actor._walk(Vector2(step_px, 0.0))
		walked += 1
		back_out = actor.cell().x > world.FARMSTEAD.position.x \
			and world.tile_at("ground", actor.cell()) == "path_stone"
	if not back_out:
		fails.append("the wood's door does not lead back into the paddock: stopped at %d,%d" % [
			actor.cell().x, actor.cell().y])
	actor.position = walk_pose
	actor.facing_name = walk_facing
	for forage_cell in world.forage_cells:
		if not world.grows_wild(forage_cell):
			fails.append("a forage cell is not the wood's ground at %d,%d" % [
				forage_cell.x, forage_cell.y])
	if world.grows_wild(plot[0]):
		fails.append("a bed counts as the wood's ground")
	# Standing on the road and looking north is the gather pose. The test finds
	# one that really reaches: a trunk or another plant one row short would
	# make the panel answer about a different cell than the one being asserted,
	# which is the same reason the empty-pouch block above moves one column.
	var pose_wood := actor.position
	var facing_wood := actor.facing_name
	var stand_cell := Vector2i.ZERO
	var stand_from := Vector2i.ZERO
	# The pose is taken FROM the cobbles, at every distance the reach allows:
	# the road runs up to the trees so that standing on it is enough to do
	# something, and a stand whose plants only start halfway back is the same
	# complaint as a door that is hard to find. So this is asserted rather
	# than hoped for, and the failure names the promise the path makes.
	for forage_cell in world.forage_cells:
		for back_step in range(1, REACH + 1):
			var from_cell := forage_cell + Vector2i(0, back_step)
			if world.tile_at("ground", from_cell) != "path_stone" or not world.open(from_cell):
				continue # not the road: this pose would not test the promise
			actor.position = Grid.feet_px(from_cell)
			actor.facing_name = "up"
			if _find_target(MODE_PLANTED) != forage_cell:
				continue # something nearer is on the line
			var candidate := field.index_at(forage_cell)
			if candidate < 0 or not field.ripe(candidate):
				continue
			if not field.is_wild_kind(field.kind_of(candidate)):
				continue
			if not field.awake(candidate):
				continue # this pose belongs to the sky the stand's kind wants
			stand_cell = forage_cell
			stand_from = from_cell
			break
		if stand_cell != Vector2i.ZERO:
			break
	if stand_cell == Vector2i.ZERO:
		fails.append("the cobbles end where the wood's reach begins")
	else:
		var gathered := field.index_at(stand_cell)
		# The pose is the claim, so it is stated where it is used: a worker on
		# the cobbles, aiming at a plant the wood grew.
		if world.tile_at("ground", stand_from) != "path_stone":
			fails.append("the gather pose is not standing on the cobbles")
		# The sky first, while the plant still carries its seed: a wild night
		# plant under a day sky has to refuse in the panel's own colours, and
		# the press must cost nothing. Asserted before the gather because
		# afterwards the plant is no longer ripe, and the panel would honestly
		# be answering about water - which is also the bug this order found.
		cycle.phase = 0.10
		cycle._process(0.0)
		_update_aim()
		_update_hint()
		if hint_ok or hint_key != _key_char(KEY_GATHER) or hint_tint != TINT_NO:
			fails.append("the wood's verb is not a refusal under a day sky (%s/%s)" % [
				hint_key, hint_text])
		elif not hint_text.contains("dark"):
			fails.append("the panel did not name the sky the gathering waits for")
		var store_sky := field.store_total()
		_press(_key_code(hint_key))
		if field.store_total() != store_sky:
			fails.append("a gathering the panel refused spent a seed")
		elif field.stage_of(gathered) != field.frames - 1:
			fails.append("a gathering the panel refused changed the plant")
		# Back under the sky the wood belongs to: the same key, now promised
		# in gold, and it works.
		cycle.phase = 0.85
		cycle._process(0.0)
		_update_aim()
		_update_hint()
		if hint_key != _key_char(KEY_GATHER) or not hint_ok or hint_tint != TINT_YES:
			fails.append("the panel did not offer the wood's verb in its own sky (%s/%s)" % [
				hint_key, hint_text])
		elif not hint_text.contains("seed"):
			fails.append("the panel's wood answer did not say what the key takes")
		var store_wood := field.store_total()
		_press(_key_code(hint_key))
		# The store is the whole point: gathering is where a farm's seed comes
		# FROM, so this is the only press that puts one back, and it has to
		# move the number the inventory panel shows by exactly one.
		if field.store_total() != store_wood + 1:
			fails.append("the key the panel named did not put a seed in the store")
		elif field.index_at(stand_cell) != gathered:
			fails.append("gathering uprooted the plant instead of taking its seed")
		elif field.stage_of(gathered) != field.frames - 2:
			fails.append("a gathered plant did not fall back to its seed stage")
		elif not field.needs_water(gathered):
			fails.append("a gathered plant does not ask for water again")
		elif field.ripe(gathered):
			fails.append("a gathered plant went on holding its seed")
	# ---------- the maps ----------
	# What the split itself promises, in the same style as every other claim
	# here: each area names the jobs its own ground is written for, the door
	# is the cell where the answer changes, and a job the ground is silent
	# about is refused AS that ground - before a seed, a charge or a plant
	# is touched - and the panel never offers it. A map whose list went
	# empty, or whose gate stopped being a border, fails here rather than
	# as a player who cannot work.
	var wood_map := world.map_by_id(WoodMap.MAP_ID)
	var farm_map := world.map_by_id(PaddockMap.MAP_ID)
	if wood_map == null or farm_map == null:
		fails.append("a map is not registered, so no ground has a job list")
	else:
		# The two lists differ in exactly the two jobs that are what each
		# place is FOR: `gather` is the wood's reason to exist, `sow` is
		# the field's. If either grew the other's verb the split would be
		# decoration, and a future map that names a job nothing can do is
		# caught at build time (`GameWorld._check_maps`).
		if not wood_map.accepts(MapArea.VERB_GATHER) \
				or wood_map.accepts(MapArea.VERB_SOW):
			fails.append("the wood is not the only ground that gathers")
		elif not farm_map.accepts(MapArea.VERB_SOW) \
				or farm_map.accepts(MapArea.VERB_GATHER):
			fails.append("the farmstead is not the only ground that sows")
		# The door is a border, not a decoration: the pair of cells the
		# portal names is exactly where one ground stops answering, and the
		# player standing on either one is asked a different question.
		elif world.map_at(west_door) != farm_map \
				or world.map_at(WoodMap.APPROACH) != wood_map:
			fails.append("the wood's door is not where the answers change")
		else:
			# Two poses, one per area, at the key the OTHER ground works with:
			# the field's sowing key among the trees, the wood's gathering
			# key in the beds. The refusal has to cost nothing and say which
			# ground refuses. The panel is asked at the same pose because a
			# prompt offering a job the ground would refuse is the pair of
			# lies the user's complaint is about - the key looks live and
			# the ground does not do that job.
			var silent_poses: Array[Vector2i] = [WoodMap.APPROACH]
			if not world.fallow_cells.is_empty():
				silent_poses.append(world.fallow_cells[0])
			var pose_before := actor.position
			var facing_before := actor.facing_name
			for stood_value in silent_poses:
				var stood: Vector2i = stood_value
				var here := world.map_at(stood)
				# The job this ground has no rule for: `gather` in the beds,
				# `sow` among the trees. Each is a key the other place works
				# with every day, so neither refusal can be an accident of
				# what happens to be under the cursor.
				var absent_job := MapArea.VERB_GATHER
				if here == wood_map:
					absent_job = MapArea.VERB_SOW
				# Stood on that ground, looking the way it was authored to be
				# worked from: `feet_px` + `Grid.stand_cell` agree, so the
				# map the refusal names is the one the player can see.
				actor.position = Grid.feet_px(stood)
				actor.facing_name = "up"
				var hand_silent := hand_count
				var flask_silent := flask
				var store_silent := field.store_total()
				var plants_silent := field.plant_count()
				_press(int(_key_of_verb[absent_job]))
				if hand_count != hand_silent or flask != flask_silent \
						or field.store_total() != store_silent \
						or field.plant_count() != plants_silent:
					fails.append("%s spent something on a key it refuses" % here.id)
				elif status_ok or not status.contains(
						"%s does not %s here" % [here.id, absent_job]):
					fails.append("%s's refusal did not name the ground or the job [%s]"
						% [here.id, status])
				# The panel at the same pose: a prompt may only promise a job
				# this ground does, so a key that looks live cannot be one
				# the ground is silent about. A seed key is not a job, so it
				# is not asked of the map - `fill the pouch` is a refill, not
				# a job the ground answers to.
				_update_aim()
				_update_hint()
				var hinted_verb := _verb_name(_key_code(hint_key))
				if not hinted_verb.is_empty() and not here.accepts(hinted_verb):
					fails.append("the panel offered %s a job its ground is silent about"
						% here.id)
				# The readout is the same answer in words, so it is asked at
				# the same pose: it has to name the ground under the feet
				# and list exactly that ground's jobs, each with the key this
				# build would accept. The legend is parsed back out of the
				# string `verb_legend` prints rather than rebuilt by the
				# test, because a test that re-derived the list would pass
				# for a legend that disagrees with the map it names.
				if map_id() != here.id:
					fails.append("the readout names %s for ground that is %s"
							% [map_id(), here.id])
				else:
					var shown := verb_legend().split(" ")
					if shown.size() != here.verbs.size() * 2:
						fails.append("%s's legend is not that ground's job list"
								% here.id)
					else:
						for step in here.verbs.size():
							var glyph := String(shown[step * 2])
							var word := String(shown[step * 2 + 1])
							if here.verbs[step] != word \
									or not here.accepts(word) \
									or _key_code(glyph) != int(
											_key_of_verb.get(word, KEY_NONE)):
								fails.append("%s's legend offers %s %s, which that ground does not do"
										% [here.id, glyph, word])
								break
			actor.position = pose_before
			actor.facing_name = facing_before
	# A trunk is not something you walk through, and the wood's floor is only
	# a place because its edges are not: anything the walls layer draws as a
	# tree inside the wood's own rect has to block the worker. The rect is
	# `WOOD` plus one row above it, because tall art registers its tile one
	# row above the base cell (`_stamp` writes from `cell - (0, rows - 1)`),
	# and both rows are marked solid.
	var trunks := 0
	var wood_here := Rect2i(world.WOOD.position.x, world.WOOD.position.y - 1,
			world.WOOD.size.x, world.WOOD.size.y + 1)
	for stand in Grid.cells(wood_here):
		if not world.tile_at("walls", stand).begins_with("tree"):
			continue
		trunks += 1
		if world.open(stand):
			fails.append("a trunk is walkable at %d,%d" % [stand.x, stand.y])
	if trunks < 4:
		fails.append("the wood has too few trunks to read as a wood")
	actor.position = pose_wood
	actor.facing_name = facing_wood
	# `give_seed` is the hook a reaped plant will use when the seed-collecting
	# pass lands, so the store has to move by exactly one: a harvest that
	# quietly invents or destroys a seed is invisible on screen and wrong in
	# the inventory the player is reading. Checked before any harvest calls it,
	# so the future pass has an invariant to fit rather than a rule to write.
	var seed_total := field.store_total()
	field.give_seed(day_kind)
	if field.store_total() != seed_total + 1:
		fails.append("a returned seed did not reach the store exactly once")
	actor.position = pose_b
	actor.facing_name = facing_b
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

