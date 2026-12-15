extends Node
## Stress / QA driver for the thumbnail pipeline with a LARGE, real-world-like library (2,000+ items,
## 4k-8k maps, PNG / JPG / WebP, non-square images). Not part of the module tests (needs a prepared
## source folder); used to investigate "above a certain preview size no thumbnails are shown".
##
## Runs headless through tools/test.gd (builds its own library view, UI.scale forced to 2 like a
## Retina screen) or windowed as a tools/shot.sh driver (uses the real library view).
##   LIB_BIG_SRC    folder with source images; imported once when the workspace has < 2000 items.
##                  Files below "<src>/_towebp" are converted to WebP first (ffmpeg often lacks an encoder).
##   LIB_BIG_STEPS  comma list of scenarios (default: all) — default,fast,slow,scroll,kinds,resize,maps
##   LIB_OUT        folder for the log (big.log) and screenshots (windowed only)
##   LIB_COLD=1     delete the thumbnail disk cache first
## Reuse one workspace for seeding and the runs: DMC_WORKSPACE=<dir>.

var failures := 0
var _log := PackedStringArray()
var _out := ""
var _view: Control
var _browser: AssetBrowser
var _slider: HSlider


func run() -> void:
	_out = OS.get_environment("LIB_OUT")
	if _out.is_empty():
		_out = "/tmp/dmc-shots-i18n-library/big"
	DirAccess.make_dir_recursive_absolute(_out)
	App.set_continuous("library_shot_big", true)       # frame_post_draw needs frames (low-processor mode)
	await Library.wait_idle()
	await _seed()
	if OS.get_environment("LIB_COLD") == "1":
		_rm_rf(App.cache_dir("thumbs"))
	_view = _find_script(get_tree().root, "res://library/library_view.gd") as Control
	if _view == null:                       # headless: build the view ourselves, Retina-like
		UI.scale = 2.0
		get_tree().root.theme = AppTheme.build()
		get_tree().root.size = Vector2i(2880, 1800)
		_view = (load("res://library/library_view.gd") as GDScript).new()
		_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		get_tree().root.add_child(_view)
	await _frames(8)
	_browser = _view.get("_browser")
	_slider = _browser.get("_size_slider")
	_say("items=%d  scale=%s  window=%s  list=%s  headless=%s" % [Library.item_count(), UI.scale, get_window().size, _browser.list.size, App.is_headless()])
	var steps := OS.get_environment("LIB_BIG_STEPS")
	if steps.is_empty():
		steps = "default,fast,slow,scroll,kinds,resize,maps"
	for s in steps.split(","):
		match s:
			"default": await _audit("default size %d" % int(_slider.value))
			"fast": await _fast()
			"slow": await _slow()
			"scroll": await _scroll()
			"kinds": await _kinds()
			"resize": await _resize()
			"maps": await _maps()
	_say("failed keys at the end: %d   failures: %d" % [(Library.get("_thumb_failed") as Dictionary).size(), failures])
	var f := FileAccess.open(_out.path_join("big%s.log" % ("-headless" if App.is_headless() else "")), FileAccess.WRITE)
	f.store_string("\n".join(_log) + "\n")
	f.close()

# ---------------------------------------------------------------- scenarios

# Drag the slider through every step without waiting (one frame per step), up, down and up again.
func _fast() -> void:
	for v in range(48, 257, 8):
		_slider.value = v
		await _frames(1)
	await _audit("fast drag 48 -> 256")
	for v in range(256, 47, -8):
		_slider.value = v
		await _frames(1)
	for v in range(48, 257, 8):
		_slider.value = v
		await _frames(1)
	await _audit("fast drag 256 -> 48 -> 256")


# Every slider step, each one settled and audited.
func _slow() -> void:
	for v in range(48, 257, 8):
		_slider.value = v
		await _audit("step %d" % v, false)


