extends Node
## End-to-end path of the character sheets (P16, design 7.2):
## 5E 2024: the official rules packages are installed from the REAL index (official-packages/index.json, served offline by
## OfficialPacks.fetch_override: sha256 of the index entries must match the files) → a Dwarf Fighter (Soldier) is created
## with the creation assistant at level 4 (subclass at 3, ASI at 4) → the level-up assistant adds Wizard 1 (multiclass,
## level 5) → a long rest with the calendar box ticked (calendar +8 h, HP / slots back) → export as a package → import into a
## fresh workspace (rules installed there from the index too) → print → phone snapshot (can_tick follows the running
## campaign's "phone_sheet" setting, a slot tick from the phone).
## 5E 2014: Hill Dwarf Cleric 3 / Wizard 2 → multiclass slots [4, 3, 2] (caster level 5; Paladin 3 / Wizard 2 gives [4, 2])
## → a long rest regains half the hit dice (2 of 5).
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_e2e_test.gd

const INDEX_FILE := "res://official-packages/index.json"
const PKG_DIR := "res://official-packages/"

var failures := 0
var checks := 0
var _index_bytes := PackedByteArray()


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	checks += 1
	if not SheetDoc.same(a, b):
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	I18n.setup("en")
	_index_bytes = FileAccess.get_file_as_bytes(INDEX_FILE)
	OfficialPacks.fetch_override = _net
	OfficialPacks.reset()
	await install_from_index()
	if RuleSets.get_set("dnd5e-2024") == null or RuleSets.get_set("dnd5e-2014") == null:
		failures += 1
		print("TEST FAIL: rule sets missing")
	else:
		await test_2024()
		test_2014()
	Play.stop()
	OfficialPacks.fetch_override = Callable()
	OfficialPacks.reset()
	print("sheet_e2e_test: %d checks, %d failure(s)" % [checks, failures])

# ================================================================ network (offline: the repository's files)

## The repository's index and package files, served for their download URLs.
func _net(url: String, _opts: Dictionary) -> Dictionary:
	if url == OfficialPacks.INDEX_URL:
		return {"ok": true, "code": 200, "body": _index_bytes}
	var file := url.get_file()
	if file.begins_with("rules-dnd5e-") and FileAccess.file_exists(PKG_DIR + file):
		return {"ok": true, "code": 200, "body": FileAccess.get_file_as_bytes(PKG_DIR + file)}
	return {"ok": false, "code": 404, "body": PackedByteArray()}


## Both official rules packages from the index, like the settings card's Install button.
func install_from_index() -> void:
	OfficialPacks.reset()
	var offers: Array[Dictionary] = await RuleSets.offers()
	var ids: Array = offers.map(func(o: Dictionary) -> String: return str(o.get("id", "")))
	ids.sort()
	eq(ids, ["dnd5e-2014", "dnd5e-2024"], "the index offers both rules packages")
	for o: Dictionary in offers:
		check(str(o.get("installed", "x")).is_empty(), "%s: not installed yet" % str(o["id"]))
		var r: Dictionary = await RuleSets.install_official(o)
		check(bool(r.get("ok", false)), "%s installs from the index (sha256 of the entry matches): %s" % [str(o["id"]), str(r.get("error", ""))])
	for o2: Dictionary in await RuleSets.offers():
		check(not str(o2.get("installed", "")).is_empty() and not bool(o2.get("update", true)), "%s: installed, no update" % str(o2["id"]))

# ================================================================ assistant helpers (data-independent)

func goto(w: WizardSteps, step_id: String) -> bool:
	var guard := 0
	while w.current() != step_id and guard < 40:
		guard += 1
		if not w.next():
			print("TEST FAIL: cannot leave '%s' towards '%s': %s" % [w.current(), step_id, w.step_errors()])
			failures += 1
			return false
	return w.current() == step_id


