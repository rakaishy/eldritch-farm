class_name CropField
extends Node2D
## Growth is data, not separate sprites: one sheet per crop, six stages, stage =
## frame index. Plants are pooled Sprite2D with their base on the bed cell, so they
## Y-sort with the player instead of floating above a tile layer.

const FRAME_PX := Vector2i(32, 48) # matches *_6stage_192x48.png
const MAX_PLANTS := 320
const STAGE_SECONDS := 18.0 # placeholder cadence; tune with the balance sheet

var kit: AssetKit
var frames := 6
var _crop_names: Array[String] = []
var _plants: Array[Sprite2D] = []
var _stage: PackedInt32Array = PackedInt32Array()
var _timers: PackedFloat32Array = PackedFloat32Array()
var _by_stage: PackedInt32Array = PackedInt32Array()


func build(asset_kit: AssetKit, bed_list: Array) -> void:
	kit = asset_kit
	for config_value in kit.manifest["layers"]:
		var config: Dictionary = config_value
		if String(config.get("name", "")) != "crops":
			continue
		assert(int(config["frames"]) > 1, "crops need more than one growth stage")
		assert(int(config["frame_px"][0]) == FRAME_PX.x \
			and int(config["frame_px"][1]) == FRAME_PX.y, "FRAME_PX disagrees with the manifest")
		for key in kit.crop_sheets:
			_crop_names.append(String(key))
	_by_stage.resize(frames)
	for bed in bed_list:
		var crop_index: int = _crop_names.find(String(bed["crop"]))
		if crop_index < 0:
			continue
		for cell in Grid.cells(bed["rect"]):
			_plant(cell, crop_index)


func plant_count() -> int:
	return _plants.size()


func stage_counts() -> PackedInt32Array:
	return _by_stage


func _plant(cell: Vector2i, crop_index: int) -> void:
	if _plants.size() >= MAX_PLANTS:
		push_warning("plant pool exhausted; density needs a bigger pool")
		return
	var sprite := Sprite2D.new()
	sprite.texture = kit.crop_sheets[_crop_names[crop_index]]
	sprite.hframes = frames
	sprite.vframes = 1
	# 48px art with its base at the art's bottom edge: half a frame up lands that
	# edge on the cell floor, which is also the sort key.
	sprite.offset = Vector2(0, -FRAME_PX.y * 0.5)
	sprite.position = Grid.feet_px(cell)
	add_child(sprite)
	_plants.append(sprite)
	_stage.append(0)
	# staggered start times: a field that germinates in lockstep looks mechanical.
	_timers.append(randf() * STAGE_SECONDS)
	_by_stage[0] += 1


func _process(delta: float) -> void:
	for index in _stage.size():
		var stage: int = _stage[index]
		if stage >= frames - 1:
			continue # harvest-ready until picked; picking is not implemented yet
		_timers[index] += delta
		if _timers[index] < STAGE_SECONDS:
			continue
		_timers[index] = 0.0
		_stage[index] = stage + 1
		_by_stage[stage] -= 1
		_by_stage[stage + 1] += 1
		_plants[index].frame = stage + 1
