class_name MarketThumbs
extends RefCounted
## Small disk-cached remote image fetcher for marketplace thumbnails / previews.
##
##   MarketThumbs.request(url, func(tex: Texture2D) -> void: …)     # tex == null on failure
##
## * bounded concurrency (MAX_PARALLEL requests at a time, newest request first so the cards that
##   just scrolled into view win),
## * images are decoded and downscaled on WorkerThreadPool and stored as WebP in
##   <workspace>/cache/market/thumbs (pruned to DISK_MAX_FILES, oldest first),
## * small in-memory LRU of textures,
## * honours MarketListing.offline (cache only).
## * SVG bodies from the network are untrusted: they are only handed to the engine's SVG
##   rasteriser after `svg_check()` proved them well-formed (truncated / malformed SVG crashes
##   the rasteriser) and the raster size is capped.
## * every pool task is joined (`_join_tasks`) so that no finished task keeps its bound image /
##   body alive and nothing is left running at shutdown (`MarketThumbs.shutdown()`).

const MAX_PARALLEL := 4
const MAX_PX := 640
const MEM_MAX := 240
const DISK_MAX_FILES := 2000
const MAX_BYTES := 16 * 1024 * 1024
## Untrusted SVG limits (bytes of markup, number of elements, raster edge in px).
const SVG_MAX_BYTES := 1024 * 1024
const SVG_MAX_ELEMENTS := 20000
const SVG_MAX_PX := 1024
const _SVG_PATH_CHARS := "0123456789.,+-eE \t\n\rMmZzLlHhVvCcSsQqTtAa"

static var _inst: MarketThumbs

var _mem: Dictionary = {}              # url -> Texture2D
var _order: Array[String] = []         # LRU, oldest first
var _waiting: Dictionary = {}          # url -> Array[Callable]
var _queue: Array[String] = []
var _active := 0
var _failed: Dictionary = {}           # url -> true (this session)
var _pruned := false
var _tasks: Array[int] = []            # WorkerThreadPool task ids not joined yet


static func _i() -> MarketThumbs:
	if _inst == null:
		_inst = MarketThumbs.new()
	return _inst


## Calls `cb` with the texture (immediately when cached in memory, later otherwise).
static func request(url: String, cb: Callable) -> void:
	_i()._request(url, cb)


## Texture if already in memory, else null (never triggers IO).
static func cached(url: String) -> Texture2D:
	return _i()._mem.get(url)


static func cache_dir() -> String:
	return App.cache_dir("market/thumbs")


static func cache_path(url: String) -> String:
	return cache_dir().path_join(url.sha1_text() + ".webp")


## Forget queued requests nobody waits for any more (e.g. after the grid was rebuilt).
static func drop_stale() -> void:
	_i()._drop_stale()


static func pending_count() -> int:
	return _i()._queue.size() + _i()._active


## Wait for every decode task (call before quitting / when the market view leaves the tree).
static func shutdown() -> void:
	if _inst != null:
		_inst._join_tasks(true)


## Number of pool tasks that were started but not joined yet (tests).
static func unjoined_tasks() -> int:
	return _i()._tasks.size() if _inst != null else 0


func _spawn(c: Callable) -> void:
	_join_tasks(false)
	_tasks.append(WorkerThreadPool.add_task(c, false, "Market thumbnail"))


## Join finished tasks (all of them, blocking, when `wait`).
func _join_tasks(wait: bool) -> void:
	var keep: Array[int] = []
	for id in _tasks:
		if wait or WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
		else:
			keep.append(id)
	_tasks = keep


func _request(url: String, cb: Callable) -> void:
	if url.is_empty() or _failed.has(url):
		cb.call(null)
		return
	if _mem.has(url):
		_touch(url)
		cb.call(_mem[url])
		return
	if _waiting.has(url):
		(_waiting[url] as Array).append(cb)
		# bump: most recently requested loads first
		var qi := _queue.find(url)
		if qi >= 0 and qi != _queue.size() - 1:
			_queue.remove_at(qi)
			_queue.append(url)
		return
	_waiting[url] = [cb]
	_queue.append(url)
	_pump()


