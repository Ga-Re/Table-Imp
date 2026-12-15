class_name LibStarter
extends RefCounted
## Starter content, generated once per workspace into the collection "starter".
## Everything is drawn / synthesised procedurally here (no third-party material, CC0):
## light presets, a few objects and tokens at 256 px per cell, two floor textures, three ambience
## loops and ready-made composite assets (torch, campfire, candle).
## Names, tags and descriptions are English source strings in here and are written in the language
## active at generation time (LibImport.T, thread-safe). Ids and file names are fixed (they predate
## the English source language, hence "starter-asset-fackel") — look items up by id, never by name.
## Runs on a worker thread (see Library._job_thread). Item ids are stable ("starter-…") so other
## modules can reference them, e.g. Library.get_item("starter-asset-fackel").

const COL := "starter"
const SS := 4                          # supersampling factor for anti-aliased span drawing
const SOURCE := {
	"source_id": "starter", "author": "Table Imp", "license": "CC0 1.0",
	"attribution": "Procedurally generated – free to use",     # translated in _source()
}

## id suffix -> [name (English source), bright, dim, color, intensity, anim type, anim speed, anim intensity]
const LIGHTS := [
	["fackel", "Torch", 4.0, 8.0, "#ffb561", 1.0, "torch", 1.0, 0.5],
	["kerze", "Candle", 1.0, 2.0, "#ffd28a", 0.8, "candle", 1.0, 0.35],
	["laterne", "Lantern", 6.0, 12.0, "#ffc978", 1.0, "flicker", 0.6, 0.2],
	["lagerfeuer", "Campfire", 5.0, 10.0, "#ff9a4a", 1.2, "torch", 1.3, 0.65],
	["magie", "Magical light", 4.0, 8.0, "#9fc4ff", 1.0, "magic", 1.0, 0.4],
	["mondlicht", "Moonlight", 12.0, 24.0, "#a9c1ff", 0.5, "none", 1.0, 0.0],
]

## id suffix -> [name (English source), color, shape]
const TOKENS := [
	["held-blau", "Hero (blue)", "#3f7fd9", "pc"],
	["held-gruen", "Hero (green)", "#3fa66a", "pc"],
	["held-gold", "Hero (gold)", "#d9a23f", "pc"],
	["held-violett", "Hero (purple)", "#8a5fd0", "pc"],
	["nsc-grau", "NPC (gray)", "#8b93a3", "npc"],
	["nsc-braun", "NPC (brown)", "#9a7350", "npc"],
	["monster-rot", "Monster (red)", "#c9443f", "monster"],
	["monster-dunkel", "Monster (dark)", "#4a3f5c", "monster"],
]


## ctx.opts (prepared on the main thread by Library._starter_opts()):
##   starter_from  version already present in the workspace (0 = nothing yet). Only the content
##                 added by later versions is generated — upgrades are additive.
##   starter_have  {item id: true} of starter items that already exist (never touched again)
##   starter_names {English text: text in the active language} for names / tags (see localized_names())
static func build(ctx: LibImport.Ctx) -> void:
	var from := int(ctx.opts.get("starter_from", 0))
	if from < 1:
		_build_v1(ctx)
	if from < 2 and not ctx.cancelled():
		_build_textures(ctx)


## English source strings of generated names / tags that are translated when the content is created.
static func localized_names() -> Dictionary:
	var out := {}
	for spec: Dictionary in LibTextures.SPECS:
		out[spec["name"]] = LibImport.T(str(spec["name"]))
		for t: String in spec["tags"]:
			out[t] = LibImport.T(t)
	for c: String in LibTextures.CATEGORY_TAGS:
		out[LibTextures.CATEGORY_TAGS[c]] = LibImport.T(str(LibTextures.CATEGORY_TAGS[c]))
	return out


## Version 2: seamless terrain, path strips, patterns and roofs (LibTextures). Items are identified
## by their stable ids ("starter-terrain-grass" …), never by name.
static func _build_textures(ctx: LibImport.Ctx) -> void:
	var dir := ctx.root.path_join(COL)
	if not FileAccess.file_exists(dir.path_join("collection.json")):
		Store.ensure_dir(dir)
		ctx.add_collection(_collection_meta())
	var have: Dictionary = ctx.opts.get("starter_have", {})
	var names: Dictionary = ctx.opts.get("starter_names", {})
	var todo: Array = []
	for spec: Dictionary in LibTextures.SPECS:
		if not have.has("starter-" + str(spec["id"])):
			todo.append(spec)
	ctx.total += todo.size()
	for spec: Dictionary in todo:
		if ctx.cancelled():
			return
		var img := LibTextures.generate(str(spec["gen"]))
		if img == null:
			continue
		var cat := str(spec["category"])
		var tags: Array = ["Starter", str(names.get(LibTextures.CATEGORY_TAGS[cat], LibTextures.CATEGORY_TAGS[cat]))]
		for t: String in spec["tags"]:
			tags.append(str(names.get(t, t)))
		var id := str(spec["id"])
		_image_item(ctx, "starter-" + id, str(names.get(spec["name"], spec["name"])), cat, tags,
			"textures/%s/%s.png" % [cat, id.substr(id.find("-") + 1)], img, LibTextures.meta_for(spec, img))


