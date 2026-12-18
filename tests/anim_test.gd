extends Node
## Token art A1: animated pictures and blend. Decoders (GIF, APNG, animated WebP) on fixtures built here, the
## canonical WebP muxer, the blend modes (pixel checks), AnimFrames, the memory plan, and the Library API
## (request_anim cache + caps, set_blend invalidation, get_texture still, thumbnails with blend, budget).
##   DMC_WORKSPACE=$(mktemp -d) tools/godot.sh -s res://tools/test.gd -- res://tests/anim_test.gd

var failures := 0
var _dir := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func near(a: float, b: float, eps: float = 0.02) -> bool:
	return absf(a - b) <= eps


func cnear(a: Color, b: Color, eps: float = 0.03) -> bool:
	return near(a.r, b.r, eps) and near(a.g, b.g, eps) and near(a.b, b.b, eps) and near(a.a, b.a, eps)


func run() -> void:
	await Library.wait_idle()
	_dir = App.cache_dir("animtest")
	Store.ensure_dir(_dir)
	_test_crc()
	_test_gif()
	_test_gif_lzw()
	_test_gif_dispose3_interlace()
	_test_apng()
	_test_webp()
	_test_thin_and_scale()
	_test_blend()
	_test_frames_and_plan()
	_test_odd_input()
	await _test_library()
	await _test_review_fix_a()
	print("anim_test: %d failures" % failures)

# ------------------------------------------------------------------ fixture writers

## Proper GIF LZW (dictionary, growing code size, clear when the table is full).
static func lzw_encode(idx: PackedByteArray, min_code: int) -> PackedByteArray:
	var out := PackedByteArray()
	var acc := 0
	var nbits := 0
	var clear := 1 << min_code
	var eoi := clear + 1
	var size := min_code + 1
	var next := clear + 2
	var dict := {}
	var codes: Array[int] = [clear]
	var sizes: Array[int] = [size]
	var prefix := -1
	for px in idx:
		if prefix == -1:
			prefix = px
			continue
		var key := prefix * 256 + px
		if dict.has(key):
			prefix = dict[key]
			continue
		codes.append(prefix)
		sizes.append(size)
		if next < 4096:
			dict[key] = next
			next += 1
			if next > (1 << size) and size < 12:
				size += 1
		else:
			codes.append(clear)
			sizes.append(size)
			dict.clear()
			next = clear + 2
			size = min_code + 1
		prefix = px
	if prefix != -1:
		codes.append(prefix)
		sizes.append(size)
	codes.append(eoi)
	sizes.append(size)
	for i in codes.size():
		acc |= codes[i] << nbits
		nbits += sizes[i]
		while nbits >= 8:
			out.append(acc & 0xFF)
			acc >>= 8
			nbits -= 8
	if nbits > 0:
		out.append(acc & 0xFF)
	return out


static func _u16(b: PackedByteArray, v: int) -> void:
	b.append(v & 0xFF)
	b.append((v >> 8) & 0xFF)


## frames: [{x, y, w, h, idx: PackedByteArray (row-major), cs (delay), disposal, trans (-1 none), interlace}]
static func gif_bytes(w: int, h: int, pal: Array, frames: Array, loops: int = -1) -> PackedByteArray:
	var b := "GIF89a".to_ascii_buffer()
	_u16(b, w)
	_u16(b, h)
	var bits := 1
	while (1 << bits) < pal.size():
		bits += 1
	b.append(0x80 | ((bits - 1) << 4) | (bits - 1))
	b.append(0)
	b.append(0)
	for i in 1 << bits:
		var c: Color = pal[i] if i < pal.size() else Color.BLACK
		b.append(c.r8)
		b.append(c.g8)
		b.append(c.b8)
	if loops >= 0:
		b.append_array(PackedByteArray([0x21, 0xFF, 11]))
		b.append_array("NETSCAPE2.0".to_ascii_buffer())
		b.append_array(PackedByteArray([3, 1]))
		_u16(b, loops)
		b.append(0)
	var min_code := maxi(2, bits)
	for f: Dictionary in frames:
		var trans := int(f.get("trans", -1))
		b.append_array(PackedByteArray([0x21, 0xF9, 4, (int(f.get("disposal", 0)) << 2) | (1 if trans >= 0 else 0)]))
		_u16(b, int(f.get("cs", 10)))
		b.append(maxi(trans, 0))
		b.append(0)
		b.append(0x2C)
		_u16(b, int(f["x"]))
		_u16(b, int(f["y"]))
		_u16(b, int(f["w"]))
		_u16(b, int(f["h"]))
		var inter := bool(f.get("interlace", false))
		b.append(0x40 if inter else 0)
		var idx: PackedByteArray = f["idx"]
		if inter:
			var fw := int(f["w"])
			var fh := int(f["h"])
			var order: Array[int] = []
			for start_step: Array in [[0, 8], [4, 8], [2, 4], [1, 2]]:
				var r: int = start_step[0]
				while r < fh:
					order.append(r)
					r += int(start_step[1])
			var re := PackedByteArray()
			for r in order:
				re.append_array(idx.slice(r * fw, r * fw + fw))
			idx = re
		b.append(min_code)
		var data := lzw_encode(idx, min_code)
		var p := 0
		while p < data.size():
			var n := mini(255, data.size() - p)
			b.append(n)
			b.append_array(data.slice(p, p + n))
			p += n
		b.append(0)
	b.append(0x3B)
	return b


static func _be(b: PackedByteArray, v: int) -> void:
	b.append((v >> 24) & 0xFF)
	b.append((v >> 16) & 0xFF)
	b.append((v >> 8) & 0xFF)
	b.append(v & 0xFF)


static func png_chunk(typ: String, body: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	_be(out, body.size())
	var tb := typ.to_ascii_buffer()
	out.append_array(tb)
	out.append_array(body)
	var crc_in := tb.duplicate()
	crc_in.append_array(body)
	_be(out, AnimDecode.crc32(crc_in))
	return out


## IDAT data of an RGBA8 image saved by the engine (one zlib stream).
static func idat_of(img: Image) -> PackedByteArray:
	var png := img.save_png_to_buffer()
	var out := PackedByteArray()
	var p := 8
	while p + 8 <= png.size():
		var len := (png[p] << 24) | (png[p + 1] << 16) | (png[p + 2] << 8) | png[p + 3]
		if png.slice(p + 4, p + 8).get_string_from_ascii() == "IDAT":
			out.append_array(png.slice(p + 8, p + 8 + len))
		p += 12 + len
	return out


## frames: [{img (RGBA8, frame size), x, y, dn, dd, dispose, blend}]. hidden_default: a magenta default image that is
## not part of the animation comes first.
static func apng_bytes(w: int, h: int, frames: Array, hidden_default: bool = false, loops: int = 0) -> PackedByteArray:
	var b := PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10])
	var ihdr := PackedByteArray()
	_be(ihdr, w)
	_be(ihdr, h)
	ihdr.append_array(PackedByteArray([8, 6, 0, 0, 0]))
	b.append_array(png_chunk("IHDR", ihdr))
	var actl := PackedByteArray()
	_be(actl, frames.size())
	_be(actl, loops)
	b.append_array(png_chunk("acTL", actl))
	if hidden_default:
		var dimg := Image.create(w, h, false, Image.FORMAT_RGBA8)
		dimg.fill(Color.MAGENTA)
		b.append_array(png_chunk("IDAT", idat_of(dimg)))
	var seq := 0
	for i in frames.size():
		var f: Dictionary = frames[i]
		var img: Image = f["img"]
		var fc := PackedByteArray()
		_be(fc, seq)
		seq += 1
		_be(fc, img.get_width())
		_be(fc, img.get_height())
		_be(fc, int(f.get("x", 0)))
		_be(fc, int(f.get("y", 0)))
		fc.append_array(PackedByteArray([0, int(f.get("dn", 1)), 0, int(f.get("dd", 10)), int(f.get("dispose", 0)), int(f.get("blend", 0))]))
		b.append_array(png_chunk("fcTL", fc))
		var data := idat_of(img)
		if i == 0 and not hidden_default:
			b.append_array(png_chunk("IDAT", data))
		else:
			var fd := PackedByteArray()
			_be(fd, seq)
			seq += 1
			fd.append_array(data)
			b.append_array(png_chunk("fdAT", fd))
	b.append_array(png_chunk("IEND", PackedByteArray()))
	return b


