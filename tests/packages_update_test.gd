extends Node
## Wiki stage 8: updating installed packages – unchanged entries take the new version in place (ids stay), entries changed
## on both sides ask (keep / take / both), deleted ones do not come back, new ones are made, removed ones stay, adventures
## only as a copy; versions, "What's new", built packages, the update overview.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/packages_update_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func _local(pkg_id: String, area: String, entry: String) -> String:
	for r: Dictionary in Packages.installed_of(pkg_id).get("entries", []):
		if str(r["area"]) == area and str(r["entry"]) == entry:
			return str(r["local"])
	return ""


func _status(plan: Array, entry: String) -> String:
	for r: Dictionary in plan:
		if str(r["entry"]) == entry:
			return str(r["status"])
	return ""


func run() -> void:
	await Library.wait_idle()
	eq([Packages.next_version("1.0"), Packages.next_version("1.9"), Packages.next_version("2"), Packages.next_version("1.2.3"), Packages.next_version("beta")],
		["1.1", "1.10", "2.1", "1.2.4", "beta.1"], "next versions")
	var c := Campaigns.create_campaign("Source")
	var wid := str(c["world_id"])
	var md := Model.creature("Bog Goblin")
	md["cr"] = "1/2"
	var mon := Library.create_item("creature", "Bog Goblin", {"doc": md})
	var t1 := GenTables.create("Weather", [{"weight": 1, "text": "Rain"}])
	var t2 := GenTables.create("Smells", [{"weight": 1, "text": "Mud"}])
	var et := EncounterTables.create("Bog")
	var row := Model.encounter_table_row()
	row["enemies"] = [{"ref": "lib:" + str(mon["id"]), "name": "Bog Goblin", "qty": "1"}]
	et["rows"] = [row]
	EncounterTables.save(et)
	var npc := NpcStore.create("Mara", {"world_id": wid, "occupation": "Ferrywoman"})
	var page := Wiki.create_page(wid, "place", "Old Mill", "Grinds grain.")
	var dir := App.cache_dir("pkgu")
	var v1 := dir.path_join("bog-1.timp")
	var picks := [["roll_tables", str(t1["id"])], ["roll_tables", str(t2["id"])], ["encounter_tables", str(et["id"])], ["npcs", str(npc["id"])], ["pages", str(page["id"])]]
	var b1 := Packages.build(v1, {"title": "Bog", "version": "1.0"}, picks)
	var pid := str(b1["id"])
	eq(str(Packages.built().filter(func(x: Dictionary) -> bool: return x["id"] == pid)[0]["version"]), "1.0", "a built package is remembered")
	# the GM imports it ("on another computer": a new world)
	var target := Campaigns.create_campaign("Target")
	var res := Packages.install(Packages.inspect(v1), {"world_id": str(target["world_id"])})
	eq(int(res["failed"]), 0, "installed")
	var l_mon := _local(pid, "monsters", str(mon["id"]))
	var l_t1 := _local(pid, "roll_tables", str(t1["id"]))
	var l_t2 := _local(pid, "roll_tables", str(t2["id"]))
	var l_et := _local(pid, "encounter_tables", str(et["id"]))
	check(not l_mon.is_empty() and not l_t1.is_empty(), "installed entries are listed with their local ids")
	var same := PkgUpdate.plan(Packages.inspect(v1))
	check(same.all(func(r: Dictionary) -> bool: return str(r["status"]) == "same"), "right after the import nothing changed (%s)" % str(same.map(func(r: Dictionary) -> String: return r["status"])))
	# the GM changes one table and deletes another
	var lt := GenTables.get_table(l_t1)
	lt["rows"] = [{"weight": 1, "text": "My own rain"}]
	GenTables.save(lt)
	GenTables.delete(l_t2)
	# the author makes version 1.1: a stronger goblin, other weather, a new table, the mill no longer in it
	var src := Library.load_doc(str(mon["id"]))
	src["cr"] = "2"
	Library.save_doc(str(mon["id"]), src)
	var st := GenTables.get_table(str(t1["id"]))
	st["rows"] = [{"weight": 1, "text": "Storm"}]
	GenTables.save(st)
	var t3 := GenTables.create("Sounds", [{"weight": 1, "text": "Frogs"}])
	var prev: Dictionary = Packages.built().filter(func(x: Dictionary) -> bool: return x["id"] == pid)[0]
	var bd := PkgBuildDialog.new()
	add_child(bd)
	bd.use_previous(prev)
	eq(bd.info()["version"], "1.1", "a new version suggests the next number")
	eq(bd.info()["id"], pid, "and keeps the id")
	bd.queue_free()
	var picks2 := [["roll_tables", str(t1["id"])], ["roll_tables", str(t2["id"])], ["roll_tables", str(t3["id"])], ["encounter_tables", str(et["id"])], ["npcs", str(npc["id"])]]
	var v2 := dir.path_join("bog-2.timp")
	Packages.build(v2, {"title": "Bog", "version": "1.1", "id": pid, "changes": "- Stronger goblins\n- New sounds table"}, picks2)
	var pre2 := Packages.inspect(v2)
	var plan := PkgUpdate.plan(pre2)
	eq(_status(plan, str(mon["id"])), "update", "the goblin: unchanged here, changed there")
	eq(_status(plan, str(t1["id"])), "conflict", "the weather: changed on both sides")
	eq(_status(plan, str(t2["id"])), "deleted", "the smells: deleted here")
	eq(_status(plan, str(t3["id"])), "new", "the sounds: new")
	eq(_status(plan, str(npc["id"])), "same", "Mara: unchanged")
	eq(_status(plan, str(et["id"])), "same", "the encounter table: unchanged")
	eq(_status(plan, str(page["id"])), "gone", "the mill: no longer in the package")
	# the overview: preselected
	var dlg := PkgUpdateDialog.new()
	add_child(dlg)
	dlg.show_update(pre2)
	var ch := dlg.choices()
	eq([ch.get(str(mon["id"])), ch.get(str(t1["id"])), ch.get(str(t2["id"])), ch.get(str(t3["id"]))], [true, "keep", false, true], "preselection")
	dlg.queue_free()
	var counts_before := GenTables.list().size()
	var r := PkgUpdate.apply(pre2, plan, {str(t1["id"]): "both"})
	eq([int(r["updated"]), int(r["made"]), int(r["copies"]), int(r["failed"])], [1, 1, 1, 0], "updated, new, copy")
	eq(str(Library.load_doc(l_mon)["cr"]), "2", "the goblin was updated in place")
	eq(str(EncounterTables.get_table(l_et)["rows"][0]["enemies"][0]["ref"]), "lib:" + l_mon, "the encounter table still points at it")
	eq(str(GenTables.get_table(l_t1)["rows"][0]["text"]), "My own rain", "yours stays")
	check(GenTables.list().any(func(t: Dictionary) -> bool: return str(t["name"]) == "Weather (%s)" % (I18n.t("version %s") % "1.1") and str(t["rows"][0]["text"]) == "Storm"), "the new one as a copy beside it")
	check(GenTables.get_table(l_t2).is_empty(), "the deleted one does not come back")
	eq(GenTables.list().size(), counts_before + 2, "the copy and the new table")
	eq(str(Packages.installed_of(pid)["version"]), "1.1", "the installed version")
	check(not _local(pid, "pages", str(page["id"])).is_empty() and Notes.has_note(_local(pid, "pages", str(page["id"]))), "the mill stays")
	var again := PkgUpdate.plan(Packages.inspect(v2))
	check(again.all(func(x: Dictionary) -> bool: return str(x["status"]) in ["same", "mine", "gone", "deleted"]), "asked once: nothing to do the next time (%s)" % str(again.map(func(x: Dictionary) -> String: return "%s:%s" % [x["title"], x["status"]])))
	# an adventure only comes as a copy
	var adv := Campaigns.create_campaign("Adventure")
	Campaigns.create_session(str(adv["id"]), "One")
	var a1 := dir.path_join("adv-1.timp")
	var ba := Packages.build(a1, {"title": "Adv", "version": "1.0"}, [["campaign", str(adv["id"])]])
	Packages.install(Packages.inspect(a1), {"world_id": "new"})
	adv = Campaigns.get_campaign(str(adv["id"]))
	adv["description"] = "Now with a twist."
	Campaigns.save_campaign(adv)
	var a2 := dir.path_join("adv-2.timp")
	Packages.build(a2, {"title": "Adv", "version": "1.1", "id": str(ba["id"])}, [["campaign", str(adv["id"])]])
	var pa := Packages.inspect(a2)
	var aplan := PkgUpdate.plan(pa)
	eq(_status(aplan, str(adv["id"])), "copy_only", "a changed adventure: only as a copy")
	var camps := Campaigns.list_campaigns().size()
	PkgUpdate.apply(pa, aplan, {})
	eq(Campaigns.list_campaigns().size(), camps, "not without a tick")
	PkgUpdate.apply(pa, PkgUpdate.plan(pa), {str(adv["id"]): true})
	eq(Campaigns.list_campaigns().size(), camps + 1, "with a tick: a copy")
	print("packages_update_test: %d failure(s)" % failures)