## Fills every open choice of a page with allowed values (what is chosen already stays).
func fill(w: WizardSteps, step_id: String, f: Callable) -> void:
	var i := w.index_of(step_id)
	for cp: Dictionary in StepChoices.relevant(w, w.doc_before(i), w.doc_after(i), w.step(step_id).values, f):
		var have := RuleEffects.chosen(CharCalc.sheet_of(w.doc_before(i)), str(cp["id"]))
		have = have.duplicate()
		for x: Variant in cp.get("from", []):
			if have.size() < int(cp["n"]) and not have.has(x):
				have.append(x)
		w.set_step_value(step_id, "choice:" + str(cp["id"]), have)

# ================================================================ 5E 2024

func test_2024() -> void:
	var c := Campaigns.create_campaign("E2E campaign")
	Campaigns.save_campaign(c)
	var cid := str(c["id"])
	var p := Model.player("Anna")
	Campaigns.save_player(p)
	# ---- creation assistant: Dwarf Fighter (Soldier), level 4
	var w := WizardCreate.make({"campaign_id": cid, "player_id": str(p["id"])})
	add_child(w)
	w.set_step_value("rules", "name", "Brom E2E")
	w.set_step_value("rules", "rules", "dnd5e-2024")
	w.set_step_value("rules", "helper", true)
	w.set_step_value("rules", "level", 4)
	goto(w, "class")
	w.set_step_value("class", "class", "fighter")
	goto(w, "background")
	w.set_step_value("background", "ref", "soldier")
	w.set_step_value("background", "asi", {"str": 2, "con": 1})
	w.set_step_value("background", "choice:background:soldier:tool", ["gaming-set-dice"])
	fill(w, "background", (w.step("background") as StepBackground).mine)
	goto(w, "species")
	w.set_step_value("species", "ref", "dwarf")
	goto(w, "abilities")
	# INT 13 for the later wizard level (multiclass prerequisite); a standard array permutation
	w.set_step_value("abilities", "base", {"str": 15, "dex": 10, "con": 14, "int": 13, "wis": 12, "cha": 8})
	eq(w.step_errors("abilities"), [], "standard array accepted")
	goto(w, "options")
	w.set_step_value("options", "choice:fighter:skills", ["athletics", "perception"])
	w.set_step_value("options", "choice:fighter:fighting-style", ["defense"])
	w.set_step_value("options", "choice:fighter:mastery", ["greatsword", "flail", "javelin"])
	goto(w, "languages")
	w.set_step_value("languages", "choice:languages:start", ["dwarvish", "elvish"])
	goto(w, "level:2")
	goto(w, "level:3")
	w.set_step_value("level:3", "subclass", "champion")
	goto(w, "level:4")
	w.set_step_value("level:4", "asi", {"str": 2})
	fill(w, "level:4", (w.step("level:4") as StepLevel).choice_filter())
	eq(w.step_errors(), [], "level 4 complete")
	goto(w, "equipment")
	w.set_step_value("equipment", "class", {"option": "A"})
	w.set_step_value("equipment", "background", {"option": "A"})
	goto(w, "summary")
	var r := w.finish()
	check(bool(r.get("ok", false)), "creation assistant finishes: %s" % str(r.get("error", "")))
	var id := w.char_id
	w.queue_free()
	var ch := Campaigns.get_character(id)
	check(not ch.is_empty(), "character saved")
	if ch.is_empty():
		return
	eq([Store.i(ch.get("level")), str(ch.get("class_name", ""))], [4, "Fighter"], "level 4 fighter")
	eq(Store.i((ch["abilities"] as Dictionary)["str"]), 19, "STR 15 + 2 (Soldier) + 2 (ASI)")
	eq(Store.i(ch.get("hp_max")), 13 + 3 * 9, "HP 13 + 3 × (6 + 2 + 1)")
	check((Campaigns.get_campaign(cid).get("character_ids", []) as Array).has(id), "member of the campaign")
	# ---- level-up assistant: Wizard 1 (multiclass) → level 5
	var s := SheetSession.open(id)
	var wl := WizardLevel.make(s)
	add_child(wl)
	wl.set_step_value("class", "class", "wizard")
	check((wl.step("class") as StepLevel).class_info("wizard")["ok"], "INT 13: the wizard multiclass is allowed")
	wl.set_step_value("hp", "hp_how", "avg")
	for sid: String in wl.step_ids():
		if wl.step(sid) is StepLevel:
			fill(wl, sid, (wl.step(sid) as StepLevel).choice_filter())
	eq(wl.all_errors(), {}, "level-up plan complete")
	var r2 := wl.finish()
	check(bool(r2.get("ok", false)), "level-up assistant finishes: %s" % str(r2.get("error", "")))
	wl.queue_free()
	s.flush()
	ch = Campaigns.get_character(id)
	eq([Store.i(ch.get("level")), str(ch.get("class_name", ""))], [5, "Fighter 4 / Wizard 1"], "level 5 multiclass")
	eq(PeopleUtil.class_line(ch), "Fighter 4 / Wizard 1", "people line of the multiclass")
	eq(Store.i(ch.get("hp_max")), 40 + 4 + 2 + 1, "HP + wizard average 4 + CON 2 + Dwarven Toughness 1")
	var slots := _slot_max(s.derived)
	eq(slots, [2], "Wizard 1: two 1st-level slots")
	eq(SaveBonus.class_levels(ch), {"fighter": 4, "wizard": 1}, "SaveBonus.class_levels")
	# ---- long rest with the calendar box
	check(bool(s.act("damage", {"amount": 9}).get("ok", false)), "damage")
	check(bool(s.act("use_slot", {"level": 1, "delta": 1}).get("ok", false)), "slot used")
	s.flush()
	var t0 := CampaignCalendar.now(cid)
	var d := RestDialog.make(s, true)
	add_child(d)
	check(d.calendar_check != null and d.calendar_check.visible and not d.calendar_check.button_pressed, "calendar box shown, off")
	d.calendar_check.button_pressed = true
	var rr := d.apply()
	check(bool(rr.get("ok", false)) and bool(rr.get("calendar", false)), "ticked long rest")
	d.queue_free()
	eq(CampaignCalendar.now(cid) - t0, 480, "the calendar moved 8 hours")
	s.flush()
	ch = Campaigns.get_character(id)
	eq(Store.i(ch.get("hp")), Store.i(ch.get("hp_max")), "long rest: HP back")
	eq(Store.i((SheetDoc.sheet(ch).get("slots_used", {}) as Dictionary).get("1", 0)), 0, "long rest: slot back")
	s.close()
	var src := ch.duplicate(true)
	# ---- export
	var home := App.workspace
	var out_dir := home + "-e2e-out"
	DirAccess.make_dir_recursive_absolute(out_dir)
	var path := out_dir.path_join("brom.timp")
	var b := Packages.build(path, {"title": "Brom E2E", "author": "Tests", "version": "1.0", "no_record": true}, [["characters", id]])
	check(bool(b.get("ok", false)), "package built (%s)" % str(b.get("error", "")))
	eq(int(b.get("entries", 0)), 1, "built-in template + official rules: only the character")
	# ---- import into a fresh workspace
	App.set_workspace(home + "-e2e-fresh")
	await Library.wait_idle()
	await frames(2)
	check(Campaigns.list_characters().is_empty(), "fresh workspace")
	await install_from_index()
	var res := Packages.install(Packages.inspect(path))
	eq([int(res.get("made", 0)), int(res.get("failed", 0))], [1, 0], "character imported")
	var imp: Dictionary = {}
	for x: Dictionary in Campaigns.list_characters():
		if str(x.get("name", "")) == "Brom E2E":
			imp = x
	check(not imp.is_empty(), "imported character found")
	if not imp.is_empty():
		await after_import(imp, src)
	App.set_workspace(home)
	await Library.wait_idle()
	await frames(2)
	check(not Campaigns.get_character(id).is_empty(), "back home")


