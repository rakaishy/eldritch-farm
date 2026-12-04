#!/usr/bin/env bash
# One-way sync from the art generator into the project. Generated art is
# replaceable, hand-corrected art is not, so anything you have edited by hand
# must be listed in KEEP below and will be skipped with a warning.
set -euo pipefail

SRC="${1:-/tmp/opencode/eldritch-farm-style-bible}"
DST="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/assets"
KEEP=() # append filenames here once you hand-correct them

[ -d "$SRC" ] || { echo "missing generator output: $SRC" >&2; exit 1; }
mkdir -p "$DST"
# `mood/` is deliberately NOT in this list: the night-variant contact sheet is
# the generator's own offline proof, it has no runtime reader, and a 960x540
# png in the project would be dead weight the manifest does not declare. `seeds/`
# is here because the inventory panel is read at load time by AssetKit.
for dir in palette tiles props crops characters fx ui seeds; do
	[ -d "$SRC/$dir" ] || continue
	mkdir -p "$DST/$dir"
	for f in "$SRC/$dir"/*.png; do
		base=$(basename "$f")
		if [[ " ${KEEP[*]} " == *" $base "* ]]; then
			echo "keep: $dir/$base (hand-edited, not overwritten)"
			continue
		fi
		cp "$f" "$DST/$dir/$base"
	done
done
[ -f "$SRC/manifest.json" ] && cp "$SRC/manifest.json" "$DST/manifest.json"
python3 -m json.tool "$DST/manifest.json" >/dev/null # the manifest is code: fail loud

# Prune: generated names that no longer come out of the generator are dead weight
# next to their replacement (an old sheet beside a new one is a bug waiting to
# be read by the wrong name), but a hand-edited file is never deleted. The
# sidecar `.import` goes with it, or the engine keeps a dead resource registered.
for dir in palette tiles props crops characters fx ui seeds; do
	[ -d "$DST/$dir" ] || continue
	for f in "$DST/$dir"/*.png; do
		[ -e "$f" ] || continue
		base=$(basename "$f")
		[[ -e "$SRC/$dir/$base" ]] && continue
		if [[ " ${KEEP[*]} " == *" $base "* ]]; then
			echo "keep: $dir/$base (hand-edited, not pruned)"
			continue
		fi
		rm -f "$f" "$f.import"
		echo "prune: $dir/$base (generator no longer makes it)"
	done
done
echo "synced $SRC -> $DST"
find "$DST" -type f -name '*.png' -o -type f -name 'manifest.json' | sed "s|$DST/||" | sort
