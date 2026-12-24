class_name ZoneSuggest
extends RefCounted
## Suggested zones for a map picture, computed locally from the picture alone (nothing is uploaded,
## nothing is saved here). ZoneSeg finds the areas, ZoneKinds guesses what they are.
##
##   var res := ZoneSuggest.run(img)                     # on a worker thread, about half a second
##   var mask := ZoneSuggest.to_mask(res, MapPrep.mask_size(img.get_size()))
##   var id := ZoneSuggest.label_at(res, pixel, mask_size)          # ready area below a click
##   var shape := ZoneSuggest.area_bytes(res, id, mask_size)        # its pixels, one byte each
##
## Result of run():
##   status    "ok" (at least half of the map is sure) | "unsure" | "none" (areas, but no kinds)
##   size      Vector2i of `labels` (long side ZoneSeg.LONG)
##   labels    PackedInt32Array, area number 1..n per pixel, row by row
##   areas     [{"id","kind","conf","share","bg"}], areas[id - 1] belongs to id
##   surround  {"kind","conf"} of what surrounds the rooms; kind 0 = not found
##   reason    short English note, for logs only
## Breakthrough is never suggested: a picture alone does not show it.


## Thread-safe. Works on its own copy, the picture is only read.
static func run(img: Image) -> Dictionary:
	var res := {"status": "none", "size": Vector2i.ZERO, "labels": PackedInt32Array(), "areas": [],
		"surround": {"kind": ZoneKinds.UNSET, "conf": 0.0}, "reason": "empty picture"}
	if img == null or img.is_empty():
		return res
	var small: Image = img.duplicate()
	if small.is_compressed():
		small.decompress()
	var alpha: Image = null
	if small.detect_alpha() != Image.ALPHA_NONE:
		alpha = _alpha_of(small)
	ZoneSeg.to_rgb(small)
	ZoneSeg.fit(small)
	var seg := ZoneSeg.new()
	if not seg.partition(small):
		return res
	seg.merge()
	var kinds := ZoneKinds.new()
	kinds.classify(seg, _clear_share(seg, alpha))
	var areas := []
	for i in range(1, seg.count + 1):
		areas.append({"id": i, "kind": kinds.kind[i], "conf": kinds.conf[i],
			"share": seg.area[i] / (seg.w * seg.h), "bg": kinds.is_bg[i] != 0})
	res["status"] = kinds.status
	res["size"] = Vector2i(seg.w, seg.h)
	res["labels"] = seg.labels
	res["areas"] = areas
	res["surround"] = {"kind": kinds.bg_kind, "conf": kinds.bg_conf}
	res["reason"] = kinds.reason
	return res


## True when the window should ask "What surrounds the rooms?".
static func asks_surround(res: Dictionary) -> bool:
	var s: Dictionary = res.get("surround", {})
	return res.get("status", "none") != "none" and int(s.get("kind", 0)) != ZoneKinds.UNSET \
		and float(s.get("conf", 0.0)) < ZoneKinds.SURE


## The suggestion as a zone mask (RGB8, R = kind, G = 255 where unsure). `surround` = OUTSIDE or
## ROCK: the user's answer, all surroundings become that kind and count as sure. Status "none"
## gives an empty mask (nothing set), whatever `surround` says.
static func to_mask(res: Dictionary, mask_size: Vector2i, surround := 0) -> Image:
	var size: Vector2i = res.get("size", Vector2i.ZERO)
	var to := mask_size.max(Vector2i.ONE)
	if res.get("status", "none") == "none" or size.x <= 0 or size.y <= 0:
		return Image.create_empty(to.x, to.y, false, Image.FORMAT_RGB8)
	var labels: PackedInt32Array = res["labels"]
	var areas: Array = res["areas"]
	var red := PackedByteArray()
	red.resize(areas.size() + 1)
	var green := red.duplicate()
	for a: Dictionary in areas:
		var id: int = a["id"]
		var k: int = a["kind"]
		var unsure := float(a["conf"]) < ZoneKinds.SURE or k == ZoneKinds.COVERED
		if surround != ZoneKinds.UNSET and a["bg"]:
			k = surround
			unsure = false
		red[id] = k
		green[id] = 255 if unsure and k != ZoneKinds.UNSET else 0
	var data := PackedByteArray()
	data.resize(labels.size() * 3)
	var j := 0
	for l in labels:
		data[j] = red[l]
		data[j + 1] = green[l]
		j += 3
	var mask := Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGB8, data)
	if size != to:
		mask.resize(to.x, to.y, Image.INTERPOLATE_NEAREST)
	return mask


## Number of the ready area below a pixel of a mask of `mask_size`; 0 = none.
static func label_at(res: Dictionary, px: Vector2i, mask_size: Vector2i) -> int:
	var size: Vector2i = res.get("size", Vector2i.ZERO)
	if size.x <= 0 or px.x < 0 or px.y < 0 or px.x >= mask_size.x or px.y >= mask_size.y:
		return 0
	return res["labels"][px.y * size.y / mask_size.y * size.x + px.x * size.x / mask_size.x]


## The pixels of a ready area for a mask of `mask_size`: one byte (0/1) each, row by row.
static func area_bytes(res: Dictionary, id: int, mask_size: Vector2i) -> PackedByteArray:
	var size: Vector2i = res.get("size", Vector2i.ZERO)
	var out := PackedByteArray()
	if size.x <= 0 or mask_size.x <= 0 or mask_size.y <= 0:
		return out
	var labels: PackedInt32Array = res["labels"]
	out.resize(labels.size())
	var i := labels.find(id)
	while i >= 0:
		out[i] = 1
		i = labels.find(id, i + 1)
	if size == mask_size:
		return out
	var img := Image.create_from_data(size.x, size.y, false, Image.FORMAT_L8, out)
	img.resize(mask_size.x, mask_size.y, Image.INTERPOLATE_NEAREST)
	return img.get_data()


## A shrunk RGBA copy, only its transparency is used.
static func _alpha_of(img: Image) -> Image:
	var a: Image = img.duplicate()
	if a.has_mipmaps():
		a.clear_mipmaps()
	a.convert(Image.FORMAT_RGBA8)
	ZoneSeg.halve(a)
	return a


## Transparent share per area (index = label); empty without transparency.
static func _clear_share(seg: ZoneSeg, alpha: Image) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	if alpha == null:
		return out
	out.resize(seg.count + 1)
	alpha.resize(seg.w, seg.h, Image.INTERPOLATE_BILINEAR)
	var data := alpha.get_data()
	var labels := seg.labels
	for i in labels.size():
		out[labels[i]] += 255 - data[i * 4 + 3]
	for i in range(1, seg.count + 1):
		out[i] /= 255.0 * maxf(seg.area[i], 1.0)
	return out