static func _collection_meta() -> Dictionary:
	return {
		"id": COL, "name": LibImport.T("Starter content"),
		"description": LibImport.T("Bundled, procedurally generated examples: light presets, tokens, objects, textures, sounds and ready-made assets."),
		"source": _source(), "created": Store.now_iso(),
	}


static func _source() -> Dictionary:
	var src := SOURCE.duplicate()
	src["attribution"] = LibImport.T(str(SOURCE["attribution"]))
	return src


## Translate a list of English tags ("Starter" stays as it is).
static func _tags(tags: Array) -> Array:
	var out: Array = []
	for t: String in tags:
		out.append(LibImport.T(t))
	return out


static func _build_v1(ctx: LibImport.Ctx) -> void:
	var dir := ctx.root.path_join(COL)
	if FileAccess.file_exists(dir.path_join("collection.json")):
		return
	Store.ensure_dir(dir)
	ctx.add_collection(_collection_meta())
	ctx.total += LIGHTS.size() + TOKENS.size() + 7 + 3 + 3

	# ---- light presets
	for l: Array in LIGHTS:
		var doc := Model.light()
		doc.erase("id")
		var lname := LibImport.T(str(l[1]))
		doc["name"] = lname
		doc["bright"] = l[2]
		doc["dim"] = l[3]
		doc["color"] = l[4]
		doc["intensity"] = l[5]
		doc["anim"] = {"type": l[6], "speed": l[7], "intensity": l[8]}
		_doc_item(ctx, "starter-light-" + str(l[0]), "light", lname, "", _tags(["Starter", "Light"]), doc)

	# ---- images
	_image_item(ctx, "starter-img-fackel", LibImport.T("Torch (wall sconce)"), "object", _tags(["Starter", "Fire", "Light"]), "objects/fackel.png", _torch())
	_image_item(ctx, "starter-img-lagerfeuer", LibImport.T("Campfire"), "object", _tags(["Starter", "Fire", "Camp"]), "objects/lagerfeuer.png", _campfire())
	_image_item(ctx, "starter-img-kerze", LibImport.T("Candle"), "object", _tags(["Starter", "Fire", "Light"]), "objects/kerze.png", _candle())
	_image_item(ctx, "starter-img-fass", LibImport.T("Barrel"), "object", _tags(["Starter", "Furniture", "Wood"]), "objects/fass.png", _barrel())
	_image_item(ctx, "starter-img-kiste", LibImport.T("Crate"), "object", _tags(["Starter", "Furniture", "Wood"]), "objects/kiste.png", _crate())
	for t: Array in TOKENS:
		if ctx.cancelled():
			return
		_image_item(ctx, "starter-token-" + str(t[0]), LibImport.T(str(t[1])), "token", _tags(["Starter", "Token"]), "tokens/%s.png" % str(t[0]), _token(Color(str(t[2])), str(t[3])))
	_image_item(ctx, "starter-tex-stein", LibImport.T("Stone floor"), "texture", _tags(["Starter", "Floor", "Stone"]), "textures/steinboden.png", _stone_floor(), {"seamless": true})
	_image_item(ctx, "starter-tex-holz", LibImport.T("Floorboards"), "texture", _tags(["Starter", "Floor", "Wood"]), "textures/holzdielen.png", _wood_floor(), {"seamless": true})

	# ---- ambience loops
	_sound_item(ctx, "starter-snd-feuer", LibImport.T("Crackling fire"), _tags(["Starter", "Fire"]), "sounds/feuerknistern.wav", _fire_audio(), 6.0)
	_sound_item(ctx, "starter-snd-wind", LibImport.T("Wind"), _tags(["Starter", "Weather"]), "sounds/wind.wav", _wind_audio(), 8.0)
	_sound_item(ctx, "starter-snd-tropfen", LibImport.T("Dripping water"), _tags(["Starter", "Cave", "Water"]), "sounds/wassertropfen.wav", _drip_audio(), 8.0)

	# ---- composite assets
	_doc_item(ctx, "starter-asset-fackel", "composite", LibImport.T("Torch"), "", _tags(["Starter", "Fire", "Light"]),
		_fire_composite(LibImport.T("Torch"), "starter-img-fackel", 1.0, LIGHTS[0], 4.0, 0.6, "sparks", 14, 0.08))
	_doc_item(ctx, "starter-asset-lagerfeuer", "composite", LibImport.T("Campfire"), "", _tags(["Starter", "Fire", "Camp"]),
		_fire_composite(LibImport.T("Campfire"), "starter-img-lagerfeuer", 1.0, LIGHTS[3], 7.0, 0.9, "fire", 28, 0.22))
	_doc_item(ctx, "starter-asset-kerze", "composite", LibImport.T("Candle"), "", _tags(["Starter", "Fire", "Light"]),
		_fire_composite(LibImport.T("Candle"), "starter-img-kerze", 0.5, LIGHTS[1], 0.0, 0.0, "", 0, 0.0))

