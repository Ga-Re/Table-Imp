extends Node
## Visual driver (enemiestab-fix, wave 9):
##   default: plain navigate("people") after the bestiary (lands on a people tab) + the scene encounter card hint
##   DMC_SHOT_MODE=legacy: the app started with an OLD settings.json (last_view "enemies", enemies_view.tab 2) —
##     run with view "generators" and '{}': the shot must show Generators → Encounters → Encounter tables
##   DMC_SHOT_OUT=/tmp/dmc-shots-w9-enemiestab-fix/en/ tools/shot.sh dashboard /tmp/dmc-shots-w9-enemiestab-fix/en/last.png 4 '{}' res://tests/enemiestabfix_shot.gd
## German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}>.

var OUT := "/tmp/dmc-shots-w9-enemiestab-fix/"


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, n: int = 14) -> void:
	OS.low_processor_usage_mode = false
	await frames(n)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + name + ".png")
		print("SNAP ", name, " ", img.get_size())


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	if OS.get_environment("DMC_SHOT_MODE") == "legacy":
		var main: Node = get_tree().root.get_node("Main") if get_tree().root.has_node("Main") else null
		print("LEGACY last_view=", App.get_setting("last_view", ""), " enemies_view=", App.get_setting("enemies_view", {}),
			" gen_encounters=", App.get_setting("gen_encounters", ""), " current=", main.get("_current") if main != null else "?")
		for size: String in ["max", "min"]:
			win.size = Vector2i(UI.s(1100), UI.s(680)) if size == "min" else Vector2i(UI.s(1600), UI.s(980))
			await snap(size + "_legacy_tables", 24)
		return
	var c := Campaigns.create_campaign("Shattered Crown")
	var s := Campaigns.create_session(str(c["id"]), "Session 1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Goblin ambush")
	for size: String in ["max", "min"]:
		win.size = Vector2i(UI.s(1100), UI.s(680)) if size == "min" else Vector2i(UI.s(1600), UI.s(980))
		await frames(6)
		App.navigate("people", {"tab": "enemies"})
		await frames(10)
		App.navigate("campaigns", {"campaign_id": c["id"]})
		await frames(6)
		App.navigate("people")      # = "Set up your group" / "Manage players & characters"
		await snap(size + "_1_people_after_plain", 20)
		App.navigate("campaigns", {"scene_id": sc["id"]})
		await frames(10)
		for tc in get_tree().root.find_children("*", "TabContainer", true, false):
			var tabs := tc as TabContainer
			for i in tabs.get_tab_count():
				if tabs.is_visible_in_tree() and tabs.get_tab_title(i) == tr("Encounter"):
					tabs.current_tab = i
		await frames(6)
		var hint: Control = null
		for n in get_tree().root.find_children("*", "Label", true, false):
			var t := str((n as Label).text)
			if t.begins_with(tr("Tip: drag enemies from Players & characters → Enemies onto this card.").left(12)) and (n as Label).is_visible_in_tree():
				hint = n
		if hint != null:
			var p: Node = hint.get_parent()
			while p != null and not (p is ScrollContainer):
				p = p.get_parent()
			if p != null:
				(p as ScrollContainer).ensure_control_visible(hint)
			print("HINT ", hint.text)
		await snap(size + "_2_scene_hint", 20)
