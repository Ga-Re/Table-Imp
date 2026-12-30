class_name MapTextures
extends RefCounted
## Texture source of the drawn map content (terrain, pattern shapes, paths, roofs, cave).
##
## * `MapTextures.request(src, target, method)` resolves `src.asset_id` through the Library (via
##   MapAssets) and falls back to the built-in texture `src.builtin`.
## * Built-in textures are the pictures in assets/textures/<category>/<key>.webp. They are read on a worker thread the first
##   time they are used; the returned ImageTexture shows a flat colour until then and is updated in place. A missing or
##   broken file is replaced by the generated picture (generate(): the same pixels tools/build_textures.gd wrote).
## * Any other picture in such a folder is a further texture with the key "<category>/<file name>" and shows up in the editor.
##   An optional <file name>.json next to a picture: {"en": "Moss", "de": "Moos", "tile_cells": 5, "path_width": 1,
##   "ground": "grass"} (names, size of one tile / width of the path in cells, GroundKinds key).
## * `tile_cells()` / `path_width()` resolve the size metadata (item.meta.tile_cells /
##   meta.path_width_cells, built-in defaults).
##
## Built-in keys: see BUILTIN (category terrain | pattern | path | wall | roof). Labels are English
## and translated at display time with I18n.t(MapTextures.label(key)).

