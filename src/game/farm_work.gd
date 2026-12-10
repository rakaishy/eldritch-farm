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
## presses the key the hint named and requires it to work. The context key
## (`KEY_CONTEXT`) forwards to whichever key the hint named, so the self-test
## presses that too: it has to water where the named key waters, and refuse
## where the panel refuses, because a forwarder is not a second rule.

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
# The context key. It is not a sixth verb and never enters `verb_legend`: it
# presses whatever key the panel is offering right now, so the player can play
# by watching the prompt instead of learning five letters. The panel prints
# this key, not the offered one: the prompt is the answer to "which key do I
# press now", and there is exactly one of those - F - whatever job the ground
# answers with. The offered key stays internal (`hint_key`), still named by the
# legend and still pressed by the self-test, and F only removes the translation
# step between the prompt and the hand - the offered key's own verb makes every
# outcome, cost and refusal, so the context key cannot become a second rule.
const KEY_CONTEXT := KEY_F
# The character the panel prints for the context key. Godot's letter key codes
# are ASCII, so `KEY_F` and `"F"` are the same fact twice; the build-time assert
# below is what keeps them one fact, and a context key that stops being a letter
# fails the run here instead of printing a glyph nobody can press.
const CONTEXT_CHAR := "F"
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
var _keys: Array[int] = [] # every key this node watches: verbs, seed keys, then the context key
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
	# The context key goes last and apart: it answers to no job, so it is not
	# in `_key_of_verb` and the legend never names it. A manifest that handed
	# out F as a seed key would collide with it, which fails here rather than
	# becoming a key two things answer to.
	assert(not _seed_key.has(KEY_CONTEXT),
		"the context key collides with a seed key")
	assert(CONTEXT_CHAR.unicode_at(0) == KEY_CONTEXT,
		"the context key is not the letter the panel prints for it")
	_keys.append(KEY_CONTEXT)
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
	# `status_ok` belongs to THIS press: it is cleared here so the check below
	# is an edge, not a memory. A refusal after a success must not replay the
	# success's work pose, and a success must not be masked by the press before
	# it - the field describes the last press and nothing else.
	status_ok = false
	if key == KEY_CONTEXT:
		_press_context()
		return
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
	if status_ok and actor != null:
		# The ground answered yes: the figure answers with the work pose. The
		# shot is the figure's own one-shot, so a second landed verb while it
		# plays does not restart it (see `Actor.play_work`).
		actor.play_work()


func review_work() -> void:
	# The harness path for a still that asks to see the work pose: a headless
	# run has no keyboard, so the pose a `work=1` capture wants is reached the
	# way a press reaches it - the aim and the hint are computed, and where the
	# panel offers a job the context key is pressed for real, through the same
	# forwarder the F key takes. The shot then takes the same one-shot a landed
	# verb takes, and a pose with nothing offered simply plays nothing.
	_update_aim()
	_update_hint()
	if hint_on and _hint_code != KEY_NONE:
		_press_context()


func _press_context() -> void:
	# F does the thing the panel is offering: the same `_press` the named key
	# would run, so a refusal, a cost or a yield is whatever the offered key's
	# own verb makes it - the context key decides nothing. With nothing offered
	# the press refuses like any other: it spends nothing and names where it
	# would work, which is the third kind of news the status line can carry.
	if not hint_on or _hint_code == KEY_NONE:
		_refuse("nothing to do here: stand where the panel offers a key")
		return
	_press(_hint_code)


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
	_cursor.position = Grid.cell_center(_aim)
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
	# The place the player is standing in, which with one screen drawn at a
	# time is simply the world's current area: the walk that crosses the
	# boundary sets it, so a run told where to stand (`--place`) or moved by
	# the self-test stays honest without a bookkeeping step in this node that
	# could be forgotten. One property read, no allocation.
	return world.current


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


