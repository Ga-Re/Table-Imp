extends Node
## Smart folders that travel with a template to another world (WikiSmart.carry_sources): the pages and campaigns their
## rules name follow by name (copy to a world) or by the ids a package import made (PkgTemplates / PkgWorld.finish);
## what has no match stays named and shows as missing ("Grauenfels (missing in this world)"), in describe() and the rule
## dialog, and is found by itself as soon as the world has it; a category the world lacks is carried along; the GM hears
## what could not be matched (report_text, the toast after "Copy to world" and after a package import).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_smart_carry_test.gd

var failures := 0
var _toasts: Array = []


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


func run() -> void:
	get_window().size = Vector2i(1400, 900)
	await Library.wait_idle()
	App.toast_requested.connect(func(t: String, kind: String) -> void: _toasts.append([t, kind]))
	var d := _seed()
	test_export(d)
	test_copy(d)
	await test_dialog(d)
	test_later(d)
	test_copy_again(d)
	await test_editor_message(d)
	test_category(d)
	test_category_impossible(d)
	test_own_category(d)
	test_report_once(d)
	test_same_missing(d)
	await test_dialog_width(d)
	test_package()
	print("wiki_smart_carry_test: %d failure(s)" % failures)

# ================================================================ seeding

func _page(wid: String, kind: String, title: String, extra: Dictionary = {}) -> String:
	var n := Wiki.create_page(wid, kind, title, "")
	var full := Notes.get_note(str(n["id"]))
	for k: String in extra:
		full["extra"][k] = extra[k]
	Notes.save_note(full)
	return str(n["id"])


func _r(field: String, op: String, value: Variant) -> Dictionary:
	return {"field": field, "op": op, "value": value, "not": false}


func _folder(wid: String, name: String, cat: String, items: Array) -> String:
	var f := WikiSmart.save_folder(wid, {"name": name, "category": cat, "rules": {"mode": "and", "not": false, "items": items}})
	check(not f.is_empty(), "folder %s is saved" % name)
	return str(f.get("id", ""))


## A select field with a smart source on template key of world wid. Returns the field key.
func _smart_field(wid: String, tpl_key: String, label: String, folder: String) -> String:
	var t := WikiTpl.get_tpl(wid, tpl_key)
	var f := WikiTpl.add_field(t, label, "select")
	f["sources"] = [WikiSource.clean_source({"kind": "smart", "folder": folder})]
	WikiTpl.save_tpl(wid, t)
	return str(f["key"])


func _source_folder(wid: String, tpl_key: String, field_key: String) -> String:
	var f := WikiTpl.find_field(WikiTpl.get_tpl(wid, tpl_key), field_key)
	for s: Variant in f.get("sources", []):
		if s is Dictionary and str((s as Dictionary).get("kind", "")) == "smart":
			return str((s as Dictionary).get("folder", ""))
	return ""


func _missing(name: String) -> String:
	return I18n.t("%s (missing in this world)") % name


func _seed() -> Dictionary:
	var c1 := Campaigns.create_campaign("Kampagne Eins")
	var cid1 := str(c1["id"])
	var wa := str(Wiki.world_of(cid1)["id"])
	Wiki.rename_world(wa, "Welt A")
	var cid2 := str(Campaigns.create_campaign("Nur in A", wa)["id"])
	var d := {"wa": wa, "cid1": cid1, "cid2": cid2}
	d["N"] = _page(wa, "location", "Neverwinter")
	d["G"] = _page(wa, "location", "Grauenfels")
	d["H"] = _page(wa, "location", "Hafen")
	d["K"] = _page(wa, "location", "Kleinbach")
	_page(wa, "npc", "Mara", {"lives_in": ["[[Hafen]]"]})
	# "Fährleute": names pages (refs and a bare id, in a nested "not" group) and campaigns
	d["F_ferry"] = _folder(wa, "Fährleute", "people", [
		_r("position", "within", ["wiki/" + str(d["N"]), "wiki/" + str(d["G"])]),
		_r("f:lives_in", "is", ["wiki/" + str(d["H"])]),
		{"mode": "or", "not": true, "items": [_r("position", "within", [str(d["K"])]), _r("scope", "is", "campaign/" + cid2)]},
		_r("scope", "is", "campaign/" + cid1),
		_r("f:attitude", "is", ["opt/friendly"]),
	])
	d["F_grauen"] = _folder(wa, "Grauenfelser", "people", [_r("position", "within", ["wiki/" + str(d["G"])])])
	d["F_living"] = _folder(wa, "Here and now", "people", [_r("scope", "is", {"campaign": true})])
	d["k_ferry"] = _smart_field(wa, "npc", "Ferry", str(d["F_ferry"]))
	d["k_grauen"] = _smart_field(wa, "npc", "Neighbour", str(d["F_grauen"]))
	d["k_living"] = _smart_field(wa, "npc", "Local", str(d["F_living"]))
	# the target world: some of the same names, a campaign of the same name (other case)
	var wb := str(Wiki.create_world("Welt B")["id"])
	d["wb"] = wb
	d["N_b"] = _page(wb, "location", "Neverwinter")
	d["H_b"] = _page(wb, "region", "hafen")             # another template of the same category, the title in another case
	d["K_b"] = _page(wb, "npc", "Kleinbach")            # the same title in another category: no match
	d["cid_b"] = str(Campaigns.create_campaign("kampagne eins", wb)["id"])
	return d

