#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# Style bible + grid-exact placeholder assets for the cozy/eldritch farm ARPG
# Locked rules: 32px tile grid, 96px actor cell (3 tiles tall), 960x540 base.
#
# This script lives in the project (it is code: it is the only reproducible
# source of the art); its output deliberately does NOT. It writes to a scratch
# folder, and tools/sync_assets.sh copies the result into assets/. Never author
# generated art inside the tree.
#
# Palette discipline: every colour here comes from P, so a time of day is a
# palette index shift and not a re-colour. A tile that reads wrong is a
# wrong *ramp choice*, and that is what gets fixed here, not the code.
# ---------------------------------------------------------------------------
set -uo pipefail

SB=${1:-/tmp/opencode/eldritch-farm-style-bible}
T=32
CELL=96
BW=960
BH=540

rm -rf "$SB"
mkdir -p "$SB"/{palette,tiles,props,crops,characters,mood,fx}

# ---------- master palette: 32 colours, ramped so day/night is a shift, not a redraw ----------
P=(
  "ink|#0d0f12" "night_base|#1b1f27" "parchment|#e9e2cf"
  "grass_shadow|#222c21" "grass_dark|#33452f" "grass_mid|#4a6340" "grass_light|#6b8450" "grass_high|#8fa35c" "leaf_fresh|#7fbf7a"
  "timber_shadow|#241812" "timber_dark|#3c281c" "timber_mid|#5b3c26" "timber_light|#855a39" "worked_wood|#a8794c" "lit_plank|#c9a06b"
  "water_deep|#142430" "water_mid|#1f3d4d" "water_mid2|#2f6076" "water_shallow|#4d93a6" "water_sparkle|#93d0d6"
  "stone_shadow|#2a2e37" "stone_mid|#474d59" "stone_light|#6e7686" "chisel_hi|#a7b0bf"
  "lantern_amber|#ffb459" "hearth_orange|#f4793c" "harvest_gold|#e9c155" "rust_red|#c14e46"
  "bio_teal|#67dfc0" "witch_violet|#8365c4" "bone|#d7cdb4" "dusk_violet|#4a3550"
)

get() {
  local key="$1" entry
  for entry in "${P[@]}"; do
    if [[ "${entry%%|*}" == "$key" ]]; then
      printf '%s\n' "${entry##*|}"
      return 0
    fi
  done
  printf '#888888\n'
}

idx=0
for entry in "${P[@]}"; do
  name="${entry%%|*}"
  hex="${entry##*|}"
  sw=$(printf '%02d' "$idx")
  magick -size 40x40 "xc:$hex" -fill "#e9e2cf" -gravity South -pointsize 7 -annotate +0+2 "$name" "$SB/palette/swatch_$sw.png"
  printf '%s  # %s\n' "$hex" "$name" >> "$SB/palette/palette.hex.txt"
  printf 'COLOR %d %d %d "%s"\n' "0x${hex:1:2}" "0x${hex:3:2}" "0x${hex:5:2}" "$name" >> "$SB/palette/palette.gpl"
  printf '    "%s": "%s",\n' "$name" "$hex" >> "$SB/palette/palette.json.part"
  idx=$((idx + 1))
done

magick "$SB"/palette/swatch_*.png +append "$SB/palette/master_palette_1280x40.png"
{
  printf '{\n  "tile_size": %d,\n  "actor_cell": %d,\n  "base_viewport": [%d, %d],\n  "colors": {\n' "$T" "$CELL" "$BW" "$BH"
  sed '$ s/,$//' "$SB/palette/palette.json.part"
  printf '  }\n}\n'
} > "$SB/palette/palette.json"
rm -f "$SB"/palette/swatch_*.png "$SB"/palette/palette.json.part

# ---------- deterministic helpers (one IM call per tile, seeded by the file name) ----------
# The speckle RNG used to come from `$RANDOM`, which reshuffled ~14 px of every
# grass, soil and water tile on each run. Reproducibility is part of the
# contract here: `cmp` and `magick compare -metric AE` on captures are the
# regression tools, and they cannot say "the layout moved" from "the noise
# moved". A seed taken from the tile's own name keeps every tile different from
# its neighbours while making a second run of this generator byte-identical.
_rnd=0
_k=0
rnd_below() { # $1 = range; a hash of (seed, call index). The value comes back in
  # `$RND`, never on stdout: `x=$(rnd_below 32)` runs this in a subshell, so any
  # state it advances is discarded and every call returned the same number — which
  # collapsed the 40 speckle points of every tile onto one pixel. Take the value
  # from mid-word bits (`>> 8`) rather than `% range` of a raw counter: the low
  # bits of a linear counter repeat with period `range` and the speckle lands in
  # one diagonal line. Only ever called for small ranges (tile size, colour pick).
  local range="$1"
  _k=$((_k + 1))
  local v=$(( (_rnd + _k * 2654435761) & 4294967295 ))
  v=$(( (v ^ (v >> 15)) & 4294967295 ))
  v=$(( (v * 2246822519 + 3803493441) & 4294967295 ))
  RND=$(( (v >> 8) % range ))
}
seed_from() { # the tile name, so a rename is a deliberate re-draw
  local name="${1##*/}"
  name="${name%.png}"
  _rnd=$(printf '%s' "$name" | cksum | cut -d' ' -f1)
  _k=0 # the call counter restarts: the first point of a tile never depends on
  # how many tiles were drawn before it, so adding a new tile cannot re-draw its
  # neighbours.
}
speckle() {
  local f="$1" n="$2" c1="$3" c2="$4" c3="$5"
  local -a args=() k x y c
  seed_from "$f"
  for k in $(seq 1 "$n"); do
    rnd_below "$T"
    x=$RND
    rnd_below "$T"
    y=$RND
    rnd_below 4
    case $RND in
      0) c="$c1" ;;
      1) c="$c2" ;;
      2) c="$c3" ;;
      *) c="$c1" ;;
    esac
    args+=( -fill "$c" -draw "point $x,$y" )
  done
  # array keeps each -draw value as one argument; word-splitting broke the old string
  magick "$f" "${args[@]}" "$f"
}

newtile() {
  magick -size "${T}x${T}" "xc:$1" "$SB/tiles/$2.png"
}

leaf_marks() { # $1 = file, then one quoted record per mark: "x,y WxH colour".
  # Fallen leaves, litter, gravel at 32px are *discrete marks*, and a mark that
  # is 1 pixel is invisible at 1:1 while a 2x2 square or a 3x1 run reads as one
  # object. The first leaf-litter pass drew single points plus full-width lines,
  # which came back in the render as dark lines crossing every tile - a notepad,
  # not leaf litter - so the marks here are sized and placed as data, hard-coded
  # rather than RNG-drawn: the two phases differ by where the matter sits, and
  # that has to stay byte-stable for the capture diffs to mean anything.
  local f="$1" record x y w h colour
  local -a args=() parts
  shift
  for record in "$@"; do
    read -r -a parts <<< "$record"
    x="${parts[0]%,*}"
    y="${parts[0]#*,}"
    w="${parts[1]%x*}"
    h="${parts[1]#*x}"
    colour="${parts[2]}"
    args+=( -fill "$colour" -draw "rectangle $x,$y $((x + w - 1)),$((y + h - 1))" )
  done
  magick "$f" "${args[@]}" "$f"
}

oval() { # $1 cx $2 cy $3 rx $4 ry: a filled ellipse stepped into one-pixel
  # rows of rectangles. Print-only, so command substitution is safe here (unlike
  # rnd_below, which carries RNG state). Vector `ellipse` antialiases in this
  # build and the AA-off define does nothing, so a round form that has to stay
  # palette-exact can only be stepped.
  local cx="$1" cy="$2" rx="$3" ry="$4" dy t s hw out=""
  for ((dy = -ry; dy <= ry; dy++)); do
    t=$(( (ry - dy) * (ry + dy) )) # ry^2 - dy^2, both factors stay >= 0
    s=0
    while [ $(( (s + 1) * (s + 1) )) -le "$t" ]; do s=$((s + 1)); done
    hw=$(( rx * s / ry ))
    out+="rectangle $((cx - hw)),$((cy + dy)) $((cx + hw)),$((cy + dy)) "
  done
  printf '%s\n' "${out% }"
}

# ---------- ground: three grass variants so the tiling never reads as a repeat ----------
for v in 0 1 2; do
  case $v in
    0) base=$(get grass_mid); dens=40 ;;
    1) base=$(get grass_dark); dens=70 ;;
    2) base=$(get grass_mid); dens=110 ;;
  esac
  newtile "$base" "grass_$v"
  speckle "$SB/tiles/grass_$v.png" "$dens" "$(get grass_shadow)" "$(get grass_high)" "$(get leaf_fresh)"
  magick "$SB/tiles/grass_$v.png" -stroke "$(get grass_shadow)" -strokewidth 1 \
    -draw "line 0,31 31,31" -draw "line 31,0 31,31" -stroke none \
    "$SB/tiles/grass_$v.png"
done

# Tilled soil: stay inside the mid timber ramp. The first pass alternated
# timber_shadow/timber_dark, which is near-black on near-black: at tile size the
# beds read as stripes, not furrows. Furrows go 3px deep with a 1px ridge
# highlight, so the pattern is legible without a contrast cliff.
newtile "$(get timber_mid)" soil_tilled
magick "$SB/tiles/soil_tilled.png" -fill "$(get timber_dark)" \
  -draw "rectangle 0,4 31,6 rectangle 0,12 31,14 rectangle 0,20 31,22 rectangle 0,28 31,30" \
  -fill "$(get timber_light)" \
  -draw "rectangle 0,3 31,3 rectangle 0,11 31,11 rectangle 0,19 31,19 rectangle 0,27 31,27" \
  "$SB/tiles/soil_tilled.png"
speckle "$SB/tiles/soil_tilled.png" 16 "$(get timber_dark)" "$(get timber_light)" "$(get stone_shadow)"

# A second furrow phase. Tiling one soil tile across a 6x3 bed makes the furrows
# line up into six unbroken lines, which is what made the beds read as hard
# rectangles of striped carpet. The first attempt offset the furrows, and that
# showed up as steps at every tile seam - the bed read as stacked planks. Same
# furrow heights in both phases so a furrow is one straight line, and this phase
# breaks the line open in a few places instead: soil clumps where the shadow
# stops, which is what a harrowed row actually looks like.
newtile "$(get timber_mid)" soil_tilled_2
magick "$SB/tiles/soil_tilled_2.png" -fill "$(get timber_dark)" \
  -draw "rectangle 0,4 31,6 rectangle 0,12 31,14 rectangle 0,20 31,22 rectangle 0,28 31,30" \
  -fill "$(get timber_light)" \
  -draw "rectangle 0,3 31,3 rectangle 0,11 31,11 rectangle 0,19 31,19 rectangle 0,27 31,27" \
  -fill "$(get timber_mid)" \
  -draw "rectangle 6,3 11,6 rectangle 21,11 25,14 rectangle 2,19 6,22 rectangle 14,27 19,30" \
  -fill "$(get timber_dark)" \
  -draw "point 8,5 point 23,13 point 4,21 point 16,29" \
  "$SB/tiles/soil_tilled_2.png"
speckle "$SB/tiles/soil_tilled_2.png" 22 "$(get timber_shadow)" "$(get timber_light)" "$(get stone_mid)"
magick "$SB/tiles/soil_tilled_2.png" -fill "$(get stone_light)" \
  -draw "point 9,8 point 24,17 point 12,25" "$SB/tiles/soil_tilled_2.png"

# Cobbles nearly touch: the first pass drew four 15px stones with grass showing
# between them, so a lane read as polka dots instead of a walked surface. Grout
# is the tile's own dark stone, and the stones fill the tile edge to edge, so
# neighbours read as one continuous cobbled lane.
newtile "$(get stone_shadow)" path_stone
for y in 0 8 16 24; do
  for x in 0 8 16 24; do
    magick "$SB/tiles/path_stone.png" -fill "$(get stone_mid)" \
      -draw "roundrectangle $((x + 1)),$((y + 1)),$((x + 7)),$((y + 7)),2,2" \
      "$SB/tiles/path_stone.png"
  done
done
magick "$SB/tiles/path_stone.png" \
  -fill "$(get stone_light)" \
  -draw "rectangle 2,2 4,3 rectangle 10,2 12,3 rectangle 18,2 20,3 rectangle 26,2 28,3 rectangle 2,10 4,11 rectangle 18,10 20,11 rectangle 2,18 4,19 rectangle 10,18 12,19 rectangle 26,18 28,19 rectangle 10,26 12,27 rectangle 18,26 20,27" \
  -fill "$(get chisel_hi)" -draw "point 3,2 point 19,10 point 11,26" \
  "$SB/tiles/path_stone.png"

# Wood floor. The paddock's grass stops at the tree line, and a wood whose floor
# is the same grass as the field is a copse drawn on a lawn. Base is grass_dark:
# one step below the field's own grass_mid, so the wood reads as shaded ground
# rather than as a hole (grass_shadow is near-black at tile size, which is the
# failure the beds' first pass hit: dark on dark reads as a stripe, not as shade).
# Twigs are horizontal, 1px, at the same heights in both phases for the same
# reason the furrows are: a twig whose y differs per tile steps at every seam
# and the floor reads as scattered planks. The second phase breaks the twigs open
# and adds a bare patch instead of moving them. The dark ground cover at the
# bottom of each tile is a broken span, not a full-width line: a line that runs
# edge to edge rules every row of the wood into a notepad, which is the failure
# the pond's waves had. The two phases put their spans on different rows and
# different columns so they never stack into one continuous line.
newtile "$(get grass_dark)" leaf_litter
magick "$SB/tiles/leaf_litter.png" -fill "$(get timber_shadow)" \
  -draw "rectangle 4,6 11,7 rectangle 20,14 27,15 rectangle 6,22 13,23 rectangle 22,27 29,28" \
  "$SB/tiles/leaf_litter.png"
leaf_marks "$SB/tiles/leaf_litter.png" \
  "4,4 2x2 $(get timber_mid)" "12,6 3x1 $(get timber_light)" "22,3 2x2 $(get timber_mid)" \
  "8,10 2x3 $(get timber_light)" "18,12 2x2 $(get rust_red)" "26,9 1x2 $(get timber_light)" \
  "2,14 3x1 $(get timber_mid)" "14,16 2x2 $(get leaf_fresh)" "24,18 2x2 $(get timber_light)" \
  "6,20 2x2 $(get timber_mid)" "19,22 3x1 $(get timber_mid)" "29,21 2x2 $(get rust_red)" \
  "10,26 2x2 $(get timber_light)" "21,28 2x3 $(get timber_mid)" "3,28 1x2 $(get leaf_fresh)" \
  "16,30 2x2 $(get timber_light)" "27,30 2x2 $(get timber_mid)"
