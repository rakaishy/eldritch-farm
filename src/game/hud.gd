class_name HUD
extends Label
## Dev readout, not game UI: the numbers the performance rules claim to hold, so
## a regression in the light pool or the plant count is visible while developing,
## the two numbers that explain the farm's rules (which seeds are legal under
## this sky, how many plants are waiting on water or on dark), and - because the
## world is now split into areas with their own rules - which ground the feet
## are on and which keys that ground answers.
##
## The text sits on `ui/hud_panel_480x96.png`, an opaque plate declared by the
## manifest, and the node lives in a `CanvasLayer` (wired in `main.gd`). Both are
## needed: a night capture showed the glyphs falling from 233,226,207 to 70,75,93
## while the grass behind them went to 22,33,29 — the grade dimmed the text along
## with the field, and anything the rules are taught through stopped reading.

var _kit: AssetKit
var _cycle: DayNight
var _actor: Actor
var _field: CropField
var _work: FarmWork
var _accum := 0.0
# The timestep `--fixed-fps 60` pins a run to. Compared against the `delta` this
# node is handed: equality means the run is pinned, which is exactly when a
# measured frame rate would be meaningless noise in a capture.
const PINNED_STEP := 1.0 / 60.0


func setup(kit: AssetKit, cycle: DayNight, actor: Actor, field: CropField, work: FarmWork) -> void:
	# Called before `add_child`: attaching a node runs its `_ready()` at once, so
	# the refs the plate needs have to be in place first.
	_kit = kit
	_cycle = cycle
	_actor = actor
	_field = field
	_work = work


func _ready() -> void:
	_accum = 1.0 # paint once on the first frame instead of waiting 0.25s
	# The theme's default label metrics were measured first: 16px glyph bands on a
	# 26px pitch, so four lines (the readout plus the refusal line, which is the
	# one the player has to be able to read) needed a 528x120 plate — half the
	# width of the base viewport. A 13px override measures as an 8px shorter block
	# and is still readable at the 1:1 pixel scale a capture renders at, so the
	# plate can stay a strip instead of a panel.
	add_theme_font_size_override("font_size", 13)
	# `text_modulate` does not exist in this build ("Identifier "text_modulate"
	# not declared"), and self_modulate is the safe half anyway: it tints only
	# this node's own drawing, so the plate child keeps the value it was authored
	# with. The colour name comes from the palette so the glyphs stay inside the
	# 32 colours the art was drawn with.
	self_modulate = Color.html(_kit.palette_hex("parchment"))
	# A TextureRect, not a Sprite2D: the plate is an unrotated screen-space image
	# that must draw at exactly the size it was authored at. `STRETCH_DISABLE`
	# is a Godot 3 name — this build's enum keeps the natural size under
	# `STRETCH_KEEP`, which is the same intent. A stretched pixel plate is a
	# blurred one, and blur is the failure this pass is about.
	var plate := TextureRect.new()
	plate.texture = _kit.ui_panel
	plate.stretch_mode = TextureRect.STRETCH_KEEP
	# Drawn under this node's text but still inside the readout's CanvasLayer, so
	# nothing in the world can come over it. The negative position undoes the
	# label's own margin, which puts the plate's corner on the layer's corner and
	# starts the glyphs 8px in from the edge: text touching a plate border reads
	# as clipped.
	plate.show_behind_parent = true
	plate.position = Vector2(-8, -6)
	plate.size = _kit.ui_panel.get_size()
	add_child(plate)


func _legal_seeds() -> int:
	var legal := 0
	for index in _field.species_count():
		if _field.can_sow(index):
			legal += 1
	return legal


func _process(delta: float) -> void:
	_accum += delta
	if _accum < 0.25:
		return
	_accum = 0.0
	# Rebuilt 4 times a second, never per frame: string churn is what makes a
	# HUD cost frames.
	var counts := _field.stage_counts()
	var cell := _actor.cell()
	var shown_fps := Engine.get_frames_per_second()
	# A run pinned by `--fixed-fps 60` (what tools/run.sh does for every capture)
	# hands this function an exact timestep, so its measured rate is only jitter
	# between runs — and one fluctuating glyph block broke `cmp` on a capture pair
	# taken with identical arguments: an 8x9 mask at png (53,23), the fps field.
	# When the step is pinned, report the rate that step is.
	if absf(delta - PINNED_STEP) < 1e-6:
		shown_fps = 1.0 / delta
	text = "fps %5.1f  phase %.2f %s  lights %d/%d  plants %d (stage %d)  player %d,%d\n" % [
		shown_fps,
		_cycle.phase,
		_cycle.sky_word(), # the word the whole game uses for "the sky is up"
		_cycle.lit_count,
		_cycle.pool_size(),
		_field.plant_count(),
		counts[maxi(0, counts.size() - 1)],
		cell.x,
		cell.y,
	]
	# The ground the feet are on, and the keys that ground answers. This is the
	# line that makes the map split visible: a run among the trees reads
	# `wood  G gather K water L reap ; uproot`, so a key that does nothing there
	# is not a mystery, and the legend comes from the same two tables the hint
	# panel already reads - the map's job list and this node's key table - so it
	# cannot name a key this build would refuse. Asked where the player stands
	# (`FarmWork.map_id`), never from a constant, so the line changes at the
	# gate the player can see. The plate's declared 96px height was measured for
	# four text lines, which is what this line plus the refusal line needs.
	text += "%s  %s\n" % [_work.map_id(), _work.verb_legend()]
	# The pouch, not a seed index: sowing costs a seed now, so the number a
	# player needs is what the pouch holds, what it can hold, which kind is in
	# it, and how much the store has left to refill it from. Those are four
	# different numbers and the farm's rules only read correctly if all four
	# are visible: an empty pouch and an empty store look the same otherwise.
	text += "pouch %d/%d %s  store %d  flask %d  basket %d  legal %d  dry %d asleep %d" % [
		_work.hand_count,
		_field.pouch_cap,
		_field.species_id(_work.hand_kind) if _work.hand_kind >= 0 else "-",
		_field.store_total(),
		_work.flask,
		_field.basket_count(),
		_legal_seeds(),
		_field.thirsty_count,
		_field.asleep_count,
	]
	if not _work.status_ok:
		# the reason the last key did nothing, which is how the rules get learned
		text += "\n" + _work.status
