class_name AnimWebP
extends RefCounted
## Animated WebP: reading single frames and writing the app's own canonical animated WebP. Static, pure, worker-safe.
##
## Container (RIFF, little endian): "RIFF" size "WEBP", then chunks: VP8X (flags: 0x02 animation, 0x10 alpha; canvas
## w-1 / h-1 as u24), ANIM (background colour u32 – ignored, the canvas starts transparent as in browsers –, loop
## count u16), then one ANMF per frame: x/2, y/2, w-1, h-1, duration ms (u24 each), flags (bit 1 = do NOT blend,
## bit 0 = dispose to background), then the frame's own chunks: ALPH? + VP8 | VP8L.
## The engine cannot decode an animated file, but it decodes each frame once it is wrapped as a still WebP: a VP8L
## payload alone, an ALPH + VP8 payload behind a VP8X chunk with the alpha flag (without it: ERR_PARSE_ERROR).
##
## CANONICAL file (written by Writer): every frame covers the whole canvas at (0, 0) with "do not blend", so each frame
## decodes on its own, in any order and in parallel, without compositing. The library converts every animated
## picture into one (item.meta.anim.file); decoding it at run time is the fast native path.

const MIN_MS := 10


## Does the RIFF/WEBP start with a VP8X chunk whose animation flag is set? (21 bytes are enough.)
static func is_animated(b: PackedByteArray) -> bool:
	return b.size() > 20 and b[0] == 0x52 and b[1] == 0x49 and b[2] == 0x46 and b[3] == 0x46 \
		and b[8] == 0x57 and b[9] == 0x45 and b[10] == 0x42 and b[11] == 0x50 \
		and b.slice(12, 16).get_string_from_ascii() == "VP8X" and (b[20] & 0x02) != 0


## Chunk index without decoding: {ok, error, w, h, loops, frames: [{x, y, w, h, ms, flags, from, to}]}.
## from / to = the frame's payload (its ALPH / VP8 / VP8L chunks) inside `b`.
static func index(b: PackedByteArray) -> Dictionary:
	var out := {"ok": false, "error": "", "w": 0, "h": 0, "loops": 0, "frames": []}
	if not is_animated(b):
		out["error"] = "not an animated WebP"
		return out
	var n := b.size()
	var p := 12
	var frames: Array = []
	while p + 8 <= n:
		var typ := b.slice(p, p + 4).get_string_from_ascii()
		var len := b.decode_u32(p + 4)
		var body := p + 8
		if body + len > n:
			break                          # cut off: keep the frames read so far
		if typ == "VP8X" and len >= 10:
			out["w"] = _u24(b, body + 4) + 1
			out["h"] = _u24(b, body + 7) + 1
		elif typ == "ANIM" and len >= 6:
			out["loops"] = b.decode_u16(body + 4)
		elif typ == "ANMF" and len >= 16:
			frames.append({"x": _u24(b, body) * 2, "y": _u24(b, body + 3) * 2,
				"w": _u24(b, body + 6) + 1, "h": _u24(b, body + 9) + 1,
				"ms": _u24(b, body + 12), "flags": b[body + 15],
				"from": body + 16, "to": body + len})
		p = body + len + (len & 1)
	out["frames"] = frames
	out["ok"] = not frames.is_empty() and int(out["w"]) > 0 and int(out["h"]) > 0
	if not bool(out["ok"]):
		out["error"] = "no frames"
	return out


## Every frame covers the whole canvas at (0, 0) and replaces it ("do not blend"): frames decode independently.
static func is_canonical(ix: Dictionary) -> bool:
	if not bool(ix.get("ok", false)):
		return false
	var w := int(ix["w"])
	var h := int(ix["h"])
	for f: Dictionary in ix["frames"]:
		if int(f["x"]) != 0 or int(f["y"]) != 0 or int(f["w"]) != w or int(f["h"]) != h or (int(f["flags"]) & 0x02) == 0:
			return false
	return true


## One frame (as stored: its own rectangle, not composited) as an RGBA8 image. null when it cannot be decoded.
static func frame_image(b: PackedByteArray, f: Dictionary) -> Image:
	var from := int(f["from"])
	var to := int(f["to"])
	if from < 0 or to > b.size() or to - from < 8:
		return null
	var sub := b.slice(from, to)          # ALPH? + VP8 | VP8L (+ unknown chunks)
	var payload := PackedByteArray()
	if sub.slice(0, 4).get_string_from_ascii() == "ALPH":
		var vp8x := PackedByteArray()
		vp8x.resize(10)
		vp8x[0] = 0x10                    # alpha flag
		_put_u24(vp8x, 4, int(f["w"]) - 1)
		_put_u24(vp8x, 7, int(f["h"]) - 1)
		payload.append_array(_riff_chunk("VP8X", vp8x))
	var kind := sub.slice(0, 4).get_string_from_ascii()
	if not (kind == "ALPH" or kind == "VP8 " or kind == "VP8L"):
		return null                       # never hand unknown data to the engine decoder (error spam)
	payload.append_array(sub)
	var riff := "RIFF".to_ascii_buffer()
	var sz := PackedByteArray([0, 0, 0, 0])
	sz.encode_u32(0, payload.size() + 4)
	riff.append_array(sz)
	riff.append_array("WEBP".to_ascii_buffer())
	riff.append_array(payload)
	var img := Image.new()
	if img.load_webp_from_buffer(riff) != OK or img.is_empty():
		return null
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	return img


static func _u24(b: PackedByteArray, p: int) -> int:
	return b[p] | (b[p + 1] << 8) | (b[p + 2] << 16)


