class_name FarmUI
extends Node2D
## The three plates that make the farm answer back: what you have, which key
## does something at the cursor right now, and - opened whole over the field -
## everything the run has produced. The readout (`hud.gd`) is for the
## developer; these are for the player, and they are the only place the game
## states an affordance instead of leaving it to be discovered by pressing keys.
##
## All are plates the manifest declares, drawn at 1:1 by a `TextureRect`, inside
## the same `CanvasLayer` as the readout. A `CanvasLayer` is placed in window
## pixels, not world ones, so the panels land at the same png coordinates
## whatever the camera, the sky or the actor is doing - the same property that
## made the readout readable at night. The two always-on panels are stacked in
## the left column, one plate height apart; the overlay is centred in the design
## viewport, because it is a window over the field and not part of the column.
##
## Why the panels are plates and not text over the field: a night capture measured
## the field at 22,33,29 while the glyphs fell to 70,75,93, so the rules the
## player is being taught were unreadable at exactly the moment they mattered.
##
## The hint panel is not a second rule engine. It prints `FarmWork.context_glyph()`,
## `hint_text` and `hint_tint`, which FarmWork computes from the same `_find_aim()`
## and the same `can_sow`/`ripe`/`awake`/`needs_water` calls its verbs make. The
## panel's only job is to draw those three values, which is why the prompt and the
## key can never disagree with what the key actually does. The glyph is the
## context key, never the offered verb's own key: the panel answers "which key do
## I press now", and while anything is offered that answer is one letter - F -
## whatever job the ground does with it. The offered key stays internal and the
## legend still names it, so a player who wants the five-letter version can read
## it there. The overlay is the same kind of mirror: it prints the store, the
## pouch, the flask and the basket that FarmWork and CropField already keep, and
## adds no rule of its own.
##
## Positions are authored, not measured at runtime: the plates carry a key well
## and a rule line at fixed pixels, so the glyph cell and the text start come
## from the artwork. Text is rewritten only when a number or a prompt actually
## changed, so nothing allocates per frame.

var _kit: AssetKit
var _field: CropField
var _work: FarmWork

# Left column, below the readout. The `CanvasLayer` this node is added to already
# has `offset = (12, 12)`, and a layer's offset translates every child, so these
# are measured from that corner, not from the window: the readout plate is 96px
# tall, and each panel starts 8px clear of the one above it. In the capture these
# land at png (12,116) and (12,228) whatever the camera, the sky or `--place` says.
const INV_AT := Vector2(0, 104)
const HINT_AT := Vector2(0, 216)
# The overlay is a window over the field, not part of the column: centred in the
# design viewport (Grid.VIEW, 960x540) and brought back to layer-local by the
# layer's own (12,12) offset, so it lands at png (372,138) whatever the window -
# the same layer-local property that pins the readout to (12,12). The basket
# rows sit below the rule the plate draws at row 132, six of them on the 20px
# pitch every other row here uses; the count that fits is asserted against the
# manifest's yield names in `_ready`, not typed into this comment alone.
const OVERLAY_AT := Vector2(360, 126)
const BASKET_Y := 138
const BASKET_PITCH := 20
# The two keys that open and close it. Edge-detected here, the way FarmWork
# edge-detects the verb keys, so holding one does not flicker the overlay.
const TOGGLE_KEYS: Array[int] = [KEY_TAB, KEY_I]

var _inv_plate: TextureRect
var _hint_plate: TextureRect
var _ring: TextureRect
var _icons: Array[TextureRect] = []
var _counts: Array[Label] = []
var _pouch: Label
var _key: Label
var _prompt: Label

