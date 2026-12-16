extends "res://tests/atlas_land_shot.gd"
## Package 2, task 6 pictures: Play with the hint line, the weather dot on the Sound tab, the Sound tab with the offer,
## and the shortcut list.
##   C1_OUT=<dir> C1_SIZE=1100x680 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/play_hints_shot.gd

var tag := OS.get_environment("AUDIT_TAG")


func run() -> void:
	App.set_continuous("hints_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(UI.s(int(sz.get_slice("x", 0))), UI.s(int(sz.get_slice("x", 1))))
	await get_tree().create_timer(0.6).timeout
	await Library.wait_idle()
	var d: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	Play.start_scene(d["scenes"][0])
	App.navigate("play")
	await get_tree().create_timer(1.0).timeout
	await snap(tag + "_h01_hint")
	var offer := {"label": "Regen", "icon": "cloud-rain", "items": [{"id": "x", "name": "Regen auf Laub"}], "stale": []}
	Play.sky.current_offer = offer
	Play.sky.offer.emit(offer)
	await get_tree().create_timer(0.4).timeout
	await snap(tag + "_h02_weather_dot")
	var pv: Node = get_tree().root.find_children("*", "PlayView", true, false)[0]
	(pv.get("_dock") as AppTabPages).select("sound")
	await get_tree().create_timer(0.4).timeout
	await snap(tag + "_h03_sound_offer")
	Play.sky.dismiss_offer()
	var w := PlayShortcuts.open(pv as Control)
	await get_tree().create_timer(0.5).timeout
	await snap(tag + "_h04_shortcuts", w)
	App.set_continuous("hints_shot", false)
