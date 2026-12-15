extends Node
## Headless smoke + behaviour tests of the campaign view (campaign/campaign_view.gd): empty
## workspace, seeded workspace, selection / open(args), autosave, tree mirroring, duplicate,
## move, delete, external changes.
## Run: tools/godot.sh -s res://tools/test.gd -- res://tests/campaign_view_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s (got %s, expected %s)" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func make_view() -> CampaignView:
	var view: CampaignView = (load("res://campaign/campaign_view.gd") as GDScript).new()
	view.size = Vector2(1400, 900)
	get_tree().root.add_child(view)
	return view


func find_all(node: Node, type: Variant, out: Array = []) -> Array:
	if is_instance_of(node, type):
		out.append(node)
	for c in node.get_children():
		find_all(c, type, out)
	return out


func has_text(node: Node, text: String) -> bool:
	for l: Label in find_all(node, Label):
		if l.text.contains(text):
			return true
	for b: Button in find_all(node, Button):
		if b.text.contains(text):
			return true
	return false


func run() -> void:
	for c in Campaigns.list_campaigns():
		Campaigns.delete_campaign(str(c["id"]))
	App.set_setting(CampaignView.SETTING_SELECTION, {})
	await _test_empty()
	await _test_seeded()
	await _test_restore_and_open()
	await _test_library_links()
	print("campaign_view_test: %d failure(s)" % failures)


func _test_empty() -> void:
	var view := make_view()
	await frames()
	check(view.selection().is_empty(), "empty workspace: nothing selected")
	check(view.detail_panel() == null, "empty workspace: no detail panel")
	check(has_text(view, "Create first campaign"), "empty workspace: welcome state with call to action")
	eq(view.tree().item_count(), 0, "empty workspace: empty tree")
	view.open({})
	view.open({"scene_id": "does-not-exist"})
	await frames()
	check(view.detail_panel() == null, "open with unknown ids keeps the welcome state")

	# guided path: campaign -> session -> scene
	var c := view.create_campaign("Erste Kampagne")
	await frames()
	check(view.detail_panel() is CampaignDetailPanel, "campaign panel after creating a campaign")
	eq(view.selection().get("campaign_id", ""), c["id"], "new campaign selected")
	check(has_text(view, "Create first session"), "campaign without sessions guides to the first session")
	var s := view.new_session(str(c["id"]))
	await frames()
	check(view.detail_panel() is SessionDetailPanel, "session panel after creating a session")
	check(has_text(view, "Create first scene"), "session without scenes guides to the first scene")
	var sc := view.create_scene(str(c["id"]), str(s["id"]), "Taverne")
	await frames()
	check(view.detail_panel() is SceneDetailPanel, "scene panel after creating a scene")
	eq(view.selection().get("scene_id", ""), sc["id"], "new scene selected")
	eq(view.tree().item_count(), 4, "tree shows world, campaign, session, scene")
	check(view.apply_delete(CampaignView.meta_for("campaign", c)), "delete campaign")
	await frames()
	check(view.detail_panel() == null and view.selection().is_empty(), "back to the welcome state after deleting everything")
	view.queue_free()
	await frames()