static func solid(w: int, h: int, c: Color) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(c)
	return img


static func px(img: Image, x: int, y: int) -> Color:
	return img.get_pixel(x, y)

# ------------------------------------------------------------------ decoders

func _test_crc() -> void:
	check(AnimDecode.crc32("IEND".to_ascii_buffer()) == 0xAE426082, "crc32 of IEND")


const PAL := [Color(0, 0, 0), Color(1, 0, 0), Color(0, 1, 0), Color(0, 0, 1)]


func _test_gif() -> void:
	var full := PackedByteArray()
	full.resize(8 * 6)
	full.fill(1)                                       # red
	var sub := PackedByteArray([2, 0, 2, 0, 3, 0])       # 3 x 2 at (2, 1): green . green / . blue .  (0 = transparent)
	var frames := [
		{"x": 0, "y": 0, "w": 8, "h": 6, "idx": full, "cs": 10},
		{"x": 2, "y": 1, "w": 3, "h": 2, "idx": sub, "cs": 25, "disposal": 2, "trans": 0},
		{"x": 0, "y": 0, "w": 1, "h": 1, "idx": PackedByteArray([3]), "cs": 0},
	]
	var b := gif_bytes(8, 6, PAL, frames, 3)
	check(AnimDecode.format_of(b) == "gif", "gif sniffed")
	var info := AnimDecode.info(b)
	check(int(info.get("frames", 0)) == 3 and int(info.get("w", 0)) == 8 and int(info.get("h", 0)) == 6, "gif info frames / size: %s" % str(info))
	check(near(float(info.get("duration", 0.0)), 0.45, 0.001) and int(info.get("loops", -1)) == 3, "gif info duration (0 cs = 100 ms) and loops: %s" % str(info))
	var r := AnimDecode.gif(b)
	check(bool(r["ok"]) and (r["frames"] as Array).size() == 3, "gif decodes 3 frames (%s)" % str(r["error"]))
	if (r["frames"] as Array).size() < 3:
		return
	var f0: Image = r["frames"][0]
	var f1: Image = r["frames"][1]
	var f2: Image = r["frames"][2]
	check(cnear(px(f0, 5, 5), Color.RED), "frame 0 red")
	check(cnear(px(f1, 2, 1), Color.GREEN) and cnear(px(f1, 4, 1), Color.GREEN) and cnear(px(f1, 3, 2), Color.BLUE), "frame 1 draws its sub-rectangle")
	check(cnear(px(f1, 3, 1), Color.RED), "frame 1: transparent index keeps the frame below")
	check(px(f2, 2, 1).a < 0.01 and px(f2, 3, 2).a < 0.01, "disposal 2 clears to transparent")
	check(cnear(px(f2, 0, 0), Color.BLUE) and cnear(px(f2, 6, 4), Color.RED), "frame 2 on the kept canvas")
	var d: PackedFloat32Array = r["delays"]
	check(near(d[0], 0.1, 0.001) and near(d[1], 0.25, 0.001) and near(d[2], 0.1, 0.001), "gif delays %s" % str(d))
	var first := AnimDecode.first_frame(b)
	check(first != null and cnear(px(first, 1, 1), Color.RED), "first frame")
	# truncated in the middle of the last frame: the frames before it survive
	var cut := b.slice(0, b.size() - 6)
	var rc := AnimDecode.gif(cut)
	check(bool(rc["ok"]) and (rc["frames"] as Array).size() >= 2, "truncated gif keeps its frames (%d)" % (rc["frames"] as Array).size())
	# garbage and a single-frame GIF are not animations
	check(AnimDecode.info("GIF89a".to_ascii_buffer()).is_empty(), "6-byte GIF: no info")
	check(not bool(AnimDecode.gif("GIF89a".to_ascii_buffer())["ok"]), "6-byte GIF does not decode")
	var one := gif_bytes(8, 6, PAL, [frames[0]])
	check(AnimDecode.info(one).is_empty(), "one frame is no animation")
	Store.write_bytes(_dir.path_join("three.gif"), b)


## Noise through the real LZW path: table growth, KwKwK, clear on a full table.
func _test_gif_lzw() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var w := 96
	var h := 80
	var idx := PackedByteArray()
	idx.resize(w * h)
	for i in idx.size():
		idx[i] = rng.randi_range(0, 3) if (i / 17) % 3 != 0 else 2     # noise with runs (KwKwK)
	var b := gif_bytes(w, h, PAL, [{"x": 0, "y": 0, "w": w, "h": h, "idx": idx, "cs": 5}, {"x": 0, "y": 0, "w": w, "h": h, "idx": idx, "cs": 5}])
	var r := AnimDecode.gif(b)
	check(bool(r["ok"]), "noise gif decodes")
	if not bool(r["ok"]):
		return
	var img: Image = r["frames"][0]
	var bad := 0
	for i in idx.size():
		var c := px(img, i % w, i / w)
		if not cnear(c, PAL[idx[i]], 0.01):
			bad += 1
	check(bad == 0, "LZW round trip exact (%d wrong pixels)" % bad)


