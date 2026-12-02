extends Node2D

# Built-in screenshot tool: `godot --path . --headless --rendering-driver dummy
# --fixed-fps 60 --quit-after 90 "capture=/abs/path/day.png,at=90"`.
#
# This is the headless-corrected screenshot path: the game renders through the
# ordinary 2D pipeline, and the frame is read back from the engine's master
# screen texture, so a captured file is a real render of the world rather than a
# hand-drawn approximation of it. Captured images come back at the base viewport
# size (960x540), which is the size the art pass has to match.
#
# `at=` is a frame index. Pair it with `--fixed-fps 60` (see tools/run.sh) so the
# simulation, the camera and the day/night clock reach the same state every time,
# which is what makes repeated captures diffable.
#
# `extends Node2D`, not `Node`: the readback needs `get_viewport().get_texture()`
# (a CanvasItem/Node tree position is required) and `queue_free()`.

## Output images, for example `capture=/tmp/opencode/eldritch-farm/day.png`.
## One path per frame, in the same order as `at=`.
@export var out_paths: Array[String] = []

## Frames to capture, for example `at=90` or `at=45,90`.
@export var at_frame: Array[int] = []

## Used for frames that have no explicit path: `day.png-01.png`. Lets one run
## produce a day frame and a night frame from a single argument.
@export var stem: String = ""

## Cap so a bad `at=` list cannot flood the output directory.
@export var max_captures: int = 8

var _master: Texture = null
var _sprite: Sprite2D = null
var _index := 0
var _frames := 0
var _captured := 0


func _ready() -> void:
	if out_paths.is_empty() and stem.is_empty():
		queue_free()
		return
	# The master screen texture is created lazily, on the first frame that is
	# actually captured. Building it in `_ready()` fails with error 32 because the
	# viewport has not finished registering itself in the group graph yet.
	visible = false
	print("capture: %d frame(s), max %d image(s)" % [at_frame.size(), max_captures])


func _process(_delta: float) -> void:
	_frames += 1
	while _index < at_frame.size() and _frames >= at_frame[_index]:
		_capture_to(_path_for(_index))
		_index += 1
	if _index >= at_frame.size():
		queue_free()


func _path_for(i: int) -> String:
	if i < out_paths.size():
		return out_paths[i]
	if stem.is_empty():
		return ""
	return "%s-%02d.png" % [stem, i]


func _capture_to(path: String) -> void:
	if _captured >= max_captures:
		push_warning("capture: cap reached, ignoring further frames")
		return
	if path.is_empty():
		push_warning("capture: no output path for this frame")
		return
	if _master == null:
		# 4.7 has no `CanvasItem.get_screen_texture()`; the master screen is the
		# root viewport's own texture.
		_master = get_viewport().get_texture()
		if _master == null:
			push_warning("capture: no master screen texture available")
			return
		_sprite = Sprite2D.new()
		_sprite.texture = _master
		# The master screen matches the output resolution exactly, so no offset or
		# scale is needed.
		_sprite.offset = Vector2.ZERO
		add_child(_sprite)
	var image: Image = _sprite.texture.get_image()
	if image == null:
		push_warning("capture: the render returned no image (a headless run with 'dummy' renders nothing)")
		return
	# A headless box without a GPU falls back to a software 2D window renderer
	# whose surface is 64x64, so the readback is a crop of the world. Refuse it:
	# a screenshot that small cannot say anything about the art.
	if image.get_width() < Grid.VIEW.x or image.get_height() < Grid.VIEW.y:
		push_warning("capture: render is %dx%d, below the %dx%d base viewport - run this with a display" % [
			image.get_width(),
			image.get_height(),
			Grid.VIEW.x,
			Grid.VIEW.y,
		])
		return
	var failed := image.save_png(path)
	if failed == Error.OK:
		_captured += 1
		print("capture: wrote %s (%dx%d)" % [path, image.get_width(), image.get_height()])
		# A window is not the world. The window manager may hand back something
		# shorter than the world, the camera then clamps inside its limits, and
		# the pixels stop lining up with world pixels at the familiar offset.
		# Read the viewport's own world->screen transform instead of guessing where
		# world (0,0) landed: a guess made by trimming the letterbox is meaningless
		# once the view is cropped, and a nested camera is not always findable
		# from the root viewport.
		var tf: Transform2D = get_viewport().get_canvas_transform()
		var at: Vector2 = tf * Vector2.ZERO
		print("capture: world 0,0 is at png %d,%d scale %.3f (world at png 0,0 = %d,%d)" % [
			int(at.x), int(at.y), tf.get_scale().x,
			int(-at.x / tf.get_scale().x), int(-at.y / tf.get_scale().x)])
	else:
		# 4.7 returns an Error enum value from `save_png()`, not a String, and
		# there is no `OS.error_string()` to turn it into text.
		push_warning("capture: save failed, error code %d" % failed)