# ================================================================ tests

func test_export(d: Dictionary) -> void:
	var def := WikiSmart.export_def(d["wa"], d["F_ferry"])
	var names: Dictionary = def.get("names", {})
	eq((names.get("wiki/" + str(d["G"]), {}) as Dictionary).get("title", ""), "Grauenfels", "export: a named page carries its title")
	eq((names.get("wiki/" + str(d["G"]), {}) as Dictionary).get("tpl", ""), "location", "…and its template")
	eq((names.get(str(d["K"]), {}) as Dictionary).get("title", ""), "Kleinbach", "…a bare page id too (in a nested group)")
	eq((names.get("campaign/" + str(d["cid2"]), {}) as Dictionary).get("kind", ""), "campaign", "a named campaign is marked as one")
	eq((names.get("campaign/" + str(d["cid2"]), {}) as Dictionary).get("title", ""), "Nur in A", "…with its name")
	check(not names.has("opt/friendly"), "options are no names")
	check((def.get("category_templates", []) as Array).has("npc"), "export: the category's templates")
	eq(WikiSmart.export_def(d["wa"], d["F_living"]).get("names", {}), {}, "a living value names nothing")


func _rule_values(f: Dictionary) -> Array:
	var items: Array = (f.get("rules", {}) as Dictionary).get("items", [])
	return items.map(func(it: Dictionary) -> Variant: return it.get("value") if not it.has("items") else (it["items"] as Array).map(
		func(x: Dictionary) -> Variant: return x.get("value")))


func test_copy(d: Dictionary) -> void:
	var wa: String = d["wa"]
	var wb: String = d["wb"]
	var report: Array = []
	eq(WikiTpl.copy_to_world(wa, "npc", wb, "replace", report), "npc", "copied to world B")
	var fid := _source_folder(wb, "npc", d["k_ferry"])
	var f := WikiSmart.get_folder(wb, fid)
	d["B_ferry"] = fid
	d["B_grauen"] = _source_folder(wb, "npc", d["k_grauen"])
	check(not f.is_empty() and fid != str(d["F_ferry"]), "the folder is copied into world B")
	var vals := _rule_values(f)
	eq(vals[0], ["wiki/" + str(d["N_b"]), "wiki/" + str(d["G"])], "a page of the same title and template is world B's; an unknown one stays")
	eq(vals[1], ["wiki/" + str(d["H_b"])], "a page of the same title (any case) in the same category is world B's")
	eq(vals[2], [[str(d["K"])], "campaign/" + str(d["cid2"])], "a page of that title in another category is no match (nested group)")
	eq(vals[3], "campaign/" + str(d["cid_b"]), "a campaign follows by name (any case)")
	eq(vals[4], ["opt/friendly"], "options stay")
	var miss: Array = (f.get("missing", {}) as Dictionary).keys()
	miss.sort()
	var want := ["wiki/" + str(d["G"]), str(d["K"]), "campaign/" + str(d["cid2"])]
	want.sort()
	eq(miss, want, "what has no match is kept with its name")
	eq(WikiSmart.missing_counts(f), [3, 3], "three rules name three missing things")
	var living := WikiSmart.get_folder(wb, _source_folder(wb, "npc", d["k_living"]))
	eq(_rule_values(living), [{"campaign": true}], "a living value stays as it is")
	check(not living.has("missing"), "…and misses nothing")
	# describe shows them as missing
	var text := WikiSmart.describe(wb, f, 400)
	for name: String in ["Grauenfels", "Kleinbach", "Nur in A"]:
		check(text.contains(_missing(name)), "describe: %s shows as missing (%s)" % [name, text])
	check(text.contains("Neverwinter") and text.contains("hafen") and text.contains("kampagne eins"), "describe: matched values by their names here")
	# the GM's message
	var msg := WikiSmart.report_text(report)
	check(msg.contains(I18n.t("%d rules in the smart folder “%s” point to entries that “%s” does not have.") % [3, "Fährleute", "Welt B"]),
		"report: three rules of “Fährleute” (%s)" % msg)
	check(msg.contains(I18n.t("A rule in the smart folder “%s” points to an entry that “%s” does not have.") % ["Grauenfelser", "Welt B"]),
		"report: one rule of “Grauenfelser”")
	check(msg.contains(I18n.t("Editing the folder shows which ones. They start working as soon as an entry with that name exists there.")), "report: what to do")
	check(not msg.contains("Here and now"), "report: a folder that found everything is not named")
	eq(WikiSmart.pages(wb, d["B_grauen"], "").size(), 0, "a folder whose page is missing finds nothing yet")


