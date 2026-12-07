class_name DayNight
extends Node2D
## Time of day is a grade plus a pool of lights: zero re-authored art, and the
## 32-colour master palette is untouched. `mood/night_variant_960x540.png` is the
## same proof offline - one tiled day asset, graded, nothing redrawn.
##
## Deliberately NOT a per-pixel palette-LUT shader: a nearest-of-32 search is
## 518k pixels x 32 samples per frame, which does not fit a 16.6ms budget. If
## colour fidelity ever demands it, measure first, then adopt.

const CYCLE_SECONDS := 150.0 # one day, placeholder pacing
const MAX_LIGHTS := 24
const VIEW_MARGIN := 64.0

# Grades reference palette names, never invented colours. Night keeps hue
# (dusk_violet/night_base lean) instead of collapsing to grey.
const GRADE_DAY := Color(1.00, 1.00, 1.00)
const GRADE_DUSK := Color(0.86, 0.72, 0.92)
const GRADE_NIGHT := Color(0.30, 0.33, 0.45)
const GRADE_DAWN := Color(0.74, 0.66, 0.80)
# Water reflects the sky, so a grade alone erases the pond: `water_mid` and
# `grass_mid` both land on near-black and the field and the water become
# indistinguishable in a night capture. The water layer is lifted against the
# grade instead of re-authored - the palette and the tiles stay untouched.
# Measured in a capture: the lift has to clear the grass (0.30 grade puts both
# at ~20/8-bit) but stay under the lantern pools, or the pond steals the
# composition from the hearth.
const MOONLIFT := Color(1.45, 1.60, 1.95)

var kit: AssetKit
var focus := Vector2.ZERO
var phase := 0.55 # 0..1 through the day; start at dusk, the look under test
var darkness := 0.0 # 0 = full day, 1 = full night. The crop simulation and the
# light pool both read this one number, so "when does a night crop grow" and
# "when does a lantern come on" can never disagree.
var lit_count := 0

var _modulate: CanvasModulate
var _water: TileMapLayer
var _lights: Array[PointLight2D] = []
# Which pool slots stand for a lamp in the place the player is in. A map with
# fewer lamps than the pool leaves the rest inactive rather than drawing light
# from an anchor that belongs to the place on the other side of the border.
# The light nodes carry their own positions: one source for where a lamp is.
var _anchor_active := PackedByteArray()
var _flicker_phase: PackedFloat32Array = PackedFloat32Array()
var _mover: Actor = null
var _mover_slot := -1


func build(asset_kit: AssetKit, pool: int) -> void:
	kit = asset_kit
	# One pool for every place, sized for the place with the most lamps plus the
	# one the player carries: `main.gd` asks `GameWorld` for that number, so a
	# map that gains a lantern grows the pool by itself, and a map that has
	# fewer lights uses the pool it was given without a second allocation at
	# the border.
	assert(pool > 0 and pool <= MAX_LIGHTS, "the light pool has to hold every lamp and the carried one")
	_modulate = CanvasModulate.new()
	add_child(_modulate)
	for index in pool:
		_anchor_active.append(0)
		_add_light(Vector2.ZERO)


func bind_map(area: MapArea) -> void:
	# The pool lights one place at a time, so this is called at the same instant
	# the picture swaps: the anchors are re-pointed at the new place's lamps,
	# the slots that place has no lamp for go inactive, and the carried lamp
	# keeps its slot. Nodes are never created or destroyed here, only moved and
	# switched, which is what keeps a border crossing free of allocation.
	_water = area.layer("water")
	var anchors := area.light_anchors
	assert(anchors.size() < _lights.size(),
		"%s has more lamps than the pool holds" % area.id)
	for index in _lights.size():
		_anchor_active[index] = 0
		_lights[index].visible = false
	for index in anchors.size():
		_anchor_active[index] = 1
		_lights[index].position = anchors[index]
	if _mover_slot >= 0:
		_anchor_active[_mover_slot] = 1
		_lights[_mover_slot].position = _mover.position + _mover.lamp_glass()