# ================================================================ item helpers

static func _base_item(id: String, kind: String, name: String, category: String, tags: Array) -> Dictionary:
	var it := Model.library_item(kind, name)
	it["id"] = id
	it["category"] = category
	it["tags"] = tags.duplicate()
	it["collection"] = COL
	it["source"] = _source()
	return it


static func _doc_item(ctx: LibImport.Ctx, id: String, kind: String, name: String, category: String, tags: Array, doc: Dictionary) -> void:
	var it := _base_item(id, kind, name, category, tags)
	ctx.lib.call("_meta_from_doc", it, doc)
	Store.write_json(ctx.root.path_join(COL).path_join("docs").path_join(id + ".json"), doc)
	ctx.emit(it)
	ctx.step(name)


static func _image_item(ctx: LibImport.Ctx, id: String, name: String, category: String, tags: Array, rel: String, img: Image, extra: Dictionary = {}) -> void:
	var bytes := img.save_png_to_buffer()
	var it := _base_item(id, "image", name, category, tags)
	it["file"] = "files/" + rel
	var hash := LibImport.sha256_bytes(bytes)
	ctx.lib.call("_claim_hash", hash, id)
	it["meta"] = {"w": img.get_width(), "h": img.get_height(), "ppc": Model.ASSET_PPC, "hash": hash, "size": bytes.size()}
	it["meta"].merge(extra, true)
	if Store.write_bytes(ctx.root.path_join(COL).path_join(str(it["file"])), bytes):
		ctx.emit(it)
	ctx.step(name)


static func _sound_item(ctx: LibImport.Ctx, id: String, name: String, tags: Array, rel: String, wav: PackedByteArray, duration: float) -> void:
	var it := _base_item(id, "sound", name, "ambience", tags)
	it["file"] = "files/" + rel
	var hash := LibImport.sha256_bytes(wav)
	ctx.lib.call("_claim_hash", hash, id)
	it["meta"] = {"duration": duration, "loop": true, "hash": hash, "size": wav.size()}
	if Store.write_bytes(ctx.root.path_join(COL).path_join(str(it["file"])), wav):
		ctx.emit(it)
	ctx.step(name)


static func _fire_composite(name: String, sprite_id: String, width: float, light: Array, sound_radius: float, volume: float, particles: String, amount: int, psize: float) -> Dictionary:
	var doc := Model.composite(name)
	doc["size"] = [width, width]
	var sp := Model.component("sprite")
	sp["name"] = name
	sp["sprite"]["asset_id"] = sprite_id
	sp["sprite"]["width"] = width
	doc["components"].append(sp)
	var li := Model.component("light")
	li["name"] = LibImport.T("Light")
	li["z"] = 1
	li["light"]["bright"] = light[2]
	li["light"]["dim"] = light[3]
	li["light"]["color"] = light[4]
	li["light"]["intensity"] = light[5]
	li["light"]["anim"] = {"type": light[6], "speed": light[7], "intensity": light[8]}
	li["light"]["preset_id"] = "starter-light-" + str(light[0])
	doc["components"].append(li)
	if sound_radius > 0.0:
		var so := Model.component("sound")
		so["name"] = LibImport.T("Crackling fire")
		so["sound"]["asset_id"] = "starter-snd-feuer"
		so["sound"]["radius"] = sound_radius
		so["sound"]["volume"] = volume
		so["sound"]["trigger"] = "proximity"
		so["sound"]["loop"] = true
		doc["components"].append(so)
	if not particles.is_empty():
		var pa := Model.component("particles")
		pa["name"] = LibImport.T("Sparks") if particles == "sparks" else LibImport.T("Flames")
		pa["z"] = 2
		pa["particles"]["preset"] = particles
		pa["particles"]["color"] = light[4]
		pa["particles"]["amount"] = amount
		pa["particles"]["size"] = psize
		doc["components"].append(pa)
	return doc

