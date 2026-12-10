class_name CropField
extends Node2D
## Growth is data, not separate sprites: one sheet per crop, six stages, stage =
## frame index. Plants are pooled Sprite2D with their base on the bed cell, so they
## Y-sort with the player instead of floating above a tile layer.
##
## The field is a simulation the player tends, and two rules decide whether a plant
## advances at all: it grows only while its species is awake (day species by day,
## night species after the grade comes in) and only after it has been watered for
## that stage. Everything the verbs do is bookkeeping on parallel arrays; no sprite
## is allocated after the first sow and none is freed, they return to the idle stack.
##
## Rules live in the public verbs (`sow`, `water`, `harvest`, `uproot`). The
## authored beds are planted through `_plant`, which is rule-free on purpose: that
## field was sown in some past season, and a render captured at night would
## otherwise be forbidden from showing any crops at all.

const FRAME_PX := Vector2i(32, 48) # matches *_6stage_192x48.png
const MAX_PLANTS := 320
const DROP_MAX := 12 # harvested heads left on the plot for a moment
const DROP_SECONDS := 2.5 # then the sprite goes back to the pool
const WATER_HEAD_START := 0.34 # a watered plant starts moving sooner

var kit: AssetKit
var frames := 6
var species: Array[Dictionary] = [] # id, set, phase, stage_seconds, yield
var cycle: DayNight = null # the clock decides which species is awake
var basket: Dictionary = {} # item or species name -> count

var _spans: PackedFloat32Array = PackedFloat32Array() # kind -> seconds per stage
var _night_kind: PackedByteArray = PackedByteArray() # kind -> only grows in the dark
var _item_frame: Dictionary = {} # item name -> frame in the harvest sheet
var _items_sheet: Texture2D = null
# The seed store, one count per species index: sowing costs a seed, so running
# out is a thing the farm can say no about. It starts from each species' manifest
# `stock`, which is deliberately less than the number of planted cells.
var stock: PackedInt32Array = PackedInt32Array()
# The pouch cap is the manifest's, and a pouch of three mirrors the flask of three:
# two small containers the player has to spend, and both say what they cost.
var pouch_cap := 0
var _plants: Array[Sprite2D] = []
var _idle: Array[Sprite2D] = [] # recycled sprites, hidden, kept out of the arrays
var _cells: PackedInt32Array = PackedInt32Array() # Grid.index of each plant's cell
var _stage: PackedInt32Array = PackedInt32Array()
var _kind: PackedInt32Array = PackedInt32Array()
# Which place each plant stands in. Every map is authored in its own 0-based
# grid, so (4,12) is a bed in the paddock and a cell between the trees in the
# wood: a cell number cannot say where a plant is on its own. A plant that is
# not in the place the player is standing in is not standing there at all - it
# must not be aimed at, watered, grown, harvested or counted. The sprites are
# children of this node, so switching their `visible` per record is what keeps
# a border crossing free of pool churn.
var _map_of: Array[String] = []
var _home := "" # the place the game is currently standing in
var _timers: PackedFloat32Array = PackedFloat32Array()
var _thirst: PackedByteArray = PackedByteArray() # 1 = this stage still wants water
var _by_stage: PackedInt32Array = PackedInt32Array()
var _drops: Array[Sprite2D] = []
var _drop_life: PackedFloat32Array = PackedFloat32Array()
var _drop_next := 0

var thirsty_count := 0 # stalled because nobody has watered them
var asleep_count := 0 # stalled because the sky is wrong for them