func _test_gif_dispose3_interlace() -> void:
	var full := PackedByteArray()
	full.resize(8 * 6)
	full.fill(1)
	var green := PackedByteArray()
	green.resize(4)
	green.fill(2)
	var b := gif_bytes(8, 6, PAL, [
		{"x": 0, "y": 0, "w": 8, "h": 6, "idx": full},
		{"x": 2, "y": 1, "w": 2, "h": 2, "idx": green, "disposal": 3},
		{"x": 7, "y": 5, "w": 1, "h": 1, "idx": PackedByteArray([3])},
	])
	var r := AnimDecode.gif(b)
	check(bool(r["ok"]) and (r["frames"] as Array).size() == 3, "dispose-3 gif decodes")
	if (r["frames"] as Array).size() == 3:
		check(cnear(px(r["frames"][1], 2, 1), Color.GREEN), "frame with disposal 3 shown")
		check(cnear(px(r["frames"][2], 2, 1), Color.RED) and cnear(px(r["frames"][2], 7, 5), Color.BLUE), "disposal 3 restores the canvas")
	# interlaced: display row r has colour index r % 3 + 1
	var w := 5
	var h := 11
	var idx := PackedByteArray()
	for y in h:
		for x in w:
			idx.append(y % 3 + 1)
	var bi := gif_bytes(w, h, PAL, [{"x": 0, "y": 0, "w": w, "h": h, "idx": idx, "interlace": true}, {"x": 0, "y": 0, "w": 1, "h": 1, "idx": PackedByteArray([1])}])
	var ri := AnimDecode.gif(bi)
	var ok := bool(ri["ok"])
	if ok:
		var img: Image = ri["frames"][0]
		for y in h:
			if not cnear(px(img, 3, y), PAL[y % 3 + 1], 0.01):
				ok = false
	check(ok, "interlaced rows land in display order")


func _test_apng() -> void:
	var red := solid(8, 6, Color.RED)
	var half := solid(3, 2, Color(0, 0, 1, 0.5))
	var green := solid(2, 2, Color.GREEN)
	var frames := [
		{"img": red, "dn": 1, "dd": 10},
		{"img": half, "x": 2, "y": 1, "dn": 25, "dd": 100, "blend": 1, "dispose": 1},     # OVER, then cleared
		{"img": green, "x": 6, "y": 4, "dn": 1, "dd": 0, "blend": 0},                    # SOURCE; den 0 = 100
	]
	var b := apng_bytes(8, 6, frames, false, 2)
	check(AnimDecode.is_apng(b) and AnimDecode.format_of(b) == "apng", "apng sniffed")
	var info := AnimDecode.info(b)
	check(int(info.get("frames", 0)) == 3 and int(info.get("loops", -1)) == 2 and near(float(info.get("duration", 0.0)), 0.37, 0.001), "apng info %s" % str(info))
	var r := AnimDecode.apng(b)
	check(bool(r["ok"]) and (r["frames"] as Array).size() == 3, "apng decodes 3 frames (%s)" % str(r["error"]))
	if (r["frames"] as Array).size() == 3:
		var f1: Image = r["frames"][1]
		var c := px(f1, 3, 1)
		check(near(c.a, 1.0) and near(c.r, 0.5, 0.03) and near(c.b, 0.5, 0.03), "blend OVER mixes with the frame below: %s" % str(c))
		var f2: Image = r["frames"][2]
		check(px(f2, 3, 1).a < 0.01, "dispose 1 clears the rectangle to transparent")
		check(cnear(px(f2, 7, 5), Color.GREEN) and cnear(px(f2, 0, 0), Color.RED), "SOURCE frame at its offset")
		var d: PackedFloat32Array = r["delays"]
		check(near(d[0], 0.1, 0.001) and near(d[1], 0.25, 0.001) and near(d[2], 0.02, 0.001), "apng delays %s" % str(d))
	# the default image is NOT frame 0 when no fcTL comes before the IDAT: the still is frame 0 of the animation
	var hid := apng_bytes(8, 6, frames, true)
	check(not AnimDecode.apng_default_is_frame0(hid) and AnimDecode.apng_default_is_frame0(b), "hidden default image detected")
	var rh := AnimDecode.apng(hid)
	check(bool(rh["ok"]) and (rh["frames"] as Array).size() == 3 and cnear(px(rh["frames"][0], 4, 4), Color.RED), "hidden default image is not a frame")
	Store.write_bytes(_dir.path_join("hidden.png"), hid)
	var still := LibImport.load_image(_dir.path_join("hidden.png"))
	check(still != null and cnear(px(still, 4, 4), Color.RED), "load_image of an APNG with a hidden default gives frame 0")
	Store.write_bytes(_dir.path_join("three.png"), b)


func _test_webp() -> void:
	# canonical round trip (lossless)
	var a := solid(10, 8, Color(1, 0, 0, 1))
	a.fill_rect(Rect2i(0, 0, 3, 3), Color(0, 0, 0, 0))
	var bimg := solid(10, 8, Color(0, 0.5, 1, 1))
	var c := solid(10, 8, Color(1, 1, 1, 0.5))
	var data := AnimWebP.encode([a, bimg, c], PackedFloat32Array([0.05, 0.12, 0.3]), 4)
	check(AnimWebP.is_animated(data) and AnimDecode.format_of(data) == "webp", "written file is an animated WebP")
	var ix := AnimWebP.index(data)
	check(bool(ix["ok"]) and int(ix["w"]) == 10 and int(ix["h"]) == 8 and int(ix["loops"]) == 4 and (ix["frames"] as Array).size() == 3, "index: %s" % str(ix.get("error")))
	check(AnimWebP.is_canonical(ix), "writer output is canonical")
	var r := AnimDecode.webp(data)
	check(bool(r["ok"]) and (r["frames"] as Array).size() == 3, "animated webp decodes")
	if (r["frames"] as Array).size() == 3:
		check(px(r["frames"][0], 1, 1).a < 0.01 and cnear(px(r["frames"][0], 6, 6), Color.RED, 0.005), "lossless frame 0 exact")
		check(cnear(px(r["frames"][1], 2, 2), Color(0, 0.5, 1, 1), 0.005), "lossless frame 1 exact")
		check(near(px(r["frames"][2], 5, 5).a, 0.5, 0.005), "lossless alpha exact")
		var d: PackedFloat32Array = r["delays"]
		check(near(d[0], 0.05, 0.0011) and near(d[1], 0.12, 0.0011) and near(d[2], 0.3, 0.0011), "webp delays %s" % str(d))
	# the engine cannot load it, load_image can (frame 0) – the "animated WebP renders as initials" bug
	Store.write_bytes(_dir.path_join("anim.webp"), data)
	var still := LibImport.load_image(_dir.path_join("anim.webp"))
	check(still != null and still.get_width() == 10 and cnear(px(still, 6, 6), Color.RED, 0.005), "load_image gives frame 0 of an animated WebP")
	# lossy with alpha (video frames): ALPH + VP8 behind VP8X
	var lossy := AnimWebP.encode([a, bimg], PackedFloat32Array([0.1, 0.1]), 0, true, 0.9)
	var rl := AnimDecode.webp(lossy)
	check(bool(rl["ok"]) and (rl["frames"] as Array).size() == 2 and px(rl["frames"][0], 0, 0).a < 0.05 and cnear(px(rl["frames"][0], 7, 6), Color.RED, 0.08), "lossy + alpha frames decode")
	# a NON-canonical file: sub-rectangles, blend over, dispose to background
	var body := PackedByteArray()
	var vp8x := PackedByteArray()
	vp8x.resize(10)
	vp8x[0] = 0x12
	AnimWebP._put_u24(vp8x, 4, 9)
	AnimWebP._put_u24(vp8x, 7, 7)
	body.append_array(AnimWebP._riff_chunk("VP8X", vp8x))
	body.append_array(AnimWebP._riff_chunk("ANIM", PackedByteArray([0, 0, 0, 0, 0, 0])))
	var parts := [[solid(10, 8, Color.RED), 0, 0, 0x02], [solid(4, 2, Color(0, 0, 1, 0.5)), 2, 2, 0x01], [solid(2, 2, Color.GREEN), 8, 6, 0x00]]
	for p: Array in parts:
		var img: Image = p[0]
		var hdr := PackedByteArray()
		hdr.resize(16)
		AnimWebP._put_u24(hdr, 0, int(p[1]) / 2)
		AnimWebP._put_u24(hdr, 3, int(p[2]) / 2)
		AnimWebP._put_u24(hdr, 6, img.get_width() - 1)
		AnimWebP._put_u24(hdr, 9, img.get_height() - 1)
		AnimWebP._put_u24(hdr, 12, 70)
		hdr[15] = int(p[3])
		hdr.append_array(AnimWebP.encode_frame(img, false))
		body.append_array(AnimWebP._riff_chunk("ANMF", hdr))
	var nc := "RIFF".to_ascii_buffer()
	var sz := PackedByteArray([0, 0, 0, 0])
	sz.encode_u32(0, body.size() + 4)
	nc.append_array(sz)
	nc.append_array("WEBP".to_ascii_buffer())
	nc.append_array(body)
	check(not AnimWebP.is_canonical(AnimWebP.index(nc)), "sub-rectangle file is not canonical")
	var rn := AnimDecode.webp(nc)
	check(bool(rn["ok"]) and (rn["frames"] as Array).size() == 3, "non-canonical webp decodes")
	if (rn["frames"] as Array).size() == 3:
		var m := px(rn["frames"][1], 3, 3)
		check(near(m.r, 0.5, 0.03) and near(m.b, 0.5, 0.03) and near(m.a, 1.0), "webp blend over: %s" % str(m))
		check(px(rn["frames"][2], 3, 3).a < 0.01 and cnear(px(rn["frames"][2], 9, 7), Color.GREEN, 0.005), "webp dispose to background (transparent)")
	Store.write_bytes(_dir.path_join("subrect.webp"), nc)


