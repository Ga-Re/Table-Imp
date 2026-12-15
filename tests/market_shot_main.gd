extends Node
## Visual QA driver for the marketplace view (windowed, see ARCHITECTURE §6b):
##
##   DMC_WORKSPACE=/tmp/dmc-ws-market-shot DMC_SHOT_MODE=browse \
##     tools/shot.sh market /tmp/dmc-shots-market/last.png 10 '{}' res://tests/market_shot_main.gd
##
## Modes (DMC_SHOT_MODE): browse · states · downloads · dialog · narrow · i18n · i18n2 (compact tours
## for checking both languages: write {"language":"de"} into <DMC_WORKSPACE>/settings.json for German).
## Every mode saves several PNGs to /tmp/dmc-shots-market/<mode>_<step>.png and prints
## "DRV ..." lines; runtime errors show up as SCRIPT ERROR in the shot.sh output.
## Uses the live default sources (cached in the workspace, so repeated runs stay polite).

var OUT := "/tmp/dmc-shots-market"        # override with DMC_SHOT_OUT

var view: Control
var mode := ""


func run() -> void:
	mode = OS.get_environment("DMC_SHOT_MODE")
	if mode.is_empty():
		mode = "browse"
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	view = get_tree().root.find_child("Market", true, false)
	if view == null:
		print("DRV ERROR: market view not found")
		return
	match mode:
		"browse":
			await _browse()
		"states":
			await _states()
		"downloads":
			await _downloads()
		"dialog":
			await _dialog()
		"narrow":
			await _narrow()
		"i18n":
			await _i18n_browse()
		"i18n2":
			await _i18n_rest()
	print("DRV done ", mode)


func wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func shot(step: String) -> void:
	for i in 4:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	var path := "%s/%s_%s.png" % [OUT, mode, step]
	img.save_png(path)
	print("DRV shot ", path)


## Wait until no source in scope is loading any more (max `sec`).
func settle(sec: float = 12.0) -> void:
	var until := Time.get_ticks_msec() + int(sec * 1000.0)
	await wait(0.4)
	while Time.get_ticks_msec() < until:
		var busy := false
		for sid: String in view.call("_scope"):
			var st: Dictionary = view.call("_st", sid)
			busy = busy or bool(st["loading"]) or not bool(st["loaded"])
		if not busy:
			break
		await wait(0.25)
	await wait(1.2)          # thumbnails


func first_pkg(sid: String, idx: int = 0) -> Dictionary:
	var list: Array = (view.call("_st", sid) as Dictionary)["packages"]
	return list[mini(idx, list.size() - 1)] if not list.is_empty() else {}


func _browse() -> void:
	await settle(14.0)
	await shot("01_all")
	view.call("_select_source", "tabletop-audio")
	await settle()
	await shot("02_tabletop")
	view.call("_select_package", first_pkg("tabletop-audio", 2))
	await wait(1.0)
	await shot("03_detail_audio")
	(view.get("_play_btn") as Button).pressed.emit()
	await wait(2.5)
	print("DRV audio state=", (view.get("_audio") as Node).get("state"), " err=", (view.get("_audio") as Node).get("error"))
	await shot("04_audio_playing")
	(view.get("_audio") as Node).call("stop")
	view.call("_select_source", "itch-battlemaps")
	await settle()
	view.call("_select_package", first_pkg("itch-battlemaps", 1))
	await wait(3.5)
	await shot("05_detail_itch")
	view.call("_step_preview", 1)
	await wait(1.5)
	view.call("_select_source", "wikimedia-commons")
	await settle()
	view.call("_select_package", first_pkg("wikimedia-commons", 0))
	await wait(1.5)
	await shot("06_detail_wikimedia")
	view.call("_select_package", {})
	view.call("_select_source", "game-icons")
	await settle(6.0)
	view.call("_select_package", first_pkg("game-icons", 0))
	await wait(0.8)
	await shot("07_detail_multi")
	view.call("_select_source", "forgotten-adventures")
	await settle(4.0)
	view.call("_select_package", first_pkg(str(view.get("_sel_source")), 0))
	await wait(0.6)
	await shot("08_bookmark")
	view.call("_select_package", {})
	view.call("_select_source", "")
	await wait(0.5)
	view.call("_load_more")
	await wait(1.5)
	(view.get("_grid_scroll") as ScrollContainer).scroll_vertical = 1000000
	await wait(2.0)
	await shot("09_more")