func _drop_stale() -> void:
	var keep: Array[String] = []
	for url in _queue:
		var alive := false
		for cb: Callable in _waiting.get(url, []):
			if cb.is_valid():
				alive = true
				break
		if alive:
			keep.append(url)
		else:
			_waiting.erase(url)
	_queue = keep


func _pump() -> void:
	if not _pruned:
		_pruned = true
		_spawn(_prune_disk.bind(cache_dir()))
	while _active < MAX_PARALLEL and not _queue.is_empty():
		var url: String = _queue.pop_back()
		_active += 1
		_load(url)


func _load(url: String) -> void:
	var path := cache_path(url)
	if FileAccess.file_exists(path):
		_spawn(_decode_file.bind(url, path))
		return
	if url.begins_with("/") or url.begins_with("file://"):
		var local := url.trim_prefix("file://")
		if FileAccess.file_exists(local):
			_spawn(_decode_bytes.bind(url, FileAccess.get_file_as_bytes(local), path))
		else:
			_done(url, null)
		return
	if MarketListing.offline or not MarketDlProto.parse_url(url)["ok"]:
		_done(url, null, false)
		return
	var topts := {"timeout": 20.0, "headers": ["Accept: image/*"]}
	var res: Dictionary
	if MarketListing.http_fetch.is_valid():
		res = await MarketListing.http_fetch.call(url, topts)       # tests: no network
	else:
		res = await Http.fetch(url, topts)
	var body: PackedByteArray = res.get("body", PackedByteArray())
	if not bool(res.get("ok", false)) or body.is_empty() or body.size() > MAX_BYTES:
		_done(url, null)
		return
	_spawn(_decode_bytes.bind(url, body, path))


# ---- worker thread

func _decode_file(url: String, path: String) -> void:
	var img := Image.new()
	if img.load(path) != OK or img.is_empty():
		DirAccess.remove_absolute(path)
		_done.call_deferred(url, null)
		return
	_done.call_deferred(url, img)


func _decode_bytes(url: String, body: PackedByteArray, path: String) -> void:
	var img := image_from_bytes(body)
	if img == null or img.is_empty():
		_done.call_deferred(url, null)
		return
	var w := img.get_width()
	var h := img.get_height()
	var longest := maxi(w, h)
	if longest > MAX_PX:
		var k := float(MAX_PX) / float(longest)
		img.resize(maxi(1, int(round(w * k))), maxi(1, int(round(h * k))), Image.INTERPOLATE_LANCZOS)
	if img.is_compressed():
		img.decompress()
	img.save_webp(path, true, 0.86)
	_done.call_deferred(url, img)


## Decode PNG / JPEG / WebP / BMP / SVG from memory by sniffing the magic bytes (null if unknown).
static func image_from_bytes(body: PackedByteArray) -> Image:
	if body.size() < 12:
		return null
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	if body[0] == 0x89 and body[1] == 0x50 and body[2] == 0x4E and body[3] == 0x47:
		err = img.load_png_from_buffer(body)
	elif body[0] == 0xFF and body[1] == 0xD8:
		err = img.load_jpg_from_buffer(body)
	elif body[0] == 0x52 and body[1] == 0x49 and body[2] == 0x46 and body[3] == 0x46 and body[8] == 0x57 and body[9] == 0x45:
		err = img.load_webp_from_buffer(body)
	elif body[0] == 0x42 and body[1] == 0x4D:
		err = img.load_bmp_from_buffer(body)
	elif _starts_with_markup(body):
		var head := body.slice(0, mini(body.size(), 512)).get_string_from_utf8().to_lower()
		if head.find("<svg") >= 0 or head.find("<?xml") >= 0:
			# untrusted markup: only well-formed, size-capped SVG reaches the rasteriser
			var chk := svg_check(body)
			if not bool(chk["ok"]):
				return null
			err = img.load_svg_from_buffer(body, float(chk["scale"]))
	if err != OK or img.is_empty():
		return null
	return img


