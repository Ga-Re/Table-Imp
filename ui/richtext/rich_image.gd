class_name RichImage
extends RefCounted
## Shared image decoding + texture cache for pictures inside notes (rich editor, Markdown preview, TV handouts).
##
##   var e := RichImage.request(abs_path)     # {state: "loading"|"ok"|"fail"|"missing", tex, size}
##   # nodes in the group RichImage.GROUP get `_rich_image_loaded(path)` once a decode finished
##   var tex := RichImage.texture_now(abs_path)   # synchronous decode (main thread, small files only)
##   var tex := RichImage.texture_async(abs_path) # never decodes on the caller's thread: the cached texture or a
##                                                # placeholder that receives the picture later (notesimg-fix)
##
## Decoding runs on WorkerThreadPool (Store.spawn); textures are capped at MAX_PX on the longer side. Cards, tiles and
## thumbnails take texture_async(path, true): an own version of at most SMALL_PX (a few hundred KB instead of 20 MB).
## Formats: PNG, JPEG, WebP, SVG (after LibImport.svg_is_sane), BMP, TGA through LibImport.load_image, and
## GIF (first frame) through an own decoder (Godot has no GIF loader). A file whose modification time
## changed is decoded again. At most MAX_ENTRIES textures and MAX_BYTES are kept: the least recently used ones that
## nobody shows any more are dropped (one on the screen stays: it would be decoded again at once).

const GROUP := "_rich_image_listeners"
const MAX_PX := 2048
const SMALL_PX := 512
const MAX_ENTRIES := 400
const MAX_BYTES := 256 * 1024 * 1024
const KEEP_MSEC := 2000                  # just decoded or asked for: whoever wants it may not have taken it yet
const SMALL := "|small"                  # behind the path: key of the small version
## GIFs larger than this (pixels) are not decoded (the GDScript LZW decoder would take seconds).
const GIF_MAX_PIXELS := 6_000_000

static var _cache: Dictionary = {}       # abs path (+ SMALL) -> {state, tex, size: Vector2i (original px), mtime, used, ms, bytes}
static var _use := 0
static var _trim_later := false
## notesimg-fix: placeholders handed out by texture_async() while the decode runs (key of _cache -> ImageTexture).
static var _holders: Dictionary = {}
## notesimg-fix: pixel sizes read from file headers ("path:mtime" -> Vector2i).
static var _head_sizes: Dictionary = {}


## Cache entry of `path`, starting a background decode when needed.
## -> {state: "loading"|"ok"|"fail"|"missing", tex: Texture2D|null, size: Vector2i}
static func request(path: String) -> Dictionary:
	return _request(path, false)


static func _request(path: String, small: bool) -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path):
		return {"state": "missing", "tex": null, "size": Vector2i.ZERO}
	var mtime := FileAccess.get_modified_time(path)
	var key := path + SMALL if small else path
	var e: Dictionary = _cache.get(key, {})
	if not e.is_empty() and (int(e["mtime"]) == mtime or e["state"] == "loading"):
		_use += 1
		e["used"] = _use
		e["ms"] = Time.get_ticks_msec()
		return e
	e = {"state": "loading", "tex": null, "size": Vector2i.ZERO, "mtime": mtime, "used": _use, "ms": Time.get_ticks_msec(), "bytes": 0}
	_cache[key] = e
	Store.spawn(_decode_job.bind(path, mtime, small), "note image")
	return e


## Texture of `path` right now: cached, or decoded synchronously (call on the main thread; for one-off uses
## such as a handout). null when it cannot be decoded.
static func texture_now(path: String) -> Texture2D:
	if path.is_empty() or not FileAccess.file_exists(path):
		return null
	var mtime := FileAccess.get_modified_time(path)
	var e: Dictionary = _cache.get(path, {})
	if not e.is_empty() and int(e["mtime"]) == mtime and e["state"] == "ok":
		_use += 1
		e["used"] = _use
		e["ms"] = Time.get_ticks_msec()
		return e["tex"]
	var img := decode(path)
	var size := Vector2i.ZERO
	if img != null:
		size = img.get_size()
		_fit(img, MAX_PX)
	_store(path, false, img, size, mtime)
	return (_cache[path] as Dictionary).get("tex")


