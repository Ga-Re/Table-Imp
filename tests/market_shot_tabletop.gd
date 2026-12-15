extends Node
## Visual QA driver for the Tabletop Audio browser hand-off at the minimum window size:
##
##   DMC_WORKSPACE=/tmp/dmc-ws-tt DMC_SHOT_OUT=/tmp/dmc-shots-w5-tabletop/en \
##     tools/shot.sh market /tmp/dmc-shots-w5-tabletop/en/last.png 10 '{}' res://tests/market_shot_tabletop.gd
##
## Offline: the Tabletop Audio listing is a small fixture in the real tta_data format; the browser
## is never opened (Downloads.open_url is replaced), the Downloads folder is a temp folder.

const TTA := """{"tracks":[
{"key":536,"track_title":"Battle Cleric","track_type":"ambience + music","track_genre":["music","fantasy"],"flavor_text":"A few well-chosen prayers before the clash of steel.","link":"https://sounds.tabletopaudio.com/536_Battle_Cleric.mp3","small_image":"","large_image":"","new":"true","tags":["priest","army"]},
{"key":12,"track_title":"Dark Forest","track_type":"ambience","track_genre":["nature"],"flavor_text":"Wind, creaking trees and something moving in the dark.","link":"https://sounds.tabletopaudio.com/12_Dark_Forest.mp3","small_image":"","large_image":"","tags":["forest"]},
{"key":44,"track_title":"Tavern Brawl","track_type":"ambience","track_genre":["urban"],"flavor_text":"Chairs fly.","link":"https://sounds.tabletopaudio.com/44_Tavern_Brawl.mp3","small_image":"","large_image":"","tags":["tavern"]}]}"""

var OUT := "/tmp/dmc-shots-w5-tabletop"
var view: Control


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	view = get_tree().root.find_child("Market", true, false)
	if view == null:
		print("DRV ERROR: market view not found")
		return
	Downloads.open_url = func(u: String) -> void: print("DRV would open ", u)
	var inbox := App.cache_dir("shot_downloads")
	DirAccess.make_dir_recursive_absolute(inbox)
	Downloads.browser_watch_dirs = PackedStringArray([inbox])
	var tta := MarketSources.find(MarketSources.defaults(), "tabletop-audio")
	MarketSources.save_all([tta])
	MarketListing.offline = true
	view.call("_reload_sources")
	await wait(1.0)
	var parsed: Dictionary = MarketAdapters.parse(tta, TTA)
	var st: Dictionary = view.call("_st", "tabletop-audio")
	st["packages"] = parsed["packages"]
	view.call("_refresh_grid")
	view.set_anchors_preset(Control.PRESET_TOP_LEFT)
	view.size = UI.sv(1100 - 217, 680)
	await wait(1.2)
	await shot("01_grid_browser_line")
	var cleric := _pkg("tabletop-audio", "tabletop-audio:536")
	view.call("_select_package", cleric)
	await wait(0.8)
	await shot("02_detail_browser")
	# download -> waits for the browser download
	view.call("_download_selected")
	await wait(0.3)
	App.navigate("market", {"tab": "downloads"})
	await wait(0.8)
	await shot("03_downloads_waiting")
	# the browser saved the file -> imported automatically
	var data := PackedByteArray()
	data.resize(4096)
	var f := FileAccess.open(inbox.path_join("536_Battle_Cleric.mp3"), FileAccess.WRITE)
	f.store_buffer(data)
	f.close()
	for i in 4:
		Downloads._browser_poll()
	await wait(0.8)
	await shot("04_downloads_imported")
	App.navigate("market", {"tab": "sources"})
	await wait(0.6)
	view.call("_select_package", cleric)
	await wait(0.6)
	await shot("05_detail_installed")
	Downloads.clear_finished()
	Downloads.forget_browser_hosts()
	print("DRV done tabletop")


func _pkg(sid: String, id: String) -> Dictionary:
	for p: Dictionary in (view.call("_st", sid) as Dictionary)["packages"]:
		if str(p["id"]) == id:
			return p
	return {}


func wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func shot(step: String) -> void:
	for i in 4:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	var path := "%s/tt_%s.png" % [OUT, step]
	img.save_png(path)
	print("DRV shot ", path)