magick "$SB/tiles/leaf_litter.png" \
  -fill "$(get timber_shadow)" -draw "rectangle 9,11 9,14 rectangle 17,24 17,27" \
  -fill "$(get harvest_gold)" -draw "point 13,7 point 25,19 point 8,25" \
  -fill "$(get bone)" -draw "point 28,13 point 5,18" \
  "$SB/tiles/leaf_litter.png"
speckle "$SB/tiles/leaf_litter.png" 20 "$(get grass_shadow)" "$(get timber_dark)" "$(get grass_high)"

newtile "$(get grass_dark)" leaf_litter_2
magick "$SB/tiles/leaf_litter_2.png" -fill "$(get timber_shadow)" \
  -draw "rectangle 15,5 23,6 rectangle 2,13 10,14 rectangle 21,20 28,21 rectangle 7,26 15,27" \
  "$SB/tiles/leaf_litter_2.png"
leaf_marks "$SB/tiles/leaf_litter_2.png" \
  "18,4 2x2 $(get timber_light)" "6,7 3x1 $(get timber_mid)" "27,6 2x2 $(get timber_light)" \
  "11,9 2x3 $(get timber_mid)" "22,10 2x2 $(get rust_red)" "2,10 1x2 $(get leaf_fresh)" \
  "14,13 2x2 $(get timber_light)" "25,14 2x2 $(get timber_mid)" "7,17 3x1 $(get timber_mid)" \
  "19,16 2x2 $(get leaf_fresh)" "29,18 2x2 $(get timber_light)" "12,19 2x2 $(get timber_mid)" \
  "24,23 3x1 $(get timber_light)" "4,22 2x2 $(get timber_light)" "17,25 2x3 $(get timber_mid)" \
  "9,29 2x2 $(get rust_red)" "28,28 2x2 $(get timber_mid)"
magick "$SB/tiles/leaf_litter_2.png" \
  -fill "$(get timber_shadow)" -draw "rectangle 24,11 24,14 rectangle 13,21 13,24" \
  -fill "$(get harvest_gold)" -draw "point 20,11 point 3,15 point 26,24" \
  -fill "$(get bone)" -draw "point 8,12 point 18,29" \
  "$SB/tiles/leaf_litter_2.png"
speckle "$SB/tiles/leaf_litter_2.png" 24 "$(get grass_shadow)" "$(get grass_high)" "$(get timber_dark)"

# Deep water: no filled band. The first pass laid water_mid2 across the lower
# third of a water_deep base, which tiled as a hard dark step. A mid base with
# stroked wave lines keeps the whole tile inside the water ramp and still reads
# as moving water.
newtile "$(get water_mid)" water_deep
magick "$SB/tiles/water_deep.png" \
  -stroke "$(get water_mid2)" -strokewidth 2 \
  -draw "polyline 0,7 8,6 16,7 24,6 31,7" -draw "polyline 0,20 8,21 16,20 24,21 31,20" \
  -stroke "$(get water_shallow)" -strokewidth 1 \
  -draw "polyline 3,13 11,12 19,13 27,12" -stroke none \
  "$SB/tiles/water_deep.png"
speckle "$SB/tiles/water_deep.png" 10 "$(get water_sparkle)" "$(get water_mid2)" "$(get water_shallow)"

# Second water phase. Every pond row stamps the same tile, so two wave lines at
# fixed y offsets stack up into ruled horizontal bands - the pond read as a
# lined notepad. Same idea as soil_tilled_2: a second phase with short dashes
# at other heights breaks the column alignment and the row-to-row echo.
newtile "$(get water_mid)" water_deep_2
magick "$SB/tiles/water_deep_2.png" \
  -stroke "$(get water_mid2)" -strokewidth 2 \
  -draw "polyline 2,4 8,3 13,4" -draw "polyline 19,17 25,18 31,17" \
  -stroke "$(get water_shallow)" -strokewidth 1 \
  -draw "polyline 0,11 5,12 10,11" -draw "polyline 15,26 20,25 26,26" \
  -draw "polyline 22,7 27,8 31,7" -stroke none \
  -fill "$(get water_mid2)" -draw "point 12,22 point 28,3" \
  "$SB/tiles/water_deep_2.png"
speckle "$SB/tiles/water_deep_2.png" 6 "$(get water_sparkle)" "$(get water_mid2)" "$(get water_shallow)"

# Shore set: the grass half is left transparent so the ground layer under the
# ring shows through instead of being repainted flat. One base + three
# rotations cover the edges, one corner covers the diagonals. This is not the
# 47-tile blob autotile set the manifest asks for; it is the eight names that
# set will be authored from, and enough to make a rectangular pond close.
magick -size "${T}x${T}" xc:none \
  -fill "$(get water_deep)" -draw "rectangle 0,14 31,31" \
  -fill "$(get water_mid)" -draw "rectangle 0,18 31,31" \
  -stroke "$(get water_shallow)" -strokewidth 1 -draw "polyline 0,14 6,13 12,15 18,13 24,15 31,14" -stroke none \
  -fill "$(get water_sparkle)" -draw "point 3,17 point 9,19 point 17,16 point 25,18 point 30,17" \
  -fill "$(get stone_light)" -draw "point 2,12 point 12,12 point 22,13" \
  "$SB/tiles/shore_water_s.png"
# Bank fringe. With only a bright waterline and a transparent land half the pond
# reads as a hole cut in the field. Ticks are drawn *across* the waterline so
# the 90-degree rotations keep them across the bank on the side shores too; an
# upright tuft would end up lying on its side.
magick "$SB/tiles/shore_water_s.png" \
  -stroke "$(get grass_shadow)" -strokewidth 1 \
  -draw "line 0,13 31,13" -draw "line 4,11 4,16" -draw "line 11,12 11,16" \
  -draw "line 18,10 18,16" -draw "line 26,12 26,16" \
  -stroke "$(get leaf_fresh)" -strokewidth 1 \
  -draw "point 4,10" -draw "point 18,9" -draw "point 26,11" \
  -stroke none \
  "$SB/tiles/shore_water_s.png"
for rot in 90 180 270; do
  case $rot in
    90) name=shore_water_w ;;
    180) name=shore_water_n ;;
    270) name=shore_water_e ;;
  esac
  magick "$SB/tiles/shore_water_s.png" -background none -rotate "$rot" "$SB/tiles/${name}.png"
done
magick -size "${T}x${T}" xc:none \
  -fill "$(get water_deep)" -draw "rectangle 12,12 31,31" \
  -fill "$(get water_mid)" -draw "rectangle 16,16 31,31" \
  -stroke "$(get water_shallow)" -strokewidth 1 \
  -draw "polyline 12,12 18,13 24,12 31,13" -draw "polyline 12,12 13,18 12,24 13,31" -stroke none \
  -fill "$(get water_sparkle)" -draw "point 18,19 point 24,21 point 20,27" \
  "$SB/tiles/shore_water_se.png"
# The corner's bank: same ticks, across both land-facing edges of the water block.
magick "$SB/tiles/shore_water_se.png" \
  -stroke "$(get grass_shadow)" -strokewidth 1 \
  -draw "line 12,11 31,11" -draw "line 11,12 11,31" \
  -draw "line 18,9 18,14" -draw "line 26,10 26,15" \
  -draw "line 9,18 14,18" -draw "line 10,26 15,26" \
  -stroke "$(get leaf_fresh)" -strokewidth 1 \
  -draw "point 18,8" -draw "point 26,9" -draw "point 8,18" -draw "point 9,26" \
  -stroke none \
  "$SB/tiles/shore_water_se.png"
magick "$SB/tiles/shore_water_se.png" -flop "$SB/tiles/shore_water_sw.png"
magick "$SB/tiles/shore_water_se.png" -flip "$SB/tiles/shore_water_ne.png"
magick "$SB/tiles/shore_water_se.png" -flop -flip "$SB/tiles/shore_water_nw.png"

# Fence: the first pass drew two 6px posts and one rail per tile, so a fenced
# paddock read as a scatter of posts. Rails must run the full tile width - the
# outline is only a fence if the rail is continuous across neighbours. The post
# sits mid-tile, so a row of them spaces evenly.
# Second pass: with a 7px mid-post in EVERY tile the run read as a line of gates
# rather than one fence. A rail-only tile with one slim stake is what reads as a
# continuous run; the heavy upright belongs only to turns and gate jambs (fence_post
# is stamped there by GameWorld._author_fences).
newtile "$(get grass_mid)" fence_segment
magick "$SB/tiles/fence_segment.png" \
  -fill "$(get worked_wood)" -draw "rectangle 0,14 31,16 rectangle 0,22 31,24" \
  -fill "$(get timber_shadow)" -draw "rectangle 0,17 31,17 rectangle 0,25 31,25" \
  -fill "$(get timber_light)" -draw "rectangle 0,14 31,14 rectangle 0,22 31,22" \
  -fill "$(get timber_dark)" -draw "rectangle 15,11 17,31" \
  -fill "$(get timber_mid)" -draw "rectangle 15,12 16,31" \
  -fill "$(get timber_light)" -draw "rectangle 15,11 16,11" \
  "$SB/tiles/fence_segment.png"

# Corner and gate posts: a closed outline needs heavier uprights at the turns,
# or the four corners are the weak point of the whole paddock. The face stays
# inside the same timber ramp as the rails (only a shade heavier), because a
# post in the lightest wood colour reads as a gate that has been left open.
# The post also carries the rails, because it is stamped *in place of* a
# segment at turns and gate jambs: a rail-less post left a gap in the run at
# every corner, which read as four fences that had come apart.
magick -size "${T}x${T}" xc:none \
  -fill "$(get worked_wood)" -draw "rectangle 0,14 31,16 rectangle 0,22 31,24" \
  -fill "$(get timber_shadow)" -draw "rectangle 0,17 31,17 rectangle 0,25 31,25" \
  -fill "$(get timber_light)" -draw "rectangle 0,14 31,14 rectangle 0,22 31,22" \
  -fill "$(get timber_shadow)" -draw "rectangle 10,4 22,31" \
  -fill "$(get timber_dark)" -draw "rectangle 11,4 21,31" \
  -fill "$(get timber_mid)" -draw "rectangle 12,5 19,31" \
  -fill "$(get timber_light)" -draw "rectangle 11,3 21,4" \
  -fill "$(get timber_light)" -draw "rectangle 12,6 12,31" \
  -fill "$(get timber_shadow)" -draw "rectangle 13,20 18,20" \
  "$SB/tiles/fence_post.png"

# Vertical run: the paddock's left and right sides run away from the camera, so
# their rails must run top-to-bottom. Reusing the horizontal tile there is what
# made those two sides read as a fence that has fallen sideways.
magick -size "${T}x${T}" xc:none \
  -fill "$(get worked_wood)" -draw "rectangle 11,0 13,31 rectangle 17,0 19,31" \
  -fill "$(get timber_shadow)" -draw "rectangle 14,0 14,31 rectangle 20,0 20,31" \
  -fill "$(get timber_light)" -draw "rectangle 11,0 11,31 rectangle 17,0 17,31" \
  "$SB/tiles/fence_segment_v.png"

# A side run with only two corner posts reads as two wires strung across the
# paddock, so the vertical counterpart of the heavy upright is its own tile:
# same rails as fence_segment_v, same upright as fence_post, turned to the
# column. GameWorld stamps it at an even spacing, like a real fence line.
magick -size "${T}x${T}" xc:none \
  -fill "$(get worked_wood)" -draw "rectangle 11,0 13,31 rectangle 17,0 19,31" \
  -fill "$(get timber_shadow)" -draw "rectangle 14,0 14,31 rectangle 20,0 20,31" \
  -fill "$(get timber_light)" -draw "rectangle 11,0 11,31 rectangle 17,0 17,31" \
  -fill "$(get timber_shadow)" -draw "rectangle 10,4 22,31" \
  -fill "$(get timber_dark)" -draw "rectangle 11,4 21,31" \
  -fill "$(get timber_mid)" -draw "rectangle 12,5 19,31" \
  -fill "$(get timber_light)" -draw "rectangle 11,3 21,4" \
  -fill "$(get timber_light)" -draw "rectangle 12,6 12,31" \
  "$SB/tiles/fence_post_v.png"

# The same boundary seen from the far side. A map is one fixed screen now, so
# neither area ever draws the other's face: the wood has to be able to draw
# this wall on its own, and a boundary that is only declared in one place
# cannot be seen from both. These are NOT copies of the tiles above — the
# outside face carries a heavier timber (wider uprights, their shadow side
# turned out) because that is what a fence reads as when you meet it coming
# out of the trees: the paddock's own fence is a line you walk along, the
# wood's is an edge you stop at. Both stay transparent so each side's ground
# shows through below the rails, and both carry their own rails, for the same
# reason the inside pair do: a gap in the run is not a fence.
magick -size "${T}x${T}" xc:none \
  -fill "$(get worked_wood)" -draw "rectangle 9,0 13,31 rectangle 18,0 22,31" \
  -fill "$(get timber_shadow)" -draw "rectangle 14,0 15,31 rectangle 23,0 23,31" \
  -fill "$(get timber_light)" -draw "rectangle 9,0 9,31 rectangle 18,0 18,31" \
  -fill "$(get timber_dark)" -draw "rectangle 15,0 15,31" \
  "$SB/tiles/fence_outside_v.png"

# The far side's upright, for the same reason the near side has one: a
# boundary with only two corner posts reads as wire, and the gate's jambs are
# seen from the wood as often as from the paddock.
magick -size "${T}x${T}" xc:none \
  -fill "$(get worked_wood)" -draw "rectangle 9,0 13,31 rectangle 18,0 22,31" \
  -fill "$(get timber_shadow)" -draw "rectangle 14,0 15,31 rectangle 23,0 23,31" \
  -fill "$(get timber_light)" -draw "rectangle 9,0 9,31 rectangle 18,0 18,31" \
  -fill "$(get timber_dark)" -draw "rectangle 15,0 15,31" \
  -fill "$(get timber_shadow)" -draw "rectangle 8,4 24,31" \
  -fill "$(get timber_dark)" -draw "rectangle 9,4 23,31" \
  -fill "$(get timber_mid)" -draw "rectangle 10,5 21,31" \
  -fill "$(get timber_light)" -draw "rectangle 9,3 23,4" \
  -fill "$(get timber_light)" -draw "rectangle 10,6 10,31" \
  "$SB/tiles/fence_outside_post_v.png"