# ================================================================ drawing primitives
# Opaque shapes are drawn as horizontal spans (native fill_rect) on a canvas SS times larger than
# the target and box-filtered down afterwards, so there is no per-pixel script work.

static func _canvas(px: int) -> Image:
	return Image.create(px * SS, px * SS, false, Image.FORMAT_RGBA8)


static func _finish(img: Image) -> Image:
	var k := SS
	while k > 1:
		img.shrink_x2()
		k /= 2
	return img


static func _span(img: Image, y: int, x0: float, x1: float, c: Color) -> void:
	var a := maxi(0, roundi(x0))
	var b := mini(img.get_width(), roundi(x1))
	if b > a and y >= 0 and y < img.get_height():
		img.fill_rect(Rect2i(a, y, b - a, 1), c)


## Coordinates in target pixels.
static func _disc(img: Image, cx: float, cy: float, r: float, c: Color) -> void:
	cx *= SS; cy *= SS; r *= SS
	for y in range(maxi(0, int(cy - r)), mini(img.get_height(), int(cy + r) + 1)):
		var dy := y + 0.5 - cy
		var q := r * r - dy * dy
		if q > 0.0:
			var h := sqrt(q)
			_span(img, y, cx - h, cx + h, c)


static func _ring(img: Image, cx: float, cy: float, r: float, width: float, c: Color) -> void:
	cx *= SS; cy *= SS
	var ro := (r + width * 0.5) * SS
	var ri := (r - width * 0.5) * SS
	for y in range(maxi(0, int(cy - ro)), mini(img.get_height(), int(cy + ro) + 1)):
		var dy := y + 0.5 - cy
		var qo := ro * ro - dy * dy
		if qo <= 0.0:
			continue
		var ho := sqrt(qo)
		var qi := ri * ri - dy * dy
		if qi <= 0.0:
			_span(img, y, cx - ho, cx + ho, c)
		else:
			var hi := sqrt(qi)
			_span(img, y, cx - ho, cx - hi, c)
			_span(img, y, cx + hi, cx + ho, c)


static func _rect(img: Image, x0: float, y0: float, x1: float, y1: float, c: Color) -> void:
	var r := Rect2i(roundi(x0 * SS), roundi(y0 * SS), roundi((x1 - x0) * SS), roundi((y1 - y0) * SS))
	img.fill_rect(r.intersection(Rect2i(Vector2i.ZERO, img.get_size())), c)


static func _rrect(img: Image, x0: float, y0: float, x1: float, y1: float, rad: float, c: Color) -> void:
	_rect(img, x0 + rad, y0, x1 - rad, y1, c)
	_rect(img, x0, y0 + rad, x1, y1 - rad, c)
	for p: Vector2 in [Vector2(x0 + rad, y0 + rad), Vector2(x1 - rad, y0 + rad), Vector2(x0 + rad, y1 - rad), Vector2(x1 - rad, y1 - rad)]:
		_disc(img, p.x, p.y, rad, c)


## Filled polygon (even-odd scanline).
static func _poly(img: Image, pts: PackedVector2Array, c: Color) -> void:
	var n := pts.size()
	var ymin := INF
	var ymax := -INF
	for p in pts:
		ymin = minf(ymin, p.y * SS)
		ymax = maxf(ymax, p.y * SS)
	for y in range(maxi(0, int(ymin)), mini(img.get_height(), int(ymax) + 1)):
		var yc := y + 0.5
		var xs: Array[float] = []
		for i in n:
			var a := pts[i] * SS
			var b := pts[(i + 1) % n] * SS
			if (a.y <= yc and b.y > yc) or (b.y <= yc and a.y > yc):
				xs.append(a.x + (yc - a.y) / (b.y - a.y) * (b.x - a.x))
		xs.sort()
		for i in range(0, xs.size() - 1, 2):
			_span(img, y, xs[i], xs[i + 1], c)


## Thick line with round caps.
static func _line(img: Image, a: Vector2, b: Vector2, width: float, c: Color) -> void:
	var d := (b - a)
	if d.length() < 0.01:
		_disc(img, a.x, a.y, width * 0.5, c)
		return
	var nrm := d.normalized().orthogonal() * width * 0.5
	_poly(img, PackedVector2Array([a + nrm, b + nrm, b - nrm, a - nrm]), c)
	_disc(img, a.x, a.y, width * 0.5, c)
	_disc(img, b.x, b.y, width * 0.5, c)