## Texture of `path` WITHOUT decoding on the calling thread (notesimg-fix): the cached texture when it is
## decoded, otherwise a transparent placeholder ImageTexture that receives the picture (`set_image`: same
## object, same RID) as soon as the background decode finished — a RichTextLabel showing it as [img] redraws
## by itself (it listens to the texture's `changed`). null when the file is missing or cannot be decoded.
## small: at most SMALL_PX, for cards, tiles and thumbnails.
static func texture_async(path: String, small: bool = false) -> Texture2D:
	var e := _request(path, small)
	var key := path + SMALL if small else path
	match str(e["state"]):
		"ok":
			return e["tex"]
		"loading":
			var h: ImageTexture = _holders.get(key)
			if h == null:
				h = ImageTexture.create_from_image(Image.create(1, 1, false, Image.FORMAT_RGBA8))
				_holders[key] = h
			return h
	return null


## Pixel size of the picture in `path` without decoding it: the decoded size when known, else read from the
## file header (PNG, JPEG, GIF, WebP, BMP, TGA; SVG from width / height / viewBox). Vector2i.ZERO when unknown.
static func header_size(path: String) -> Vector2i:
	var known := original_size(path)
	if known.x > 0 and known.y > 0:
		return known
	if path.is_empty() or not FileAccess.file_exists(path):
		return Vector2i.ZERO
	var key := "%s:%d" % [path, FileAccess.get_modified_time(path)]
	if _head_sizes.has(key):
		return _head_sizes[key]
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return Vector2i.ZERO
	var total := fa.get_length()
	var head := fa.get_buffer(mini(total, 256 * 1024))
	var ext := Notes.sniff_image_ext(head)
	if ext.is_empty():
		ext = path.get_extension().to_lower()
	var size := Notes.image_size_of(head, ext)
	if size == Vector2i.ZERO and ext in ["jpg", "jpeg"] and total > head.size() and total <= 16 * 1024 * 1024:
		fa.seek(0)
		size = Notes.image_size_of(fa.get_buffer(total), ext)      # SOF behind a large EXIF block
	fa.close()
	if size == Vector2i.ZERO and ext == "svg":
		size = svg_size(head.get_string_from_utf8())
	if _head_sizes.size() > 512:
		_head_sizes.clear()
	_head_sizes[key] = size
	return size


## Size of an SVG document from its root element: width / height (px or plain numbers), else the viewBox.
static func svg_size(text: String) -> Vector2i:
	var i := text.find("<svg")
	if i < 0:
		return Vector2i.ZERO
	var close := text.find(">", i)
	var tag := text.substr(i, (close - i) if close > i else 2048)
	var wh := Vector2.ZERO
	for k in 2:
		var m := RegEx.create_from_string("\\s%s\\s*=\\s*[\"']\\s*([0-9.]+)\\s*(px)?\\s*[\"']" % ["width", "height"][k]).search(tag)
		if m != null:
			wh[k] = m.get_string(1).to_float()
	if wh.x > 0.0 and wh.y > 0.0:
		return Vector2i(int(wh.x), int(wh.y))
	var vb := RegEx.create_from_string("viewBox\\s*=\\s*[\"']\\s*[-0-9.]+[\\s,]+[-0-9.]+[\\s,]+([0-9.]+)[\\s,]+([0-9.]+)").search(tag)
	if vb != null and vb.get_string(1).to_float() > 0.0 and vb.get_string(2).to_float() > 0.0:
		return Vector2i(int(vb.get_string(1).to_float()), int(vb.get_string(2).to_float()))
	return Vector2i.ZERO


## Original pixel size of a decoded picture (Vector2i.ZERO until known).
static func original_size(path: String) -> Vector2i:
	var size: Vector2i = (_cache.get(path, {}) as Dictionary).get("size", Vector2i.ZERO)
	return size if size.x > 0 else (_cache.get(path + SMALL, {}) as Dictionary).get("size", Vector2i.ZERO)


## Drop the cached textures of `path` (e.g. after the file was replaced in place).
static func forget(path: String) -> void:
	_cache.erase(path)
	_cache.erase(path + SMALL)


## Decode any supported picture file (thread-safe). null when unsupported / damaged.
static func decode(path: String) -> Image:
	if not FileAccess.file_exists(path):
		return null
	var head := PackedByteArray()
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa != null:
		head = fa.get_buffer(4)
		fa.close()
	if head.size() >= 4 and head[0] == 0x47 and head[1] == 0x49 and head[2] == 0x46:
		return decode_gif(FileAccess.get_file_as_bytes(path))
	return LibImport.load_image(path)