# A hedge is a length of leafy wall, and GameWorld stamps it in lines, so the
# mass has to fill the cell edge to edge with a top that reads as boughs. The
# first pass stepped eight 7px columns across the tile, and in a run that came
# back as a row of uprights with leaves on them: an object standing in the
# ground rather than a piece of boundary. Three domes across the top - the same
# `oval` steps the trees use - body below them, shadow at the foot, grass fringe
# where it meets the ground.
# The canvas is transparent, unlike the fence tiles: a fence draws its rails
# over grass and wants the ground behind them to be grass, but a hedge on the
# wood's boundary has the wood's own floor behind it. An opaque grass canvas
# painted a flat rectangle in the gaps above the bough line, which reads as a
# wall of nothing. The litter layer shows through instead.
magick -size "${T}x${T}" xc:none "$SB/tiles/hedge.png"
magick "$SB/tiles/hedge.png" \
  -fill "$(get night_base)" -draw "$(oval 6 13 5 5) $(oval 16 11 7 7) $(oval 26 13 5 5) rectangle 0,13 31,31" \
  -fill "$(get grass_dark)" -draw "$(oval 6 13 4 4) $(oval 16 11 6 6) $(oval 26 13 4 4) rectangle 1,14 30,31" \
  -fill "$(get grass_mid)" -draw "rectangle 2,15 9,17 rectangle 12,15 21,16 rectangle 24,16 29,18 rectangle 1,20 9,22 rectangle 13,20 24,22 rectangle 3,25 11,26 rectangle 16,24 28,25" \
  -fill "$(get grass_high)" -draw "rectangle 5,10 7,10 rectangle 13,10 18,10 rectangle 24,10 26,10 rectangle 2,15 6,15 rectangle 14,15 17,15 rectangle 25,16 28,16" \
  -fill "$(get leaf_fresh)" -draw "rectangle 9,18 10,19 rectangle 21,22 22,23 rectangle 4,23 5,24 rectangle 27,19 28,20" \
  -fill "$(get grass_shadow)" -draw "rectangle 0,28 31,29 rectangle 6,27 9,27 rectangle 19,27 23,27" \
  -fill "$(get night_base)" -draw "rectangle 0,30 31,31" \
  -fill "$(get grass_light)" -draw "rectangle 0,30 2,31 rectangle 9,30 11,31 rectangle 21,30 23,31" \
  "$SB/tiles/hedge.png"

newtile "$(get grass_mid)" stone_small
magick "$SB/tiles/stone_small.png" -fill "$(get stone_mid)" -draw "roundrectangle 8,14 24,31,3,3" \
  -fill "$(get stone_light)" -draw "roundrectangle 10,15 18,22,2,2" "$SB/tiles/stone_small.png"

# eldritch scale cue: taller than the grid, but its feet still sit on the tile
magick -size "${T}x$((T * 2))" xc:none \
  -fill "$(get stone_shadow)" -draw "roundrectangle 2,6 30,63,4,4" \
  -fill "$(get stone_mid)" -draw "roundrectangle 4,4 27,61,4,4" \
  -fill "$(get stone_light)" -draw "roundrectangle 7,8 16,26,3,3" \
  -stroke "$(get stone_shadow)" -strokewidth 1 -draw "line 12,30 18,44" -stroke none \
  -fill "$(get bio_teal)" -draw "point 9,50 point 22,56 point 14,60" \
  "$SB/tiles/monolith_32x64.png"

# ---------- the wood: its own floor and its trees ----------
# A wood is the largest single mass in the frame, so it is the one place where an
# antialiased edge would put a colour on screen that nothing else in the game
# draws. The check at the bottom of this file therefore asserts every pixel of
# these four tiles is a palette colour, and the canopy is stepped from one-pixel
# rows with oval() (vector `ellipse` antialiases in this build and the AA-off
# define does nothing). Trees are 32x64 on the 32 grid, like monolith_32x64:
# GameWorld._stamp writes them from the row above so the trunk's foot stays
# on the ground line.
# Two kinds, because a stand of one shape reads as a plantation: the dark one is
# the mass, the bare one carries the eldritch half (forked limbs, a broken
# crown, nothing that could read as orchard). The trunk is the same wood ramp
# the fence is built from, so a tree is made of the material the paddock is
# fenced with; the canopy is three tones of the grass ramp with night_base as
# its outer edge, because grass_shadow alone against the wood floor is dark on
# dark - the failure the beds' first pass hit.
magick -size "${T}x$((T * 2))" xc:none \
  -fill "$(get night_base)" -draw "$(oval 8 14 8 9) $(oval 22 12 9 10) $(oval 15 26 11 11) $(oval 26 26 6 6) $(oval 4 24 5 6)" \
  -fill "$(get grass_shadow)" -draw "$(oval 8 14 7 8) $(oval 22 12 8 9) $(oval 15 26 10 10) $(oval 26 26 5 5) $(oval 4 24 4 5)" \
  -fill "$(get grass_dark)" -draw "$(oval 7 12 4 5) $(oval 21 10 5 6) $(oval 13 24 6 6) $(oval 24 24 4 4)" \
  -fill "$(get grass_mid)" -draw "$(oval 10 18 3 3) $(oval 19 21 3 3) $(oval 26 15 2 2)" \
  -fill "$(get grass_high)" -draw "rectangle 5,5 8,5 rectangle 18,2 21,2 rectangle 2,10 4,10 rectangle 12,15 14,15" \
  -fill "$(get timber_shadow)" -draw "rectangle 10,26 19,26 rectangle 13,17 13,26 rectangle 17,20 17,28 rectangle 7,22 13,22 rectangle 19,24 25,24" \
  -fill "$(get timber_dark)" -draw "rectangle 13,30 18,63" \
  -fill "$(get timber_shadow)" -draw "rectangle 12,32 12,63 rectangle 19,34 19,63" \
  -fill "$(get worked_wood)" -draw "rectangle 14,36 14,61" \
  -fill "$(get timber_shadow)" -draw "rectangle 10,58 12,60 rectangle 19,58 21,60" \
  -fill "$(get timber_dark)" -draw "rectangle 9,61 12,63 rectangle 19,60 22,63" \
  -fill "$(get leaf_fresh)" -draw "rectangle 16,46 17,47 rectangle 13,52 14,53" \
  -fill "$(get bio_teal)" -draw "point 15,50 point 17,55 point 14,58" \
  "$SB/tiles/tree_dark_32x64.png"

# The bare tree is the eldritch half: a crown that failed. Every limb forks, and
# the fork points are drawn as knots so the branching has a joint rather than
# being two rectangles that touch; the trunk ends in a broken stub with an eyeless
# socket in it, and the only mass it has left is two dead tufts at a limb tip.
magick -size "${T}x$((T * 2))" xc:none \
  -fill "$(get timber_mid)" -draw "rectangle 13,14 18,63" \
  -fill "$(get timber_shadow)" -draw "rectangle 12,16 12,63 rectangle 19,18 19,63" \
  -fill "$(get timber_dark)" -draw "rectangle 12,16 12,17 rectangle 19,18 19,19" \
  -fill "$(get timber_light)" -draw "rectangle 14,20 14,61" \
  -fill "$(get timber_dark)" -draw "rectangle 11,26 14,29 rectangle 18,24 21,27 rectangle 14,10 17,13" \
  -fill "$(get timber_dark)" -draw "rectangle 11,27 13,29 rectangle 8,23 10,25 rectangle 5,19 7,21 rectangle 5,14 6,20" \
  -fill "$(get timber_dark)" -draw "rectangle 18,24 20,26 rectangle 21,20 23,22 rectangle 24,16 26,18 rectangle 25,12 26,19" \
  -fill "$(get timber_dark)" -draw "rectangle 18,18 20,20 rectangle 21,14 23,16 rectangle 21,10 22,16" \
  -fill "$(get timber_dark)" -draw "rectangle 11,16 13,18 rectangle 9,12 11,14 rectangle 9,8 10,15" \
  -fill "$(get timber_dark)" -draw "rectangle 3,17 4,17 rectangle 27,25 28,25 rectangle 24,8 25,8 rectangle 4,30 8,30" \
  -fill "$(get night_base)" -draw "$(oval 5 15 3 3) $(oval 21 9 3 3)" \
  -fill "$(get ink)" -draw "rectangle 15,20 16,21" \
  -fill "$(get bone)" -draw "point 16,36 point 15,44" \
  -fill "$(get timber_dark)" -draw "rectangle 10,58 12,60 rectangle 19,58 21,60" \
  -fill "$(get timber_dark)" -draw "rectangle 9,61 12,63 rectangle 19,60 22,63" \
  -fill "$(get bio_teal)" -draw "point 15,48 point 17,53 point 14,57" \
  "$SB/tiles/tree_bare_32x64.png"

# ---------- building kit: ~40 snap-to-grid parts is what makes it feel player-made ----------
kit() { magick -size "${T}x${T}" xc:none "$SB/props/$1.png"; }

kit wall_straight
# Plank wall with seams at x=0,8,16,24 so a run of these reads as ONE wall.
# The first pass had no full-height seam at the tile edge, so the cottage read
# as separated blocks with a gap between them.
magick "$SB/props/wall_straight.png" -fill "$(get timber_mid)" -draw "rectangle 0,0 31,31" \
  -fill "$(get timber_dark)" -draw "rectangle 0,0 0,31 rectangle 8,0 8,31 rectangle 16,0 16,31 rectangle 24,0 24,31" \
  -fill "$(get worked_wood)" -draw "rectangle 1,0 7,0 rectangle 9,0 15,0 rectangle 17,0 23,0 rectangle 25,0 31,0" \
  -fill "$(get timber_shadow)" -draw "rectangle 0,30 31,31" "$SB/props/wall_straight.png"

# Quoined corner: same planks, plus a heavy upright at the turn. Authored once
# and mirrored, so both ends of a wall use the same part.
magick "$SB/props/wall_straight.png" -fill "$(get timber_mid)" -draw "rectangle 0,0 31,31" \
  -fill "$(get timber_dark)" -draw "rectangle 8,0 8,31 rectangle 16,0 16,31 rectangle 24,0 24,31" \
  -fill "$(get worked_wood)" -draw "rectangle 0,0 7,31" \
  -fill "$(get timber_shadow)" -draw "rectangle 7,0 7,31 rectangle 0,30 31,30" \
  -fill "$(get timber_light)" -draw "rectangle 0,0 0,31" \
  "$SB/props/wall_corner_left.png"
magick "$SB/props/wall_corner_left.png" -flop "$SB/props/wall_corner_right.png"

# Roof, and this is why the house used to read as a roof floating over walls:
# roof_ridge left its top ten rows transparent and roof_eave was a triangle, so
# every roof row had holes in it. A roof tile must fill its cell top to bottom;
# courses and an eave board are what make the mass read as a roof instead of a
# red rectangle.
#
# Second pass: the courses were drawn with a hearth_orange highlight line under
# every shadow line, which turned the whole roof into bright stripes. Courses
# are one shadow line only, and the one bright line in the roof is the ridge
# cap - a single edge, so it reads as light on the top of the roof.
# The half-tone line is a palette colour (timber_dark), not `-opacity`: this
# ImageMagick rejects `-opacity` in that position, and because the script runs
# without `set -e` the failed draw left a fully transparent tile - the roof's
# top row was missing rather than wrong. The manifest check below now also fails
# on blank art, so that class of silent failure cannot come back.
kit roof_ridge
magick "$SB/props/roof_ridge.png" -fill "$(get rust_red)" -draw "rectangle 0,0 31,31" \
  -fill "$(get harvest_gold)" -draw "rectangle 0,0 31,0" \
  -fill "$(get timber_shadow)" -draw "rectangle 0,7 31,7 rectangle 0,15 31,15 rectangle 0,23 31,23" \
  -fill "$(get timber_dark)" -draw "rectangle 0,8 31,8 rectangle 0,16 31,16 rectangle 0,24 31,24" \
  "$SB/props/roof_ridge.png"

kit roof_eave
magick "$SB/props/roof_eave.png" -fill "$(get rust_red)" -draw "rectangle 0,0 31,26" \
  -fill "$(get timber_shadow)" -draw "rectangle 0,7 31,7 rectangle 0,15 31,15 rectangle 0,23 31,23" \
  -fill "$(get timber_light)" -draw "rectangle 0,27 31,27" \
  -fill "$(get timber_dark)" -draw "rectangle 0,28 31,31" \
  -fill "$(get timber_light)" -draw "rectangle 2,28 5,28 rectangle 10,28 13,28 rectangle 18,28 21,28 rectangle 26,28 29,28" \
  "$SB/props/roof_eave.png"

# Gable ends are 64px tall, not 32: a roof that spans two rows has a slope that
# spans two rows. Drawn as one part and mirrored, and GameWorld stamps it from
# the eave row so its base stays on the eave line like the door and chimney.
magick -size "${T}x$((T * 2))" xc:none \
  -fill "$(get rust_red)" -draw "polygon 10,0 31,0 31,63 0,63 0,52 10,41" \
  -fill "$(get harvest_gold)" -draw "rectangle 10,0 31,0" \
  -fill "$(get timber_shadow)" -draw "rectangle 10,7 31,7 rectangle 6,15 31,15 rectangle 3,23 31,23 rectangle 0,31 31,31 rectangle 0,39 31,39 rectangle 0,47 31,47 rectangle 0,55 31,55" \
  -fill "$(get timber_shadow)" -draw "polygon 10,0 12,0 0,52 0,63 0,50" \
  -fill "$(get timber_light)" -draw "rectangle 0,60 31,60" \
  -fill "$(get timber_dark)" -draw "rectangle 0,61 31,63" \
  "$SB/props/roof_gable_left_32x64.png"
magick "$SB/props/roof_gable_left_32x64.png" -flop "$SB/props/roof_gable_right_32x64.png"

kit sign_post
magick "$SB/props/sign_post.png" -fill "$(get timber_dark)" -draw "rectangle 14,18 18,31" \
  -fill "$(get worked_wood)" -draw "roundrectangle 4,6 28,20,3,3" \
  -fill "$(get parchment)" -draw "rectangle 7,9 25,11 rectangle 7,14 21,15" "$SB/props/sign_post.png"