## Soft radial glow blended onto a finished (target resolution) image.
static func _glow(img: Image, cx: float, cy: float, r: float, c: Color) -> void:
	var n := 48
	var g := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var d := Vector2(x + 0.5 - n * 0.5, y + 0.5 - n * 0.5).length() / (n * 0.5)
			var a := clampf(1.0 - d, 0.0, 1.0)
			g.set_pixel(x, y, Color(c.r, c.g, c.b, c.a * a * a))
	var size := maxi(2, roundi(r * 2.0))
	g.resize(size, size, Image.INTERPOLATE_BILINEAR)
	img.blend_rect(g, Rect2i(0, 0, size, size), Vector2i(roundi(cx - r), roundi(cy - r)))


static func _hash(x: int, y: int, seed: int) -> float:
	var n := (x * 374761393 + y * 668265263 + seed * 1442695041) & 0x7fffffff
	n = ((n ^ (n >> 13)) * 1274126177) & 0x7fffffff
	return float((n ^ (n >> 16)) & 0xffff) / 65535.0


## Per-pixel brightness noise on opaque pixels (target resolution).
static func _grain(img: Image, amount: float, seed: int, streak: int = 1) -> Image:
	var w := img.get_width()
	var h := img.get_height()
	var d := img.get_data()
	var i := 0
	for y in h:
		for x in w:
			if d[i + 3] > 0:
				var k := 1.0 + (_hash(x / streak, y, seed) - 0.5) * amount
				d[i] = clampi(int(d[i] * k), 0, 255)
				d[i + 1] = clampi(int(d[i + 1] * k), 0, 255)
				d[i + 2] = clampi(int(d[i + 2] * k), 0, 255)
			i += 4
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, d)


static func _flame(img: Image, cx: float, cy: float, r: float) -> void:
	_disc(img, cx, cy, r, Color("#f0701a"))
	_disc(img, cx + r * 0.06, cy - r * 0.05, r * 0.72, Color("#ff9d24"))
	_disc(img, cx - r * 0.04, cy + r * 0.04, r * 0.46, Color("#ffd257"))
	_disc(img, cx, cy, r * 0.22, Color("#fff3c4"))

# ================================================================ images (256 px per cell)

static func _torch() -> Image:
	var img := _canvas(256)
	# wall plate (wall side = top), iron arm, wooden shaft, charred head
	_rrect(img, 92, 10, 164, 36, 6, Color("#2b2e36"))
	_rrect(img, 97, 14, 159, 32, 4, Color("#474c58"))
	_disc(img, 106, 23, 4, Color("#22252b"))
	_disc(img, 150, 23, 4, Color("#22252b"))
	_line(img, Vector2(128, 30), Vector2(128, 96), 12, Color("#2b2e36"))
	_line(img, Vector2(128, 60), Vector2(128, 150), 20, Color("#5a3d24"))
	_line(img, Vector2(125, 62), Vector2(125, 146), 5, Color("#7a5634"))
	_ring(img, 128, 100, 13, 6, Color("#3a3e48"))
	_disc(img, 128, 150, 30, Color("#2a2019"))
	_disc(img, 128, 150, 25, Color("#3b2a1c"))
	_flame(img, 128, 150, 21)
	img = _finish(img)
	_glow(img, 128, 150, 92, Color(1.0, 0.62, 0.2, 0.42))
	return img


static func _campfire() -> Image:
	var img := _canvas(256)
	_disc(img, 128, 128, 84, Color("#211c1a"))
	_disc(img, 128, 128, 70, Color("#2e2623"))
	# stone ring
	for i in 11:
		var a := TAU * i / 11.0 + 0.2
		var p := Vector2(128, 128) + Vector2.from_angle(a) * 92.0
		var r := 21.0 + 5.0 * _hash(i, 3, 7)
		var g := 0.42 + 0.16 * _hash(i, 9, 2)
		_disc(img, p.x, p.y, r, Color(g * 0.62, g * 0.62, g * 0.66))
		_disc(img, p.x - 2, p.y - 3, r - 4, Color(g, g, g * 1.06))
		_disc(img, p.x - 6, p.y - 8, r * 0.36, Color(g * 1.25, g * 1.25, g * 1.3))
	# logs
	for i in 3:
		var a := TAU * i / 3.0 + 0.5
		var d := Vector2.from_angle(a)
		_line(img, Vector2(128, 128) - d * 58.0, Vector2(128, 128) + d * 58.0, 24, Color("#3d2817"))
		_line(img, Vector2(128, 128) - d * 54.0 + d.orthogonal() * 4.0, Vector2(128, 128) + d * 54.0 + d.orthogonal() * 4.0, 9, Color("#6b4526"))
		_disc(img, 128 + d.x * 58.0, 128 + d.y * 58.0, 10, Color("#8a6a45"))
		_disc(img, 128 + d.x * 58.0, 128 + d.y * 58.0, 5, Color("#5c4128"))
	_flame(img, 128, 128, 40)
	img = _grain(_finish(img), 0.12, 11)
	_glow(img, 128, 128, 120, Color(1.0, 0.55, 0.15, 0.38))
	return img