func after_import(imp: Dictionary, src: Dictionary) -> void:
	var id := str(imp["id"])
	var s := SheetSession.open(id)
	check(s != null and s.helper_available(), "imported sheet opens with the rules helper")
	if s == null:
		return
	for k: String in ["level", "class_name", "hp_max", "ac", "abilities", "save_proficiencies", "speed", "init_bonus"]:
		eq(s.doc.get(k), src.get(k), "import keeps %s" % k)
	eq((SheetDoc.sheet(s.doc).get("levels", []) as Array).size(), 5, "five levels on the sheet")
	eq(Store.i(SheetDoc.sheet(s.doc).get("rev", -1)), 0, "export reset the revision")
	check(not s.doc.has("death_saves"), "not dying")
	s.close()
	# ---- print
	var html_path := SheetPrint.write(id)
	check(not html_path.is_empty() and FileAccess.file_exists(html_path), "print file written")
	var html := FileAccess.get_file_as_string(html_path)
	check(html.contains("Brom E2E") and html.contains("SRD 5.2.1"), "print has the name and the rules attribution")
	# ---- phone snapshot: can_tick per running campaign
	var c := Campaigns.create_campaign("E2E table")
	PeopleUtil.set_membership(c, id, true)
	Campaigns.save_campaign(c)
	var sess := Campaigns.create_session(str(c["id"]))
	var sc := Campaigns.create_scene(str(c["id"]), str(sess["id"]))
	Play.start_scene(sc)
	await frames(2)
	eq(RemoteApi.running_campaign_id(), str(c["id"]), "the table campaign runs")
	var allow := {"hp": false, "dice": true}
	var g := RemoteApi.player_command(id, "sheet.get", {}, allow, "player")
	check(bool(g.get("ok", false)), "phone sheet.get")
	if bool(g.get("ok", false)):
		check(not bool(g["sheet"].get("can_tick", true)) and _cmd_rows(g["sheet"]) == 0, "can_tick off by default: no tick rows")
	check(str(RemoteApi.player_command(id, "sheet.slot", {"level": 1, "delta": 1}, allow).get("error", "")) == "not allowed", "slot tick refused")
	(CampaignRules.of(str(c["id"]))["on"] as Dictionary)["phone_sheet"] = true
	Campaigns.save_campaign(Campaigns.get_campaign(str(c["id"])))
	g = RemoteApi.player_command(id, "sheet.get", {}, allow, "player")
	check(bool(g.get("ok", false)) and bool(g["sheet"].get("can_tick", false)) and _cmd_rows(g["sheet"]) > 0, "phone_sheet on: can_tick and tick rows")
	var t := RemoteApi.player_command(id, "sheet.slot", {"level": 1, "delta": 1}, allow)
	check(bool(t.get("ok", false)), "slot ticked from the phone (%s)" % str(t.get("error", "")))
	eq(Store.i((SheetDoc.sheet(Campaigns.get_character(id)).get("slots_used", {}) as Dictionary).get("1", 0)), 1, "the tick is saved")
	check(Store.i(RemoteApi.character_view(Campaigns.get_character(id)).get("sheet_rev", 0)) > 0, "sheet_rev grows")
	Play.stop()
	await frames(2)


