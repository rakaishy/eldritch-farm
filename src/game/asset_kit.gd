class_name AssetKit
extends Resource
## Turns `assets/manifest.json` into TileSets at load time, so the manifest stays
## the single source of truth for layer order and which files belong to which
## layer. Filenames encode their geometry (`name_<w>x<h>.png`); this class is
## where that claim gets checked against the real texture size.

const MANIFEST_PATH := "res://assets/manifest.json"

var manifest: Dictionary = {}
var tile_sets: Dictionary = {}        # layer -> TileSet
var sources: Dictionary = {}          # "layer/tile" -> source_id
var tile_names: Dictionary = {}       # "layer/source_id" -> tile name, the reverse
var tile_px: Dictionary = {}          # "layer/tile" -> Vector2i art size
var crop_sheets: Dictionary = {}      # "<set name>" -> sheet Texture2D
var fx: Dictionary = {}             # fx name -> texture, names from manifest["fx"]
var actor_sheet: Texture2D = null
var actor_frames := 0
var actor_rows := 0
var actor_frame_px := Vector2i.ZERO
var actor_row_dir: Array[String] = [] # row index -> facing name
# The work pose is a second sheet over the same cell and the same rows: the
# figure answers a landed verb with it for one shot. Kept apart from the walk
# sheet's fields so the two can never be swapped by accident.
var actor_work_sheet: Texture2D = null
var actor_work_frames := 0
var light_glow: Texture2D = null
var light_tint: Color = Color(1, 1, 1) # tint comes from a palette name
var ui_panel: Texture2D = null # the readout plate; name and size from manifest["ui"]
# The two panels that make the farm interactive, and the sacks the pouch can hold.
# Like every other asset here, the names and sizes come from the manifest: the
# inventory panel is only allowed to show a seed that has an icon behind it, which
# is what makes "one row per species" a data property rather than a layout claim.
var ui_inv_panel: Texture2D = null
var ui_overlay_panel: Texture2D = null # the inventory opened whole, on Tab/I
var ui_hint_panel: Dictionary = {} # palette colour name -> plate for that answer
var ui_hand_ring: Texture2D = null # drawn over the icon the pouch is holding
var seed_icons: Dictionary = {} # species id -> sack icon


func build() -> void:
	manifest = _read_json(MANIFEST_PATH)
	var grid_cfg: Dictionary = manifest["grid"]
	assert(int(grid_cfg["tile_size"]) == Grid.TILE, "manifest tile_size != Grid.TILE")
	var cell_side := int(grid_cfg["actor_cell"])
	assert(cell_side == Grid.ACTOR_CELL.x and Grid.ACTOR_CELL.x == Grid.ACTOR_CELL.y,
		"manifest actor_cell != Grid.ACTOR_CELL")
	# The screen's extent is derived from the viewport the manifest declares, so
	# it is checked rather than trusted: the map is a whole number of tiles
	# wide and one tile deeper than the screen is tall, which is what puts
	# the last row's four pixels behind the bottom edge (see `Grid`'s note
	# on a viewport that is deliberately not tile-aligned) and what the
	# `mood/` proof image is sized against.
	var view: Array = grid_cfg["base_viewport"]
	assert(int(view[0]) == Grid.VIEW.x and int(view[1]) == Grid.VIEW.y,
		"manifest base_viewport != Grid.VIEW")
	assert(Grid.MAP_TILES.x * Grid.TILE == Grid.VIEW.x,
		"the map is not a whole number of tiles wide")
	assert(Grid.MAP_TILES.y * Grid.TILE > Grid.VIEW.y,
		"the map is shallower than the screen it is drawn on")
	for layer_value in manifest["layers"]:
		var layer: Dictionary = layer_value
		if layer.has("tiles"):
			_build_tile_set(layer)
		elif layer.has("sets"):
			_build_crop_sheets(layer)
	_build_fx()
	_build_characters()
	_build_ui()
	_build_seeds()