static func _candle() -> Image:
	var img := _canvas(128)
	_disc(img, 64, 64, 44, Color("#4a3a22"))
	_disc(img, 64, 64, 40, Color("#8c6d3a"))
	_disc(img, 62, 62, 33, Color("#a98848"))
	_disc(img, 64, 64, 22, Color("#d9cfb4"))
	_disc(img, 63, 63, 18, Color("#f1e9d2"))
	_disc(img, 70, 72, 6, Color("#e6dcc0"))
	_disc(img, 64, 64, 3.5, Color("#2a2019"))
	_flame(img, 64, 64, 9)
	img = _finish(img)
	_glow(img, 64, 64, 46, Color(1.0, 0.8, 0.4, 0.4))
	return img


static func _barrel() -> Image:
	var img := _canvas(256)
	_disc(img, 128, 128, 116, Color("#2a2420"))
	_disc(img, 128, 128, 110, Color("#5b5f6a"))            # iron hoop
	_disc(img, 128, 128, 100, Color("#4a321c"))
	_disc(img, 128, 128, 94, Color("#8a5f36"))
	# lid planks
	var xs: Array[int] = [-70, -42, -14, 14, 42, 70]
	for i in xs.size():
		var x := 128.0 + xs[i]
		var h := sqrt(maxf(0.0, 94.0 * 94.0 - float(xs[i] * xs[i])))
		_line(img, Vector2(x, 128 - h + 3), Vector2(x, 128 + h - 3), 3, Color("#5e3f22"))
	for i in 7:
		var x := 128.0 - 84.0 + i * 28.0
		var h := sqrt(maxf(0.0, 90.0 * 90.0 - (x - 128.0) * (x - 128.0)))
		if h > 12.0:
			_line(img, Vector2(x + 4, 128 - h + 8), Vector2(x + 4, 128 + h - 8), 5, Color("#9a6d40"))
	_ring(img, 128, 128, 97, 5, Color("#3b2815"))
	_disc(img, 128, 96, 9, Color("#3b2815"))               # bung
	_disc(img, 128, 96, 6, Color("#6e4a29"))
	for a in [0.4, 1.9, 3.5, 5.0]:
		var p := Vector2(128, 128) + Vector2.from_angle(a) * 105.0
		_disc(img, p.x, p.y, 3.5, Color("#30333a"))
	return _grain(_finish(img), 0.14, 5, 1)


static func _crate() -> Image:
	var img := _canvas(256)
	_rrect(img, 14, 14, 242, 242, 8, Color("#2b2118"))
	_rrect(img, 20, 20, 236, 236, 5, Color("#7b5632"))
	# inner planks
	for i in 5:
		var y0 := 44.0 + i * 33.6
		_rect(img, 44, y0, 212, y0 + 31.6, Color("#946a3e") if i % 2 == 0 else Color("#8a6238"))
		_rect(img, 44, y0 + 31.6, 212, y0 + 33.6, Color("#4f361e"))
	# diagonal brace
	_line(img, Vector2(52, 204), Vector2(204, 52), 26, Color("#4f361e"))
	_line(img, Vector2(52, 204), Vector2(204, 52), 21, Color("#7b5632"))
	# frame
	for r: Array in [[20, 20, 236, 44], [20, 212, 236, 236], [20, 20, 44, 236], [212, 20, 236, 236]]:
		_rect(img, r[0], r[1], r[2], r[3], Color("#6d4b2a"))
	_rect(img, 44, 43, 212, 45, Color("#4f361e"))
	_rect(img, 44, 211, 212, 213, Color("#4f361e"))
	_rect(img, 43, 44, 45, 212, Color("#4f361e"))
	_rect(img, 211, 44, 213, 212, Color("#4f361e"))
	for p: Vector2 in [Vector2(32, 32), Vector2(224, 32), Vector2(32, 224), Vector2(224, 224), Vector2(128, 32), Vector2(128, 224), Vector2(32, 128), Vector2(224, 128)]:
		_disc(img, p.x, p.y, 4.5, Color("#2f3138"))
		_disc(img, p.x - 1, p.y - 1, 2, Color("#6a6f7c"))
	return _grain(_finish(img), 0.16, 23, 3)


