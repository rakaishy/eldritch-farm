class_name FarmUI
extends Node2D
## The two panels that make the farm answer back: what you have, and which key
## does something at the cursor right now. The readout (`hud.gd`) is for the
## developer; these are for the player, and they are the only place the game
## states an affordance instead of leaving it to be discovered by pressing keys.
##
## Both are plates the manifest declares, drawn at 1:1 by a `TextureRect`, inside
## the same `CanvasLayer` as the readout and at fixed UI offsets below it. A
## `CanvasLayer` is placed in window pixels, not world ones, so the panels land
## at the same png coordinates whatever the camera, the sky or the actor is
## doing - the same property that made the readout readable at night. Nothing
## here depends on the window size: the panels are stacked in the left column,
## one plate height apart.
##
## Why the panels are plates and not text over the field: a night capture measured
## the field at 22,33,29 while the glyphs fell to 70,75,93, so the rules the
## player is being taught were unreadable at exactly the moment they mattered.
##
## The hint panel is not a second rule engine. It prints `FarmWork.hint_key`,
## `hint_text` and `hint_tint`, which FarmWork computes from the same `_find_aim()`
## and the same `can_sow`/`ripe`/`awake`/`needs_water` calls its verbs make. The
## panel's only job is to draw those three values, which is why the prompt and the
## key can never disagree with what the key actually does.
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

var _inv_plate: TextureRect
var _hint_plate: TextureRect
var _ring: TextureRect
var _icons: Array[TextureRect] = []
var _counts: Array[Label] = []
var _pouch: Label
var _key: Label
var _prompt: Label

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


func setup(kit: AssetKit, field: CropField, work: FarmWork) -> void:
	# Called before `add_child`: attaching a node runs `_ready()` at once, and
	# `_ready()` is where every node here is built from the kit.
	_kit = kit
	_field = field
	_work = work


func _ready() -> void:
	_build_inventory()
	_build_hint()
	# One pass at once, so the first captured frame already shows the real
	# store and the real affordance rather than an empty pair of plates.
	_refresh()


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
	# next to the name of the seed in it. Two numbers the store row above does
	# not say, and the reason a player would press a number key instead of J.
	var line := "pouch empty"
	if _work.hand_count > 0:
		line = "pouch %d/%d %s" % [_work.hand_count, _field.pouch_cap,
			_field.species_id(_work.hand_kind)]
	if line != _shown_pouch_line:
		_pouch.text = line
		_shown_pouch_line = line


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
	if _work.hint_key != _shown_key:
		_key.text = _work.hint_key
		_shown_key = _work.hint_key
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
	# The affordance and the hand ring track the cursor, which moves every frame:
	# a panel showing a stale answer would contradict the colour of the brackets
	# on the ground, and that colour is the cue the player is actually reading.
	# Both are comparisons and visibility flags only, so no string is built here.
	_update_hand()
	_update_hint()
	# The counts are on the same 0.2 s clock the readout uses: they only move
	# when a verb lands, and rebuilding five labels 60 times a second is string
	# work with nothing to say.
	_numbers_accum += delta
	if _numbers_accum < NUMBERS_EVERY:
		return
	_numbers_accum = 0.0
	_update_store()
