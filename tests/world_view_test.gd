extends Node
## World area (December 2026): current world and campaign, the world view (title, switcher, overview, maps, settings),
## the campaign view on the current campaign, "Take over from" in the new-campaign wizard.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/world_view_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func texts(node: Node) -> String:
	var out := PackedStringArray()
	for c: Node in node.find_children("*", "", true, false):
		if c is Label:
			out.append((c as Label).text)
		elif c is Button:
			out.append((c as Button).text)
	return "\n".join(out)


func run() -> void:
	get_window().size = Vector2i(1400, 900)
	await test_context()
	await test_world_view()
	await test_campaign_view()
	test_wizard_copy()


func test_context() -> void:
	var a := Campaigns.create_campaign("Context A")
	var wid := str(a["world_id"])
	var b := Campaigns.create_campaign("Context B", wid)
	var fired := [0]
	var count := func() -> void: fired[0] += 1
	WorldContext.bus().changed.connect(count)
	WorldContext.set_campaign(str(b["id"]))
	eq(WorldContext.world_id(), wid, "a campaign made current makes its world current")
	eq(WorldContext.campaign_id(), str(b["id"]), "the current campaign")
	eq(fired[0], 1, "one change signal")
	WorldContext.set_campaign(str(b["id"]))
	eq(fired[0], 1, "no signal without a change")
	var other := Campaigns.create_campaign("Context elsewhere")
	WorldContext.set_campaign(str(other["id"]))
	eq(WorldContext.world_id(), str(other["world_id"]), "another world becomes current")
	WorldContext.set_world(wid)
	eq(WorldContext.campaign_id(), str(b["id"]), "each world remembers its own current campaign")
	CampaignOps.delete_campaign(Campaigns.get_campaign(str(b["id"])))
	eq(WorldContext.campaign_id(), str(a["id"]), "a deleted current campaign falls back to another of the world")
	WorldContext.bus().changed.disconnect(count)
	# numbers and steps
	eq(WorldOps.stats_line(wid), "1 campaign", "stats line leaves out what is 0")
	var steps := WorldOps.steps(wid)
	eq(steps.map(func(s: Dictionary) -> String: return str(s["key"])), ["campaign", "map", "page", "cover"], "four first steps")
	check(bool(steps[0]["done"]) and not bool(steps[2]["done"]), "campaign done, page open")
	Wiki.new_page(wid, "place", "First town")
	check(bool(WorldOps.steps(wid)[2]["done"]), "a page ticks its step")
	eq(WorldOps.initials("Jana Albers"), "JA", "initials of two words")
	eq(WorldOps.initials("Tom"), "TO", "initials of one word")
	# title picture
	var w := Wiki.get_world(wid)
	eq(WorldOps.cover(w)["kind"], "map", "the title picture is a world map by default")
	eq(WorldOps.cover_asset(w), "", "no map, no picture")
	WorldOps.set_cover(w, {"kind": "own", "asset_id": "pic1"})
	eq(WorldOps.cover_asset(Wiki.get_world(wid)), "pic1", "an own picture")
	check(bool(WorldOps.steps(wid)[3]["done"]), "a picture ticks its step")
	WorldOps.set_cover(Wiki.get_world(wid), {"kind": "map"})