func follow(carrier: Actor) -> void:
	# One pool slot tracks a moving lamp instead of a fixed world point, so the
	# lantern a worker carries lights the way the gate's do: same flicker, same
	# darkness ramp, same cull. The last slot is reserved for it, which is why
	# `main.gd` asks for a pool of lamps + 1 - there is one player, and the
	# cap stays a rule rather than a suggestion.
	if _mover_slot >= 0:
		return
	assert(_lights.size() < MAX_LIGHTS, "no slot left for the carried lamp")
	_mover = carrier
	_mover_slot = _lights.size() - 1
	_anchor_active[_mover_slot] = 1
	_lights[_mover_slot].position = _mover.position + _mover.lamp_glass()



func _add_light(at: Vector2) -> void:
	var light := PointLight2D.new()
	light.texture = kit.light_glow
	light.position = at
	light.visible = false
	add_child(light)
	_lights.append(light)
	_flicker_phase.append(randf() * TAU * 2.0)


func pool_size() -> int:
	return _lights.size()


func is_dark() -> bool:
	# The switch every rule about night crops keys off: the same 0.5 the lanterns
	# are already ramping past, so the world does not change its mind twice.
	return darkness >= 0.5


func sky_word() -> String:
	# Messages name the sky the way the player sees it, and one call keeps the
	# wording of every refusal consistent.
	return "the dark" if is_dark() else "the light"


func _process(delta: float) -> void:
	phase = fmod(phase + delta / CYCLE_SECONDS, 1.0)
	darkness = clampf((phase - 0.5) / 0.22, 0.0, 1.0)
	_modulate.color = _grade_at(phase)
	if _water != null:
		# 1.0 at day, so a day capture is pixel-identical; the pond only lifts as
		# the night grade comes in.
		_water.modulate = Color(1.0, 1.0, 1.0).lerp(MOONLIFT, darkness)
	_light_pool(darkness)


func _light_pool(darkness: float) -> void:
	# Culling by the camera rectangle is why a 24-light pool is free: only the
	# lights inside the viewport are ever enabled, and none are allocated here.
	var half := Vector2(Grid.VIEW) * 0.5 + Vector2(VIEW_MARGIN, VIEW_MARGIN)
	var view := Rect2(focus - half, half * 2.0)
	if _mover_slot >= 0 and _anchor_active[_mover_slot]:
		# Re-read the carrier every frame: no allocation. The offset comes from the
		# actor because which hand the glass is in depends on which row the sprite
		# shows, so a turn moves the light with the lamp instead of leaving it on
		# the old hand.
		_lights[_mover_slot].position = _mover.position + _mover.lamp_glass()
	lit_count = 0
	for index in _lights.size():
		if not _anchor_active[index]:
			# No lamp here: this place does not have one at that slot.
			_lights[index].visible = false
			continue
		# Two gates, and both are needed. The view rectangle is why a 24-light
		# pool is free; the darkness test is what keeps a day capture comparable with
		# the art it was authored from: an enabled light lifts every art pixel inside
		# its radius by roughly 5% even at the `0.10` day end of the ramp, which made
		# per-cell colour counts and the character sheet disagree for reasons that
		# had nothing to do with the art. A lantern is not lit at noon.
		var on := darkness > 0.0 and view.has_point(_lights[index].position)
		_lights[index].visible = on
		if not on:
			continue
		lit_count += 1
		var pulse := 0.85 + 0.15 * sin(phase * TAU * 12.0 + _flicker_phase[index])
		_lights[index].energy = lerpf(0.10, 1.45, darkness) * pulse


func _grade_at(t: float) -> Color:
	if t < 0.45:
		return GRADE_DAY
	if t < 0.62:
		return GRADE_DAY.lerp(GRADE_DUSK, (t - 0.45) / 0.17)
	if t < 0.80:
		return GRADE_DUSK.lerp(GRADE_NIGHT, (t - 0.62) / 0.18)
	if t < 0.94:
		return GRADE_NIGHT
	return GRADE_NIGHT.lerp(GRADE_DAWN, (t - 0.94) / 0.06)