# Lantern post: the light anchors ride this prop, not a sign. 64px tall on a
# 32px grid, so GameWorld._stamp() keeps its base on the cell it stands on. The
# glass is one flat colour; the PointLight2D's own colour is what makes it cast,
# which keeps night light inside the palette.
magick -size "${T}x$((T * 2))" xc:none \
  -fill "$(get timber_dark)" -draw "rectangle 13,18 18,63" \
  -fill "$(get timber_light)" -draw "rectangle 13,18 13,63" \
  -fill "$(get timber_shadow)" -draw "rectangle 18,18 18,63 rectangle 11,60 20,63" \
  -fill "$(get stone_mid)" -draw "rectangle 9,6 22,21" \
  -fill "$(get lantern_amber)" -draw "rectangle 11,8 20,19" \
  -fill "$(get hearth_orange)" -draw "rectangle 15,10 16,17" \
  -fill "$(get timber_shadow)" -draw "polygon 7,6 24,6 15,0" \
  -fill "$(get bio_teal)" -draw "point 12,58 point 19,61 point 14,55" \
  "$SB/props/lantern_post_32x64.png"

# Door: a plank door in the same wood as the walls, with a frame, two strap
# hinges and a stone threshold. The first pass filled it rust_red, so the only
# thing readable on the front of the house was a red bar. The one warm pixel
# row along the hinge side is a crack of hearth light; the actual cast light
# comes from a PointLight2D, not from this.
magick -size "${T}x$((T * 2))" xc:none \
  -fill "$(get timber_shadow)" -draw "rectangle 3,0 28,63" \
  -fill "$(get timber_dark)" -draw "rectangle 5,1 26,61" \
  -fill "$(get timber_mid)" -draw "rectangle 6,2 25,60" \
  -fill "$(get timber_shadow)" -draw "rectangle 10,2 10,60 rectangle 15,2 15,60 rectangle 20,2 20,60" \
  -fill "$(get worked_wood)" -draw "rectangle 6,3 9,3 rectangle 11,3 14,3 rectangle 16,3 19,3 rectangle 21,3 25,3" \
  -fill "$(get stone_mid)" -draw "rectangle 4,61 27,63" \
  -fill "$(get stone_light)" -draw "rectangle 5,61 20,61" \
  -fill "$(get timber_light)" -draw "rectangle 3,0 28,0" \
  -fill "$(get stone_shadow)" -draw "rectangle 1,62 30,63" \
  -fill "$(get lantern_amber)" -draw "rectangle 24,8 25,9 rectangle 24,30 25,31 rectangle 24,52 25,53" \
  "$SB/props/door_32x64.png"

# Chimney: stone stack with a cap and soot at the mouth. The first pass drew it
# as a wood box with an amber firebox, which read as a lit window sitting on
# top of the roof. Smoke is a few pale pixels in stone colours, not a new hue.
magick -size "${T}x$((T * 2))" xc:none \
  -fill "$(get stone_shadow)" -draw "rectangle 7,3 25,63" \
  -fill "$(get stone_mid)" -draw "rectangle 8,4 24,61" \
  -fill "$(get stone_light)" -draw "rectangle 4,0 28,4" \
  -fill "$(get chisel_hi)" -draw "rectangle 4,0 28,0" \
  -fill "$(get stone_shadow)" -draw "rectangle 8,12 24,12 rectangle 8,22 24,22 rectangle 8,32 24,32 rectangle 8,42 24,42 rectangle 8,52 24,52" \
  -fill "$(get timber_shadow)" -draw "rectangle 11,5 21,9" \
  -fill "$(get stone_mid)" -draw "rectangle 12,6 20,8" \
  -fill "$(get stone_light)" -draw "point 26,10 point 28,16 point 25,22 point 29,28" \
  "$SB/props/chimney_32x64.png"

# Work patio: 8px boards running along the row, a 32px tile stamped as a run.
# It is a **ground** tile, not a prop - everything the feet stand on lives on
# the ground layer, which is what lets the hearth and a worker stand on top of
# it instead of fighting the Y-sorted kit for draw order.
#
# Two versions of this failed on the ground layer and were measured, not guessed.
# A 64px-tall deck had no legal footprint: the wall foot is row 16 and the beds
# and the beds start at row 18, so the only ground row visible beside a wall is
# one row tall. A 64px-wide tile then painted exactly one cell: a TileMapLayer
# draws its neighbours over it, so the right half vanished and the left half sat
# under the hearth standing on it - the probe still read `floor_64x32` in the
# cell while the capture showed grass. A deck is therefore a *run of tiles*,
# which is also how grass, soil and cobbles work.
#
# Only the board seams are horizontal lines, at a multiple of 8 so they continue
# across a tile edge; fixed vertical lines were the first attempt and read as
# 64px matting. The dark line at the bottom row is the deck's edge against the
# grass. Butt joints are one short break per board at a name-seeded x, which
# breaks up the repeat while every board stays one straight line.
seed_from "floor_32x32"
# an array, not a string: word-splitting a built-up draw string broke the
# multi-argument -draw calls before (see the generator traps in AGENTS.md)
floor_joints=()
for board in 0 1 2 3; do
  top=$((board * 8))
  rnd_below 20
  floor_joints+=( -draw "rectangle $((3 + RND)),$top $((3 + RND)),$((top + 6))" )
done
magick -size "${T}x${T}" xc:none \
  -fill "$(get timber_mid)" -draw "rectangle 0,0 31,31" \
  -fill "$(get timber_shadow)" -draw "rectangle 0,7 31,7 rectangle 0,15 31,15 rectangle 0,23 31,23 rectangle 0,31 31,31" \
  -fill "$(get timber_light)" -draw "rectangle 0,6 31,6 rectangle 0,14 31,14 rectangle 0,22 31,22" \
  -fill "$(get timber_dark)" "${floor_joints[@]}" \
  "$SB/tiles/floor_32x32.png"
speckle "$SB/tiles/floor_32x32.png" 9 "$(get timber_shadow)" "$(get timber_dark)" "$(get timber_light)"

# Hearth: a wall hearth, not a fireplace. The masonry is only what holds the fire
# - back plate, two jambs, a grate - and the flat stone pad in front of it, so the
# fire is the largest mass in the tile. The first version drew a full stone block
# with a mantel slab floating over it, and at 32px that read as a wall box with a
# small fire in a window. Three fire colours, hottest at the core:
# hearth_orange outer, harvest_gold inner, lantern_amber core (the same amber
# the lantern glass uses, which is why the light anchor can share it). The flame
# is three stacked steps, widest at the grate: one rectangle read as a fire-shaped
# hole in the masonry rather than a fire.
magick -size "${T}x${T}" xc:none \
  -fill "$(get stone_shadow)" -draw "rectangle 1,0 30,19" \
  -fill "$(get stone_mid)" -draw "rectangle 2,1 29,18" \
  -fill "$(get chisel_hi)" -draw "rectangle 2,1 29,1" \
  -fill "$(get stone_light)" -draw "rectangle 2,2 6,18 rectangle 25,2 29,18" \
  -fill "$(get stone_shadow)" -draw "rectangle 2,5 29,5 rectangle 2,10 29,10 rectangle 2,15 29,15" \
  -fill "$(get stone_shadow)" -draw "rectangle 3,7 5,7 rectangle 3,12 5,12 rectangle 3,17 5,17 rectangle 26,7 28,7 rectangle 26,12 28,12" \
  -fill "$(get ink)" -draw "rectangle 7,3 24,18" \
  -fill "$(get hearth_orange)" -draw "rectangle 8,8 23,16 rectangle 11,5 20,7 rectangle 13,3 18,4" \
  -fill "$(get harvest_gold)" -draw "rectangle 11,11 20,16 rectangle 13,9 18,10" \
  -fill "$(get lantern_amber)" -draw "rectangle 14,13 17,16" \
  -fill "$(get timber_shadow)" -draw "rectangle 7,17 24,17" \
  -fill "$(get stone_mid)" -draw "rectangle 0,20 31,29" \
  -fill "$(get stone_light)" -draw "rectangle 0,20 31,20" \
  -fill "$(get stone_shadow)" -draw "rectangle 10,21 10,29 rectangle 21,21 21,29 rectangle 0,30 31,31" \
  "$SB/props/hearth_32x32.png"

# Window: a window is a *replacement* for a wall cell (same rule as the door), so
# this part carries the wall's own planks and seam positions behind its frame -
# glazing that drew only the glass would punch a hole in the facade and break the
# plank rhythm the wall run depends on. Frame in timber, sill in the same stone
# as the hearth pad, so the house reads as one building. The glass is one flat
# colour (ink) with a diagonal sky sheen in the upper panes - a filled pane of
# sky colour made it read as a blue panel, not glass - and two amber pixels low
# in the lower panes: the amber is the same colour the PointLight2D uses, which
# is the rule the lantern glass and the hearth firebox already follow.
magick -size "${T}x${T}" xc:none \
  -fill "$(get timber_mid)" -draw "rectangle 0,0 31,31" \
  -fill "$(get timber_dark)" -draw "rectangle 0,0 0,31 rectangle 8,0 8,31 rectangle 24,0 24,31" \
  -fill "$(get worked_wood)" -draw "rectangle 1,0 7,0 rectangle 9,0 15,0 rectangle 25,0 31,0" \
  -fill "$(get timber_shadow)" -draw "rectangle 0,31 31,31" \
  -fill "$(get timber_shadow)" -draw "rectangle 5,4 26,26" \
  -fill "$(get timber_dark)" -draw "rectangle 6,5 25,25" \
  -fill "$(get worked_wood)" -draw "rectangle 6,5 25,5 rectangle 6,6 6,24" \
  -fill "$(get ink)" -draw "rectangle 8,7 23,24" \
  -fill "$(get water_mid2)" -draw "rectangle 9,8 11,10 rectangle 12,11 13,12 rectangle 17,8 19,10 rectangle 20,11 21,12" \
  -fill "$(get timber_dark)" -draw "rectangle 15,7 16,24 rectangle 8,14 23,15" \
  -fill "$(get lantern_amber)" -draw "rectangle 9,20 10,21 rectangle 21,20 22,21" \
  -fill "$(get stone_mid)" -draw "rectangle 4,25 27,26 rectangle 5,27 26,28" \
  -fill "$(get chisel_hi)" -draw "rectangle 4,25 27,25" \
  -fill "$(get stone_shadow)" -draw "rectangle 5,28 26,28" \
  "$SB/props/window_32x32.png"

# Barrel: a thing the farm keeps, and the only prop that uses lit_plank, the one
# palette colour nothing else drew. Staves run to the ground line, hoops are two
# dark rows, and the head is the largest light mass so its outline reads as an
# opening seen from this 3/4 height. First pass drew a plain brown cylinder with
# no stave lines and it read as a boulder at 32px. The head is stepped by hand
# from one-pixel rows instead of an `ellipse`: this ImageMagick antialiases its
# vector draws, `-define draw:vector-anti-aliasing=none` does not turn that off,
# and where the curve crossed the stave colours the edge came back as 20 distinct
# colours, none of them in the palette. A stepped head stays palette-exact and
# still reads as a round barrel at 32px.
magick -size "${T}x${T}" xc:none \
  -fill "$(get timber_shadow)" -draw "rectangle 6,8 25,31" \
  -fill "$(get timber_mid)" -draw "rectangle 7,9 24,30" \
  -fill "$(get timber_dark)" -draw "rectangle 10,9 10,30 rectangle 15,9 15,30 rectangle 20,9 20,30" \
  -fill "$(get timber_shadow)" -draw "rectangle 23,9 24,30" \
  -fill "$(get timber_light)" -draw "rectangle 8,18 9,21" \
  -fill "$(get timber_dark)" -draw "rectangle 7,15 24,16 rectangle 7,24 24,25" \
  -fill "$(get timber_light)" -draw "rectangle 7,14 24,14 rectangle 7,23 24,23" \
  -fill "$(get timber_dark)" -draw "rectangle 12,4 20,4 rectangle 9,5 23,5 rectangle 8,6 24,6 rectangle 7,7 25,10 rectangle 8,11 24,11 rectangle 12,12 20,12" \
  -fill "$(get lit_plank)" -draw "rectangle 12,5 20,5 rectangle 10,6 22,6 rectangle 9,7 23,8 rectangle 10,9 22,9 rectangle 12,10 20,10" \
  -fill "$(get timber_mid)" -draw "rectangle 13,7 14,7 rectangle 18,8 19,8" \
  -fill "$(get timber_shadow)" -draw "rectangle 7,31 24,31" \
  "$SB/props/barrel_32x32.png"

# ---------- crops: 6 growth stages per crop, so the farm reads as time passing ----------
for crop in wheat tomato gourd; do
  mkdir -p "$SB/crops/$crop"
  for stage in 0 1 2 3 4 5; do
    top=$((44 - stage * 6))
    magick -size 32x48 xc:none \
      -stroke "$(get grass_dark)" -strokewidth "$((1 + stage / 3))" -draw "line 16,46 16,$top" -stroke none \
      -fill "$(get leaf_fresh)" -draw "ellipse 11,$((top + 6)) 5,3 -30,360 ellipse 21,$((top + 9)) 5,3 30,360" \
      -fill "$(get grass_light)" -draw "point 15,$((top + 2))" \
      "$SB/crops/$crop/f$stage.png"
  done
done
magick "$SB/crops/wheat/f5.png" -fill "$(get harvest_gold)" -draw "ellipse 16,12 7,9 0,360" \
  -fill "$(get grass_high)" -draw "ellipse 13,9 3,4 0,360" "$SB/crops/wheat/f5.png"
magick "$SB/crops/tomato/f5.png" -fill "$(get rust_red)" \
  -draw "ellipse 12,16 4,4 0,360 ellipse 20,13 4,4 0,360 ellipse 17,20 4,4 0,360" "$SB/crops/tomato/f5.png"
magick "$SB/crops/gourd/f5.png" -fill "$(get timber_light)" -draw "ellipse 16,40 9,7 0,360" \
  -fill "$(get grass_dark)" -draw "line 16,33 16,40" "$SB/crops/gourd/f5.png"
# Lovecraftian night species. The brief is wrongness, not cuteness: a pale
# mineral stem, an odd number of petals around a glowing throat, a stalk made
# of vertebrae with an eyeless socket on top. They are drawn in the bone/parchment
# half of the palette so the day/night grade turns them up instead of hiding them.
for crop in moonlily bone_stalk; do
  mkdir -p "$SB/crops/$crop"
  for stage in 0 1 2 3 4 5; do
    top=$((44 - stage * 6))
    magick -size 32x48 xc:none \
      -stroke "$(get stone_mid)" -strokewidth "$((1 + stage / 3))" -draw "line 16,46 16,$top" -stroke none \
      -fill "$(get bone)" -draw "ellipse 16,$((top + 2)) $((2 + stage)), $((2 + stage / 2)) 0,360" \
      -fill "$(get parchment)" -draw "point 14,$((top + 1)) point 18,$((top + 3))" \
      -fill "$(get night_base)" -draw "point 15,$((top + 2)) point 17,$((top + 2))" \
      "$SB/crops/$crop/f$stage.png"
  done
