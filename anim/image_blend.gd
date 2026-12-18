class_name ImageBlend
extends RefCounted
## Blend mode of a picture, BAKED into its pixels (alpha) on the CPU – not a shader – so the GM map, the TV, the second
## level view, thumbnails and the UI all show exactly the same thing and map lighting keeps working.
## Static, pure, worker-safe. Order everywhere: bake (apply) -> fix_alpha_edges (done by apply) -> mipmaps.
##
## A blend record (library item.meta.blend; none / {} = normal):
##   {mode: "normal" | "screen" | "multiply" | "key", color: "#rrggbb", tolerance: 0..1, softness: 0..1, despill?: 0..1}
##   screen    black vanishes: "unmultiply" from the brightest channel, a = max(r, g, b), rgb = c / a. Over any ground
##             this gives c + ground * (1 - a): the same as screen for grey / white glows, never over-saturated.
##   multiply  white vanishes (art composited over white, undone): a = 1 - min(r, g, b), rgb = (c - (1 - a)) / a.
##             Black ink stays opaque black, grey becomes black with partial alpha.
##   key       colour key in YCbCr: a coloured key (green, magenta, blue) mostly by chroma distance, so shadows and
##             highlights on the key colour go too; a grey key (black, white) by full distance. alpha =
##             smoothstep(tolerance, tolerance + softness, distance); despill removes key chroma near the key only.
## All maths on sRGB values (the app has no HDR 2D), as image editors do.

const MODES := ["normal", "screen", "multiply", "key"]
const DEFAULT_COLOR := "#00ff00"
const DEFAULT_TOLERANCE := 0.15
const DEFAULT_SOFTNESS := 0.10
const DEFAULT_DESPILL := 0.5


## A clean record: unknown modes -> normal ({}); values clamped; the colour as "#rrggbb". Only the key mode keeps
## colour / tolerance / softness / despill.
static func normalized(blend: Variant) -> Dictionary:
	if not (blend is Dictionary):
		return {}
	var b: Dictionary = blend
	var mode := str(b.get("mode", "normal"))
	if not MODES.has(mode) or mode == "normal":
		return {}
	var out := {"mode": mode}
	if mode == "key":
		var c := Color.html(str(b.get("color", DEFAULT_COLOR))) if Color.html_is_valid(str(b.get("color", DEFAULT_COLOR))) else Color.html(DEFAULT_COLOR)
		out["color"] = "#" + c.to_html(false)
		out["tolerance"] = snappedf(clampf(_f(b.get("tolerance"), DEFAULT_TOLERANCE), 0.0, 1.0), 0.001)
		out["softness"] = snappedf(clampf(_f(b.get("softness"), DEFAULT_SOFTNESS), 0.0, 1.0), 0.001)
		if b.has("despill"):
			out["despill"] = snappedf(clampf(_f(b.get("despill"), DEFAULT_DESPILL), 0.0, 1.0), 0.001)
	return out


static func _f(v: Variant, d: float) -> float:
	if v is float or v is int:
		return float(v)
	if v is String and (v as String).is_valid_float():
		return (v as String).to_float()
	return d


## Short stable hash of a blend record for cache keys: "" for normal / empty / invalid.
static func hash_of(blend: Variant) -> String:
	var n := normalized(blend)
	if n.is_empty():
		return ""
	var s := str(n["mode"])
	if s == "key":
		s += "|%s|%.3f|%.3f|%.3f" % [n["color"], n["tolerance"], n["softness"], float(n.get("despill", DEFAULT_DESPILL))]
	return s.md5_text().left(10)