# The overlay's own nodes: the plate, its title, the seed row it mirrors from
# the always-on panel, the pouch and flask lines, and the basket rows that grow
# as names arrive. `_overlay_nodes` is every one of them, so showing or hiding
# the overlay is one loop over one list.
var _overlay_open := false
var _overlay_nodes: Array[Node] = []
var _ov_plate: TextureRect
var _ov_icons: Array[TextureRect] = []
var _ov_counts: Array[Label] = []
var _ov_ring: TextureRect
var _ov_pouch: Label
var _ov_flask: Label
var _ov_basket: Array[Label] = []
var _toggle_held := PackedByteArray()

# Last drawn values, so a frame that changes nothing builds no string.
var _shown_store: PackedInt32Array = PackedInt32Array()
var _shown_pouch_line := ""
# The counts' clock, and why `_process` does not call `_refresh`: see the split
# above the two paths. Started at the interval so a run's first frame is also
# the first reading, not one interval late.
const NUMBERS_EVERY := 0.2
var _numbers_accum := NUMBERS_EVERY
var _shown_ring := -1
var _shown_key := ""
var _shown_prompt := ""
var _shown_tint := ""
# The overlay's own last-drawn values. It is refreshed only while it is open (and
# once at the moment it opens), so these only ever move while a player is reading.
var _shown_ov_store: PackedInt32Array = PackedInt32Array()
var _shown_ov_pouch := ""
var _shown_ov_flask := ""
var _shown_ov_basket: PackedStringArray = PackedStringArray()


func setup(kit: AssetKit, field: CropField, work: FarmWork) -> void:
	# Called before `add_child`: attaching a node runs `_ready()` at once, and
	# `_ready()` is where every node here is built from the kit.
	_kit = kit
	_field = field
	_work = work


func _ready() -> void:
	_build_inventory()
	_build_hint()
	_build_overlay()
	# One pass at once, so the first captured frame already shows the real
	# store and the real affordance rather than an empty pair of plates.
	_refresh()
	# How many basket rows the plate's section actually holds: the ink interior
	# ends 3px short of the edge, the first row starts at BASKET_Y, and every row
	# but the last needs its full pitch. The manifest's yield names have to fit
	# inside that number or the seventh writes past the plate - a claim asserted
	# here against the manifest, not discovered in a capture.
	var plate_h := int(_kit.ui_overlay_panel.get_height())
	var rows_fit := int((plate_h - 3 - BASKET_Y - 13) / BASKET_PITCH) + 1
	var possible := _field.yield_names()
	assert(possible.size() <= rows_fit,
		"the manifest yields %d basket names and the overlay holds %d rows"
		% [possible.size(), rows_fit])


func _text(node: Label) -> void:
	# Same metrics the HUD plate was sized against: 13px glyph bands on a 21px
	# pitch. `text_modulate` does not exist in this build; `self_modulate` tints
	# only this node's own drawing, so a plate child keeps the pixels it was
	# authored with, and `parchment` keeps the glyphs inside the palette.
	node.add_theme_font_size_override("font_size", 13)
	node.self_modulate = Color.html(_kit.palette_hex("parchment"))


func _plate(at: Vector2, texture: Texture2D) -> TextureRect:
	var plate := TextureRect.new()
	plate.texture = texture
	# `STRETCH_DISABLE` is a Godot 3 name; this build keeps the natural size
	# under `STRETCH_KEEP`. A stretched pixel plate is a blurred one, and blur
	# is the failure this whole pass is about.
	plate.stretch_mode = TextureRect.STRETCH_KEEP
	plate.position = at
	plate.size = texture.get_size()
	add_child(plate)
	return plate


