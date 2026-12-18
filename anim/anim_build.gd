class_name AnimBuild
extends RefCounted
## Animated pictures, the two heavy steps (static, worker-safe; Library calls them on worker threads):
##   1. build_canonical: GIF / APNG / animated WebP -> the app's canonical animated WebP (AnimWebP), once per picture.
##   2. plan + load_frames: canonical file -> frames in memory at a size, blend baked, mipmapped (Library.request_anim).
## Caps: the canonical file is at most CANON_MAX_SIDE px and MAX_FRAMES frames; in memory one picture takes at most
## about BUDGET_BYTES (frames are thinned first while at least MIN_FPS remain, then the size shrinks).

const CANON_MAX_SIDE := 512
const MAX_FRAMES := 240
const BUDGET_BYTES := 48 * 1024 * 1024
const MIN_FPS := 8.0
const MIN_SIDE := 48
## Bytes one frame of w x h takes on the GPU with its mip chain (the library's texture accounting).
const MIP_FACTOR := 1.34


## Bytes of one w x h frame in memory (RGBA8 + mips).
static func frame_bytes(w: int, h: int) -> int:
	return int(w * h * 4 * MIP_FACTOR)


## Convert the animated picture at `src` into a canonical animated WebP written to `dest` (absolute paths; written
## through a temporary file). A source that already is canonical and within the caps is not copied: same = true.
## -> {ok, error, same, anim: {frames, w, h, duration, loops, source}}
static func build_canonical(src: String, dest: String) -> Dictionary:
	var out := {"ok": false, "error": "", "same": false, "anim": {}}
	if not FileAccess.file_exists(src):
		out["error"] = "file not found"
		return out
	var bytes := FileAccess.get_file_as_bytes(src)
	var fmt := AnimDecode.format_of(bytes)
	if fmt.is_empty():
		out["error"] = "not an animated picture"
		return out
	if fmt == "webp":
		var ix := AnimWebP.index(bytes)
		if AnimWebP.is_canonical(ix) and maxi(int(ix["w"]), int(ix["h"])) <= CANON_MAX_SIDE and (ix["frames"] as Array).size() <= MAX_FRAMES:
			out["ok"] = true
			out["same"] = true
			out["anim"] = anim_meta_of_index(ix, "webp")
			return out
	var r := AnimDecode.decode(bytes, {"max_side": CANON_MAX_SIDE, "max_frames": MAX_FRAMES})
	bytes = PackedByteArray()
	if not bool(r.get("ok", false)):
		out["error"] = str(r.get("error", "cannot be decoded"))
		return out
	var frames: Array = r["frames"]
	var first: Image = frames[0]
	var wr := AnimWebP.Writer.new(first.get_width(), first.get_height(), int(r.get("loops", 0)), false)
	var delays: PackedFloat32Array = r["delays"]
	for i in frames.size():
		var img: Image = frames[i]
		frames[i] = null                   # let each decoded frame go as soon as it is encoded
		if not wr.add(img, roundi(delays[i] * 1000.0)):
			out["error"] = "frame %d cannot be encoded" % i
			return out
	var data := wr.finish()
	if not write_atomic(dest, data):
		out["error"] = "cannot be written"
		return out
	out["ok"] = true
	out["anim"] = {"frames": wr.frames, "w": wr.w, "h": wr.h, "duration": snappedf(wr.duration_ms / 1000.0, 0.001), "loops": wr.loops, "source": fmt}
	return out


## meta.anim facts of a canonical file's index.
static func anim_meta_of_index(ix: Dictionary, source: String) -> Dictionary:
	var ms := 0
	for f: Dictionary in ix.get("frames", []):
		ms += maxi(int(f["ms"]), AnimWebP.MIN_MS)
	return {"frames": (ix.get("frames", []) as Array).size(), "w": int(ix.get("w", 0)), "h": int(ix.get("h", 0)), "duration": snappedf(ms / 1000.0, 0.001), "loops": int(ix.get("loops", 0)), "source": source}