func _find_rows(n: Node, out: Array) -> void:
	if str(n.get_meta("smart", "")) == "rule":
		out.append(n)
	for ch: Node in n.get_children():
		_find_rows(ch, out)


func test_dialog(d: Dictionary) -> void:
	var wb: String = d["wb"]
	var ed := WikiSmartEditor.new().setup(wb, WikiSmart.get_folder(wb, d["B_ferry"]), "")
	add_child(ed)
	await frames(2)
	var chips: Array = ed.find_children("MissingRef", "Button", true, false)
	var texts: Array = chips.map(func(b: Button) -> String: return b.text)
	check(texts.has(_missing("Grauenfels")) and texts.has(_missing("Kleinbach")), "the dialog shows missing pages by name (%s)" % str(texts))
	check(chips.all(func(b: Button) -> bool: return b.has_theme_color_override("font_color") and not b.tooltip_text.is_empty()), "…marked, with a hint")
	var rows: Array = []
	_find_rows(ed, rows)
	var scope_texts: Array = []
	for row: Node in rows:
		var v := row.get_node_or_null("Value")
		if v is OptionButton:
			scope_texts.append((v as OptionButton).get_item_text((v as OptionButton).selected))
	check(scope_texts.has(_missing("Nur in A")), "a missing campaign shows by name in “applies to” (%s)" % str(scope_texts))
	check(scope_texts.any(func(t: String) -> bool: return t == "kampagne eins"), "the matched campaign by its name here")
	var pickers: Array = ed.find_children("RefPicker", "HFlowContainer", true, false)
	check(not pickers.is_empty() and (pickers[0] as WikiSelect).refs == ["wiki/" + str(d["N_b"])], "the picker holds only this world's pages")
	# removing a missing value: the folder no longer names it
	for b: Button in chips:
		if b.text == _missing("Kleinbach"):
			b.pressed.emit()
	await frames(1)
	var saved := ed.save()
	eq(_rule_values(saved)[2], [[], "campaign/" + str(d["cid2"])], "the removed value is gone from the rule")
	check(not (saved.get("missing", {}) as Dictionary).has(str(d["K"])), "…and no longer missing")
	check((saved.get("missing", {}) as Dictionary).has("wiki/" + str(d["G"])), "the others still are")
	eq(_rule_values(saved)[0], ["wiki/" + str(d["N_b"]), "wiki/" + str(d["G"])], "a missing value the GM keeps stays in its rule")
	ed.queue_free()
	await frames(1)


