extends Node
## Wave 5 campaign tests: scene note merge vs. sync (finding 1), animated tree folding (finding 3),
## random encounter / table roll / enemy drop / undo (request 5), scene audio editor with several
## ambience layers and soundboard pads (requests 6 + 7), German catalog.
## Run: tools/godot.sh -s res://tools/test.gd -- res://tests/campaign_wave5_test.gd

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


func wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func make_view() -> CampaignView:
	var view: CampaignView = (load("res://campaign/campaign_view.gd") as GDScript).new()
	view.size = Vector2(1400, 900)
	get_tree().root.add_child(view)
	return view


func run() -> void:
	await Library.wait_idle()
	for c in Campaigns.list_campaigns():
		Campaigns.delete_campaign(str(c["id"]))
	App.set_setting(CampaignView.SETTING_SELECTION, {})
	_test_merge3()
	await _test_scene_note_sync()
	await _test_tree_fold()
	await _test_encounter()
	await _test_audio()
	_test_i18n()
	print("campaign_wave5_test: %d failure(s)" % failures)

# ---------------------------------------------------------------- merge

func _test_merge3() -> void:
	var base := "a\nb\nc\nd"
	eq(CampaignOps.merge3(base, base, base), {"ok": true, "text": base}, "merge: nothing changed")
	eq(CampaignOps.merge3(base, "a\nb\nc\nd\nlocal", base)["text"], "a\nb\nc\nd\nlocal", "merge: only local changed")
	eq(CampaignOps.merge3(base, base, "remote\na\nb\nc\nd")["text"], "remote\na\nb\nc\nd", "merge: only remote changed")
	var m := CampaignOps.merge3(base, "a\nB local\nc\nd", "a\nb\nc\nd\nPHONE")
	check(bool(m["ok"]), "merge: disjoint edits merge")
	eq(m["text"], "a\nB local\nc\nd\nPHONE", "merge: both edits kept")
	m = CampaignOps.merge3(base, "a\nb\nX\nd", "a\nb\nY\nd")
	check(not bool(m["ok"]), "merge: same line changed differently = conflict")
	eq(m["text"], "a\nb\nX\nd", "merge: conflict keeps the local text")
	m = CampaignOps.merge3(base, "a\nb\nsame\nd", "a\nb\nsame\nd")
	check(bool(m["ok"]) and m["text"] == "a\nb\nsame\nd", "merge: identical change on both sides")
	m = CampaignOps.merge3("", "typed", "PHONE")
	check(not bool(m["ok"]), "merge: both wrote into an empty note = conflict")
	m = CampaignOps.merge3("line 1\nline 2", "line 0\nline 1\nline 2", "line 1\nline 2 changed")
	eq(m["text"], "line 0\nline 1\nline 2 changed", "merge: insert at top + change below")

# ---------------------------------------------------------------- scene note vs. sync

func _external_edit(id: String, add: String) -> void:
	# what a sync pull does: rewrite the file on disk, then Notes.rescan()
	var path := str(Notes.get_note(id)["path"])
	var txt := FileAccess.get_file_as_string(path)
	var fa := FileAccess.open(path, FileAccess.WRITE)
	fa.store_string(txt.strip_edges(false, true) + "\n" + add + "\n")
	fa.close()
	Notes.rescan()