func _build_inventory() -> void:
	# Icon geometry is read from the manifest, so a bigger sack or a sixth species
	# moves the row by itself: the pitch is the frame width plus an 8px gutter,
	# and the loop runs as long as there are keys - which is as long as there are
	# species, which is as long as there are sacks. All three are asserted equal
	# in `AssetKit._build_seeds()`, so the row can never run out of art.
	_inv_plate = _plate(INV_AT, _kit.ui_inv_panel)
	var seeds: Dictionary = _kit.manifest["seeds"]
	var frame_px: Array = seeds["frame_px"]
	var icon_px := Vector2i(int(frame_px[0]), int(frame_px[1]))
	var pitch := icon_px.x + 8
	var row := INV_AT + Vector2(8, 8)
	var labels := INV_AT + Vector2(8, 8 + icon_px.y + 4)
	for index in _field.species_count():
		var icon := TextureRect.new()
		icon.texture = _kit.seed_icons[_field.species_id(index)]
		icon.stretch_mode = TextureRect.STRETCH_KEEP
		icon.position = row + Vector2(pitch, 0) * index
		add_child(icon)
		_icons.append(icon)
		var count := Label.new()
		_text(count)
		count.position = labels + Vector2(pitch, 0) * index
		add_child(count)
		_counts.append(count)
	# The hand ring sits over the sack the pouch is holding. Authored with a
	# transparent ground for exactly this: it has to mark the icon, not hide it.
	_ring = TextureRect.new()
	_ring.texture = _kit.ui_hand_ring
	_ring.stretch_mode = TextureRect.STRETCH_KEEP
	add_child(_ring)
	_ring.visible = false
	_pouch = Label.new()
	_text(_pouch)
	# Under the rule the plate draws at row 52: the store counts and the pouch
	# count are two different numbers, and the panel keeps them apart the same
	# way the plate does.
	_pouch.position = INV_AT + Vector2(8, 60)
	add_child(_pouch)


func _build_hint() -> void:
	# One plate that changes picture: the two hint panels are keyed by the palette
	# name FarmWork chose, so the plate and the cursor's brackets are picked by
	# the same string and cannot be out of step.
	_hint_plate = _plate(HINT_AT, _kit.ui_hint_panel[_work.hint_tint])
	# The key glyph goes in the well the plate draws (x 12..46, y 22..60). A
	# 13px glyph at (24,30) lands inside it with room on every side, and the
	# prompt starts at x 56, clear of the well, so the text never has to be
	# measured to know where the key ends.
	_key = Label.new()
	_text(_key)
	_key.position = HINT_AT + Vector2(24, 30)
	add_child(_key)
	_prompt = Label.new()
	_text(_prompt)
	_prompt.position = HINT_AT + Vector2(56, 30)
	add_child(_prompt)
	# Nothing is aimed at on the first frame, so the whole panel starts hidden.
	_set_hint_visible(false)


func _build_overlay() -> void:
	# The inventory opened whole. Everything here is a mirror of a number the
	# game already keeps - the store and the pouch from the always-on panel, the
	# flask from FarmWork, the basket from CropField - so the overlay states no
	# rule and the three plates cannot disagree about what the run holds. The
	# seed row copies the panel's geometry from the manifest (same icons, same
	# pitch, counts 4px under them), which is why a sixth species would move this
	# row by itself instead of clipping it.
	_toggle_held.resize(TOGGLE_KEYS.size())
	_ov_plate = _plate(OVERLAY_AT, _kit.ui_overlay_panel)
	_overlay_nodes.append(_ov_plate)
	var title := Label.new()
	_text(title)
	title.text = "satchel  -  Tab/I closes"
	title.position = OVERLAY_AT + Vector2(8, 8)
	add_child(title)
	_overlay_nodes.append(title)
	var seeds: Dictionary = _kit.manifest["seeds"]
	var frame_px: Array = seeds["frame_px"]
	var icon_px := Vector2i(int(frame_px[0]), int(frame_px[1]))
	var pitch := icon_px.x + 8
	var row := OVERLAY_AT + Vector2(8, 28)
	var labels := OVERLAY_AT + Vector2(8, 28 + icon_px.y + 4)
	for index in _field.species_count():
		var icon := TextureRect.new()
		icon.texture = _kit.seed_icons[_field.species_id(index)]
		icon.stretch_mode = TextureRect.STRETCH_KEEP
		icon.position = row + Vector2(pitch, 0) * index
		add_child(icon)
		_ov_icons.append(icon)
		_overlay_nodes.append(icon)
		var count := Label.new()
		_text(count)
		count.position = labels + Vector2(pitch, 0) * index
		add_child(count)
		_ov_counts.append(count)
		_overlay_nodes.append(count)
	# The ring over the sack the pouch is holding, same transparent ground and
	# same offset as the panel's: the two plates mark the same seed the same way.
	_ov_ring = TextureRect.new()
	_ov_ring.texture = _kit.ui_hand_ring
	_ov_ring.stretch_mode = TextureRect.STRETCH_KEEP
	add_child(_ov_ring)
	_overlay_nodes.append(_ov_ring)
	_ov_pouch = Label.new()
	_text(_ov_pouch)
	_ov_pouch.position = OVERLAY_AT + Vector2(8, 84)
	add_child(_ov_pouch)
	_overlay_nodes.append(_ov_pouch)
	_ov_flask = Label.new()
	_text(_ov_flask)
	_ov_flask.position = OVERLAY_AT + Vector2(8, 104)
	add_child(_ov_flask)
	_overlay_nodes.append(_ov_flask)
	_set_overlay_visible(false)