static func _put_u24(b: PackedByteArray, p: int, v: int) -> void:
	b[p] = v & 0xFF
	b[p + 1] = (v >> 8) & 0xFF
	b[p + 2] = (v >> 16) & 0xFF


static func _riff_chunk(t: String, body: PackedByteArray) -> PackedByteArray:
	var out := t.to_ascii_buffer()
	var sz := PackedByteArray([0, 0, 0, 0])
	sz.encode_u32(0, body.size())
	out.append_array(sz)
	out.append_array(body)
	if body.size() & 1:
		out.append(0)
	return out


## The frame chunks (ALPH? + VP8 | VP8L) of a still WebP made by Image.save_webp_to_buffer (RIFF header and VP8X
## dropped). Empty when the bytes are not a still WebP.
static func still_payload(one: PackedByteArray) -> PackedByteArray:
	var inner := PackedByteArray()
	if one.size() < 20 or one.slice(0, 4).get_string_from_ascii() != "RIFF":
		return inner
	var q := 12
	while q + 8 <= one.size():
		var t := one.slice(q, q + 4).get_string_from_ascii()
		var l := one.decode_u32(q + 4)
		if q + 8 + l > one.size():
			break
		if t == "ALPH" or t == "VP8 " or t == "VP8L":
			inner.append_array(one.slice(q, q + 8 + l + (l & 1)))
		q += 8 + l + (l & 1)
	return inner


## Encode one full-canvas frame (RGBA8 or RGB8) as payload chunks for Writer.add_payload (worker-safe; frames can
## be encoded in parallel). lossy: VP8 + lossless ALPH (video frames); else VP8L (exact, for GIF / APNG / keyed art).
static func encode_frame(img: Image, lossy: bool, quality: float = 0.88) -> PackedByteArray:
	if img == null or img.is_empty():
		return PackedByteArray()
	if img.is_compressed():
		img.decompress()
	if img.has_mipmaps():
		img.clear_mipmaps()
	if img.get_format() != Image.FORMAT_RGBA8 and img.get_format() != Image.FORMAT_RGB8:
		img.convert(Image.FORMAT_RGBA8)
	return still_payload(img.save_webp_to_buffer(lossy, quality))


## Writes a canonical animated WebP frame by frame (memory: the encoded frames only).
##   var wr := AnimWebP.Writer.new(w, h)          # loops 0 = forever
##   wr.add(img, 83)                              # or wr.add_payload(AnimWebP.encode_frame(img, false), 83)
##   var bytes := wr.finish()
class Writer extends RefCounted:
	var w := 0
	var h := 0
	var loops := 0
	var frames := 0
	var duration_ms := 0
	var lossy := false
	var quality := 0.88
	var failed := false
	var _body := PackedByteArray()

	func _init(p_w: int, p_h: int, p_loops: int = 0, p_lossy: bool = false, p_quality: float = 0.88) -> void:
		w = p_w
		h = p_h
		loops = p_loops
		lossy = p_lossy
		quality = p_quality

	## Add one frame of exactly w x h px shown for `ms` milliseconds. false (and failed = true) when it cannot be encoded.
	func add(img: Image, ms: int) -> bool:
		if img == null or img.get_width() != w or img.get_height() != h:
			failed = true
			return false
		return add_payload(AnimWebP.encode_frame(img, lossy, quality), ms)

	## Add a frame encoded with AnimWebP.encode_frame (same size as the canvas).
	func add_payload(payload: PackedByteArray, ms: int) -> bool:
		if payload.is_empty():
			failed = true
			return false
		ms = clampi(ms, AnimWebP.MIN_MS, 0xFFFFFF)
		var hdr := PackedByteArray()
		hdr.resize(16)
		AnimWebP._put_u24(hdr, 6, w - 1)
		AnimWebP._put_u24(hdr, 9, h - 1)
		AnimWebP._put_u24(hdr, 12, ms)
		hdr[15] = 0x02                    # full canvas, do not blend, no dispose
		hdr.append_array(payload)
		_body.append_array(AnimWebP._riff_chunk("ANMF", hdr))
		frames += 1
		duration_ms += ms
		return true

	## The finished file. Empty when no frame was added or a frame failed.
	func finish() -> PackedByteArray:
		if frames == 0 or failed:
			return PackedByteArray()
		var vp8x := PackedByteArray()
		vp8x.resize(10)
		vp8x[0] = 0x12                    # animation + alpha
		AnimWebP._put_u24(vp8x, 4, w - 1)
		AnimWebP._put_u24(vp8x, 7, h - 1)
		var anim := PackedByteArray([0, 0, 0, 0, 0, 0])
		anim.encode_u16(4, clampi(loops, 0, 0xFFFF))
		var body := AnimWebP._riff_chunk("VP8X", vp8x)
		body.append_array(AnimWebP._riff_chunk("ANIM", anim))
		body.append_array(_body)
		var out := "RIFF".to_ascii_buffer()
		var sz := PackedByteArray([0, 0, 0, 0])
		sz.encode_u32(0, body.size() + 4)
		out.append_array(sz)
		out.append_array("WEBP".to_ascii_buffer())
		out.append_array(body)
		return out


## Convenience: a canonical file from equally sized frames and their delays (seconds).
static func encode(frames: Array, delays: PackedFloat32Array, loops: int = 0, lossy: bool = false, quality: float = 0.88) -> PackedByteArray:
	if frames.is_empty() or not (frames[0] is Image):
		return PackedByteArray()
	var first: Image = frames[0]
	var wr := Writer.new(first.get_width(), first.get_height(), loops, lossy, quality)
	for i in frames.size():
		var d := delays[i] if i < delays.size() else 0.1
		if not wr.add(frames[i], roundi(d * 1000.0)):
			return PackedByteArray()
	return wr.finish()
