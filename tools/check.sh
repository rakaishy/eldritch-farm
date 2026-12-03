#!/usr/bin/env bash
# Verification gate. Two steps, because neither is enough on its own:
#
#   1. `--import` parses and compiles every script in the project. `--check-only`
#      cannot resolve `class_name` types across files, so it reports false
#      "Could not find type X" errors here and is not usable as the gate.
#   2. a bounded headless run, because API mistakes that only appear at runtime
#      (missing methods, bad tile ids, wrong resource types) never show up in a
#      compile check.
#
# Any SCRIPT ERROR / parse error / runtime ERROR fails the gate. The bounded run
# also asserts the sowing and day/night rules (`FarmWork.self_test`): a failure
# there prints an `ERROR: farm self-test` line, so the gate is the test harness
# for the behaviour no screenshot can show.

set -uo pipefail
cd "$(dirname "$0")/.."

GODOT="${GODOT:-godot}"
BENCH="${BENCH:-60}"
LOG="$(mktemp -t eldritch-check.XXXX)"
FAILED=0

echo "1/2 compile: $GODOT --path . --headless --import"
"$GODOT" --path . --headless --import >"$LOG" 2>&1
if grep -qE 'SCRIPT ERROR|Parse Error' "$LOG"; then
	FAILED=1
	grep -E 'SCRIPT ERROR|Parse Error' -A2 "$LOG" | head -40
fi

echo "2/2 run: $GODOT --path . --headless --rendering-driver dummy --quit-after $BENCH -- bench=$BENCH"
# `--rendering-driver dummy` must accompany `--headless`: the default driver still
# asks for Vulkan, fails at 960x540, and silently falls back to a ~64x64 window
# renderer that crops the world.
"$GODOT" --path . --headless --rendering-driver dummy \
	--quit-after "$BENCH" --print-fps -- "bench=$BENCH" >"$LOG" 2>&1
grep -E 'BENCH|TEST|FPS' "$LOG" | head -6
# Errors about Vulkan and the missing swapchain are expected on a headless box
# without a GPU; anything else is the project's own fault. The filter is kept
# deliberately narrow: the first version of this HUD (a `Sprite2D` plate) ended the
# run with "1 RID of type CanvasItem was leaked" plus a decal-atlas complaint, and
# that was a real defect to fix rather than noise to whitelist — declaring the
# plate as a `TextureRect` made both reports go away.
if grep -E 'SCRIPT ERROR|Parse Error|ERROR:' "$LOG" | grep -vEi 'vulkan|swapchain|swap chain|GPU|error 43'; then
	FAILED=1
fi
if ! grep -q '^BENCH ' "$LOG"; then
	FAILED=1
	echo "the run produced no BENCH line"
fi

rm -f "$LOG"
if [[ "$FAILED" == 0 ]]; then
	echo "check: ok"
else
	echo "check: FAILED" >&2
	exit 1
fi