static func _decode_job(path: String, mtime: int, small: bool) -> void:
	var img := decode(path)
	var size := Vector2i.ZERO
	if img != null:
		size = img.get_size()
		_fit(img, SMALL_PX if small else MAX_PX)
	_loaded.call_deferred(path, small, img, size, mtime)


static func _fit(img: Image, max_px: int) -> void:
	if maxi(img.get_width(), img.get_height()) > max_px:
		LibImport.fit_image(img, max_px)
	if img.is_compressed():
		img.decompress()
	if not img.has_mipmaps():
		img.generate_mipmaps()


static func _loaded(path: String, small: bool, img: Image, size: Vector2i, mtime: int) -> void:
	var e: Dictionary = _cache.get(path + SMALL if small else path, {})
	if e.is_empty() or int(e["mtime"]) != mtime:
		return                                   # forgotten or replaced meanwhile
	_store(path, small, img, size, mtime)
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and not small:               # (small ones are only handed out by texture_async, filled in place)
		tree.call_group(GROUP, "_rich_image_loaded", path)


static func _store(path: String, small: bool, img: Image, size: Vector2i, mtime: int) -> void:
	_use += 1
	var key := path + SMALL if small else path
	var holder: ImageTexture = _holders.get(key)
	_holders.erase(key)
	var e := {"state": "fail", "tex": null, "size": size, "mtime": mtime, "used": _use, "ms": Time.get_ticks_msec(), "bytes": 0}
	if img != null and not img.is_empty():
		var tex: ImageTexture = holder
		if tex != null:
			tex.set_image(img)                   # handed out by texture_async(): filled in place (same RID)
		else:
			tex = ImageTexture.create_from_image(img)
		e["state"] = "ok"
		e["tex"] = tex
		e["bytes"] = img.get_data_size()
	_cache[key] = e
	_trim()


## Graphics memory of the kept textures.
static func bytes() -> int:
	var sum := 0
	for k: String in _cache:
		sum += int(_cache[k]["bytes"])
	return sum


static func _in_use(e: Dictionary) -> bool:
	var t: Texture2D = e["tex"]
	return t != null and t.get_reference_count() > 2       # the cache's own reference + this variable


static func _trim() -> void:
	var sum := bytes()
	if _cache.size() <= MAX_ENTRIES and sum <= MAX_BYTES:
		return
	var now := Time.get_ticks_msec()
	var keys := _cache.keys()
	keys.sort_custom(func(a: Variant, b: Variant) -> bool: return int(_cache[a]["used"]) < int(_cache[b]["used"]))
	for k: String in keys:
		if _cache.size() <= MAX_ENTRIES and sum <= MAX_BYTES:
			return
		var e: Dictionary = _cache[k]
		if e["state"] != "loading" and now - int(e["ms"]) >= KEEP_MSEC and not _in_use(e):
			sum -= int(e["bytes"])
			_cache.erase(k)
	# still too much, but on the screen or just decoded: look again later
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or _trim_later:
		return
	_trim_later = true
	tree.create_timer(5.0).timeout.connect(func() -> void:
		_trim_later = false
		_trim())

# ====================================================================== GIF (first frame)

