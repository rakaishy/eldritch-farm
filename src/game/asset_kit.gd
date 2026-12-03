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
var light_glow: Texture2D = null
var light_tint: Color = Color(1, 1, 1) # tint comes from a palette name
var ui_panel: Texture2D = null # the readout plate; name and size from manifest["ui"]


func build() -> void:
	manifest = _read_json(MANIFEST_PATH)
	var grid_cfg: Dictionary = manifest["grid"]
	assert(int(grid_cfg["tile_size"]) == Grid.TILE, "manifest tile_size != Grid.TILE")
	assert(int(grid_cfg["actor_cell"]) == Grid.ACTOR_CELL, "manifest actor_cell != Grid.ACTOR_CELL")
	for layer_value in manifest["layers"]:
		var layer: Dictionary = layer_value
		if layer.has("tiles"):
			_build_tile_set(layer)
		elif layer.has("sets"):
			_build_crop_sheets(layer)
	_build_fx()
	_build_characters()
	_build_ui()


func _build_characters() -> void:
	# Frame counts and facing order are data: the walk sheet grew to 4 rows without
	# the animation code needing an edit, and the row an input maps to comes from
	# row_dir, never from a hardcoded index.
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
		if actor_sheet == null:
			actor_sheet = sheet
			actor_frames = frames
			actor_rows = rows
			actor_frame_px = Vector2i(int(frame_px[0]), int(frame_px[1]))
			actor_row_dir.clear()
			for row_value in config["row_dir"]:
				actor_row_dir.append(String(row_value))
			assert(actor_row_dir.size() == rows, "row_dir count != rows: " + String(config["name"]))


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
	# The plate the readout sits on is an asset like any other: declared by name
	# and size in the manifest, so nothing in `src/` hardcodes the path and the
	# HUD may only ever draw it at the size it was authored at — a stretched
	# pixel plate is a blurred one, which is the failure this whole pass is about.
	var ui_cfg: Dictionary = manifest["ui"]
	ui_panel = load("res://assets/ui/%s.png" % String(ui_cfg["panel"]))
	assert(ui_panel != null, "missing ui plate: " + String(ui_cfg["panel"]))
	var declared: Array = ui_cfg["px"]
	assert(ui_panel.get_width() == int(declared[0])
		and ui_panel.get_height() == int(declared[1]),
		"ui plate size != declared px: " + String(ui_cfg["panel"]))


func _asset_path(layer: Dictionary, asset: String) -> String:
	return "res://assets/%s/%s.png" % [String(layer["dir"]), asset]


func _read_json(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	assert(file != null, "cannot open " + path)
	var parsed := JSON.new()
	assert(parsed.parse(file.get_as_text()) == OK, "invalid JSON in " + path)
	return parsed.data