static func _token(color: Color, glyph: String) -> Image:
	var img := _canvas(256)
	var light := color.lightened(0.72)
	_disc(img, 128, 128, 124, color.darkened(0.62))
	_disc(img, 128, 128, 116, color.lightened(0.25))
	_disc(img, 128, 128, 106, color.darkened(0.15))
	_disc(img, 128, 128, 100, color)
	_disc(img, 122, 120, 84, color.lightened(0.07))
	match glyph:
		"monster":
			# horned skull
			_poly(img, PackedVector2Array([Vector2(88, 108), Vector2(62, 58), Vector2(110, 90)]), light)
			_poly(img, PackedVector2Array([Vector2(168, 108), Vector2(194, 58), Vector2(146, 90)]), light)
			_disc(img, 128, 124, 46, light)
			_rrect(img, 104, 146, 152, 186, 8, light)
			_disc(img, 110, 122, 12, color.darkened(0.55))
			_disc(img, 146, 122, 12, color.darkened(0.55))
			_poly(img, PackedVector2Array([Vector2(128, 136), Vector2(121, 152), Vector2(135, 152)]), color.darkened(0.55))
			for x in [116.0, 128.0, 140.0]:
				_rect(img, x - 1.5, 168, x + 1.5, 186, color.darkened(0.4))
		"npc":
			# bust with hood
			_disc(img, 128, 190, 62, light)
			_disc(img, 128, 106, 38, light)
			_disc(img, 128, 110, 27, color.darkened(0.3))
			_ring(img, 128, 128, 100, 14, color.darkened(0.15))
			_ring(img, 128, 128, 111, 10, color.lightened(0.25))
		_:
			# bust + small shield
			_disc(img, 128, 192, 64, light)
			_disc(img, 128, 100, 34, light)
			_ring(img, 128, 128, 100, 14, color.darkened(0.15))
			_ring(img, 128, 128, 111, 10, color.lightened(0.25))
			_poly(img, PackedVector2Array([Vector2(106, 150), Vector2(150, 150), Vector2(150, 176), Vector2(128, 198), Vector2(106, 176)]), color.darkened(0.45))
			_poly(img, PackedVector2Array([Vector2(112, 156), Vector2(144, 156), Vector2(144, 174), Vector2(128, 190), Vector2(112, 174)]), color.lightened(0.35))
	_ring(img, 128, 128, 120, 8, color.darkened(0.62))
	return _finish(img)


## 512 px = 2 x 2 cells, seamless.
static func _stone_floor() -> Image:
	var px := 512
	var img := Image.create(px, px, false, Image.FORMAT_RGBA8)
	img.fill(Color("#3a3b40"))
	var cell := 128
	var gap := 5
	for row in 4:
		var shift := 0 if row % 2 == 0 else cell / 2
		for colm in 5:
			var x0 := colm * cell - shift
			var g := 0.40 + 0.14 * _hash(colm % 4 if shift == 0 else (colm + 3) % 4, row, 31)
			var tint := Color(g * 0.98, g, g * 1.05)
			var r := Rect2i(x0 + gap / 2 + 1, row * cell + gap / 2 + 1, cell - gap - 1, cell - gap - 1)
			# wrap around the right edge so the tile repeats seamlessly
			for wrap in [0, px]:
				var rr := Rect2i(r.position + Vector2i(wrap if x0 < 0 else 0, 0), r.size).intersection(Rect2i(0, 0, px, px))
				if rr.size.x > 0:
					img.fill_rect(rr, tint)
					# bevel: light top/left, dark bottom/right
					img.fill_rect(Rect2i(rr.position, Vector2i(rr.size.x, 3)), tint.lightened(0.12))
					img.fill_rect(Rect2i(rr.position + Vector2i(0, rr.size.y - 3), Vector2i(rr.size.x, 3)), tint.darkened(0.18))
				if x0 >= 0:
					break
	return _grain(img, 0.18, 41)


