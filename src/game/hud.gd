class_name HUD
extends Label
## Dev readout, not game UI: the numbers the performance rules claim to hold, so
## a regression in the light pool or the plant count is visible while developing,
## and the two numbers that explain the farm's rules (which seeds are legal under
## this sky, how many plants are waiting on water or on dark).

var _cycle: DayNight
var _actor: Actor
var _field: CropField
var _work: FarmWork
var _accum := 0.0


func setup(cycle: DayNight, actor: Actor, field: CropField, work: FarmWork) -> void:
	_cycle = cycle
	_actor = actor
	_field = field
	_work = work


func _ready() -> void:
	self_modulate = Color("e9e2cf") # parchment, from the master palette
	_accum = 1.0 # paint once on the first frame instead of waiting 0.25s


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
	text = "fps %5.1f  phase %.2f  lights %d/%d  plants %d (stage %d)  player %d,%d\n" % [
		Engine.get_frames_per_second(),
		_cycle.phase,
		_cycle.lit_count,
		_cycle.pool_size(),
		_field.plant_count(),
		counts[maxi(0, counts.size() - 1)],
		cell.x,
		cell.y,
	]
	text += "seed %d/%d  flask %d  basket %d  legal %d  dry %d asleep %d" % [
		_work.hand + 1,
		_field.species_count(),
		_work.flask,
		_field.basket_count(),
		_legal_seeds(),
		_field.thirsty_count,
		_field.asleep_count,
	]
	if not _work.status_ok:
		# the reason the last key did nothing, which is how the rules get learned
		text += "\n" + _work.status