func _test_thin_and_scale() -> void:
	var frames: Array = []
	for i in 10:
		var idx := PackedByteArray()
		idx.resize(40 * 20)
		idx.fill(i % 3 + 1)
		frames.append({"x": 0, "y": 0, "w": 40, "h": 20, "idx": idx, "cs": 10})
	var b := gif_bytes(40, 20, PAL, frames)
	var r := AnimDecode.decode(b, {"max_frames": 4, "max_side": 10})
	check(bool(r["ok"]) and (r["frames"] as Array).size() == 4, "thinned to 4 frames (%d)" % (r["frames"] as Array).size())
	var total := 0.0
	for d in (r["delays"] as PackedFloat32Array):
		total += d
	check(near(total, 1.0, 0.001), "thinning keeps the total time (%.3f)" % total)
	var f0: Image = r["frames"][0]
	check(f0.get_width() == 10 and f0.get_height() == 5, "scaled to max_side (%dx%d)" % [f0.get_width(), f0.get_height()])
	check(AnimDecode.fit_size(600, 300, 384) == Vector2i(384, 192) and AnimDecode.fit_size(100, 50, 384) == Vector2i(100, 50), "fit_size")

# ------------------------------------------------------------------ blend

func _test_blend() -> void:
	check(ImageBlend.hash_of({}) == "" and ImageBlend.hash_of({"mode": "normal"}) == "" and ImageBlend.hash_of(null) == "" and ImageBlend.hash_of({"mode": "bogus"}) == "", "normal / empty / invalid hash is empty")
	var k1 := ImageBlend.hash_of({"mode": "key", "color": "#00ff00", "tolerance": 0.2})
	check(not k1.is_empty() and k1 == ImageBlend.hash_of({"mode": "key", "color": "#00FF00", "tolerance": 0.2, "softness": 0.1}), "hash is stable over defaults and colour case")
	check(k1 != ImageBlend.hash_of({"mode": "key", "color": "#00ff00", "tolerance": 0.3}), "hash follows tolerance")
	check(ImageBlend.hash_of({"mode": "screen"}) != ImageBlend.hash_of({"mode": "multiply"}), "hash follows the mode")
	var n := ImageBlend.normalized({"mode": "key", "color": "zzz", "tolerance": 5, "softness": -1})
	check(str(n["color"]) == "#00ff00" and near(float(n["tolerance"]), 1.0) and near(float(n["softness"]), 0.0), "normalized clamps: %s" % str(n))
	check(ImageBlend.normalized({"mode": "screen", "color": "#ff0000"}) == {"mode": "screen"}, "screen keeps only the mode")
	# normal = no-op
	var img := Image.create(5, 1, false, Image.FORMAT_RGBA8)
	var cols := [Color(0, 0, 0), Color(1, 1, 1), Color8(128, 128, 128), Color8(200, 0, 0), Color8(0, 255, 0)]
	for i in cols.size():
		img.set_pixel(i, 0, cols[i])
	var same := img.duplicate() as Image
	ImageBlend.apply(same, {})
	check(same.get_data() == img.get_data(), "normal leaves the pixels alone")
	# screen: black vanishes, glows keep their colour
	var s := img.duplicate() as Image
	ImageBlend.apply(s, {"mode": "screen"})
	check(px(s, 0, 0).a < 0.01, "screen: black -> transparent")
	check(cnear(px(s, 1, 0), Color(1, 1, 1, 1)), "screen: white stays")
	var g := px(s, 2, 0)
	check(near(g.a, 128.0 / 255.0) and near(g.r, 1.0) and near(g.g, 1.0), "screen: grey -> white at half alpha (%s)" % str(g))
	var rr := px(s, 3, 0)
	check(near(rr.r, 1.0) and near(rr.a, 200.0 / 255.0) and rr.g < 0.01, "screen: dark red -> red, alpha from the brightest channel (%s)" % str(rr))
	# multiply: white vanishes
	var m := img.duplicate() as Image
	ImageBlend.apply(m, {"mode": "multiply"})
	check(px(m, 1, 0).a < 0.01, "multiply: white -> transparent")
	check(cnear(px(m, 0, 0), Color(0, 0, 0, 1)), "multiply: black stays opaque")
	var mg := px(m, 2, 0)
	check(near(mg.a, 127.0 / 255.0) and mg.r < 0.02, "multiply: grey -> black at half alpha (%s)" % str(mg))
	var mr := px(m, 3, 0)
	check(near(mr.a, 1.0) and near(mr.r, 200.0 / 255.0) and mr.g < 0.01, "multiply: dark red stays (%s)" % str(mr))
	# key: green key with tolerance / softness, other colours untouched
	var k := Image.create(5, 1, false, Image.FORMAT_RGBA8)
	k.set_pixel(0, 0, Color8(0, 255, 0))
	k.set_pixel(1, 0, Color8(200, 30, 30))
	k.set_pixel(2, 0, Color8(20, 220, 20))       # a shade of the key inside the tolerance
	k.set_pixel(4, 0, Color8(40, 190, 40))       # a darker green: inside the soft edge
	k.set_pixel(3, 0, Color8(120, 160, 110))     # greenish grey: kept, spill reduced
	ImageBlend.apply(k, {"mode": "key", "color": "#00ff00", "tolerance": 0.15, "softness": 0.1})
	check(px(k, 0, 0).a < 0.01, "key: the key colour vanishes")
	check(cnear(px(k, 1, 0), Color8(200, 30, 30)), "key: a far colour is untouched (%s)" % str(px(k, 1, 0)))
	check(px(k, 2, 0).a < 0.01, "key: a shade of the key inside the tolerance goes (%s)" % str(px(k, 2, 0)))
	check(px(k, 4, 0).a > 0.3 and px(k, 4, 0).a < 0.95, "key: the soft edge gives partial alpha (%s)" % str(px(k, 4, 0)))
	var sp := px(k, 3, 0)
	check(sp.a > 0.9 and sp.g < 160.0 / 255.0, "key: despill pulls green out of a near colour (%s)" % str(sp))
	# a grey key (black) by full distance
	var kb := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	kb.set_pixel(0, 0, Color8(5, 5, 5))
	kb.set_pixel(1, 0, Color8(200, 200, 200))
	ImageBlend.apply(kb, {"mode": "key", "color": "#000000", "tolerance": 0.1, "softness": 0.05})
	check(px(kb, 0, 0).a < 0.01 and px(kb, 1, 0).a > 0.99, "black key: near-black goes, light grey stays")
	# mipmaps are rebuilt, RGBA8 kept
	var mm := solid(8, 8, Color.BLACK)
	mm.generate_mipmaps()
	ImageBlend.apply(mm, {"mode": "screen"})
	check(mm.has_mipmaps() and mm.get_format() == Image.FORMAT_RGBA8 and px(mm, 3, 3).a < 0.01, "apply keeps a mip chain")
	# eyedropper: 3 x 3 average, opaque
	var e := solid(6, 6, Color(0, 1, 0, 0.3))
	e.set_pixel(5, 5, Color(1, 0, 0, 1))
	check(cnear(ImageBlend.pick_color(e, Vector2(0.4, 0.4)), Color(0, 1, 0, 1)), "pick_color: colour, opaque")
	var corner := ImageBlend.pick_color(e, Vector2(1.0, 1.0))
	check(near(corner.r, 0.25, 0.01) and near(corner.g, 0.75, 0.01), "pick_color averages the block (%s)" % str(corner))