func _test_scene_note_sync() -> void:
	var c := Campaigns.create_campaign("Note sync")
	var s := Campaigns.create_session(c["id"], "S")
	var sc := Campaigns.create_scene(c["id"], s["id"], "Scene")
	var view := make_view()
	view.open({"scene_id": sc["id"]})
	await frames()
	var panel := view.detail_panel() as SceneDetailPanel
	check(panel != null, "note: scene panel open")
	if panel == null:
		view.queue_free()
		return
	var ed: MarkdownEditor = panel.get("_note_ed")
	panel.call("_go_tab", SceneDetailPanel.TAB_NOTES)
	await frames()
	# Markdown source view with the caret inside (the review's case B)
	ed.set_view("markdown")
	ed.focus_editor()
	await frames()
	ed.text = "GM secret line"
	panel.call("_on_primary_note_changed", ed.text)
	var id := str(CampaignOps.primary_scene_note(str(sc["id"])).get("id", ""))
	check(not id.is_empty(), "note: scene note created")
	check(CampaignUi.text_focus_inside(ed), "note: caret is in the Markdown view")
	await wait(1.1)                      # mtime resolution is 1 s
	_external_edit(id, "PHONE EDIT")
	view.refresh_now()
	await frames()
	check(ed.text.contains("PHONE EDIT"), "note: pulled text shown although the caret is inside (no local edits)")
	ed.text = ed.text + " +typed"
	panel.call("_on_primary_note_changed", ed.text)
	var body := str(Notes.get_note(id)["body"])
	check(body.contains("PHONE EDIT") and body.contains("+typed"), "note: typing after the pull keeps the pulled line (%s)" % body.c_escape())

	# both sides changed (different lines): merged on the next save
	await wait(1.1)
	ed.text = "LOCAL TOP\n" + ed.text      # typed, not yet saved
	_external_edit(id, "SECOND PHONE EDIT")
	panel.call("_on_primary_note_changed", ed.text)
	body = str(Notes.get_note(id)["body"])
	check(body.contains("LOCAL TOP") and body.contains("SECOND PHONE EDIT") and body.contains("PHONE EDIT"), "note: local and remote edits merged on save (%s)" % body.c_escape())
	check(ed.text.contains("SECOND PHONE EDIT"), "note: editor shows the merged text")

	# both sides changed (also via the refresh path, while typing): merged without a save first
	await wait(1.1)
	ed.text = ed.text + "\nLOCAL BOTTOM"
	_external_edit(id, "")
	var path := str(Notes.get_note(id)["path"])
	var raw := FileAccess.get_file_as_string(path).replace("LOCAL TOP", "LOCAL TOP (edited on phone)")
	var fa := FileAccess.open(path, FileAccess.WRITE)
	fa.store_string(raw)
	fa.close()
	Notes.rescan()
	view.refresh_now()
	await frames()
	check(ed.text.contains("LOCAL BOTTOM") and ed.text.contains("(edited on phone)"), "note: refresh merges a remote change into unsaved typing")

	# real conflict: the same line changed on both sides -> local kept, remote kept as conflict copy
	await wait(1.1)
	var before := Notes.list_notes(str(c["id"])).size()
	ed.text = ed.text.replace("GM secret line", "GM secret line (laptop)")
	path = str(Notes.get_note(id)["path"])
	raw = FileAccess.get_file_as_string(path).replace("GM secret line", "GM secret line (phone)")
	fa = FileAccess.open(path, FileAccess.WRITE)
	fa.store_string(raw)
	fa.close()
	Notes.rescan()
	panel.call("_on_primary_note_changed", ed.text)
	body = str(Notes.get_note(id)["body"])
	check(body.contains("(laptop)") and not body.contains("(phone)"), "note: conflict keeps the local text in the scene note")
	eq(Notes.list_notes(str(c["id"])).size(), before + 1, "note: conflict copy created")
	var copy_found := false
	for e in Notes.notes_for_scene(str(sc["id"])):
		if str(e["id"]) != id and str(Notes.get_note(str(e["id"])).get("body", "")).contains("(phone)"):
			copy_found = true
	check(copy_found, "note: the conflict copy holds the other version and is linked to the scene")
	eq(str(CampaignOps.primary_scene_note(str(sc["id"]))["id"]), id, "note: the scene note stays the primary note")
	get_viewport().gui_release_focus()
	view.queue_free()
	await frames()

# ---------------------------------------------------------------- tree folding

