#!/usr/bin/env bash
# Run the game, or drive a bounded self-check / screenshot capture inside it.
#
#   tools/run.sh --play                                # real window, all effects
#   tools/run.sh --bench 90                            # headless self-check
#   tools/run.sh --play --capture /abs/day.png --at 90 # real render of frame 90
#   ... --place 36,27 --facing up                      # stands the player anywhere
#     and points them at something: a headless run has no keyboard, so a capture
#     meant to show the aim cursor has to say where the player stands.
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
PLACE=""
FACING=""
PLAY=0

while [[ $# -gt 0 ]]; do
	case "$1" in
		--play) PLAY=1; shift ;;
		--bench) BENCH="$2"; shift 2 ;;
		--capture) CAPTURE="$2"; shift 2 ;;
		--at) AT="$2"; shift 2 ;;
		--stem) STEM="$2"; shift 2 ;;
		--phase) PHASE="$2"; shift 2 ;;
		--place) PLACE="$2"; shift 2 ;;
		--facing) FACING="$2"; shift 2 ;;
		-h | --help) sed -n '2,29p' "$0"; exit 0 ;;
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
if [[ -n "$PLACE" ]]; then
	USER_ARGS+=("place=$PLACE")
fi
if [[ -n "$FACING" ]]; then
	USER_ARGS+=("facing=$FACING")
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
		# `--resolution` fixes the window at the base viewport, so captured
		# frames are 960x540 and comparable between runs.
		echo "capture: $GODOT --path $PROJECT --resolution 960x540 --fixed-fps 60 --quit-after $FRAMES"
		exec "$GODOT" --path "$PROJECT" --position 60,60 --resolution 960x540 \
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