func _states() -> void:
	await settle(14.0)
	# search with a hit, then without
	(view.get("_search") as LineEdit).text = "tavern"
	view.call("_apply_search")
	await settle(8.0)
	await shot("01_search")
	(view.get("_search") as LineEdit).text = "xyzzy-nichts"
	view.call("_apply_search")
	await settle(8.0)
	await shot("02_search_empty")
	(view.get("_search") as LineEdit).text = ""
	view.call("_apply_search")
	# type + license filter
	(view.get("_type_filter") as Dictionary)["music"] = true
	view.set("_license_filter", "cc-all")
	view.call("_filters_changed")
	await wait(1.5)
	await shot("03_filtered")
	(view.get("_type_filter") as Dictionary).clear()
	view.set("_license_filter", "")
	view.call("_filters_changed")
	# API key missing
	view.call("_select_source", "freesound")
	await settle(4.0)
	await shot("04_key_missing")
	# watched folder banner (two finished browser downloads)
	view.call("_select_source", "itch-battlemaps")
	await settle(6.0)
	var pkg := first_pkg("itch-battlemaps", 0)
	var tmp := OS.get_environment("DMC_WORKSPACE").path_join("Gruft-der-Aschenkoenigin-Battlemaps.zip")
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f != null:
		f.store_buffer(PackedByteArray([80, 75, 5, 6]))
		f.close()
	var found: Array[Dictionary] = view.get("_found")
	found.append({"path": tmp, "pkg": pkg})
	found.append({"path": tmp, "pkg": {}})
	view.call("_update_found")
	await wait(0.8)
	await shot("05_found_banner")
	view.call("_select_package", pkg)
	await wait(2.0)
	await shot("06_found_banner_detail")
	found.clear()
	view.call("_update_found")
	view.call("_select_package", {})
	# offline: unreachable source
	MarketListing.clear_cache()
	MarketListing.offline = true
	view.call("_load", "itch-battlemaps", true)
	await wait(1.5)
	await shot("07_offline_source")
	view.call("_select_source", "")
	view.call("_refresh_scope", true)
	await wait(2.0)
	await shot("08_offline_all")
	MarketListing.offline = false
	# no active source
	var sources: Array = view.get("_sources")
	for s: Dictionary in sources:
		s["enabled"] = false
	view.call("_build_source_rows")
	view.call("_refresh_grid")
	await wait(0.6)
	await shot("09_no_source")


