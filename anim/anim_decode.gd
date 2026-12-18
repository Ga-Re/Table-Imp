class_name AnimDecode
extends RefCounted
## Animated pictures: decoders for GIF, APNG and animated WebP, written in GDScript because the engine has none
## (Image.load_from_file fails on GIF and animated WebP; an APNG loads as its default image only).
##
## Everything here is static, pure and safe on worker threads (the CRC table is filled once in _static_init).
## Every decoder returns the same shape:
##   {ok, error, fmt: "gif"|"apng"|"webp", w, h (source canvas), frames: Array[Image] (RGBA8, full canvas, scaled
##    to opts.max_side), delays: PackedFloat32Array (seconds per kept frame), loops (0 = forever)}
## opts: max_side (0 = keep the canvas size), max_frames (more source frames are thinned out evenly; the delays of the
## dropped frames go to the kept one before them, so the total time stays), first_only (stop after frame 0).
##
## Format rules (checked against ffmpeg's decoders, see the probe notes):
##   GIF   delay 0 / 1 cs -> 100 ms (browser rule); disposal 2 clears to TRANSPARENT; disposal 3 restores the canvas
##         from before the frame; the canvas starts transparent; interlace; LZW table frozen at 4096 entries;
##         a truncated stream keeps the frames decoded so far.
##   APNG  the IDAT is frame 0 only when an fcTL comes before it; chunks before the first IDAT (PLTE, tRNS, gAMA …)
##         are copied into every rebuilt frame PNG; dispose_op 2 on frame 0 counts as 1; blend_op 0 = source,
##         1 = over; den 0 = 100.
##   WebP  see AnimWebP.
## Caps guard against hostile files: canvas and frame size, number of source frames and, for GIF (whose LZW runs in
## GDScript), the total number of decoded pixels.

const MAX_CANVAS_PX := 4096 * 4096
const MAX_SOURCE_FRAMES := 5000
## GIF: frame pixels decoded in total before the decoder stops (about a minute of work in the worst case).
const GIF_MAX_WORK_PX := 200_000_000
const MIN_DELAY := 0.02
const PNG_SIG := [137, 80, 78, 71, 13, 10, 26, 10]

static var _crc_table := PackedInt64Array()


static func _static_init() -> void:
	var t := PackedInt64Array()
	t.resize(256)
	for n in 256:
		var c := n
		for k in 8:
			c = (0xEDB88320 ^ (c >> 1)) if (c & 1) else (c >> 1)
		t[n] = c
	_crc_table = t

# ============================================================ detection

## Possibly animated format by the first bytes (a head of 64 KB is enough): "gif" (any GIF – count the frames with
## info()), "apng" (acTL before the first IDAT), "webp" (VP8X with the animation flag), else "".
static func format_of(b: PackedByteArray) -> String:
	if b.size() >= 6 and b[0] == 0x47 and b[1] == 0x49 and b[2] == 0x46 and b[3] == 0x38:
		return "gif"
	if is_apng(b):
		return "apng"
	if AnimWebP.is_animated(b):
		return "webp"
	return ""


## Header facts of an animated picture without decoding pixels: {fmt, frames, w, h, duration (s), loops}.
## {} when the bytes are not an animation (a GIF with one frame, a plain PNG / WebP, garbage).
static func info(b: PackedByteArray) -> Dictionary:
	match format_of(b):
		"gif":
			return _gif_info(b)
		"apng":
			return _apng_info(b)
		"webp":
			var ix := AnimWebP.index(b)
			if not bool(ix.get("ok", false)) or (ix["frames"] as Array).size() < 2:
				return {}
			var dur := 0.0
			for f: Dictionary in ix["frames"]:
				dur += maxf(int(f["ms"]), 10) / 1000.0
			return {"fmt": "webp", "frames": (ix["frames"] as Array).size(), "w": int(ix["w"]), "h": int(ix["h"]), "duration": snappedf(dur, 0.001), "loops": int(ix["loops"])}
	return {}


