class_name LibStarter
extends RefCounted
## Starter content, made once per workspace in the collection "starter" (CC0, no third-party material): light presets, tokens
## and three ambience loops drawn / synthesised here, the standard map objects (LibObjects, assets/objects) and seamless
## textures (LibTextures, assets/textures), ready-made objects with light and sound (LibObjects.finish).
## Names, tags and descriptions are English source strings in here and are written in the language
## active at generation time (LibImport.T, thread-safe). Ids and file names are fixed (they predate
## the English source language, hence "starter-asset-fackel") — look items up by id, never by name.
## Runs on a worker thread (see Library._job_thread). Item ids are stable ("starter-…") so other
## modules can reference them, e.g. Library.get_item("starter-asset-fackel").

const COL := "starter"
const SS := 4                          # supersampling factor for anti-aliased span drawing
const SOURCE := {
	"source_id": "starter", "author": "Table Imp", "license": "CC0 1.0",
	"attribution": "Made for Table Imp – free to use",     # translated in source()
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
##   starter_from  version already present in the workspace (0 = nothing yet). Only what later versions added is made.
##   starter_have  {item id: true} of the starter items that are there
## Version 3 brought new pictures for objects and textures: items that are there keep name, tags and id and get the new file
## (Library._take_new_file); items the user deleted before come back once.
static func build(ctx: LibImport.Ctx) -> void:
	var from := int(ctx.opts.get("starter_from", 0))
	if from < 1:
		_build_v1(ctx)
	if from < 3 and not ctx.cancelled():
		_build_pictures(ctx)


static func _build_pictures(ctx: LibImport.Ctx) -> void:
	var dir := ctx.root.path_join(COL)
	if not FileAccess.file_exists(dir.path_join("collection.json")):
		Store.ensure_dir(dir)
		ctx.add_collection(_collection_meta())
	var todo: Array = []
	for p: Dictionary in LibObjects.pictures():
		p["category"] = "object"
		p["extra"] = {"ppc": p["ppc"]}
		todo.append(p)
	for spec: Dictionary in LibTextures.SPECS:
		var cat := str(spec["category"])
		var tags: Array = ["Starter", LibImport.T(str(LibTextures.CATEGORY_TAGS[cat]))]
		for t: String in spec["tags"]:
			if not tags.has(LibImport.T(t)):
				tags.append(LibImport.T(t))
		var id := str(spec["id"])
		var src := LibTextures.file(spec)
		todo.append({"id": "starter-" + id, "name": LibImport.T(str(spec["name"])), "category": cat, "tags": tags, "src": src,
			"rel": "textures/%s/%s.webp" % [cat, id.substr(id.find("-") + 1)], "extra": LibTextures.meta_for(spec, AppAssets.image_size(src))})
	ctx.total += todo.size()
	for p: Dictionary in todo:
		if ctx.cancelled():
			return
		var bytes := FileAccess.get_file_as_bytes(str(p["src"]))
		if not bytes.is_empty():
			_picture_item(ctx, p, bytes)


static func _picture_item(ctx: LibImport.Ctx, p: Dictionary, bytes: PackedByteArray) -> void:
	var it := _base_item(str(p["id"]), "image", str(p["name"]), str(p["category"]), p["tags"])
	it["file"] = "files/" + str(p["rel"])
	var hash := LibImport.sha256_bytes(bytes)
	ctx.lib.call("_claim_hash", hash, it["id"])
	var size := AppAssets.image_size(str(p["src"]))
	it["meta"] = {"w": size.x, "h": size.y, "hash": hash, "size": bytes.size()}
	it["meta"].merge(p["extra"], true)
	if (ctx.opts.get("starter_have", {}) as Dictionary).has(it["id"]):
		it["new_file"] = true
	if Store.write_bytes(ctx.root.path_join(COL).path_join(str(it["file"])), bytes):
		ctx.emit(it)
	ctx.step(str(p["name"]))


static func _collection_meta() -> Dictionary:
	return {
		"id": COL, "name": LibImport.T("Starter content"),
		"description": LibImport.T("Comes with the app: light presets, tokens, objects, textures, sounds and ready-made assets."),
		"source": source(), "created": Store.now_iso(),
	}


static func source() -> Dictionary:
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
	ctx.total += LIGHTS.size() + TOKENS.size() + 3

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

	# ---- tokens
	for t: Array in TOKENS:
		if ctx.cancelled():
			return
		_image_item(ctx, "starter-token-" + str(t[0]), LibImport.T(str(t[1])), "token", _tags(["Starter", "Token"]), "tokens/%s.png" % str(t[0]), _token(Color(str(t[2])), str(t[3])))

	# ---- ambience loops
	_sound_item(ctx, "starter-snd-feuer", LibImport.T("Crackling fire"), _tags(["Starter", "Fire"]), "sounds/feuerknistern.wav", _fire_audio(), 6.0)
	_sound_item(ctx, "starter-snd-wind", LibImport.T("Wind"), _tags(["Starter", "Weather"]), "sounds/wind.wav", _wind_audio(), 8.0)
	_sound_item(ctx, "starter-snd-tropfen", LibImport.T("Dripping water"), _tags(["Starter", "Cave", "Water"]), "sounds/wassertropfen.wav", _drip_audio(), 8.0)

# ================================================================ item helpers

static func _base_item(id: String, kind: String, name: String, category: String, tags: Array) -> Dictionary:
	var it := Model.library_item(kind, name)
	it["id"] = id
	it["category"] = category
	it["tags"] = tags.duplicate()
	it["collection"] = COL
	it["source"] = source()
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