func _scroll() -> void:
	_slider.value = 256
	await _frames(2)
	var sb := _browser.list.get_v_scroll_bar()
	for k in range(1, 41):
		sb.value = (sb.max_value - sb.page) * k / 40.0
		await _frames(1)
	await _audit("256, scrolled to the end quickly")
	for k in range(39, -1, -1):
		sb.value = (sb.max_value - sb.page) * k / 40.0
		await _frames(1)
	await _audit("256, scrolled back to the top quickly")
	sb.value = (sb.max_value - sb.page) * 0.5
	await _audit("256, jumped to the middle")


func _kinds() -> void:
	_slider.value = 256
	for kind in ["map", "image", "token", "surface", "all"]:
		_view.call("open", {"kind": kind})
		await _frames(1)                    # switch on while the previous kind is still loading
	await _audit("256, kinds switched quickly, ending at all")
	for kind in ["image", "token", "map"]:
		_view.call("open", {"kind": kind})
		await _audit("256, kind %s" % kind)
	for col: Dictionary in Library.collections():
		_view.call("open", {"kind": "all"})
		_view.set("_collection", str(col["id"]))
		_view.call("_apply_filter")
		await _audit("256, collection %s" % str(col["id"]))
	_view.set("_collection", "")
	_view.call("open", {"kind": "all"})
	await _frames(2)


func _resize() -> void:
	_slider.value = 256
	for win: Vector2i in [Vector2i(1040, 680), Vector2i(1720, 1080), Vector2i(1280, 800)]:
		get_window().size = Vector2i(UI.s(win.x), UI.s(win.y)) if not App.is_headless() else Vector2i(win.x * 2, win.y * 2)
		await _frames(4)
		_slider.value = _slider.max_value
		await _audit("window %d x %d, slider %d" % [win.x, win.y, int(_slider.value)])


# The big images only, cold at the largest size, then every bucket.
func _maps() -> void:
	_view.call("open", {"kind": "map", "text": "big map"})
	for v in [256, 128, 64, 200]:
		_slider.value = v
		await _audit("big maps at %d" % v)
	_view.call("open", {"kind": "all", "text": ""})
	await _frames(2)

# ---------------------------------------------------------------- audit

# Waits until the thumbnail queue is drained, then counts visible rows that still show the
# placeholder tile although the item has a picture.
func _audit(label: String, shot: bool = true) -> void:
	await get_tree().create_timer(0.4).timeout       # debounced list refresh / deferred fitting
	await _frames(3)
	var t0 := Time.get_ticks_msec()
	var settled := await _settle(12.0)
	var ms := Time.get_ticks_msec() - t0
	var missing := _missing()
	var healed := -1
	if not missing.is_empty():
		# would a redraw (mouse move, scroll) bring them back?
		_browser.call("_queue_visible")
		await _frames(3)
		await _settle(20.0)
		healed = missing.size() - _missing().size()
		missing = _missing()
	var r := _browser.visible_range()
	var failed: Dictionary = Library.get("_thumb_failed")
	var line := "%-44s icon=%d px  bucket=%d  rows=%d..%d (%d)  settle=%d ms%s  missing=%d%s  failed=%d  mem=%d MB" % [
		label, _browser.list.fixed_icon_size.x, Library.thumb_bucket(_browser.list.fixed_icon_size.x), r.x, r.y, r.y - r.x + 1, ms,
		"" if settled else " (TIMEOUT queue=%d running=%d waiting=%d)" % [(Library.get("_thumb_queue") as Array).size(), int(Library.get("_thumb_running")), (Library.get("_thumb_wait") as Dictionary).size()], missing.size(), ("  healed_by_redraw=%d" % healed) if healed >= 0 else "",
		failed.size(), int(Library.get("_thumb_bytes")) / 1048576]
	if not missing.is_empty():
		line += "\n      still placeholder: " + ", ".join(missing.slice(0, 12))
	if OS.get_environment("LIB_BIG_VERBOSE") == "1":
		var ids := _browser.listed_ids()
		line += "\n      listed=%d" % ids.size()
		for i in range(maxi(r.x, 0), mini(r.x + 6, ids.size())):
			var tex := _browser.list.get_item_icon(i)
			line += "\n      #%d %s  icon=%s" % [i, Library.get_item(ids[i])["name"], str(tex.get_size()) if tex != null else "null"]
	if healed > 0 or not settled:
		failures += 1
	_say(line)
	if shot and not App.is_headless():
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		if img != null and not img.is_empty():
			img.save_png(_out.path_join(label.replace(" ", "_").replace(",", "").replace(">", "to") + ".png"))