func build(asset_kit: AssetKit, bed_list: Array, clock: DayNight) -> void:
	kit = asset_kit
	cycle = clock
	var crops := _layer_config("crops")
	assert(not crops.is_empty(), "crops layer missing from the manifest")
	assert(int(crops["frames"]) > 1, "crops need more than one growth stage")
	assert(int(crops["frame_px"][0]) == FRAME_PX.x
		and int(crops["frame_px"][1]) == FRAME_PX.y, "FRAME_PX disagrees with the manifest")
	# The species table drives everything, not the sheet dictionary: the harvest
	# layer's items sheet would otherwise be read here as a sixth crop with three
	# frames of 32px art and no growth cycle.
	for entry in Array(crops.get("species", [])):
		var spec: Dictionary = entry
		assert(kit.crop_sheets.has(String(spec["set"])),
			"species names a sheet the manifest does not build: " + String(spec["id"]))
		assert(float(spec["stage_seconds"]) > 0.0, "stage_seconds must be positive")
		assert(not Array(spec["yield"]).is_empty(),
			"species cannot be harvested with an empty yield list: " + String(spec["id"]))
		# The day trio shares one 18s cadence on purpose: those are the numbers
		# the placeholder field was captured with, so a beds capture still diffs to
		# zero against the previous run. Per-crop timings are a later tuning pass.
		_spans.append(float(spec["stage_seconds"]))
		_night_kind.append(1 if String(spec["phase"]) == "night" else 0)
		stock.append(maxi(0, int(spec.get("stock", 0))))
		species.append(spec)
	assert(not species.is_empty(), "no species in the crops layer")
	assert(_spans.size() == species.size() and _night_kind.size() == species.size(),
		"species tables out of step")
	# The seed store is the other half of that table, and the manifest's `seeds`
	# section is what says how many seed keys there are and how big a pouch is:
	# the inventory panel, FarmWork's number keys and this table read those same
	# numbers, so a species added to the crops layer without a stock line, a sack
	# icon or a key fails here rather than showing up as an empty HUD row.
	var seeds: Dictionary = kit.manifest.get("seeds", {})
	assert(not seeds.is_empty(), "seeds section missing from the manifest")
	assert(seeds.has("pouch_cap") and seeds.has("hand_keys") and seeds.has("icon"),
		"the seeds section needs icon, pouch_cap and hand_keys")
	pouch_cap = int(seeds["pouch_cap"])
	assert(pouch_cap > 0, "a pouch has to hold at least one seed")
	assert(String(seeds["hand_keys"]).length() == species.size(),
		"hand_keys needs one seed key per species")
	assert(stock.size() == species.size(),
		"every species needs a stock count")
	_by_stage.resize(frames)
	_build_items()
	for bed in bed_list:
		var kind: int = _kind_by_sheet(String(bed["crop"]))
		if kind < 0:
			continue
		# A bed belongs to the place that drew it. `main.gd` collects the beds of
		# every map, and each entry names the map it came from, because a bed
		# at (4,12) in the paddock and a bed at (4,12) somewhere else are two
		# different pieces of ground.
		var owner := String(bed.get("map", ""))
		assert(not owner.is_empty(), "a bed names no map it belongs to")
		for cell in Grid.cells(bed["rect"]):
			# The authored field is already under cultivation: its plants arrive
			# watered, on staggered timers, so the beds look mid-season on frame
			# one. A plant the player sows has to be watered first.
			_plant(cell, kind, true, 0, owner)
	_build_drops()


# The wood's stand, in one call, from the cells GameWorld author'd. Like the
# beds this bypasses the sowing rules, but for a different reason: the beds
# bypass them because that field was sown in some past season, and these were
# never sown at all. No seed leaves the store, because a wild plant is not
# something the player spent a seed on - it is where the store's seeds come
# FROM, which is what `gather` gives back.
func plant_wild(cells: Array, map_id: String = "") -> void:
	var owner := map_id
	if owner.is_empty():
		owner = _home
	var kinds: Array[int] = []
	for index in species.size():
		if bool(species[index].get("wild", false)):
			kinds.append(index)
	assert(not kinds.is_empty(), "wild cells were authored but no species is wild")
	for cell in cells:
		# The cell's index picks both the kind and the stage, so the same wood
		# is the same stand of plants in every run and a change to the wood's
		# layout shows up as a change in the render rather than a shuffle. Most
		# of the stand has set seed: a player who walks up the road with the
		# gather key in hand should find something to use it on, and one row
		# in three short of ripe is what says the stand is alive, not parked.
		var pick: int = Grid.index(cell)
		var kind: int = kinds[pick % kinds.size()]
		var stage: int = frames - 1 if pick % 3 != 1 else frames - 2
		_plant(cell, kind, true, stage, owner)


func species_count() -> int:
	return species.size()


func species_id(index: int) -> String:
	if index < 0 or index >= species.size():
		return "<none>"
	return String(species[index]["id"])


func species_phase(index: int) -> String:
	if index < 0 or index >= species.size():
		return ""
	return String(species[index]["phase"])


func is_night_kind(index: int) -> bool:
	if index < 0 or index >= _night_kind.size():
		return false
	return _night_kind[index] == 1