func test_later(d: Dictionary) -> void:
	var wb: String = d["wb"]
	var g_b := _page(wb, "location", "grauenfels")
	_page(wb, "npc", "Ida", {"lives_in": ["[[grauenfels]]"]})
	eq(WikiSmart.pages(wb, d["B_grauen"], "").map(func(p: Dictionary) -> String: return str(p["title"])), ["Ida"],
		"as soon as world B has the page, the folder finds its entries")
	var f := WikiSmart.get_folder(wb, d["B_grauen"])
	eq(_rule_values(f), [["wiki/" + g_b]], "the stored folder now names world B's page")
	check(not f.has("missing"), "…and misses nothing")
	# the other folder: its page by describe(), the campaign when world B gets one of that name
	check(not WikiSmart.describe(wb, WikiSmart.get_folder(wb, d["B_ferry"]), 400).contains(_missing("Grauenfels")), "describe finds the page too")
	var c := str(Campaigns.create_campaign("Nur in A", wb)["id"])
	WikiSmart.pages(wb, d["B_ferry"], "")
	var ferry := WikiSmart.get_folder(wb, d["B_ferry"])
	eq(_rule_values(ferry)[2], [[], "campaign/" + c], "a campaign of that name: the folder uses it")
	eq(_rule_values(ferry)[0], ["wiki/" + str(d["N_b"]), "wiki/" + g_b], "and the page")
	check(not ferry.has("missing"), "nothing misses any more")
	# speed: a folder that misses nothing costs nothing extra; one that misses something is cheap too
	var t := Time.get_ticks_usec()
	for i in 50:
		WikiSmart.describe(wb, ferry)
	check((Time.get_ticks_usec() - t) / 1000.0 < 200.0, "describe stays fast")


func test_copy_again(d: Dictionary) -> void:
	var before := WikiSmart.list(d["wb"]).size()
	var report: Array = []
	WikiTpl.copy_to_world(d["wa"], "npc", d["wb"], "replace", report)
	eq(WikiSmart.list(d["wb"]).size(), before, "copying again reuses the folders, even though they changed since")
	eq(_source_folder(d["wb"], "npc", d["k_ferry"]), d["B_ferry"], "…the same folder")
	eq(WikiSmart.report_text(report), "", "…and there is nothing to tell")


func test_editor_message(d: Dictionary) -> void:
	var wa: String = d["wa"]
	var own := WikiTpl.create(wa, "Fährmann", "", "people")
	var key := str(own["key"])
	_smart_field(wa, key, "Crew", d["F_ferry"])
	var w3 := str(Wiki.create_world("Welt C")["id"])
	var ed := WikiTplEditor.new()
	ed.wid = wa
	ed.custom_minimum_size = Vector2(1000, 620)
	add_child(ed)
	await frames(2)
	_toasts.clear()
	ed._copy_to(key, w3)
	await frames(1)
	check(_toasts.size() == 2, "copy to a world: two messages (%s)" % str(_toasts))
	if _toasts.size() == 2:
		eq(str(_toasts[0][1]), "success", "the copy")
		eq(str(_toasts[1][1]), "warning", "then what has no match")
		check(str(_toasts[1][0]).contains("Fährleute") and str(_toasts[1][0]).contains("Welt C"), "naming the folder and the world (%s)" % str(_toasts[1][0]))
	ed.queue_free()
	await frames(1)


func test_category(d: Dictionary) -> void:
	var wa: String = d["wa"]
	var cat := WikiTpl.add_category(wa, "Monsters of the deep")
	var deep_tpl := WikiTpl.create(wa, "Deep one", "", cat)
	var dk := str(deep_tpl["key"])
	var fid := _folder(wa, "Deep ones", cat, [_r("template", "is", dk)])
	var key := _smart_field(wa, "npc", "Prey", fid)
	var wd := str(Wiki.create_world("Welt D")["id"])
	WikiTpl.copy_to_world(wa, dk, wd)                  # the template is there, in no category
	eq(WikiTpl.category_of(wd, dk), WikiTplStd.MISC, "the template came without its category")
	_page(wd, dk, "Glub")
	var report: Array = []
	WikiTpl.copy_to_world(wa, "npc", wd, "replace", report)
	var made := WikiSmart.get_folder(wd, _source_folder(wd, "npc", key))
	check(not made.is_empty() and str(made["name"]) == "Deep ones", "the folder comes along although world D lacks its category")
	eq(str(made.get("category", "")), cat, "its category is made there (the same id, it was free)")
	eq(WikiSmart.category_label(wd, cat), "Monsters of the deep", "…with its label")
	eq(WikiTpl.category_of(wd, dk), cat, "…and its template that world D has")
	eq(WikiSmart.pages(wd, made, "").map(func(p: Dictionary) -> String: return str(p["title"])), ["Glub"], "so the source works there")
	check(WikiSmart.report_text(report).contains(I18n.t("The category “%s” was added to “%s” for the smart folder “%s”.") % ["Monsters of the deep", "Welt D", "Deep ones"]),
		"the GM hears of the new category (%s)" % WikiSmart.report_text(report))
	# a world that has the category under another name (renamed there): it is used, nothing is made
	var we := str(Wiki.create_world("Welt E")["id"])
	eq(WikiTpl.add_category(we, "Tiefseewesen", cat), cat, "add_category takes a wanted id when it is free")
	var before := WikiTpl.categories(we).size()
	var r2: Array = []
	WikiTpl.copy_to_world(wa, "npc", we, "replace", r2)
	var made2 := WikiSmart.get_folder(we, _source_folder(we, "npc", key))
	eq(str(made2.get("category", "")), cat, "the category of the same id is used")
	eq(WikiTpl.categories(we).size(), before, "…no category is made")
	check(not WikiSmart.report_text(r2).contains("Monsters of the deep"), "…and there is no news about it")
	var taken := WikiTpl.add_category(we, "Monsters of the deep", cat)
	check(taken != cat and not taken.is_empty(), "a wanted id that is taken: one from the label")
	var t := WikiTpl.get_tpl(wa, "npc")
	WikiTpl.remove_field(t, key)
	WikiTpl.save_tpl(wa, t)