func _build_characters() -> void:
	# Frame counts and facing order are data: the walk sheet grew to 4 rows without
	# the animation code needing an edit, and the row an input maps to comes from
	# row_dir, never from a hardcoded index. The `anim` tag says which sheet is
	# which: the walk sheet is the resting state, the work sheet is the one-shot
	# a landed verb plays, and neither is found by counting entries.
	var work_px := Vector2i.ZERO
	for config_value in manifest["characters"]:
		var config: Dictionary = config_value
		var sheet: Texture2D = load("res://assets/%s/%s.png" % [String(config["dir"]), String(config["name"])])
		assert(sheet != null, "missing character sheet: " + String(config["name"]))
		var frames: int = int(config["frames"])
		var frame_px: Array = config["frame_px"]
		var rows: int = int(config["rows"])
		assert(sheet.get_width() == frames * int(frame_px[0]) \
			and sheet.get_height() == rows * int(frame_px[1]),
			"character sheet geometry != frames/rows * frame_px: " + String(config["name"]))
		var anim := String(config.get("anim", "walk"))
		if anim == "walk":
			actor_sheet = sheet
			actor_frames = frames
			actor_rows = rows
			actor_frame_px = Vector2i(int(frame_px[0]), int(frame_px[1]))
			actor_row_dir.clear()
			for row_value in config["row_dir"]:
				actor_row_dir.append(String(row_value))
			assert(actor_row_dir.size() == rows, "row_dir count != rows: " + String(config["name"]))
		elif anim == "work":
			actor_work_sheet = sheet
			actor_work_frames = frames
			work_px = Vector2i(int(frame_px[0]), int(frame_px[1]))
		else:
			assert(false, "unknown character anim: " + anim)
	assert(actor_sheet != null, "manifest declares no walk sheet")
	assert(actor_work_sheet != null, "manifest declares no work sheet")
	# The work sheet draws over the same cell as the walk sheet: the pose a verb
	# plays has to be the pose the figure was standing in, or the strike lands on
	# the wrong side of the body. Compared after the loop so the two entries may
	# be declared in either order.
	assert(work_px == actor_frame_px, "work sheet cell != walk sheet cell")


func palette_hex(name: String) -> String:
	# Game code names colours the way the palette names them, so a light tint or
	# a modulate stays inside the 32 colours the art was drawn with.
	var colors: Dictionary = manifest["colors"]
	assert(colors.has(name), "not a palette colour: " + name)
	return String(colors[name])


func _build_fx() -> void:
	# fx names come from the manifest too, so no asset path is hardcoded in code.
	for name_value in manifest["fx"]:
		var texture: Texture2D = load("res://assets/fx/%s.png" % String(name_value))
		assert(texture != null, "missing fx texture: " + String(name_value))
		fx[String(name_value)] = texture
	var light_cfg: Dictionary = manifest["light"]
	assert(fx.has(String(light_cfg["texture"])), "light texture is not declared in fx")
	light_glow = fx[String(light_cfg["texture"])]
	light_tint = Color.html(palette_hex(String(light_cfg["tint"])))


func tile_set_for(layer: String) -> TileSet:
	return tile_sets[layer]


func source_id(layer: String, tile: String) -> int:
	return int(sources.get("%s/%s" % [layer, tile], -1))


func tile_name(layer: String, source: int) -> String:
	# Reverse of source_id: a screenshot is easier to debug against a list of
	# "cell tile_name" than against pixels, and the name is the thing the manifest
	# and the generator both speak.
	return tile_names.get("%s/%d" % [layer, source], "<unknown>")


func art_size(layer: String, tile: String) -> Vector2i:
	return tile_px.get("%s/%s" % [layer, tile], Vector2i.ZERO)


func _build_tile_set(layer: Dictionary) -> void:
	var ts := TileSet.new()
	ts.tile_size = Vector2i(Grid.TILE, Grid.TILE)
	var name: String = String(layer["name"])
	for tile_value in layer["tiles"]:
		var tile: String = String(tile_value)
		var texture: Texture2D = load(_asset_path(layer, tile))
		if texture == null:
			push_warning("missing tile art: %s/%s" % [name, tile])
			continue
		var src := TileSetAtlasSource.new()
		src.texture = texture
		# Placeholder props are one-file PNGs, so the atlas cell IS the artwork.
		# Art taller than the grid (monolith_32x64, door_32x64) keeps its pixel
		# height and still occupies a 1x1 cell; GameWorld._stamp() does the row
		# arithmetic so the feet stay on the base cell.
		src.texture_region_size = Vector2i(texture.get_width(), texture.get_height())
		src.create_tile(Vector2i.ZERO, Vector2i.ONE)
		ts.add_source(src)
		var index: int = ts.get_source_count() - 1
		var source_id_value: int = ts.get_source_id(index)
		sources["%s/%s" % [name, tile]] = source_id_value
		tile_names["%s/%d" % [name, source_id_value]] = tile
		tile_px["%s/%s" % [name, tile]] = Vector2i(texture.get_width(), texture.get_height())
	tile_sets[name] = ts