func _refresh() -> void:
	_update_store()
	_update_hand()
	_update_hint()


func _update_store() -> void:
	for index in _counts.size():
		var held := _field.stock_of(index)
		if index >= _shown_store.size():
			_shown_store.append(-1)
		if held == _shown_store[index]:
			continue # same number: no string built, no label touched
		_shown_store[index] = held
		_counts[index].text = "%d" % held
	# Below the rule the plate draws: what the pouch holds and what it may hold,
	# next to the name of the seed in it. One builder for both plates, so the
	# pouch cannot read differently in the column than it does in the overlay.
	var line := _pouch_line()
	if line != _shown_pouch_line:
		_pouch.text = line
		_shown_pouch_line = line


func _pouch_line() -> String:
	var line := "pouch empty"
	if _work.hand_count > 0:
		line = "pouch %d/%d %s" % [_work.hand_count, _field.pouch_cap,
			_field.species_id(_work.hand_kind)]
	return line


func _update_overlay() -> void:
	# Called once at the moment the overlay opens and then on the counts' clock
	# while it is open: the numbers only move when a verb lands, and rebuilding
	# a hidden menu 60 times a second is string work with nothing to say. The
	# seed counts, the ring and the pouch line mirror the always-on panel's
	# values through their own shown-state, so neither plate rewrites what the
	# other has already drawn correctly.
	for index in _ov_counts.size():
		var held := _field.stock_of(index)
		if index >= _shown_ov_store.size():
			_shown_ov_store.append(-1)
		if held == _shown_ov_store[index]:
			continue
		_shown_ov_store[index] = held
		_ov_counts[index].text = "%d" % held
	var line := _pouch_line()
	if line != _shown_ov_pouch:
		_ov_pouch.text = line
		_shown_ov_pouch = line
	var flask_line := "flask %d/%d" % [_work.flask, FarmWork.FLASK_CAP]
	if flask_line != _shown_ov_flask:
		_ov_flask.text = flask_line
		_shown_ov_flask = flask_line
	# The ring over the sack the pouch holds: the panel tracks it every frame
	# because it sits under the aim cursor; here the open edge and the clock are
	# enough, because nothing about the hand moves while a menu is being read.
	var kind := _work.hand_kind
	if kind < 0 or kind >= _ov_icons.size():
		_ov_ring.visible = false
	else:
		_ov_ring.visible = true
		_ov_ring.position = _ov_icons[kind].position - Vector2(4, 4)
	_update_basket()