func test_category_impossible(d: Dictionary) -> void:
	var wa: String = d["wa"]
	var loose := WikiTpl.create(wa, "Loose thing")           # in no category: "Other"
	eq(WikiTpl.category_of(wa, str(loose["key"])), WikiTplStd.MISC, "a template in no category")
	var fid := _folder(wa, "Loose things", WikiTplStd.MISC, [])
	var key := _smart_field(wa, "npc", "Thing", fid)
	var wf := str(Wiki.create_world("Welt F")["id"])
	var report: Array = []
	WikiTpl.copy_to_world(wa, "npc", wf, "replace", report)
	eq(_source_folder(wf, "npc", key), fid, "a folder that cannot be made there: the source stays (shown as missing), never dropped")
	check(WikiSmart.report_text(report).contains(I18n.t("The smart folder “%s” could not be taken along to “%s”. “Templates & categories” shows it as missing.")
		% ["Loose things", "Welt F"]), "…and the GM hears of it (%s)" % WikiSmart.report_text(report))
	var t := WikiTpl.get_tpl(wa, "npc")
	WikiTpl.remove_field(t, key)
	WikiTpl.save_tpl(wa, t)


## A package (an adventure: its campaign, its world's pages, the changed NPC template): the folder's values follow the
## ids the import made — not the target world's own page of the same title — and the GM hears what has no match.
func test_package() -> void:
	var c := Campaigns.create_campaign("Fährzeit")
	var cid := str(c["id"])
	var wp := str(Wiki.world_of(cid)["id"])
	Wiki.rename_world(wp, "Welt P")
	var only := str(Campaigns.create_campaign("Nur in P", wp)["id"])
	var g := _page(wp, "location", "Grauenfels")
	var fid := _folder(wp, "Fährleute", "people", [
		_r("position", "within", ["wiki/" + g]),
		_r("scope", "is", "campaign/" + cid),
		{"mode": "or", "not": true, "items": [_r("scope", "is", "campaign/" + only)]},
	])
	var key := _smart_field(wp, "npc", "Ferry", fid)
	var path := App.cache_dir("smart_carry").path_join("ferry.timp")
	var b := Packages.build(path, {"title": "Ferry adventure", "author": "GM"}, [["campaign", cid]])
	check(bool(b["ok"]), "the package is built (%s)" % str(b.get("error", "")))
	var pre := Packages.inspect(str(b["path"]))
	check((pre.get("entries", []) as Array).any(func(e: Dictionary) -> bool: return str(e["area"]) == "templates"), "it holds the NPC template")
	# the target world has a page of the same title (another template, same category) and a campaign of the same name
	var wc := str(Wiki.create_world("Welt C2")["id"])
	var own_g := _page(wc, "region", "Grauenfels")
	var own_c := str(Campaigns.create_campaign("Fährzeit", wc)["id"])
	_toasts.clear()
	var res := Packages.install(pre, {"world_id": wc})
	check(bool(res["ok"]), "the package is installed")
	var new_g := ""
	for p: Dictionary in Wiki.pages(wc):
		if str((p.get("extra", {}) as Dictionary).get("dmc_pkg", "")).ends_with(":" + g):
			new_g = str(p["id"])
	var new_c := ""
	for e: Dictionary in res["entries"]:
		if str(e["area"]) == "campaign":
			new_c = str(e["local"])
	check(not new_g.is_empty() and new_g != own_g, "the package's page came as a page of its own")
	check(not new_c.is_empty() and new_c != own_c, "the package's campaign too")
	var f := WikiSmart.get_folder(wc, _source_folder(wc, "npc", key))
	check(not f.is_empty(), "the folder came along")
	var vals := _rule_values(f)
	eq(vals[0], ["wiki/" + new_g], "a page the package brought: its id there (not the world's own page of that title)")
	eq(vals[1], "campaign/" + new_c, "the campaign the package brought: its id there (not the world's own of that name)")
	eq(vals[2], ["campaign/" + only], "a campaign the package does not hold stays")
	eq((f.get("missing", {}) as Dictionary).keys(), ["campaign/" + only], "…named, as missing")
	var warn: Array = _toasts.filter(func(t: Array) -> bool: return str(t[1]) == "warning")
	check(not warn.is_empty() and str(warn[0][0]).contains(I18n.t("A rule in the smart folder “%s” points to an entry that “%s” does not have.") % ["Fährleute", "Welt C2"]),
		"the GM hears what has no match after the import (%s)" % str(_toasts))
	check(WikiSmart.describe(wc, f, 400).contains(_missing("Nur in P")), "describe shows it as missing")


