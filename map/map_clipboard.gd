class_name MapClipboard
extends RefCounted
## wave 10 (KEY linking, spec 5): the app's own clipboard for map items, SHARED by the map editor and Play — copy in
## one, paste in the other (⌘C / ⌘X / ⌘V). Entries [{kind, item}] in the copying view's terms (editor: any editor kind;
## Play: "runtime" scene items, "token", map-file "object" / "image"); a map image also carries `object` = the same
## picture as an object (the pasting side may not know the picture's drawn size).
##
## The system clipboard gets a short text marker ("Table Imp: 3 map items") so a later copy in ANY app wins: when the
## system clipboard holds other text or a picture, ⌘V on the map does not paste the old items (a picture is imported
## instead — the views do that). Headless (tests) has no system clipboard: the app clipboard alone counts.

const MARKER_PREFIX := "Table Imp: "

static var _entries: Array = []
static var _source := ""
static var _cell := 0.0
static var _marker := ""
static var _origin := ""


## Remember copied items (deep copies). source "editor" | "play", cell_px of the source map's grid; origin (linking-fix)
## = the copying scene / map (Play: the scene id — a paste into the same scene keeps the scene's layer switches).
static func put(entries: Array, source: String, cell_px: float, origin: String = "") -> void:
	_entries = []
	_origin = origin
	for e: Variant in entries:
		if e is Dictionary and (e as Dictionary).get("item") is Dictionary:
			_entries.append((e as Dictionary).duplicate(true))
	_source = source
	_cell = maxf(1.0, cell_px)
	_marker = MARKER_PREFIX + (I18n.t("1 map item") if _entries.size() == 1 else I18n.t("%d map items") % _entries.size())
	if not _entries.is_empty() and _has_os():
		DisplayServer.clipboard_set(_marker)


static func clear() -> void:
	_entries = []
	_source = ""
	_origin = ""
	_marker = ""


static func _has_os() -> bool:
	return not App.is_headless() and DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)


## Are there copied map items to paste (and no newer copy in another app)?
static func has_items() -> bool:
	if _entries.is_empty():
		return false
	if not _has_os():
		return true
	if DisplayServer.clipboard_has_image():
		return false
	var t := DisplayServer.clipboard_get()
	return t.is_empty() or t == _marker


## A picture on the system clipboard (newer than the app's items) — null if none.
static func os_image() -> Image:
	if not _has_os() or not DisplayServer.clipboard_has_image():
		return null
	var img := DisplayServer.clipboard_get_image()
	return img if img != null and not img.is_empty() else null


static func source() -> String:
	return _source


static func cell_px() -> float:
	return _cell


static func origin() -> String:
	return _origin


## linking-fix (D12): remember on a copied entry that its LAYERS hide it from the players (MapView.layer_gm_parts):
## clip_gm = its sub-layer is GM-only, clip_band_gm = its fixed layer is hidden from the players for this scene (Play).
static func mark_gm(e: Dictionary, parts: Dictionary) -> void:
	for key: String in ["item", "object"]:
		if not (e.get(key) is Dictionary):
			continue
		var it: Dictionary = e[key]
		if bool(parts.get("sub", false)):
			it["clip_gm"] = true
		if bool(parts.get("band", false)):
			it["clip_band_gm"] = true


## linking-fix (D12): the pasting side. A copy that lost its sub-layer (lost_layer) or its scene's layer switch
## (lost_band) is hidden from the players by itself: gm_only on objects / map images / scene items, hidden on tokens —
## never visible on the TV where the original was not. Always clears the marks.
static func apply_gm(kind: String, it: Dictionary, lost_layer: bool, lost_band: bool) -> void:
	var gm := (lost_layer and bool(it.get("clip_gm", false))) or (lost_band and bool(it.get("clip_band_gm", false)))
	it.erase("clip_gm")
	it.erase("clip_band_gm")
	if gm:
		it["hidden" if kind == "token" else "gm_only"] = true


static func count() -> int:
	return _entries.size()


## Deep copies of the entries (kinds filtered when `kinds` is not empty).
static func entries(kinds: Array = []) -> Array:
	var out: Array = []
	for e: Dictionary in _entries:
		if kinds.is_empty() or kinds.has(str(e.get("kind", ""))):
			out.append(e.duplicate(true))
	return out