func _test_seeded() -> void:
	var c := CampaignOps.create_campaign("Phandelver")
	var s1 := CampaignOps.create_session(str(c["id"]), "Goblinpfad", "2026-12-12")
	var s2 := CampaignOps.create_session(str(c["id"]))
	var a := CampaignOps.create_scene(str(c["id"]), str(s1["id"]), "Hinterhalt", "combat")
	var b := CampaignOps.create_scene(str(c["id"]), str(s1["id"]), "Cragmaw-Versteck")
	var x := CampaignOps.create_scene(str(c["id"]), str(s2["id"]), "Phandalin", "social")
	a["map_id"] = "missing-map"
	CampaignOps.add_handout(a, "Schatzkarte", "missing-asset")
	CampaignOps.add_text_handout(a, "Brief von Gundren", "Trefft mich in **Phandalin**.")
	var goblin := Model.encounter_entry("Goblin")
	goblin["count"] = 4
	goblin["cr"] = "1/4"
	(a["encounter"] as Array).append(goblin)
	(a["playlist"] as Array).append("missing-sound")
	Campaigns.save_scene(a)
	Notes.create_note(str(c["id"]), "Weltwissen")
	Notes.create_note(str(c["id"]), "Zum Hinterhalt", {"type": "scene", "session": s1["id"], "scene": a["id"], "body": "Zwei Goblins fliehen."})
	Notes.create_note(str(c["id"]), "Abendplan", {"type": "session", "session": s1["id"]})
	CampaignOps.checklist_add(s1, "Karten drucken")
	Campaigns.save_session(s1)
	var player := Model.player("Anna")
	Campaigns.save_player(player)
	var hero := Model.character("Lia")
	hero["player_id"] = player["id"]
	hero["level"] = 3
	Campaigns.save_character(hero)
	(c["character_ids"] as Array).append(hero["id"])
	Campaigns.save_campaign(c)

	var view := make_view()
	await frames()
	check(view.detail_panel() is CampaignDetailPanel, "seeded: first campaign opens")
	eq(view.tree().item_count(), 7, "seeded: tree has 1 world + 1 campaign + 2 sessions + 3 scenes")
	check(has_text(view, "Goblinpfad"), "campaign panel lists its sessions")
	check(has_text(view, "Weltwissen"), "campaign panel lists campaign notes")
	check(has_text(view, "Lia"), "campaign panel shows the party")

	# session panel
	view.open({"session_id": s1["id"]})
	await frames()
	check(view.detail_panel() is SessionDetailPanel, "open({session_id}) shows the session")
	check(has_text(view, "Hinterhalt") and has_text(view, "Cragmaw-Versteck"), "session panel shows scene cards")
	check(has_text(view, "4 creatures"), "scene card shows the enemy count")
	check(has_text(view, "Abendplan"), "session panel lists session notes")

	# scene panel: every tab builds
	view.open({"scene_id": a["id"]})
	await frames()
	var panel := view.detail_panel() as SceneDetailPanel
	check(panel != null, "open({scene_id}) shows the scene")
	eq(view.selection(), CampaignView.meta_for("scene", a), "scene selection meta")
	if panel != null:
		var tabs: TabContainer = find_all(panel, TabContainer)[0]
		eq(tabs.get_tab_count(), 6, "scene panel has six tabs")
		for n in tabs.get_tab_count():
			tabs.current_tab = n
			await frames(2)
		eq(view.scene_tab, 5, "last scene tab remembered")
		check(tabs.get_tab_title(SceneDetailPanel.TAB_HANDOUTS).contains("(2)"), "handout count in the tab title")
		check(tabs.get_tab_title(SceneDetailPanel.TAB_ENCOUNTER).contains("(4)"), "enemy count in the tab title")
		check(has_text(panel, "Map not found"), "dangling map id is explained")
		check(has_text(panel, "4 creatures"), "encounter summary")
		check(has_text(panel, "Low"), "encounter is rated against the party budget")
		var editors := find_all(panel, MarkdownEditor)
		var found_note := false
		for ed: MarkdownEditor in editors:
			if ed.text.contains("Zwei Goblins fliehen."):
				found_note = true
		check(found_note, "primary scene note is loaded into the inline editor")

	# autosave + immediate tree mirroring
	a["title"] = "Goblin-Hinterhalt"
	view.touch("scene", a)
	check(view.has_pending(), "edit waits for the debounced autosave")
	view.refresh_now()
	eq(view.tree().get_selected().get_text(0), "Goblin-Hinterhalt", "tree mirrors the edit before it is saved")
	var on_disk: Dictionary = Store.read_json(Campaigns.scene_dir(a).path_join("scene.json"), {})
	eq(on_disk.get("title", ""), "Hinterhalt", "not written yet")
	view.flush()
	on_disk = Store.read_json(Campaigns.scene_dir(a).path_join("scene.json"), {})
	eq(on_disk.get("title", ""), "Goblin-Hinterhalt", "flush writes the edit")
	check(not view.has_pending(), "nothing pending after flush")
	check(is_instance_valid(panel) and view.detail_panel() == panel, "own save does not rebuild the panel")
	a["description"] = "Tote Pferde auf dem Weg."
	view.touch("scene", a)
	await get_tree().create_timer(CampaignView.SAVE_DELAY + 0.4).timeout
	on_disk = Store.read_json(Campaigns.scene_dir(a).path_join("scene.json"), {})
	eq(on_disk.get("description", ""), "Tote Pferde auf dem Weg.", "debounced autosave fires on its own")

	# external change reaches the open panel
	a["status"] = "done"
	Campaigns.save_scene(a)
	view.refresh_now()
	await frames()
	check(has_text(view.detail_panel(), "Played"), "external status change shows in the open panel")

	# rename / context menus
	check(view.apply_rename(CampaignView.meta_for("session", s2), "Ankunft"), "rename session")
	view.refresh_now()
	eq(view.tree().meta_of(CampaignTree.key_of("session", str(s2["id"]))).get("session_id", ""), s2["id"], "session item present")
	check(not view.apply_rename(CampaignView.meta_for("session", s2), "  "), "empty rename rejected")
	for kind_doc: Array in [["campaign", c], ["session", s1], ["scene", a]]:
		var items := view.menu_items(CampaignView.meta_for(kind_doc[0], kind_doc[1]))
		check(items.size() >= 5, "context menu for " + str(kind_doc[0]))
		for it: Variant in items:
			if it != null:
				check(UI.has_icon(str(it[1])), "menu icon exists: " + str(it[1]))
				check((it[2] as Callable).is_valid(), "menu action valid: " + str(it[0]))

	# reorder / drag & drop
	check(view.shift_scene(b, -1), "shift scene up through the view")
	eq(view.tree().child_keys(CampaignTree.key_of("session", str(s1["id"]))), [CampaignTree.key_of("scene", str(b["id"])), CampaignTree.key_of("scene", str(a["id"]))], "tree order follows the reorder")
	check(view.drop(CampaignView.meta_for("scene", a), CampaignView.meta_for("session", s2), 0), "drop scene on another session")
	eq(a["session_id"], s2["id"], "scene moved by drop")
	eq(view.selection().get("session_id", ""), s2["id"], "selection follows the moved scene")
	check(view.detail_panel() == panel, "moving the open scene keeps its panel")
	check(view.drop(CampaignView.meta_for("scene", a), CampaignView.meta_for("scene", x), -1), "drop scene before another scene")
	eq(view.tree().child_keys(CampaignTree.key_of("session", str(s2["id"]))), [CampaignTree.key_of("scene", str(a["id"])), CampaignTree.key_of("scene", str(x["id"]))], "dropped before target")
	check(not view.drop(CampaignView.meta_for("scene", a), CampaignView.meta_for("campaign", c), 0), "drop on a campaign is refused")
	check(view.move_scene_to(a, str(s1["id"])), "move scene back through the move dialog action")
	check(view.drop(CampaignView.meta_for("session", s2), CampaignView.meta_for("session", s1), -1), "drop session before another session")
	eq(Store.i(s2["number"]), 1, "sessions renumbered after drop")

	# duplicate
	var copy := view.duplicate_item(CampaignView.meta_for("scene", a))
	await frames()
	check(not copy.is_empty() and copy["id"] != a["id"], "duplicate scene through the view")
	eq(view.selection().get("scene_id", ""), copy.get("id", ""), "copy is selected")
	var s_copy := view.duplicate_item(CampaignView.meta_for("session", s1))
	await frames()
	check(view.detail_panel() is SessionDetailPanel, "session copy opens")
	eq(Campaigns.list_scenes(str(c["id"]), str(s_copy["id"])).size(), Campaigns.list_scenes(str(c["id"]), str(s1["id"])).size(), "session copy has all scenes")

	# search / filter
	view.tree().filter_text = "phandalin"
	view.tree().rebuild()
	eq(view.tree().item_count(), 4, "search shows the match with its parents (world too)")
	view.tree().filter_text = ""
	view.tree().hide_done = true
	view.tree().rebuild()
	check(not view.tree().has_key(CampaignTree.key_of("scene", str(a["id"]))), "done scenes can be hidden")
	view.tree().hide_done = false
	view.tree().rebuild()

	# session flow
	view.select_session(str(c["id"]), str(s1["id"]))
	var started := view.start_session(s1)
	eq(s1["status"], "running", "start_session sets the session running")
	check(not started.is_empty() and started["status"] == "active", "first unplayed scene is started")
	view.finish_session(s1)
	eq(s1["status"], "done", "finish_session closes the session")
	await frames()

	# delete: selection falls back to the parent
	view.select_scene(x)
	await frames()
	check(view.apply_delete(CampaignView.meta_for("scene", x)), "delete scene")
	await frames()
	eq(view.selection().get("kind", ""), "session", "after deleting a scene its session is selected")
	eq(view.selection().get("session_id", ""), s2["id"], "parent session selected")
	check(view.apply_delete(CampaignView.meta_for("session", s2)), "delete session")
	await frames()
	eq(view.selection().get("kind", ""), "campaign", "after deleting a session the campaign is selected")
	check(not DirAccess.dir_exists_absolute(Campaigns.session_dir(str(c["id"]), str(s2["id"]))), "session folder trashed")

	# a deleted document must not be resurrected by a late autosave
	view.select_scene(b)
	b["title"] = "Geist"
	view.touch("scene", b)
	var b_dir := Campaigns.scene_dir(b)
	CampaignOps.delete_scene(b)
	view.flush()
	check(not FileAccess.file_exists(b_dir.path_join("scene.json")), "pending edit of a deleted scene is dropped")
	view.refresh_now()
	await frames()
	view.queue_free()
	await frames()


