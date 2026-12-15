extends Node
## Visual driver for dicegap-fix (wave 8) at the minimum window (1100×680): crit / fumble words of cs / cf ranges on
## the tray cards and on the real player window, the save picker with SRD 5.2 class / species features (Monk 14,
## Paladin 6 aura, Danger Sense + Restrained, Evasion, Gnomish Cunning), the resulting group card, a check-DC card and
## the hint of a division by an exploding die.
##   DMC_SHOT_OUT=/tmp/dmc-shots-w8-dicegap-fix/en/ tools/shot.sh dashboard /tmp/dmc-shots-w8-dicegap-fix/en/last.png 4 '{}' res://tests/dicegapfix_shot.gd
## (German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}>.)

const BREATH := "Fire Breath (Recharge 5–6). Each creature in a 15-foot cone must make a DC 15 Dexterity saving throw, taking 35 (10d6) fire damage on a failed save, or half as much damage on a successful one."

var OUT := "/tmp/dmc-shots-w8-dicegap-fix/"


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 10, vp: Viewport = null) -> void:
	await frames(wait)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var v := vp if vp != null else get_tree().root
	var img := v.get_texture().get_image()
	if img != null:
		img.save_png(OUT + name + ".png")
		print("SNAP ", name, " ", img.get_size())


func _char(name: String, cls: String, lvl: int, ab: Dictionary, extra: Dictionary = {}) -> Dictionary:
	var c := Model.character(name)
	c["class_name"] = cls
	c["level"] = lvl
	for k: String in ab:
		c["abilities"][k] = ab[k]
	c.merge(extra, true)
	Campaigns.save_character(c)
	return c


func _seed_for(f: String, face: int) -> int:
	for s in 5000:
		var r := DiceEngine.roll(f, {"seed": s})
		if int(r.get("crit_raw", -1)) == face:
			return s
	return 0


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	win.size = Vector2i(UI.s(1100), UI.s(680))
	App.set_setting("dice_visibility", "gm")
	DiceTray.hub().clear()
	App.navigate("dashboard", {})
	await frames(10)
	var tray := DiceTray.instance()
	if tray == null:
		print("DRIVER FAIL: no tray")
		return
	# 1: crit / fumble words on the tray cards
	var d12 := 0
	for s in 5000:
		if int(DiceEngine.roll("1d12cs>=11", {"seed": s})["terms"][0]["dice"][0]["raw"]) == 1:
			d12 = s
			break
	DiceTray.roll("1d12cs>=11", {"seed": d12, "open": false, "label": "d12 · cs>=11 rolled 1"})
	DiceTray.roll("1d20cf<=3+5", {"seed": _seed_for("1d20cf<=3+5", 3), "open": false})
	DiceTray.roll("1d20cs>=19+5", {"seed": _seed_for("1d20cs>=19+5", 19), "open": false, "kind": "attack", "label": "Rapier · attack"})
	DiceTray.roll("1d20cs>=19+5", {"seed": _seed_for("1d20cs>=19+5", 19), "open": false})
	tray.open_tray(false)
	await snap("1_tray_crit_words", 30)
	# 2: the same on the real player window
	Play.open_player_preview(Vector2i(UI.s(800), UI.s(450)))
	await frames(10)
	DiceTray.roll("1d20cs>=19+5", {"seed": _seed_for("1d20cs>=19+5", 19), "open": false, "visibility": "public"})
	if Play.window != null:
		await get_tree().create_timer(1.6).timeout
		await snap("2_tv_crit_natural19", 2, Play.window)
	DiceTray.roll("1d20cf<=3+5", {"seed": _seed_for("1d20cf<=3+5", 3), "open": false, "visibility": "public"})
	if Play.window != null:
		await get_tree().create_timer(1.6).timeout
		await snap("2b_tv_fumble_natural3", 2, Play.window)
	Play.close_player_window()
	await frames(6)
	# 3: the save picker with SRD 5.2 features
	var camp: Dictionary = Campaigns.create_campaign("Ember Road")
	var ids: Array = []
	ids.append(_char("Mira Stillwater", "Monk", 14, {"dex": 18, "con": 12, "wis": 16, "cha": 8})["id"])
	ids.append(_char("Tavin Brightshield", "Paladin", 6, {"str": 16, "con": 14, "wis": 12, "cha": 16})["id"])
	ids.append(_char("Grom Ironhide", "Barbarian", 5, {"str": 18, "dex": 14, "con": 16}, {"conditions": ["Restrained"]})["id"])
	ids.append(_char("Aria Vell", "Rogue", 7, {"dex": 18, "int": 14})["id"])
	ids.append(_char("Pip Quickcog", "Wizard", 3, {"dex": 14, "int": 17}, {"species": "Rock Gnome", "conditions": ["Exhaustion"]})["id"])
	camp["character_ids"] = ids
	Campaigns.save_campaign(camp)
	var save_p: Dictionary = {}
	for r: Dictionary in DiceText.find_rolls(BREATH, "Fire Breath (Recharge 5–6)", "Ash Drake"):
		if r["payload"]["k"] == "save":
			save_p = r["payload"]
	DiceTray.hub().clear()
	DiceTray.ask_save(save_p, {})
	await snap("3_picker_features_dex", 30)
	var pk := tray.picker()
	UI.option_select(pk.get("_ability"), "wis")
	(pk.get("_ability") as OptionButton).item_selected.emit((pk.get("_ability") as OptionButton).selected)
	await snap("3b_picker_features_wis", 12)
	UI.option_select(pk.get("_ability"), "dex")
	(pk.get("_ability") as OptionButton).item_selected.emit((pk.get("_ability") as OptionButton).selected)
	await frames(4)
	pk.call("_submit")
	await frames(8)
	var sc: ScrollContainer = tray.get("_scroll")
	sc.scroll_vertical = 0
	await snap("4_save_group_features", 12)
	# 5: a check DC and the range of a division by an exploding die
	DiceTray.hub().clear()
	var chk: Dictionary = {}
	for r: Dictionary in DiceText.find_rolls("The creature can make a DC 12 Wisdom (Perception) check to spot it.", "Hidden Door", ""):
		chk = r["payload"]
	DiceTray.roll_payload(chk, {"seed": 4, "open": false})
	DiceTray.roll("-10/(1d6!)", {"seed": 3, "open": false})
	var f: LineEdit = tray.get("_formula")
	f.text = "-10/(1d6!)"
	f.text_changed.emit(f.text)
	await snap("5_check_card_division_hint", 12)