func is_wild_kind(index: int) -> bool:
	# The manifest says which species grow themselves in the wood, and this is
	# the one question FarmWork has to ask to know whether the plant under the
	# cursor is a crop (sow/water/reap/uproot) or a standing seed-set (gather).
	# Answered from the manifest so a species' home is not a list of ids in code.
	if index < 0 or index >= species.size():
		return false
	return bool(species[index].get("wild", false))


# ---------- the seed store: sowing costs something ----------
# This is the half of the farm that makes it interactive: a verb that plants
# has to spend a seed, so the player can run out, and the counts here are what
# the inventory panel shows. The store is separate from what the beds were
# authored with (`GameWorld` plants through the rule-free `_plant`), so a
# full field still leaves the player a smaller number of seeds to earn.
# `give_seed` is the hook the later seed-collecting pass will call when a
# crop is reaped; taking reaped seed back into the store is deliberately not
# done in this pass, so nothing here quietly grows the store on its own.
func stock_of(kind: int) -> int:
	if kind < 0 or kind >= stock.size():
		return 0
	return int(stock[kind])


func take_seed(kind: int) -> bool:
	# One seed out of the store and into the pouch. Returns false when there is
	# none left, which is the state the "no seed left" hint is allowed to say.
	if kind < 0 or kind >= stock.size() or int(stock[kind]) <= 0:
		return false
	stock[kind] = int(stock[kind]) - 1
	return true


func give_seed(kind: int) -> bool:
	if kind < 0 or kind >= stock.size():
		return false
	stock[kind] = int(stock[kind]) + 1
	return true


func store_total() -> int:
	var total := 0
	for kind in stock.size():
		total += int(stock[kind])
	return total


func basket_count() -> int:
	# The basket is a bag of names; the HUD only needs to know how many things
	# are in it, and a count is cheaper than handing out the Dictionary.
	var total := 0
	for key in basket:
		total += int(basket[key])
	return total


func yield_names() -> PackedStringArray:
	# Every name a harvest can put in the basket, read the way `_take_yield`
	# reads it: an option of "self" is the species' own head, any other option
	# is an item name. The inventory overlay sizes its basket section against
	# this list, so the row count is answered from the manifest rather than
	# typed into the UI - a species the manifest grows a new yield for moves
	# the claim here first, instead of writing a row past the plate in a capture.
	var names: PackedStringArray = []
	for index in species.size():
		for option in species[index]["yield"]:
			var entry_name := species_id(index) if String(option) == "self" else String(option)
			if not names.has(entry_name):
				names.append(entry_name)
	return names


func _basket_note(name: String) -> void:
	# The basket is the record that a harvest happened; the names come from the
	# manifest's yield list, never from anything the verb invents.
	basket[name] = int(basket.get(name, 0)) + 1


func has_item(name: String) -> bool:
	# The basket and the self-check both need to know that a yield name the
	# manifest mentions really has art behind it.
	return _item_frame.has(name)


func plant_count() -> int:
	# The stage/agent tables count one place at a time (see `bind_map`), so a
	# map that stopped being planted shows up in the BENCH line instead of hiding
	# in a total the player can no longer see.
	var n := 0
	for index in _stage.size():
		if _map_of[index] == _home:
			n += 1
	return n


func stage_counts() -> PackedInt32Array:
	# The stage table is kept for the place the player is in (see `bind_map`
	# and `_plant`), which is what lets the BENCH line print `stage=` for one
	# screen without walking every record on every frame.
	return _by_stage


func bind_map(map_id: String) -> void:
	# Called by `GameWorld` when the place changes - at startup and under the
	# dark of every border crossing. Every plant record knows its own home, so
	# this is one pass that shows the stand of the new place and hides the
	# old one's, and rebuilds the per-stage table the counters read. Nodes are
	# reused: a crossing moves visibility, never the pool.
	if map_id == _home:
		return
	_home = map_id
	_by_stage.fill(0)
	for index in _stage.size():
		var here := _map_of[index] == _home
		var sprite: Sprite2D = _plants[index]
		sprite.visible = here
		if here:
			_by_stage[_stage[index]] += 1


func index_at(cell: Vector2i) -> int:
	# Local cells repeat between maps, so the record has to match on the place
	# as well as the number: the wood's (4,12) must never answer a verb aimed
	# at the paddock's (4,12).
	var wanted := Grid.index(cell)
	for index in _cells.size():
		if _cells[index] == wanted and _map_of[index] == _home:
			return index
	return -1