## Strict validation of an untrusted SVG document before it is rasterised.
## -> {ok: bool, reason: String, scale: float (raster scale that keeps the longest edge ≤ SVG_MAX_PX)}
## Rejects: oversized bodies, invalid UTF-8, DOCTYPE / ENTITY declarations, unbalanced or unclosed
## tags, unterminated attributes / comments / CDATA, a root element other than <svg>, content after
## the root, too many elements, path data with characters outside the path grammar, absurd sizes.
static func svg_check(body: PackedByteArray) -> Dictionary:
	var bad := func(reason: String) -> Dictionary: return {"ok": false, "reason": reason, "scale": 1.0}
	if body.is_empty() or body.size() > SVG_MAX_BYTES:
		return bad.call("size")
	var s := body.get_string_from_utf8()
	if s.is_empty() or s.length() < 8:
		return bad.call("encoding")
	var low := s.to_lower()
	if low.find("<!doctype") >= 0 or low.find("<!entity") >= 0:
		return bad.call("doctype")
	var n := s.length()
	var pos := 0
	var stack: Array[String] = []
	var elements := 0
	var root_seen := false
	var root_closed := false
	var root_attrs := {}
	while pos < n:
		var lt := s.find("<", pos)
		if lt < 0:
			if not s.substr(pos).strip_edges().is_empty() and (root_closed or not root_seen):
				return bad.call("text outside root")
			break
		if (root_closed or not root_seen) and not s.substr(pos, lt - pos).strip_edges().is_empty():
			return bad.call("text outside root")
		if s.substr(lt, 4) == "<!--":
			var ce := s.find("-->", lt + 4)
			if ce < 0:
				return bad.call("unterminated comment")
			pos = ce + 3
			continue
		if s.substr(lt, 9) == "<![CDATA[":
			var cd := s.find("]]>", lt + 9)
			if cd < 0 or stack.is_empty():
				return bad.call("cdata")
			pos = cd + 3
			continue
		if s.substr(lt, 2) == "<?":
			var pe := s.find("?>", lt + 2)
			if pe < 0 or root_seen:
				return bad.call("processing instruction")
			pos = pe + 2
			continue
		if s.substr(lt, 2) == "<!":
			return bad.call("declaration")
		var closing := s.substr(lt, 2) == "</"
		var i := lt + (2 if closing else 1)
		var ns := i
		while i < n and _is_name_char(s.unicode_at(i)):
			i += 1
		var name := s.substr(ns, i - ns)
		if name.is_empty():
			return bad.call("tag name")
		if closing:
			while i < n and _is_space(s.unicode_at(i)):
				i += 1
			if i >= n or s[i] != ">" or stack.is_empty() or stack.back() != name:
				return bad.call("unbalanced </%s>" % name)
			stack.pop_back()
			if stack.is_empty():
				root_closed = true
			pos = i + 1
			continue
		if root_closed:
			return bad.call("second root")
		elements += 1
		if elements > SVG_MAX_ELEMENTS:
			return bad.call("too many elements")
		# attributes: name="value" | name='value', separated by white space
		var attrs := {}
		var self_close := false
		while true:
			var had_space := false
			while i < n and _is_space(s.unicode_at(i)):
				i += 1
				had_space = true
			if i >= n:
				return bad.call("unterminated tag")
			if s[i] == ">":
				i += 1
				break
			if s[i] == "/":
				if i + 1 < n and s[i + 1] == ">":
					self_close = true
					i += 2
					break
				return bad.call("stray /")
			if not had_space:
				return bad.call("attribute without separator")
			var an := i
			while i < n and _is_name_char(s.unicode_at(i)):
				i += 1
			var aname := s.substr(an, i - an)
			if aname.is_empty():
				return bad.call("attribute name")
			while i < n and _is_space(s.unicode_at(i)):
				i += 1
			if i >= n or s[i] != "=":
				return bad.call("attribute without value")
			i += 1
			while i < n and _is_space(s.unicode_at(i)):
				i += 1
			if i >= n or not (s[i] == "\"" or s[i] == "'"):
				return bad.call("unquoted attribute")
			var q := s[i]
			var ve := s.find(q, i + 1)
			if ve < 0:
				return bad.call("unterminated attribute")
			var value := s.substr(i + 1, ve - i - 1)
			if value.find("<") >= 0:
				return bad.call("< in attribute")
			if attrs.has(aname):
				return bad.call("duplicate attribute")
			attrs[aname] = value
			i = ve + 1
		if not root_seen:
			if name.to_lower() != "svg" and not name.to_lower().ends_with(":svg"):
				return bad.call("root is not svg")
			root_seen = true
			root_attrs = attrs
		var d := str(attrs.get("d", ""))
		for ch in d:
			if _SVG_PATH_CHARS.find(ch) < 0:
				return bad.call("path data")
		if self_close:
			if stack.is_empty():
				root_closed = true
		else:
			stack.append(name)
		pos = i
	if not root_seen or not root_closed or not stack.is_empty():
		return bad.call("unterminated document")
	# raster size: width/height (unitless or px) or the viewBox; cap the longest edge
	var w := _svg_len(str(root_attrs.get("width", "")))
	var h := _svg_len(str(root_attrs.get("height", "")))
	var vb := str(root_attrs.get("viewBox", root_attrs.get("viewbox", ""))).replace(",", " ").split(" ", false)
	if (w <= 0.0 or h <= 0.0) and vb.size() == 4:
		w = vb[2].to_float() if w <= 0.0 else w
		h = vb[3].to_float() if h <= 0.0 else h
	if is_nan(w) or is_nan(h) or is_inf(w) or is_inf(h) or w < 0.0 or h < 0.0:
		return bad.call("size attributes")
	var longest := maxf(w, h)
	var scale := 1.0
	if longest > SVG_MAX_PX:
		scale = float(SVG_MAX_PX) / longest
	if longest > 0.0 and longest * scale < 1.0:
		return bad.call("degenerate size")
	return {"ok": true, "reason": "", "scale": scale}