## Centre of the entries' positions (map px of the source).
static func anchor(list: Array) -> Vector2:
	var r := Rect2()
	var first := true
	for e: Dictionary in list:
		var it: Dictionary = e.get("object", e["item"]) if str(e.get("kind", "")) == "image" and e.get("object") is Dictionary else e["item"]
		if not it.has("pos"):
			continue
		var p := Store.v2(it.get("pos"))
		r = Rect2(p, Vector2.ZERO) if first else r.expand(p)
		first = false
	return r.get_center()


## Move pos-based entries so that their anchor lands on `at`, scaling the layout (and attachment offsets) by the grid
## ratio of the target map (cell sizes in cells stay: object scale and token size are grid-relative already).
static func place(list: Array, at: Vector2, target_cell: float) -> void:
	var a := anchor(list)
	var k := maxf(1.0, target_cell) / maxf(1.0, _cell)
	for e: Dictionary in list:
		for key: String in ["item", "object"]:
			if not (e.get(key) is Dictionary):
				continue
			var it: Dictionary = e[key]
			if it.has("pos"):
				it["pos"] = Store.arr(at + (Store.v2(it.get("pos")) - a) * k)
			if it.get("attach_offset") is Array and not is_equal_approx(k, 1.0):
				it["attach_offset"] = Store.arr(Store.v2(it["attach_offset"]) * k)


## Fresh ids for pasted items + their links remapped among themselves (MapAttach.remap_links). Returns old -> new.
static func renew_ids(list: Array, new_squad: Callable = Callable()) -> Dictionary:
	var id_map := {}
	var items: Array = []
	for e: Dictionary in list:
		var it: Dictionary = e["item"]
		var nid := Store.new_id()
		id_map[str(it.get("id", ""))] = nid
		it["id"] = nid
		if e.get("object") is Dictionary:
			(e["object"] as Dictionary)["id"] = nid
		items.append(it)
	MapAttach.remap_links(items, id_map, new_squad)
	for e: Dictionary in list:
		if e.get("object") is Dictionary:
			var o: Dictionary = e["object"]
			var it2: Dictionary = e["item"]
			for k: String in ["attached_to", "squad"]:
				o[k] = it2.get(k, "")
	return id_map


## linking-fix (§3): a picture from the system clipboard as a PNG file of the cache, encoded on a worker thread (a big
## screenshot takes hundreds of ms); done(path: String) runs on the main thread afterwards ("" = it failed) — skipped
## when the owner of `done` is gone by then.
static func save_png_async(img: Image, done: Callable) -> void:
	var dir := App.cache_dir().path_join("pasted")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("pasted-%s-%s.png" % [Time.get_datetime_string_from_system().replace(":", "-"), Store.new_id().right(4)])
	MapTasks.spawn(Callable(MapClipboard, "_png_task").bind(img, path, done), "Clipboard picture")   # joined (MapTasks)


## Worker side (static, bound arguments — MapTasks rule).
static func _png_task(img: Image, path: String, done: Callable) -> void:
	var ok := img.save_png(path) == OK
	Callable(MapClipboard, "_png_saved").call_deferred(done, path if ok else "")


static func _png_saved(done: Callable, path: String) -> void:
	MapTasks.reap()
	if done.is_valid():
		done.call(path)


## A map image as a map object with the same place, look and size (centre = its drawn centre; scale through the asset's
## px per cell at the source grid) — how a copied map image is pasted as a picture.
static func image_to_object(img: Dictionary, center: Vector2, cell_px: float) -> Dictionary:
	var aid := str(img.get("asset_id", ""))
	var o := Model.map_object(aid)
	o["id"] = str(img.get("id", o["id"]))
	o["frame"] = "map"
	o["clip_frame"] = "map"
	o["pos"] = Store.arr(center)
	o["rotation"] = Store.f(img.get("rotation", 0.0))
	var st := Store.v2(img.get("stretch", [1, 1]), Vector2.ONE)
	o["scale"] = maxf(0.01, Store.f(img.get("scale", 1.0), 1.0) * (st.x + st.y) * 0.5 * MapAssets.ppc(aid) / maxf(1.0, cell_px))
	for k: String in ["opacity", "locked", "gm_only", "flip_h", "flip_v", "label", "gm_note", "name"]:
		if img.has(k):
			o[k] = img[k]
	o["size_v"] = LibDefaults.SIZE_V
	return o