## 512 px = 2 x 2 cells, seamless planks.
static func _wood_floor() -> Image:
	var px := 512
	var plank := 64
	var d := PackedByteArray()
	d.resize(px * px * 4)
	var i := 0
	for y in px:
		var row := y / plank
		var ly := y % plank
		var joint := int(_hash(row, 1, 77) * px)
		var base := 0.50 + 0.12 * _hash(row, 2, 77)
		for x in px:
			var k := base
			# grain: periodic in x (period 512) so the tile repeats
			k += 0.035 * sin(ly * 0.85 + 2.6 * sin(TAU * (x + joint) / 512.0 * 2.0) + row * 1.7)
			k += 0.05 * (_hash(x / 6, y, 13) - 0.5)
			var dx := absi(x - joint)
			if ly < 2 or dx < 2 or px - dx < 2:
				k *= 0.45
			elif ly < 4:
				k *= 0.85
			d[i] = clampi(int(k * 1.12 * 255.0), 0, 255)
			d[i + 1] = clampi(int(k * 0.74 * 255.0), 0, 255)
			d[i + 2] = clampi(int(k * 0.44 * 255.0), 0, 255)
			d[i + 3] = 255
			i += 4
	return Image.create_from_data(px, px, false, Image.FORMAT_RGBA8, d)

# ================================================================ audio (16 bit mono WAV loops)

const RATE := 22050


static func _wav(samples: PackedFloat32Array, peak: float = 0.8) -> PackedByteArray:
	var top := 0.0001
	for s in samples:
		top = maxf(top, absf(s))
	var gain := peak / top
	var n := samples.size()
	var out := PackedByteArray()
	out.resize(44 + n * 2)
	out.encode_u32(0, 0x46464952)          # "RIFF"
	out.encode_u32(4, 36 + n * 2)
	out.encode_u32(8, 0x45564157)          # "WAVE"
	out.encode_u32(12, 0x20746d66)         # "fmt "
	out.encode_u32(16, 16)
	out.encode_u16(20, 1)                  # PCM
	out.encode_u16(22, 1)                  # mono
	out.encode_u32(24, RATE)
	out.encode_u32(28, RATE * 2)
	out.encode_u16(32, 2)
	out.encode_u16(34, 16)
	out.encode_u32(36, 0x61746164)         # "data"
	out.encode_u32(40, n * 2)
	for i in n:
		out.encode_s16(44 + i * 2, clampi(int(samples[i] * gain * 32767.0), -32768, 32767))
	return out


## Crossfade the tail (n .. n+fade) into the head so the buffer loops without a click.
static func _loopify(raw: PackedFloat32Array, n: int, fade: int) -> PackedFloat32Array:
	var out := raw.slice(0, n)
	for i in fade:
		var t := float(i) / float(fade)
		out[i] = raw[i] * t + raw[n + i] * (1.0 - t)
	return out


static func _fire_audio() -> PackedByteArray:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1701
	var n := RATE * 6
	var fade := RATE / 2
	var raw := PackedFloat32Array()
	raw.resize(n + fade)
	var brown := 0.0
	var lp := 0.0
	var crack := 0.0
	var decay := 0.99
	for i in n + fade:
		var white := rng.randf() * 2.0 - 1.0
		brown = (brown + 0.03 * white) * 0.985
		lp += 0.3 * (white - lp)
		if rng.randf() < 0.0011:
			crack = rng.randf_range(0.25, 1.0)
			decay = rng.randf_range(0.975, 0.995)
		crack *= decay
		raw[i] = brown * 1.6 + (white - lp) * crack * 0.55 + lp * 0.02
	return _wav(_loopify(raw, n, fade), 0.7)


static func _wind_audio() -> PackedByteArray:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var n := RATE * 8
	var fade := RATE
	var raw := PackedFloat32Array()
	raw.resize(n + fade)
	var a := 0.0
	var b := 0.0
	for i in n + fade:
		var t := float(i % n) / float(n)
		var m := 0.55 + 0.25 * sin(TAU * t) + 0.2 * sin(TAU * 3.0 * t + 1.0)
		var coef := 0.012 + 0.035 * m
		var white := rng.randf() * 2.0 - 1.0
		a += coef * (white - a)
		b += coef * (a - b)
		raw[i] = b * (0.35 + m)
	return _wav(_loopify(raw, n, fade), 0.6)


static func _drip_audio() -> PackedByteArray:
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var n := RATE * 8
	var out := PackedFloat32Array()
	out.resize(n)
	var times := [0.4, 1.7, 2.6, 4.1, 5.3, 6.4]
	for t0: float in times:
		var f0 := rng.randf_range(850.0, 1500.0)
		var amp := rng.randf_range(0.5, 1.0)
		for echo in 3:
			var start := int((t0 + echo * 0.13) * RATE)
			var gain := amp * pow(0.32, echo)
			var phase := 0.0
			for j in int(0.22 * RATE):
				if start + j >= n:
					break
				var t := float(j) / RATE
				var f := f0 * (1.0 + 1.4 * minf(t / 0.07, 1.0))
				phase += TAU * f / RATE
				out[start + j] += sin(phase) * exp(-t * 32.0) * gain * minf(1.0, t * 900.0)
	return _wav(out, 0.6)