## A template whose smart field uses a folder of the template's own category, copied to a world without that category:
## the category is carried along and the template goes into it too (else the folder would find nothing there).
func test_own_category(d: Dictionary) -> void:
	var wa: String = d["wa"]
	var cat := WikiTpl.add_category(wa, "Deep things")
	var dk := str(WikiTpl.create(wa, "Deep thing", "", cat)["key"])
	var fid := _folder(wa, "Deep rivals", cat, [_r("template", "is", dk)])
	var key := _smart_field(wa, dk, "Rival", fid)
	var wg := str(Wiki.create_world("Welt G")["id"])
	var report: Array = []
	eq(WikiTpl.copy_to_world(wa, dk, wg, "both", report), dk, "the template is copied")
	eq(WikiTpl.category_of(wg, dk), cat, "…into the category carried along for its own folder")
	_page(wg, dk, "Blubb")
	var made := WikiSmart.get_folder(wg, _source_folder(wg, dk, key))
	eq(WikiSmart.pages(wg, made, "").map(func(p: Dictionary) -> String: return str(p["title"])), ["Blubb"], "so its folder finds its entries")
	# a template the GM put into a category there stays where it is; a category the world lacks is not made
	var wh := str(Wiki.create_world("Welt H")["id"])
	WikiTpl.create(wh, "Ship", "", "trade")
	var ship := str(WikiTpl.create(wa, "Ship", "", "people")["key"])
	WikiTpl.copy_to_world(wa, ship, wh, "replace")
	eq(WikiTpl.category_of(wh, ship), "trade", "a template the GM placed there keeps its category")
	var loose := str(WikiTpl.create(wa, "Loose one", "", cat)["key"])
	var wi := str(Wiki.create_world("Welt I")["id"])
	WikiTpl.copy_to_world(wa, loose, wi)
	eq(WikiTpl.category_of(wi, loose), WikiTplStd.MISC, "a category the world lacks is not made for a plain copy")
	var cats_before := WikiTpl.categories(wi).size()
	WikiTpl.copy_to_world(wa, "location", wi, "replace")
	eq(WikiTpl.categories(wi).size(), cats_before, "…nor for a standard template")
	eq(WikiTpl.category_of(wi, "location"), "places", "a standard template stays in its category")


## One folder that serves fields of several templates (a package with both) is told of once.
func test_report_once(d: Dictionary) -> void:
	var wa: String = d["wa"]
	var p := _page(wa, "location", "Ödland")
	var fid := _folder(wa, "Ödländer", "people", [_r("position", "within", ["wiki/" + p])])
	var key := _smart_field(wa, "npc", "Waste", fid)
	var wl := str(Wiki.create_world("Welt L")["id"])
	WikiTpl.copy_to_world(wa, "npc", wl, "replace")
	var there := _source_folder(wl, "npc", key)
	eq(WikiSmart.missing_counts(WikiSmart.get_folder(wl, there)), [1, 1], "the folder misses one value there")
	var report: Array = [{"world": wl, "folder": there, "name": "Ödländer", "template": "npc"},
		{"world": wl, "folder": there, "name": "Ödländer", "template": "x_faehrmann", "category": "Waste folk"}]
	var text := WikiSmart.report_text(report)
	var line := I18n.t("A rule in the smart folder “%s” points to an entry that “%s” does not have.") % ["Ödländer", "Welt L"]
	eq(text.count(line), 1, "a folder of two templates: its line once (%s)" % text)
	eq(text.count(I18n.t("The category “%s” was added to “%s” for the smart folder “%s”.") % ["Waste folk", "Welt L", "Ödländer"]), 1,
		"…with the category one of them made")
	var failed: Array = [{"world": wl, "failed": true, "template": "npc"}, {"world": wl, "failed": true, "template": "x_other"}]
	eq(WikiSmart.report_text(failed).split("\n").size(), 2, "folders that could not be made: one line per template")
	var t := WikiTpl.get_tpl(wa, "npc")
	WikiTpl.remove_field(t, key)
	WikiTpl.save_tpl(wa, t)