done
# moonlily at full growth: seven petals (odd on purpose) around a bio-teal throat.
magick "$SB/crops/moonlily/f5.png" \
  -fill "$(get bone)" -draw "ellipse 16,10 6,6 0,360" \
  -stroke "$(get bone)" -strokewidth 2 \
  -draw "line 16,4 16,1" -draw "line 22,7 25,4" -draw "line 10,7 7,4" \
  -draw "line 24,13 28,12" -draw "line 8,13 4,12" -draw "line 20,15 23,18" \
  -draw "line 12,15 9,18" -stroke none \
  -fill "$(get bio_teal)" -draw "ellipse 16,10 3,3 0,360" \
  -fill "$(get parchment)" -draw "point 15,9 point 17,11" \
  "$SB/crops/moonlily/f5.png"
# bone_stalk at full growth: stacked vertebrae and an eyeless socket. It is a
# spine, not a flower, and that is the whole point of the silhouette.
magick "$SB/crops/bone_stalk/f5.png" \
  -fill "$(get bone)" -draw "ellipse 16,8 7,7 0,360" \
  -fill "$(get night_base)" -draw "ellipse 13,7 2,2 0,360 ellipse 19,7 2,2 0,360" \
  -fill "$(get ink)" -draw "point 13,7 point 19,7" \
  -fill "$(get bone)" -draw "rectangle 14,14 18,16 rectangle 14,20 18,22 rectangle 14,26 18,28 rectangle 14,32 18,34" \
  -fill "$(get parchment)" -draw "rectangle 14,15 18,15 rectangle 14,21 18,21 rectangle 14,27 18,27" \
  "$SB/crops/bone_stalk/f5.png"
for crop in wheat tomato gourd moonlily bone_stalk; do
  magick "$SB"/crops/"$crop"/f?.png +append "$SB/crops/${crop}_6stage_192x48.png"
  rm -rf "$SB/crops/$crop"
done

# What comes out of the ground. A day crop yields itself, so it needs no art:
# the picked plant's own frame is laid on its side. A night crop comes up wrong
# sometimes, and that needs three objects only - a vertebra, a tooth, a carved
# stone. Nothing here is a colour outside the master palette.
magick -size 32x32 xc:none \
  -fill "$(get bone)" -draw "ellipse 10,14 5,5 0,360 ellipse 22,18 5,5 0,360 rectangle 12,15 20,17" \
  -fill "$(get parchment)" -draw "point 9,12 point 21,16" \
  -fill "$(get ink)" -draw "point 16,16" \
  "$SB/crops/item_bone.png"
magick -size 32x32 xc:none \
  -fill "$(get parchment)" -draw "ellipse 16,14 8,7 0,360 rectangle 12,16 14,26 rectangle 18,16 20,26" \
  -fill "$(get bone)" -draw "point 13,12 point 19,12" \
  -fill "$(get ink)" -draw "rectangle 12,17 13,25 rectangle 18,17 19,25" \
  "$SB/crops/item_tooth.png"
magick -size 32x32 xc:none \
  -fill "$(get stone_mid)" -draw "ellipse 16,18 10,11 0,360" \
  -fill "$(get stone_light)" -draw "ellipse 14,15 6,5 0,360" \
  -stroke "$(get chisel_hi)" -strokewidth 1 -draw "line 11,14 21,14 line 16,14 16,24 line 12,22 20,22" -stroke none \
  "$SB/crops/item_rune.png"
magick "$SB/crops/item_bone.png" "$SB/crops/item_tooth.png" "$SB/crops/item_rune.png" \
  +append "$SB/crops/harvest_items_3x_96x32.png"
rm -f "$SB"/crops/item_*.png

# ---------- seed inventory: one sack per species, the store the player draws from ---
# The farm is interactive from here: sowing costs a seed, so the player has to be
# able to see how many seeds there are and which seed is in hand. Every icon is
# the same sack, drawn once, and only the seeds at the mouth change colour, so a
# row of icons reads as "same object, different seed" instead of five unrelated
# shapes at 1:1. The seed colour is the palette colour that species' own ripe
# frame is filled with - wheat's head, a tomato's fruit, a gourd's rind, the
# moonlily's throat, a bone stalk's vertebrae - and the manifest records the
# same name, which the check below proves appears in both files. An inventory
# that showed a colour the plant does not come up in would teach the player
# nothing. 16px is the size a row of five icons costs in the HUD: 80px.
mkdir -p "$SB/seeds"
SEED_ICONS=(
  "wheat|harvest_gold" "tomato|rust_red" "gourd|timber_light"
  "moonlily|bio_teal" "bone_stalk|bone"
)
for entry in "${SEED_ICONS[@]}"; do
  id="${entry%%|*}"
  seeds=$(get "${entry##*|}")
  # Rectangles and points only: a sack is a stepped outline, and a 16px form
  # drawn with `ellipse` in this build loses half its pixels to antialiasing
  # (see the note in oval()). Mouth above the tie, seeds above the mouth: the
  # open top of a bag is the part that has to read, so it is the widest band.
  magick -size 16x16 xc:none \
    -fill "$(get bone)" -draw "rectangle 4,5 11,14 rectangle 3,7 12,13" \
    -fill "$(get stone_mid)" -draw "rectangle 3,7 3,13" \
    -fill "$(get parchment)" -draw "rectangle 12,7 12,12" \
    -fill "$(get timber_dark)" -draw "rectangle 4,4 11,4" \
    -fill "$(get worked_wood)" -draw "rectangle 5,2 10,3" \
    -fill "$(get stone_shadow)" -draw "point 6,10 point 8,10 point 10,10" \
    -fill "$seeds" -draw "rectangle 5,0 6,1 rectangle 9,0 10,1 rectangle 7,1 8,2" \
    "$SB/seeds/seed_${id}_16x16.png"
done

# ---------- actor: 4 facing rows x 6 walk frames, one shared 96px cell ----------
# The facing rows are the point of this pass. One right-facing row plus flip_h
# cannot say which way the player is walking, and the 2.5D read only works if
# the body agrees with the sort order. The sheet name is read back from the
# real file, and the manifest interpolates the same variables, so the geometry
# claim cannot drift from the pixels.
FRAMES=6
ROWS=(down up right left)
# Six hand positions, stepped: the code picks a frame, it never interpolates one.
# The stride walks through contact twice and legs-together twice, so the cycle
# has period 6. The first version (0 4 7 4 0 -1 etc.) put the same leg split and
# the same body drop on frames 0/4 and 1/3, and the rendered walk visibly
# stuttered - measured, not assumed: the six 96x96 cells of the `down` row hashed
# to four distinct values. Each frame now has a unique (split, drop) pair, and
# the body is lowest exactly where the legs are furthest apart.
STRIDE=(1 4 7 -1 -4 -7) # leg split, px
BOB=(0 -1 -2 0 -1 -2) # the body drops through the contact frames

C_ink=$(get ink)
C_body=$(get timber_mid)
C_body_dark=$(get timber_dark)
C_body_light=$(get worked_wood)
C_skin=$(get bone)
# The apron is leather, not cloth: skin (#d7cdb4) and the parchment apron
# (#e9e2cf) are one value apart, so the worker read as a bright sheet on a
# hooded body. See the readability note in figure().
C_apron=$(get worked_wood)
C_apron_dark=$(get timber_dark)
C_lamp=$(get lantern_amber)

figure() { # $1 row, $2 frame. "left" is mirrored from "right": a flip is a
  # transform, and mirroring twice (art and code) is what makes a walk cycle
  # look wrong, so only the art is allowed to mirror.
  #
  # Readability rules this pass holds to, because the first version failed them
  # at game scale: the face is the only pale mass on the figure (skin and a
  # parchment apron are one value apart - #d7cdb4 against #e9e2cf - and the
  # worker read as a hooded body with one bright sheet on it); eyes are ink,
  # 3x3 rather than 2x2, because an eye that small is invisible against a 23px
  # face; the hat band stops above the eyes (a band drawn over the eye row
  # hid the profile eye completely); the lantern glass is 7x7 with a dark cap
  # and base, because a 13x15 amber block is half the body's height and reads
  # as a fire the worker is holding rather than a lamp.
  #
  # Nothing here uses a vector curve. The sheet built from roundrectangles and
  # ellipses carried 2832 pixels outside the palette out of 55104 drawn (1056
  # opaque blends plus 1776 half-alpha edge pixels, in 101 colours): the actor
  # got a soft halo over the grass. With rectangles and `oval` the sheet is
  # palette-exact, which is what the rest of the art already is.
  local row="$1" f="$2" out bob stride
  out="$SB/characters/${row}_f${f}.png"
  bob=${BOB[f]}
  stride=${STRIDE[f]}
  local -a a=( -size "${CELL}x${CELL}" xc:none )
  # The shadow stays pinned at the baseline while the body bobs over it. One
  # row of ink under the feet: a two-row shadow swamps a 96px figure.
  a+=( -fill "$C_ink" -draw "rectangle 26,94 70,94" )
  case "$row" in
    down | up)
      a+=( -fill "$C_body_dark" -draw "rectangle $((36 - stride)),74 $((44 - stride)),93 rectangle $((52 + stride)),74 $((60 + stride)),93" )
      a+=( -fill "$C_body" -draw "rectangle 36,$((28 + bob)) 60,$((31 + bob)) rectangle 32,$((32 + bob)) 64,73" )
      a+=( -fill "$C_body_dark" -draw "rectangle 32,71 64,73" )
      a+=( -fill "$C_skin" -draw "$(oval 48 "$((20 + bob))" 11 12)" )
      ;;
    right)
      a+=( -fill "$C_body_dark" -draw "rectangle $((44 - stride)),74 $((52 - stride)),93 rectangle $((48 + stride)),74 $((56 + stride)),93" )
      a+=( -fill "$C_body" -draw "rectangle 38,$((28 + bob)) 58,$((31 + bob)) rectangle 36,$((32 + bob)) 60,73" )
      a+=( -fill "$C_body_dark" -draw "rectangle 36,71 60,73" )
      a+=( -fill "$C_skin" -draw "$(oval 48 "$((20 + bob))" 10 12)" )
      ;;
  esac
  case "$row" in
    down)
      # A hat is three stepped rows plus a brim one pixel wider than the head
      # at that height, so the brim reads as a brim and not as a band.
      a+=( -fill "$C_ink" -draw "rectangle 41,$((8 + bob)) 55,$((9 + bob)) rectangle 39,$((10 + bob)) 57,$((13 + bob)) rectangle 38,$((14 + bob)) 58,$((16 + bob))" )
      a+=( -fill "$C_ink" -draw "rectangle 42,$((17 + bob)) 44,$((19 + bob)) rectangle 51,$((17 + bob)) 53,$((19 + bob))" )
      # leather apron: bib, two straps over the shoulders, dark waist band
      a+=( -fill "$C_apron" -draw "rectangle 42,$((33 + bob)) 45,$((39 + bob)) rectangle 50,$((33 + bob)) 53,$((39 + bob)) rectangle 40,$((40 + bob)) 56,64" )
      a+=( -fill "$C_apron_dark" -draw "rectangle 40,$((40 + bob)) 56,$((41 + bob)) rectangle 40,$((62 + bob)) 56,64" )
      ;;
    up)
      # From behind the hood carries the head, and what says "apron" is the
      # waist tie with its knot, the two straps, not a bib.
      a+=( -fill "$C_ink" -draw "$(oval 48 "$((20 + bob))" 12 13) rectangle 36,$((30 + bob)) 60,$((32 + bob))" )
      a+=( -fill "$C_apron" -draw "rectangle 38,$((33 + bob)) 41,46 rectangle 54,$((33 + bob)) 57,46 rectangle 34,$((46 + bob)) 62,$((49 + bob))" )
      a+=( -fill "$C_apron_dark" -draw "rectangle 34,$((49 + bob)) 62,$((49 + bob)) rectangle 46,$((46 + bob)) 49,$((48 + bob))" )
      ;;
    right)
      # In profile the brim runs forward of the face, which is what sells the
      # turn; the eye sits ahead of it, never under it.
      a+=( -fill "$C_ink" -draw "rectangle 41,$((8 + bob)) 55,$((9 + bob)) rectangle 39,$((10 + bob)) 57,$((13 + bob)) rectangle 38,$((14 + bob)) 62,$((16 + bob))" )
      a+=( -fill "$C_ink" -draw "rectangle 54,$((17 + bob)) 56,$((19 + bob))" )
      # the apron hangs at the front of the body, so the front edge is bright
      a+=( -fill "$C_apron" -draw "rectangle 51,$((40 + bob)) 59,64" )
      a+=( -fill "$C_apron_dark" -draw "rectangle 51,$((62 + bob)) 59,64" )
      ;;
  esac
  # The lamp: dark cap and base, one flat 7x7 amber glass, in the colour the
  # PointLight2D already uses. Held in the near hand, so down/up carry it at the
  # screen's right and the profile carries it ahead of the chest.
  case "$row" in
    down | up)
      a+=( -fill "$C_body" -draw "rectangle 62,$((34 + bob)) 67,$((50 + bob))" )
      a+=( -fill "$C_apron" -draw "rectangle 61,$((50 + bob)) 68,$((52 + bob))" )
      a+=( -fill "$C_skin" -draw "rectangle 62,$((52 + bob)) 67,$((55 + bob))" )
      a+=( -fill "$C_body_dark" -draw "rectangle 61,$((55 + bob)) 69,$((56 + bob)) rectangle 61,$((64 + bob)) 69,$((65 + bob))" )
      a+=( -fill "$C_lamp" -draw "rectangle 62,$((57 + bob)) 68,$((63 + bob))" )
      ;;
    right)
      a+=( -fill "$C_body" -draw "rectangle 54,$((34 + bob)) 60,$((50 + bob))" )
      a+=( -fill "$C_apron" -draw "rectangle 53,$((50 + bob)) 61,$((52 + bob))" )
      a+=( -fill "$C_skin" -draw "rectangle 56,$((52 + bob)) 63,$((55 + bob))" )
      a+=( -fill "$C_body_dark" -draw "rectangle 60,$((55 + bob)) 70,$((56 + bob)) rectangle 60,$((64 + bob)) 70,$((65 + bob))" )
      a+=( -fill "$C_lamp" -draw "rectangle 61,$((57 + bob)) 69,$((63 + bob))" )
      ;;
  esac
  magick "${a[@]}" "$out"
}