# ------------------------------------------------------------------ AnimFrames, plan

func _test_frames_and_plan() -> void:
	var f := AnimFrames.new()
	var texs: Array[Texture2D] = []
	for i in 3:
		texs.append(ImageTexture.create_from_image(solid(4, 4, Color(i / 3.0, 0, 0))))
	f.setup(texs, PackedFloat32Array([0.1, 0.2, 0.3]))
	check(near(f.total, 0.6, 0.0001) and f.size == Vector2i(4, 4) and f.frame_count() == 3, "AnimFrames setup")
	check(f.frame_at(0.0) == 0 and f.frame_at(0.099) == 0 and f.frame_at(0.1) == 1 and f.frame_at(0.29) == 1 and f.frame_at(0.31) == 2, "frame_at inside one loop")
	check(f.frame_at(0.65) == 0 and f.frame_at(1.15) == 2 and f.frame_at(-0.05) == 2, "frame_at loops forever (also before 0)")
	check(f.texture_at(0.15) == texs[1], "texture_at")
	# memory plan: 200 frames of 384² at 42 ms are far over 48 MB: thinned while >= 8 fps remain, then smaller
	var list: Array = []
	for i in 200:
		list.append({"ms": 42})
	var p := AnimBuild.plan({"w": 384, "h": 384, "frames": list}, 384)
	var bytes := int(p["n"]) * AnimBuild.frame_bytes(int(p["w"]), int(p["h"]))
	check(int(p["n"]) == 100, "thinned to every second frame (%d)" % int(p["n"]))
	check(bytes <= AnimBuild.BUDGET_BYTES and int(p["w"]) < 384 and int(p["w"]) >= 300, "then shrunk into the budget (%d px, %.1f MB)" % [int(p["w"]), bytes / 1048576.0])
	var tot := 0.0
	for d in (p["delays"] as PackedFloat32Array):
		tot += d
	check(near(tot, 8.4, 0.01), "plan keeps the total time (%.2f)" % tot)
	var small := AnimBuild.plan({"w": 600, "h": 300, "frames": list.slice(0, 20)}, 384)
	check(int(small["n"]) == 20 and int(small["w"]) == 384 and int(small["h"]) == 192, "small sets keep every frame at the cap (%s)" % str([small["n"], small["w"], small["h"]]))
	var many: Array = []
	for i in 600:
		many.append({"ms": 100})
	check(int(AnimBuild.plan({"w": 32, "h": 32, "frames": many}, 384)["n"]) <= AnimBuild.MAX_FRAMES, "never more than MAX_FRAMES frames")

# ------------------------------------------------------------------ Library

## gate A1: truncated and corrupted files, junk blend records, empty frames – no script error, no crash (engine decode
## errors on corrupt data are expected in the log).
func _test_odd_input() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 12345
	var full := PackedByteArray()
	full.resize(16 * 12)
	full.fill(1)
	var gif := gif_bytes(16, 12, PAL, [{"x": 0, "y": 0, "w": 16, "h": 12, "idx": full, "cs": 10}, {"x": 2, "y": 2, "w": 4, "h": 4, "idx": PackedByteArray([2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2]), "cs": 5}], 0)
	var apng := apng_bytes(8, 6, [{"img": solid(8, 6, Color.RED), "dn": 1, "dd": 10}, {"img": solid(3, 2, Color.BLUE), "x": 2, "y": 1, "dn": 1, "dd": 10}])
	var webp := AnimWebP.encode([solid(10, 8, Color.RED), solid(10, 8, Color.BLUE)], PackedFloat32Array([0.1, 0.1]))
	var cases := 0
	for src: PackedByteArray in [gif, apng, webp]:
		for cut in range(0, src.size(), maxi(1, src.size() / 20)):
			var b := src.slice(0, cut)
			AnimDecode.info(b)
			AnimDecode.decode(b)
			AnimWebP.index(b)
			cases += 1
		for k in 30:
			var b := src.duplicate()
			for j in rng.randi_range(1, 6):
				b[rng.randi_range(0, b.size() - 1)] = rng.randi_range(0, 255)
			AnimDecode.decode(b, {"max_side": 8, "max_frames": 3})
			AnimDecode.info(b)
			var ix := AnimWebP.index(b)
			if bool(ix.get("ok", false)):
				AnimBuild.load_frames(b, ix, AnimBuild.plan(ix, 64), {"mode": "key"})
			cases += 1
	check(cases > 100, "odd input: %d cases ran" % cases)
	for b: PackedByteArray in [PackedByteArray(), PackedByteArray([0x47, 0x49, 0x46, 0x38])]:
		check(AnimDecode.info(b).is_empty() and not bool(AnimDecode.decode(b).get("ok", false)), "empty / 4-byte input")
	ImageBlend.apply(null, {"mode": "screen"})
	ImageBlend.apply(Image.new(), {"mode": "key"})
	var l8 := Image.create(4, 4, true, Image.FORMAT_L8)
	ImageBlend.apply(l8, {"mode": "key", "color": "zz", "tolerance": "x", "softness": -3})
	check(l8.get_format() == Image.FORMAT_RGBA8 and l8.has_mipmaps(), "junk key values on an L8 image with mips")
	check(ImageBlend.hash_of("junk") == "" and ImageBlend.hash_of({"mode": 5}) == "" and ImageBlend.normalized([1]).is_empty(), "junk blend records are normal")
	var fr := AnimFrames.new()
	var none: Array[Texture2D] = []
	fr.setup(none, PackedFloat32Array())
	check(fr.texture_at(3.0) == null and fr.frame_at(-1.0) == 0 and fr.total > 0.0, "empty AnimFrames")
	check(int(AnimBuild.plan({}, 384)["n"]) == 0 and AnimBuild.load_frames(PackedByteArray(), {}, AnimBuild.plan({}, 64), {}).is_empty(), "empty plan")
	check(not Library.is_animated("nope") and Library.blend_of("nope").is_empty(), "unknown id: not animated, no blend")
	Library.set_blend("nope", {"mode": "screen"})


