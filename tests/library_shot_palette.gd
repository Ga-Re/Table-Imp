extends Node
## Visual QA driver: thumbnail sizes inside an embedded AssetBrowser palette (asset editor / map editor).
## Env: LIB_SIZES="56,96,160,256", LIB_OUT=dir.

func run() -> void:
	var out := OS.get_environment("LIB_OUT")
	if out.is_empty():
		out = "/tmp/dmc-shots-library"
	DirAccess.make_dir_recursive_absolute(out)
	await Library.wait_idle()
	for i in 10:
		await get_tree().process_frame
	var browser := _find_browser(get_tree().root, false)
	if browser != null:                     # palette inside a dock tab: bring that tab to front
		var n: Node = browser
		while n.get_parent() != null:
			if n.get_parent() is TabContainer:
				(n.get_parent() as TabContainer).current_tab = n.get_index()
			n = n.get_parent()
		await get_tree().create_timer(0.5).timeout
	browser = _find_browser(get_tree().root, true)
	if browser == null:
		print("SHOT DRIVER: no AssetBrowser")
		return
	var sizes := OS.get_environment("LIB_SIZES")
	if sizes.is_empty():
		sizes = "56,96,160,256"
	var log := PackedStringArray()
	for s in sizes.split(","):
		browser.get("_size_slider").value = float(s)
		await get_tree().create_timer(1.5).timeout
		var r := browser.visible_range()
		var ids := browser.listed_ids()
		var ph := 0
		for i in range(r.x, r.y + 1):
			if browser.list.get_item_icon(i) == Library.kind_icon(Library.get_item(ids[i])):
				ph += 1
		log.append("size %s: browser=%s list=%s icon=%s col=%d range=%s of %d placeholders=%d rect0=%s scroll=%s/%s" % [s, browser.size, browser.list.size,
			browser.list.fixed_icon_size, browser.list.fixed_column_width, r, ids.size(), ph,
			browser.list.get_item_rect(0) if ids.size() > 0 else Rect2(), browser.list.get_v_scroll_bar().value, browser.list.get_v_scroll_bar().max_value])
		var img := get_viewport().get_texture().get_image()
		if img != null and not img.is_empty():
			img.save_png(out.path_join("palette-%s.png" % s))
	var f := FileAccess.open(out.path_join("palette.log"), FileAccess.WRITE)
	f.store_string("\n".join(log) + "\n")
	f.close()
	App.set_continuous("library_shot_driver", true)


func _find_browser(node: Node, shown: bool) -> AssetBrowser:
	if node is AssetBrowser and (not shown or (node as Control).is_visible_in_tree()):
		return node
	for c in node.get_children():
		var r := _find_browser(c, shown)
		if r != null:
			return r
	return null
