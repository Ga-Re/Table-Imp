extends Node
## Package 2, task 9: the small things left from package 1 – one average level everywhere, "Open character" in the party
## tab, the whole map in view after a raised zoom, hit point text on any bar, a clear current initiative row, one link
## check, notices that follow the language, a clearer name for "send the GM view".
##   tools/godot.sh -s res://tools/test.gd -- res://tests/p2_minors_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	_avg()
	await _party()
	await _zoom()
	_hp()
	_initiative_row()
	_links()
	_notices()
	_wording()
	I18n.setup(I18n.DEFAULT)


func _avg() -> void:
	I18n.setup("de")
	check(PeopleUtil.avg_level_text([3, 4, 4]) == "3,7", "de: avg of 3, 4, 4 = 3,7 (%s)" % PeopleUtil.avg_level_text([3, 4, 4]))
	I18n.setup("en")
	check(PeopleUtil.avg_level_text([3, 4, 4]) == "3.7", "en: 3.7 (%s)" % PeopleUtil.avg_level_text([3, 4, 4]))
	check(PeopleUtil.avg_level_text([4, 4]) == "4", "4, 4 = 4")
	check(PeopleUtil.avg_level_text([]) == "–", "no levels: –")


func _party() -> void:
	I18n.setup("en")
	var c := Campaigns.create_campaign("Avg")
	var cid := str(c["id"])
	var chars: Array = []
	for def: Array in [["Ada", 3, "active"], ["Bo", 4, "active"], ["Cy", 4, "active"], ["Old", 1, "retired"]]:
		var ch := Model.character(str(def[0]))
		ch["level"] = def[1]
		ch["status"] = def[2]
		Campaigns.save_character(ch)
		chars.append(ch)
		(c["character_ids"] as Array).append(str(ch["id"]))
	Campaigns.save_campaign(c)
	await _frames(2)
	var want := tr("avg. level %s") % "3.7"
	# campaign party tab
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(5)
	App.navigate("campaigns", {"campaign_id": cid, "tab": "party"})
	await _frames(8)
	var cv: CampaignView = main.get("_views")["campaigns"]
	var texts := _texts(cv.detail_panel())
	check(texts.any(func(t: String) -> bool: return t.contains("3 characters") and t.contains(want)), "campaign party tab: 3 characters, %s (%s)" % [want, str(texts.filter(func(t: String) -> bool: return t.contains("level")))])
	var opens := cv.detail_panel().find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.tooltip_text == tr("Open character") or b.text == tr("Open character"))
	check(opens.size() == 3, "campaign party tab: Open character per active character (%d)" % opens.size())
	if not opens.is_empty():
		var got: Array = []
		var cb := func(v: String, a: Dictionary) -> void: got.append([v, a])
		App.navigate_requested.connect(cb)
		(opens[0] as Button).pressed.emit()
		App.navigate_requested.disconnect(cb)
		var first := ""
		for ch: Dictionary in chars:
			if not TypeLinks.page_of_character(str(ch["id"])).is_empty() and not got.is_empty() and str((got[0][1] as Dictionary).get("page_id", "")) == TypeLinks.page_of_character(str(ch["id"])):
				first = str(ch["id"])
		check(not got.is_empty() and str(got[0][0]) == "wiki" and not first.is_empty(), "Open character goes to the character's wiki page (%s)" % str(got))
	# the party page in the wiki (the people view is gone): the party table's stats line
	App.navigate("people", {"tab": "party", "campaign_id": cid})
	await _frames(8)
	check(str(main.get("_current")) == "wiki", "an old people party link opens the wiki (%s)" % main.get("_current"))
	var pp := _texts(main.get("_views")["wiki"])
	check(pp.any(func(t: String) -> bool: return t.contains("3 active") and t.contains(want)), "party page: 3 active, %s" % want)
	main.queue_free()
	await _frames(2)


func _texts(n: Node) -> Array:
	var out: Array = []
	for l: Node in n.find_children("*", "Label", true, false):
		if (l as Label).is_visible_in_tree():
			out.append((l as Label).text)
	return out


func _zoom() -> void:
	var c := Campaigns.create_campaign("Zoom")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Zoom")
	sc["map_id"] = str(Library.create_item("map", "Zoom", {"doc": Model.map("Zoom", 2400, 1600)})["id"])
	Campaigns.save_scene(sc)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1440, 860)
	add_child(pv)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await _frames(10)
	var view := Play.get_view()
	Play.set("_gm_view", {"zoom": 0.01, "center": [2350, 1550]})
	Play.apply_gm_view()
	await _frames(2)
	var tl := view.screen_to_map(Vector2.ZERO)
	var vis := Rect2(tl, view.screen_to_map(view.size) - tl)
	var map := view.get_map_rect()
	check(vis.size != Vector2.ZERO and vis.grow(1.0).encloses(map), "raised zoom: the whole map is in view (%s in %s)" % [str(map), str(vis)])
	Play.stop()
	pv.queue_free()
	await _frames(2)


func _hp() -> void:
	for look: String in ["parchment", "dwarf", "standard"]:
		AppLooks.apply(look)
		var track := PeopleUtil.hp_track_color()
		for frac: float in [0.1, 0.55, 0.9]:
			var fill := PeopleUtil.hp_color(frac).darkened(0.15)
			var cols: Array = PeopleUtil.hp_text_colors(track, fill)
			for g: Color in [track, fill]:
				var k := maxf(AppLooks.contrast(cols[0], g), AppLooks.contrast(cols[1], g))
				check(k >= 4.5, "%s: HP text at %.0f %% reads %.2f on %s" % [look, frac * 100, k, g.to_html(false)])
	AppLooks.apply("standard")


func _initiative_row() -> void:
	AppLooks.set_accent("standard", "#1c1407")
	AppLooks.apply("standard")
	var sb := PlayInitiativePanel.current_row_style()
	check(sb is StyleBoxFlat and (sb as StyleBoxFlat).border_width_left >= 3, "current row: a mark on the left")
	if sb is StyleBoxFlat:
		var k := AppLooks.contrast((sb as StyleBoxFlat).border_color, (sb as StyleBoxFlat).bg_color)
		check(k >= 3.0, "current row mark reads %.2f even with a dark accent" % k)
	AppLooks.set_accent("standard", "")
	AppLooks.apply("standard")


func _links() -> void:
	check(UI.is_safe_link("MAILTO:a@b.de") and UI.is_safe_link("HTTPS://x.org"), "upper-case schemes are links")
	check(not UI.is_safe_link("JavaScript:alert(1)") and not UI.is_safe_link("FILE:///etc"), "unsafe schemes stay refused")
	check(not Library.open_url("javascript:x"), "the library uses the same check")


func _notices() -> void:
	I18n.setup("de")
	App.notice("p2test", func() -> String: return I18n.t("Continue without it"), func() -> String: return I18n.t("Restore backup"))
	check(App.notice_texts("p2test") == [I18n.t("Continue without it"), I18n.t("Restore backup")], "de texts")
	var de := str(App.notice_texts("p2test")[0])
	I18n.setup("en")
	App.language_changed.emit()
	check(str(App.notice_texts("p2test")[0]) == "Continue without it" and de != "Continue without it", "the notice follows the language (%s → %s)" % [de, App.notice_texts("p2test")[0]])
	App.clear_notice("p2test")


func _wording() -> void:
	var de := FileAccess.get_file_as_string("res://play/i18n_de.gd")
	check(de.contains("\"Center the TV on my view\": \"TV auf meine Ansicht zentrieren\""), "German: TV auf meine Ansicht zentrieren")
	check(not de.contains("\"Send GM center\""), "the old key is gone")