const BUILTIN := {
	# ---- terrain (seamless ground, soft)
	"grass": {"label": "Grass", "category": "terrain", "gen": "ramp", "tile_cells": 5.0, "colors": ["#70834d", "#7f9457", "#899d60", "#93a569"], "f1": 0.006, "f2": 0.05, "mix": 0.45, "seed": 11},
	"dirt": {"label": "Dirt", "category": "terrain", "gen": "ramp", "tile_cells": 5.0, "colors": ["#8c6c51", "#97785a", "#9f8062", "#a98a6a"], "f1": 0.008, "f2": 0.06, "mix": 0.4, "seed": 23},
	"stone": {"label": "Rocky ground", "category": "terrain", "gen": "ramp", "tile_cells": 5.0, "colors": ["#828178", "#9d9c93", "#a8a89e", "#b4b3a9"], "f1": 0.01, "f2": 0.07, "mix": 0.4, "cracks": 0.22, "cell": 0.012, "seed": 37},
	"sand": {"label": "Sand", "category": "terrain", "gen": "ramp", "tile_cells": 5.0, "colors": ["#dec79e", "#e4cfa8", "#e8d6b1", "#edddba"], "f1": 0.005, "f2": 0.12, "mix": 0.3, "seed": 41},
	"snow": {"label": "Snow", "category": "terrain", "gen": "ramp", "tile_cells": 5.0, "colors": ["#e4e8e7", "#eff1ed", "#f6f6f0", "#f9f9f3"], "f1": 0.005, "f2": 0.04, "mix": 0.3, "seed": 53},
	"mud": {"label": "Mud", "category": "terrain", "gen": "ramp", "tile_cells": 5.0, "colors": ["#453b2f", "#514637", "#5c5141", "#666356"], "f1": 0.009, "f2": 0.03, "mix": 0.5, "seed": 67},
	"cave_floor": {"label": "Cave floor", "category": "terrain", "gen": "ramp", "tile_cells": 5.0, "colors": ["#5a5247", "#776e61", "#898072", "#978d7f"], "f1": 0.008, "f2": 0.06, "mix": 0.4, "cracks": 0.3, "cell": 0.03, "seed": 71},
	"rock": {"label": "Rock", "category": "terrain", "gen": "ramp", "tile_cells": 5.0, "colors": ["#1e1f21", "#212223", "#232526", "#262828"], "f1": 0.012, "f2": 0.08, "mix": 0.4, "cracks": 0.5, "cell": 0.02, "seed": 83},
	# ---- patterns (floors; one tile = `tile_cells` cells)
	"stone_tiles": {"label": "Stone tiles", "category": "pattern", "gen": "tiles", "tile_cells": 4.0, "colors": ["#989283", "#beb7a6", "#c8c0af", "#cfc8b6"], "seed": 101},
	"wood_planks": {"label": "Wood planks", "category": "pattern", "gen": "planks", "tile_cells": 4.0, "colors": ["#7c5736", "#8d643e", "#976e47", "#a17850"], "seed": 113},
	"cobblestone": {"label": "Cobblestone", "category": "pattern", "gen": "cobble", "tile_cells": 4.0, "colors": ["#69655a", "#807d72", "#a2a199", "#b2b2a9"], "seed": 127},
	"bricks": {"label": "Bricks", "category": "pattern", "gen": "bricks", "tile_cells": 4.0, "colors": ["#905f4a", "#a16b54", "#aa765f", "#b0826a"], "seed": 131},
	"marble": {"label": "Marble", "category": "pattern", "gen": "tiles", "tile_cells": 4.0, "colors": ["#e0dcd0", "#ede9de", "#f1ede2", "#f3f0e5"], "tiles": 2, "seed": 137},
	# ---- path strips (U along the path, V across; soft or framed edges)
	"dirt_road": {"label": "Dirt road", "category": "path", "gen": "strip", "w": 512, "h": 128, "path_width": 1.5, "inner": "ramp", "colors": ["#815f49", "#977156", "#a88363", "#b59471"], "f1": 0.008, "f2": 0.06, "mix": 0.45, "soft": 0.38, "rag": 0.5, "seed": 149},
	"cobble_road": {"label": "Cobbled road", "category": "path", "gen": "strip", "w": 512, "h": 128, "path_width": 1.5, "inner": "cobble", "colors": ["#5c5a4f", "#78756a", "#8c8d82", "#9d9e93"], "soft": 0.14, "rag": 0.5, "seed": 151},
	"gravel_path": {"label": "Gravel path", "category": "path", "gen": "strip", "w": 512, "h": 128, "path_width": 1.0, "inner": "ramp", "colors": ["#999088", "#bcb5ab", "#c9c5bd", "#d0cec6"], "f1": 0.02, "f2": 0.2, "mix": 0.6, "soft": 0.3, "rag": 0.6, "seed": 157},
	"hedge": {"label": "Hedge", "category": "path", "gen": "strip", "w": 512, "h": 128, "path_width": 0.6, "inner": "cobble", "colors": ["#49593c", "#62754c", "#7f915c", "#91a469"], "soft": 0.12, "rag": 0.9, "seed": 163},
	# ---- visible walls (opaque strips with a dark outline)
	"stone_wall": {"label": "Stone wall", "category": "wall", "gen": "wall", "w": 512, "h": 64, "path_width": 0.3, "colors": ["#46433e", "#79756d", "#8c887e", "#99968c"], "blocks": 6, "seed": 173},
	"wood_wall": {"label": "Wooden wall", "category": "wall", "gen": "wall", "w": 512, "h": 64, "path_width": 0.2, "colors": ["#2e2119", "#6d5440", "#876951", "#9b7c5f"], "blocks": 3, "seed": 179},
	"dark_wall": {"label": "Dark wall", "category": "wall", "gen": "wall", "w": 512, "h": 64, "path_width": 0.25, "colors": ["#131414", "#292a2a", "#343535", "#3f3f3f"], "blocks": 4, "seed": 181},
	# ---- roofs
	"roof_shingles": {"label": "Clay shingles", "category": "roof", "gen": "shingles", "tile_cells": 4.0, "colors": ["#764c3b", "#ab6c55", "#bf7d61", "#ca8c6b"], "seed": 191},
	"roof_slate": {"label": "Slate roof", "category": "roof", "gen": "shingles", "tile_cells": 4.0, "colors": ["#5d6568", "#828c8f", "#949fa2", "#a3adaf"], "seed": 193},
	"roof_thatch": {"label": "Thatched roof", "category": "roof", "gen": "thatch", "tile_cells": 4.0, "colors": ["#ae9669", "#baa274", "#c4ad7e", "#d0ba8c"], "seed": 197},
	"roof_wood": {"label": "Wooden roof", "category": "roof", "gen": "planks", "tile_cells": 4.0, "colors": ["#4c3c2d", "#5a4635", "#5f4a38", "#65503c"], "seed": 199},
	# ---- fallback
	"blank": {"label": "Plain", "category": "other", "gen": "ramp", "tile_cells": 4.0, "colors": ["#77777a", "#808084", "#88888c", "#909094"], "f1": 0.01, "f2": 0.08, "mix": 0.3, "seed": 5},
}

