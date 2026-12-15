extends Node
## Reviewer (seven): thumbnails at every slider step in every AssetBrowser that is on screen.
## Windowed via tools/shot.sh. RV_VIEW = view id to open (library | editor | asset_editor | notes), RV_TAG = file tag.
var failures := 0

func _f(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func note(m: String) -> void:
	print("RV: " + m)

func _settle(max_sec: float) -> float:
	var t0 := Time.get_ticks_msec()
	await _f(4)
	while Time.get_ticks_msec() - t0 < max_sec * 1000.0:
		if int(Library.get("_thumb_running")) == 0 and (Library.get("_thumb_queue") as Array).is_empty():
			break
		await _f(2)
	if OS.get_environment("RV_LOWPROC") == "1":
		await get_tree().create_timer(1.5).timeout
	await _f(6)
	return (Time.get_ticks_msec() - t0) / 1000.0

func audit(b: AssetBrowser) -> Dictionary:
	var r := b.visible_range()
	var ids: Array = b.get("_ids")
	var res := {"rows": 0, "placeholder": 0, "null": 0, "image_rows": 0, "missing": []}
	var lr := Rect2(Vector2.ZERO, b.list.size)
	for idx in range(r.x, r.y + 1):
		var rect := b.list.get_item_rect(idx)
		rect.position.y -= b.list.get_v_scroll_bar().value
		if not lr.intersects(rect):
			continue
		res["rows"] += 1
		var it := Library.get_item(str(ids[idx]))
		var has_img := not str(Library.call("_image_path", it)).is_empty() or str(it["kind"]) in ["video", "composite", "light"]
		if has_img:
			res["image_rows"] += 1
		var ic := b.list.get_item_icon(idx)
		if ic == null:
			res["null"] += 1
			(res["missing"] as Array).append(str(it["name"]))
		elif ic == Library.kind_icon(it) and has_img and str(it["kind"]) in ["image", "map", "video"]:
			res["placeholder"] += 1
			(res["missing"] as Array).append("%s(%s)" % [str(it["name"]), str(it["kind"])])
	return res

func shot(name: String) -> void:
	if OS.get_environment("RV_LOWPROC") != "1":
		await RenderingServer.frame_post_draw
	get_tree().root.get_texture().get_image().save_png("/tmp/dmc-review-seven/%s.png" % name)

func run() -> void:
	var tag := OS.get_environment("RV_TAG")
	if OS.get_environment("RV_LOWPROC") == "1":
		OS.low_processor_usage_mode = true       # like the real app: redraw only on change
	else:
		App.set_continuous("rv_seven", true)      # frame_post_draw needs frames (low-processor mode)
	await Library.wait_idle()
	await _f(20)
	var browsers: Array = get_tree().root.find_children("*", "AssetBrowser", true, false)
	note("scale=%s window=%s items=%d browsers=%d" % [UI.scale, get_window().size, Library.item_count() if Library.has_method("item_count") else -1, browsers.size()])
	var bi := 0
	for b: AssetBrowser in browsers:
		if not b.is_visible_in_tree():
			continue
		bi += 1
		var slider: HSlider = b.get("_size_slider")
		note("browser %d list=%s slider=%s..%s value=%s slider_visible=%s mode=%s" % [bi, b.list.size, slider.min_value, slider.max_value, slider.value, slider.is_visible_in_tree(), b.view_mode])
		var v := slider.min_value
		var steps := []
		while v <= slider.max_value + 0.1:
			steps.append(v)
			v += 16.0
		if steps[-1] != slider.max_value:
			steps.append(slider.max_value)
		for s: float in steps:
			slider.value = s
			var secs: float = await _settle(25.0)
			var a := audit(b)
			note("%s b%d size %3d -> px %d bucket %d: rows %d, placeholder %d, null %d, settle %.1fs max_now=%s %s" % [tag, bi, int(s), b.effective_icon_px(), Library.thumb_bucket(b.effective_icon_px()), a["rows"], a["placeholder"], a["null"], secs, slider.max_value, str(a["missing"]).left(300)])
			if int(s) in [48, 64, 128, 256] or s == steps[-1]:
				await shot("thumbs_%s_b%d_%d" % [tag, bi, int(s)])
	note("failed keys: %s" % str((Library.get("_thumb_failed") as Dictionary).keys()))
