extends "res://tests/review_seven_thumbs.gd"
## Reviewer (seven) thumbnails, part 2. Env:
##   RV_IMPORT = folder with big files to import first (not awaited: "while still generating")
##   RV_PRE    = "" | editor (open a map + Assets tab) | asset_editor (new asset) | picker (AssetPicker dialog)
##   RV_TAG    = file tag
var _dlg: Window

func _host_image() -> Image:
	if _dlg != null and is_instance_valid(_dlg):
		return _dlg.get_texture().get_image()
	return get_tree().root.get_texture().get_image()

func shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	_host_image().save_png("/tmp/dmc-review-seven/%s.png" % name)

func run() -> void:
	var tag := OS.get_environment("RV_TAG")
	App.set_continuous("rv_seven", true)
	await Library.wait_idle()
	await _f(10)
	var imp := OS.get_environment("RV_IMPORT")
	if not imp.is_empty():
		var paths := PackedStringArray()
		for f in DirAccess.get_files_at(imp):
			paths.append(imp.path_join(f))
		var t0 := Time.get_ticks_msec()
		Library.import_paths(paths, {})
		await Library.wait_idle()
		note("imported %d files in %d ms: %s" % [paths.size(), Time.get_ticks_msec() - t0, str(Library.last_import_result()).left(300)])
		for it: Dictionary in Library.all_items():
			if str(it["collection"]) == "local":
				note("  local item %-28s kind=%-6s cat=%-8s w=%s h=%s poster=%s" % [it["name"], it["kind"], it.get("category", ""), (it["meta"] as Dictionary).get("w"), (it["meta"] as Dictionary).get("h"), (it["meta"] as Dictionary).get("poster", "-")])
	# direct check: every local item at every bucket
	for it: Dictionary in Library.all_items():
		if str(it["collection"]) != "local" or not str(it["kind"]) in ["image", "map", "video"]:
			continue
		var res := []
		for px: int in [96, 200, 400, 512, 1024]:
			var box := [null, false]
			Library.request_thumbnail(str(it["id"]), func(t: Texture2D) -> void:
				box[0] = t
				box[1] = true, px)
			var t1 := Time.get_ticks_msec()
			while not box[1] and Time.get_ticks_msec() - t1 < 20000:
				await _f(1)
			var tex: Texture2D = box[0]
			res.append("%d:%s" % [px, "TIMEOUT" if not box[1] else ("null" if tex == null else ("PLACEHOLDER" if tex == Library.kind_icon(it) else "%dx%d/%dms" % [tex.get_width(), tex.get_height(), Time.get_ticks_msec() - t1]))])
		note("  direct %-26s %s" % [str(it["name"]).left(26), " ".join(res)])
	match OS.get_environment("RV_PRE"):
		"editor":
			var ed: MapEditorView = RvSeven.find_script(get_tree().root, "map_editor_view.gd")[0]
			ed.create_map("RV thumbs", 20, 20, 100.0)
			await _f(10)
			ed.show_dock_tab("assets")
			await _f(10)
		"asset_editor":
			App.navigate("asset_editor", {"new": true})
			await _f(20)
		"picker":
			AssetPicker.pick(self, {}, func(_it: Dictionary) -> void: pass)
			await _f(15)
			for w in get_tree().root.get_children():
				if w is ConfirmationDialog:
					_dlg = w
	var browsers: Array = get_tree().root.find_children("*", "AssetBrowser", true, false)
	note("scale=%s window=%s items=%d browsers=%d dlg=%s" % [UI.scale, get_window().size, Library.item_count(), browsers.size(), str(_dlg)])
	var bi := 0
	for b: AssetBrowser in browsers:
		if not b.is_visible_in_tree():
			continue
		bi += 1
		var slider: HSlider = b.get("_size_slider")
		note("browser %d (%s) list=%s slider=%s..%s value=%s slider_visible=%s mode=%s filter=%s" % [bi, str(b.get_path()).right(60), b.list.size, slider.min_value, slider.max_value, slider.value, slider.is_visible_in_tree(), b.view_mode, str(b.filter)])
		# pass 1: sweep fast while thumbnails are still generating (cold cache), pass 2: settled
		for pass_i in 2:
			var v := slider.min_value
			var steps := []
			while v < slider.max_value - 0.1:
				steps.append(v)
				v += 16.0
			steps.append(slider.max_value)
			for s: float in steps:
				slider.value = minf(s, slider.max_value)
				var secs := 0.0
				if pass_i == 0:
					await _f(6)
				else:
					secs = await _settle(30.0)
				var a := audit(b)
				var flag := "" if int(a["placeholder"]) + int(a["null"]) == 0 else "   <-- MISSING"
				if pass_i == 1 or flag != "":
					note("%s b%d pass%d size %3d -> px %d bucket %d: rows %d, placeholder %d, null %d, settle %.1fs max=%s %s%s" % [tag, bi, pass_i, int(slider.value), b.effective_icon_px(), Library.thumb_bucket(b.effective_icon_px()), a["rows"], a["placeholder"], a["null"], secs, slider.max_value, str(a["missing"]).left(200), flag if pass_i == 1 else " (still generating)"])
				if pass_i == 1 and (s == steps[0] or s == steps[-1] or int(s) == 128):
					await shot("thumbs2_%s_b%d_%d" % [tag, bi, int(s)])
		# scroll to the end at max size
		slider.value = slider.max_value
		b.list.get_v_scroll_bar().value = b.list.get_v_scroll_bar().max_value
		await _settle(30.0)
		var a2 := audit(b)
		note("%s b%d max size scrolled to end: rows %d placeholder %d null %d %s" % [tag, bi, a2["rows"], a2["placeholder"], a2["null"], str(a2["missing"]).left(200)])
	note("failed keys: %s" % str((Library.get("_thumb_failed") as Dictionary).keys()))
