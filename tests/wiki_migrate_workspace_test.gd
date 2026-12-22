extends Node
## Every workspace keeps its own migration state (WikiMigrate.state(): step, paused, report): a switch migrates the other
## workspace from where IT is, never from what another workspace reached.
##   (a) A migrated, then an old workspace B: B gets every step with its own backups and report, A stays untouched
##   (b) a workspace merged before step 10 (no state of its own, an old text population place template): only step 10
##   (c) a fully migrated workspace of an older app version (no state; the app-wide report lies in it, or only its data
##       shows the merge): a start changes nothing – no backup, no report, no page or template
##   (d) A → B → A: nothing runs again
##   (e) a merge undone (paused) in one workspace does not pause another; an undone merge without a state still waits
##   (g) a workspace the merged app wrote (no state, no stored categories, no party page): taken for merged by its pages
##   (h) the app-wide report of an older version, its merge undone since: no proof of a merge
## Only temporary workspaces next to the test's own one.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_migrate_workspace_test.gd

const ALL := [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]

var failures := 0
var _home := ""
var _made: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func run() -> void:
	_home = App.workspace
	App.set_setting(WikiMerge.SETTING_REPORT, "")
	App.set_setting(WikiMigrate.SETTING, 0)
	var a := App.ws()
	test_two_workspaces(a)
	test_before_step10()
	test_fully_migrated()
	test_written_after_merge()
	test_legacy_undone()
	App.set_workspace(_home)
	for p: String in _made:
		_remove(p)
	print("wiki_migrate_workspace_test: %d failure(s)" % failures)


# ---------------------------------------------------------------- (a), (d), (e)

func test_two_workspaces(a: String) -> void:
	var da := old_data("A")
	check(not WikiMigrate.has_state() and not WikiMerge.merged(), "A: no state before its first run")
	eq(WikiMigrate.run(), ALL, "A: an old workspace gets every step")
	eq(state_of(), [10, false, WikiMigrate.rel_path(WikiMerge.report_path())], "A: its state")
	check(WikiMerge.merged() and not WikiMerge.report().is_empty(), "A: merged, with its report")
	var snap_a := files()
	# ---- (a) an old workspace B after A: the app-wide step of older versions would have taken it for done
	App.set_setting(WikiMigrate.SETTING, 10)
	var b := switch("b")
	var db := old_data("B")
	check(not WikiMigrate.has_state() and not WikiMerge.merged(), "B: no state of its own, not merged")
	eq(WikiMigrate.run(), ALL, "B: every step, although A is done")
	var bk := backups()
	check(bk.any(func(d: String) -> bool: return d.begins_with("worlds-")) and bk.any(func(d: String) -> bool: return d.begins_with(WikiMigrate.MERGE_BACKUP_PREFIX)),
		"B: its own backups (steps 1–4 and the merge): %s" % str(bk))
	var rep := WikiMerge.report()
	check(not rep.is_empty() and WikiMigrate.in_workspace(WikiMerge.report_path()) and WikiMigrate.in_workspace(str(rep.get("backup", ""))),
		"B: its own report, its backup in B")
	merged_data(db, "B")
	eq(WikiMigrate.step(), WikiMigrate.STEP, "B: at the newest step")
	var snap_b := files()
	# ---- (d) back and forth: nothing runs again
	App.set_workspace(a)
	same(files(), snap_a, "A: untouched by B's migration")
	eq(WikiMigrate.run(), [], "A again: nothing runs")
	same(files(), snap_a, "A again: nothing changed")
	App.set_workspace(b)
	eq(WikiMigrate.run(), [], "B again: nothing runs")
	same(files(), snap_b, "B again: nothing changed")
	# ---- (e) the merge undone in B waits there only
	check(WikiMerge.undo(), "B: undo the merge")
	check(WikiMerge.paused() and not WikiMerge.merged() and WikiMigrate.step() == 4, "B: waits at step 4")
	check(bool(App.get_setting(WikiMerge.SETTING_PAUSED, false)), "the app-wide copy shows B waiting")
	var c := switch("c")
	var dc := old_data("C")
	eq(WikiMigrate.run(), ALL, "C: every step while B waits")
	check(WikiMerge.merged() and not WikiMerge.paused(), "C: merged, not paused")
	check(not bool(App.get_setting(WikiMerge.SETTING_PAUSED, false)), "the app-wide copy follows C")
	merged_data(dc, "C")
	App.set_workspace(a)
	eq(WikiMigrate.run(), [], "A: nothing runs")
	check(WikiMerge.merged() and not WikiMerge.paused(), "A: still merged, not paused")
	same(files(), snap_a, "A: still untouched")
	App.set_workspace(b)
	eq(WikiMigrate.run(), [], "B: nothing runs while it waits")
	check(WikiMerge.paused() and not WikiMerge.merged(), "B: still waits")
	check(bool(App.get_setting(WikiMerge.SETTING_PAUSED, false)), "the app-wide copy follows B")
	# an undone merge in a workspace without a state (an older app version undid it): it waits too
	WikiMigrate.clear_state()
	var before := backups()
	eq(WikiMigrate.run(), [], "B without a state: nothing runs")
	check(WikiMerge.paused() and WikiMigrate.step() == 4, "B without a state: the undone merge still waits")
	eq(backups(), before, "B without a state: no backup")
	eq(WikiMerge.resume(), [5, 6, 7, 8, 9, 10], "B: “Merge now” runs the merge again")
	check(WikiMerge.merged() and not WikiMerge.paused(), "B: merged again")
	merged_data(db, "B (resumed)")
	App.set_workspace(c)
	check(WikiMerge.merged(), "C: still merged")
	eq(WikiMigrate.run(), [], "C: nothing runs")


