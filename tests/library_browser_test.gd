extends Node
## AssetBrowser regression tests (wave 3):
##  * thumbnails stay visible at EVERY size incl. the maximum, also in short / narrow embeddings
##    (bug: "above a certain thumbnail size no images are shown" — icons larger than the list
##    viewport showed only a clipped sliver),
##  * a failed / placeholder answer never replaces a real thumbnail,
##  * list mode (name, kind, category, size).

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: ", msg)


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	var host := Control.new()
	host.size = Vector2(900, 700)
	get_tree().root.add_child(host)
	var b := AssetBrowser.new()
	b.filter = {"kind": "image", "collection": "starter"}
	host.add_child(b)
	b.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(8)
	check(b.listed_ids().size() >= 30, "starter images listed: %d" % b.listed_ids().size())

	# ---- every slider size in a roomy list: requested size is used as is and thumbnails arrive
	for s in [48.0, 64.0, 104.0, 128.0, 136.0, 200.0, 256.0]:
		b.icon_size = s
		await frames(3)
		check(b.effective_icon_px() == UI.s(s), "roomy list uses the requested size %d (got %d px)" % [int(s), b.effective_icon_px()])
		check(b.list.fixed_icon_size.x == b.effective_icon_px(), "list icon size follows at %d" % int(s))
		await _await_thumbs(b)
		var missing := _placeholders(b)
		check(missing.is_empty(), "size %d: all visible rows have a real thumbnail, missing: %s" % [int(s), ", ".join(missing)])

	# ---- short palette (asset editor): the icon is limited to the viewport, never a clipped sliver
	b.icon_size = 256.0
	host.size = Vector2(900, 190)
	await frames(6)
	var px := b.effective_icon_px()
	check(px < UI.s(256.0), "short list limits the icon (got %d px, list %s)" % [px, b.list.size])
	check(px >= UI.s(AssetBrowser.MIN_ICON), "limited icon keeps a usable size (%d px)" % px)
	check(float(px) < b.list.size.y, "icon fits into the list height (%d px in %d)" % [px, int(b.list.size.y)])
	if b.list.item_count > 0:
		check(b.list.get_item_rect(0).size.y <= b.list.size.y, "a whole item (icon + caption) fits: %s in %s" % [b.list.get_item_rect(0).size, b.list.size])
	check(is_equal_approx(b.icon_size, 256.0), "the wished icon_size is kept")
	check(b.max_fitting_icon_size() < 256.0, "max_fitting_icon_size reports the limit")
	await _await_thumbs(b)
	check(_placeholders(b).is_empty(), "short list at maximum size still shows thumbnails")

	# ---- narrow dock (map editor): limited by the width
	host.size = Vector2(230, 700)
	await frames(6)
	check(float(b.effective_icon_px()) < b.list.size.x, "icon fits into a narrow list (%d px in %d)" % [b.effective_icon_px(), int(b.list.size.x)])
	await _await_thumbs(b)
	check(_placeholders(b).is_empty(), "narrow list at maximum size still shows thumbnails")

	# ---- back to a roomy list: the wished size comes back
	host.size = Vector2(1400, 1000)
	await frames(6)
	check(b.effective_icon_px() == UI.s(256.0), "roomy again: full size restored (%d px)" % b.effective_icon_px())

	# ---- a placeholder answer never replaces a real thumbnail
	var ids := b.listed_ids()
	if ids.size() > 0:
		await _await_thumbs(b)
		var id := ids[0]
		var before := b.list.get_item_icon(0)
		var placeholder := Library.kind_icon(Library.get_item(id))
		check(before != placeholder, "row 0 has a thumbnail")
		b.call("_on_thumb", placeholder, id, b.get("_gen"))
		check(b.list.get_item_icon(0) == before, "placeholder does not replace the thumbnail")

	# ---- list mode
	var seen := [""]
	b.view_mode_changed.connect(func(mode: String) -> void: seen[0] = mode)
	b.view_mode = "list"
	await frames(6)
	check(seen[0] == "list", "view_mode_changed emitted")
	check(b.list.max_columns == 1 and b.list.icon_mode == ItemList.ICON_MODE_LEFT, "list mode: one column, icon left")
	check(b.list.fixed_icon_size.x == UI.s(AssetBrowser.LIST_ICON), "list mode: small thumbnails")
	check(not b.is_compact(), "list mode is not the compact grid")
	var grass := Library.get_item("starter-terrain-grass")
	if not grass.is_empty():
		var cells := AssetBrowser.list_cells(grass)
		check(cells.size() == 3 and cells[0] == Library.kind_label("image") and cells[1] == Library.category_label("terrain") and cells[2] == "512 × 512 px", "list cells: %s" % [cells])
		check(b.select_id("starter-terrain-grass"), "select_id works in list mode")
		await frames(2)
		check(b.selected_ids() == PackedStringArray(["starter-terrain-grass"]), "selection in list mode")
	check(AssetBrowser.list_cells(Library.get_item("starter-light-fackel"))[0] == Library.kind_label("light"), "list cells of a light")
	await _await_thumbs(b)
	check(_placeholders(b).is_empty(), "list mode shows thumbnails")
	b.view_mode = "grid"
	await frames(4)
	check(b.list.max_columns == 0 and b.list.icon_mode == ItemList.ICON_MODE_TOP, "back to the grid")
	check(b.effective_icon_px() == UI.s(256.0), "grid size restored after list mode")
	check(AssetBrowser.import_filters().size() == AssetBrowser.IMPORT_FILTERS.size() and AssetBrowser.import_filters()[0].contains(";"), "import_filters()")

	host.queue_free()
	await frames(2)
	print("library browser tests finished, failures: ", failures)


## Wait until the thumbnail workers are done (max ~4 s).
func _await_thumbs(b: AssetBrowser) -> void:
	for i in 240:
		await get_tree().process_frame
		if i > 6 and _placeholders(b).is_empty():
			return


## Names of visible image rows that still show the placeholder tile.
func _placeholders(b: AssetBrowser) -> PackedStringArray:
	var out := PackedStringArray()
	var r := b.visible_range()
	var ids := b.listed_ids()
	for i in range(r.x, r.y + 1):
		var it := Library.get_item(ids[i])
		if b.list.get_item_icon(i) == Library.kind_icon(it):
			out.append(str(it["name"]))
	return out