## Two stored folders that miss the same value: each one takes it once the world has it (not only the first one).
func test_same_missing(d: Dictionary) -> void:
	var wa: String = d["wa"]
	var p := _page(wa, "location", "Nebelhain")
	var f1 := _folder(wa, "Nebel one", "people", [_r("position", "within", ["wiki/" + p])])
	var f2 := _folder(wa, "Nebel two", "people", [_r("position", "within", ["wiki/" + p])])
	var k1 := _smart_field(wa, "npc", "Mist one", f1)
	var k2 := _smart_field(wa, "npc", "Mist two", f2)
	var wj := str(Wiki.create_world("Welt J")["id"])
	WikiTpl.copy_to_world(wa, "npc", wj, "replace")
	var j1 := _source_folder(wj, "npc", k1)
	var j2 := _source_folder(wj, "npc", k2)
	check(j1 != j2 and not j1.is_empty() and not j2.is_empty(), "two folders there")
	_page(wj, "location", "Nebelhain")
	WikiSmart.pages(wj, WikiSmart.get_folder(wj, j1), "")
	WikiSmart.pages(wj, WikiSmart.get_folder(wj, j2), "")
	check(not WikiSmart.get_folder(wj, j1).has("missing"), "the first folder stores the page it found")
	check(not WikiSmart.get_folder(wj, j2).has("missing"), "…and the second one with the same missing value too")
	for k: String in [k1, k2]:
		var t := WikiTpl.get_tpl(wa, "npc")
		WikiTpl.remove_field(t, k)
		WikiTpl.save_tpl(wa, t)


## Missing values wrap with the picker: the rule dialog keeps its width however many there are.
func test_dialog_width(d: Dictionary) -> void:
	var wa: String = d["wa"]
	var ids: Array = []
	for title: String in ["Erster weit entfernter Ort am Rand der Welt", "Zweiter weit entfernter Ort", "Dritter Ort", "Vierter Ort"]:
		ids.append("wiki/" + _page(wa, "location", title))
	var fid := _folder(wa, "Far away", "people", [_r("position", "within", ids)])
	var key := _smart_field(wa, "npc", "Far", fid)
	var wk := str(Wiki.create_world("Welt K")["id"])
	WikiTpl.copy_to_world(wa, "npc", wk, "replace")
	var f := WikiSmart.get_folder(wk, _source_folder(wk, "npc", key))
	eq((f.get("missing", {}) as Dictionary).size(), 4, "four missing values")
	var ed := WikiSmartEditor.new().setup(wk, f, "")
	add_child(ed)
	await frames(2)
	var chips: Array = ed.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.has_meta("missing"))
	eq(chips.size(), 4, "the dialog shows them")
	check(ed.get_combined_minimum_size().x <= UI.s(800), "…and stays as wide as the dialog (%d)" % ed.get_combined_minimum_size().x)
	var long: Array = chips.filter(func(b: Button) -> bool: return b.text.begins_with("Erster"))
	check(not long.is_empty() and (long[0] as Button).get_combined_minimum_size().x <= UI.s(WikiSmartEditor.MISSING_CHIP_W) + 1,
		"a long name is cut (its whole name in the tooltip)")
	check(not long.is_empty() and (long[0] as Button).tooltip_text.contains("Erster weit entfernter Ort am Rand der Welt"), "…the tooltip names it")
	ed.queue_free()
	await frames(1)
	var t := WikiTpl.get_tpl(wa, "npc")
	WikiTpl.remove_field(t, key)
	WikiTpl.save_tpl(wa, t)
