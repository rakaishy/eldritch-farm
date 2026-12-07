class_name TransitionFade
extends Node2D
## The one animation in the game, and the thing that makes two areas read as
## two places: a band of dark that closes over the screen, hides the swap of
## one whole map for another, then opens again. No scrolling, no panning: the
## two screens are separate because what is on them has never overlapped.
##
## It lives in the world layer, not the HUD layer, for the same reason the
## readout does not: the player has to keep reading the counters and the map
## line while the ground changes. `z_index` puts it above the tile layers and
## above every sprite, and the HUD's `CanvasLayer` stays on top of it.
##
## Timing is a constant multiplied by `delta`, never a frame count, so it runs
## at the same wall-clock length whatever the frame rate is. Under the gate's
## `--fixed-fps 60` that makes it byte-reproducible, which is what the capture
## pairs still need: a fade that jittered would break the claim that two runs
## at the same `--at` are identical.

const BAND_H := 252 # the closed band at its narrowest, in px (see below)
const SECONDS := 0.7 # the whole in-out; the swap happens at the middle of it
const CROSS_AT := 0.5 # "the world changes under the dark", not at the end

# The world is `MAP_TILES * TILE` = 960x544 px, so the band is measured against
# that rectangle and the camera shows all but the last 4px of it.
const SCREEN_PX := Vector2(Grid.MAP_TILES) * Grid.TILE

var _cover: ColorRect = null
var _time := -1.0 # < 0 means the screen is not changing


func build() -> void:
	# z_index before attaching: the fade has to sit above the world's sprites
	# and below the HUD layer whatever order the tree happens to be in.
	z_index = 100
	visible = false
	_cover = ColorRect.new()
	_cover.name = "Blackout"
	_cover.color = Color(0.0, 0.0, 0.0, 1.0)
	# Authored to the full screen; the animation only moves its edges.
	_cover.size = Vector2(SCREEN_PX)
	add_child(_cover)


func play() -> void:
	_time = 0.0
	visible = true
	_paint_cover(0.0)


func started() -> bool:
	return _time >= 0.0


func crossed() -> bool:
	# The one question the world asks before it changes the map: is the dark
	# at its deepest? Asked as a fraction of the constant above, so moving
	# `SECONDS` cannot move the swap away from the middle by accident.
	return _time >= SECONDS * CROSS_AT


func advance(delta: float) -> void:
	if _time < 0.0:
		return
	_time += delta
	var done := _time / SECONDS
	# Cover the whole screen for an instant at the middle so the swap is
	# invisible: a wipe would say the two places are neighbours on one long
	# sheet, which is the thing this whole change is meant to deny.
	var weight := 1.0 - absf(done - CROSS_AT) / CROSS_AT
	_paint_cover(clampf(weight, 0.0, 1.0))
	if _time >= SECONDS:
		_time = -1.0
		visible = false


func _paint_cover(weight: float) -> void:
	# weight 0 = a band the height of the hearth chimney across the middle;
	# weight 1 = the whole screen. Growing the centred rectangle from a
	# band-height baseline keeps the closed state readable (the gate and the
	# path stay legible above and below it) and still guarantees the swap
	# itself is never seen. Named `_paint_cover`, not `_draw`: `Node2D`
	# already owns `_draw()` and a two-argument override fails to compile
	# against it (measured: "The function signature doesn't match the parent").
	var height := float(BAND_H) + float(SCREEN_PX.y - BAND_H) * weight
	_cover.size = Vector2(SCREEN_PX.x, height)
	_cover.position = Vector2(0.0, (SCREEN_PX.y - height) * 0.5)
	modulate.a = clampf(weight, 0.0, 1.0)
