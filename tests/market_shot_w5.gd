extends Node
## Visual QA driver for wave 5 (several files per package) at the minimum window size:
##
##   DMC_WORKSPACE=/tmp/dmc-ws-w5 DMC_SHOT_OUT=/tmp/dmc-shots-w5-market/en \
##     tools/shot.sh market /tmp/dmc-shots-w5-market/en/last.png 10 '{}' res://tests/market_shot_w5.gd
##
## Offline: uses the example package index (market/examples) + a user bookmark with named files.
## The view is shrunk to the minimum window (1100 x 680 logical px minus the 217 px sidebar).

var OUT := "/tmp/dmc-shots-w5-market"
var view: Control


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	view = get_tree().root.find_child("Market", true, false)
	if view == null:
		print("DRV ERROR: market view not found")
		return
	var idx := ProjectSettings.globalize_path("res://market/examples/dmc_index.example.json")
	var mine := MarketSources.normalize({"id": "mine", "name": "My map shop", "type": "manual", "url": "https://maps.example/",
		"description": "Hand-maintained list", "content_types": ["map"],
		"downloads": MarketSourceDialog.parse_download_lines("Harbour – day | https://maps.example/harbour-day.jpg | 30x20 cells, grid\nHarbour – night | https://maps.example/harbour-night.jpg | Lanterns lit\nhttps://maps.example/harbour-gridless.webp\nRead me | https://maps.example/harbour.pdf")})
	var list: Array = [MarketSources.normalize({"id": "fixture", "name": "Example index", "type": "dmc_index", "url": idx}), mine]
	for d: Dictionary in MarketSources.defaults():
		if str(d["id"]) in ["game-icons", "itch-battlemaps"]:
			list.append(d)
	MarketSources.save_all(list)
	MarketListing.offline = true
	view.call("_reload_sources")
	await wait(1.0)
	# serve the example index as if it were online (its file links become https URLs)
	var parsed: Dictionary = MarketAdapters.parse(list[0], FileAccess.get_file_as_string(idx), {"url": "https://example.org/dmc/index.json"})
	var st: Dictionary = view.call("_st", "fixture")
	st["packages"] = parsed["packages"]
	view.call("_refresh_grid")
	view.set_anchors_preset(Control.PRESET_TOP_LEFT)
	view.size = UI.sv(1100 - 217, 680)
	await wait(1.5)
	await shot("01_grid_min")
	var forest := _pkg("fixture", "fixture:forest-roads")
	view.call("_select_package", forest)
	await wait(0.8)
	await shot("02_detail_top")
	_scroll_detail(UI.s(560))
	await wait(0.4)
	await shot("03_detail_files")
	# partly installed package: "Get the remaining files"
	var d0: Dictionary = forest["download_urls"][1]
	Downloads.mark_file_installed(forest, {"filename": d0["filename"], "url": d0["url"]})
	await wait(0.6)
	_scroll_detail(UI.s(560))
	await wait(0.4)
	await shot("04_detail_partly_installed")
	# user source with named files
	view.call("_select_package", _pkg("mine", "mine:bookmark"))
	await wait(0.8)
	_scroll_detail(UI.s(380))
	await wait(0.4)
	await shot("05_detail_user_source")
	# one polite live check: itch.io store page uploads (names + sizes, browser-only)
	if OS.get_environment("DMC_SHOT_LIVE") == "1":
		MarketListing.offline = false
		var itch: Array = (view.call("_st", "itch-battlemaps") as Dictionary)["packages"]
		if not itch.is_empty():
			view.call("_select_package", itch[0])
			await wait(5.0)
			_scroll_detail(UI.s(420))
			await wait(0.4)
			await shot("05b_detail_itch_uploads")
		MarketListing.offline = true
	# downloads tab: one grouped package with mixed states
	Downloads.autostart = false
	var ids: PackedStringArray = Downloads.enqueue_package(forest, [], true)
	var states := ["done", "downloading", "failed", "paused", "queued"]
	for i in ids.size():
		var j: Dictionary = Downloads.get_job(ids[i])
		j["state"] = states[i % states.size()]
		j["total"] = int(forest["download_urls"][i]["size"])
		j["bytes"] = int(j["total"]) if j["state"] == "done" else int(j["total"]) / 3
		if j["state"] == "failed":
			j["error"] = "HTTP 404"
		if j["state"] == "downloading":
			j["speed"] = 2400000.0
	Downloads.enqueue("https://example.org/dmc/files/tavern-full.ogg", {"title": "Single file download", "size": 5120000})
	Downloads.jobs_changed.emit()
	App.navigate("market", {"tab": "downloads"})
	await wait(0.8)
	await shot("06_downloads_group")
	App.navigate("market", {"tab": "sources"})
	await wait(0.3)
	# source form of the user source (native dialog -> mounted into the view)
	var holder := PanelContainer.new()
	holder.theme_type_variation = "Card"
	view.add_child(holder)
	holder.position = UI.sv(20, 20)
	holder.size = UI.sv(700, 640)
	var form := MarketSourceDialog.new()
	form.set("_src", mine)
	form.set("_on_save", func(_s: Dictionary, _k: String) -> void: pass)
	form.call("_build")
	holder.add_child(UI.scroll(MarketSourceDialog.padded(form)))
	await wait(0.6)
	await shot("07_form_manual")
	holder.queue_free()
	Downloads.remove_group("fixture:forest-roads")
	Downloads.clear_finished()
	Downloads.autostart = true
	print("DRV done w5")


func _pkg(sid: String, id: String) -> Dictionary:
	for p: Dictionary in (view.call("_st", sid) as Dictionary)["packages"]:
		if str(p["id"]) == id:
			return p
	return {}


func _scroll_detail(px: int) -> void:
	var body: Control = view.get("_detail_body")
	var n: Node = body
	while n != null and not (n is ScrollContainer):
		n = n.get_parent()
	if n is ScrollContainer:
		(n as ScrollContainer).scroll_vertical = px


func wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func shot(step: String) -> void:
	for i in 4:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	var path := "%s/w5_%s.png" % [OUT, step]
	img.save_png(path)
	print("DRV shot ", path)