func can_sow(kind: int) -> bool:
	# The rule FarmWork enforces when the player presses the key, exposed so the
	# refusal can name the reason and the HUD can list which seeds are legal right
	# now. The authored field bypasses this because it was planted in the past.
	if kind < 0 or kind >= species.size():
		return false
	return is_night_kind(kind) == cycle.is_dark()


func sow(cell: Vector2i, kind: int) -> bool:
	if not can_sow(kind) or index_at(cell) >= 0:
		return false
	return _plant(cell, kind, false)


func water(index: int) -> bool:
	if not _alive(index) or not awake(index) or ripe(index):
		return false
	_thirst[index] = 0
	# Crediting the timer is what makes watering read as work instead of a toll
	# gate: the stage still needs its full span, it just starts closer.
	var span := _spans[_kind[index]]
	_timers[index] = minf(_timers[index] + span * WATER_HEAD_START, span - 0.5)
	return true


func harvest(index: int) -> Dictionary:
	# Returns what came up in the hand, or an empty Dictionary when there was
	# nothing to take. The caller never guesses the yield: the manifest says.
	if not ripe(index) or not awake(index):
		return {}
	var kind: int = _kind[index]
	var cell := Grid.cell_from_index(_cells[index])
	var taken := _take_yield(kind, cell)
	_basket_note(String(taken["name"]))
	_drop(taken, cell)
	_remove(index)
	return taken


func gather(index: int) -> Dictionary:
	# Take the seed and leave the plant. `harvest` pulls the whole plant and puts
	# its head in the basket; this is the other half of what a ripe plant is
	# for, and it is the hook the deferred seed-collecting pass was written
	# against: the seed goes back into the store through `give_seed`, so the
	# store's rules are the only place a seed can be invented. The head comes
	# off, so the plant drops to the stage before ripe and needs water again
	# before it will set seed a second time.
	if not ripe(index) or not awake(index):
		return {}
	var kind: int = _kind[index]
	if not give_seed(kind):
		return {}
	_dropped_stage(index)
	return { "name": species_id(kind), "seed": 1 }


func _dropped_stage(index: int) -> void:
	if not _alive(index):
		return
	# The same bookkeeping the growth loop and `force_ripe` do: `_by_stage` and
	# the sprite frame move together with the record, or the HUD's stage counts
	# and the picture disagree about what is growing.
	var from: int = _stage[index]
	_by_stage[from] -= 1
	var to: int = maxi(0, frames - 2)
	_stage[index] = to
	_by_stage[to] += 1
	_thirst[index] = 1
	_timers[index] = 0.0
	_plants[index].frame = to


func uproot(index: int) -> bool:
	if not _alive(index):
		return false
	_remove(index)
	return true


func ripe(index: int) -> bool:
	return _alive(index) and _stage[index] >= frames - 1


func needs_water(index: int) -> bool:
	return _alive(index) and _thirst[index] != 0 and _stage[index] < frames - 1


func awake(index: int) -> bool:
	if not _alive(index):
		return false
	# One threshold for the whole game: DayNight.is_dark(), derived from the same
	# number the lantern pool ramps by, so "when does a night crop grow" and
	# "when does a lantern come on" cannot disagree.
	return is_night_kind(_kind[index]) == cycle.is_dark()


func stage_of(index: int) -> int:
	return _stage[index] if _alive(index) else -1


func kind_of(index: int) -> int:
	return _kind[index] if _alive(index) else -1


# A record index is valid only below the plant count; every predicate in this
# file answers that first so a verb aimed at nothing returns false instead of
# reading past the end of a parallel array.
func _alive(index: int) -> bool:
	return index >= 0 and index < _stage.size()


func force_ripe(index: int) -> void:
	# Self-check only: walk a plant to harvest-ready without waiting out five
	# stages. The bookkeeping that could drift (_by_stage, the sprite frame) is
	# done here exactly as the growth loop does it.
	if not _alive(index) or _stage[index] >= frames - 1:
		return
	_by_stage[_stage[index]] -= 1
	_stage[index] = frames - 1
	_thirst[index] = 0
	_by_stage[frames - 1] += 1
	_plants[index].frame = frames - 1