func context_glyph() -> String:
	# What the hint panel draws in its glyph well: the context key, and nothing
	# else. The panel answers "which key do I press now", and while the panel is
	# offering a job there is exactly one answer - F - whatever job it is. Empty
	# when nothing is offered, so a panel with no prompt has no glyph to draw.
	return CONTEXT_CHAR if hint_on else ""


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
		if not Grid.in_map(cell):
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
	var plot: Array[Vector2i] = world.fallow_cells()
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
	# The glyph the panel prints is the context key, whatever job is offered:
	# the panel answers "which key do I press now", and while anything is
	# offered there is exactly one answer - F - whatever job the ground does
	# with it. The offered key stays internal, still named by the legend.
	if hint_on and context_glyph() != CONTEXT_CHAR:
		fails.append("the offered panel's glyph is not the context key")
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
	# The ground answered yes, so the figure answers with the work pose: the
	# one-shot is armed by the press that landed it, runs to its settle and
	# hands the figure back on its own. Pumped here rather than shown - a
	# headless run holds no key, and a still draws frame 0 - and the frame it
	# hands back is the walk sheet's idle frame, because the walk sheet is the
	# resting state and the pose is the answer to an action, not a state.
	if not actor.working():
		fails.append("a landed verb did not arm the work pose")
	var work_steps := 0
	while actor.working() and work_steps < 60:
		actor._physics_process(1.0 / 60.0)
		work_steps += 1
	if actor.working():
		fails.append("the work pose never handed the figure back")
	elif actor.hframes != kit.actor_frames or actor.frame % actor.hframes != 0:
		fails.append("the figure came back on the wrong sheet or mid-stride")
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
	# The pose the pass started from, kept to be restored at the end like the
	# other poses in this pass: the walk-cycle assertions below run with the
	# actor wherever the last verb left them, and the run has to leave the
	# player where the player was.
	var pose := actor.position
	var facing := actor.facing_name
	# --- the context key, where there is nothing to do ---------------------
	# F forwards to whatever key the panel offers, so its refusal half is the
	# half with no key to forward: a pose on this place's own spawn, facing the
	# open ground below the lane, where no plant and no tilled cell is in reach
	# and the panel stays hidden. F must spend nothing there and name the
	# refusal, not fail silently - the same third kind of news a wrong-key press
	# gives. The pose is the map's declared spawn, not a typed coordinate, so
	# the claim is "the ground I arrive on offers nothing below it", which is a
	# layout fact this test reads back rather than one it assumes.
	actor.position = Grid.feet_px(world.current.spawn)
	actor.facing_name = "down"
	_update_aim()
	_update_hint()
	if hint_on:
		fails.append("the spawn pose offered a key the ground below it cannot work")
	# With nothing offered there is no glyph to draw either: the panel hides,
	# and a panel with no prompt has no key to print.
	if not hint_on and context_glyph() != "":
		fails.append("the hidden panel still offered a glyph")
	var flask_ctx := flask
	var store_ctx := field.store_total()
	var pouch_ctx := hand_count
	_press(KEY_CONTEXT)
	if flask != flask_ctx or field.store_total() != store_ctx or hand_count != pouch_ctx:
		fails.append("the context key spent something where the panel offered nothing")
	# A refusal does not arm the work pose: the shot is the figure's answer to
	# a verb that landed, and a press the ground turns down leaves it standing.
	if actor.working():
		fails.append("a refusal armed the work pose")
	# --- the aim ray ------------------------------------------------------
	# A verb has to land on the ground the worker is looking at, so the test
	# stands the actor where a worker would stand and checks what the ray hits.
	# The pose is found by reading this place's own ground layer for tilled
	# cells that carry a plant: the beds belong to the area's layout, so a
	# coordinate typed here is one the layout is free to move, and the test
	# would then be aiming at nothing while still passing its own arithmetic.
	var bed_cell := Vector2i.ZERO
	var bed_from := Vector2i.ZERO
	for scan_y in range(Grid.MAP_TILES.y):
		for scan_x in range(Grid.MAP_TILES.x):
			var planted_cell := Vector2i(scan_x, scan_y)
			if field.index_at(planted_cell) < 0:
				continue # nothing standing there to point at
			if not world.tile_at("ground", planted_cell).begins_with("soil"):
				continue # the wood's floor grows things; a bed is the pose here
			var stood_on := planted_cell + Vector2i(0, 2)
			if not world.open(stood_on):
				continue # a worker has to be able to stand where they are told
			bed_cell = planted_cell
			bed_from = stood_on
			break
		if bed_cell != Vector2i.ZERO:
			break
	var aim := NO_CELL
	if bed_cell == Vector2i.ZERO:
		fails.append("%s planted nothing a worker could stand in front of"
			% world.current.id)
	else:
		actor.position = Grid.feet_px(bed_from)
		actor.facing_name = "up"
		aim = _find_aim()
		if aim == NO_CELL:
			fails.append("the aim ray found nothing in front of a planted bed")
		elif field.index_at(aim) < 0:
			fails.append("the aim ray missed the plant it was pointed at")
		elif aim.x != bed_from.x or aim.y >= bed_from.y or bed_from.y - aim.y > REACH:
			fails.append("the aim ray answered about a cell it was not pointed at")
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
	# The bank is all it takes to refill: the test stands the worker on water
	# this place drew, found by reading the water layer for a bank the player
	# can stand on - the flask rule says water is a place you walk to, so a
	# shore that is solid is a rule contradiction, not just a bad pose.
	var bank := Vector2i.ZERO
	for scan_y in range(Grid.MAP_TILES.y):
		for scan_x in range(Grid.MAP_TILES.x):
			var probe := Vector2i(scan_x, scan_y)
			var tile_name := world.tile_at("water", probe)
			if not tile_name.begins_with("shore") and not tile_name.begins_with("water"):
				continue
			if not world.open(probe):
				continue # the flask rule means a bank must be standable
			bank = probe
			break
		if bank != Vector2i.ZERO:
			break
	if bank == Vector2i.ZERO:
		fails.append("this place drew water nothing can stand in")
	else:
		actor.position = Grid.feet_px(bank)
		var dry_before := flask
		_fill_flask()
		if flask <= dry_before:
			fails.append("standing in the bank did not fill the flask")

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
	# --- the boundary: one walk, and the screen that changes because of it --
	# Every claim about this border that is about CELLS - one opening in each
	# place's own fence, the heavy jambs either side of it, cobbles through
	# the gap, two lamps that light it, a route that is a connected set a
	# player can stand on - is asserted while the map is being authored, in
	# `MapArea.assert_own_rules`, because that is where those cells are
	# written and where a failure can name the layout that wrote them.
	# What only a RUN can show is asserted here: that walking out of one
	# place changes which place the game is, that the same cell answers
	# differently on either side of that line, and that the crossing itself
	# spends nothing. A world still drawing both areas on one grid would
	# pass every check in the other file and fail these, which is the
	# whole of the complaint this split answers.
	var start := world.current
	if start == null:
		fails.append("no place is the world, so there is nothing to cross")
	else:
		# Which place is "the other one" is read out of the registry, never
	# named here: a test that typed `wood` would pass a build where that
	# area had been renamed, and would say nothing about a third one.
		var other: MapArea = null
		for listed_value in world.maps:
			var listed: MapArea = listed_value
			if listed.id == start.id:
				continue
			if other == null:
				other = listed
		if other == null:
			fails.append("a world with one place cannot answer being separate scenes")
		else:
			# The ground first: the other place's plants must not answer
			# while THIS place is the world. `grows_wild` reads the ground
			# layer of the current map, so "the forest is on the same
			# map as the farm" would make the count below nonzero.
			var forage: Array[Vector2i] = other.forage_cells
			if forage.is_empty():
				fails.append("%s is a second place that grows nothing in it" % other.id)
			else:
				var answered := 0
				for probe_cell in forage:
					if world.grows_wild(probe_cell):
						answered += 1
				if answered > 0:
					fails.append("%d of %s's plants answer while %s is the world"
						% [answered, other.id, start.id])
			# Now the walk. Stood on the door of the place a run starts in
			# and looking the way that place says its door opens: the cell
			# and the direction both come out of the portal this map
			# declared, so the pose follows whichever way round the areas
			# are registered and neither half of the door is typed here.
			var stand := start.door_cell()
			var out := start.exit_dir_toward(other.id)
			if out == Vector2i.ZERO or not world.open(stand):
				fails.append("%s's door is not ground to stand on and walk out of"
					% start.id)
			else:
				var gate := start.gateway_cell()
				var hand_cross := hand_count
				var flask_cross := flask
				var store_cross := field.store_total()
				var seen_gate := false
				var crossed := false
				var walk_steps := 0
				actor.turn_to(actor._facing_name(Vector2(out)))
				actor.position = Grid.feet_px(stand)
				while walk_steps < 240 and not crossed:
					if world.transitioning():
						# The screen is changing and a headless run has no
						# frame loop to wait for, so the fade is driven the
						# way `GameWorld._process` drives it: the world
						# changes under the dark at the middle of it, which
						# is exactly where the player would see it change.
						world._process(1.0 / 60.0)
						if world.current != start:
							crossed = true
						continue
					walk_steps += 1
					actor._walk(Vector2(out) * Actor.SPEED / 60.0)
					# The player's own feet decide: standing in the opening's
					# cell is the claim that the walk went THROUGH the gate
					# rather than having found a way around the fence.
					if Grid.px_cell(actor.position) == gate:
						seen_gate = true
					if world.current != start:
						crossed = true
				if not crossed:
					fails.append("walking out of %s never changed the world" % start.id)
				else:
					while world.transitioning():
						world._process(1.0 / 60.0)
					# The far side of a border is a place, not a view: the
					# player ends standing on that area's own door, on its
					# walked way, and the stand the field counts there is
					# that area's stand. The counters line prints the same
					# numbers, so a crossing that only panned a camera
					# would fail here and read fine on screen.
					if world.current != other:
						fails.append("%s's door led somewhere other than %s"
							% [start.id, other.id])
					elif Grid.stand_cell(actor.position) != other.door_cell():
						fails.append("the crossing did not end on %s's own door" % other.id)
					elif not seen_gate:
						fails.append("the world changed without the walk standing in its opening")
					elif hand_count != hand_cross or flask != flask_cross 							or field.store_total() != store_cross:
						fails.append("a border crossing spent a seed, a pouch charge or a flask")
					elif field.plant_count() != forage.size():
						fails.append("%s is the world but the field counts %d plants for %d of its own"
							% [other.id, field.plant_count(), forage.size()])
			# Standing on the road and looking north is the gather pose. The
			# test finds one that really reaches: a trunk or another plant
			# one row short would make the panel answer about a different
			# cell than the one being asserted.

	var pose_wood := actor.position
	var facing_wood := actor.facing_name
	var stand_cell := Vector2i.ZERO
	var stand_from := Vector2i.ZERO
	# The pose is taken FROM the cobbles, at every distance the reach allows:
	# the road runs up to the trees so that standing on it is enough to do
	# something, and a stand whose plants only start halfway back is the same
	# complaint as a door that is hard to find. So this is asserted rather
	# than hoped for, and the failure names the promise the path makes.
	for forage_cell in world.forage_cells():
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
		# The context key refuses where the named key refuses: same pose, same
		# panel, and F spends nothing either. A forwarder cannot be a bypass -
		# whatever the panel will not do through its own key, it will not do
		# through the key that forwards to it.
		var stage_ctx := field.stage_of(gathered)
		var flask_refuse := flask
		_press(KEY_CONTEXT)
		if field.stage_of(gathered) != stage_ctx or flask != flask_refuse:
			fails.append("the context key spent something on a refusal the panel showed")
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
		# And where the panel offers in gold, F does the offering's work: the
		# gathered plant now asks for water, the panel says so with the water
		# key, and F - forwarding to that key - waters it and pays the charge
		# the water key pays. This is the success half of the context key; the
		# refusal above only proves it can say no.
		_update_hint()
		if hint_key != _key_char(KEY_WATER) or not hint_ok:
			fails.append("the gathered plant did not offer water to the context key (%s/%s)"
				% [hint_key, hint_text])
		else:
			var flask_offer := flask
			var thirsty_ctx := field.needs_water(gathered)
			_press(KEY_CONTEXT)
			if not thirsty_ctx or field.needs_water(gathered):
				fails.append("the context key did not water the plant the panel offered water for")
			elif flask != flask_offer - 1:
				fails.append("the context key's watering did not cost the flask charge the water key charges")
			elif not actor.working():
				# F forwards to the offered key, so it forwards to the figure's
				# answer too: the pose a landed verb plays, through the key that
				# does not decide anything of its own.
				fails.append("the context key's watering did not play the work pose")
	# ---------- the places, one at a time -----------------------------------
	# What the split promises the player, asked of every registered area in
	# turn rather than of two named ones: the readout names the ground under
	# the feet and lists exactly that ground's jobs, a job it is silent about
	# is refused AS that ground - before a seed, a charge or a plant is
	# touched - and the panel never offers it. A third area would be covered
	# by this loop the same way; an area whose list went empty, or whose
	# readout stopped naming it, fails here rather than as a player who
	# cannot work.
	if world.maps.size() < 2:
		fails.append("the readout has one ground to name")
	else:
		# The direction the aim ray walks first, from the table the ray
		# itself reads: a pose named by hand is a pose the aim code may
		# not have used.
		var face_first := MapArea.AIM_DIRS[0]
		for area_value in world.maps:
			var area: MapArea = area_value
			# Staged the way the game reaches a place - through a door and
			# under the fade. Writing a position across the border would
			# test a state no player is ever in, which is how a split
			# can look proven and not be.
			world.enter(area.id, area.door_cell())
			while world.transitioning():
				world._process(1.0 / 60.0)
			if world.current != area:
				fails.append("a door did not lead to %s" % area.id)
				continue
			# The jobs this ground is silent about: any job another area
			# works with. In this build two of those are the reason the
			# areas are not one field - `gather` belongs to the ground
			# that grows things wild, `sow` to the ground with tilled
			# beds - so neither refusal can be an accident of what happens
			# to be under the cursor.
			var silent_jobs: Array[String] = []
			for other_value in world.maps:
				var other_area: MapArea = other_value
				if other_area.id == area.id:
					continue
				for job in other_area.verbs:
					var job_name := String(job)
					if not area.accepts(job_name) and not silent_jobs.has(job_name):
						silent_jobs.append(job_name)
			if silent_jobs.is_empty():
				fails.append("%s answers every job another ground works, so the split is decoration"
					% area.id)
				continue
			# Two poses per area where possible: the cell a run starts on
			# there, and a fallow plot when this ground has one, because
			# the fallow plot is the pose where the panel is confidently
			# offering a job - so it is the pose where a job the ground
			# does not do has to be refused rather than merely absent.
			var poses: Array[Vector2i] = [area.spawn]
			for fallow_cell in world.fallow_cells():
				poses.append(fallow_cell)
			for stood in poses:
				var job_key := silent_jobs[0]
				actor.position = Grid.feet_px(stood)
				actor.turn_to(actor._facing_name(Vector2(face_first)))
				var hand_silent := hand_count
				var flask_silent := flask
				var store_silent := field.store_total()
				_press(int(_key_of_verb[job_key]))
				if hand_count != hand_silent or flask != flask_silent 						or field.store_total() != store_silent:
					fails.append("%s spent something on a job it refuses" % area.id)
				elif status_ok or not status.contains(
						"%s does not %s here" % [area.id, job_key]):
					fails.append("%s's refusal did not name the ground or the job [%s]"
						% [area.id, status])
				# The panel at the same pose: a prompt may only promise a
				# job this ground does. A seed key is not a job, so it is
				# not asked of the map - `fill the pouch` is a refill.
				_update_aim()
				_update_hint()
				var hinted_verb := _verb_name(_key_code(hint_key))
				if not hinted_verb.is_empty() and not area.accepts(hinted_verb):
					fails.append("the panel offered %s a job its ground is silent about"
						% area.id)
				# The readout is the same answer in words, so it is asked
				# at the same pose: it has to name the ground under the
				# feet and list exactly that ground's jobs, each with the
				# key this build would accept. The legend is parsed back
				# out of `verb_legend` rather than rebuilt by the test,
				# because a test that re-derived the list would pass for
				# a legend that disagrees with the map it names.
				if map_id() != area.id:
					fails.append("the readout names %s while the world is %s"
						% [map_id(), area.id])
				else:
					var shown := verb_legend().split(" ")
					if shown.size() != area.verbs.size() * 2:
						fails.append("%s's legend is not that ground's job list"
							% area.id)
					else:
						for slot in area.verbs.size():
							var glyph := String(shown[slot * 2])
							var word := String(shown[slot * 2 + 1])
							var asked := int(_key_of_verb.get(word, KEY_NONE))
							if area.verbs[slot] != word or not area.accepts(word) \
								or glyph != _key_char(asked):
								fails.append("%s's legend offers %s %s, which that ground does not do"
									% [area.id, glyph, word])
								break
			# And the way out of every door this ground declares: standing on
			# this area's own door and walking the way it says that door opens
			# has to land on the ground the portal names, standing on that place's
			# own door. Asked of every area and every portal instead of one named
			# pair, so a third area's doors are covered by the same walk, and a
			# border that opened one way only strands the player on ground whose
			# keys they cannot use - the complaint in the other direction.
			for portal_cell_value in area.portals:
				var here := Vector2i(int(portal_cell_value.x), int(portal_cell_value.y))
				var portal: Dictionary = area.portals[portal_cell_value]
				var onward := world.map_by_id(String(portal["to"]))
				if onward == null:
					fails.append("%s's door leads to a place that is not registered"
						% area.id)
					continue
				var back_out := area.exit_dir_toward(onward.id)
				var landed: Vector2i = portal["at"]
				var back_steps := 0
				actor.position = Grid.feet_px(here)
				actor.turn_to(actor._facing_name(Vector2(back_out)))
				while back_steps < 240 and world.current == area:
					if world.transitioning():
						world._process(1.0 / 60.0)
						continue
					back_steps += 1
					actor._walk(Vector2(back_out) * Actor.SPEED / 60.0)
				while world.transitioning():
					world._process(1.0 / 60.0)
				if world.current != onward:
					fails.append("walking out of %s through %d,%d did not reach %s"
						% [area.id, here.x, here.y, onward.id])
				elif Grid.stand_cell(actor.position) != landed:
					fails.append("walking out of %s did not end on %s's own door"
						% [area.id, onward.id])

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
	# The context key's watering above armed the work pose, and the walk cycle
	# below needs the figure standing on the walk sheet: hand it back here
	# rather than waiting the shot out, because this block asserts the walk
	# sheet's own frame bands and `end_work` is what restores them.
	actor.end_work()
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