func _test_tree_fold() -> void:
	var c := Campaigns.create_campaign("Fold")
	var s := Campaigns.create_session(c["id"], "S1")
	for t in ["A", "B", "C"]:
		Campaigns.create_scene(c["id"], s["id"], t)
	var view := make_view()
	view.open({"session_id": s["id"], "campaign_id": c["id"]})
	await frames()
	var tree := view.tree()
	tree.animate_folds = true
	var key := CampaignTree.key_of("session", str(s["id"]))
	var item: TreeItem = tree.get("_items")[key]
	item.collapsed = false
	await frames()
	item.collapsed = true                       # user collapses
	check(tree.is_folding(), "fold: collapse animates")
	check(not item.collapsed, "fold: rows stay open while they disappear")
	await wait(0.4)
	check(not tree.is_folding(), "fold: collapse animation ends")
	check(item.collapsed, "fold: collapsed at the end")
	for k in item.get_children():
		check(k.visible, "fold: rows visible again after collapsing (Tree hides them itself)")
	item.collapsed = false                      # user expands
	check(tree.is_folding(), "fold: expand animates")
	var hidden := 0
	for k in item.get_children():
		hidden += 0 if k.visible else 1
	eq(hidden, 3, "fold: rows start hidden when expanding")
	await wait(0.08)
	var shown := 0
	for k in item.get_children():
		shown += 1 if k.visible else 0
	check(shown >= 1, "fold: rows appear one after another (%d of 3 after 80 ms)" % shown)
	await wait(0.4)
	for k in item.get_children():
		check(k.visible, "fold: all rows visible after expanding")
	# a rebuild in the middle of an animation finishes it
	item.collapsed = true
	view.refresh_now()
	tree.rebuild()
	check(not tree.is_folding() and item.collapsed, "fold: rebuild completes a running collapse")
	view.queue_free()
	await frames()

# ---------------------------------------------------------------- encounter

func _test_encounter() -> void:
	var c := Campaigns.create_campaign("Enc")
	var s := Campaigns.create_session(c["id"], "S")
	var sc := Campaigns.create_scene(c["id"], s["id"], "Ambush")
	var view := make_view()
	view.open({"scene_id": sc["id"]})
	await frames()
	var panel := view.detail_panel() as SceneDetailPanel
	if panel == null:
		check(false, "enc: scene panel")
		view.queue_free()
		return
	var doc: Dictionary = panel.doc
	var wolf := EnemyDB.create_custom("Test wolf")
	check(not wolf.is_empty(), "enc: custom enemy created")
	var drag := EnemyDB.drag_data(EnemyDB.record("lib:" + str(wolf["id"])))
	eq(str(drag.get("type", "")), "dmc_enemy", "enc: drag payload type")
	check(SceneDetailPanel.can_drop_enemy(drag), "enc: dmc_enemy accepted")
	check(not SceneDetailPanel.can_drop_enemy({"type": "library_item", "kind": "sound", "id": "x"}), "enc: sounds refused")
	check(SceneDetailPanel.can_drop_enemy({"type": "library_item", "kind": "creature", "id": "x"}), "enc: library creatures accepted")
	check(panel.drop_enemy(drag), "enc: drop adds")
	eq((doc["encounter"] as Array).size(), 1, "enc: one row after the drop")
	eq(str(doc["encounter"][0]["creature_id"]), str(wolf["id"]), "enc: row linked to the custom enemy")
	panel.drop_enemy(drag)
	await frames()
	eq((doc["encounter"] as Array).size(), 1, "enc: dropping the same enemy again ...")
	eq(int(doc["encounter"][0]["count"]), 2, "enc: ... raises its count")
	check(panel.undo_encounter(), "enc: undo")
	await frames()
	eq(int(doc["encounter"][0]["count"]), 1, "enc: undo restores the count")

	# random encounter result (what EncounterDialog hands back) appended as one undo step
	var gen := EncounterGen.generate({"party_level": 3, "party_size": 4, "seed": 7, "pool": [EnemyDB.record("lib:" + str(wolf["id"]))], "cr_min": 0.0})
	var entries := EncounterGen.to_entries(gen)
	check(not entries.is_empty(), "enc: generator produced entries")
	panel.append_entries(entries)
	await frames()
	eq((doc["encounter"] as Array).size(), 1 + entries.size(), "enc: generated rows appended")
	check(panel.undo_encounter(), "enc: undo the random encounter")
	await frames()
	eq((doc["encounter"] as Array).size(), 1, "enc: the whole random encounter undone in one step")
	panel.call("_remove_entry", doc["encounter"][0])
	await frames()
	eq((doc["encounter"] as Array).size(), 0, "enc: row removed")
	panel.undo_encounter()
	await frames()
	eq((doc["encounter"] as Array).size(), 1, "enc: removal undone")

	# encounter table roll
	var t := EncounterTables.create("Road", "Forest")
	var r1 := Model.encounter_table_row("enemies")
	r1["weight"] = 10
	r1["enemies"] = [{"ref": "lib:" + str(wolf["id"]), "name": "Test wolf", "qty": "2"}]
	var r2 := Model.encounter_table_row("text")
	r2["weight"] = 10
	r2["text"] = "A merchant caravan"
	t["rows"] = [r1, r2]
	EncounterTables.save(t)
	var rows := CampaignTableRoll.menu_rows()
	check(rows.size() >= 1 and str(rows[0][0]).contains("Road") and str(rows[0][0]).contains("d20"), "roll: menu row with region, name and die (%s)" % str(rows))
	var res := EncounterGen.roll_table(t, {"face": 3})
	var re := CampaignTableRoll.entries(res)
	eq(re.size(), 1, "roll: enemy row gives one entry")
	eq(int(re[0]["count"]) if not re.is_empty() else 0, 2, "roll: quantity rolled")
	check(CampaignTableRoll.summary(res).contains("2 × Test wolf"), "roll: summary (%s)" % CampaignTableRoll.summary(res))
	var res2 := EncounterGen.roll_table(t, {"face": 15})
	check(CampaignTableRoll.entries(res2).is_empty(), "roll: text row adds nothing")
	check(CampaignTableRoll.summary(res2).contains("merchant"), "roll: text row summary")
	var box := VBoxContainer.new()
	CampaignTableRoll.fill(box, res, t)
	check(box.get_child_count() >= 3, "roll: result view built")
	box.free()
	var dlg := panel.roll_table(str(t["id"]))
	check(dlg != null, "roll: dialog opens")
	if dlg != null:
		dlg.get_ok_button().emit_signal("pressed")
		await frames()
		check(EncounterMath.total_count(doc["encounter"]) >= 1, "roll: dialog OK path does not break the list")
	view.flush()
	var saved := Campaigns.get_scene(str(c["id"]), str(s["id"]), str(sc["id"]))
	check((saved["encounter"] as Array).size() >= 1, "enc: encounter saved")
	view.queue_free()
	await frames()