for row in down up right; do
  for f in $(seq 0 $((FRAMES - 1))); do figure "$row" "$f"; done
  # Every frame of a row must be a different picture. A repeated frame is
  # invisible in a contact sheet and unmistakable the moment the figure walks:
  # with the first stride table (0 4 7 4 0 -4) frames 0/4 and 1/3 came out byte
  # identical, and the walk visibly stuttered. The hash loop is cheap and it is
  # the only place that can catch it.
  seen=""
  for f in $(seq 0 $((FRAMES - 1))); do
    hash=$(md5sum < "$SB/characters/${row}_f${f}.png" | cut -c1-12)
    case " $seen " in *" $hash "*)
      echo "walk cycle FAILED: the $row row repeats a frame (f$f)"
      exit 1
      ;;
    esac
    seen="$seen $hash"
  done
  magick "$SB"/characters/${row}_f?.png +append "$SB/characters/row_${row}.png"
  rm -f "$SB"/characters/"${row}"_f?.png
done
magick "$SB/characters/row_right.png" -flop "$SB/characters/row_left.png"
magick "$SB"/characters/row_down.png "$SB"/characters/row_up.png \
  "$SB"/characters/row_right.png "$SB"/characters/row_left.png -append \
  "$SB/characters/_rows.png"
read -r SW SH < <(magick identify -format "%w %h" "$SB/characters/_rows.png")
mv "$SB/characters/_rows.png" "$SB/characters/walk_${FRAMES}f_${SW}x${SH}.png"
rm -f "$SB"/characters/row_*.png

# ---------- actor work poses: 4 facing rows x 3 frames, one shot per verb ----------
# The walk sheet says how the figure moves; this says what it does with its
# hands. A landed verb plays wind-up, strike and settle once, and the walk
# sheet takes over again - the pose is the answer to an action, so it is a
# one-shot, not a state the figure sits in. The lamp stays in the near hand
# exactly where the walk sheet holds it; the working arm is the other one, so
# the two sheets read as the same worker rather than two figures.
#
# Same rules as figure(): rectangles and `oval` only (a curve antialiases in
# this build and the sheet would grow a soft halo over the grass), and the
# sheet name is read back from the real file so the manifest's geometry claim
# cannot drift from the pixels.
WF=3
W_BOB=(-1 2 0) # rise into the wind-up, drop through the strike, settle level

work_figure() { # $1 row, $2 frame (0 wind-up, 1 strike, 2 settle)
  local row="$1" f="$2" out bob
  out="$SB/characters/w_${row}_f${f}.png"
  bob=${W_BOB[f]}
  local -a a=( -size "${CELL}x${CELL}" xc:none )
  # The shadow stays pinned at the baseline while the body works over it.
  a+=( -fill "$C_ink" -draw "rectangle 26,94 70,94" )
  # Legs together: the figure stands its ground while it works, which is also
  # what keeps the pose distinct from every frame of the walk cycle.
  case "$row" in
    down | up)
      a+=( -fill "$C_body_dark" -draw "rectangle 36,74 44,93 rectangle 52,74 60,93" )
      a+=( -fill "$C_body" -draw "rectangle 36,$((28 + bob)) 60,$((31 + bob)) rectangle 32,$((32 + bob)) 64,73" )
      a+=( -fill "$C_body_dark" -draw "rectangle 32,71 64,73" )
      a+=( -fill "$C_skin" -draw "$(oval 48 "$((20 + bob))" 11 12)" )
      ;;
    right)
      a+=( -fill "$C_body_dark" -draw "rectangle 44,74 52,93 rectangle 48,74 56,93" )
      a+=( -fill "$C_body" -draw "rectangle 38,$((28 + bob)) 58,$((31 + bob)) rectangle 36,$((32 + bob)) 60,73" )
      a+=( -fill "$C_body_dark" -draw "rectangle 36,71 60,73" )
      a+=( -fill "$C_skin" -draw "$(oval 48 "$((20 + bob))" 10 12)" )
      ;;
  esac
  # Head, hat and apron: the same drawing the walk sheet makes of the same
  # facing, so the two sheets agree about who the worker is.
  case "$row" in
    down)
      a+=( -fill "$C_ink" -draw "rectangle 41,$((8 + bob)) 55,$((9 + bob)) rectangle 39,$((10 + bob)) 57,$((13 + bob)) rectangle 38,$((14 + bob)) 58,$((16 + bob))" )
      a+=( -fill "$C_ink" -draw "rectangle 42,$((17 + bob)) 44,$((19 + bob)) rectangle 51,$((17 + bob)) 53,$((19 + bob))" )
      a+=( -fill "$C_apron" -draw "rectangle 42,$((33 + bob)) 45,$((39 + bob)) rectangle 50,$((33 + bob)) 53,$((39 + bob)) rectangle 40,$((40 + bob)) 56,64" )
      a+=( -fill "$C_apron_dark" -draw "rectangle 40,$((40 + bob)) 56,$((41 + bob)) rectangle 40,$((62 + bob)) 56,64" )
      ;;
    up)
      a+=( -fill "$C_ink" -draw "$(oval 48 "$((20 + bob))" 12 13) rectangle 36,$((30 + bob)) 60,$((32 + bob))" )
      a+=( -fill "$C_apron" -draw "rectangle 38,$((33 + bob)) 41,46 rectangle 54,$((33 + bob)) 57,46 rectangle 34,$((46 + bob)) 62,$((49 + bob))" )
      a+=( -fill "$C_apron_dark" -draw "rectangle 34,$((49 + bob)) 62,$((49 + bob)) rectangle 46,$((46 + bob)) 49,$((48 + bob))" )
      ;;
    right)
      a+=( -fill "$C_ink" -draw "rectangle 41,$((8 + bob)) 55,$((9 + bob)) rectangle 39,$((10 + bob)) 57,$((13 + bob)) rectangle 38,$((14 + bob)) 62,$((16 + bob))" )
      a+=( -fill "$C_ink" -draw "rectangle 54,$((17 + bob)) 56,$((19 + bob))" )
      a+=( -fill "$C_apron" -draw "rectangle 51,$((40 + bob)) 59,64" )
      a+=( -fill "$C_apron_dark" -draw "rectangle 51,$((62 + bob)) 59,64" )
      ;;
  esac
  # The working arm: the one the lamp is not in. Wind-up carries it above the
  # shoulder, the strike brings it down past the hip, the settle holds it
  # halfway - three heights, so the one-shot reads as a motion and not as a
  # pose swapped twice.
  case "$row" in
    down | up)
      case "$f" in
        0) a+=( -fill "$C_body" -draw "rectangle 26,$((24 + bob)) 31,$((38 + bob))" )
           a+=( -fill "$C_skin" -draw "rectangle 25,$((20 + bob)) 31,$((25 + bob))" ) ;;
        1) a+=( -fill "$C_body" -draw "rectangle 24,$((48 + bob)) 31,$((60 + bob))" )
           a+=( -fill "$C_skin" -draw "rectangle 22,$((58 + bob)) 28,$((63 + bob))" ) ;;
        2) a+=( -fill "$C_body" -draw "rectangle 25,$((36 + bob)) 31,$((50 + bob))" )
           a+=( -fill "$C_skin" -draw "rectangle 24,$((48 + bob)) 30,$((53 + bob))" ) ;;
      esac
      ;;
    right)
      case "$f" in
        0) a+=( -fill "$C_body" -draw "rectangle 28,$((22 + bob)) 34,$((38 + bob))" )
           a+=( -fill "$C_skin" -draw "rectangle 27,$((18 + bob)) 33,$((23 + bob))" ) ;;
        1) a+=( -fill "$C_body" -draw "rectangle 26,$((46 + bob)) 33,$((58 + bob))" )
           a+=( -fill "$C_skin" -draw "rectangle 24,$((56 + bob)) 30,$((61 + bob))" ) ;;
        2) a+=( -fill "$C_body" -draw "rectangle 27,$((34 + bob)) 34,$((48 + bob))" )
           a+=( -fill "$C_skin" -draw "rectangle 26,$((46 + bob)) 32,$((51 + bob))" ) ;;
      esac
      ;;
  esac
  # The lamp: the same arm the walk sheet holds, in the same place, so the
  # figure is carrying it through the strike rather than setting it down.
  case "$row" in
    down | up)
      a+=( -fill "$C_body" -draw "rectangle 62,$((34 + bob)) 67,$((50 + bob))" )
      a+=( -fill "$C_apron" -draw "rectangle 61,$((50 + bob)) 68,$((52 + bob))" )
      a+=( -fill "$C_skin" -draw "rectangle 62,$((52 + bob)) 67,$((55 + bob))" )
      a+=( -fill "$C_body_dark" -draw "rectangle 61,$((55 + bob)) 69,$((56 + bob)) rectangle 61,$((64 + bob)) 69,$((65 + bob))" )
      a+=( -fill "$C_lamp" -draw "rectangle 62,$((57 + bob)) 68,$((63 + bob))" )
      ;;
    right)
      a+=( -fill "$C_body" -draw "rectangle 54,$((34 + bob)) 60,$((50 + bob))" )
      a+=( -fill "$C_apron" -draw "rectangle 53,$((50 + bob)) 61,$((52 + bob))" )
      a+=( -fill "$C_skin" -draw "rectangle 56,$((52 + bob)) 63,$((55 + bob))" )
      a+=( -fill "$C_body_dark" -draw "rectangle 60,$((55 + bob)) 70,$((56 + bob)) rectangle 60,$((64 + bob)) 70,$((65 + bob))" )
      a+=( -fill "$C_lamp" -draw "rectangle 61,$((57 + bob)) 69,$((63 + bob))" )
      ;;
  esac
  magick "${a[@]}" "$out"
}

for row in down up right; do
  for f in $(seq 0 $((WF - 1))); do work_figure "$row" "$f"; done
  # The same rule the walk cycle is held to: three frames of one row must be
  # three pictures. A repeated frame here would read as the strike sticking.
  seen=""
  for f in $(seq 0 $((WF - 1))); do
    hash=$(md5sum < "$SB/characters/w_${row}_f${f}.png" | cut -c1-12)
    case " $seen " in *" $hash "*)
      echo "work cycle FAILED: the $row row repeats a frame (f$f)"
      exit 1
      ;;
    esac
    seen="$seen $hash"
  done
  magick "$SB"/characters/w_"${row}"_f?.png +append "$SB/characters/w_row_${row}.png"
  rm -f "$SB"/characters/w_"${row}"_f?.png
done
magick "$SB/characters/w_row_right.png" -flop "$SB/characters/w_row_left.png"
magick "$SB"/characters/w_row_down.png "$SB"/characters/w_row_up.png \
  "$SB"/characters/w_row_right.png "$SB"/characters/w_row_left.png -append \
  "$SB/characters/_wrows.png"
read -r WSW WSH < <(magick identify -format "%w %h" "$SB/characters/_wrows.png")
mv "$SB/characters/_wrows.png" "$SB/characters/work_${WF}f_${WSW}x${WSH}.png"
rm -f "$SB"/characters/w_row_*.png

# ---------- packed sheets (montage guarantees grid-exact packing) ----------
if command -v montage >/dev/null 2>&1; then
# Sheets are named from their REAL output geometry, so the importer can trust
# the filename as a geometry assertion instead of a hope.
montage_geom() { # $1 out-prefix, $2 columns, rest = inputs
  local out="$SB/_montage.png" prefix="$1" cols="$2" cw ch wh
  shift 2
  # The cell is the largest input, named explicitly: with only an offset
  # montage picks its own cell size and a 12-part kit came out 160x160, which
  # is not a grid and cannot be read against the 32px rules. Naming the cell
  # never shrinks a 64px prop and never stretches a 32px tile, and gravity
  # south keeps the baselines of the tall parts on one line, which is how they
  # get reviewed.
  cw=$(identify -format "%w\n" "$@" | sort -n | tail -1)
  ch=$(identify -format "%h\n" "$@" | sort -n | tail -1)
  montage -tile "${cols}x" -geometry "${cw}x${ch}+0+0" -gravity south \
    -background none "$@" "$out"
  wh=$(magick identify -format "%wx%h" "$out")
  mv "$out" "${prefix}_${wh}.png"
}

# 6 columns: the sheet lists exactly the tiles the manifest declares, and a
# multiple of the column count means the contact sheet has no ragged last row
# (30 parts = 5 review rows). The count moves with the list on purpose: a
# ragged row is where a reviewer stops being able to compare the baselines of
# the tall parts against each other. The 64px deck and the tall art sit in
# 64px cells with their baselines on the same line as everything else, which
# is how the wood's trees get reviewed next to the monolith they share a
# grid with, and the two fence faces sit beside each other so "is the far
# side just a copy?" is a question the sheet can be asked to answer.
montage_geom "$SB/tiles/tiles_sheet" 6 \
    "$SB/tiles/grass_0.png" "$SB/tiles/grass_1.png" "$SB/tiles/grass_2.png" "$SB/tiles/soil_tilled.png" \
    "$SB/tiles/soil_tilled_2.png" "$SB/tiles/path_stone.png" "$SB/tiles/water_deep.png" \
    "$SB/tiles/water_deep_2.png" "$SB/tiles/shore_water_n.png" "$SB/tiles/shore_water_s.png" "$SB/tiles/shore_water_e.png" \
    "$SB/tiles/shore_water_w.png" "$SB/tiles/shore_water_ne.png" "$SB/tiles/shore_water_nw.png" \
    "$SB/tiles/shore_water_se.png" "$SB/tiles/shore_water_sw.png" \
    "$SB/tiles/fence_segment.png" "$SB/tiles/fence_segment_v.png" "$SB/tiles/fence_post.png" \
    "$SB/tiles/fence_post_v.png" "$SB/tiles/fence_outside_v.png" "$SB/tiles/fence_outside_post_v.png" \
    "$SB/tiles/hedge.png" "$SB/tiles/stone_small.png" "$SB/tiles/monolith_32x64.png" \
    "$SB/tiles/floor_32x32.png" "$SB/tiles/leaf_litter.png" "$SB/tiles/leaf_litter_2.png" \
    "$SB/tiles/tree_dark_32x64.png" "$SB/tiles/tree_bare_32x64.png"
# 7 columns: the sheet lists exactly the parts the manifest declares, and a
# multiple of the column count means the contact sheet has no ragged last row.
# Two review rows of 7 is where a reviewer compares baselines; a 13-part kit
# left a row of one, which is why the count moves with the list.
montage_geom "$SB/props/build_kit_sheet" 7 \
    "$SB/props/wall_straight.png" "$SB/props/wall_corner_left.png" "$SB/props/wall_corner_right.png" \
    "$SB/props/roof_ridge.png" "$SB/props/roof_eave.png" "$SB/props/sign_post.png" \
    "$SB/props/roof_gable_left_32x64.png" "$SB/props/roof_gable_right_32x64.png" \
    "$SB/props/door_32x64.png" "$SB/props/chimney_32x64.png" "$SB/props/lantern_post_32x64.png" \
    "$SB/props/hearth_32x32.png" \
    "$SB/props/window_32x32.png" "$SB/props/barrel_32x32.png"