const FOLDER := "textures"
const CATEGORIES: Array[String] = ["terrain", "pattern", "path", "wall", "roof", "other"]
const MAX_SIDE := 2048                   # larger pictures are made smaller when they are read
const MADE := "generated.json"           # what tools/build_textures.gd wrote last: {files: {"terrain/grass.webp": sha256}}

static var _defs: Dictionary = {}        # key -> BUILTIN entry + file, names, ground
static var _cache: Dictionary = {}       # key -> ImageTexture
static var _noise_tex: ImageTexture
static var _pending: Dictionary = {}     # key -> true while a worker generates it
## Generate built-in textures synchronously on first use (tests / export tools).
static var synchronous := false


## Every texture of the app: BUILTIN and the further pictures in the folders. {label, category, tile_cells | path_width, colors,
## file ("" = none), names ({language: name}), ground}. Do not change it.
static func defs() -> Dictionary:
	if _defs.is_empty():
		_defs = _read_defs()             # in one step: workers may look too
	return _defs


static func _read_defs() -> Dictionary:
	var out := BUILTIN.duplicate(true)
	for cat in CATEGORIES:
		var folder := AppAssets.at(FOLDER).path_join(cat)
		var all := AppAssets.listing(folder)
		for file in AppAssets.files(folder, AppAssets.IMAGES):
			var stem := file.get_file().get_basename()
			var std := BUILTIN.has(stem) and str(BUILTIN[stem]["category"]) == cat
			if cat == "other" and not std:
				continue
			var key := stem if std else cat + "/" + stem
			if out.has(key) and out[key].has("file"):
				if AppAssets.IMAGES.find(file.get_extension().to_lower()) < AppAssets.IMAGES.find(str(out[key]["file"]).get_extension().to_lower()):
					out[key]["file"] = file
				continue
			if not std:
				out[key] = {"label": _pretty(stem), "category": cat, "gen": "file", "colors": BUILTIN["blank"]["colors"]}
				if cat in ["path", "wall"]:
					out[key]["path_width"] = 1.0 if cat == "path" else 0.25
				else:
					out[key]["tile_cells"] = 5.0 if cat == "terrain" else 4.0
			out[key]["file"] = file
			_read_info(out[key], AppAssets.data(AppAssets.pick(all, stem, ["json"])) if all.has(stem.to_lower() + ".json") else {})
	return out


static func _read_info(def: Dictionary, info: Dictionary) -> void:
	var names := {}
	for k: Variant in info:
		if k in ["tile_cells", "path_width"]:
			var v := Store.f(info[k])
			if v > 0.0 and def.has(k):
				def[k] = clampf(v, 0.05, 100.0)
		elif k == "ground":
			def["ground"] = str(info[k])
		elif str(k).length() == 2 and info[k] is String and not str(info[k]).strip_edges().is_empty():
			names[str(k)] = str(info[k]).strip_edges().left(60)
	if not names.is_empty():
		def["names"] = names


static func _pretty(stem: String) -> String:
	var t := stem.replace("_", " ").replace("-", " ").strip_edges()
	return t.left(1).to_upper() + t.substr(1)


## The files or the folder changed: look again (tests, AppAssets.use_root).
static func forget() -> void:
	_defs = {}
	_cache = {}