# `cell` is the cell the feet stand on; `start_stage` lets a plant arrive part-
# grown. The beds arrive at stage 0 (they were sown this session, and a field
# caught mid-season is what the staggered timers show); the wood's stand arrives
# established, because nobody sowed those and they have already set seed.
func _plant(cell: Vector2i, kind: int, pre_watered: bool, start_stage: int = 0, map_id: String = "") -> bool:
	var owner := map_id
	if owner.is_empty():
		# A plant with no place named is one the player just put in the ground
		# they are standing in, which is the only place a verb can reach.
		owner = _home
	assert(not owner.is_empty(), "a plant is being put nowhere")
	if _plants.size() >= MAX_PLANTS:
		push_warning("plant pool exhausted; density needs a bigger pool")
		return false
	var sprite := _take_sprite()
	if sprite.get_parent() == null:
		# A recycled sprite is still a child of this node, hidden: re-parenting
		# it would be an ERROR in the log, and the pool exists precisely so that
		# no node work happens after the first sows.
		add_child(sprite)
	sprite.texture = kit.crop_sheets[String(species[kind]["set"])]
	sprite.hframes = frames
	sprite.vframes = 1
	# 48px art with its base at the art's bottom edge: half a frame up lands that
	# edge on the cell floor, which is also the Y-sort key.
	sprite.offset = Vector2(0, -FRAME_PX.y * 0.5)
	sprite.position = Grid.feet_px(cell)
	sprite.rotation = 0.0
	sprite.modulate = Color(1, 1, 1)
	# A plant in another place is not on this screen: hide it at the record,
	# which is what `bind_map` below also does in one pass, so neither path
	# can leave the other's plants visible.
	sprite.visible = owner == _home
	_plants.append(sprite)
	var stage: int = clampi(start_stage, 0, frames - 1)
	_cells.append(Grid.index(cell))
	_map_of.append(owner)
	_stage.append(stage)
	_kind.append(kind)
	# The sprite's frame index *is* the growth stage (see this file's header), so
	# a plant that arrives part-grown has to be drawn part-grown from the start.
	_plants[_plants.size() - 1].frame = stage
	# staggered start times: a field that germinates in lockstep looks mechanical
	_timers.append(0.0 if not pre_watered else randf() * _spans[kind])
	_thirst.append(0 if pre_watered else 1)
	if owner == _home:
		# The stage table counts the place the player is in, so the BENCH line's
		# `stage=` cannot be a total that mixes two screens.
		_by_stage[stage] += 1
	return true


func _take_sprite() -> Sprite2D:
	# Recycling instead of allocating: the pool is a stack of hidden sprites, so
	# the only allocations are the first few sows of a session.
	if _idle.is_empty():
		return Sprite2D.new()
	return _idle.pop_back()


func _remove(index: int) -> void:
	if not _alive(index):
		return
	if _map_of[index] == _home:
		_by_stage[_stage[index]] -= 1
	var sprite: Sprite2D = _plants[index]
	sprite.visible = false
	_idle.append(sprite)
	# Swapping the last record into the removed slot keeps every parallel array
	# consistent in one step; record order is invisible here because each one
	# carries its own cell. `Packed*Array` has no `pop_back()` in this build, so
	# the trim after the copy is `remove_at(last)`.
	var last := _stage.size() - 1
	if index != last:
		_cells[index] = _cells[last]
		_map_of[index] = _map_of[last]
		_stage[index] = _stage[last]
		_kind[index] = _kind[last]
		_timers[index] = _timers[last]
		_thirst[index] = _thirst[last]
	_plants[index] = _plants[last]
	_plants.remove_at(last)
	_cells.remove_at(last)
	_map_of.remove_at(last)
	_stage.remove_at(last)
	_kind.remove_at(last)
	_timers.remove_at(last)
	_thirst.remove_at(last)


func _take_yield(kind: int, cell: Vector2i) -> Dictionary:
	var options: Array = Array(species[kind]["yield"])
	# A whole plot of one night crop comes up holding a mix, chosen by the cell
	# so the same plot always gives the same thing and a screenshot diff still
	# means what it says.
	var pick := String(options[_hash(cell.x, cell.y) % options.size()])
	if pick == "self":
		# A day crop yields itself: no extra art, the head that was cut.
		return {"self": true, "sheet": String(species[kind]["set"]),
			"frame": frames - 1, "name": species_id(kind)}
	return {"self": false, "sheet": "", "frame": int(_item_frame.get(pick, 0)), "name": pick}