else
  # no montage: a single row is less convenient to review, but it is still
  # grid-exact, and both paths name the sheet from the geometry that came out.
  montage_geom() { # $1 out-prefix, $2 columns (ignored), rest = inputs
    local out="$SB/_montage.png" prefix="$1" wh
    shift 2
    magick "$@" +append "$out"
    wh=$(magick identify -format "%wx%h" "$out")
    mv "$out" "${prefix}_${wh}.png"
  }
fi

# ---------- night test: the SAME tiles, palette shift + light pool. No redraw. ----------
# tile one grass variant into a full viewport, then grade it: proves night needs no redraw
mkdir -p "$SB/mood/_build"
cp "$SB/tiles/grass_2.png" "$SB/mood/_build/row.png"
for n in $(seq 2 30); do
  magick "$SB/mood/_build/row.png" "$SB/tiles/grass_2.png" +append "$SB/mood/_build/r2.png"
  mv "$SB/mood/_build/r2.png" "$SB/mood/_build/row.png"
done
cp "$SB/mood/_build/row.png" "$SB/mood/_build/field.png"
for n in $(seq 2 17); do
  magick "$SB/mood/_build/field.png" "$SB/mood/_build/row.png" -append "$SB/mood/_build/f2.png"
  mv "$SB/mood/_build/f2.png" "$SB/mood/_build/field.png"
done
# 17 * 32 = 544, so the 540-high viewport deliberately does not tile-align
magick "$SB/mood/_build/field.png" -crop "${BW}x${BH}+0+0" +repage \
  -modulate 100,55 -fill "$(get dusk_violet)" -colorize 38 -brightness-contrast -8,4 \
  "$SB/mood/night_variant_${BW}x${BH}.png"
rm -rf "$SB/mood/_build"

# ---------- fx: one radial glow, reused by every PointLight2D in the pool ----------
# A light texture is a mask, so it is authored in greyscale; the colour comes
# from PointLight2D.color, which keeps night light on-palette.
mkdir -p "$SB/fx"
magick -size 128x128 -colorspace Gray \
  \( -size 128x128 radial-gradient:white-black \) -alpha off \
  "$SB/fx/light_glow_128x128.png"
# The cell the player is about to act on. Corner brackets only: a filled or
# outlined square would read as a tile that belongs to the ground, and an
# outline is what the eye mistakes for a path edge at this scale. Four L-corners
# in the 32px cell read as an aimed cursor instead.
magick -size "${T}x${T}" xc:none -stroke "$(get parchment)" -strokewidth 2 \
  -draw "line 2,2 10,2 line 2,2 2,10 line 21,2 29,2 line 29,2 29,10 line 29,21 29,29 line 29,29 21,29 line 2,21 2,29 line 2,29 10,29" \
  "$SB/fx/cursor_32x32.png"

# ---------- ui: the one surface the player reads, so it is opaque by design ----------
# The HUD text used to sit straight on grass: readable in daylight, and at night
# the canvas grade dimmed the glyphs along with the field behind them, which is
# what made it read as noise. The plate is a screen-space object drawn in `ink`
# at full value; the 1px `stone_mid` edge plus a `night_base` bevel line is
# what makes it read as an object rather than a black hole over the render.
# Measured, not guessed: the theme's default label metrics render 16px glyph
# bands on a 26px pitch, so the four lines this readout can print (two data
# lines plus the refusal line the player needs when a key did nothing) would need
# a 528x120 plate - half the base viewport's width. `hud.gd` overrides the font
# size to 13, which measures as 13px bands on a 21px pitch and a widest line of
# 455px from the plate corner, so this plate is 480x96: the text is inset 8px,
# ends 25px from the right edge and 11px from the bottom. That is the whole
# point of the file - if the plate ever clips a line, the rules the readout
# teaches stop reading. Filled rects, not strokes: a 1px stroke centred on the
# image edge half-falls outside it and comes back anti-aliased grey on a
# nearest-filtered scale-up.
mkdir -p "$SB/ui"
magick -size 480x96 xc:"$(get stone_mid)" \
  -fill "$(get night_base)" -draw "rectangle 1,1 478,94" \
  -fill "$(get ink)" -draw "rectangle 2,2 477,93" \
  "$SB/ui/hud_panel_480x96.png"

# ---------- affordance plates: the inventory and "which key does this" ----------
# These two panels are what make the farm interactive: a count of what the
# player has, and a prompt that names the key to press at the cursor. Both are
# opaque plates for the same reason the readout is - the field behind them is
# graded at night and lit by the lantern pools, so a translucent plate would
# change its own contrast depending on where in the world it happens to sit.
# Sizes are measured, not guessed, exactly like the HUD plate: the theme's
# label metrics at font_size 13 draw 13px glyph bands on a 21px pitch in this
# build, and the widest of the prompt and count lines came back 173px, so a
# 216x100 plate carries one icon row of five 16px glyphs on a 24px pitch (glyph
# top at 8, the one-line count label under it) above a stone_mid rule drawn at
# row 52, with the pouch line below that rule - the counts and the pouch are two
# different numbers, and the plate says so. Nothing clips at either edge. If a
# prompt grows a longer line, resize the plate here and inv_px/hint_px together.
# The two hint plates differ only in the ring colour, which is the same
# harvest_gold/rust_red language the aim cursor uses: gold means the key shown
# will work here, rust means the farm refuses it and the text says why. Each
# plate also draws a key well - a night_base-framed slot at x 12..46, y 22..60
# - because the key glyph is drawn inside it and the prompt starts at x 56. That
# is what lets the panel print a key without measuring a font at runtime: the
# glyph's cell and the text's start are authored, not computed.
# The hand ring marks which icon the pouch is holding, and is the one plate
# drawn with a transparent ground: it has to sit over a seed sack, not hide it.
# Everything here is rectangle draws - this build antialiases a stroked line.
magick -size 216x100 xc:"$(get stone_mid)" \
  -fill "$(get night_base)" -draw "rectangle 1,1 214,98" \
  -fill "$(get ink)" -draw "rectangle 2,2 213,97" \
  -fill "$(get stone_mid)" -draw "rectangle 8,52 207,52" \
  "$SB/ui/inv_panel_216x100.png"
for ring in harvest_gold rust_red; do
  magick -size 216x100 xc:"$(get stone_mid)" \
    -fill "$(get $ring)" -draw "rectangle 0,0 215,99" \
    -fill "$(get night_base)" -draw "rectangle 1,1 214,98" \
    -fill "$(get ink)" -draw "rectangle 2,2 213,97" \
    -fill "$(get night_base)" -draw "rectangle 12,22 46,60" \
    -fill "$(get ink)" -draw "rectangle 13,23 45,59" \
    "$SB/ui/hint_panel_${ring}_216x100.png"
done
magick -size 24x24 xc:none -fill "$(get bone)" \
  -draw "rectangle 0,0 23,1 rectangle 0,22 23,23 rectangle 0,2 1,21 rectangle 22,2 23,21" \
  -fill "$(get parchment)" \
  -draw "rectangle 2,2 4,2 rectangle 19,2 21,2 rectangle 2,21 4,21 rectangle 19,21 21,21" \
  "$SB/ui/hand_ring_24x24.png"

# The overlay is the inventory opened whole, on the plate Tab/I puts over the
# field: the same five sacks and counts as the always-on panel, plus the flask
# and the basket - everything the run produces. Sized from the same measured
# label metrics the other plates were: a title line, the icon row with its
# counts, a rule at row 76, the pouch and flask lines, a rule at row 132, and
# six basket rows on a 20px pitch - three day-crop heads and the three night
# items are every name a yield can carry, so the row list is the whole basket
# and never needs scrolling. The width stays the 216px the prompt lines were
# measured against; the height is the six rows plus the padding the other
# plates carry. If a basket name grows past the count column, resize here and
# overlay_px together.
magick -size 216x264 xc:"$(get stone_mid)" \
  -fill "$(get night_base)" -draw "rectangle 1,1 214,262" \
  -fill "$(get ink)" -draw "rectangle 2,2 213,261" \
  -fill "$(get stone_mid)" -draw "rectangle 8,76 207,76" \
  -fill "$(get stone_mid)" -draw "rectangle 8,132 207,132" \
  "$SB/ui/inv_overlay_216x264.png"

# ---------- import manifest: drives the TileMapLayer setup in code ----------
# The colour table is embedded from the same P array the art is drawn with, so
# game code reads names ("lantern_amber"), never hex literals, and the table
# cannot drift from the palette it was drawn in.
colors_json=""
for entry in "${P[@]}"; do
  colors_json+="\"${entry%%|*}\": \"${entry##*|}\", "
done
colors_json="{ ${colors_json%, } }"
row_json=""
for row in "${ROWS[@]}"; do
  row_json+="\"${row}\", "
