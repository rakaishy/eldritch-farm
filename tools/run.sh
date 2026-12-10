#!/usr/bin/env bash
# Run the game, or drive a bounded self-check / screenshot capture inside it.
#
#   tools/run.sh --play                                # real window, all effects
#   tools/run.sh --bench 90                            # headless self-check
#   tools/run.sh --play --capture /abs/day.png --at 90 # real render of frame 90
#   tools/run.sh --play --capture /abs/day.png --at 90 --fullscreen
#     ... --map wood --place 2,9 --facing left --walk door   # which area, where
#     in it, which way it looks, and whether it is mid-crossing: a headless run
#     has no keyboard, so a capture meant to show the aim cursor, or a border
#     crossing, has to say so. `--place` is asserted against the area's own
#     screen (`place= is off the wood screen` is a farmstead coordinate), and
#     `--walk door` holds the direction that area's portal data says its door
#     opens, then lets go once the far side is the world.
#     `--inv` opens the satchel overlay for the shot: a still never presses Tab,
#     so a capture meant to show the inventory says so, through the same path
#     the toggle key takes.
#     `--work` asks the shot to show the work pose: a still never presses a key,
#     so a capture meant to show the figure answering a verb says so, through
#     the same forwarder the F key takes - and the pose is the one-shot a landed
#     verb takes, so pair it with an `--at` inside the first third of a second.
#     `--fullscreen` asks for the whole display instead of the 960x540 base window:
#     this box's compositor shrinks a 960x540 request to 456x494 (below the base,
#     which the capture tool refuses), while fullscreen comes back 3840x2160 with
#     one area's 960x544 screen at scale 1.000, centred - exact integer pixels,
#     so a crop is a whole number of world pixels and `magick compare -metric AE`
#     is exact.
#   tools/run.sh --bench 40 --probe        # also prints one PROBE-MAP line per
#     area: where that area's door, gate, boundary column, far edge, road ends
#     and lamp count lie, and how many beds, fallow cells and wild plants it
#     authored. Any question about where a place's door is gets answered by
#     running this line, not by reading a map's constants or counting a picture.
#
# What this build (Godot 4.7.2, no GPU, no X server on this box) can and cannot
# do, established by running it:
#   - `--rendering-driver dummy` renders nothing at all: viewport readbacks come
#     back null. It is the fastest, quietest way to exercise game logic, so the
#     self-check uses it.
#   - Without it the engine still asks for Vulkan, fails, and falls back to a
#     software 2D window renderer whose surface is 64x64: any capture comes back
#     64x64, cropped. So captures need a display and a real driver (`--play`).
#   - `--quit-after N` bounds a run, `--fixed-fps 60` makes frame N mean the same
#     world state every time, which is what makes captures diffable.
#
# Game-side arguments go after `--` and are read by src/main.gd.

set -euo pipefail

cd "$(dirname "$0")/.."
PROJECT="$PWD"
GODOT="${GODOT:-godot}"

BENCH=""
CAPTURE=""
AT=""
STEM=""
PHASE=""
MAP=""
PLACE=""
FACING=""
WALK=""
INV=0
WORK=0
PROBE=0
FULLSCREEN=0
PLAY=0

while [[ $# -gt 0 ]]; do
	case "$1" in
		--play) PLAY=1; shift ;;
		--bench) BENCH="$2"; shift 2 ;;
		--capture) CAPTURE="$2"; shift 2 ;;
		--at) AT="$2"; shift 2 ;;
		--stem) STEM="$2"; shift 2 ;;
		--phase) PHASE="$2"; shift 2 ;;
		--map) MAP="$2"; shift 2 ;;
		--place) PLACE="$2"; shift 2 ;;
		--facing) FACING="$2"; shift 2 ;;
		--walk) WALK="$2"; shift 2 ;;
		--inv) INV=1; shift ;;
		--work) WORK=1; shift ;;
		--probe) PROBE=1; shift ;;
		--fullscreen) FULLSCREEN=1; shift ;;
		-h | --help) sed -n '2,46p' "$0"; exit 0 ;;
		*) echo "unknown option: $1" >&2; exit 2 ;;
	esac
done

if [[ -n "$CAPTURE" || -n "$STEM" ]] && [[ "$PLAY" != 1 ]]; then
	if [[ -z "${DISPLAY:-}" && -z "${WAYLAND_DISPLAY:-}" ]]; then
		echo "capture needs a real driver: without DISPLAY or WAYLAND_DISPLAY this" >&2
		echo "build falls back to a 64x64 software renderer, and 'dummy' renders" >&2
	echo "nothing at all. Run --play on a machine with a display to capture." >&2
		exit 2
	fi
fi

USER_ARGS=()
if [[ -n "$CAPTURE" ]]; then
	USER_ARGS+=("capture=$CAPTURE")
fi
if [[ -n "$STEM" ]]; then
	USER_ARGS+=("stem=$STEM")
fi
if [[ -n "$AT" ]]; then
	USER_ARGS+=("at=$AT")
fi
if [[ -n "$PHASE" ]]; then
	USER_ARGS+=("phase=$PHASE")
fi
if [[ -n "$MAP" ]]; then
	USER_ARGS+=("map=$MAP")
fi
if [[ -n "$PLACE" ]]; then
	USER_ARGS+=("place=$PLACE")
fi
if [[ -n "$FACING" ]]; then
	USER_ARGS+=("facing=$FACING")
fi
if [[ -n "$WALK" ]]; then
	USER_ARGS+=("walk=$WALK")
fi
if [[ "$INV" == 1 ]]; then
	USER_ARGS+=("inv=1")
fi
if [[ "$WORK" == 1 ]]; then
	USER_ARGS+=("work=1")
fi
if [[ "$PROBE" == 1 ]]; then
	# Only ever a headless run: the probe reads what a map authored, not pixels.
	USER_ARGS+=("probe=1")
fi

if [[ "$PLAY" == 1 ]]; then
	if [[ -z "${DISPLAY:-}" && -z "${WAYLAND_DISPLAY:-}" ]]; then
		echo "no display: a real window needs DISPLAY or WAYLAND_DISPLAY." >&2
		echo "on a headless box use --bench instead." >&2
		exit 2
	fi
	if [[ -n "$CAPTURE" || -n "$STEM" ]]; then
		# Deterministic capture: one fixed timestep, quit after the last frame.
		FRAMES="${AT:-90}"
		FRAMES="${FRAMES##*,}"
		# `--resolution` fixes the window at the base viewport, so captured frames
		# are 960x540 and comparable between runs. `--fullscreen` takes the whole
		# display instead, which on this box is the only way to get a render at
		# or above the base size (see the header).
		local_window=(--position 60,60 --resolution 960x540)
		if [[ "$FULLSCREEN" == 1 ]]; then
			local_window=(--fullscreen)
		fi
		echo "capture: $GODOT --path $PROJECT ${local_window[*]} --fixed-fps 60 --quit-after $FRAMES"
		exec "$GODOT" --path "$PROJECT" "${local_window[@]}" \
			--fixed-fps 60 --quit-after "$FRAMES" -- "${USER_ARGS[@]}"
	fi
	echo "play: $GODOT --path $PROJECT"
	exec "$GODOT" --path "$PROJECT" --position 100,60
fi

[[ -z "$BENCH" ]] && BENCH=60
USER_ARGS+=("bench=$BENCH")
echo "self-check: $GODOT --path $PROJECT --headless --rendering-driver dummy --quit-after $BENCH"
exec "$GODOT" --path "$PROJECT" --headless --rendering-driver dummy \
	--quit-after "$BENCH" -- "${USER_ARGS[@]}"