func _update_basket() -> void:
	# The basket is a tally of names, and a name arrives once and only grows
	# (`_basket_note` is the only writer), so the rows keep the order the names
	# first arrived in and never reshuffle under the reader's eye. Text, not art:
	# the harvest sprites are 32px and up, and a row scaled down to fit is a
	# blurred row, which is the failure this whole UI pass is about.
	var names := _field.basket.keys()
	while _ov_basket.size() < names.size():
		var row := Label.new()
		_text(row)
		row.position = OVERLAY_AT + Vector2(8, BASKET_Y + _ov_basket.size() * BASKET_PITCH)
		add_child(row)
		_ov_basket.append(row)
		_overlay_nodes.append(row)
		row.visible = _overlay_open # a row born while the overlay is closed stays closed
	for index in _ov_basket.size():
		if index >= names.size():
			continue # the name went the way all names eventually do: nowhere, yet
		var line := "%s x%d" % [String(names[index]), int(_field.basket[names[index]])]
		if index < _shown_ov_basket.size():
			if _shown_ov_basket[index] == line:
				continue
			_shown_ov_basket[index] = line
		else:
			_shown_ov_basket.append(line)
		_ov_basket[index].text = line


func set_open(show: bool) -> void:
	# The door the harness and the self-check use: a still run has no keyboard,
	# so a capture meant to show the satchel says so the way `place=` says where
	# to stand. It takes the same path the toggle key takes, minus the key press
	# and the crossing gate - the gate is `_read_toggle`'s, because a player
	# mid-crossing is not a run that asked to see the satchel.
	_set_overlay_visible(show)


func self_test() -> PackedStringArray:
	# The overlay states no rule, so what it can get wrong is what it mirrors and
	# when it is seen; both are checked here on the live nodes, the way the farm
	# rules are. It runs after `FarmWork.self_test()`, whose harvests have left
	# the basket holding something to mirror.
	var fails: PackedStringArray = []
	# Let the panel's clock catch up first: the farm check above moved the store
	# in one synchronous burst, and the panel's labels ride a 0.2 s tick, so
	# without this the panel would still be spelling the pre-burst numbers - a
	# staleness the game itself never shows, because the tick lands 0.2 s later.
	_update_store()
	# Closed by default: a menu that starts open is a wall, not a menu.
	if _overlay_open:
		fails.append("the satchel starts open")
	for node in _overlay_nodes:
		if node.visible:
			fails.append("a closed satchel node is visible")
			break
	# Open: every node seen, and both plates read the numbers the model holds.
	# Compared against the model rather than against each other: the farm check
	# above just moved the store in one synchronous burst, and the panel's labels
	# ride a 0.2 s clock, so the honest claim is that each plate - whichever one
	# drew last - spells what `CropField` and `FarmWork` hold right now.
	set_open(true)
	if not _overlay_open:
		fails.append("opening the satchel did not open it")
	for node in _overlay_nodes:
		if not node.visible:
			fails.append("an open satchel node is hidden")
			break
	var want_line := _pouch_line()
	if _ov_pouch.text != want_line or _pouch.text != want_line:
		fails.append("the satchel pouch reads '%s', the panel '%s', the model '%s'"
			% [_ov_pouch.text, _pouch.text, want_line])
	for index in _ov_counts.size():
		var want := "%d" % _field.stock_of(index)
		if _ov_counts[index].text != want or _counts[index].text != want:
			fails.append("satchel seed %d reads '%s', the panel '%s', the store '%s'"
				% [index, _ov_counts[index].text, _counts[index].text, want])
	# One row per name, in the order the names arrived, each spelling the tally
	# the basket holds. The rows grew on demand when the overlay first opened.
	var names := _field.basket.keys()
	if _ov_basket.size() != names.size():
		fails.append("the satchel drew %d basket rows for %d names"
			% [_ov_basket.size(), names.size()])
	for index in _ov_basket.size():
		if index >= names.size():
			break
		var want := "%s x%d" % [String(names[index]), int(_field.basket[names[index]])]
		if _ov_basket[index].text != want:
			fails.append("basket row %d reads '%s', the basket holds '%s'"
				% [index, _ov_basket[index].text, want])
	# The hint panel's glyph is the context key and nothing else: the panel
	# answers "which key do I press now", and while a job is offered that
	# answer is one letter whatever the job. Read back off the live node the
	# way the overlay's numbers are - the panel draws what FarmWork holds, and
	# the farm check above left both a pose and a hint state to read.
	_update_hint()
	if _work.hint_on:
		if _key.text != _work.context_glyph() or not _key.visible:
			fails.append("the hint panel does not draw the context key FarmWork offers")
	elif _hint_plate.visible:
		fails.append("a panel with nothing offered still drew a glyph")
	# Closed again: the toggle is a toggle, and a satchel that only ever opens
	# is not one.
	set_open(false)
	for node in _overlay_nodes:
		if node.visible:
			fails.append("a closed satchel node survived closing")
			break
	return fails