func _missing() -> PackedStringArray:
	var out := PackedStringArray()
	var ids := _browser.listed_ids()
	var r := _browser.visible_range()
	var failed: Dictionary = Library.get("_thumb_failed")
	for i in range(maxi(r.x, 0), mini(r.y + 1, ids.size())):
		var it := Library.get_item(ids[i])
		var kind := str(it["kind"])
		if kind == "sound" or kind == "handout" or kind == "light" or kind == "creature":
			continue
		if kind != "image" and str((it["meta"] as Dictionary).get("thumb_asset", "")).is_empty():
			continue
		if _browser.list.get_item_icon(i) == Library.kind_icon(it):
			var key := str(Library.call("_thumb_key", it, Library.thumb_bucket(_browser.list.fixed_icon_size.x)))
			out.append("%s%s" % [it["name"], " [FAILED]" if failed.has(key) else ""])
	return out


func _settle(max_s: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(max_s * 1000.0):
		var idle := (Library.get("_thumb_queue") as Array).is_empty() and int(Library.get("_thumb_running")) == 0
		if idle:
			await _frames(3)
			if (Library.get("_thumb_queue") as Array).is_empty() and int(Library.get("_thumb_running")) == 0:
				return true
		await _frames(1)
	return false

# ---------------------------------------------------------------- seeding

func _seed() -> void:
	var src := OS.get_environment("LIB_BIG_SRC")
	if src.is_empty() or Library.item_count() >= 2000:
		return
	var t0 := Time.get_ticks_msec()
	var conv := src.path_join("_towebp")
	for p in Store.walk(conv):
		var img := Image.load_from_file(p)
		if img != null and not img.is_empty():
			var dest := src.path_join(p.substr(conv.length() + 1)).get_basename() + ".webp"
			Store.ensure_dir(dest.get_base_dir())
			img.save_webp(dest, true, 0.8)
		DirAccess.remove_absolute(p)
	var paths := PackedStringArray()
	for d in DirAccess.get_directories_at(src):
		if d != "_towebp":
			paths.append(src.path_join(d))
	Library.import_paths(paths, {"silent": true})
	await Library.wait_idle()
	var res := Library.last_import_result()
	_say("seeded: %d imported, %d errors, %d ms  %s" % [int(res.get("imported", 0)), (res.get("errors", []) as Array).size(), Time.get_ticks_msec() - t0, str(res.get("errors", []))])
	# a third of the big map images become real maps (thumbnail through meta.thumb_asset)
	var n := 0
	for it: Dictionary in Library.query({"kind": "image", "text": "big map"}):
		n += 1
		if n % 3 == 0:
			var meta: Dictionary = it["meta"]
			var doc := Model.map(str(it["name"]) + " (map)", Store.i(meta.get("w", 0)), Store.i(meta.get("h", 0)))
			var mi := Model.map_image(str(it["id"]))
			mi["size"] = [Store.i(meta.get("w", 0)), Store.i(meta.get("h", 0))]
			doc["images"].append(mi)
			Library.create_item("map", str(doc["name"]), {"doc": doc})
	Library.flush()

# ---------------------------------------------------------------- helpers

func _say(text: String) -> void:
	print("BIG: " + text)
	_log.append(text)
	var f := FileAccess.open(_out.path_join("big%s.log" % ("-headless" if App.is_headless() else "")), FileAccess.WRITE)
	f.store_string("\n".join(_log) + "\n")
	f.close()


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _rm_rf(dir: String) -> void:
	for p in Store.walk(dir):
		DirAccess.remove_absolute(p)


func _find_script(node: Node, path: String) -> Node:
	var s: Variant = node.get_script()
	if s is Script and (s as Script).resource_path == path:
		return node
	for c in node.get_children():
		var r := _find_script(c, path)
		if r != null:
			return r
	return null