done
row_json="[ ${row_json%, } ]"
cat > "$SB/manifest.json" <<JSON
{
  "grid": { "tile_size": $T, "actor_cell": $CELL, "base_viewport": [${BW}, ${BH}] },
  "colors": ${colors_json},
  "layers": [
    { "name": "ground",      "dir": "tiles", "tiles": ["grass_0","grass_1","grass_2","soil_tilled","soil_tilled_2","path_stone","floor_32x32","leaf_litter","leaf_litter_2"],
      "note": "floor_32x32 is plank decking for the work patio, stamped only as a run that touches a structure, never on a bed or the lane; leaf_litter and leaf_litter_2 are the wood's floor, and the pair is picked by hash for the same reason the soil pair is (a single litter tile rules the fallen matter into lines)" },
    { "name": "water",       "dir": "tiles", "tiles": ["water_deep","water_deep_2","shore_water_n","shore_water_s","shore_water_e","shore_water_w","shore_water_ne","shore_water_nw","shore_water_se","shore_water_sw"],
      "shore_suffix": "which side of the tile the water is on",
     "variant_note": "water_deep and water_deep_2 are picked per cell by hash so the wave lines stop lining up into ruled rows",
      "note": "the 47-tile blob autotile set is still not authored; these eight edge/corner names close a rectangular pond by neighbour test, each carries a bank fringe on its land side" },
    { "name": "walls",       "dir": "tiles", "tiles": ["fence_segment","fence_segment_v","fence_post","fence_post_v","fence_outside_v","fence_outside_post_v","hedge","stone_small","monolith_32x64","tree_dark_32x64","tree_bare_32x64"],
      "y_sort": true, "sort_y": "sprite bottom edge",
      "note": "fence_segment carries horizontal rails (a run along the row), fence_segment_v vertical rails (a run down a column), fence_post/fence_post_v the heavy upright for a row run and a column run; every post tile carries its own rails, so the outline stays continuous through turns, gate jambs and posts. fence_outside_v/fence_outside_post_v are the same boundary seen from the far side, with a heavier timber and its shadow side turned out: each map draws only its own screen, so the wood cannot borrow the paddock's face, and a boundary that exists in one artwork only is a wall one of the two places has to imagine. The wood's trees are authored on the 32 grid like monolith_32x64: 32x64 art with the trunk's foot on the base row, stamped from the row above, so a walker Y-sorts in front of a trunk. tree_dark is the mass of the stand, tree_bare the eldritch one (forked limbs, broken crown) - two kinds because a stand of one shape reads as a plantation" },
    { "name": "build_kit",   "dir": "props", "tiles": ["wall_straight","wall_corner_left","wall_corner_right","roof_ridge","roof_eave","roof_gable_left_32x64","roof_gable_right_32x64","sign_post","lantern_post_32x64","door_32x64","chimney_32x64","hearth_32x32","window_32x32","barrel_32x32"],
      "y_sort": true, "snap_to_grid": true,
      "note": "hearth_32x32 is the open fire on the patio: 32px so its base sits on the ground line, and the light anchor points at its firebox, not its middle. window_32x32 replaces a wall cell and carries the wall's planks behind the frame; its anchor is the glass centre. barrel_32x32 is a kept thing, stamped against a wall, never in open ground" },
    { "name": "crops",       "dir": "crops", "sets": ["wheat_6stage_192x48","tomato_6stage_192x48","gourd_6stage_192x48","moonlily_6stage_192x48","bone_stalk_6stage_192x48"],
      "frames": 6, "frame_px": [32, 48], "frame": "growth_stage 0..5",
      "species_note": "phase=day grows and may be sown only while the sky is up, phase=night only after the grade comes in; yield=self means the plant's own head, otherwise the names come from this manifest's harvest layer items list. The day trio deliberately shares one 18s cadence so a beds capture still diffs to zero against the previous run; per-crop timings are a tuning pass. seed_colour is the palette colour that species' own ripe frame is filled with, and it is also the colour drawn at the mouth of that species' seed sack: the manifest check proves the name appears in both files. stock is how many seeds the store starts with; the per-species totals are deliberately below the number of cells the paddock's two planted beds hold, so the farm runs out and says so, and reaping a crop does not put that plant's seed back: gathering in the wood is the only thing that moves the store up, which, now that each area is its own screen, means walking through the boundary to ask the other ground for it. wild=true means the species grows itself in the wood instead of being sown in a bed: WoodMap._author_stands lists those cells and CropField.plant_wild fills them at an established stage, so the wood is a standing crop the player gathers seed FROM, not a plot to plant. The two species marked wild are the night pair on purpose - the wood is where the wrong-looking things grow, and after dark they are awake, so the gather key works there at night and the panel refuses it in rust by day.",
      "species": [
        { "id": "wheat",      "set": "wheat_6stage_192x48",  "phase": "day",   "stage_seconds": 18, "yield": ["self"], "seed_colour": "harvest_gold", "stock": 11, "wild": false },
        { "id": "tomato",     "set": "tomato_6stage_192x48", "phase": "day",   "stage_seconds": 18, "yield": ["self"], "seed_colour": "rust_red", "stock": 8, "wild": false },
        { "id": "gourd",      "set": "gourd_6stage_192x48",  "phase": "day",   "stage_seconds": 18, "yield": ["self"], "seed_colour": "timber_light", "stock": 5, "wild": false },
        { "id": "moonlily",   "set": "moonlily_6stage_192x48", "phase": "night", "stage_seconds": 14, "yield": ["tooth", "rune"], "seed_colour": "bio_teal", "stock": 5, "wild": true },
        { "id": "bone_stalk", "set": "bone_stalk_6stage_192x48", "phase": "night", "stage_seconds": 11, "yield": ["bone"], "seed_colour": "bone", "stock": 4, "wild": true }
      ],
      "note": "rendered as pooled Sprite2D plants, not tilemap cells, so growth frames and Y-sort stay exact" },
    { "name": "harvest",     "dir": "crops", "sets": ["harvest_items_3x_96x32"],
      "frames": 3, "frame_px": [32, 32], "frame": "item 0..2",
      "items": ["bone", "tooth", "rune"],
      "note": "what a night crop comes up holding: a vertebra, a tooth, a carved stone. Day crops yield their own head, so they need no object here." }
  ],
  "seeds": {
    "dir": "seeds", "icon": "seed_<species id>_16x16", "frame_px": [16, 16],
    "hand_keys": "12345",
    "pouch_cap": 3,
    "note": "the store the player sows from, one sack icon per species in the order of layers[crops].species: sowing costs a seed from that species' stock, and the number keys are read from hand_keys rather than assumed, so the inventory panel, FarmWork's edge detection and this string have one source. The sack is identical in every icon and only the seeds at its mouth change colour, in that species' seed_colour; the check proves that colour is also present in the species' own ripe frame, which is what makes an inventory row teach the player which seed it is. pouch_cap mirrors the flask's cap: a seed pouch is a container of the same size, and a spent one is a state the farm says no about."
  },
  "characters": [
    { "name": "walk_${FRAMES}f_${SW}x${SH}", "dir": "characters", "anim": "walk", "frames": ${FRAMES}, "rows": ${#ROWS[@]},
      "row_dir": ${row_json}, "frame_px": [${CELL}, ${CELL}], "frame": "walk 0..5, one row per facing",
      "row_note": "row index comes from row_dir order; code maps a movement direction to a name, never to a number",
      "note": "left is mirrored from right in the art only, so the code never flips twice" },
    { "name": "work_${WF}f_${WSW}x${WSH}", "dir": "characters", "anim": "work", "frames": ${WF}, "rows": ${#ROWS[@]},
      "row_dir": ${row_json}, "frame_px": [${CELL}, ${CELL}], "frame": "work 0..2: wind-up, strike, settle - the one-shot a landed verb plays",
      "row_note": "same rows and same cell as the walk sheet, so the facing the figure works in is the facing it was standing in",
      "note": "the lamp stays in the near hand exactly where the walk sheet holds it; the working arm is the other one, so the two sheets read as the same worker. One shot per verb, then the walk sheet takes over again - the pose answers an action, it is not a state the figure sits in" }
  ],
  "light": { "texture": "light_glow_128x128", "tint": "lantern_amber" },
  "fx": [ "light_glow_128x128", "cursor_32x32" ],
  "ui": { "panel": "hud_panel_480x96", "px": [480, 96],
    "inv_panel": "inv_panel_216x100", "inv_px": [216, 100],
    "overlay": "inv_overlay_216x264", "overlay_px": [216, 264],
    "hint_panels": { "harvest_gold": "hint_panel_harvest_gold_216x100", "rust_red": "hint_panel_rust_red_216x100" },
    "hint_px": [216, 100],
    "hand_ring": "hand_ring_24x24", "hand_px": [24, 24],
    "frame": "plates for the readout, the inventory (always-on panel and the opened overlay), and the affordance hint; px is the size each was drawn at, and the game draws them at 1:1 only",
    "note": "the text plate is opaque ink so the canvas grade cannot dim the readout with the field behind it; sized from the measured label metrics for the four lines the readout can print, including the refusal line, so it is never stretched and never clips a line" }
}
JSON

echo "=== files ==="
find "$SB" -type f | sort
# ---------- byte-stable output ----------
# Drawing is reproducible now, but this ImageMagick writes a time-stamped ancillary
# chunk into a PNG it composes from several inputs, so two runs produced the same
# pixels in different bytes (`palette/master_palette_1280x40.png` was the one that
# changed) and `tools/sync_assets.sh` showed art as rewritten on every sync. `all`
# drops the ancillary chunks; after this, `cmp` on a synced file proves the generator
# is the source of truth instead of the clock.
find "$SB" -name '*.png' -exec magick mogrify -define png:exclude-chunks=all {} +
# The manifest is code, so the generator's own output has to satisfy it before
# anything downstream does: every name it lists must exist, and a filename that
# claims a size must match the pixels. This is the same assertion asset_kit.gd
# makes at load time; failing here means the failure is not paid at runtime.
echo "=== manifest vs files ==="
python3 - "$SB/manifest.json" <<'PY'
import json, os, re, subprocess, sys

root = os.path.dirname(sys.argv[1])
manifest = json.load(open(sys.argv[1]))
bad = []

def check(sub, name):
    path = os.path.join(root, sub, name + ".png")
    if not os.path.exists(path):
        bad.append("missing file: %s/%s" % (sub, name))
        return None
    out = subprocess.run(["magick", "identify", "-format", "%w %h %[mean]", path],
                        capture_output=True, text=True)
    width, height, mean = (v for v in out.stdout.split())
    width, height = int(width), int(height)
    if float(mean) <= 0.0:
        # Existence is not enough: the script runs without `set -e`, so a rejected
        # magick flag leaves the freshly made transparent canvas behind, and a
        # declared tile that draws nothing would otherwise surface as a hole in
        # the render instead of a failed generator.
        bad.append("blank art: %s/%s" % (sub, name))
    claim = re.search(r"_(\d+)x(\d+)$", name)
    if claim and (int(claim.group(1)) != width or int(claim.group(2)) != height):
        bad.append("name lies: %s claims %sx%s, is %dx%d" % (name, claim.group(1), claim.group(2), width, height))
    return width, height

for layer in manifest["layers"]:
    for tile in layer.get("tiles", []):
        check(layer["dir"], tile)
    for sheet in layer.get("sets", []):
        size = check(layer["dir"], sheet)
        if size:
            fw, fh = layer["frame_px"]
            if size[0] != layer["frames"] * fw or size[1] != fh:
                bad.append("crop sheet frame math: %s" % sheet)
for character in manifest["characters"]:
    size = check(character["dir"], character["name"])
    if size:
        fw, fh = character["frame_px"]
        if size[0] != character["frames"] * fw or size[1] != character["rows"] * fh:
            bad.append("character sheet frame math: %s" % character["name"])
for name in manifest["fx"]:
    check("fx", name)
check("ui", manifest["ui"]["panel"])
# The rest of the ui plates are checked after `colours()` exists, because the
# hint plates get a colour claim checked against their own pixels as well as an
# existence one.
ui_cfg = manifest["ui"]
for extra in ("inv_panel", "hand_ring", "overlay"):
    check("ui", ui_cfg[extra])
for plate_name in ui_cfg["hint_panels"].values():
    check("ui", plate_name)

def colours(sub, name, box=None):
    # The same histogram the renderer would produce: the file's own pixels. `box`
    # crops one frame out of a sheet so a claim about "the ripe frame" is about
    # those pixels and not about the whole sheet.
    path = os.path.join(root, sub, name + ".png")
    args = ["magick", path]
    if box:
        args += ["-crop", box, "+repage"]
    # Transparent pixels print as `#00000000`, which the hex pattern reads as
    # black and no tile in this project draws, and this build does not honour
    # `histogram:ignore-transparent`. Flattening onto a colour the palette
    # does not have and dropping that one value keeps the histogram about the
    # pixels the renderer would actually paint.
    args += ["-background", "#ff00ff", "-flatten", "-depth", "8",
             "-format", "%c", "histogram:info:-"]
    out = subprocess.run(args, capture_output=True, text=True)
    return {value for value in re.findall(r"#([0-9A-Fa-f]{6})", out.stdout)
            if value.upper() != "FF00FF"}

# Palette hex values as the histogram prints them: `#` stripped, upper case, so
# the wood's art can be compared with the palette pixel for pixel.
colours_by_name = {value.upper().lstrip("#"): key for key, value in manifest["colors"].items()}
crops_layer = None
for layer in manifest["layers"]:
    if layer["name"] == "crops":
        crops_layer = layer
seeds = manifest["seeds"]
frames = int(crops_layer["frames"])
fw, fh = [int(v) for v in crops_layer["frame_px"]]
species = crops_layer["species"]
if len(seeds["hand_keys"]) != len(species):
    bad.append("hand_keys does not have one key per species")
if not isinstance(seeds.get("pouch_cap"), int) or seeds["pouch_cap"] <= 0:
    # The pouch is the other half of the rule that sowing costs something: a
    # missing or zero cap means the code's `pouch_cap` assertion fires at load
    # and nothing in the manifest told us.
    bad.append("seeds.pouch_cap must be a positive integer")
for spec in species:
    if not isinstance(spec.get("stock"), int) or spec["stock"] < 0:
        bad.append("species has no usable stock count: %s" % spec["id"])
wild_kinds = [spec["id"] for spec in species if spec.get("wild") is True]
if len(wild_kinds) < 2:
    # The wood is a place the player can DO something in, and that needs a
    # standing crop of more than one kind: a single species stamped across a
    # wood reads as a crop row, and `CropField.plant_wild` picks kinds from
    # exactly this list, so a manifest that stops marking any species wild
    # empties the wood rather than changing it.
    bad.append("fewer than two species are marked wild: %s" % ",".join(wild_kinds))

for spec in species:
    icon = "seed_%s_16x16" % spec["id"]
    if check(seeds["dir"], icon):
        icon_colours = colours(seeds["dir"], icon)
        colour_name = spec["seed_colour"]
        # the histogram prints bare hex digits (`#D7CDB4FF` for a pixel), so the
        # palette value's leading `#` has to go before the comparison or every
        # icon fails it.
        hexvalue = manifest["colors"][colour_name].upper().lstrip("#")
        if hexvalue not in icon_colours:
            bad.append("seed sack has no %s pixels: %s" % (colour_name, icon))
        ripe = colours("crops", spec["set"], "%dx%d+%d+0" % (fw, fh, fw * (frames - 1)))
        if hexvalue not in ripe:
            bad.append("seed colour is not in the species' own ripe frame: %s" % spec["id"])

# --- the affordance plates: keyed by a colour, sized by the manifest ----------
# The game picks a hint plate with the same palette name it uses to tint the
# aim cursor, so the key has to be a colour that exists and the plate has to
# draw that colour: two plates that come back the same pixels cannot answer
# "will this key work" differently. A plate's declared `px` is also compared
# with its own filename here, because the loader asserts the same claim later
# and a mismatch is a clipped line of text in a capture, not an error.
def declared_px(name, declared):
    claim = re.search(r"_(\d+)x(\d+)$", name)
    if (not claim or int(declared[0]) != int(claim.group(1))
            or int(declared[1]) != int(claim.group(2))):
        bad.append("manifest px disagrees with the plate's own name: %s" % name)

for tint, plate_name in ui_cfg["hint_panels"].items():
    if tint not in manifest["colors"]:
        bad.append("hint plate is keyed by a colour the palette does not have: %s" % tint)
        continue
    hexvalue = manifest["colors"][tint].upper().lstrip("#")
    if hexvalue not in colours("ui", plate_name):
        bad.append("hint plate does not draw the colour it is keyed by: %s" % plate_name)
for name, key in (("panel", "px"), ("inv_panel", "inv_px"), ("hand_ring", "hand_px")):
    declared_px(ui_cfg[name], ui_cfg[key])
for plate_name in ui_cfg["hint_panels"].values():
    declared_px(plate_name, ui_cfg["hint_px"])

# ---------- the wood's art is palette-exact, and it fills its cell ----------
# A wood is the largest single mass on screen, so it is the one place where a
# stray antialiased edge would put a colour on screen that nothing else in the
# game draws. This check is scoped to the five tiles this pass authored: the
# fence posts, the shore tiles, water_deep and the monolith were authored before
# the rule, and several of those are off-palette today, so widening it here
# would fail on work this pass did not do. Fixing those tiles is the honest
# way to widen the rule.
# A wall tile also has to fill its own cell: a hedge is stamped as a length of
# boundary, and a tree canopy that stops short of the middle of its art reads
# as a pole with a top on it. Rows 16..30 of the first row band are checked;
# row 31 is exempt, because that is where the foot of a wall meets the ground.
def empty_rows(sub, name):
    path = os.path.join(root, sub, name + ".png")
    blank = []
    for y in range(16, 31):
        out = subprocess.run(
            ["magick", path, "-crop", "32x1+0+%d" % y, "+repage",
             "-format", "%[mean]", "info:"], capture_output=True, text=True)
        try:
            # A fully transparent row has no opaque pixel to average, so there
            # is no number above the threshold: "nothing drawn".
            opaque = float(out.stdout.strip()) > 0.02
        except ValueError:
            opaque = False
        if not opaque:
            blank.append(y)
    return blank


for sub, name in (("tiles", "hedge"), ("tiles", "tree_dark_32x64"),
                  ("tiles", "tree_bare_32x64")):
    blank = empty_rows(sub, name)
    if blank:
        bad.append("%s draws nothing across rows %s of its cell"
                   % (name, ",".join(str(y) for y in blank)))

for sub, name in (("tiles", "leaf_litter"), ("tiles", "leaf_litter_2"),
                  ("tiles", "tree_dark_32x64"), ("tiles", "tree_bare_32x64"),
                  ("tiles", "hedge")):
    palette_off = [c for c in colours(sub, name) if c.upper() not in colours_by_name]
    if palette_off:
        bad.append("wood art draws colours outside the palette: %s (%s)"
                   % (name, ",".join(sorted(palette_off))))
for name in ("leaf_litter", "leaf_litter_2"):
    # A floor with one colour in it is a flat sheet, not leaf litter. The floor
    # is now 6 colours at least: the grass base and its shadow patches plus the
    # timber ramp's two lit tones, and one of the rust_red or leaf_fresh leaf
    # marks. A generator bug that drops the `leaf_marks` pass leaves only the
    # base, the shadow and the speckle in the tile, which is caught here.
    if len(colours("tiles", name)) < 6:
        bad.append("leaf litter has no leaf marks: %s" % name)

if bad:
    print("\n".join(bad))
    sys.exit(1)
print("manifest names match every file")
PY
check_rc=$?
# The script has no `set -e`, and the manifest check is not the last command, so
# a failed check used to be visible only in stderr while the exit code said fine.
if [ "$check_rc" -ne 0 ]; then
  echo "manifest check FAILED (rc=$check_rc): the art does not satisfy the manifest"
  exit 1
fi
echo "=== palette colours: $(wc -l < "$SB/palette/palette.hex.txt") ==="