## All keys of a category (terrain | pattern | path | wall | roof): the built-in ones in declaration order, then the others.
static func keys(category: String = "") -> PackedStringArray:
	var out := PackedStringArray()
	for k: String in defs():
		if k != "blank" and (category.is_empty() or str(defs()[k]["category"]) == category):
			out.append(k)
	return out


static func has_builtin(key: String) -> bool:
	return defs().has(key)


## Name of a texture: English for the built-in ones (translate with I18n.t()), already in the app's language where the
## file brings names.
static func label(key: String) -> String:
	var def: Dictionary = defs().get(key, {})
	if def.has("names"):
		var names: Dictionary = def["names"]
		return str(names.get(I18n.language, names.get("en", names.values()[0])))
	return str(def.get("label", _pretty(key.get_file())))


## GroundKinds key the file asks for ("" = none given).
static func ground(key: String) -> String:
	return str((defs().get(key, {}) as Dictionary).get("ground", ""))


## True for the key of a further texture, also when its file is gone.
static func _is_file_key(key: String) -> bool:
	return CATEGORIES.has(key.get_slice("/", 0)) and key.contains("/")


## Average colour of a built-in texture (palette swatches, placeholders).
static func color(key: String) -> Color:
	var def: Dictionary = defs().get(key, BUILTIN["blank"])
	var cols: Array = def["colors"]
	return Color(str(cols[1])).lerp(Color(str(cols[2])), 0.5)


## The built-in texture (seamless, mipmapped). Returned immediately; its pixels arrive a moment
## later when it is used for the first time.
static func builtin(key: String) -> Texture2D:
	if not has_builtin(key):
		key = "blank"
	if _cache.has(key):
		return _cache[key]
	var def: Dictionary = defs()[key]
	var headless := DisplayServer.get_name() == "headless"
	var tex: ImageTexture
	if synchronous and not headless:
		var img := image(key)
		img.generate_mipmaps()
		tex = ImageTexture.create_from_image(img)
	else:
		# the right size at once: paths take the proportions of the picture for their mesh
		var size := Vector2i(8, 8) if headless else AppAssets.image_size(str(def.get("file", "")), MAX_SIDE)
		if size == Vector2i.ZERO:
			size = Vector2i(int(def.get("w", 512)), int(def.get("h", 512)))
		var ph := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
		var c := color(key)
		if str(def["category"]) == "path":
			c.a = 0.0 if not headless else 1.0
		ph.fill(c)
		if not headless:
			ph.generate_mipmaps()
		tex = ImageTexture.create_from_image(ph)
		if not headless:
			_pending[key] = true
			MapTasks.spawn(_generate_task.bind(key), "MapTextures " + key)
	_cache[key] = tex
	return tex


## The picture of a texture (RGBA8, no mipmaps): its file, else the generated one. Any thread.
static func image(key: String) -> Image:
	var img := AppAssets.image(str((defs().get(key, {}) as Dictionary).get("file", "")), MAX_SIDE)
	if img == null:
		return generate(key)
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	return img


## True while a built-in texture is still being read.
static func is_pending() -> bool:
	return not _pending.is_empty()


static func _generate_task(key: String) -> void:
	var img := image(key)
	img.generate_mipmaps()
	_apply.call_deferred(key, img)


static func _apply(key: String, img: Image) -> void:
	_pending.erase(key)
	var tex: ImageTexture = _cache.get(key)
	if tex == null:
		return
	if Vector2i(tex.get_size()) == img.get_size():
		tex.update(img)
	else:
		tex.set_image(img)


## Thumbnail-sized image of a built-in texture (read at once, any thread).
static func preview(key: String, size: int = 64) -> Image:
	var img := image(key)
	var side := mini(img.get_width(), img.get_height())
	img = img.get_region(Rect2i(0, 0, side, side))
	img.resize(size, size, Image.INTERPOLATE_LANCZOS)
	return img


