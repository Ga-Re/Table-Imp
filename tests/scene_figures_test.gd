extends Node
## Figures of the scene editor (package P4): SceneFigures (token factories, encounter sync, challenge, people), the
## figure operations (SeFigureOps), the tools Line-up / Enemies / NPC / Start points, drops — headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/scene_figures_test.gd
## A  placing enemies: count, group (new / existing), names numbered on, HP average / rolled, hidden; one undo step
##    with the encounter (undo / redo)
## B  encounter sync: one entry per (group, type), "Not placed yet", place_entry, removing lowers the count, moving to
##    another group relinks the entry
## C  a saved group of the bestiary placed as a whole (a new group, one figure per type)
## D  "?" figures, then their type is set (props "Set type", encounter entry follows)
## E  NPCs from the wiki world: place ordering (Atlas place npc_ids, "lives in" the place or a place inside it), search,
##    placing (once per scene), attitude override, group, replace a nameless figure
## F  "New NPC …": a wiki page in the world with the scene's place, then placed
## G  start points + party order (add / move / reorder / remove, party preview order), the start tool's clicks
## H  drops on the map: dmc_enemy, library creature, dmc_npc, a figure that is not placed yet
## I  challenge before → after (EncounterMath, 4 × level 3)
## J  the tool panels (line-up groups / not placed / group settings, enemies with the bestiary + ghosts + click / ⇧ click /
##    Esc, NPC lists, start list) and the props extensions (group change, "Set type …")
## K  P8 review: cut + paste of an enemy keeps it counted (entry made again, one undo step), a figure pasted from another
##    scene loses its unknown group; moving figures into a visible group shows them; removing a group / an area removes
##    the trigger parts that point at it (same undo step); the Enemies tool's "left" count follows undo; XP numbers in
##    the language's format, "1 figure"; group visibility / removal on every level; every panel fits the smallest
##    window's right panel (300 px)