## Decode any supported animation (format by content). See the class comment for opts and the result.
static func decode(b: PackedByteArray, opts: Dictionary = {}) -> Dictionary:
	match format_of(b):
		"gif":
			return gif(b, opts)
		"apng":
			return apng(b, opts)
		"webp":
			return webp(b, opts)
	return _result("unknown format")


## The first frame as an RGBA image (null when the bytes cannot be decoded). Stills, thumbnails, posters.
static func first_frame(b: PackedByteArray) -> Image:
	var r := decode(b, {"first_only": true})
	if not bool(r.get("ok", false)) or (r["frames"] as Array).is_empty():
		return null
	return r["frames"][0]


static func _result(error: String = "") -> Dictionary:
	return {"ok": false, "error": error, "fmt": "", "w": 0, "h": 0, "frames": [] as Array[Image], "delays": PackedFloat32Array(), "loops": 0}

# ------------------------------------------------------------ frame collection (thinning, scaling)

## Collects kept frames: every `stride`-th source frame is kept, the delays of the others are added to it.
class _Sink extends RefCounted:
	var stride := 1
	var ow := 0
	var oh := 0
	var first_only := false
	var frames: Array[Image] = []
	var delays := PackedFloat32Array()
	var n := 0

	func _init(count: int, w: int, h: int, opts: Dictionary) -> void:
		first_only = bool(opts.get("first_only", false))
		var mf := int(opts.get("max_frames", 0))
		if mf > 0 and count > mf:
			stride = ceili(float(count) / float(mf))
		var ms := int(opts.get("max_side", 0))
		var size := AnimDecode.fit_size(w, h, ms)
		ow = size.x
		oh = size.y

	## true = the source frame `n` will be kept (decode it as an image); false = only its delay counts.
	func wants() -> bool:
		return n % stride == 0

	func add(img: Image, delay: float) -> void:
		if img != null:
			if img.get_width() != ow or img.get_height() != oh:
				AnimDecode.scale_frame(img, ow, oh)
			frames.append(img)
			delays.append(delay)
		elif not delays.is_empty():
			delays[delays.size() - 1] += delay
		n += 1

	func done() -> bool:
		return first_only and not frames.is_empty()


## Size of a w x h canvas with its longest side capped at max_side (0 = no cap); never below 1 px.
static func fit_size(w: int, h: int, max_side: int) -> Vector2i:
	if max_side <= 0 or maxi(w, h) <= max_side:
		return Vector2i(maxi(1, w), maxi(1, h))
	var k := float(max_side) / float(maxi(w, h))
	return Vector2i(maxi(1, roundi(w * k)), maxi(1, roundi(h * k)))


## Scale one RGBA frame in place. Transparent pixels get their neighbours' colour first so no dark fringe is mixed in.
static func scale_frame(img: Image, w: int, h: int) -> void:
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	if img.detect_alpha() != Image.ALPHA_NONE:
		img.fix_alpha_edges()
	while img.get_width() >= w * 2 and img.get_height() >= h * 2:
		img.shrink_x2()
	if img.get_width() != w or img.get_height() != h:
		img.resize(w, h, Image.INTERPOLATE_LANCZOS if w < img.get_width() else Image.INTERPOLATE_BILINEAR)

# ============================================================ GIF

static func _gif_info(b: PackedByteArray) -> Dictionary:
	var walk := _gif_walk(b)
	if int(walk["frames"]) < 2:
		return {}
	return {"fmt": "gif", "frames": walk["frames"], "w": walk["w"], "h": walk["h"], "duration": snappedf(float(walk["duration"]), 0.001), "loops": walk["loops"]}