# ---------------------------------------------------------------- (b)

func test_before_step10() -> void:
	switch("d")
	var dd := old_data("D")
	eq(WikiMigrate.run(), ALL, "D: migrated")
	var wid := str(Campaigns.get_campaign(str(dd["cid"]))["world_id"])
	# as the app was before step 10: the place template stored with "population" as a text, without the note
	var std := WikiTplStd.get_template("location")
	var old_fields: Array = (std["fields"] as Array).filter(func(f: Dictionary) -> bool: return str(f["key"]) != WikiTplStd.POPULATION_NOTE)
	for f: Dictionary in old_fields:
		if str(f["key"]) == WikiTplStd.POPULATION:
			f["type"] = "text"
	var seen := {"fields": WikiTpl.field_keys({"fields": old_fields}), "tabs": (std["tabs"] as Array).map(func(x: Array) -> String: return str(x[0])),
		"sections": (std["sections"] as Array).map(func(x: Array) -> String: return str(x[0]))}
	var w := Wiki.get_world(wid)
	(w["templates_v2"] as Dictionary)["location"] = {"dev": {"fields": old_fields}, "seen": seen, "retired": []}
	Wiki.save_world(w)
	eq(str(WikiTpl.find_field(WikiTpl.get_tpl(wid, "location"), WikiTplStd.POPULATION)["type"]), "text", "D: population is a text field again")
	var town := page(wid, "location", "Grauenfels", {"population": "ca. 12.000"})
	var rumours := page(wid, "note", "Rumours", {})
	var rn := Notes.get_note(str(rumours["id"]))
	rn["body"] = "See [[Grauenfels]]."
	Notes.save_note(rn)
	var late := Campaigns.create_campaign("Later campaign D")
	var rep_before := WikiMerge.report_path()
	WikiMigrate.clear_state()                                 # the state of an older app version: none in the workspace
	var bk := backups()
	check(not WikiMigrate.has_state() and FileAccess.file_exists(rep_before), "D: no state, its merge report in its backups")
	eq(WikiMigrate.run(), [10], "D: only step 10 runs")
	var t := WikiTpl.get_tpl(wid, "location")
	var keys := WikiTpl.field_keys(t)
	check(str(WikiTpl.find_field(t, WikiTplStd.POPULATION)["type"]) == "number" and keys[keys.find(WikiTplStd.POPULATION) + 1] == WikiTplStd.POPULATION_NOTE,
		"D: the place template got the number field and the note")
	var tn := Notes.get_note(str(town["id"]))
	eq([tn["extra"].get(WikiTplStd.POPULATION), tn["extra"].get(WikiTplStd.POPULATION_NOTE)], [12000, "ca. 12.000"], "D: the page is converted")
	check(str(Notes.get_note(str(rumours["id"]))["body"]).contains("[[Grauenfels]]"), "D: no merge again (its links stay as they are)")
	check(WikiMerge.party_page(str(late["id"])).is_empty(), "D: no merge again (no party page made)")
	var now := backups()
	var added := now.filter(func(d: String) -> bool: return not bk.has(d))
	check(added.size() == 1 and str(added[0]).begins_with(WikiMigrate.MERGE_BACKUP_PREFIX), "D: one backup, of step 10: %s" % str(added))
	eq(WikiMerge.report_path(), rep_before, "D: the merge report stays its report")
	eq((WikiMerge.report().get("later_backups", []) as Array).size(), 1, "D: step 10 joined the merge report")
	eq(WikiMigrate.step(), WikiMigrate.STEP, "D: at the newest step")
	eq(WikiMigrate.upgrade_templates(wid), [], "the template upgrade again: nothing")
	var snap := files()
	eq(WikiMigrate.run(), [], "D again: nothing runs")
	same(files(), snap, "D again: nothing changed")