func _downloads() -> void:
	App.navigate("market", {"tab": "downloads"})
	await wait(0.6)
	await shot("01_empty")
	App.navigate("market", {"tab": "sources", "source_id": "tabletop-audio"})
	await settle(10.0)
	var pkg := first_pkg("tabletop-audio", 3)
	view.call("_select_package", pkg)
	await wait(0.6)
	view.call("_download_selected")
	await wait(0.12)
	Downloads.pause_all()           # fast lines finish 14 MB in a second: pause right away
	# a tiny one that fails (404) for the error row
	Downloads.enqueue("https://tabletopaudio.com/download.php?downloadLink=gibt-es-nicht.mp3", {"title": "Kaputter Link", "filename": "gibt-es-nicht.mp3"})
	await wait(0.5)
	await shot("02_started_toast")
	App.navigate("market", {"tab": "downloads"})
	await wait(0.9)
	await shot("03_paused")
	for j: Dictionary in Downloads.jobs():
		print("DRV job paused: ", j["state"], " ", j["bytes"], "/", j["total"], " ", j.get("error", ""))
	(view.get("_downloads").get("_resume_all") as Button).pressed.emit()
	await wait(0.35)
	await shot("04_running")
	var until := Time.get_ticks_msec() + 25000
	while Time.get_ticks_msec() < until and Downloads.active_count() > 0:
		await wait(0.3)
	for j: Dictionary in Downloads.jobs():
		print("DRV job final: ", j["state"], " ", j["bytes"], "/", j["total"], " ", j.get("error", ""), " dest=", j.get("dest", ""))
	# video map: a bookmark source with one direct video file (CC0 sample clip)
	var sources: Array = view.get("_sources")
	if MarketSources.find(sources, "video-test").is_empty():
		sources.append(MarketSources.normalize({
			"id": "video-test", "name": "Nebelmoor – animierte Karten", "type": "manual", "url": "https://developer.mozilla.org/",
			"description": "Animierte Kampfkarten als Video (Beispielquelle für den Test).", "content_types": ["map"],
			"author": "Mozilla (CC0)", "license": {"name": "CC0 1.0", "spdx": "CC0-1.0"},
			"downloads": [{"url": "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.webm", "filename": "Nebelmoor-Sumpflichter.webm"}],
		}))
		view.call("_build_source_rows")
	App.navigate("market", {"tab": "sources", "source_id": "video-test"})
	await settle(4.0)
	var vpkg := first_pkg("video-test", 0)
	print("DRV video pkg types=", vpkg.get("content_types"), " has_video=", MarketPkg.has_video(vpkg))
	view.call("_select_package", vpkg)
	await wait(0.6)
	await shot("05_video_detail")
	view.call("_download_selected")
	until = Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < until and Downloads.active_count() > 0:
		await wait(0.3)
	await Library.wait_idle()
	await wait(1.0)
	App.navigate("market", {"tab": "downloads"})
	await wait(0.8)
	await shot("06_done")
	for it: Dictionary in Library.all_items():
		if str((it.get("source", {}) as Dictionary).get("source_id", "")) != "starter":
			print("DRV   item ", it.get("kind", ""), " / ", it.get("category", ""), " / ", it.get("name", ""), " file=", it.get("file", ""), " pkg=", (it.get("source", {}) as Dictionary).get("package_id", ""))
	App.navigate("market", {"tab": "sources"})
	await wait(0.8)
	await shot("07_installed")


func _dialog() -> void:
	# Native dialogs are separate OS windows: mount the form into the view instead.
	var holder := PanelContainer.new()
	holder.theme_type_variation = "Card"
	view.add_child(holder)
	holder.position = UI.sv(20, 20)
	holder.size = UI.sv(700, 680)
	var types := ["rss", "json_map", "github_releases", "html_opengraph", "manual", "dmc_index"]
	var sources: Array = view.get("_sources")
	for t: String in types:
		UI.clear(holder)
		var src: Dictionary = MarketSources.blank(t)
		for s: Dictionary in sources:
			if str(s["type"]) == t and t != "manual":
				src = s
				break
		var form := MarketSourceDialog.new()
		form.set("_src", MarketSources.normalize(src))
		form.set("_on_save", func(_s: Dictionary, _k: String) -> void: pass)
		form.call("_build")
		var sc := UI.scroll(MarketSourceDialog.padded(form))
		holder.add_child(sc)
		await wait(0.4)
		if t == "rss":
			form.call("_test")
			await wait(4.0)
		if t == "manual":
			form.call("_test")
			await wait(0.3)
		await shot("form_" + t)
		print("DRV form ", t, " validate=", MarketSourceDialog.validate(form.call("collect")))


func _narrow() -> void:
	# Emulate the minimum window (1100 x 680 logical px, minus the 216 px sidebar) by shrinking
	# the view itself; resizing the real window stalls the capture on macOS.
	view.set_anchors_preset(Control.PRESET_TOP_LEFT)
	view.size = UI.sv(1100 - 217, 680)
	await settle(14.0)
	await shot("01_all")
	view.call("_select_source", "tabletop-audio")
	await settle()
	view.call("_select_package", first_pkg("tabletop-audio", 1))
	await wait(1.0)
	await shot("02_detail")
	App.navigate("market", {"tab": "downloads"})
	await wait(0.6)
	await shot("03_downloads")