func _test_restore_and_open() -> void:
	var c: Dictionary = Campaigns.list_campaigns()[0]
	var s: Dictionary = Campaigns.list_sessions(str(c["id"]))[0]
	var sc: Dictionary = Campaigns.list_scenes(str(c["id"]), str(s["id"]))[0]
	var view := make_view()
	check(view.select_scene(sc), "select scene")
	eq(view.selection().get("scene_id", ""), sc["id"], "programmatic selection is not overridden by the tree")
	view.flush()
	view.queue_free()
	await frames()
	# a new view instance restores the remembered selection
	view = make_view()
	await frames()
	eq(view.selection().get("scene_id", ""), sc["id"], "selection is remembered between visits")
	check(view.detail_panel() is SceneDetailPanel, "restored scene panel")
	view.open({})
	eq(view.selection().get("scene_id", ""), sc["id"], "open({}) keeps the selection")
	view.open({"campaign_id": c["id"]})
	await frames()
	check(view.detail_panel() is CampaignDetailPanel, "open({campaign_id})")
	view.open({"campaign_id": c["id"], "session_id": s["id"]})
	await frames()
	check(view.detail_panel() is SessionDetailPanel, "open({campaign_id, session_id})")
	# workspace reload replaces the cached documents: the panel reopens on the fresh instance
	Campaigns.reload()
	view.refresh_now()
	await frames()
	var panel := view.detail_panel()
	check(panel is SessionDetailPanel and is_same(panel.doc, Campaigns.get_session(str(c["id"]), str(s["id"]))), "panel follows a reload of the data layer")
	# hidden view applies queued changes when it becomes visible again
	view.visible = false
	var other := CampaignOps.create_campaign("Später")
	await frames()
	check(not view.tree().has_key(CampaignTree.key_of("campaign", str(other["id"]))), "hidden view does not refresh")
	view.visible = true
	await get_tree().create_timer(0.3).timeout
	check(view.tree().has_key(CampaignTree.key_of("campaign", str(other["id"]))), "refresh happens when the view is shown again")
	view.queue_free()
	await frames()