## Block walk without LZW: {w, h, frames, duration, loops}. Also counts frames for the decoder's thinning.
static func _gif_walk(b: PackedByteArray) -> Dictionary:
	var out := {"w": 0, "h": 0, "frames": 0, "duration": 0.0, "loops": 0}
	var n := b.size()
	if n < 13:
		return out
	out["w"] = b.decode_u16(6)
	out["h"] = b.decode_u16(8)
	var p := 13
	if b[10] & 0x80:
		p += 3 * (1 << ((b[10] & 7) + 1))
	var delay := 0.1
	while p < n:
		var c := b[p]
		p += 1
		if c == 0x3B:
			break
		elif c == 0x21:
			if p + 1 >= n:
				break
			var label := b[p]
			p += 1
			if label == 0xF9 and p + 4 < n and b[p] >= 4:
				var cs := b.decode_u16(p + 2)
				delay = 0.1 if cs < 2 else cs / 100.0
			elif label == 0xFF and p + 15 < n and b[p] == 11 and b.slice(p + 1, p + 12).get_string_from_ascii() == "NETSCAPE2.0":
				if b[p + 12] >= 3:
					out["loops"] = b.decode_u16(p + 14)
			p = _skip_blocks(b, p)
		elif c == 0x2C:
			if p + 9 > n:
				break
			var fp := b[p + 8]
			p += 9
			if fp & 0x80:
				p += 3 * (1 << ((fp & 7) + 1))
			p += 1           # LZW minimum code size
			if p > n:
				break
			p = _skip_blocks(b, p)
			out["frames"] = int(out["frames"]) + 1
			out["duration"] = float(out["duration"]) + delay
			delay = 0.1
			if int(out["frames"]) >= MAX_SOURCE_FRAMES:
				break
		else:
			break
	return out


## Position after a chain of data sub-blocks (stops at the end of the data).
static func _skip_blocks(b: PackedByteArray, p: int) -> int:
	var n := b.size()
	while p < n and b[p] != 0:
		p += b[p] + 1
	return mini(p + 1, n + 1)


static func gif(b: PackedByteArray, opts: Dictionary = {}) -> Dictionary:
	var out := _result()
	out["fmt"] = "gif"
	var n := b.size()
	if n < 13 or b[0] != 0x47 or b[1] != 0x49 or b[2] != 0x46:
		out["error"] = "not a GIF"
		return out
	var w := b.decode_u16(6)
	var h := b.decode_u16(8)
	if w <= 0 or h <= 0 or w * h > MAX_CANVAS_PX:
		out["error"] = "canvas size out of range"
		return out
	out["w"] = w
	out["h"] = h
	var walk := _gif_walk(b)
	out["loops"] = walk["loops"]
	var sink := _Sink.new(maxi(1, int(walk["frames"])), w, h, opts)
	var packed := b[10]
	var p := 13
	var gct := PackedInt32Array()
	if packed & 0x80:
		var cn := 1 << ((packed & 7) + 1)
		gct = _palette(b, p, cn)
		p += 3 * cn
	var canvas := PackedInt32Array()
	canvas.resize(w * h)              # zero = transparent
	var trans := -1
	var disposal := 0
	var delay := 0.1
	var work := 0
	var count := 0
	while p < n and not sink.done():
		var c := b[p]
		p += 1
		if c == 0x3B:
			break
		elif c == 0x21:
			if p + 1 >= n:
				break
			var label := b[p]
			p += 1
			if label == 0xF9 and p + 4 < n and b[p] >= 4:
				var pk := b[p + 1]
				disposal = (pk >> 2) & 7
				var cs := b.decode_u16(p + 2)
				delay = 0.1 if cs < 2 else cs / 100.0      # browser rule: 0 / 1 cs -> 100 ms
				trans = b[p + 4] if (pk & 1) else -1
			p = _skip_blocks(b, p)
		elif c == 0x2C:
			if p + 9 > n:
				break
			var fx := b.decode_u16(p)
			var fy := b.decode_u16(p + 2)
			var fw := b.decode_u16(p + 4)
			var fh := b.decode_u16(p + 6)
			var fp := b[p + 8]
			p += 9
			var pal := gct
			if fp & 0x80:
				var ln := 1 << ((fp & 7) + 1)
				pal = _palette(b, p, ln)
				p += 3 * ln
			if p >= n:
				break
			var interlaced := (fp & 0x40) != 0
			var min_code := clampi(b[p], 2, 11)
			p += 1
			# gather the sub-blocks
			var start := p
			var total := 0
			while p < n and b[p] != 0:
				total += b[p]
				p += b[p] + 1
			p += 1
			if fw * fh > MAX_CANVAS_PX:
				out["error"] = "frame size out of range"
				break
			work += fw * fh
			count += 1
			var keep := sink.wants()
			var saved := PackedInt32Array()
			if disposal == 3:
				saved = canvas.duplicate()
			if fw > 0 and fh > 0 and fx < w and fy < h:
				var data := PackedByteArray()
				data.resize(total)
				var q := start
				var o := 0
				while q < n and b[q] != 0:
					var len := mini(b[q], n - q - 1)
					if len <= 0 or o + len > total:
						break
					for i in len:
						data[o + i] = b[q + 1 + i]
					o += len
					q += b[q] + 1
				if o < total:
					data.resize(o)
				var idx := _lzw(data, min_code, fw * fh)
				var got := idx.size()
				var maxx := mini(fw, w - fx)
				for row in fh:
					var src_row := _deinterlace_row(row, fh) if interlaced else row
					var cy := fy + row
					if cy >= h:
						continue
					var si := src_row * fw
					if si >= got:
						continue
					var di := cy * w + fx
					var lim := mini(maxx, got - si)
					for x in lim:
						var ci := idx[si + x]
						if ci != trans and ci < pal.size():
							canvas[di + x] = pal[ci]
			if keep:
				sink.add(Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, canvas.to_byte_array()), delay)
			else:
				sink.add(null, delay)
			# dispose
			if disposal == 2:
				for row in fh:
					var cy2 := fy + row
					if cy2 >= h:
						continue
					var di2 := cy2 * w + fx
					for x in mini(fw, maxi(0, w - fx)):
						canvas[di2 + x] = 0
			elif disposal == 3:
				canvas = saved
			trans = -1
			disposal = 0
			delay = 0.1
			if work > GIF_MAX_WORK_PX or count >= MAX_SOURCE_FRAMES:
				break
		else:
			break
	out["frames"] = sink.frames
	out["delays"] = sink.delays
	out["ok"] = not sink.frames.is_empty()
	if not bool(out["ok"]) and str(out["error"]).is_empty():
		out["error"] = "no frames"
	return out