func _set_overlay_visible(show: bool) -> void:
	_overlay_open = show
	for node in _overlay_nodes:
		node.visible = show
	if show:
		_update_overlay()


func _read_toggle() -> void:
	# Tab/I open and close the satchel; one press, one toggle, edge-detected the
	# way the verb keys are. While the fade is mid-crossing the toggle is refused
	# like every other input: the world under the overlay is not the world the
	# overlay will describe, and the fade is the one moment the player is looking
	# at the seam rather than at the farm.
	for index in TOGGLE_KEYS.size():
		var down := Input.is_key_pressed(TOGGLE_KEYS[index])
		if not down:
			_toggle_held[index] = 0
			continue
		if _toggle_held[index] != 0:
			continue
		_toggle_held[index] = 1
		if _work.world.transitioning():
			continue
		_set_overlay_visible(not _overlay_open)


func _update_hand() -> void:
	# The ring marks the sack the pouch is holding, which is why switching seed
	# kind is visible: the ring moves. Nothing about the store changes, because
	# a kind you put back is returned to the store.
	var kind := _work.hand_kind
	if kind == _shown_ring:
		return
	_shown_ring = kind
	if kind < 0 or kind >= _icons.size():
		_ring.visible = false
		return
	_ring.visible = true
	_ring.position = _icons[kind].position - Vector2(4, 4)


func _update_hint() -> void:
	if not _work.hint_on:
		_set_hint_visible(false)
		return
	var plate_texture: Texture2D = _kit.ui_hint_panel[_work.hint_tint]
	if _work.hint_tint != _shown_tint:
		_hint_plate.texture = plate_texture
		_shown_tint = _work.hint_tint
	_hint_plate.visible = true
	if _work.context_glyph() != _shown_key:
		_key.text = _work.context_glyph()
		_shown_key = _work.context_glyph()
	if _work.hint_text != _shown_prompt:
		_prompt.text = _work.hint_text
		_shown_prompt = _work.hint_text
	_key.visible = true
	_prompt.visible = true


func _set_hint_visible(show: bool) -> void:
	_hint_plate.visible = show
	_key.visible = show
	_prompt.visible = show


func _process(delta: float) -> void:
	# The toggle is read first, before the cursor-tracking: a press that opens
	# the satchel should show it on the same frame, not one frame late.
	_read_toggle()
	# The affordance and the hand ring track the cursor, which moves every frame:
	# a panel showing a stale answer would contradict the colour of the brackets
	# on the ground, and that colour is the cue the player is actually reading.
	# Both are comparisons and visibility flags only, so no string is built here.
	_update_hand()
	_update_hint()
	# The counts are on the same 0.2 s clock the readout uses: they only move
	# when a verb lands, and rebuilding five labels 60 times a second is string
	# work with nothing to say. The overlay rides the same clock, and only while
	# it is open.
	_numbers_accum += delta
	if _numbers_accum < NUMBERS_EVERY:
		return
	_numbers_accum = 0.0
	_update_store()
	if _overlay_open:
		_update_overlay()