# ---------------------------------------------------------------- (c)

func test_fully_migrated() -> void:
	switch("e")
	var de := old_data("E")
	eq(WikiMigrate.run(), ALL, "E: migrated")
	var rep := WikiMerge.report_path()
	# as the older app version left it: no state in the workspace, the app-wide step and report
	WikiMigrate.clear_state()
	App.set_setting(WikiMigrate.SETTING, 10)
	App.set_setting(WikiMerge.SETTING_REPORT, rep)
	var snap := files()
	var bk := backups()
	eq(WikiMigrate.run(), [], "E: a start does nothing")
	same(files(), snap, "E: no page, template or report changed")
	eq(backups(), bk, "E: no backup")
	eq(state_of(), [WikiMigrate.STEP, false, WikiMigrate.rel_path(rep)], "E: its state, with its report")
	check(not WikiMerge.report().is_empty() and WikiMerge.merged(), "E: merged, its report found")
	eq(WikiMigrate.run(), [], "E again: nothing")
	merged_data(de, "E")
	# the app-wide report names another workspace: the data shows the merge
	WikiMigrate.clear_state()
	App.set_setting(WikiMerge.SETTING_REPORT, _home.path_join("backups/wiki-merge-x/report.json"))
	snap = files()
	eq(WikiMigrate.run(), [], "E, report elsewhere: a start does nothing")
	same(files(), snap, "E, report elsewhere: nothing changed")
	eq(backups(), bk, "E, report elsewhere: no backup")
	eq(WikiMerge.report_path(), rep, "E, report elsewhere: its newest merge report is its report")
	# a page with a text population that came in while the app was closed (a sync target): converted as at every start,
	# no backup, the report stays as it is
	WikiMigrate.clear_state()
	App.set_setting(WikiMerge.SETTING_REPORT, rep)
	var wid := str(Campaigns.get_campaign(str(de["cid"]))["world_id"])
	var town := page(wid, "location", "Late town", {"population": "1.500"})
	var rep_md5 := FileAccess.get_md5(rep)
	eq(WikiMigrate.run(), [], "E, a page came in: no step runs")
	eq(backups(), bk, "E, a page came in: no backup")
	eq(FileAccess.get_md5(rep), rep_md5, "E, a page came in: the report stays as it is")
	eq(Notes.get_note(str(town["id"]))["extra"].get(WikiTplStd.POPULATION), 1500, "E, a page came in: its number, as at every start")
	App.set_setting(WikiMerge.SETTING_REPORT, "")
	# an empty workspace: nothing to do, the newest step at once
	switch("f")
	eq(WikiMigrate.run(), [], "an empty workspace: nothing runs")
	eq(WikiMigrate.step(), WikiMigrate.STEP, "an empty workspace: at the newest step")
	eq(backups(), [], "an empty workspace: no backup")