func _wait(cond: Callable, sec: float = 20.0) -> bool:
	var until := Time.get_ticks_msec() + int(sec * 1000.0)
	while Time.get_ticks_msec() < until:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


## A colourful GIF of w x h with a black background and n frames.
func _gif_file(name: String, w: int, h: int, n: int) -> String:
	var frames: Array = []
	for i in n:
		var idx := PackedByteArray()
		idx.resize(w * h)
		idx.fill(0)
		for y in range(h / 4, h * 3 / 4):
			for x in range(w / 4, w * 3 / 4):
				idx[y * w + x] = i % 3 + 1
		frames.append({"x": 0, "y": 0, "w": w, "h": h, "idx": idx, "cs": 8})
	var p := _dir.path_join(name)
	Store.write_bytes(p, gif_bytes(w, h, PAL, frames))
	return p


func _test_library() -> void:
	var path := _gif_file("goblin.gif", 600, 300, 6)
	var it := Library.import_file(path, {"category": "token"})
	var id := str(it.get("id", ""))
	check(not id.is_empty() and str(it.get("kind", "")) == "image" and str(it.get("category", "")) == "token", "GIF imports as a token picture: %s" % str(it))
	if id.is_empty():
		return
	var meta: Dictionary = it["meta"]
	check(meta.get("anim") is Dictionary and int((meta["anim"] as Dictionary).get("frames", 0)) == 6 and str((meta["anim"] as Dictionary).get("source", "")) == "gif", "meta.anim from the header: %s" % str(meta.get("anim")))
	check(int(meta.get("w", 0)) == 600 and int(meta.get("h", 0)) == 300, "GIF size from the header")
	check(Library.is_animated(id), "is_animated")
	check(await _wait(func() -> bool: return not Library._anim_path(Library.get_item(id)).is_empty()), "the canonical file is written on a worker after a synchronous import")
	var an: Dictionary = Library.get_item(id)["meta"]["anim"]
	check(str(an.get("file", "")).ends_with(".gif.anim.webp") and int(an.get("w", 0)) == 512 and int(an.get("h", 0)) == 256, "canonical file capped at 512 px: %s" % str(an))
	check(Library.describe(Library.get_item(id)).contains("6"), "describe names the frames: " + Library.describe(Library.get_item(id)))
	# still: blend-baked frame 0 (the GIF used to be rejected; animated WebP used to render as initials)
	var still := Library.get_texture(id)
	check(still != null and still.get_width() == 512, "get_texture gives frame 0 of the canonical file")
	# request_anim: async first, cached afterwards (same object), caps per category
	var got: Array = []
	var first := Library.request_anim(id, 9999, func(f: AnimFrames) -> void: got.append(f))
	check(first == null, "first request is asynchronous")
	check(await _wait(func() -> bool: return not got.is_empty()), "frames arrive")
	var frames: AnimFrames = got[0] if not got.is_empty() else null
	check(frames != null and frames.frame_count() == 6 and frames.size == Vector2i(384, 192), "token frames capped at 384 px: %s" % (str(frames.size) if frames != null else "null"))
	if frames != null:
		check(near(frames.total, 0.48, 0.001) and frames.textures[0] != null, "delays from the file (%.3f s)" % frames.total)
	var again := Library.request_anim(id, 384, func(_f: AnimFrames) -> void: check(false, "a cache hit does not call back"))
	check(again != null and again == frames, "cache hit returns the same frames")
	check(Library.is_anim_cached(id, 384) and Library.anim_cache_bytes() > 0 and Library.texture_cache_bytes() >= Library.anim_cache_bytes(), "frames count in the texture budget")
	var small_got: Array = []
	Library.request_anim(id, 128, func(f: AnimFrames) -> void: small_got.append(f))
	check(await _wait(func() -> bool: return not small_got.is_empty()) and small_got[0] != null and (small_got[0] as AnimFrames).size.x == 128, "another size is its own entry")
	# portrait cap 512, effect cap 384
	var pit := Library.import_file(_gif_file("portrait.gif", 700, 700, 2), {"category": "portrait"})
	var pgot: Array = []
	Library.request_anim(str(pit["id"]), 9999, func(f: AnimFrames) -> void: pgot.append(f))
	check(await _wait(func() -> bool: return not pgot.is_empty()) and pgot[0] != null and (pgot[0] as AnimFrames).size.x == 512, "portrait frames capped at 512 px")
	check(Library.anim_side_cap(str(pit["id"])) == 512 and Library.anim_side_cap(id) == 384, "anim_side_cap per category")
	# a static picture is not animated: null, then cb(null)
	var stat := solid(20, 20, Color.WHITE)
	stat.save_png(_dir.path_join("still.png"))
	var sid := str(Library.import_file(_dir.path_join("still.png")).get("id", ""))
	var sgot: Array = []
	check(Library.request_anim(sid, 384, func(f: AnimFrames) -> void: sgot.append(f)) == null and not Library.is_animated(sid), "a still is not animated")
	check(await _wait(func() -> bool: return not sgot.is_empty()) and sgot[0] == null, "request_anim of a still calls back with null")
	# set_blend: saved, caches dropped, item_changed
	var changed: Array = []
	var on_changed := func(cid: String) -> void: changed.append(cid)
	Library.item_changed.connect(on_changed)
	var thumb_before := Library.thumb_cache_path(id, 128)
	Library.set_blend(id, {"mode": "screen", "color": "#123456"})
	check(changed.has(id), "set_blend emits item_changed")
	check(Library.blend_of(id) == {"mode": "screen"} and (Library.get_item(id)["meta"] as Dictionary).get("blend") == {"mode": "screen"}, "blend saved normalized")
	check(not Library.is_anim_cached(id, 384) and not Library.is_texture_cached(id), "set_blend drops frames and still")
	check(Library.thumb_cache_path(id, 128) != thumb_before, "thumbnail key follows the blend")
	changed.clear()
	Library.set_blend(id, {"mode": "screen"})
	check(changed.is_empty(), "the same blend again changes nothing")
	var bgot: Array = []
	Library.request_anim(id, 384, func(f: AnimFrames) -> void: bgot.append(f))
	check(await _wait(func() -> bool: return not bgot.is_empty()) and bgot[0] != null and bgot[0] != frames, "new frames for the new blend")
	# blend baked into the frames (black background vanishes) – checked on the worker-side frame preparation
	var cbytes := FileAccess.get_file_as_bytes(Library._anim_path(Library.get_item(id)))
	var cix := AnimWebP.index(cbytes)
	var plan := AnimBuild.plan(cix, 384)
	var imgs := AnimBuild.load_frames(cbytes, cix, plan, Library.blend_of(id))
	var f0: Image = imgs[0][1]
	check(f0 != null and f0.has_mipmaps() and px(f0, 5, 5).a < 0.01 and px(f0, 192, 96).a > 0.95, "frames: blend baked before the mipmaps")
	var tb := Library.make_thumbnail_image(Library._image_path(Library.get_item(id)), _dir.path_join("t_128.webp"), 128, true, Library.blend_of(id))
	check(tb != null and px(tb, 2, 2).a < 0.01, "thumbnail with the blend baked in")
	var tn := Library.make_thumbnail_image(Library._image_path(Library.get_item(id)), _dir.path_join("t2_128.webp"), 128, true)
	check(tn != null and px(tn, 2, 2).a > 0.99, "thumbnail without blend keeps the black")
	Library.set_blend(id, {})
	check(not (Library.get_item(id)["meta"] as Dictionary).has("blend") and changed.has(id), "normal removes the key")
	Library.item_changed.disconnect(on_changed)
	# a blend on a STILL: get_texture is baked (pixels checked through the same worker path)
	Library.set_blend(sid, {"mode": "multiply"})
	check(Library.get_texture(sid) != null, "a still with blend has a texture")
	# gate A1: the blend changes while a texture load is in flight – every waiting caller (also one that joined the
	# load after set_blend) gets the picture with the CURRENT blend, and that one is cached
	Library._tex_drop(sid)
	var tgot: Array = []
	Library.request_texture(sid, func(t: Texture2D) -> void: tgot.append(t))
	Library.set_blend(sid, {"mode": "screen"})
	Library.request_texture(sid, func(t: Texture2D) -> void: tgot.append(t))
	check(await _wait(func() -> bool: return tgot.size() == 2) and tgot[0] != null and tgot[1] != null, "both waiting callers get a texture")
	check(Library.is_texture_cached(sid), "the texture loaded with the current blend is cached (no stale blend handed out)")
	Library.set_blend(sid, {})
	# unused frames are let go
	frames = null
	got.clear()
	small_got.clear()
	pgot.clear()
	bgot.clear()
	again = null
	Library.drop_unused_textures()
	check(Library.anim_cache_bytes() == 0, "unused frames dropped (%d bytes left)" % Library.anim_cache_bytes())
	# a held frame set survives drop_unused_textures and the budget
	var hold: Array = []
	Library.request_anim(id, 384, func(f: AnimFrames) -> void: hold.append(f))
	await _wait(func() -> bool: return not hold.is_empty())
	App.set_setting("library_texture_budget_mb", 1)
	Library.drop_unused_textures()
	var other: Array = []
	Library.request_anim(str(pit["id"]), 256, func(f: AnimFrames) -> void: other.append(f))
	await _wait(func() -> bool: return not other.is_empty())
	check(Library.is_anim_cached(id, 384), "frames something holds are never dropped (soft budget)")
	App.set_setting("library_texture_budget_mb", null)
	hold.clear()
	other.clear()
	Library.drop_unused_textures()
	# frame cap: 300 source frames -> at most 240 in the canonical file, total time kept
	var big := Library.import_file(_gif_file("long.gif", 8, 8, 300))
	var bid := str(big.get("id", ""))
	check(await _wait(func() -> bool: return not Library._anim_path(Library.get_item(bid)).is_empty()), "long GIF converted")
	var ban: Dictionary = Library.get_item(bid)["meta"]["anim"]
	check(int(ban.get("frames", 0)) <= 240 and int(ban.get("frames", 0)) >= 100 and near(float(ban.get("duration", 0.0)), 24.0, 0.05), "frame cap with the time kept: %s" % str(ban))
	# an older animated WebP item without meta.anim: sniffed once, then animated (item_changed)
	var wit := Library.import_file(_dir.path_join("subrect.webp"))
	var wid := str(wit.get("id", ""))
	(Library.get_item(wid)["meta"] as Dictionary).erase("anim")
	Library._anim_probed.erase(wid)
	check(not Library.is_animated(wid), "unknown at first")
	check(await _wait(func() -> bool: return Library.is_animated(wid)), "an older animated WebP is detected on a worker")
	check(Library.get_texture(wid) != null, "an animated WebP has a still (no more initials)")
	# a canonical WebP is its own canonical file (no copy)
	var cw := Library.import_file(_dir.path_join("anim.webp"))
	await _wait(func() -> bool: return not Library._anim_path(Library.get_item(str(cw["id"]))).is_empty())
	var cwi := Library.get_item(str(cw["id"]))
	check(str((cwi["meta"]["anim"] as Dictionary).get("file", "")) == str(cwi["file"]), "a canonical WebP is used as it is")
	# deleting an item trashes its canonical file
	var canon_abs := Library._anim_path(Library.get_item(bid))
	Library.delete_item(bid)
	check(not FileAccess.file_exists(canon_abs), "delete removes the canonical file")