## Eyedropper: the colour under `uv` (0..1 on the picture), averaged over a 3 x 3 block so one noisy pixel does not
## decide. Opaque; black for an empty image.
static func pick_color(img: Image, uv: Vector2) -> Color:
	if img == null or img.is_empty():
		return Color.BLACK
	var src := img
	if img.is_compressed():
		src = img.duplicate() as Image
		src.decompress()
	var w := src.get_width()
	var h := src.get_height()
	var cx := clampi(int(uv.x * w), 0, w - 1)
	var cy := clampi(int(uv.y * h), 0, h - 1)
	var acc := Color(0, 0, 0, 0)
	var n := 0
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var x := cx + dx
			var y := cy + dy
			if x < 0 or y < 0 or x >= w or y >= h:
				continue
			var c := src.get_pixel(x, y)
			acc += Color(c.r, c.g, c.b, 1.0)
			n += 1
	if n == 0:
		return Color.BLACK
	return Color(acc.r / n, acc.g / n, acc.b / n, 1.0)


## Bake the blend into `img` in place (converted to RGBA8; a mip chain is rebuilt if it had one). Normal = no-op.
## Ends with fix_alpha_edges() so transparent pixels carry their neighbours' colour (no dark fringes in the mips).
static func apply(img: Image, blend: Variant) -> void:
	var b := normalized(blend)
	if b.is_empty() or img == null or img.is_empty():
		return
	var had_mips := img.has_mipmaps()
	if img.is_compressed():
		img.decompress()
	if had_mips:
		img.clear_mipmaps()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	var data := img.get_data().to_int32_array()      # one int per pixel: r | g << 8 | b << 16 | a << 24
	match str(b["mode"]):
		"screen":
			data = _screen(data)
		"multiply":
			data = _multiply(data)
		"key":
			data = _key(data, Color.html(str(b["color"])), float(b["tolerance"]), float(b["softness"]), float(b.get("despill", DEFAULT_DESPILL)))
	img.set_data(img.get_width(), img.get_height(), false, Image.FORMAT_RGBA8, data.to_byte_array())
	img.fix_alpha_edges()
	if had_mips:
		img.generate_mipmaps()


# The loops below run in GDScript (about 1 µs per new colour). Art repeats its colours (flat areas, palettes, black
# backgrounds), so every result is remembered per call (MEMO_MAX colours); when the first MEMO_PROBE pixels show
# mostly new colours (noise, video grain) the memo is switched off.
const MEMO_MAX := 65536
const MEMO_PROBE := 16384


## Black vanishes: alpha from the brightest channel, colour divided by it.
static func _screen(px: PackedInt32Array) -> PackedInt32Array:
	var n := px.size()
	var memo := {}
	var use_memo := true
	var hits := 0
	for i in n:
		var v := px[i]
		if use_memo:
			if memo.has(v):
				px[i] = memo[v]
				hits += 1
				continue
			if i == MEMO_PROBE and hits < MEMO_PROBE / 2:
				use_memo = false
				memo.clear()
		var r := v & 0xFF
		var g := (v >> 8) & 0xFF
		var bl := (v >> 16) & 0xFF
		var m := r if r > g else g
		if bl > m:
			m = bl
		var o := v
		if m == 0:
			o = 0
		elif m < 255:
			var h := m >> 1
			var a := (v >> 24) & 0xFF
			o = ((r * 255 + h) / m) | (((g * 255 + h) / m) << 8) | (((bl * 255 + h) / m) << 16) | (((a * m + 127) / 255) << 24)
		px[i] = o
		if use_memo and memo.size() < MEMO_MAX:
			memo[v] = o
	return px


## White vanishes: alpha from the darkest channel, colour un-mixed from white.
static func _multiply(px: PackedInt32Array) -> PackedInt32Array:
	var n := px.size()
	var memo := {}
	var use_memo := true
	var hits := 0
	for i in n:
		var v := px[i]
		if use_memo:
			if memo.has(v):
				px[i] = memo[v]
				hits += 1
				continue
			if i == MEMO_PROBE and hits < MEMO_PROBE / 2:
				use_memo = false
				memo.clear()
		var r := v & 0xFF
		var g := (v >> 8) & 0xFF
		var bl := (v >> 16) & 0xFF
		var mn := r if r < g else g
		if bl < mn:
			mn = bl
		var a := 255 - mn
		var o := v
		if a == 0:
			o = 0
		elif mn > 0:
			var h := a >> 1
			var a0 := (v >> 24) & 0xFF
			o = (((r - mn) * 255 + h) / a) | ((((g - mn) * 255 + h) / a) << 8) | ((((bl - mn) * 255 + h) / a) << 16) | (((a0 * a + 127) / 255) << 24)
		px[i] = o
		if use_memo and memo.size() < MEMO_MAX:
			memo[v] = o
	return px