## Real library data: a linked map shows with its name and follows Library.item_changed.
func _test_library_links() -> void:
	if Library.has_method("wait_idle"):
		await Library.call("wait_idle")
	var item: Dictionary = Library.create_item("map", "Testkarte", {"doc": Model.map("Testkarte")})
	if item.is_empty():
		print("campaign_view_test: library cannot create items yet - link test skipped")
		return
	var c := CampaignOps.create_campaign("Bibliothek")
	var s := CampaignOps.create_session(str(c["id"]))
	var sc := CampaignOps.create_scene(str(c["id"]), str(s["id"]), "Mit Karte")
	sc["map_id"] = item["id"]
	Campaigns.save_scene(sc)
	var view := make_view()
	view.scene_tab = SceneDetailPanel.TAB_MAP
	view.select_scene(sc)
	await frames(4)
	var panel := view.detail_panel()
	check(panel.uses_item(str(item["id"])), "scene panel knows its library items")
	check(has_text(panel, "Testkarte"), "linked map is shown by name")
	# wave 12 (overlay): "Open in map editor" became "Edit for this scene" (scene editor) + "Edit the map itself (…)"
	check(has_text(panel, "Edit for this scene"), "linked map can be opened in the scene editor")
	check(has_text(panel, "Edit the map itself (affects 1 scene)"), "linked map file can be opened itself")
	item["name"] = "Umbenannte Karte"
	Library.save_item(item)
	await get_tree().create_timer(0.4).timeout
	check(has_text(view.detail_panel(), "Umbenannte Karte"), "panel follows Library.item_changed")
	view.select_session(str(c["id"]), str(s["id"]))
	await frames(4)
	check(has_text(view.detail_panel(), "Map: Umbenannte Karte"), "scene card names the map")
	view.queue_free()
	await frames()