static func _palette(b: PackedByteArray, p: int, n: int) -> PackedInt32Array:
	var pal := PackedInt32Array()
	pal.resize(n)
	for i in n:
		if p + i * 3 + 2 >= b.size():
			pal.resize(i)
			break
		pal[i] = b[p + i * 3] | (b[p + i * 3 + 1] << 8) | (b[p + i * 3 + 2] << 16) | (0xFF << 24)
	return pal


## Interlaced GIF: the source row that holds display row `row` (passes 0/8, 4/8, 2/4, 1/2).
static func _deinterlace_row(row: int, h: int) -> int:
	var p1 := (h + 7) / 8
	var p2 := (h + 3) / 8
	var p3 := (h + 1) / 4
	if row % 8 == 0:
		return row / 8
	if row % 8 == 4:
		return p1 + (row - 4) / 8
	if row % 4 == 2:
		return p1 + p2 + (row - 2) / 4
	return p1 + p2 + p3 + (row - 1) / 2


## GIF LZW -> colour indices. A truncated or broken stream returns the indices decoded so far (shorter array).
static func _lzw(data: PackedByteArray, min_code: int, npix: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(npix)
	var prefix := PackedInt32Array()
	prefix.resize(4096)
	var suffix := PackedByteArray()
	suffix.resize(4096)
	var first := PackedByteArray()
	first.resize(4096)
	var stack := PackedByteArray()
	stack.resize(4097)
	var clear := 1 << min_code
	var eoi := clear + 1
	for i in clear:
		suffix[i] = i
		first[i] = i
		prefix[i] = -1
	var size := min_code + 1
	var mask := (1 << size) - 1
	var next := clear + 2
	var old := -1
	var bits := 0
	var acc := 0
	var o := 0
	var n := data.size()
	var i := 0
	while o < npix:
		while bits < size:
			if i >= n:
				out.resize(o)
				return out
			acc |= data[i] << bits
			i += 1
			bits += 8
		var code := acc & mask
		acc >>= size
		bits -= size
		if code == clear:
			size = min_code + 1
			mask = (1 << size) - 1
			next = clear + 2
			old = -1
			continue
		if code == eoi:
			break
		if old == -1:
			if code >= clear:
				break                 # broken stream: the first code must be a colour
			out[o] = code
			o += 1
			old = code
			continue
		var c := code
		var sp := 0
		if code >= next:
			if code > next:
				break                 # broken stream
			stack[sp] = first[old]    # KwKwK
			sp += 1
			c = old
		while c >= clear:
			stack[sp] = suffix[c]
			sp += 1
			c = prefix[c]
		stack[sp] = c
		sp += 1
		var fc := c
		while sp > 0 and o < npix:
			sp -= 1
			out[o] = stack[sp]
			o += 1
		if next < 4096:
			prefix[next] = old
			suffix[next] = fc
			first[next] = first[old]
			next += 1
			if next > mask and size < 12:
				size += 1
				mask = (1 << size) - 1
		old = code
	out.resize(o)
	return out

# ============================================================ APNG

static func is_apng(b: PackedByteArray) -> bool:
	if b.size() < 16 or b.slice(0, 8) != PackedByteArray(PNG_SIG):
		return false
	var p := 8
	while p + 8 <= b.size():
		var len := _be32(b, p)
		var typ := b.slice(p + 4, p + 8).get_string_from_ascii()
		if typ == "acTL":
			return true
		if typ == "IDAT" or typ == "IEND" or len < 0:
			return false
		p += 12 + len
	return false


## True when the APNG's default image (IDAT) is also its first animation frame (an fcTL comes before the IDAT):
## then Image.load_png_from_buffer gives frame 0 directly.
static func apng_default_is_frame0(b: PackedByteArray) -> bool:
	var p := 8
	while p + 8 <= b.size():
		var len := _be32(b, p)
		var typ := b.slice(p + 4, p + 8).get_string_from_ascii()
		if typ == "fcTL":
			return true
		if typ == "IDAT" or typ == "IEND":
			return false
		p += 12 + len
	return false


static func _apng_info(b: PackedByteArray) -> Dictionary:
	var p := 8
	var w := 0
	var h := 0
	var frames := 0
	var loops := 0
	var dur := 0.0
	var n := b.size()
	while p + 8 <= n:
		var len := _be32(b, p)
		if len < 0 or p + 12 + len > n:
			break
		var typ := b.slice(p + 4, p + 8).get_string_from_ascii()
		var q := p + 8
		if typ == "IHDR" and len >= 8:
			w = _be32(b, q)
			h = _be32(b, q + 4)
		elif typ == "acTL" and len >= 8:
			loops = _be32(b, q + 4)
		elif typ == "fcTL" and len >= 26:
			frames += 1
			var dn := (b[q + 20] << 8) | b[q + 21]
			var dd := (b[q + 22] << 8) | b[q + 23]
			dur += maxf(MIN_DELAY, float(dn) / float(dd if dd != 0 else 100))
		elif typ == "IEND":
			break
		p += 12 + len
	if frames < 2 or w <= 0 or h <= 0:
		return {}
	return {"fmt": "apng", "frames": frames, "w": w, "h": h, "duration": snappedf(dur, 0.001), "loops": loops}


static func apng(b: PackedByteArray, opts: Dictionary = {}) -> Dictionary:
	var out := _result()
	out["fmt"] = "apng"
	if not is_apng(b):
		out["error"] = "not an APNG"
		return out
	var p := 8
	var n := b.size()
	var ihdr := PackedByteArray()
	var pre := PackedByteArray()          # PLTE, tRNS, gAMA, sRGB, iCCP … (chunks before the IDAT)
	var fcs: Array = []                    # [{w, h, x, y, dn, dd, dispose, blend, data}]
	var cur: Dictionary = {}
	var seen_idat := false
	while p + 8 <= n:
		var len := _be32(b, p)
		if len < 0 or p + 12 + len > n:
			break
		var typ := b.slice(p + 4, p + 8).get_string_from_ascii()
		var body := b.slice(p + 8, p + 8 + len)
		match typ:
			"IHDR":
				ihdr = body
			"acTL":
				if len >= 8:
					out["loops"] = _be32(body, 4)
			"fcTL":
				if len >= 26 and fcs.size() < MAX_SOURCE_FRAMES:
					cur = {"w": _be32(body, 4), "h": _be32(body, 8), "x": _be32(body, 12), "y": _be32(body, 16),
						"dn": (body[20] << 8) | body[21], "dd": (body[22] << 8) | body[23], "dispose": body[24], "blend": body[25],
						"data": PackedByteArray()}
					fcs.append(cur)
				else:
					cur = {}
			"IDAT":
				seen_idat = true
				if not cur.is_empty():          # the IDAT is frame 0 only if an fcTL came before it
					var d0: PackedByteArray = cur["data"]   # packed arrays are copy-on-write: write back
					d0.append_array(body)
					cur["data"] = d0
			"fdAT":
				if not cur.is_empty() and len > 4:
					var d: PackedByteArray = cur["data"]
					d.append_array(body.slice(4))
					cur["data"] = d
			"IEND":
				break
			_:
				if not seen_idat and typ != "IHDR" and typ != "acTL":
					pre.append_array(b.slice(p, p + 12 + len))   # verbatim, its CRC stays valid
		p += 12 + len
	if ihdr.size() < 13 or fcs.is_empty():
		out["error"] = "no frames"
		return out
	var w := _be32(ihdr, 0)
	var h := _be32(ihdr, 4)
	if w <= 0 or h <= 0 or w * h > MAX_CANVAS_PX:
		out["error"] = "canvas size out of range"
		return out
	out["w"] = w
	out["h"] = h
	var sink := _Sink.new(fcs.size(), w, h, opts)
	var canvas := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for i in fcs.size():
		if sink.done():
			break
		var fc: Dictionary = fcs[i]
		var fw: int = fc["w"]
		var fh: int = fc["h"]
		var rect := Rect2i(int(fc["x"]), int(fc["y"]), fw, fh)
		if fw <= 0 or fh <= 0 or fw * fh > MAX_CANVAS_PX or rect.position.x < 0 or rect.position.y < 0 or rect.end.x > w or rect.end.y > h:
			out["error"] = "frame %d out of range" % i
			break
		var hdr := ihdr.duplicate()
		_put_be32(hdr, 0, fw)
		_put_be32(hdr, 4, fh)
		var png := PackedByteArray(PNG_SIG)
		png.append_array(_chunk("IHDR", hdr))
		png.append_array(pre)
		png.append_array(_chunk("IDAT", fc["data"]))
		png.append_array(_chunk("IEND", PackedByteArray()))
		var fimg := Image.new()
		if fimg.load_png_from_buffer(png) != OK or fimg.is_empty():
			out["error"] = "frame %d cannot be decoded" % i
			break
		fimg.convert(Image.FORMAT_RGBA8)
		var dispose: int = fc["dispose"]
		if i == 0 and dispose == 2:
			dispose = 1
		var prev: Image = null
		if dispose == 2:
			prev = canvas.get_region(rect)
		if int(fc["blend"]) == 0:
			canvas.blit_rect(fimg, Rect2i(0, 0, fw, fh), rect.position)
		else:
			canvas.blend_rect(fimg, Rect2i(0, 0, fw, fh), rect.position)
		var dd: int = fc["dd"] if int(fc["dd"]) != 0 else 100
		var delay := maxf(MIN_DELAY, float(fc["dn"]) / float(dd))
		sink.add(canvas.duplicate() as Image if sink.wants() else null, delay)
		if dispose == 1:
			canvas.fill_rect(rect, Color(0, 0, 0, 0))
		elif dispose == 2:
			canvas.blit_rect(prev, Rect2i(Vector2i.ZERO, rect.size), rect.position)
	out["frames"] = sink.frames
	out["delays"] = sink.delays
	out["ok"] = not sink.frames.is_empty()
	return out


static func _be32(b: PackedByteArray, p: int) -> int:
	if p + 4 > b.size():
		return -1
	return (b[p] << 24) | (b[p + 1] << 16) | (b[p + 2] << 8) | b[p + 3]


static func _put_be32(b: PackedByteArray, p: int, v: int) -> void:
	b[p] = (v >> 24) & 0xFF
	b[p + 1] = (v >> 16) & 0xFF
	b[p + 2] = (v >> 8) & 0xFF
	b[p + 3] = v & 0xFF


## CRC-32 (PNG / zlib polynomial). The table is built once when the class loads: safe on worker threads.
static func crc32(data: PackedByteArray) -> int:
	var t := _crc_table
	var crc := 0xFFFFFFFF
	for byte in data:
		crc = t[(crc ^ byte) & 0xFF] ^ (crc >> 8)
	return crc ^ 0xFFFFFFFF


static func _chunk(typ: String, body: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(8)
	_put_be32(out, 0, body.size())
	var tb := typ.to_ascii_buffer()
	for i in 4:
		out[4 + i] = tb[i]
	out.append_array(body)
	var crc_in := tb.duplicate()
	crc_in.append_array(body)
	var tail := PackedByteArray([0, 0, 0, 0])
	_put_be32(tail, 0, crc32(crc_in))
	out.append_array(tail)
	return out

# ============================================================ animated WebP

static func webp(b: PackedByteArray, opts: Dictionary = {}) -> Dictionary:
	var out := _result()
	out["fmt"] = "webp"
	var ix := AnimWebP.index(b)
	if not bool(ix.get("ok", false)):
		out["error"] = str(ix.get("error", "not an animated WebP"))
		return out
	var w: int = ix["w"]
	var h: int = ix["h"]
	if w <= 0 or h <= 0 or w * h > MAX_CANVAS_PX:
		out["error"] = "canvas size out of range"
		return out
	out["w"] = w
	out["h"] = h
	out["loops"] = ix["loops"]
	var list: Array = ix["frames"]
	var sink := _Sink.new(list.size(), w, h, opts)
	var canonical := AnimWebP.is_canonical(ix)
	var canvas: Image = null if canonical else Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for i in mini(list.size(), MAX_SOURCE_FRAMES):
		if sink.done():
			break
		var f: Dictionary = list[i]
		var delay := maxf(int(f["ms"]), 10) / 1000.0
		if canonical:
			# full-canvas frames that replace the canvas: only the kept ones need decoding
			if not sink.wants():
				sink.add(null, delay)
				continue
			var full := AnimWebP.frame_image(b, f)
			if full == null:
				out["error"] = "frame %d cannot be decoded" % i
				break
			sink.add(full, delay)
			continue
		var fimg := AnimWebP.frame_image(b, f)
		if fimg == null:
			out["error"] = "frame %d cannot be decoded" % i
			break
		var rect := Rect2i(int(f["x"]), int(f["y"]), int(f["w"]), int(f["h"]))
		if (int(f["flags"]) & 0x02) != 0:      # do not blend
			canvas.blit_rect(fimg, Rect2i(Vector2i.ZERO, rect.size), rect.position)
		else:
			canvas.blend_rect(fimg, Rect2i(Vector2i.ZERO, rect.size), rect.position)
		sink.add(canvas.duplicate() as Image if sink.wants() else null, delay)
		if (int(f["flags"]) & 0x01) != 0:      # dispose to background (transparent, as browsers do)
			canvas.fill_rect(rect, Color(0, 0, 0, 0))
	out["frames"] = sink.frames
	out["delays"] = sink.delays
	out["ok"] = not sink.frames.is_empty()
	return out