## Resolve the texture of a dictionary with `asset_id` / `builtin` (terrain slot, path, shape, roof).
## Calls `target.<method>(texture, asset_id)`: immediately with the built-in texture when there is
## no usable library image, otherwise when the library delivered it (texture may be null if the
## file is missing — fall back with MapTextures.builtin(src.builtin)).
static func request(src: Dictionary, target: Object, method: StringName) -> void:
	var id := str(src.get("asset_id", ""))
	if not id.is_empty() and MapAssets.kind(id) == "image":
		MapAssets.request_texture(id, target, method, true)
		return
	target.call(method, builtin(str(src.get("builtin", "blank"))) if has_source(src) else null, "")


## False if neither a library image nor a built-in key is set (= "nothing", e.g. a transparent
## terrain base).
static func has_source(src: Dictionary) -> bool:
	var id := str(src.get("asset_id", ""))
	if not id.is_empty() and MapAssets.kind(id) == "image":
		return true
	var key := str(src.get("builtin", ""))
	return has_builtin(key) or _is_file_key(key)      # a further texture whose file is gone: plain, not transparent


static func _meta(id: String) -> Dictionary:
	if id.is_empty():
		return {}
	var m: Variant = Library.get_item(id).get("meta", {})
	return m if m is Dictionary else {}


## Size of one texture tile in cells: src.tile_cells, else item.meta.tile_cells, else the image
## width at its ppc, else the built-in default.
static func tile_cells(src: Dictionary, fallback: float = 4.0) -> float:
	var v := Store.f(src.get("tile_cells", 0.0))
	if v > 0.0:
		return v
	var id := str(src.get("asset_id", ""))
	if not id.is_empty() and MapAssets.kind(id) == "image":
		v = Store.f(_meta(id).get("tile_cells", 0.0))
		if v > 0.0:
			return v
		var size := MapAssets.image_size(id)
		if size.x > 0.0:
			return maxf(0.25, size.x / MapAssets.ppc(id))
		return fallback
	var def: Dictionary = defs().get(str(src.get("builtin", "")), {})
	return Store.f(def.get("tile_cells", fallback), fallback)


## Width of a path in cells: src.width, else item.meta.path_width_cells, else the built-in default.
static func path_width(src: Dictionary, fallback: float = 1.0) -> float:
	var v := Store.f(src.get("width", 0.0))
	if v > 0.0:
		return v
	var id := str(src.get("asset_id", ""))
	if not id.is_empty() and MapAssets.kind(id) == "image":
		v = Store.f(_meta(id).get("path_width_cells", 0.0))
		return v if v > 0.0 else fallback
	var def: Dictionary = defs().get(str(src.get("builtin", "")), {})
	return Store.f(def.get("path_width", fallback), fallback)


## Seamless grey noise (RGB = three independent octaves) used by the terrain / cave / water shaders.
static func noise_texture() -> Texture2D:
	if _noise_tex == null:
		var size := 8 if DisplayServer.get_name() == "headless" else 256
		var chans: Array[PackedByteArray] = []
		for i in 3:
			chans.append(_noise(900 + i * 17, size, size, [0.02, 0.045, 0.09][i], FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 3))
		var data := PackedByteArray()
		data.resize(size * size * 4)
		for i in size * size:
			data[i * 4] = chans[0][i]
			data[i * 4 + 1] = chans[1][i]
			data[i * 4 + 2] = chans[2][i]
			data[i * 4 + 3] = 255
		var img := Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, data)
		img.generate_mipmaps()
		_noise_tex = ImageTexture.create_from_image(img)
	return _noise_tex

# ================================================================ generators (pure, thread-safe)