## Colour key in YCbCr (BT.601) with smoothstep edge and despill.
static func _key(px: PackedInt32Array, key: Color, tol: float, soft: float, despill: float) -> PackedInt32Array:
	var ky := 0.299 * key.r + 0.587 * key.g + 0.114 * key.b
	var kb := -0.168736 * key.r - 0.331264 * key.g + 0.5 * key.b
	var kr := 0.5 * key.r - 0.418688 * key.g - 0.081312 * key.b
	var sat := clampf(sqrt(kb * kb + kr * kr) * 4.0, 0.0, 1.0)   # 0 = grey key (black / white), 1 = coloured key
	var wy := lerpf(1.0, 0.25, sat)                              # coloured keys: brightness matters little
	var klen := sqrt(kb * kb + kr * kr)
	var kdb := kb / klen if klen > 0.000001 else 0.0
	var kdr := kr / klen if klen > 0.000001 else 0.0
	var e0 := tol
	var e1 := tol + maxf(soft, 0.0001)
	var inv := 1.0 / (e1 - e0)
	var n0 := tol
	var n1 := tol + soft * 3.0 + 0.15
	var ninv := 1.0 / (n1 - n0)
	var do_spill := sat > 0.0 and despill > 0.0
	var k255 := 1.0 / 255.0
	var n := px.size()
	var memo := {}
	var use_memo := true
	var hits := 0
	for i in n:
		var v := px[i]
		var a0 := (v >> 24) & 0xFF
		if a0 == 0:
			continue
		if use_memo:
			if memo.has(v):
				px[i] = memo[v]
				hits += 1
				continue
			if i >= MEMO_PROBE and memo.size() >= MEMO_PROBE and hits < MEMO_PROBE / 2:
				use_memo = false
				memo.clear()
		var ri := v & 0xFF
		var gi := (v >> 8) & 0xFF
		var bi := (v >> 16) & 0xFF
		var r := ri * k255
		var g := gi * k255
		var bl := bi * k255
		var y := 0.299 * r + 0.587 * g + 0.114 * bl
		var cb := -0.168736 * r - 0.331264 * g + 0.5 * bl
		var cr := 0.5 * r - 0.418688 * g - 0.081312 * bl
		var dy := (y - ky) * wy
		var db := cb - kb
		var dr := cr - kr
		var dist := sqrt(dy * dy + db * db + dr * dr)
		var o := v
		if dist <= e0:
			o = v & 0x00FFFFFF
		else:
			var alpha := 1.0
			if dist < e1:
				var t := (dist - e0) * inv
				alpha = t * t * (3.0 - 2.0 * t)
			if do_spill and dist < n1:
				var sp := cb * kdb + cr * kdr
				if sp > 0.0:
					var near := 1.0
					if dist > n0:
						var t2 := (dist - n0) * ninv
						near = 1.0 - t2 * t2 * (3.0 - 2.0 * t2)
					var f := sp * despill * near * sat
					cb -= kdb * f
					cr -= kdr * f
					ri = clampi(roundi((y + 1.402 * cr) * 255.0), 0, 255)
					gi = clampi(roundi((y - 0.344136 * cb - 0.714136 * cr) * 255.0), 0, 255)
					bi = clampi(roundi((y + 1.772 * cb) * 255.0), 0, 255)
			var ao := a0 if alpha >= 1.0 else roundi(a0 * alpha)
			o = ri | (gi << 8) | (bi << 16) | (ao << 24)
		px[i] = o
		if use_memo and memo.size() < MEMO_MAX:
			memo[v] = o
	return px
