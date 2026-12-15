extends Node
## Visual QA driver: steps the library browser through thumbnail sizes (like dragging the size
## slider) and reports per size how many visible rows still show the placeholder tile.
## Env: LIB_SIZES="48,104,256" (logical px), LIB_KIND (rail kind, default all), LIB_OUT (dir for PNG + log),
## LIB_COLLECTION (collection id), LIB_MODE (grid|list).

func run() -> void:
	var out := OS.get_environment("LIB_OUT")
	if out.is_empty():
		out = "/tmp/dmc-shots-library"
	DirAccess.make_dir_recursive_absolute(out)
	var view := _find_script(get_tree().root, "res://library/library_view.gd") as Control
	await Library.wait_idle()
	await _frames(6)
	var browser: AssetBrowser = view.get("_browser")
	var win := OS.get_environment("LIB_WIN")          # "1040x680" logical px
	if not win.is_empty():
		get_window().size = Vector2i(UI.s(int(win.get_slice("x", 0))), UI.s(int(win.get_slice("x", 1))))
		await _frames(6)
	var kind := OS.get_environment("LIB_KIND")
	if not kind.is_empty():
		view.call("open", {"kind": kind})
	var col := OS.get_environment("LIB_COLLECTION")
	if not col.is_empty():
		view.set("_collection", col)
		view.call("_apply_filter")
		view.call("_refresh_rail")
	var mode := OS.get_environment("LIB_MODE")
	if not mode.is_empty() and browser.has_method("set_view_mode"):
		browser.call("set_view_mode", mode)
	var sizes := OS.get_environment("LIB_SIZES")
	if sizes.is_empty():
		sizes = "48,104,256"
	var log := PackedStringArray()
	var slider: HSlider = browser.get("_size_slider")
	for s in sizes.split(","):
		var target := float(s)
		# drag like a user: several intermediate slider values
		var from := slider.value
		for k in range(1, 7):
			slider.value = lerpf(from, target, k / 6.0)
			await _frames(2)
		slider.value = target
		await get_tree().create_timer(1.2).timeout
		var sb := browser.list.get_v_scroll_bar()
		var frac := float(OS.get_environment("LIB_SCROLL")) if not OS.get_environment("LIB_SCROLL").is_empty() else 0.0
		if frac > 0.0:
			for k in range(1, 9):
				sb.value = (sb.max_value - sb.page) * frac * k / 8.0
				await _frames(3)
		await get_tree().create_timer(1.0).timeout
		await _frames(4)
		var r := browser.visible_range()
		var placeholders := 0
		var names := PackedStringArray()
		var ids := browser.listed_ids()
		for i in range(r.x, r.y + 1):
			var it := Library.get_item(ids[i])
			if browser.list.get_item_icon(i) == Library.kind_icon(it) and str(it["kind"]) != "sound" and str(it["kind"]) != "handout":
				placeholders += 1
				names.append("%s[%s]" % [it["name"], it["kind"]])
		log.append("size %s: list=%s icon=%s range=%s placeholders=%d %s" % [s, browser.list.size, browser.list.fixed_icon_size, r, placeholders, ", ".join(names)])
		var img := get_viewport().get_texture().get_image()
		if img != null and not img.is_empty():
			img.save_png(out.path_join("size-%s%s%s.png" % [s, ("-" + kind) if not kind.is_empty() else "", ("-" + mode) if not mode.is_empty() else ""]))
	var f := FileAccess.open(out.path_join("sizes.log"), FileAccess.WRITE)
	f.store_string("\n".join(log) + "\n")
	f.close()
	App.set_continuous("library_shot_driver", true)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _find_script(node: Node, path: String) -> Node:
	var s: Variant = node.get_script()
	if s is Script and (s as Script).resource_path == path:
		return node
	for c in node.get_children():
		var r := _find_script(c, path)
		if r != null:
			return r
	return null