## Generate the image of a built-in texture (RGBA8, no mipmaps). Pure and deterministic.
static func generate(key: String) -> Image:
	var def: Dictionary = BUILTIN.get(key, BUILTIN["blank"])
	var w := int(def.get("w", 512))
	var h := int(def.get("h", 512))
	var out := PackedByteArray()
	out.resize(w * h * 4)
	var lut := _lut(def["colors"])
	match str(def["gen"]):
		"tiles":
			_gen_tiles(out, w, h, def, lut)
		"planks":
			_gen_planks(out, w, h, def, lut)
		"cobble":
			_gen_cobble(out, w, h, def, lut)
		"bricks":
			_gen_bricks(out, w, h, def, lut)
		"shingles":
			_gen_shingles(out, w, h, def, lut)
		"thatch":
			_gen_thatch(out, w, h, def, lut)
		"wall":
			_gen_wall(out, w, h, def, lut)
		"strip":
			if str(def.get("inner", "ramp")) == "cobble":
				_gen_cobble(out, w, h, def, lut)
			else:
				_gen_ramp(out, w, h, def, lut)
			_strip_alpha(out, w, h, def)
		_:
			_gen_ramp(out, w, h, def, lut)
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, out)


static func _noise(seed: int, w: int, h: int, freq: float, type: int = FastNoiseLite.TYPE_SIMPLEX_SMOOTH, octaves: int = 3, cell_return: int = -1) -> PackedByteArray:
	var n := FastNoiseLite.new()
	n.seed = seed
	n.noise_type = type as FastNoiseLite.NoiseType
	n.frequency = freq
	n.fractal_octaves = octaves
	if type == FastNoiseLite.TYPE_CELLULAR:
		n.fractal_type = FastNoiseLite.FRACTAL_NONE
		n.cellular_jitter = 1.0
		if cell_return >= 0:
			n.cellular_return_type = cell_return as FastNoiseLite.CellularReturnType
	var img := n.get_seamless_image(w, h, false, false, 0.2)
	if img.get_format() != Image.FORMAT_L8:
		img.convert(Image.FORMAT_L8)
	return img.get_data()


# 256-entry colour ramp as bytes (r, g, b per entry)
static func _lut(cols: Array) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(768)
	var n := cols.size()
	for i in 256:
		var t := float(i) / 255.0 * float(n - 1)
		var k := mini(int(t), n - 2)
		var c := Color(str(cols[k])).lerp(Color(str(cols[k + 1])), t - float(k))
		out[i * 3] = int(c.r * 255.0)
		out[i * 3 + 1] = int(c.g * 255.0)
		out[i * 3 + 2] = int(c.b * 255.0)
	return out


static func _hash(a: int, b: int = 0) -> int:
	var x := (a * 374761393 + b * 668265263 + 1274126177) & 0x7fffffff
	x = ((x ^ (x >> 13)) * 1274126177) & 0x7fffffff
	return (x ^ (x >> 16)) & 0xff


static func _put(out: PackedByteArray, o: int, lut: PackedByteArray, v: int, mul: int = 256) -> void:
	v = clampi(v, 0, 255) * 3
	out[o] = mini(255, (lut[v] * mul) >> 8)
	out[o + 1] = mini(255, (lut[v + 1] * mul) >> 8)
	out[o + 2] = mini(255, (lut[v + 2] * mul) >> 8)
	out[o + 3] = 255


static func _gen_ramp(out: PackedByteArray, w: int, h: int, def: Dictionary, lut: PackedByteArray) -> void:
	var seed := int(def.get("seed", 1))
	var a := _noise(seed, w, h, float(def.get("f1", 0.008)), FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 4)
	var b := _noise(seed + 1, w, h, float(def.get("f2", 0.06)), FastNoiseLite.TYPE_SIMPLEX, 2)
	var mix := int(clampf(float(def.get("mix", 0.4)), 0.0, 1.0) * 256.0)
	var cracks := float(def.get("cracks", 0.0))
	var c := PackedByteArray()
	if cracks > 0.0:
		c = _noise(seed + 2, w, h, float(def.get("cell", 0.02)), FastNoiseLite.TYPE_CELLULAR, 1, FastNoiseLite.RETURN_DISTANCE2_SUB)
	var ck := int(cracks * 256.0)
	for i in w * h:
		var v := (a[i] * (256 - mix) + b[i] * mix) >> 8
		var mul := 256
		if ck > 0:
			# cell borders (distance2 - distance ~ 0) become dark cracks
			var e := mini(255, c[i] * 5)
			mul = 256 - ((255 - e) * ck >> 8)
		_put(out, i * 4, lut, v, mul)