## Compact language tour, part 1: grid, detail panes, key notice, empty search, found banner.
func _i18n_browse() -> void:
	await settle(10.0)
	await shot("01_all")
	view.call("_select_source", "tabletop-audio")
	await settle(8.0)
	view.call("_select_package", first_pkg("tabletop-audio", 2))
	await wait(1.0)
	await shot("02_detail_audio")
	view.call("_select_source", "game-icons")
	await settle(5.0)
	view.call("_select_package", first_pkg("game-icons", 0))
	await wait(0.8)
	await shot("03_detail_multi")
	view.call("_select_source", "forgotten-adventures")
	await settle(3.0)
	view.call("_select_package", first_pkg(str(view.get("_sel_source")), 0))
	await wait(0.6)
	await shot("04_bookmark")
	view.call("_select_package", {})
	view.call("_select_source", "freesound")
	await settle(3.0)
	await shot("05_key_missing")
	view.call("_select_source", "itch-battlemaps")
	await settle(6.0)
	var pkg := first_pkg("itch-battlemaps", 0)
	var tmp := OS.get_environment("DMC_WORKSPACE").path_join("Crypt-Battlemaps.zip")
	Store.write_text(tmp, "PK")
	var found: Array[Dictionary] = view.get("_found")
	found.append({"path": tmp, "pkg": pkg})
	found.append({"path": tmp, "pkg": {}})
	view.call("_update_found")
	view.call("_select_package", pkg)
	await wait(2.0)
	await shot("06_found_banner_detail")
	found.clear()
	view.call("_update_found")
	view.call("_select_package", {})
	(view.get("_search") as LineEdit).text = "xyzzy-nothing"
	view.call("_apply_search")
	await settle(5.0)
	await shot("07_search_empty")


## Compact language tour, part 2: downloads tab, offline state, source form, narrow window.
func _i18n_rest() -> void:
	App.navigate("market", {"tab": "downloads"})
	await wait(0.6)
	await shot("11_downloads_empty")
	App.navigate("market", {"tab": "sources", "source_id": "tabletop-audio"})
	await settle(10.0)
	view.call("_select_package", first_pkg("tabletop-audio", 3))
	await wait(0.5)
	view.call("_download_selected")
	await wait(0.12)
	Downloads.pause_all()
	Downloads.enqueue("https://tabletopaudio.com/download.php?downloadLink=does-not-exist.mp3", {"title": "Broken link", "filename": "does-not-exist.mp3"})
	await wait(0.6)
	await shot("12_started_toast")
	App.navigate("market", {"tab": "downloads"})
	await wait(2.5)
	await shot("13_downloads")
	App.navigate("market", {"tab": "sources"})
	view.call("_select_package", {})
	MarketListing.clear_cache()
	MarketListing.offline = true
	view.call("_select_source", "")
	view.call("_refresh_scope", true)
	await wait(2.0)
	await shot("14_offline_all")
	MarketListing.offline = false
	var sources: Array = view.get("_sources")
	for s: Dictionary in sources:
		s["enabled"] = false
	view.call("_build_source_rows")
	view.call("_refresh_grid")
	await wait(0.6)
	await shot("15_no_source")
	var holder := PanelContainer.new()
	holder.theme_type_variation = "Card"
	view.add_child(holder)
	holder.position = UI.sv(20, 20)
	holder.size = UI.sv(700, 680)
	for t: String in ["json_map", "github_releases", "manual"]:
		UI.clear(holder)
		var src: Dictionary = MarketSources.blank(t)
		for s: Dictionary in sources:
			if str(s["type"]) == t and t != "manual":
				src = s
				break
		var form := MarketSourceDialog.new()
		form.set("_src", MarketSources.normalize(src))
		form.set("_on_save", func(_s: Dictionary, _k: String) -> void: pass)
		form.call("_build")
		holder.add_child(UI.scroll(MarketSourceDialog.padded(form)))
		await wait(0.4)
		if t == "manual":
			form.call("_test")
			await wait(0.3)
		await shot("16_form_" + t)
	holder.queue_free()
	for s: Dictionary in sources:
		s["enabled"] = true
	view.call("_build_source_rows")
	view.set_anchors_preset(Control.PRESET_TOP_LEFT)
	view.size = UI.sv(1100 - 217, 680)
	view.call("_select_source", "tabletop-audio")
	await settle(8.0)
	view.call("_select_package", first_pkg("tabletop-audio", 1))
	await wait(1.2)
	await shot("17_narrow_detail")