# ---------------------------------------------------------------- audio

func _test_audio() -> void:
	var c := Campaigns.create_campaign("Audio")
	var s := Campaigns.create_session(c["id"], "S")
	var sc := Campaigns.create_scene(c["id"], s["id"], "Storm")
	var music := Library.create_item("sound", "Battle theme", {"category": "music"})
	var rain := Library.create_item("sound", "Rain", {"category": "ambience"})
	var fire := Library.create_item("sound", "Campfire", {"category": "ambience"})
	var thunder := Library.create_item("sound", "Thunder", {"category": "sfx"})
	var door := Library.create_item("sound", "Door", {"category": "sfx"})
	var view := make_view()
	view.open({"scene_id": sc["id"]})
	await frames()
	var panel := view.detail_panel() as SceneDetailPanel
	if panel == null:
		check(false, "audio: scene panel")
		view.queue_free()
		return
	var doc: Dictionary = panel.doc
	var ed := panel.audio_editor()
	check(ed != null, "audio: editor present")
	check(ed.add_sound("music", str(music["id"])), "audio: music added")
	check(not ed.add_sound("music", str(music["id"])), "audio: duplicate music refused")
	check(ed.add_sound("ambience", str(rain["id"])), "audio: layer 1")
	check(ed.add_sound("ambience", str(fire["id"])), "audio: layer 2")
	check(ed.add_sound("ambience", str(thunder["id"])), "audio: layer 3")
	check(not ed.add_sound("ambience", str(rain["id"])), "audio: duplicate layer refused")
	check(ed.add_sound("soundboard", str(door["id"])), "audio: pad 1")
	check(ed.add_sound("soundboard", str(thunder["id"])), "audio: pad 2")
	await frames()
	eq((doc["ambience"] as Array).size(), 3, "audio: three simultaneous layers")
	eq(SceneAudioEditor.sound_count(doc), 6, "audio: sound count over all sections")
	check(SceneAudioEditor.uses(doc, str(fire["id"])) and SceneAudioEditor.uses(doc, str(door["id"])), "audio: uses() sees layers and pads")
	check(panel.uses_item(str(fire["id"])), "audio: panel refreshes on library changes of a layer sound")
	ed.set_layer_volume(1, 0.35)
	ed.set_layer_enabled(2, false)
	ed.set_layer_random(2, true)
	ed.set_layer_interval(2, 30.0, -1.0)
	ed.set_layer_interval(2, -1.0, 10.0)       # max below min pulls min down
	eq(float(doc["ambience"][1]["volume"]), 0.35, "audio: layer volume")
	eq(bool(doc["ambience"][2]["enabled"]), false, "audio: layer off")
	eq(bool(doc["ambience"][2]["random"]), true, "audio: layer random")
	eq(float(doc["ambience"][2]["interval_min"]), 10.0, "audio: interval kept consistent")
	await frames()
	var layer_panels := 0
	for p in (ed.get("_layer_box") as Node).get_children():
		if p.has_meta("layer_index"):
			layer_panels += 1
	eq(layer_panels, 3, "audio: one row per layer")
	eq((ed.get("_pad_box") as Node).get_child_count(), 2, "audio: two pads")
	var menu := ed.pad_menu(1)
	check(menu.size() >= 4, "audio: pad menu")
	ed.set_pad_mode(str(door["id"]), "loop")
	eq(AudioBoard.pad_mode(str(door["id"])), "loop", "audio: pad mode stored")
	ed.set_pad_mode(str(door["id"]), "oneshot")
	# an old playlist with an ambience sound in it: move it to the layers
	(doc["playlist"] as Array).append(str(rain["id"]))
	(doc["ambience"] as Array).remove_at(0)
	ed.refresh()
	ed.move_from_playlist(1, "ambience")
	eq((doc["playlist"] as Array).size(), 1, "audio: moved out of the playlist")
	check(SceneAudioEditor.uses(doc, str(rain["id"])) and str(doc["ambience"][-1]["asset_id"]) == str(rain["id"]), "audio: moved into the layers")
	eq(SceneAudioEditor.drop_id({"type": "library_item", "kind": "sound", "id": "abc"}), "abc", "audio: library sound drop accepted")
	eq(SceneAudioEditor.drop_id({"type": "library_item", "kind": "image", "id": "abc"}), "", "audio: images refused")
	ed.toggle_mix()
	check(ed.is_mixing(), "audio: mix preview starts with enabled layers")
	panel.call("_go_tab", SceneDetailPanel.TAB_NOTES)
	await frames()
	check(not ed.is_mixing(), "audio: leaving the tab stops the preview")
	view.flush()
	var saved := Campaigns.get_scene(str(c["id"]), str(s["id"]), str(sc["id"]))
	var on_disk: Variant = Store.read_json(Campaigns.scene_dir(saved).path_join("scene.json"))
	check(on_disk is Dictionary and ((on_disk as Dictionary).get("ambience", []) as Array).size() == 3, "audio: layers saved")
	check(on_disk is Dictionary and ((on_disk as Dictionary).get("soundboard", []) as Array).size() == 2, "audio: pads saved")
	view.queue_free()
	await frames()

# ---------------------------------------------------------------- i18n

func _test_i18n() -> void:
	var keys := ["Random encounter …", "Roll on table …", "Undo", "Ambience layers", "Soundboard", "Preview mix", "Add layer", "Add pad",
		"Rolled on a d%d", "Add to encounter", "Roll again", "%s (conflict %s)", "Not music", "Random", "Every"]
	I18n.setup("de")
	eq(I18n.missing("de", PackedStringArray(keys)), PackedStringArray(), "i18n: new keys translated")
	eq(I18n.t("Ambience layers"), "Atmosphäre-Spuren", "i18n: German label (levels-fix R2-2: Ebene = map level only)")
	I18n.setup("en")