static func _gen_tiles(out: PackedByteArray, w: int, h: int, def: Dictionary, lut: PackedByteArray) -> void:
	var seed := int(def.get("seed", 1))
	var n := int(def.get("tiles", 4))
	var ts := w / n
	var grout := maxi(2, ts / 40)
	var a := _noise(seed, w, h, 0.012, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 3)
	var b := _noise(seed + 1, w, h, 0.09, FastNoiseLite.TYPE_SIMPLEX, 2)
	for y in h:
		var ty := y % ts
		var row := y / ts
		for x in w:
			var tx := x % ts
			var d := mini(mini(tx, ty), mini(ts - 1 - tx, ts - 1 - ty))
			var i := y * w + x
			var shade := _hash(x / ts + seed, row) - 128
			var v := 128 + (a[i] - 128) / 2 + (b[i] - 128) / 3 + shade / 3
			var mul := 256
			if d < grout:
				mul = 90
			elif d < grout * 2:
				# bevel: light from the top-left
				mul = 300 if (tx < ty and tx == d) or (ty <= tx and ty == d) else 200
			_put(out, i * 4, lut, v, mul)


static func _gen_planks(out: PackedByteArray, w: int, h: int, def: Dictionary, lut: PackedByteArray) -> void:
	var seed := int(def.get("seed", 1))
	var rows := 8
	var ph := h / rows
	var grain := _noise(seed, w / 4, h, 0.05, FastNoiseLite.TYPE_SIMPLEX, 3)    # stretched along x
	var gw := w / 4
	var tone := _noise(seed + 1, w, h, 0.006, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 2)
	for y in h:
		var row := y / ph
		var py := y % ph
		var off := _hash(row, seed) * w / 256
		for x in w:
			var i := y * w + x
			var lx := (x + off) % (w / 2)                  # two planks per row
			var plank := (x + off) / (w / 2) + row * 7
			var shade := _hash(plank, seed + 3) - 128
			var v := 128 + (grain[y * gw + (x / 4)] - 128) * 2 / 3 + (tone[i] - 128) / 3 + shade / 3
			var mul := 256
			if py < 2 or lx < 2:
				mul = 80
			elif py < 4:
				mul = 290
			elif py > ph - 3:
				mul = 190
			_put(out, i * 4, lut, v, mul)


static func _gen_cobble(out: PackedByteArray, w: int, h: int, def: Dictionary, lut: PackedByteArray) -> void:
	var seed := int(def.get("seed", 1))
	var freq := 12.0 / float(w)
	var edge := _noise(seed, w, h, freq, FastNoiseLite.TYPE_CELLULAR, 1, FastNoiseLite.RETURN_DISTANCE2_SUB)
	var cellv := _noise(seed, w, h, freq, FastNoiseLite.TYPE_CELLULAR, 1, FastNoiseLite.RETURN_CELL_VALUE)
	var b := _noise(seed + 1, w, h, 0.1, FastNoiseLite.TYPE_SIMPLEX, 2)
	for i in w * h:
		var e := edge[i]
		var v := 128 + (cellv[i] - 128) / 2 + (b[i] - 128) / 4
		var mul := 256
		if e < 26:
			mul = 70 + e * 4
		elif e < 70:
			mul = 180 + (e - 26) * 2
		else:
			mul = 268 + mini(40, (e - 70) / 3)
		_put(out, i * 4, lut, v, mul)


static func _gen_bricks(out: PackedByteArray, w: int, h: int, def: Dictionary, lut: PackedByteArray) -> void:
	var seed := int(def.get("seed", 1))
	var rows := 8
	var bh := h / rows
	var bw := w / 4
	var b := _noise(seed + 1, w, h, 0.08, FastNoiseLite.TYPE_SIMPLEX, 2)
	for y in h:
		var row := y / bh
		var py := y % bh
		var off := (bw / 2) if row % 2 == 1 else 0
		for x in w:
			var i := y * w + x
			var lx := (x + off) % bw
			var shade := _hash(((x + off) / bw) % 4 + row * 5, seed) - 128
			var v := 128 + (b[i] - 128) / 2 + shade / 2
			var mul := 256
			if py < 3 or lx < 3:
				mul = 120
			elif py < 5 or lx < 5:
				mul = 285
			_put(out, i * 4, lut, v, mul)