# ---------------------------------------------------------------- (g), (h)

func test_written_after_merge() -> void:
	switch("g")
	var cid := str(Campaigns.create_campaign("Written later")["id"])
	var wid := str(Campaigns.get_campaign(cid)["world_id"])
	Wiki.new_page(wid, "location", "Grauenfels")
	var rum := Notes.get_note(str(Wiki.new_page(wid, "note", "Rumours")["id"]))
	rum["body"] = "See [[Grauenfels]]."
	Notes.save_note(rum)
	var wf: Variant = Store.read_json(Wiki.worlds_dir().path_join(wid + ".json"), {})
	check(wf is Dictionary and not (wf as Dictionary).has("categories"), "G: the world file stores no categories (as the app writes it)")
	WikiMigrate.clear_state()
	var snap := files()
	eq(WikiMigrate.run(), [], "G: a workspace of the merged app: no step runs")
	eq(backups(), [], "G: no backup")
	same(files(), snap, "G: no page, template or link changed")
	check(WikiMerge.merged() and WikiMigrate.step() == WikiMigrate.STEP, "G: merged, at the newest step")
	check(WikiMerge.party_page(cid).is_empty(), "G: no party page made")
	# a template the GM switched off (stored on/off) stays off
	WikiTpl.set_on(wid, "location", false)
	WikiMigrate.clear_state()
	eq(WikiMigrate.run(), [], "G, a template switched off: no step runs")
	check(not WikiTpl.is_on(wid, "location"), "G: the template stays off")


func test_legacy_undone() -> void:
	switch("h")
	var c := Model.campaign("Old H")
	var cid := str(c["id"])
	Store.write_json(App.ws("campaigns", cid, "campaign.json"), c)
	Campaigns.reload()
	var note := Notes.create_note(cid, "Hooks H", {"body": "See [[Harbour]]."})
	eq(WikiMigrate.run(), ALL, "H: migrated")
	var rep := WikiMerge.report_path()
	# as the older app version left it: no state, the app-wide report in this workspace
	WikiMigrate.clear_state()
	App.set_setting(WikiMerge.SETTING_REPORT, rep)
	eq(WikiMigrate.run(), [], "H: detected as merged by the app-wide report")
	check(WikiMerge.undo(), "H: undo the merge")
	eq(str(App.get_setting(WikiMerge.SETTING_REPORT, "")), "", "H: undo clears the app-wide report that named it")
	# the app-wide report back (an older app version wrote it again, or undo of an older version left it) and the state lost
	App.set_setting(WikiMerge.SETTING_REPORT, rep)
	WikiMigrate.clear_state()
	var before := backups()
	eq(WikiMigrate.run(), [], "H, state lost: nothing runs")
	check(WikiMerge.paused() and not WikiMerge.merged() and WikiMigrate.step() == 4, "H: the undone merge waits, not taken for merged")
	check(not Wiki.is_page(Notes.get_note(str(note["id"]))), "H: the restored note is no page")
	eq(backups(), before, "H: no backup")
	App.set_setting(WikiMerge.SETTING_REPORT, "")

# ---------------------------------------------------------------- helpers

## [step, paused, report] of the current workspace (JSON numbers come back as floats).
func state_of() -> Array:
	var st := WikiMigrate.state()
	return [int(st.get("step", -1)), bool(st.get("paused", true)), str(st.get("report", "?"))]