func _cmd_rows(snap: Dictionary) -> int:
	var n := 0
	for sec: Variant in snap.get("sections", []):
		for row: Variant in (sec as Dictionary).get("rows", []):
			if row is Dictionary and (row as Dictionary).has("cmd"):
				n += 1
	return n


func _slot_max(d: Dictionary) -> Array:
	var out: Array = []
	for sl: Variant in d.get("slots", []):
		if sl is Dictionary and int((sl as Dictionary).get("max", 0)) > 0:
			out.append(int(sl["max"]))
	return out

# ================================================================ 5E 2014

func _ok(r: Dictionary, what: String) -> Dictionary:
	if not bool(r.get("ok", false)):
		failures += 1
		print("TEST FAIL: %s refused: %s %s" % [what, str(r.get("error", "")), str(r.get("errors", []))])
	return r["doc"]


func test_2014() -> void:
	var rs := RuleSets.get_set("dnd5e-2014")
	var doc := CharBuild.new_doc("Durgan E2E", rs.id, rs.id, true)
	doc = _ok(CharBuild.set_species(doc, rs, {"ref": "dwarf", "lineage": "hill-dwarf"}), "hill dwarf")
	doc = _ok(CharBuild.set_abilities(doc, rs, {"method": "standard", "base": {"str": 12, "dex": 10, "con": 14, "int": 13, "wis": 15, "cha": 8}}), "abilities")
	doc = _ok(CharBuild.add_level(doc, rs, {"class": "cleric", "hp_how": "avg", "subclass": "life-domain"}), "cleric 1")
	doc = _ok(CharBuild.add_level(doc, rs, {"class": "cleric", "hp_how": "avg"}), "cleric 2")
	doc = _ok(CharBuild.add_level(doc, rs, {"class": "cleric", "hp_how": "avg"}), "cleric 3")
	check(bool(Multiclass.can_add(doc, rs, "wizard").get("ok", false)), "WIS 16 / INT 13: the wizard multiclass is allowed")
	doc = _ok(CharBuild.add_level(doc, rs, {"class": "wizard", "hp_how": "avg"}), "wizard 1")
	doc = _ok(CharBuild.add_level(doc, rs, {"class": "wizard", "hp_how": "avg", "subclass": "school-of-evocation"}), "wizard 2")
	Campaigns.save_character(doc)
	var id := str(doc["id"])
	var s := SheetSession.open(id)
	check(s != null, "2014 session opens")
	if s == null:
		return
	s.edited([])
	s.flush()
	var ch := Campaigns.get_character(id)
	eq(str(ch.get("class_name", "")), "Cleric 3 / Wizard 2", "2014 class text")
	var d := s.derived
	eq(int(d["abilities"]["con"]["score"]), 16, "CON 14 + 2 (dwarf)")
	eq(int(d["abilities"]["wis"]["score"]), 16, "WIS 15 + 1 (hill dwarf)")
	eq(_slot_max(d), [4, 3, 2], "Cleric 3 / Wizard 2: multiclass caster level 5 → slots 4 / 3 / 2")
	eq(Multiclass.caster_level({"cleric": 3, "wizard": 2}, rs, {}), 5, "caster level 5")
	eq(Multiclass.slots({"paladin": 3, "wizard": 2}, rs, {}).filter(func(x: Variant) -> bool: return int(x) > 0), [4, 2],
		"2014 Paladin 3 / Wizard 2 (half caster rounded down): slots 4 / 2")
	var hd: Dictionary = d.get("hit_dice", {})
	eq([int((hd.get("d8", {}) as Dictionary).get("max", 0)), int((hd.get("d6", {}) as Dictionary).get("max", 0))], [3, 2], "hit dice 3 d8 + 2 d6")
	# all hit dice spent, then a long rest: half of 5 (rounded down, min 1) = 2 come back
	s.doc["sheet"]["hit_dice_spent"] = {"d8": 3, "d6": 2}
	s.doc["hp"] = 1
	s.edited(["sheet.hit_dice_spent", "hp"])
	var rd := RestDialog.make(s, true)
	add_child(rd)
	check(rd.calendar_check == null or not rd.calendar_check.visible, "no campaign: no calendar box")
	var rr := rd.apply()
	check(bool(rr.get("ok", false)), "2014 long rest")
	rd.queue_free()
	s.flush()
	var spent: Dictionary = SheetDoc.sheet(Campaigns.get_character(id)).get("hit_dice_spent", {})
	var left := 0
	for k: Variant in spent:
		left += Store.i(spent[k])
	eq(left, 3, "2014: 2 of 5 hit dice regained, 3 still spent (%s)" % str(spent))
	eq(Store.i(Campaigns.get_character(id).get("hp")), Store.i(Campaigns.get_character(id).get("hp_max")), "2014 long rest: HP back")
	s.close()