## Write bytes through "<dest>.<thread>.part" + rename (a reader never sees half a file). false on failure.
static func write_atomic(dest: String, data: PackedByteArray) -> bool:
	if data.is_empty():
		return false
	DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
	var tmp := "%s.%d.part" % [dest, OS.get_thread_caller_id()]
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(data)
	f.close()
	if DirAccess.rename_absolute(tmp, dest) == OK:          # replaces an older file in one step where the OS can
		return true
	if FileAccess.file_exists(dest):
		DirAccess.remove_absolute(dest)
	if DirAccess.rename_absolute(tmp, dest) != OK:
		DirAccess.remove_absolute(tmp)
		return false
	return true


## Which frames of a canonical file to load at `max_side` within `budget` bytes:
## {n (frames kept), keep: PackedInt32Array (source frame indices), delays: PackedFloat32Array (s), w, h}.
## Frames are thinned first (the dropped frames' time goes to the frame before them) while at least MIN_FPS remain,
## then the size is reduced (never below MIN_SIDE).
static func plan(ix: Dictionary, max_side: int, budget: int = BUDGET_BYTES) -> Dictionary:
	var list: Array = ix.get("frames", [])
	var n := list.size()
	var cw := int(ix.get("w", 0))
	var ch := int(ix.get("h", 0))
	var ms := PackedFloat32Array()
	var total := 0.0
	for f: Dictionary in list:
		var d := maxi(int(f["ms"]), AnimWebP.MIN_MS) / 1000.0
		ms.append(d)
		total += d
	if n == 0 or cw <= 0 or ch <= 0:
		return {"n": 0, "keep": PackedInt32Array(), "delays": PackedFloat32Array(), "w": 0, "h": 0}
	var size := AnimDecode.fit_size(cw, ch, maxi(1, max_side))
	var stride := maxi(1, ceili(float(n) / float(MAX_FRAMES)))
	var avg := total / float(n)
	var kept := ceili(float(n) / float(stride))
	while kept > 1 and kept * frame_bytes(size.x, size.y) > budget and 1.0 / (avg * float(stride + 1)) >= MIN_FPS:
		stride += 1
		kept = ceili(float(n) / float(stride))
	if kept * frame_bytes(size.x, size.y) > budget:
		var k := sqrt(float(budget) / float(kept * frame_bytes(size.x, size.y)))
		var side := maxi(MIN_SIDE, int(floor(maxi(size.x, size.y) * k)))
		size = AnimDecode.fit_size(cw, ch, side)
	var keep := PackedInt32Array()
	var delays := PackedFloat32Array()
	for i in n:
		if i % stride == 0:
			keep.append(i)
			delays.append(ms[i])
		else:
			delays[delays.size() - 1] += ms[i]
	return {"n": keep.size(), "keep": keep, "delays": delays, "w": size.x, "h": size.y}


## Decode, scale, bake and mipmap the planned frames number part, part + parts, part + 2 * parts … (so several workers
## share one picture). -> [[plan position, Image or null]].
static func load_frames(bytes: PackedByteArray, ix: Dictionary, p: Dictionary, blend: Dictionary, part: int = 0, parts: int = 1) -> Array:
	var out: Array = []
	var list: Array = ix.get("frames", [])
	var keep: PackedInt32Array = p["keep"]
	var w := int(p["w"])
	var h := int(p["h"])
	var j := part
	while j < keep.size():
		var src := keep[j]
		var img: Image = AnimWebP.frame_image(bytes, list[src]) if src < list.size() else null
		if img != null:
			prepare_frame(img, w, h, blend)
		out.append([j, img])
		j += maxi(1, parts)
	return out


## One frame ready for a texture: scaled to w x h, blend baked (ImageBlend.apply ends with fix_alpha_edges),
## transparent edges fixed, mip chain built.
static func prepare_frame(img: Image, w: int, h: int, blend: Dictionary) -> void:
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	var scaled := img.get_width() != w or img.get_height() != h
	if scaled:
		AnimDecode.scale_frame(img, w, h)
	if not ImageBlend.normalized(blend).is_empty():
		ImageBlend.apply(img, blend)
	elif not scaled and img.detect_alpha() != Image.ALPHA_NONE:
		img.fix_alpha_edges()
	img.generate_mipmaps()
