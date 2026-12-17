class_name OfficialPacks
extends RefCounted
## The packages Table Imp offers itself: official-packages/index.json in the app's repository (languages, designs, icon
## sets, compendium translations). Read once per app run; downloads are checked against the sha256 of the index.

const INDEX_URL := "https://raw.githubusercontent.com/Ga-Re/Table-Imp/main/official-packages/index.json"

static var _entries: Array = []
static var _loaded := false
## Test seam: replaces the network for the index and the downloads. fetch.call(url, opts) -> an Http.fetch result
## ({ok, code, body: PackedByteArray}; may be async). Callable() = the Http autoload. Call reset() after changing it.
static var fetch_override: Callable = Callable()


## Forget the index read in this run (tests; the next entries() reads it again).
static func reset() -> void:
	_entries = []
	_loaded = false


## True when the index was read in this run (entries() returning [] then means: nothing of that type).
static func is_loaded() -> bool:
	return _loaded


## True when version a is newer than version b ("1.10.0" > "1.9.2"; numeric parts, a missing part counts 0).
## An empty b (unknown installed version) is older than any non-empty a.
static func is_newer(a: String, b: String) -> bool:
	if a.strip_edges().is_empty():
		return false
	if b.strip_edges().is_empty():
		return true
	var pa := a.strip_edges().trim_prefix("v").split(".")
	var pb := b.strip_edges().trim_prefix("v").split(".")
	for i in maxi(pa.size(), pb.size()):
		var x := pa[i].to_int() if i < pa.size() else 0
		var y := pb[i].to_int() if i < pb.size() else 0
		if x != y:
			return x > y
	return false


static func _fetch(url: String, opts: Dictionary) -> Dictionary:
	if fetch_override.is_valid():
		var r: Variant = await fetch_override.call(url, opts)
		return r if r is Dictionary else {"ok": false}
	var tree := Engine.get_main_loop() as SceneTree
	var http := tree.root.get_node_or_null("/root/Http") if tree != null else null
	if http == null:
		return {"ok": false}
	return await http.fetch(url, opts)


## Downloads and pictures: on this computer only (the workspace is often a synced cloud folder); tests use their workspace.
static func cache_dir() -> String:
	var iso := OS.get_environment("DMC_WORKSPACE")
	var d := iso.path_join("official") if not iso.is_empty() else OS.get_user_data_dir().path_join("official")
	Store.ensure_dir(d)
	return d


## Entries of the index of one type ("language", "look", "icons", "compendium_translation") (await). [] = not reachable.
static func entries(type: String, fresh: bool = false) -> Array:
	if not _loaded or fresh:
		var res: Dictionary = await _fetch(INDEX_URL, {"timeout": 15})
		var d: Variant = null
		var j := JSON.new()
		if bool(res.get("ok", false)) and res.get("body") is PackedByteArray and j.parse((res["body"] as PackedByteArray).get_string_from_utf8()) == OK:
			d = j.data
		if d is Dictionary and (d as Dictionary).get("entries") is Array:
			_entries = (d["entries"] as Array).filter(func(e: Variant) -> bool: return e is Dictionary)
			_loaded = true
		else:
			return []
	return _entries.filter(func(e: Dictionary) -> bool: return str(e.get("type", "")) == type)


## Download the package of an index entry into the cache (await). -> {ok, path, error (English)}
static func download(entry: Dictionary) -> Dictionary:
	var url := str(entry.get("download", ""))
	if not url.begins_with("https://"):
		return {"ok": false, "path": "", "error": "The package could not be downloaded."}
	var res: Dictionary = await _fetch(url, {"timeout": 120})
	if not bool(res.get("ok", false)) or not (res.get("body") is PackedByteArray):
		return {"ok": false, "path": "", "error": "The package could not be downloaded."}
	var want := str(entry.get("sha256", "")).to_lower()
	if not want.is_empty():
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_SHA256)
		ctx.update(res["body"])
		if ctx.finish().hex_encode() != want:
			return {"ok": false, "path": "", "error": "The downloaded package is damaged. Please try again."}
	var path := cache_dir().path_join(Store.safe_filename(url.get_file()))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "path": "", "error": "The file could not be written."}
	f.store_buffer(res["body"])
	f.close()
	return {"ok": true, "path": path, "error": ""}


## A preview picture of an index entry (await; cached in the cache folder). null = none.
static func picture(entry: Dictionary) -> Texture2D:
	var url := str(entry.get("image", ""))
	if not url.begins_with("https://"):
		return null
	# the picture of each version: a rebuilt design keeps its file name in the repository
	var path := cache_dir().path_join("pic-%s-%s" % [Store.safe_filename(str(entry.get("version", ""))), Store.safe_filename(url.get_file())])
	if not FileAccess.file_exists(path):
		var tree := Engine.get_main_loop() as SceneTree
		var res: Dictionary = await tree.root.get_node("/root/Http").fetch(url, {"timeout": 30})
		if not bool(res.get("ok", false)):
			return null
		Store.write_bytes(path, res["body"])
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	img.convert(Image.FORMAT_RGBA8)
	return ImageTexture.create_from_image(img)
