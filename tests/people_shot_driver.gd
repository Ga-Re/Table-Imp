extends Node
## Visual driver for the people view (ARCHITECTURE §6b). One windowed run saves several PNGs:
##   DMC_SHOT_SET=a tools/shot.sh people /tmp/dmc-shots-people/last.png 4 '{}' res://tests/people_shot_driver.gd
## Sets: a = empty states, players, characters (sheet top/mid/bottom), party
##       b = narrow window + click-through of the main flows
var OUT := "/tmp/dmc-shots-people/"   # override with DMC_SHOT_OUT=<dir>/

var view: Control


func _find_view(node: Node) -> Control:
	if node is Control and node.get_script() != null and str((node.get_script() as Script).resource_path).ends_with("people/people_view.gd"):
		return node
	for c in node.get_children():
		var v := _find_view(c)
		if v != null:
			return v
	return null


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 10) -> void:
	await frames(wait)
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	img.save_png(OUT + name + ".png")
	print("SNAP ", name, " ", img.get_size())


func scroll_to(panel: Node, ratio: float) -> void:
	var all: Array = panel.find_children("*", "ScrollContainer", true, false)
	if panel is ScrollContainer:
		all.append(panel)
	for sc: Node in all:
		var s := sc as ScrollContainer
		if s.is_visible_in_tree() and s.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
			s.scroll_vertical = int(s.get_v_scroll_bar().max_value * ratio)


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var which := OS.get_environment("DMC_SHOT_SET")
	if which.is_empty():
		which = "a"
	view = _find_view(get_tree().root)
	await Library.wait_idle()
	await frames(4)
	if which == "a":
		await snap("a0_players_empty")
		view.call("open", {"tab": "characters"})
		await snap("a1_characters_empty")
		view.call("open", {"tab": "party"})
		await snap("a2_party_empty")
	var seed: Dictionary = load("res://tests/campaign_shot_seed.gd").seed_all()
	var players: Array = seed["players"]
	var chars: Array = seed["characters"]
	await frames(10)
	match which:
		"a":
			view.call("open", {"tab": "players"})
			await snap("a3_players_none_selected", 12)
			view.call("show_player", str(players[0]["id"]))
			await snap("a4_player", 30)
			view.call("show_character", str(chars[1]["id"]))
			await snap("a5_sheet_top", 30)
			scroll_to(view.get("_sheet"), 0.5)
			await snap("a6_sheet_mid")
			scroll_to(view.get("_sheet"), 1.0)
			await snap("a7_sheet_bottom")
			view.call("open", {"tab": "party", "campaign_id": str(seed["campaign"]["id"])})
			await snap("a8_party", 20)
			view.call("open", {"tab": "party", "campaign_id": ""})
			await snap("a9_party_all", 20)
		"b":
			get_window().mode = Window.MODE_WINDOWED
			get_window().size = Vector2i(UI.s(1100), UI.s(680))
			await frames(10)
			view.call("show_player", str(players[1]["id"]))
			await snap("b0_narrow_player", 20)
			view.call("show_character", str(chars[3]["id"]))
			await snap("b1_narrow_sheet", 20)
			scroll_to(view.get("_sheet"), 0.45)
			await snap("b2_narrow_sheet_mid")
			view.call("open", {"tab": "party", "campaign_id": str(seed["campaign"]["id"])})
			await snap("b3_narrow_party", 20)
			# click-through
			view.call("flush")
			var pp: Object = view.get("_player_panel")
			view.call("show_player", str(players[2]["id"]))
			await frames()
			print("STEP 1")
			pp.call("_assign", str(chars[4]["id"]))
			await frames()
			print("STEP 2")
			var party: Object = view.get("_party")
			view.call("open", {"tab": "party", "campaign_id": str(seed["campaign"]["id"])})
			await frames()
			print("STEP 3")
			party.call("_set_member", str(chars[4]["id"]), true)
			await frames()
			print("STEP 4")
			party.call("_remove", str(chars[4]["id"]))
			await frames()
			print("STEP 5")
			view.call("open", {"tab": "characters"})
			view.get("_char_search").text = "bor"
			view.call("_refresh_characters")
			await snap("b4_search", 8)
			view.get("_char_search").text = "gibtsnicht"
			view.call("_refresh_characters")
			await snap("b5_search_none", 8)
			view.call("flush")
			print("CLICK THROUGH DONE")