func _build_crop_sheets(layer: Dictionary) -> void:
	for set_value in layer["sets"]:
		var set_name: String = String(set_value)
		var sheet: Texture2D = load(_asset_path(layer, set_name))
		assert(sheet != null, "missing crop sheet: " + set_name)
		var frame_px: Array = layer["frame_px"]
		var frames: int = int(layer["frames"])
		assert(sheet.get_width() == frames * int(frame_px[0]),
			"crop sheet width != frames * frame width: " + set_name)
		crop_sheets[set_name] = sheet


func _build_ui() -> void:
	# The plates the readout, the inventory and the affordance hint sit on are
	# assets like any other: declared by name and size in the manifest, so nothing
	# in `src/` hardcodes the path and the game may only ever draw a plate at the
	# size it was authored at - a stretched pixel plate is a blurred one, which is
	# the failure this whole pass is about.
	var ui_cfg: Dictionary = manifest["ui"]
	ui_panel = _load_plate(ui_cfg, "panel", "px")
	ui_inv_panel = _load_plate(ui_cfg, "inv_panel", "inv_px")
	# The overlay is the same inventory opened whole: one plate the Tab/I toggle
	# puts over the field, carrying the sacks, the pouch, the flask and the
	# basket. It is loaded here for the same reason as the rest - the name and
	# the size are the manifest's, and the game draws it at 1:1 only.
	ui_overlay_panel = _load_plate(ui_cfg, "overlay", "overlay_px")
	# Two plates for the affordance, one per answer it can give, keyed by the
	# palette name they are drawn in. That key is the same vocabulary the aim
	# cursor's brackets are tinted with, so the panel and the mark on the ground
	# cannot disagree about whether the key would work here; there is no plate
	# index to keep in step anywhere in this build.
	for tint_value in ui_cfg["hint_panels"]:
		var tint := String(tint_value)
		assert(manifest["colors"].has(tint),
			"an affordance plate is keyed by a colour the palette does not have: " + tint)
		ui_hint_panel[tint] = _load_plate(ui_cfg,
			"hint_panels.%s" % tint, "hint_px")
	ui_hand_ring = _load_plate(ui_cfg, "hand_ring", "hand_px")


func _load_plate(ui_cfg: Dictionary, key: String, px_key: String) -> Texture2D:
	# `key` may name a nested map ("hint_panels.rust_red"); `px_key` names the
	# "WxH" the manifest declares for it. Both halves get checked: the file has
	# to exist, and its pixels have to be what its name and the manifest say
	# they are, so a wrong size can never reach a capture as a clipped line of
	# text or a plate that stops where the text was going to continue.
	var name: Variant = ui_cfg
	for part in key.split("."):
		name = name[part]
	var file := String(name)
	var plate: Texture2D = load("res://assets/ui/%s.png" % file)
	assert(plate != null, "missing ui plate: " + file)
	var declared: Array = ui_cfg[px_key]
	assert(plate.get_width() == int(declared[0]) and plate.get_height() == int(declared[1]),
		"ui plate size != declared px: " + file)
	return plate


func _build_seeds() -> void:
	# A seed you can spend needs a picture, and the only honest source for which
	# seeds exist is the crops layer. `seeds.icon` is a pattern with the species
	# id in it, so a species added to the manifest gets a row in the inventory
	# panel and a number key at the same moment it gets a sack - and a species
	# with no sack fails the load instead of showing up as a blank slot.
	var seeds: Dictionary = manifest["seeds"]
	var pattern := String(seeds["icon"])
	assert(pattern.contains("<species id>"),
		"seeds.icon must name the species it draws: " + pattern)
	var frame_px: Array = seeds["frame_px"]
	for layer_value in manifest["layers"]:
		var layer: Dictionary = layer_value
		if String(layer["name"]) != "crops":
			continue
		for spec_value in layer["species"]:
			var spec: Dictionary = spec_value
			var id := String(spec["id"])
			var file := pattern.replace("<species id>", id)
			var icon: Texture2D = load("res://assets/%s/%s.png" % [String(seeds["dir"]), file])
			assert(icon != null, "missing seed icon: " + file)
			assert(icon.get_width() == int(frame_px[0]) and icon.get_height() == int(frame_px[1]),
				"seed icon size != declared frame_px: " + file)
			seed_icons[id] = icon
	var keys := String(seeds["hand_keys"])
	assert(seed_icons.size() == String(keys).length(),
		"seed icons and seed keys are out of step")


func _asset_path(layer: Dictionary, asset: String) -> String:
	return "res://assets/%s/%s.png" % [String(layer["dir"]), asset]


func _read_json(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	assert(file != null, "cannot open " + path)
	var parsed := JSON.new()
	assert(parsed.parse(file.get_as_text()) == OK, "invalid JSON in " + path)
	return parsed.data