## First frame of a GIF87a / GIF89a file as an RGBA image (transparency kept, interlacing handled).
## null for damaged files or pictures above GIF_MAX_PIXELS.
static func decode_gif(b: PackedByteArray) -> Image:
	var n := b.size()
	if n < 13 or b[0] != 0x47 or b[1] != 0x49 or b[2] != 0x46:
		return null
	var sw := b[6] | (b[7] << 8)
	var sh := b[8] | (b[9] << 8)
	if sw <= 0 or sh <= 0 or sw * sh > GIF_MAX_PIXELS:
		return null
	var packed := b[10]
	var p := 13
	var gct := PackedByteArray()
	if packed & 0x80:
		var size := 3 * (1 << ((packed & 7) + 1))
		if p + size > n:
			return null
		gct = b.slice(p, p + size)
		p += size
	var transparent := -1
	while p < n:
		var tag := b[p]
		p += 1
		if tag == 0x21:                          # extension
			if p >= n:
				return null
			var label := b[p]
			p += 1
			if label == 0xf9 and p + 5 <= n and b[p] == 4:
				transparent = b[p + 4] if (b[p + 1] & 1) else -1
			while p < n:
				var sz := b[p]
				p += 1
				if sz == 0:
					break
				p += sz
		elif tag == 0x2c:                        # image descriptor
			if p + 9 > n:
				return null
			var fx := b[p] | (b[p + 1] << 8)
			var fy := b[p + 2] | (b[p + 3] << 8)
			var fw := b[p + 4] | (b[p + 5] << 8)
			var fh := b[p + 6] | (b[p + 7] << 8)
			var fp := b[p + 8]
			p += 9
			var ct := gct
			if fp & 0x80:
				var lsize := 3 * (1 << ((fp & 7) + 1))
				if p + lsize > n:
					return null
				ct = b.slice(p, p + lsize)
				p += lsize
			if ct.is_empty() or fw <= 0 or fh <= 0 or p >= n:
				return null
			# notesimg-fix: a frame above the limit (crafted / damaged file: 65535 x 65535 in a 10 x 10 screen)
			# would allocate gigabytes and loop for hours; a frame entirely off screen shows nothing
			if fw * fh > GIF_MAX_PIXELS or fx >= sw or fy >= sh:
				return null
			var min_code := b[p]
			p += 1
			var data := PackedByteArray()
			while p < n:
				var sz2 := b[p]
				p += 1
				if sz2 == 0:
					break
				data.append_array(b.slice(p, mini(p + sz2, n)))
				p += sz2
			var idx := _lzw(data, min_code, fw * fh)
			if idx.is_empty():
				return null
			var rgba := PackedByteArray()
			rgba.resize(sw * sh * 4)
			var rows := PackedInt32Array()
			if fp & 0x40:                        # interlaced: rows in 4 passes
				for pass_def: Array in [[0, 8], [4, 8], [2, 4], [1, 2]]:
					var r: int = pass_def[0]
					while r < fh:
						rows.append(r)
						r += int(pass_def[1])
			else:
				rows.resize(fh)
				for r in fh:
					rows[r] = r
			var colors := ct.size() / 3
			var vis_w := mini(fw, sw - fx)           # only the part inside the logical screen is drawn
			for src_row in fh:
				var y := fy + rows[src_row]
				if y >= sh:
					continue
				var i := src_row * fw
				for x in vis_w:
					var c := idx[i + x]
					var px := fx + x
					if c == transparent or c >= colors:
						continue
					var o := (y * sw + px) * 4
					rgba[o] = ct[c * 3]
					rgba[o + 1] = ct[c * 3 + 1]
					rgba[o + 2] = ct[c * 3 + 2]
					rgba[o + 3] = 255
			return Image.create_from_data(sw, sh, false, Image.FORMAT_RGBA8, rgba)
		elif tag == 0x3b:
			break
		else:
			return null
	return null


## GIF LZW decoder -> colour indices (a truncated stream returns what was decoded so far).
static func _lzw(data: PackedByteArray, min_size: int, npix: int) -> PackedByteArray:
	if min_size < 2 or min_size > 8 or npix <= 0:
		return PackedByteArray()
	var clear := 1 << min_size
	var eoi := clear + 1
	var prefix := PackedInt32Array()
	prefix.resize(4096)
	var suffix := PackedByteArray()
	suffix.resize(4096)
	var first := PackedByteArray()
	first.resize(4096)
	for k in clear:
		suffix[k] = k
		first[k] = k
	var stack := PackedByteArray()
	stack.resize(4097)
	var out := PackedByteArray()
	out.resize(npix)
	var op := 0
	var code_size := min_size + 1
	var next := eoi + 1
	var prev := -1
	var bits := 0
	var nbits := 0
	var dp := 0
	var dn := data.size()
	while op < npix:
		while nbits < code_size:
			if dp >= dn:
				return out
			bits |= data[dp] << nbits
			dp += 1
			nbits += 8
		var code := bits & ((1 << code_size) - 1)
		bits >>= code_size
		nbits -= code_size
		if code == clear:
			code_size = min_size + 1
			next = eoi + 1
			prev = -1
			continue
		if code == eoi:
			break
		if prev == -1:
			if code >= clear:
				break
			out[op] = code
			op += 1
			prev = code
			continue
		var sp := 0
		var c := code
		if code == next:
			stack[sp] = first[prev]
			sp += 1
			c = prev
		elif code > next:
			break                                    # corrupt stream
		while c > eoi:
			stack[sp] = suffix[c]
			sp += 1
			c = prefix[c]
		stack[sp] = c
		sp += 1
		var fc := c
		while sp > 0 and op < npix:
			sp -= 1
			out[op] = stack[sp]
			op += 1
		if next < 4096:
			prefix[next] = prev
			suffix[next] = fc
			first[next] = first[prev]
			next += 1
			if next == (1 << code_size) and code_size < 12:
				code_size += 1
		prev = code
	return out