func test_world_view() -> void:
	var c := Campaigns.create_campaign("Ashen Coast")
	var wid := str(c["world_id"])
	var c2 := Campaigns.create_campaign("Second Tide", wid)
	var s := CampaignOps.create_session(str(c["id"]), "Landing")
	s["status"] = "done"
	s["summary"] = "The party landed on the ashen beach."
	Campaigns.save_session(s)
	CampaignOps.create_session(str(c["id"]), "Into the dunes")
	WorldContext.set_campaign(str(c["id"]))
	var view: WorldView = (load("res://world/world_view.gd") as GDScript).new()
	view.size = Vector2(1400, 900)
	get_tree().root.add_child(view)
	await frames(4)
	view.open({"world_id": wid})
	view.refresh()
	await frames()
	eq(view.world_id(), wid, "the view shows the world")
	check(texts(view).contains("Ashen Coast"), "the world's name in the title")
	eq(view.current_tab(), "overview", "overview first")
	# switcher
	var items := view.switcher_items()
	check(items.any(func(i: Dictionary) -> bool: return str(i["label"]) == "Ashen Coast" and bool(i["current"])), "the switcher marks the current world")
	var box := ListPopup.content(items, [["New world …", "plus", func() -> void: pass]], 340, func() -> void: pass)
	eq(box.find_child("Search", true, false) != null, items.size() >= ListPopup.SEARCH_FROM, "search field from 6 worlds on")
	box.free()
	var many: Array = []
	for i in 7:
		many.append({"label": "World %d" % i, "sub": "", "current": i == 0, "on_pick": func() -> void: pass})
	var big := ListPopup.content(many, [], 340, func() -> void: pass)
	check(big.find_child("Search", true, false) != null, "a long list gets a search field")
	big.free()
	# overview
	var rows := view.overview.find_child("CampaignRows", true, false)
	check(rows != null and rows.get_child_count() == 2, "both campaigns listed")
	var cur_row := rows.find_child("Campaign_" + str(c["id"]), true, false)
	check(cur_row != null and cur_row.find_child("CurrentBadge", true, false) != null, "the current campaign is marked")
	check(cur_row != null and cur_row.find_child("Play", true, false) != null, "Play only on the current row")
	var other_row := rows.find_child("Campaign_" + str(c2["id"]), true, false)
	check(other_row != null and other_row.find_child("Play", true, false) == null, "no Play on other rows")
	check(view.overview.find_child("ContinueCard", true, false) != null, "continue where you were")
	check(texts(view.overview.find_child("ContinueCard", true, false)).contains("The party landed"), "the recap of the last session")
	check(view.overview.find_child("StepsCard", true, false) != null, "first steps while the world is new")
	check(view.overview.find_child("WikiCard", true, false) != null and view.overview.find_child("NpcCard", true, false) != null, "wiki and NPC cards")
	eq(view.overview.find_children("NewCampaign", "", true, false).size(), 1, "“New campaign” once on the page")
	# Open makes another campaign current
	(other_row.find_child("Open", true, false) as Button).pressed.emit()
	await frames()
	eq(WorldContext.campaign_id(wid), str(c2["id"]), "Open makes the campaign current")
	WorldContext.set_campaign(str(c["id"]))
	# maps and settings
	view.show_tab("maps")
	await frames()
	eq(view.current_tab(), "maps", "world maps tab")
	view.open({"tab": "settings", "group": "time"})
	await frames()
	eq(view.settings.current_group(), "time", "settings open on a group")
	for n: String in ["CalendarRow", "CurrencyRow", "UnitsRow"]:
		check(view.settings.find_child(n, true, false) != null, "time & measures: " + n)
	view.settings.show_group("content")
	await frames()
	for n: String in ["CompendiumRow", "KindsRow", "TemplatesRow"]:
		check(view.settings.find_child(n, true, false) != null, "content: " + n)
	view.settings.show_group("share")
	await frames()
	check(view.settings.find_child("SyncRow", true, false) != null and view.settings.find_child("PackageRow", true, false) != null, "sharing & sync rows")
	view.settings.show_group("general")
	await frames()
	var name_edit := view.settings.find_child("NameEdit", true, false) as LineEdit
	check(name_edit != null, "the name field")
	name_edit.text = "Ashen Shores"
	name_edit.text_submitted.emit(name_edit.text)
	eq(str(Wiki.get_world(wid)["name"]), "Ashen Shores", "renaming the world")
	check(view.settings.find_child("CoverKind", true, false) != null, "the title picture choice")
	# switching the world follows the context
	var far := Campaigns.create_campaign("Far Lands")
	WorldContext.set_campaign(str(far["id"]))
	await frames()
	eq(view.world_id(), str(far["world_id"]), "the view follows the current world")
	view.queue_free()
	await frames()


func test_campaign_view() -> void:
	var c := Campaigns.create_campaign("Header Test")
	var wid := str(c["world_id"])
	var other := Campaigns.create_campaign("Header Other", wid)
	WorldContext.set_campaign(str(c["id"]))
	var view: CampaignView = (load("res://campaign/campaign_view.gd") as GDScript).new()
	view.size = Vector2(1400, 900)
	get_tree().root.add_child(view)
	await frames(4)
	view.open({})
	await frames()
	eq(view.selection().get("campaign_id", ""), str(c["id"]), "the campaign view opens on the current campaign")
	eq(view.tree().child_keys(""), ["campaign:" + str(c["id"])], "only the current campaign in the tree")
	var panel := view.detail_panel() as CampaignDetailPanel
	check(panel != null, "campaign page")
	var crumb := panel.find_child("WorldCrumb", true, false) as Button
	check(crumb != null and crumb.text.contains("Header Test"), "breadcrumb names the world")
	check(panel.find_child("Play", true, false) != null, "Play in the header")
	eq(panel.switcher_items().size(), 2, "the switcher lists the campaigns of the world")
	WorldContext.set_campaign(str(other["id"]))
	await frames()
	eq(view.selection().get("campaign_id", ""), str(other["id"]), "the view follows the current campaign")
	eq(view.tree().child_keys(""), ["campaign:" + str(other["id"])], "the tree shows the new current campaign")
	view.queue_free()
	await frames()


func test_wizard_copy() -> void:
	var src := Campaigns.create_campaign("Source")
	var wid := str(src["world_id"])
	src["player_ids"] = ["p1", "p2"]
	src["character_ids"] = ["h1"]
	src["settings"]["rules"] = {"crit": "max"}
	Campaigns.save_campaign(src)
	var c := CampaignOps.create_campaign("Copied", {"world_id": wid, "copy_from": str(src["id"]), "copy": {"party": true, "rules": true, "date": false}})
	var got := Campaigns.get_campaign(str(c["id"]))
	eq(got["player_ids"], ["p1", "p2"], "group taken over")
	eq(got["character_ids"], ["h1"], "characters taken over")
	eq((got["settings"] as Dictionary).get("rules", {}), {"crit": "max"}, "house rules taken over")
	var none := CampaignOps.create_campaign("Not copied", {"world_id": wid, "copy_from": str(src["id"]), "copy": {"party": false, "rules": false}})
	eq((Campaigns.get_campaign(str(none["id"]))["player_ids"] as Array).size(), 0, "nothing taken over when unchecked")
	# the wizard shows the row only when the world has campaigns
	var holder := Control.new()
	get_tree().root.add_child(holder)
	var wiz := CampaignWizard.open(holder, func(_o: Dictionary) -> void: pass, wid)
	var row := wiz.find_child("CopyRow", true, false) as Control
	check(row != null and row.visible, "“Take over from” for a world with campaigns")
	eq(str(wiz.options().get("copy_from", "")), WorldContext.campaign_id(wid), "the current campaign is proposed")
	holder.queue_free()