var failures := 0
var checks := 0
var ed: SceneEditorView


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(MapOverlay.same(a, b), "%s (got %s, want %s)" % [msg, str(a), str(b)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _creature(name: String, cr: String, hp: int, ac: int, dice: String, size: String = "Medium") -> String:
	var it := EnemyDB.create_custom(name)
	var id := str(it.get("id", ""))
	var doc := EnemyDB.creature_doc("lib:" + id)
	doc["name"] = name
	doc["cr"] = cr
	doc["xp"] = EnemyDB.cr_xp(cr)
	doc["hp"] = hp
	doc["ac"] = ac
	doc["hit_dice"] = dice
	doc["size"] = size
	EnemyDB.save_custom(id, doc)
	return "lib:" + id


func _names(ids: Array) -> Array:
	return ids.map(func(id: Variant) -> String: return str(ed.find("token", str(id)).get("name", "")))


func _enc() -> Array:
	return ed.record().get("encounter", [])


func _entry(gid: String, ref: String) -> Dictionary:
	return SceneFigures.entry_for(ed.record(), gid, ref)


func _panel_has(node_name: String) -> bool:
	return ed.panel.find_child(node_name, true, false) != null


func run() -> void:
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	# ---- fixture: map, campaign with world + party of 4 × level 3, a scene at an Atlas place, enemies, NPCs
	var doc := Model.map("Crossing", 2400, 1600)
	var mid := str(Library.create_item("map", "Crossing", {"doc": doc})["id"])
	var c := Campaigns.create_campaign("Curse")
	var cid := str(c["id"])
	var world := Wiki.world_of(cid)
	var wid := str(world.get("id", ""))
	check(not wid.is_empty(), "fixture: the campaign has a world")
	c = Campaigns.get_campaign(cid)
	var chars: Array = []
	for nm: String in ["Brom", "Lysa", "Kael", "Tamsin"]:
		var ch := Model.character(nm)
		ch["level"] = 3
		Campaigns.save_character(ch)
		chars.append(str(ch["id"]))
	c["character_ids"] = chars.duplicate()
	Campaigns.save_campaign(c)
	var se := Campaigns.create_session(cid, "Session 4")
	var sc := Campaigns.create_scene(cid, str(se["id"]), "Ambush at the bridge")
	sc["map_id"] = mid
	var place := Atlas.add_place(cid, "m1", Vector2(0.5, 0.5), "River crossing")
	sc["place_id"] = str(place.get("id", ""))
	Campaigns.save_scene(sc)
	var sid := str(sc["id"])
	var bandit := _creature("Bandit", "1/8", 11, 12, "2d8+2")
	var bdoc := EnemyDB.creature_doc(bandit)
	bdoc["actions"] = [{"name": "Scimitar", "kind": "action", "desc": "+3 to hit"}]
	bdoc["environments"] = ["grassland", "coastal"]
	EnemyDB.save_custom(EnemyDB.ref_id(bandit), bdoc)
	var captain := _creature("Bandit captain", "2", 65, 15, "10d8+20")
	var troll := _creature("Troll", "5", 94, 15, "9d10+45", "Large")
	await Library.wait_idle()
	SeBestiary.invalidate()
	check(not EnemyDB.record(bandit).is_empty() and str(EnemyDB.record(bandit).get("cr", "")) == "1/8", "fixture: bandit in the bestiary")
	# NPCs: Mira lives at the place, Joss is linked by the Atlas place, Ilwen lives in the mill (inside the place), Varrek elsewhere
	var mill := Wiki.create_page(wid, "place", "Mill")
	Wiki.set_field(mill, "located_in", ["[[River crossing]]"])
	var mira := NpcStore.create("Mira", {"world_id": wid, "campaign_ids": [cid], "occupation": "Ferrywoman", "attitude": "friendly", "location": "River crossing"})
	var joss := NpcStore.create("Old Joss", {"world_id": wid, "campaign_ids": [cid], "occupation": "Miller", "attitude": "neutral"})
	var ilwen := NpcStore.create("Sister Ilwen", {"world_id": wid, "campaign_ids": [cid], "occupation": "Priestess", "attitude": "friendly", "location": "Mill"})
	var varrek := NpcStore.create("Captain Varrek", {"world_id": wid, "campaign_ids": [cid], "occupation": "Bandit leader", "attitude": "hostile",
		"statblock": {"ref": captain, "name": "Bandit captain"}})
	var p2 := Atlas.get_place(cid, str(place["id"]))
	p2["npc_ids"] = [str(joss["id"])]
	Atlas.save(cid)
	App.set_setting("campaigns_selection", {"campaign_id": cid})

	ed = SceneEditorView.new()
	add_child(ed)
	await frames(3)
	ed.open({"scene_id": sid})
	await frames(2)
	check(ed.has_map() and ed.scene.active(), "fixture: the scene is open")
	var ops := ed.figures
	check(ops != null, "fixture: figure operations")
	var cell := ed.view.get_cell_px()

	# ---------------------------------------------------------------- A placing enemies
	var v0 := ed.hist.ur.get_version()
	var ids := ops.place_enemies(bandit, [Vector2(500, 500), Vector2(600, 500), Vector2(700, 500)],
		{"group_id": SeFigureOps.NEW_GROUP, "new_group": "Bandits at the bank"})
	eq(ids.size(), 3, "(A) three bandits placed")
	eq(_names(ids), ["Bandit 1", "Bandit 2", "Bandit 3"], "(A) names numbered")
	eq(ed.hist.ur.get_version(), v0 + 1, "(A) tokens + record = ONE undo step")
	var groups: Array = ed.record().get("groups", [])
	eq(groups.size(), 1, "(A) a new group")
	var g_bank := str((groups[0] as Dictionary)["id"])
	eq(str((groups[0] as Dictionary)["name"]), "Bandits at the bank", "(A) its name")
	var t1 := ed.find("token", ids[0])
	eq(str(t1.get("group_id", "")), g_bank, "(A) token group")
	eq([str(t1.get("kind", "")), int(t1.get("hp", 0)), int(t1.get("hp_max", 0)), int(t1.get("ac", 0)), str(t1.get("creature_id", ""))],
		["monster", 11, 11, 12, EnemyDB.ref_id(bandit)], "(A) kind, HP average, AC, creature link")
	check(not bool(t1.get("hidden", false)) and not bool(t1.get("hp_roll", false)), "(A) visible, HP not rolled")
	var e_bank := _entry(g_bank, bandit)
	check(not e_bank.is_empty() and int(e_bank.get("count", 0)) == 3, "(A) encounter entry (group, bandit) counts 3 (%s)" % str(e_bank))
	eq(str(t1.get("entry_id", "")), str(e_bank.get("id", "")), "(A) tokens link the entry")
	var ids2 := ops.place_enemies(bandit, [Vector2(800, 500), Vector2(900, 500)], {"group_id": g_bank, "hp_roll": true, "hidden": true})
	eq(_names(ids2), ["Bandit 4", "Bandit 5"], "(A) names continue the scene's numbers")
	var t4 := ed.find("token", ids2[0])
	check(bool(t4.get("hp_roll", false)) and bool(t4.get("hidden", false)), "(A) HP rolled at the start + hidden until a trigger")
	eq(int(_entry(g_bank, bandit).get("count", 0)), 5, "(A) the same entry counts 5")
	eq(_enc().size(), 1, "(A) still one entry")
	var ids3 := ops.place_enemies(bandit, [Vector2(500, 800)], {"base_name": "Scout"})
	eq(_names(ids3), ["Scout 1"], "(A) own base name")
	check(str(ed.find("token", ids3[0]).get("group_id", "")).is_empty(), "(A) no group")
	eq(int(_entry("", bandit).get("count", 0)), 1, "(A) a separate entry for (no group, bandit)")
	ed.undo()
	check(ed.find("token", ids3[0]).is_empty() and _entry("", bandit).is_empty(), "(A) undo removes the token AND its entry")
	ed.redo()
	check(not ed.find("token", ids3[0]).is_empty() and int(_entry("", bandit).get("count", 0)) == 1, "(A) redo brings both back")
	var troll_ids := ops.place_enemies(troll, [Vector2(1200, 500)], {"group_id": g_bank})
	eq(float(ed.find("token", troll_ids[0]).get("size", 0.0)), 2.0, "(A) a large creature takes 2 cells")

	# ---------------------------------------------------------------- B encounter sync
	var e_wolf := EnemyDB.encounter_entry(bandit, 3)
	e_wolf["name"] = "Hound"
	e_wolf["group_id"] = g_bank
	ed.edit_record("Add entry", func(r: Dictionary) -> void: (r["encounter"] as Array).append(e_wolf))   # like the scene page
	var np := SceneFigures.not_placed(ed.record(), ops.tokens())
	check(np.any(func(x: Dictionary) -> bool: return str((x["entry"] as Dictionary)["id"]) == str(e_wolf["id"]) and int(x["missing"]) == 3), "(B) not placed yet: 3 hounds")
	var hid := ops.place_entry(str(e_wolf["id"]), Vector2(500, 1000))
	check(not hid.is_empty() and str(ed.find("token", hid).get("entry_id", "")) == str(e_wolf["id"]), "(B) place one that is not placed yet")
	eq(str(ed.find("token", hid).get("name", "")), "Hound 1", "(B) its name")
	eq(int(SceneFigures.find_entry(ed.record(), str(e_wolf["id"])).get("count", 0)), 3, "(B) the entry still counts 3")
	np = SceneFigures.not_placed(ed.record(), ops.tokens())
	check(np.any(func(x: Dictionary) -> bool: return str((x["entry"] as Dictionary)["id"]) == str(e_wolf["id"]) and int(x["missing"]) == 2), "(B) 2 left to place")
	var vr := ed.hist.ur.get_version()
	ed.remove_items("Remove", [{"kind": "token", "id": ids2[1]}])
	eq(int(_entry(g_bank, bandit).get("count", 0)), 4, "(B) removing a bandit lowers its entry")
	eq(ed.hist.ur.get_version(), vr + 1, "(B) one undo step")
	ed.undo()
	check(not ed.find("token", ids2[1]).is_empty() and int(_entry(g_bank, bandit).get("count", 0)) == 5, "(B) undo: token + count back")
	var g_reinf := ops.add_group("Reinforcements")
	check(not g_reinf.is_empty(), "(B) a second group")
	ops.set_group([ids2[0], ids2[1]], g_reinf)
	eq(int(_entry(g_bank, bandit).get("count", 0)), 3, "(B) moving two bandits: the old entry counts 3")
	eq(int(_entry(g_reinf, bandit).get("count", 0)), 2, "(B) … the new (group, bandit) entry counts 2")
	eq(str(ed.find("token", ids2[0]).get("entry_id", "")), str(_entry(g_reinf, bandit).get("id", "")), "(B) the token links the new entry")

	# ---------------------------------------------------------------- C saved group
	var sg := EnemyDB.create_group("Bandit gang")
	EnemyDB.set_in_group(str(sg["id"]), bandit, true)
	EnemyDB.set_in_group(str(sg["id"]), captain, true)
	var n_groups := (ed.record()["groups"] as Array).size()
	var pk := ops.place_saved_group(str(sg["id"]), Vector2(1500, 900))
	eq(pk.size(), 2, "(C) one figure per type")
	eq((ed.record()["groups"] as Array).size(), n_groups + 1, "(C) as a new group")
	var g_gang := str(ed.find("token", pk[0]).get("group_id", ""))
	eq(str(SceneFigures.group(ed.record(), g_gang).get("name", "")), "Bandit gang", "(C) named after the saved group")
	check(int(_entry(g_gang, bandit).get("count", 0)) == 1 and int(_entry(g_gang, captain).get("count", 0)) == 1, "(C) entries of the new group")

	# ---------------------------------------------------------------- D ? figures, then the type
	var uq := ops.place_unknown([Vector2(300, 300), Vector2(400, 300)], {"group_id": g_reinf})
	eq(_names(uq), ["?1", "?2"], "(D) ? figures numbered")
	var u1 := ed.find("token", uq[0])
	check(bool(u1.get("unknown", false)) and str(u1.get("entry_id", "")).is_empty(), "(D) unknown, no encounter entry")
	check(bool(u1.get("hidden", false)) == ops.group_hidden(g_reinf), "(D) hidden like its group")
	ed.select([{"kind": "token", "id": uq[0]}])
	ed.set_tool("select")
	await frames(2)
	var pe := ed.panel.find_child("Props_enemy", true, false) as SePropsEnemy
	check(pe != null, "(D) the enemy panel of the ? figure")
	var count_before := int(_entry(g_reinf, captain).get("count", 0))
	check(pe != null and pe.set_type(captain), "(D) set its type")
	var typed := ed.find("token", uq[0])
	check(not bool(typed.get("unknown", false)) and str(typed.get("name", "")) == "Bandit captain", "(D) it has the type now (%s)" % str(typed.get("name", "")))
	eq(int(_entry(g_reinf, captain).get("count", 0)), count_before + 1, "(D) its (group, type) entry counts it")
	eq(str(typed.get("entry_id", "")), str(_entry(g_reinf, captain).get("id", "")), "(D) linked")
	# props: the group row moves the figure (the encounter follows)
	var pf := ed.panel.find_child("Props_enemy", true, false) as SePropsBase
	if pf != null and not pf._forms.is_empty():
		(pf._forms[0] as EdForm).setter.call("group_id", g_bank)
	eq(str(ed.find("token", uq[0]).get("group_id", "")), g_bank, "(D) props group change")
	eq(int(_entry(g_bank, captain).get("count", 0)), 1, "(D) … the bank's captain entry")
	check(_entry(g_reinf, captain).is_empty(), "(D) … the old entry is gone (it counted only this one)")
	ed.clear_selection()

	# ---------------------------------------------------------------- E NPCs from the wiki world
	var pl := SceneFigures.scene_place(Campaigns.find_scene(sid))
	check(not pl.is_empty() and str(pl.get("name", "")).begins_with("River crossing"), "(E) the scene's place (%s)" % str(pl.get("name", "")))
	var npcs := SceneFigures.world_npcs(cid)
	eq(npcs.size(), 4, "(E) the world's NPCs")
	var ord := SceneFigures.order_npcs(npcs, pl)
	var here_ids: Array = (ord["here"] as Array).map(func(n: Dictionary) -> String: return str(n["id"]))
	var more_ids: Array = (ord["more"] as Array).map(func(n: Dictionary) -> String: return str(n["id"]))
	check(here_ids.has(str(mira["id"])) and here_ids.has(str(joss["id"])) and here_ids.has(str(ilwen["id"])), "(E) at this place: lives here, Atlas place NPC, lives in a place inside (%s)" % str(here_ids))
	eq(more_ids, [str(varrek["id"])], "(E) the rest of the world after them")
	var ord2 := SceneFigures.order_npcs(npcs, pl, "miller")
	eq((ord2["here"] as Array).size() + (ord2["more"] as Array).size(), 1, "(E) search by role")
	var mira_tid := ops.place_npc(str(mira["id"]), Vector2(1000, 1000), {"group_id": SeFigureOps.NPC_GROUP})
	var mt := ed.find("token", mira_tid)
	check(str(mt.get("npc_id", "")) == str(mira["id"]) and str(mt.get("kind", "")) == "npc" and str(mt.get("name", "")) == "Mira", "(E) Mira placed as an NPC token")
	eq(str(mt.get("disposition", "")), "friendly", "(E) disposition from the wiki attitude")
	var g_npc := SceneFigures.group(ed.record(), str(mt.get("group_id", "")))
	eq(str(g_npc.get("kind", "")), "npcs", "(E) the scene's NPC group was made")
	var again := ops.place_npc(str(mira["id"]), Vector2(1100, 1000))
	eq(again, mira_tid, "(E) every NPC stands once: placing again moves it")
	eq(Store.v2(ed.find("token", mira_tid)["pos"]), Vector2(1100, 1000), "(E) … moved")
	var var_tid := ops.place_npc(str(varrek["id"]), Vector2(800, 600), {"attitude": "neutral", "group_id": g_bank, "replace_id": uq[0]})
	var vt := ed.find("token", var_tid)
	check(str(vt.get("attitude", "")) == "neutral" and str(vt.get("disposition", "")) == "neutral", "(E) attitude override in this scene")
	eq([int(vt.get("hp", 0)), int(vt.get("ac", 0))], [65, 15], "(E) HP / AC from its stat block")
	check(ed.find("token", uq[0]).is_empty(), "(E) it replaced the nameless captain")
	check(_entry(g_bank, captain).is_empty(), "(E) … whose entry is gone")
	ed.save_now(true)
	var disk: Dictionary = Store.read_json(Campaigns.scene_dir(Campaigns.find_scene(sid)).path_join("scene.json"), {})
	check((disk.get("npc_ids", []) as Array).has(str(mira["id"])) and (disk.get("npc_ids", []) as Array).has(str(varrek["id"])), "(E) scene.json npc_ids")
	eq((disk.get("encounter", []) as Array).size(), _enc().size(), "(E) the encounter is saved")

	# ---------------------------------------------------------------- F new NPC
	ed.set_tool("npc")
	await frames(1)
	var nt: Variant = ed.tool
	nt.set("mode", "new")
	nt.set("new_doc", {"name": "Fisher Bram", "occupation": "Fisher", "attitude": "friendly", "ref": bandit, "ref_name": "Bandit"})
	var new_id := str(nt.call("create_npc"))
	var bram := NpcStore.get_npc(new_id)
	check(not bram.is_empty() and str(bram.get("occupation", "")) == "Fisher" and str(bram.get("attitude", "")) == "friendly", "(F) the NPC exists with role + attitude")
	check(str(bram.get("location", "")).begins_with("River crossing"), "(F) it lives at the scene's place (%s)" % str(bram.get("location", "")))
	eq(str((bram.get("statblock", {}) as Dictionary).get("ref", "")), bandit, "(F) its stat block")
	check(not str(bram.get("page_id", "")).is_empty() and Wiki.world_id_of(Notes.get_note(str(bram["page_id"]))) == wid, "(F) a page in the campaign's world")
	check(bool(nt.get("armed")) and str(nt.get("sel_id")) == new_id, "(F) placing is armed for it")
	nt.call("on_press", Vector2(1300, 1100), {})
	check(not ops.npc_token(new_id).is_empty(), "(F) a click places it")
	check(not bool(nt.get("armed")), "(F) … and the tool is no longer armed")

	# ---------------------------------------------------------------- G start points + party
	ed.set_tool("start")
	await frames(1)
	var st: Variant = ed.tool
	st.call("on_press", Vector2(210, 1310), {})
	st.call("on_release", Vector2(210, 1310), {})
	st.call("on_press", Vector2(410, 1310), {})
	st.call("on_release", Vector2(410, 1310), {})
	eq(ops.start_points().size(), 2, "(G) two clicks: ★1, ★2")
	var sp0 := Store.v2((ops.start_points()[0] as Dictionary)["pos"])
	check(sp0.distance_to(ed.view.snap_center(Vector2(210, 1310), 1.0)) < 0.5, "(G) snapped to the cell")
	ops.add_start(Vector2(610, 1310))
	ops.add_start(Vector2(810, 1310))
	eq(ops.start_points().size(), 4, "(G) four start points")
	st.call("on_press", sp0, {})
	st.call("on_move", sp0 + Vector2(0, cell * 2), {})
	st.call("on_release", sp0 + Vector2(0, cell * 2), {})
	check(Store.v2((ops.start_points()[0] as Dictionary)["pos"]).y > sp0.y + cell, "(G) dragging ★1 moves it")
	ed.undo()
	check(Store.v2((ops.start_points()[0] as Dictionary)["pos"]).distance_to(sp0) < 0.5, "(G) undo: back")
	var id0 := str((ops.start_points()[0] as Dictionary)["id"])
	ops.move_start_index(0, 1)
	eq(str((ops.start_points()[1] as Dictionary)["id"]), id0, "(G) reorder: ★1 became ★2")
	check(bool(st.call("on_right_click", Store.v2((ops.start_points()[3] as Dictionary)["pos"]), {})), "(G) right click on ★4")
	eq(ops.start_points().size(), 3, "(G) … removes it")
	var party := SceneFigures.party(cid, ed.record().get("party_order", []))
	eq(party.map(func(ch: Dictionary) -> String: return str(ch["id"])), chars, "(G) party order = the campaign's (no party_order yet)")
	ops.move_party(chars[2], -1)
	eq(ed.record().get("party_order", []), [chars[0], chars[2], chars[1], chars[3]], "(G) Kael on ★2, Lysa on ★3")
	var info := SePropsPc.start_point_info(ed, 1)
	eq(int(info.get("number", 0)), 2, "(G) start_point_info")
	await frames(1)
	check(_panel_has("StartPoints") and _panel_has("Star_1") and _panel_has("Party") and _panel_has("PartyRow_" + chars[2]), "(G) the panel lists stars and the party")
	_fits("start points")
	ed.save_now(true)
	disk = Store.read_json(Campaigns.scene_dir(Campaigns.find_scene(sid)).path_join("scene.json"), {})
	eq((disk.get("start_points", []) as Array).size(), 3, "(G) start points saved")
	eq((disk.get("party_order", []) as Array).size(), 4, "(G) party order saved")

	# ---------------------------------------------------------------- H drops
	ed.set_tool("lineup")
	var screen := func(p: Vector2) -> Vector2: return ed.view.map_to_screen(p) if ed.view.has_method("map_to_screen") else p
	var drop_pos := Vector2(1600, 300)
	var sp_drop: Vector2 = screen.call(drop_pos)
	check(SeFigureCanvas.accepts(ed, EnemyDB.drag_data(EnemyDB.record(bandit))), "(H) the map accepts dmc_enemy")
	check(SeFigureCanvas.accepts(ed, {"type": "dmc_npc", "id": str(joss["id"]), "title": "Old Joss"}), "(H) … dmc_npc")
	check(SeFigureCanvas.accepts(ed, {"type": "library_item", "id": EnemyDB.ref_id(troll), "ids": [EnemyDB.ref_id(troll)], "kind": "creature"}), "(H) … a library creature")
	check(not SeFigureCanvas.accepts(ed, {"type": "dmc_notes", "ids": []}), "(H) … not notes")
	var n_tok := ops.tokens().size()
	SeFigureCanvas.drop(ed, drop_pos, EnemyDB.drag_data(EnemyDB.record(bandit)))
	eq(ops.tokens().size(), n_tok + 1, "(H) dmc_enemy drop: one bandit")
	SeFigureCanvas.drop(ed, drop_pos + Vector2(cell * 2, 0), {"type": "library_item", "id": EnemyDB.ref_id(troll), "ids": [EnemyDB.ref_id(troll)]})
	eq(ops.tokens().size(), n_tok + 2, "(H) library creature drop: a troll")
	SeFigureCanvas.drop(ed, drop_pos + Vector2(0, cell * 2), {"type": "dmc_npc", "id": str(joss["id"]), "title": "Old Joss"})
	check(not ops.npc_token(str(joss["id"])).is_empty(), "(H) dmc_npc drop: Old Joss")
	var miss_before := SceneFigures.not_placed(ed.record(), ops.tokens()).filter(func(x: Dictionary) -> bool: return str((x["entry"] as Dictionary)["id"]) == str(e_wolf["id"]))
	SeFigureCanvas.drop(ed, drop_pos + Vector2(cell * 4, 0), {"type": "dmc_enemy", "entry_id": str(e_wolf["id"]), "ref": bandit})
	var miss_after := SceneFigures.not_placed(ed.record(), ops.tokens()).filter(func(x: Dictionary) -> bool: return str((x["entry"] as Dictionary)["id"]) == str(e_wolf["id"]))
	check(not miss_before.is_empty() and int(miss_before[0]["missing"]) - (int(miss_after[0]["missing"]) if not miss_after.is_empty() else 0) == 1, "(H) a 'not placed' figure dropped")
	check(ed.call("_can_drop_on_map", sp_drop, {"type": "dmc_npc", "id": str(mira["id"])}), "(H) the view's drop hook accepts figures")

	# ---------------------------------------------------------------- I challenge before → after
	var g_empty := ops.add_group("Empty")
	var r0 := ops.group_challenge(g_empty)
	eq(int(r0.get("count", 0)), 0, "(I) an empty group: nothing to rate")
	var g_three := ops.add_group("Three bandits")
	ops.place_enemies(bandit, [Vector2(300, 1500), Vector2(400, 1500), Vector2(500, 1500)], {"group_id": g_three})
	var before := ops.group_challenge(g_three)
	check(bool(before.get("rateable", false)) and str(before.get("label", "")) == "Low", "(I) 3 bandits vs 4 × level 3: Low (%s)" % str(before.get("label", "")))
	eq(int(before.get("xp", 0)), 75, "(I) 75 XP")
	var after := ops.group_challenge(g_three, [EnemyDB.encounter_entry(troll, 1)])
	eq(str(after.get("label", "")), "Over budget", "(I) + a troll: over budget")
	check(float(after.get("fraction", 0.0)) > float(before.get("fraction", 0.0)) and float(after.get("fraction", 0.0)) <= 1.0, "(I) the bar grows")
	eq(str(before.get("party_text", "")), I18n.tf("%d × level %s", [4, "3"]), "(I) party text")
	var whole := ops.scene_challenge()
	check(int(whole.get("count", 0)) > int(before.get("count", 0)), "(I) the scene's challenge covers every group")

	# ---------------------------------------------------------------- J tool panels
	ed.set_tool("lineup")
	await frames(2)
	check(_panel_has("Groups") and _panel_has("Group_" + g_bank) and _panel_has("Party") and _panel_has("NotPlaced") and _panel_has("AlsoAtStart"), "(J) line-up: groups, party, not placed, also at the start")
	check(_panel_has("NotPlaced_" + str(e_wolf["id"])), "(J) line-up: the hound that is not placed yet")
	check(_panel_has("LineupTotal"), "(J) line-up: total + challenge")
	var lt: Variant = ed.tool
	lt.call("select_group", str(g_npc["id"]))
	await frames(1)
	check(_panel_has("NpcProperties"), "(J) an NPC group links to its NPC's properties (gate)")
	lt.call("select_group", g_bank)
	await frames(1)
	check(_panel_has("VisibleAtStart") and _panel_has("InitTogether") and _panel_has("CombatOnAppear") and _panel_has("Challenge"), "(J) the selected group's settings")
	_fits("line-up")
	check(str(ed.hint_chip()["title"]).begins_with("Bandits at the bank"), "(J) hint chip names the group (%s)" % str(ed.hint_chip()["title"]))
	ops.set_group_visible(g_bank, false)
	check(ops.members(g_bank).all(func(t: Dictionary) -> bool: return bool(t.get("hidden", false))), "(J) group hidden at the start: its figures are hidden")
	check(not bool(SceneFigures.group(ed.record(), g_bank).get("visible", true)), "(J) … and the group flag")
	ed.undo()
	check(bool(SceneFigures.group(ed.record(), g_bank).get("visible", true)) and not ops.members(g_bank).all(func(t: Dictionary) -> bool: return bool(t.get("hidden", false))), "(J) one undo step brings both back")
	ops.set_group_flag(g_bank, "combat_on_appear", true)
	check(bool(SceneFigures.group(ed.record(), g_bank).get("combat_on_appear", false)), "(J) combat on appear")
	ops.rename_group(g_empty, "Nobody")
	eq(str(SceneFigures.group(ed.record(), g_empty).get("name", "")), "Nobody", "(J) rename")
	ops.delete_group(g_three)
	check(SceneFigures.group(ed.record(), g_three).is_empty() and ops.members("").size() > 0, "(J) remove a group: its figures stay without group")
	# enemies tool
	ed.set_tool("enemy")
	await frames(2)
	check(_panel_has("TypeFromBestiary") and _panel_has("PlaceAs") and _panel_has("SavedGroups") and _panel_has("QuickWithoutType"), "(J) enemies: sections")
	check(_panel_has("BestiarySearch") and _panel_has("Beast_" + bandit.replace(":", "_")), "(J) enemies: the bestiary lists the bandit")
	check(_panel_has("Pack_" + str(sg["id"])), "(J) enemies: the saved group")
	var et: Variant = ed.tool
	var bst := ed.panel.find_child("Bestiary", true, false) as SeBestiary
	check(bst != null, "(J) the bestiary widget")
	if bst != null:
		bst.text = "troll"
		check(bst.filtered().size() == 1 and str(bst.filtered()[0]["ref"]) == troll, "(J) search")
		bst.text = ""
		bst.cr_on = true
		bst.cr_max = 2.0
		check(not bst.filtered().any(func(r: Dictionary) -> bool: return str(r["ref"]) == troll), "(J) the CR chip hides the troll")
		bst.cr_on = false
		bst.source = "compendium"
		check(not bst.filtered().any(func(r: Dictionary) -> bool: return str(r["ref"]) == bandit), "(J) source compendium: no own enemies")
		bst.source = "all"
		bst.choose(bandit)
	await frames(2)
	eq(str(et.get("mode")), "type", "(J) choosing a type arms placing")
	et.call("set_count", 2)
	et.call("set_target", g_bank)
	await frames(1)
	check(_panel_has("BestiaryStats") and _panel_has("NamesPreview") and _panel_has("ChallengeBeforeAfter"), "(J) stat line, names preview, challenge before → after")
	check(_panel_has("BestiaryAttacks") and _panel_has("BestiaryEnvs"), "(J) the chosen type shows its attacks and environments (gate)")
	_fits("enemies")
	check(ed.panel.footer().visible and ed.panel.find_child("ReadyTitle", true, false) != null, "(J) the footer says what a click places")
	check(str(ed.hint_chip()["text"]).contains("2"), "(J) hint chip: 2 left (%s)" % str(ed.hint_chip()["text"]))
	var n_before := ops.members(g_bank).size()
	et.call("on_move", Vector2(1800, 1200), {})
	et.call("on_press", Vector2(1800, 1200), {})
	eq(ops.members(g_bank).size(), n_before + 1, "(J) click = one figure")
	eq(int(et.get("remaining")), 1, "(J) one left")
	et.call("on_press", Vector2(1800, 1400), {"shift": true})
	eq(ops.members(g_bank).size(), n_before + 2, "(J) ⇧ click = the rest")
	eq(str(et.get("mode")), "idle", "(J) all placed: done")
	et.call("arm", "unknown")
	check(ed.handle_key(_esc()), "(J) Esc")
	eq(str(et.get("mode")), "idle", "(J) Esc: done placing")
	et.call("arm_pack", str(sg["id"]))
	eq(str(et.get("mode")), "pack", "(J) a saved group armed")
	et.call("disarm")
	# npc tool
	ed.set_tool("npc")
	nt = ed.tool
	nt.set("mode", "wiki")
	nt.set("search", "")
	ed.rebuild_options()
	await frames(2)
	var at_place := ed.panel.find_child("AtThisPlace", true, false)
	var more := ed.panel.find_child("MoreOfWorld", true, false)
	check(at_place != null and at_place.find_child("Npc_" + str(ilwen["id"]), true, false) != null, "(J) NPC: Ilwen at this place")
	check(more != null and more.find_child("Npc_" + str(varrek["id"]), true, false) != null, "(J) NPC: Varrek further down")
	check(at_place != null and at_place.find_child("ShowNpc_" + str(mira["id"]), true, false) != null, "(J) NPC: Mira is in the scene (Show)")
	check(at_place != null and at_place.find_child("PlaceNpc_" + str(ilwen["id"]), true, false) != null, "(J) NPC: Ilwen can be placed")
	nt.call("pick", str(ilwen["id"]))
	await frames(1)
	check(_panel_has("SelectedNpc") and _panel_has("AttitudeMode") and _panel_has("NpcGroup") and _panel_has("PlaceSelectedNpc"), "(J) the selected NPC: excerpt + options")
	_fits("NPC")
	nt.set("att_mode", "other")
	nt.set("att_other", "hostile")
	nt.call("arm_npc", str(ilwen["id"]))
	check(bool(nt.get("armed")), "(J) armed")
	check(str(ed.hint_chip()["title"]).contains("Sister Ilwen"), "(J) hint chip names the NPC")
	nt.call("on_press", Vector2(1900, 300), {})
	var it_tok := ops.npc_token(str(ilwen["id"]))
	check(not it_tok.is_empty() and str(it_tok.get("attitude", "")) == "hostile", "(J) placed with the attitude of this scene")
	# props: multi assign group moves the encounter too
	ed.set_tool("select")
	ed.select([{"kind": "token", "id": ids[0]}, {"kind": "token", "id": ids[1]}])
	await frames(2)
	var ag: OptionButton = ed.panel.find_child("AssignGroup", true, false)
	check(ag != null, "(J) multi: assign group")
	if ag != null:
		var vals: Array = ag.get_meta("values", [])
		var idx := vals.find(g_reinf)
		ag.select(idx)
		ag.item_selected.emit(idx)
	check(str(ed.find("token", ids[0]).get("group_id", "")) == g_reinf and str(ed.find("token", ids[0]).get("entry_id", "")) == str(_entry(g_reinf, bandit).get("id", "")), "(J) multi: group + entry follow")
	# duplicates: an enemy copy is counted by its entry (one step); an NPC never stands twice
	var cnt_r := int(_entry(g_reinf, bandit).get("count", 0))
	ed.select([{"kind": "token", "id": ids[0]}])
	var vd := ed.hist.ur.get_version()
	var dup := ed.duplicate_selection()
	eq(dup.size(), 1, "(J) ⌘D copies the bandit")
	eq(int(_entry(g_reinf, bandit).get("count", 0)), cnt_r + 1, "(J) … its entry counts the copy")
	eq(ed.hist.ur.get_version(), vd + 1, "(J) … in one undo step")
	ed.select([{"kind": "token", "id": mira_tid}])
	var n_npc := ops.tokens().filter(func(t: Dictionary) -> bool: return str(t.get("npc_id", "")) == str(mira["id"])).size()
	ed.duplicate_selection()
	eq(ops.tokens().filter(func(t: Dictionary) -> bool: return str(t.get("npc_id", "")) == str(mira["id"])).size(), n_npc, "(J) an NPC is never duplicated")
	ed.clear_selection()
	ed.save_now(true)
	var ov := MapOverlay.load_file(Campaigns.scene_dir(Campaigns.find_scene(sid)))
	check(SceneRules.is_clean(ov), "(J) the overlay stays clean")
	await _k_review(ops, troll, g_bank)
	# the German texts are longer: every figure panel still fits its width
	var lang := I18n.language
	I18n.setup("de")
	for tid: String in ["lineup", "enemy", "npc", "start"]:
		ed.set_tool(tid)
		if tid == "lineup":
			ed.tool.call("select_group", g_bank)
		elif tid == "enemy":
			ed.tool.call("choose_type", bandit)
		elif tid == "npc":
			ed.tool.call("pick", str(ilwen["id"]))
		await frames(2)
		_fits("German " + tid)
	ed.set_tool("npc")
	ed.tool.call("pick", "")
	ed.tool.set("mode", "new")
	ed.rebuild_options()
	await frames(2)
	_fits("German new NPC")
	I18n.setup(lang)
	await _k_levels(mid, cid, str(se["id"]), troll)

	ed.queue_free()
	await frames(2)
	print("scene_figures: %d checks, %d failures" % [checks, failures])


## The panel's content never asks for more than the right panel of the smallest window (1099 × 680: ~300 px; P8 — the
## default width is 368 px).
func _fits(what: String) -> void:
	var w := ed.panel.get_combined_minimum_size().x
	check(w <= UI.s(SceneEditorView.PANEL_MIN_W) + 1.0, "(J) the %s panel fits the smallest width (%d: %s)" % [what, int(w), _widest(ed.panel, 0.0)])


## The widest control chain (diagnostics of the width checks).
func _widest(n: Node, limit: float, depth: int = 0) -> String:
	var best: Control = null
	for ch in n.get_children():
		if ch is Control and (ch as Control).visible and (best == null or (ch as Control).get_combined_minimum_size().x > best.get_combined_minimum_size().x):
			best = ch
	if best == null or depth > 16:
		return "·"
	var txt := ""
	if best is Label or best is Button:
		txt = " “%s”" % str(best.get("text")).left(40)
	return "%s(%s %d%s) > %s" % [best.name, best.get_class(), int(best.get_combined_minimum_size().x), txt, _widest(best, limit, depth + 1)]


func _trig(when: Array, then: Array) -> Dictionary:
	var t := SceneFlow.new_trigger("T", "")
	t["when"] = when
	t["then"] = then
	return t


func _k_review(ops: SeFigureOps, troll: String, g_bank: String) -> void:
	ed.set_tool("select")
	# cut + paste: the troll keeps an encounter entry that counts it
	var tid: Array[String] = ops.place_enemies(troll, [Vector2(2000, 1400)], {"group_id": SeFigureOps.NEW_GROUP, "new_group": "Trolls"})
	var tg := str(ed.find("token", tid[0]).get("group_id", ""))
	var tr_entry := _entry(tg, troll)
	eq(int(tr_entry.get("count", 0)), 1, "(K) fixture: one troll counted")
	ed.select([{"kind": "token", "id": tid[0]}])
	ed.copy_selection()
	ed.delete_selection()
	check(_entry(tg, troll).is_empty(), "(K) cut: the entry goes with the last troll")
	var v0 := ed.hist.ur.get_version()
	ed.paste(Vector2(2000, 1400))
	var pasted := ops.tokens().filter(func(t: Dictionary) -> bool: return SceneFigures.ref_of(t) == troll and str(t.get("group_id", "")) == tg)
	eq(pasted.size(), 1, "(K) paste: one troll of the group again")
	var pe := SceneFigures.find_entry(ed.record(), str((pasted[0] as Dictionary).get("entry_id", "")) if not pasted.is_empty() else "")
	check(not pe.is_empty() and int(pe.get("count", 0)) == 1 and str(pe.get("group_id", "")) == tg, "(K) paste: its entry is there again and counts it (%s)" % str(pe))
	eq(ed.hist.ur.get_version(), v0 + 1, "(K) paste is one undo step with the entry")
	ed.undo()
	check(ops.tokens().filter(func(t: Dictionary) -> bool: return SceneFigures.ref_of(t) == troll and str(t.get("group_id", "")) == tg).is_empty() and _entry(tg, troll).is_empty(), "(K) undo: troll and entry gone")
	ed.redo()
	check(not _entry(tg, troll).is_empty(), "(K) redo: the entry is back")
	# a figure from another scene: its group and entry are unknown here
	var foreign := SceneFigures.enemy_token(troll, {"name": "Troll from afar", "group_id": "g_elsewhere", "entry_id": "e_elsewhere", "hidden": true})
	foreign["pos"] = [2100.0, 1400.0]
	ed.add_items("Paste", [{"kind": "token", "item": foreign}], false)
	var ft := ed.find("token", str(foreign["id"]))
	check(str(ft.get("group_id", "")).is_empty() and not bool(ft.get("hidden", false)), "(K) foreign figure: no group, shown at the start")
	var fe := SceneFigures.find_entry(ed.record(), str(ft.get("entry_id", "")))
	check(not fe.is_empty() and SceneFigures.entry_ref(fe) == troll and str(fe.get("group_id", "")) == "", "(K) foreign figure: counted by an entry without group")
	# moving figures into a group takes over its "visible at the start"
	var hid: Array[String] = ops.place_enemies(troll, [Vector2(2200, 1400)], {"group_id": "", "hidden": true})
	check(bool(ed.find("token", hid[0]).get("hidden", false)), "(K) fixture: a hidden troll without group")
	ops.set_group(hid, g_bank)
	check(not bool(ed.find("token", hid[0]).get("hidden", true)), "(K) into a visible group: shown at the start")
	ops.set_group_visible(g_bank, false)
	var hid2: Array[String] = ops.place_enemies(troll, [Vector2(2300, 1400)], {"group_id": ""})
	ops.set_group(hid2, g_bank)
	check(bool(ed.find("token", hid2[0]).get("hidden", false)), "(K) into a hidden group: hidden")
	ops.set_group_visible(g_bank, true)
	# removing a group removes "group appears" (a trigger left without effects goes)
	var gx := ops.add_group("Doomed")
	var ta := _trig([{"type": "manual"}], [{"type": "group_appears", "group_id": gx}, {"type": "read_aloud", "text": "Boo"}])
	var tb := _trig([{"type": "manual"}], [{"type": "group_appears", "group_id": gx}])
	ed.edit_record("Triggers", func(r: Dictionary) -> void: (r["triggers"] as Array).append_array([ta, tb]))
	var vg := ed.hist.ur.get_version()
	ops.delete_group(gx)
	var tl: Array = ed.record()["triggers"]
	var ta2 := SceneFlow.find(tl, str(ta["id"]))
	check(not ta2.is_empty() and (ta2["then"] as Array).size() == 1 and str((ta2["then"] as Array)[0]["type"]) == "read_aloud", "(K) group removed: its effect goes, the trigger keeps the rest")
	check(SceneFlow.find(tl, str(tb["id"])).is_empty(), "(K) … a trigger left without effects goes")
	eq(ed.hist.ur.get_version(), vg + 1, "(K) … one undo step")
	ed.undo()
	check(not SceneFlow.find(ed.record()["triggers"], str(tb["id"])).is_empty() and (SceneFlow.find(ed.record()["triggers"], str(ta["id"]))["then"] as Array).size() == 2, "(K) undo brings group and triggers back")
	check(not SceneFigures.group(ed.record(), gx).is_empty(), "(K) … and the group")
	# removing an area removes "enters the area" / "reveal the area"
	var area := Model.region("Ford")
	area["id"] = "a_ford"
	area["points"] = [[100.0, 100.0], [300.0, 100.0], [300.0, 300.0], [100.0, 300.0]]
	ed.add_items("Add", [{"kind": "region", "item": area}], false)
	var tc := _trig([{"type": "enter_area", "area_id": "a_ford", "who": "pc"}, {"type": "manual"}], [{"type": "reveal_area", "area_id": "a_ford"}, {"type": "gm_note", "text": "x"}])
	var td := _trig([{"type": "enter_area", "area_id": "a_ford", "who": "pc"}], [{"type": "gm_note", "text": "y"}])
	ed.edit_record("Triggers", func(r: Dictionary) -> void: (r["triggers"] as Array).append_array([tc, td]))
	var va := ed.hist.ur.get_version()
	ed.remove_items("Delete area", [{"kind": "region", "id": "a_ford"}])
	var tc2 := SceneFlow.find(ed.record()["triggers"], str(tc["id"]))
	check(not tc2.is_empty() and (tc2["when"] as Array).size() == 1 and (tc2["then"] as Array).size() == 1, "(K) area deleted: its condition and effect go, the rest stays")
	check(SceneFlow.find(ed.record()["triggers"], str(td["id"])).is_empty(), "(K) … a trigger left without conditions goes")
	eq(ed.hist.ur.get_version(), va + 1, "(K) … one undo step with the area")
	ed.undo()
	check(not ed.find("region", "a_ford").is_empty() and not SceneFlow.find(ed.record()["triggers"], str(td["id"])).is_empty(), "(K) undo: area and triggers back")
	# the Enemies tool: "left" follows undo / redo
	ed.set_tool("enemy")
	var et: Variant = ed.tool
	et.call("set_count", 3)
	et.call("choose_type", troll)
	et.call("on_press", Vector2(1500, 300), {})
	eq(int(et.get("remaining")), 2, "(K) one placed: 2 left")
	ed.undo()
	eq(int(et.get("remaining")), 3, "(K) undo: 3 left again")
	ed.redo()
	eq(int(et.get("remaining")), 2, "(K) redo: 2 left")
	et.call("disarm")
	ed.set_tool("select")
	# numbers and counts
	var lang := I18n.language
	I18n.setup("en")
	eq(SceneFigures._thousands(1250), "1,250", "(K) XP in English: 1,250")
	eq(SceneFigures.figures_text(1), "1 figure", "(K) 1 figure")
	I18n.setup("de")
	eq(SceneFigures._thousands(1250), "1.250", "(K) XP in German: 1.250")
	eq(SceneFigures.figures_text(1), "1 Figur", "(K) 1 Figur")
	eq(SceneFigures.figures_text(3), "3 Figuren", "(K) 3 Figuren")
	I18n.setup(lang)


## Group visibility / removal reach the figures on every level (a two-level map, figures of one group on both).
func _k_levels(mid0: String, cid: String, sesid: String, troll: String) -> void:
	var d := Model.map("Tower", 1200, 1200)
	MapLevels.migrate(d)
	MapLevels.add(d, "Top")
	var mid := str(Library.create_item("map", "Tower", {"doc": d})["id"])
	var sc := Campaigns.create_scene(cid, sesid, "Tower fight")
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	ed.open({"scene_id": str(sc["id"])})
	await frames(2)
	var ops := ed.figures
	var lids := MapLevels.ids(ed.doc)
	check(lids.size() == 2, "(K) fixture: two levels")
	var a: Array[String] = ops.place_enemies(troll, [Vector2(200, 200)], {"group_id": SeFigureOps.NEW_GROUP, "new_group": "Guards"})
	var gid := str(ed.find("token", a[0]).get("group_id", ""))
	ed.levels.switch_level(lids[1])
	await frames(1)
	var b: Array[String] = ops.place_enemies(troll, [Vector2(300, 300)], {"group_id": gid})
	ed.levels.switch_level(lids[0])
	await frames(1)
	eq(ops.members(gid).size(), 2, "(K) levels: one group, a figure on each level")
	ops.set_group_visible(gid, false)
	check(ops.members(gid).all(func(t: Dictionary) -> bool: return bool(t.get("hidden", false))), "(K) levels: hidden at the start on BOTH levels")
	ed.undo()
	check(ops.members(gid).all(func(t: Dictionary) -> bool: return not bool(t.get("hidden", false))), "(K) levels: undo shows both again")
	ops.delete_group(gid)
	eq(ops.tokens().filter(func(t: Dictionary) -> bool: return str(t.get("group_id", "")) == gid).size(), 0, "(K) levels: removing the group frees the figures of both levels")
	ed.undo()
	eq(ops.members(gid).size(), 2, "(K) levels: undo puts both back into the group")
	check(b.size() == 1, "(K) fixture: placed on the top level")


func _esc() -> InputEventKey:
	var k := InputEventKey.new()
	k.keycode = KEY_ESCAPE
	k.pressed = true
	return k