## Data as an older app version (before worlds) left it: a campaign without a world and with an old map file, an NPC
## without a page, notes that are no pages, a character without a page.
func old_data(tag: String) -> Dictionary:
	var c := Model.campaign("Campaign " + tag)
	var cid := str(c["id"])
	var ch := Model.character("Thorin " + tag)
	Campaigns.save_character(ch)
	(c["character_ids"] as Array).append(str(ch["id"]))
	Store.write_json(App.ws("campaigns", cid, "campaign.json"), c)
	Store.write_text(Atlas.path(cid), JSON.stringify({"version": 1, "maps": [{"id": "m1", "name": "Coast", "asset_id": "x"}],
		"places": [{"id": "h1", "map_id": "m1", "name": "Harbour " + tag, "description": "Smugglers.", "revealed": true}]}))
	var nid := "oldnpc" + tag.to_lower()
	Store.write_json(NpcStore.dir_path().path_join(nid + ".json"), {"id": nid, "name": "Mirella " + tag, "campaign_ids": [cid]})
	Campaigns.reload()
	Atlas.reread()
	NpcStore.reload()
	var note := Notes.create_note(cid, "Hooks " + tag, {"body": "Ask around."})
	var free := Notes.create_note("", "Ideas " + tag, {"body": "Something."})
	return {"cid": cid, "ch": str(ch["id"]), "npc": nid, "note": str(note["id"]), "free": str(free["id"])}


## What the merge made of old_data().
func merged_data(d: Dictionary, tag: String) -> void:
	var c := Campaigns.get_campaign(str(d["cid"]))
	check(not Wiki.get_world(str(c.get("world_id", ""))).is_empty(), "%s: the campaign has its world" % tag)
	check(not str(NpcStore.get_npc(str(d["npc"])).get("page_id", "")).is_empty(), "%s: the NPC has its page" % tag)
	check(Wiki.is_page(Notes.get_note(str(d["note"]))) and Wiki.is_page(Notes.get_note(str(d["free"]))), "%s: the notes are pages" % tag)
	check(Notes.has_note(str(Campaigns.get_character(str(d["ch"])).get("page_id", ""))), "%s: the character has its page" % tag)
	check(not WikiMerge.party_page(str(d["cid"])).is_empty(), "%s: the campaign has its party page" % tag)


## A page of a template with frontmatter values.
func page(wid: String, key: String, title: String, extra: Dictionary) -> Dictionary:
	var n := Wiki.create_page(wid, "note", title)
	n["extra"]["dmc_kind"] = key
	n["extra"].merge(extra, true)
	Notes.save_note(n)
	return Notes.get_note(str(n["id"]))


## A new temporary workspace next to the test's own one, made the current one.
func switch(tag: String) -> String:
	var p := _home + "-" + tag
	_remove(p)
	_made.append(p)
	App.set_workspace(p)
	return p


## Every file of the current workspace but its own state file, the cache and the test run's app settings (kept in its
## workspace): relative path -> MD5.
func files() -> Dictionary:
	var out := {}
	var root := App.ws()
	for f in Store.walk(root):
		var rel := f.trim_prefix(root).trim_prefix("/")
		if rel in [WikiMigrate.STATE_FILE, "settings.json"] or rel.begins_with("cache/"):
			continue
		out[rel] = FileAccess.get_md5(f)
	return out


## The same files: the paths that differ ("" = none).
func same(a: Dictionary, b: Dictionary, msg: String) -> void:
	var diff: Array = []
	for k: String in a:
		if not b.has(k) or b[k] != a[k]:
			diff.append(k)
	for k: String in b:
		if not a.has(k):
			diff.append(k)
	if not diff.is_empty():
		failures += 1
		print("TEST FAIL: %s — changed: %s" % [msg, str(diff)])


func backups() -> Array:
	var out := Array(Store.list_dirs(App.ws("backups")))
	out.sort()
	return out


## Only folders this test made next to its own temporary workspace.
func _remove(p: String) -> void:
	if not p.begins_with(_home + "-") or not (p.begins_with("/tmp/") or p.begins_with("/private/tmp/") or p.contains("dmc-ws")):
		return
	if DirAccess.dir_exists_absolute(p):
		Store.remove_recursive(p)
