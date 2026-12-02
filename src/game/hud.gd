class_name HUD
extends Label
## Dev readout, not game UI: the numbers the performance rules claim to hold, so
## a regression in the light pool or the plant count is visible while developing.

var _cycle: DayNight
var _actor: Actor
var _field: CropField
var _accum := 0.0


func setup(cycle: DayNight, actor: Actor, field: CropField) -> void:
	_cycle = cycle
	_actor = actor
	_field = field


func _ready() -> void:
	self_modulate = Color("e9e2cf") # parchment, from the master palette
	_accum = 1.0 # paint once on the first frame instead of waiting 0.25s


func _process(delta: float) -> void:
	_accum += delta
	if _accum < 0.25:
		return
	_accum = 0.0
	# Rebuilt 4 times a second, never per frame: string churn is what makes a
	# HUD cost frames.
	var counts := _field.stage_counts()
	var cell := _actor.cell()
	text = "fps %5.1f  phase %.2f  lights %d/%d  plants %d (stage %d)  player %d,%d" % [
		Engine.get_frames_per_second(),
		_cycle.phase,
		_cycle.lit_count,
		_cycle.pool_size(),
		_field.plant_count(),
		counts[maxi(0, counts.size() - 1)],
		cell.x,
		cell.y,
	]