## First non-blank byte (after an optional UTF-8 BOM) is "<" – binary bodies are never decoded as text.
static func _starts_with_markup(body: PackedByteArray) -> bool:
	var i := 3 if body.size() >= 3 and body[0] == 0xEF and body[1] == 0xBB and body[2] == 0xBF else 0
	while i < body.size() and i < 64 and body[i] in [32, 9, 10, 13]:
		i += 1
	return i < body.size() and body[i] == 60


static func _is_space(c: int) -> bool:
	return c == 32 or c == 9 or c == 10 or c == 13


static func _is_name_char(c: int) -> bool:
	return (c >= 97 and c <= 122) or (c >= 65 and c <= 90) or (c >= 48 and c <= 57) or c == 45 or c == 95 or c == 58 or c == 46


## Length attribute in px ("24", "24px", "24.5"); -1 for empty / relative units (%, em …).
static func _svg_len(v: String) -> float:
	var t := v.strip_edges().trim_suffix("px")
	if t.is_empty() or not t.is_valid_float():
		return -1.0
	return t.to_float()


static func _prune_disk(dir: String) -> void:
	var files := DirAccess.get_files_at(dir)
	if files.size() <= DISK_MAX_FILES:
		return
	var entries: Array = []
	for f in files:
		entries.append([FileAccess.get_modified_time(dir.path_join(f)), f])
	entries.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) < int(b[0]))
	for i in entries.size() - DISK_MAX_FILES:
		DirAccess.remove_absolute(dir.path_join(str(entries[i][1])))


# ---- main thread

func _done(url: String, img: Image, remember_failure: bool = true) -> void:
	_join_tasks(false)
	_active = maxi(0, _active - 1)
	var tex: Texture2D = null
	if img != null and not img.is_empty():
		tex = ImageTexture.create_from_image(img)
	if tex != null:
		_mem[url] = tex
		_touch(url)
		while _order.size() > MEM_MAX:
			_mem.erase(_order.pop_front())
	elif remember_failure:
		_failed[url] = true
	var cbs: Array = _waiting.get(url, [])
	_waiting.erase(url)
	for cb: Callable in cbs:
		if cb.is_valid():          # bound methods of freed nodes are invalid (lambdas are not: use methods)
			cb.call(tex)
	_pump()


func _touch(url: String) -> void:
	_order.erase(url)
	_order.append(url)