static func _gen_shingles(out: PackedByteArray, w: int, h: int, def: Dictionary, lut: PackedByteArray) -> void:
	var seed := int(def.get("seed", 1))
	var rows := 8
	var rh := h / rows
	var tw := w / 8
	var b := _noise(seed + 1, w, h, 0.07, FastNoiseLite.TYPE_SIMPLEX, 2)
	for y in h:
		var row := y / rh
		var py := y % rh
		var off := (tw / 2) if row % 2 == 1 else 0
		for x in w:
			var i := y * w + x
			var lx := (x + off) % tw
			var shade := _hash(((x + off) / tw) % 8 + row * 11, seed) - 128
			var v := 128 + (b[i] - 128) / 3 + shade / 2
			# shadow of the row above at the top, lit lower edge
			var mul := 150 + py * 130 / rh
			if py < 3:
				mul = 80
			elif lx < 2:
				mul = 110
			elif py > rh - 4:
				mul = 300
			_put(out, i * 4, lut, v, mul)


static func _gen_thatch(out: PackedByteArray, w: int, h: int, def: Dictionary, lut: PackedByteArray) -> void:
	var seed := int(def.get("seed", 1))
	var rows := 4
	var rh := h / rows
	var straw := _noise(seed, w, h / 8, 0.18, FastNoiseLite.TYPE_SIMPLEX, 2)   # stretched along y
	var sh := h / 8
	var tone := _noise(seed + 1, w, h, 0.01, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 2)
	for y in h:
		var py := y % rh
		for x in w:
			var i := y * w + x
			var v := 128 + (straw[(y / 8) * w + x] - 128) + (tone[i] - 128) / 3
			var mul := 170 + py * 110 / rh
			if py < 4:
				mul = 95
			_put(out, i * 4, lut, v, mul)


static func _gen_wall(out: PackedByteArray, w: int, h: int, def: Dictionary, lut: PackedByteArray) -> void:
	var seed := int(def.get("seed", 1))
	var blocks := int(def.get("blocks", 6))
	var bw := w / blocks
	var b := _noise(seed + 1, w, h, 0.07, FastNoiseLite.TYPE_SIMPLEX, 2)
	var border := maxi(3, h / 9)
	for y in h:
		var d := mini(y, h - 1 - y)
		for x in w:
			var i := y * w + x
			var lx := x % bw
			var shade := _hash(x / bw, seed) - 128
			var v := 128 + (b[i] - 128) / 2 + shade / 2
			var mul := 256
			if d < border:
				mul = 60
			elif lx < 2:
				mul = 120
			elif d < border * 2:
				mul = 290 if y < h / 2 else 200
			_put(out, i * 4, lut, v, mul)


# soft, ragged alpha towards the long edges (V = 0 and V = 1)
static func _strip_alpha(out: PackedByteArray, w: int, h: int, def: Dictionary) -> void:
	var seed := int(def.get("seed", 1))
	var n := _noise(seed + 9, w, h, 0.03, FastNoiseLite.TYPE_SIMPLEX, 3)
	var soft := maxf(0.02, float(def.get("soft", 0.3)))
	var rag := float(def.get("rag", 0.5)) * soft
	for y in h:
		var e := float(mini(y, h - 1 - y)) / float(h) * 2.0      # 0 edge .. 1 centre
		for x in w:
			var i := y * w + x
			var a := (e - 0.03 + (float(n[i]) / 255.0 - 0.5) * rag * 2.0) / soft
			a = clampf(a, 0.0, 1.0)
			out[i * 4 + 3] = int(a * a * (3.0 - 2.0 * a) * 255.0)