## Review fix A: one canonical build per item, no retry of a failed build, no orphan canonical files, own thumbnail key
## for video-made pictures, PNG with a stray acTL, .apng files, raw video temp files, German decimal comma.
func _test_review_fix_a() -> void:
	# (1) request_anim during the canonical build after a synchronous import waits for that build (no second one)
	var it := Library.import_file(_gif_file("wait.gif", 64, 64, 4), {"category": "token"})
	var id := str(it.get("id", ""))
	check(Library._anim_building.has(id), "a synchronous import starts the canonical build")
	var got: Array = []
	Library.request_anim(id, 384, func(f: AnimFrames) -> void: got.append(f))
	Library.request_anim(id, 32, func(f: AnimFrames) -> void: got.append(f))
	check(Library._anim_building.has(id) and (Library._anim_building[id] as Array).size() == 2, "requests during the build wait for it (no second build)")
	check(await _wait(func() -> bool: return got.size() == 2) and got[0] != null and got[1] != null, "both waiting requests get frames after the build")
	check(not Library._anim_building.has(id) and not Library._anim_path(Library.get_item(id)).is_empty(), "the build is recorded once")
	# (2) a canonical build that fails is not retried for the same original this session
	var bad := Library.import_file(_gif_file("broken.gif", 16, 16, 3))
	var bad_id := str(bad.get("id", ""))
	await _wait(func() -> bool: return not Library._anim_building.has(bad_id))
	var bad_canon := Library._anim_path(Library.get_item(bad_id))
	if not bad_canon.is_empty():
		DirAccess.remove_absolute(bad_canon)
	Store.write_bytes(Library.file_path(bad_id), PackedByteArray([0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 1, 2, 3]))
	var bgot: Array = []
	Library.request_anim(bad_id, 384, func(f: AnimFrames) -> void: bgot.append(f))
	check(Library._anim_building.has(bad_id), "a missing canonical file is built on request")
	check(await _wait(func() -> bool: return not bgot.is_empty()) and bgot[0] == null, "a failed build calls back with null")
	check(Library._anim_build_failed.has(bad_id), "the failure is remembered")
	var bgot2: Array = []
	Library.request_anim(bad_id, 384, func(f: AnimFrames) -> void: bgot2.append(f))
	check(not Library._anim_building.has(bad_id), "no new build for the same broken original")
	check(await _wait(func() -> bool: return not bgot2.is_empty()) and bgot2[0] == null, "the repeated request still calls back with null")
	Library._anim_build_failed[bad_id] = "changed|0"      # as if the original had been replaced
	Library.request_anim(bad_id, 384, func(_f: AnimFrames) -> void: pass)
	check(Library._anim_building.has(bad_id), "a changed original is built again")
	await _wait(func() -> bool: return not Library._anim_building.has(bad_id))
	Library.delete_item(bad_id)
	check(not Library._anim_build_failed.has(bad_id), "delete forgets the failure")
	# (3) an item deleted while its canonical file is built leaves no orphan file
	var gone := Library.import_file(_gif_file("gone.gif", 96, 96, 8))
	var gone_id := str(gone.get("id", ""))
	var target := Library._anim_target(Library.get_item(gone_id))
	check(Library._anim_building.has(gone_id) and not target.is_empty(), "build running")
	var ggot: Array = []
	Library.request_anim(gone_id, 384, func(f: AnimFrames) -> void: ggot.append(f))
	Library.delete_item(gone_id)
	check(await _wait(func() -> bool: return not Library._anim_building.has(gone_id)), "build finished")
	check(not FileAccess.file_exists(target), "no orphan canonical file after a delete during the build")
	check(await _wait(func() -> bool: return not ggot.is_empty()) and ggot[0] == null, "a request waiting for the build of a deleted item gets null")
	# _canon_orphan keeps a file another item uses or may build
	var keep := Library.import_file(_gif_file("keep.gif", 16, 16, 2))
	var keep_id := str(keep.get("id", ""))
	await _wait(func() -> bool: return not Library._anim_building.has(keep_id))
	var col_dir := Library._root.path_join(str(Library.get_item(keep_id)["collection"]))
	var own := Library._anim_path(Library.get_item(keep_id))
	Library._canon_orphan(own)
	check(not own.is_empty() and FileAccess.file_exists(own), "an orphan check keeps a file in use")
	var stray := col_dir.path_join(str(Library.get_item(keep_id)["file"]) + ".anim-7.webp")
	Store.write_bytes(stray, PackedByteArray([1, 2, 3]))
	Library._canon_orphan(stray)
	check(FileAccess.file_exists(stray), "an orphan check keeps a file an item of the same name may build")
	var lone := col_dir.path_join("files/nobody.gif.anim.webp")
	Store.write_bytes(lone, PackedByteArray([1, 2, 3]))
	Library._canon_orphan(lone)
	check(not FileAccess.file_exists(lone), "an orphan check removes a file nobody uses")
	DirAccess.remove_absolute(stray)
	# (4) thumbnail key: a video map and the animated picture made from the same video differ
	var sha := "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
	var vmap := {"kind": "video", "collection": "local", "file": "files/fire.dmcv", "meta": {"hash": sha}}
	var vpic := {"kind": "image", "collection": "local", "file": "files/fire.webp", "meta": {"hash": sha + ":anim", "anim": {"source": "video"}}}
	check(Library._thumb_key(vmap, 128) != Library._thumb_key(vpic, 128), "own thumbnail key for a video-made picture: %s / %s" % [Library._thumb_key(vmap, 128), Library._thumb_key(vpic, 128)])
	check(Library._thumb_key(vmap, 128) == sha.left(24) + "_128", "ordinary keys unchanged")
	# (5) a still PNG with a stray acTL chunk (no fcTL) loads as its default image
	var stray_png := apng_bytes(8, 8, [], true)
	check(AnimDecode.is_apng(stray_png) and not AnimDecode.apng_default_is_frame0(stray_png), "fixture: stray acTL, no frames")
	Store.write_bytes(_dir.path_join("stray_actl.png"), stray_png)
	var simg := LibImport.load_image(_dir.path_join("stray_actl.png"))
	check(simg != null and simg.get_size() == Vector2i(8, 8) and cnear(px(simg, 3, 3), Color.MAGENTA), "PNG with a stray acTL loads its default image")
	# (6) .apng files are imported (animated picture)
	check(LibImport.kind_for_ext("apng") == "image" and LibImport.is_importable("x.apng") and LibImport._maybe_token(Vector2i(128, 128), "apng"), ".apng is an image extension")
	check(str(AssetBrowser.IMPORT_FILTERS[0][0]).contains("*.apng"), "the file dialog offers .apng")
	var frames := [{"img": solid(32, 32, Color.RED), "dn": 1, "dd": 10}, {"img": solid(32, 32, Color.BLUE), "dn": 1, "dd": 10}]
	Store.write_bytes(_dir.path_join("walk.apng"), apng_bytes(32, 32, frames))
	var ait := Library.import_file(_dir.path_join("walk.apng"), {"category": "effect"})
	var aid := str(ait.get("id", ""))
	check(not aid.is_empty() and str(ait.get("kind", "")) == "image" and Library.is_animated(aid), ".apng imports as an animated picture: %s" % str(ait))
	if not aid.is_empty():
		check(await _wait(func() -> bool: return not Library._anim_path(Library.get_item(aid)).is_empty()), ".apng gets its canonical file")
		check(Library.get_texture(aid) != null, ".apng has a still")
	# (7) raw frames of a video conversion: app cache, stale ones removed
	var tmp := VideoTools.anim_tmp_dir()
	check(tmp.begins_with(App.cache_dir()) and not tmp.begins_with(Library._root), "raw video frames go to the app cache: " + tmp)
	Store.write_bytes(tmp.path_join("old.x.rgba"), PackedByteArray([1]))
	Store.write_bytes(tmp.path_join("other.txt"), PackedByteArray([1]))
	check(VideoTools.clean_anim_tmp() == 0 and FileAccess.file_exists(tmp.path_join("old.x.rgba")), "a fresh raw file stays (another conversion may use it)")
	check(VideoTools.clean_anim_tmp("", 0) == 1 and not FileAccess.file_exists(tmp.path_join("old.x.rgba")) and FileAccess.file_exists(tmp.path_join("other.txt")), "stale raw files are removed, nothing else")
	DirAccess.remove_absolute(tmp.path_join("other.txt"))
	# (8) the duration uses the language's decimal separator
	var fake := {"kind": "image", "collection": "local", "file": "x.gif", "category": "token", "meta": {"w": 8, "h": 8, "anim": {"frames": 3, "duration": 1.5}}}
	var lang := I18n.language
	App.set_language("de")
	var de_text := Library.describe(fake)
	App.set_language("en")
	var en_text := Library.describe(fake)
	App.set_language(lang)
	check(de_text.contains("1,5 s") and not de_text.contains("1.5"), "German duration with a comma: " + de_text)
	check(en_text.contains("1.5 s"), "English duration with a point: " + en_text)