func _build_items() -> void:
	var harvest := _layer_config("harvest")
	assert(not harvest.is_empty(), "the manifest declares no harvest items layer")
	var names: Array = Array(harvest["items"])
	var sets: Array = Array(harvest["sets"])
	assert(sets.size() == 1, "the harvest layer needs exactly one items sheet")
	assert(kit.crop_sheets.has(String(sets[0])), "items sheet missing: " + String(sets[0]))
	_items_sheet = kit.crop_sheets[String(sets[0])]
	assert(_items_sheet.get_width() == int(harvest["frames"]) * int(harvest["frame_px"][0]),
		"items sheet geometry disagrees with the manifest")
	for index in names.size():
		_item_frame[String(names[index])] = index
	# A yield name with no frame is a manifest that disagrees with itself, and
	# that has to fail here rather than put an invisible object in the basket.
	for entry in species:
		for option in Array(entry["yield"]):
			if String(option) == "self":
				continue
			assert(_item_frame.has(String(option)),
				"species yield names an item the harvest layer does not have: "
				+ String(option))


func _build_drops() -> void:
	# The cut head lying on the plot is the feedback that a harvest happened. Pooled
	# sprites with a timer, never a node created mid-run.
	for index in DROP_MAX:
		var sprite := Sprite2D.new()
		sprite.visible = false
		add_child(sprite)
		_drops.append(sprite)
		_drop_life.append(0.0)


func _drop(taken: Dictionary, cell: Vector2i) -> void:
	if _drops.is_empty():
		return
	var index := _drop_next
	_drop_next = (_drop_next + 1) % _drops.size()
	var sprite: Sprite2D = _drops[index]
	if bool(taken["self"]):
		sprite.texture = kit.crop_sheets[String(taken["sheet"])]
		sprite.hframes = frames
		sprite.vframes = 1
		sprite.frame = int(taken["frame"])
		# laid down, not standing: a cut head lies on the ground it came from
		sprite.rotation = PI * 0.5
	else:
		sprite.texture = _items_sheet
		sprite.hframes = _item_frame.size()
		sprite.vframes = 1
		sprite.frame = int(taken["frame"])
		sprite.rotation = 0.0
	# On the cell the plant stood on, so it shares that sort line.
	sprite.position = Grid.feet_px(cell) - Vector2(0, 6)
	sprite.modulate = Color(1, 1, 1)
	sprite.visible = true
	_drop_life[index] = DROP_SECONDS


func _process(delta: float) -> void:
	thirsty_count = 0
	asleep_count = 0
	var night := cycle.is_dark()
	for index in _stage.size():
		var stage: int = _stage[index]
		if stage >= frames - 1:
			continue # harvest-ready until picked
		# A plant on the other side of the border is not under this sky either:
		# it keeps the stage it reached, exactly as a sleeping one does, and is
	# not counted thirsty or asleep in a screen where it cannot be seen.
		if _map_of[index] != _home:
			continue
		var kind: int = _kind[index]
		# A day crop is asleep after dark and a night crop in the daylight; either
		# way the timer does not move, so a plant keeps the stage it reached
		# instead of quietly growing through the wrong sky.
		if is_night_kind(kind) != night:
			asleep_count += 1
			continue
		if _thirst[index] != 0:
			thirsty_count += 1
			continue
		_timers[index] += delta
		var span := _spans[kind]
		if _timers[index] < span:
			continue
		_timers[index] = 0.0
		_stage[index] = stage + 1
		_by_stage[stage] -= 1
		_by_stage[stage + 1] += 1
		_plants[index].frame = stage + 1
		# the next stage wants a watering again; a ripe plant does not
		_thirst[index] = 1 if stage + 1 < frames - 1 else 0
	for index in _drop_life.size():
		if _drop_life[index] <= 0.0:
			continue
		_drop_life[index] -= delta
		# fades out instead of blinking off, so the eye reads it as something
		# that was left there rather than a glitch at the moment of cutting
		var fade := clampf(_drop_life[index] / (DROP_SECONDS * 0.4), 0.0, 1.0)
		_drops[index].modulate.a = fade
		if _drop_life[index] <= 0.0:
			_drops[index].visible = false


func _hash(x: int, y: int) -> int:
	var h: int = x * 73856011 + y * 19349663
	h ^= h >> 13
	h ^= h >> 7
	return h & 0x7fffffff


func _layer_config(name: String) -> Dictionary:
	for config in kit.manifest["layers"]:
		if String(config["name"]) == name:
			return config
	return {}


func _kind_by_sheet(set_name: String) -> int:
	for index in species.size():
		if String(species[index]["set"]) == set_name:
			return index
	return -1
