extends Node
## Developer settings (Settings → About), the compact design list in Appearance, the app icon in the sidebar and the
## language of compendium sources.   tools/godot.sh -s res://tools/test.gd -- res://tests/developer_mode_test.gd

var failures := 0
var main: Node


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	I18n.setup("en")
	App.set_setting("developer_mode", false)
	main = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(5)
	_icon()
	await _settings()
	await _market()
	_languages()
	main.queue_free()
	await _frames(2)
	App.set_setting("developer_mode", false)
	I18n.setup(I18n.DEFAULT)


func _icon() -> void:
	var t := AppIcon.texture(24)
	check(t != null and t.get_width() == UI.s(24) and t.get_height() == UI.s(24), "the app icon scaled to the asked size")
	check(AppIcon.texture(24) == t, "the scaled icon is cached")
	var brand: BoxContainer = main.get("_brand")
	var has := brand != null and brand.get_children().any(func(c: Node) -> bool: return c is TextureRect and (c as TextureRect).texture == t)
	check(has, "the sidebar shows the app icon next to the name")


func _settings() -> void:
	App.navigate("settings", {"tab": "accounts"})
	await _frames(3)
	var v: Node = main.get("_views")["settings"]
	var tabs: AppTabPages = v.get("_tabs")
	check(tabs.is_page_hidden("accounts"), "Accounts is hidden without developer mode")
	check(tabs.current_key() != "accounts", "a hidden tab opens another one (%s)" % tabs.current_key())
	App.navigate("settings", {"tab": "appearance"})
	await _frames(3)
	check(tabs.current_key() == "appearance", "appearance opens")
	var own: Button = v.get("_own_btn")
	check(own != null and not own.visible, "“Own designs” is hidden without developer mode")
	var link: Control = v.get("_packages_link")
	check(link != null and link.is_inside_tree() and not link.visible, "the link to “My packages” is hidden without developer mode")
	# the design list: one row per design, a click only changes the preview
	var rows: Dictionary = v.get("_tiles")
	check(rows.size() == AppLooks.choices().size(), "one row per design (%d)" % rows.size())
	var other := ""
	for id: String in rows:
		if id != AppLooks.current:
			other = id
			break
	if not other.is_empty():
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = true
		(rows[other] as Control).gui_input.emit(ev)
		check(str(v.get("_picked_look")) == other and AppLooks.current != other, "a click on a name shows it without switching")
		check(not (v.get("_apply_btn") as Button).disabled, "“Use this design” can be pressed for another design")
	var card := (v.get("_big") as Control)
	var design_card: Control = card
	while design_card != null and not (design_card is PanelContainer and design_card.get_parent() is VBoxContainer and design_card.get_parent() == (v.get("_bodies") as Dictionary)["appearance"]):
		design_card = design_card.get_parent() as Control
	check(design_card != null, "the design card is found")
	if design_card != null:
		check(design_card.get_combined_minimum_size().y <= UI.s(360), "the design card stays small (%d px)" % int(design_card.get_combined_minimum_size().y))
		print("design card min height: %d px at UI scale %.2f" % [int(design_card.get_combined_minimum_size().y), UI.scale])
	# switching developer mode on shows everything live
	App.set_setting("developer_mode", true)
	await _frames(2)
	check(not tabs.is_page_hidden("accounts") and own.visible and link.visible, "developer mode shows Accounts, “Own designs” and “My packages”")
	App.navigate("settings", {"tab": "accounts"})
	await _frames(2)
	check(tabs.current_key() == "accounts", "Accounts opens in developer mode")
	App.set_setting("developer_mode", false)
	await _frames(2)
	check(tabs.is_page_hidden("accounts") and tabs.current_key() != "accounts", "switched off while open: another tab shows")


func _market() -> void:
	App.navigate("market", {"tab": "packages"})
	await _frames(3)
	var mv: Node = main.get("_views")["market"]
	var mt: AppTabs = mv.get("_tabs")
	check(mt.is_tab_hidden("packages") and mt.current_key() == "browse", "marketplace: “My packages” hidden, Browse instead (%s)" % mt.current_key())
	check(not (mv.get("_packages") as Control).visible, "marketplace: the packages page is not shown")
	App.set_setting("developer_mode", true)
	await _frames(2)
	App.navigate("market", {"tab": "packages"})
	await _frames(2)
	check(not mt.is_tab_hidden("packages") and mt.current_key() == "packages" and (mv.get("_packages") as Control).visible, "marketplace: “My packages” in developer mode")
	App.set_setting("developer_mode", false)
	await _frames(2)
	check(mt.current_key() == "browse" and not (mv.get("_packages") as Control).visible, "marketplace: switched off while open → Browse")


func _languages() -> void:
	var cv: GDScript = load("res://compendium/compendium_view.gd")
	check(str(cv.call("language_name", "en")) == "English", "en → English")
	check(str(cv.call("language_name", "de-AT")) == "German", "de-AT → German")
	check(str(cv.call("language_name", "eo")) == "EO", "unknown code upper-case")
	check(str(cv.call("language_name", "")) == "English", "no language = English")
	I18n.setup("de")
	check(str(cv.call("language_name", "fr")) == "Französisch", "names are translated (%s)" % str(cv.call("language_name", "fr")))
	I18n.setup("en")
