extends Node
## Smart folders outside the wiki list (decided 21 Dec 2026): ⌘K finds them (a row that opens the folder in the wiki, in
## Play a card with its entries), the wiki panel in Play lists them (folded, with their entries as the panel's rows), and
## a select field can take its choices from a smart folder (WikiSource kind "smart", chosen in the template editor).
## Also: number conditions of wiki sources (gt / ge / lt / le / between) and option labels on WikiSelect chips.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_smart_places_test.gd

var failures := 0
var _nav: Array = []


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
	get_window().size = Vector2i(1500, 900)
	await Library.wait_idle()
	App.navigate_requested.connect(func(view_id: String, args: Dictionary) -> void: _nav.append([view_id, args]))
	var d := _seed()
	test_quick(d)
	await test_quick_take(d)
	test_source(d)
	test_number_conditions(d)
	test_carry(d)
	await test_select(d)
	await test_tpl_editor(d)
	await test_play(d)
	print("wiki_smart_places_test: %d failure(s)" % failures)

# ================================================================ seeding

func _page(wid: String, kind: String, title: String, extra: Dictionary = {}, body: String = "", cid: String = "") -> String:
	var n := Wiki.create_page(wid, kind, title, body)
	var full := Notes.get_note(str(n["id"]))
	for k: String in extra:
		full["extra"][k] = extra[k]
	Notes.save_note(full)
	if not cid.is_empty():
		check(WikiScope.move(str(n["id"]), cid), "%s moves into its campaign" % title)
	return str(n["id"])


func _folder(wid: String, name: String, cat: String, items: Array) -> String:
	var f := WikiSmart.save_folder(wid, {"name": name, "category": cat, "rules": {"mode": "and", "not": false, "items": items}})
	check(not f.is_empty(), "folder %s is saved" % name)
	return str(f.get("id", ""))


func _r(field: String, op: String, value: Variant) -> Dictionary:
	return {"field": field, "op": op, "value": value, "not": false}


func _seed() -> Dictionary:
	var c1 := Campaigns.create_campaign("Smart places A")
	var cid1 := str(c1["id"])
	var wid := str(Wiki.world_of(cid1)["id"])
	var c2 := Campaigns.create_campaign("Smart places B", wid)
	var cid2 := str(c2["id"])
	var d := {"wid": wid, "cid1": cid1, "cid2": cid2}
	d["R"] = _page(wid, "region", "Schwertküste")
	d["N"] = _page(wid, "location", "Neverwinter", {"located_in": ["[[Schwertküste]]"], "population": 12000})
	d["H"] = _page(wid, "location", "Hafen", {"located_in": ["[[Neverwinter]]"], "population": "ca. 800"})
	d["K"] = _page(wid, "location", "Kleinbach", {"population": 350})
	d["inn"] = _page(wid, "location", "Hostile Inn")
	d["mara"] = _page(wid, "npc", "Mara", {"lives_in": ["[[Hafen]]"], "attitude": "hostile"})
	d["bram"] = _page(wid, "npc", "Bram", {"lives_in": ["[[Neverwinter]]"], "attitude": "friendly"})
	d["cora"] = _page(wid, "npc", "Cora", {"lives_in": ["[[Kleinbach]]"], "attitude": "hostile"})
	d["dax"] = _page(wid, "npc", "Dax", {"attitude": "hostile"}, "", cid1)
	d["eli"] = _page(wid, "npc", "Eli", {"attitude": "hostile"}, "", cid2)
	d["F_hostile"] = _folder(wid, "Hostile folk", "people", [_r("f:attitude", "is", ["opt/hostile"])])
	d["F_nw"] = _folder(wid, "Folk of Neverwinter", "people", [_r("position", "within", ["wiki/" + str(d["N"])])])
	d["F_big"] = _folder(wid, "Big towns", "places", [_r("f:population", "gt", 1000)])
	d["F_empty"] = _folder(wid, "Dragons", "people", [_r("title", "contains", "Drache")])
	return d


func _titles(rows: Array) -> Array:
	return rows.map(func(x: Dictionary) -> String: return str(x["label"] if x.has("label") else x["title"]))


func _smart_ids(rows: Array) -> Array:
	return rows.filter(func(r: Dictionary) -> bool: return str(r["kind"]) == "smart").map(func(r: Dictionary) -> String: return str(r["id"]))

# ================================================================ ⌘K

func test_quick(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid1"]
	var rows := WikiQuick.results("hostile", wid, cid)
	eq(_smart_ids(rows), [d["F_hostile"]], "⌘K finds a smart folder by its name")
	var row: Dictionary = rows.filter(func(r: Dictionary) -> bool: return str(r["kind"]) == "smart")[0] if not _smart_ids(rows).is_empty() else {}
	eq(int(row.get("count", -1)), 3, "with its count for the current campaign (Mara, Cora, Dax)")
	check(str(row.get("sub", "")).contains(I18n.t("Smart folder")) and str(row.get("sub", "")).contains(WikiSmart.category_label(wid, "people"))
		and str(row.get("sub", "")).contains(I18n.t("%d entries") % 3), "the row says smart folder · category · count (%s)" % str(row.get("sub", "")))
	eq(str(row.get("icon", "")), WikiSmart.DEFAULT_ICON, "and has the folder's icon")
	check(str(row.get("snippet", "")).contains(WikiSmart.field_label(wid, "people", "f:attitude")), "its rules as the second line")
	eq(str(rows[0]["id"]), d["inn"], "a title hit stays first")
	eq(str(rows[1]["kind"]), "smart", "the folder comes right after the title hits")
	var pages_after := rows.slice(2).filter(func(r: Dictionary) -> bool: return str(r["kind"]) == "page").map(func(r: Dictionary) -> String: return str(r["id"]))
	check(pages_after.has(d["mara"]), "field hits follow the folder")
	var all := _smart_ids(WikiQuick.results("ordner", wid, cid))
	eq(all.size(), 4, "“ordner” lists every folder of the world (%s)" % str(all))
	eq(_smart_ids(WikiQuick.results("folder", wid, cid)).size(), 4, "“folder” too")
	eq(_smart_ids(WikiQuick.results("smart", wid, cid)).size(), 4, "“smart” too")
	eq(_smart_ids(WikiQuick.results("ordn", wid, cid)).size(), 4, "the beginning of the word too")
	eq(_smart_ids(WikiQuick.results("folder big", wid, cid)), [d["F_big"]], "the other words narrow by name")
	eq(_smart_ids(WikiQuick.results("folder " + WikiSmart.category_label(wid, "places").to_lower(), wid, cid)), [d["F_big"]], "or by category")
	eq(_smart_ids(WikiQuick.results(WikiSmart.category_label(wid, "places").to_lower(), wid, cid)), [], "a category name alone finds no folder")
	eq(_smart_ids(WikiQuick.results("t:npc hostile", wid, cid)), [], "a type filter shows no folders")
	eq(_smart_ids(WikiQuick.results("#hostile", wid, cid)), [], "a tag filter shows no folders")
	eq(_smart_ids(WikiQuick.results("", wid, cid)), [], "nothing typed: no folders")
	var empty_row: Array = WikiQuick.results("dragons", wid, cid).filter(func(r: Dictionary) -> bool: return str(r["kind"]) == "smart")
	check(not empty_row.is_empty() and int(empty_row[0]["count"]) == 0, "the GM sees a folder without entries too")
	var other := _smart_ids(WikiQuick.results("hostile", wid, d["cid2"]))
	eq(other, [d["F_hostile"]], "in the other campaign too")
	var orow: Dictionary = WikiQuick.folder_row(wid, d["cid2"], WikiSmart.get_folder(wid, d["F_hostile"]))
	eq(int(orow["count"]), 3, "counted for that campaign (Mara, Cora, Eli)")


func test_quick_take(d: Dictionary) -> void:
	var host := Control.new()
	host.size = Vector2(1200, 800)
	get_tree().root.add_child(host)
	WikiQuick.toggle(host)
	await frames(2)
	var q := WikiQuick._open
	check(q != null, "⌘K opens")
	if q == null:
		host.queue_free()
		return
	q._wid = d["wid"]
	q._cid = d["cid1"]
	var row: Dictionary = WikiQuick.results("hostile", d["wid"], d["cid1"]).filter(func(r: Dictionary) -> bool: return str(r["kind"]) == "smart")[0]
	_nav.clear()
	q._take(row)
	await frames(2)
	eq(_nav.size(), 1, "taking a folder outside Play navigates once")
	if not _nav.is_empty():
		eq(str(_nav[0][0]), "wiki", "to the wiki")
		eq(_nav[0][1], {"smart_folder": d["F_hostile"], "world_id": d["wid"]}, "with the folder and its world")
	check(not WikiQuick.is_open(), "and ⌘K closes")
	host.queue_free()

# ================================================================ select fields

func _field(sources: Array, multi: bool = true) -> Dictionary:
	var srcs: Array = []
	for s: Dictionary in sources:
		srcs.append(WikiSource.clean_source(s))
	return {"key": "rival", "label": "Rival", "type": "select", "multi": multi, "sources": srcs}


func test_source(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid1"]
	check(WikiSource.KINDS.has("smart"), "smart is a source kind")
	eq(WikiSource.clean_source({"kind": "smart", "folder": " %s " % d["F_hostile"], "junk": 1}), {"kind": "smart", "folder": d["F_hostile"], "where": []},
		"clean_source keeps the folder (and where)")
	var tpl := WikiTpl.get_tpl(wid, "npc")
	var field := _field([{"kind": "smart", "folder": d["F_hostile"]}])
	var ctx := WikiSource.Ctx.new(wid, cid, Notes.get_note(d["bram"]), tpl)
	var cands := WikiSource.candidates(ctx, field)
	eq(_titles(cands), ["Cora", "Dax", "Mara"], "a smart source offers exactly the folder's entries")
	eq(_titles(cands), WikiSmart.pages(wid, d["F_hostile"], cid).map(func(p: Dictionary) -> String: return str(p["title"])), "the same as the folder shows")
	check(cands.all(func(c: Dictionary) -> bool: return str(c["ref"]).begins_with("wiki/") and str(c["kind"]) == "smart"), "as wiki refs")
	eq(_titles(WikiSource.candidates(WikiSource.Ctx.new(wid, cid, Notes.get_note(d["mara"]), tpl), field)), ["Cora", "Dax"], "never the page itself")
	eq(_titles(WikiSource.candidates(WikiSource.Ctx.new(wid, d["cid2"], Notes.get_note(d["bram"]), tpl), field)), ["Cora", "Eli", "Mara"],
		"the page's campaign decides")
	eq(_titles(WikiSource.candidates(WikiSource.Ctx.new(wid, "", Notes.get_note(d["bram"]), tpl), field)), ["Cora", "Mara"],
		"a world page without a campaign: world entries only")
	eq(_titles(WikiSource.candidates(ctx, field, "ma")), ["Mara"], "search text")
	check(WikiSource.fits(ctx, field, "wiki/" + str(d["mara"])), "fits(): a member fits")
	check(not WikiSource.fits(ctx, field, "wiki/" + str(d["bram"])), "fits(): a non-member does not")
	check(not WikiSource.fits(ctx, field, "wiki/" + str(d["eli"])), "fits(): a member of another campaign does not")
	check(not WikiSource.fits(ctx, field, "opt/hostile"), "fits(): an option does not")
	var gone := _field([{"kind": "smart", "folder": "no-such-folder"}])
	eq(WikiSource.candidates(ctx, gone).size(), 0, "an unknown folder offers nothing")
	check(not WikiSource.fits(ctx, gone, "wiki/" + str(d["mara"])), "and nothing fits it")
	# where filters on top of the folder
	var nw_hostile := _field([{"kind": "smart", "folder": d["F_nw"], "where": [{"field": "attitude", "op": "is", "value": "hostile"}]}])
	eq(_titles(WikiSource.candidates(WikiSource.Ctx.new(wid, cid, {}, tpl), nw_hostile)), ["Mara"], "a filter on top of the folder")
	check(not WikiSource.fits(ctx, nw_hostile, "wiki/" + str(d["bram"])), "fits() follows the filter")
	# a smart folder of places as the source of an NPC field
	eq(_titles(WikiSource.candidates(ctx, _field([{"kind": "smart", "folder": d["F_big"]}]))), ["Neverwinter"], "a folder of another category")
	# follows changes
	var b := Notes.get_note(d["bram"])
	b["extra"]["attitude"] = "hostile"
	Notes.save_note(b)
	var ctx2 := WikiSource.Ctx.new(wid, cid, Notes.get_note(d["cora"]), tpl)
	eq(_titles(WikiSource.candidates(ctx2, field)), ["Bram", "Dax", "Mara"], "a page that comes into the folder is offered")
	b = Notes.get_note(d["bram"])
	b["extra"]["attitude"] = "friendly"
	Notes.save_note(b)
	check(not WikiSource.fits(WikiSource.Ctx.new(wid, cid), field, "wiki/" + str(d["bram"])), "and no longer fits when it leaves")


## A template whose select field takes a smart folder goes to another world (copy, package): the folder comes along.
func test_carry(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var t := WikiTpl.get_tpl(wid, "npc")
	var f := WikiTpl.add_field(t, "Nemesis", "select")
	f["sources"] = [WikiSource.clean_source({"kind": "smart", "folder": d["F_hostile"]})]
	WikiTpl.save_tpl(wid, t)
	var key := str(f["key"])
	var src_of := func(w: String, k: String) -> Dictionary:
		var ff := WikiTpl.find_field(WikiTpl.get_tpl(w, k), key)
		var ss: Array = ff.get("sources", []) if not ff.is_empty() else []
		return ss[0] if not ss.is_empty() else {}
	eq(str(src_of.call(wid, "npc").get("folder", "")), d["F_hostile"], "carry: the field is saved")
	var w2 := str(Wiki.create_world("Carry target")["id"])
	var first: Array = []
	eq(WikiTpl.copy_to_world(wid, "npc", w2, "replace", first), "npc", "copied to another world")
	eq(WikiSmart.report_text(first), "", "a folder whose rules name no page: nothing to tell")
	var src: Dictionary = src_of.call(w2, "npc")
	var there := WikiSmart.get_folder(w2, str(src.get("folder", "")))
	check(not there.is_empty() and str(there["name"]) == "Hostile folk" and str(there["category"]) == "people", "the folder is copied into the target world")
	check(str(src.get("folder", "")) != d["F_hostile"], "…with an id of its own")
	eq(there.get("rules"), WikiSmart.get_folder(wid, d["F_hostile"])["rules"], "…and its rules")
	check(not src.has(WikiSmart.SOURCE_DEF), "…no package data left in the source")
	WikiTpl.copy_to_world(wid, "npc", w2, "replace")
	eq(WikiSmart.list(w2).size(), 1, "copying again reuses the folder")
	var both := WikiTpl.copy_to_world(wid, "npc", wid, "both")
	eq(str(src_of.call(wid, both).get("folder", "")), d["F_hostile"], "a copy in the same world keeps the source")
	WikiTpl.delete_tpl(wid, both)
	# a package: the folder travels in the source and is made in the target world
	var ex := PkgTemplates.export_entry("%s/npc" % wid, PkgAreas.Export.new())
	var exported: Dictionary = WikiTpl.find_field(ex["data"]["template"], key)["sources"][0]
	eq(str((exported.get(WikiSmart.SOURCE_DEF, {}) as Dictionary).get("name", "")), "Hostile folk", "export: the source carries its folder")
	var w3 := str(Wiki.create_world("Package target")["id"])
	var im := PkgAreas.Import.new()
	im.world_id = w3
	im.manifest = {"id": "carry-package"}
	var got := PkgTemplates.import_entry("%s/npc" % wid, ex["data"], im)
	eq(got, "%s/npc" % w3, "import into a world with the unchanged standard template")
	var isrc: Dictionary = src_of.call(w3, "npc")
	var made := WikiSmart.get_folder(w3, str(isrc.get("folder", "")))
	check(not made.is_empty() and str(made["name"]) == "Hostile folk", "import: the folder is made in the target world")
	check(not isrc.has(WikiSmart.SOURCE_DEF), "…the stored source has no package data")
	check(PkgTemplates.update_entry("%s/npc" % wid, ex["data"], im, "%s/npc" % w3), "update of the package")
	eq(WikiSmart.list(w3).size(), 1, "…reuses the folder")
	# a folder whose category the target world does not have: the category is carried along, the source stays
	var cat := WikiTpl.add_category(wid, "Monsters of the deep")
	var deep := WikiSmart.save_folder(wid, {"name": "Deep ones", "category": cat, "rules": {}})
	var t2 := WikiTpl.get_tpl(wid, "npc")
	WikiTpl.find_field(t2, key)["sources"] = [WikiSource.clean_source({"kind": "smart", "folder": str(deep["id"])})]
	WikiTpl.save_tpl(wid, t2)
	var w4 := str(Wiki.create_world("No such category")["id"])
	var report: Array = []
	WikiTpl.copy_to_world(wid, "npc", w4, "replace", report)
	var dsrc: Dictionary = src_of.call(w4, "npc")
	var dmade := WikiSmart.get_folder(w4, str(dsrc.get("folder", "")))
	check(not dmade.is_empty() and str(dmade["name"]) == "Deep ones", "a folder of a category the world lacks still comes along")
	eq(str(dmade.get("category", "")), cat, "…its category is made there with the same id")
	eq(WikiSmart.category_label(w4, cat), "Monsters of the deep", "…and its label")
	check(WikiSmart.report_text(report).contains("Monsters of the deep"), "…and the GM hears of it (%s)" % WikiSmart.report_text(report))
	# clean up: the NPC template of the test world as before
	var t3 := WikiTpl.get_tpl(wid, "npc")
	WikiTpl.remove_field(t3, key)
	WikiTpl.save_tpl(wid, t3)
	WikiSmart.delete_folder(wid, str(deep["id"]))
	WikiTpl.delete_category(wid, cat)


func test_number_conditions(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var ctx := WikiSource.Ctx.new(wid, d["cid1"], {}, WikiTpl.get_tpl(wid, "npc"))
	var towns := func(op: String, value: Variant) -> Array:
		var f := _field([{"kind": "wiki", "templates": ["location"], "where": [{"field": "population", "op": op, "value": value}]}])
		var out := _titles(WikiSource.candidates(ctx, f))
		out.sort()
		return out
	for op: String in ["gt", "ge", "lt", "le", "between"]:
		check(WikiSource.OPS.has(op) and WikiTplEditor.OP_LABELS.has(op), "number op %s exists and has a label" % op)
	eq(towns.call("gt", "1000"), ["Neverwinter"], "gt: numbers and numbers read from text")
	eq(towns.call("ge", "800"), ["Hafen", "Neverwinter"], "ge")
	eq(towns.call("lt", "800"), ["Kleinbach"], "lt (a page without a number never passes)")
	eq(towns.call("le", "800"), ["Hafen", "Kleinbach"], "le")
	eq(towns.call("between", "300..1000"), ["Hafen", "Kleinbach"], "between as text min..max")
	eq(towns.call("between", ["", "500"]), ["Kleinbach"], "between with an open end")
	eq(towns.call("between", "1.000 – 20.000"), ["Neverwinter"], "between with German groups and a dash")
	eq(towns.call("between", "300-1000"), ["Hafen", "Kleinbach"], "between with a hyphen and no spaces")
	eq(towns.call("between", "1.000-20.000"), ["Neverwinter"], "…with German groups")
	eq(WikiSource._range_ends("-5-10"), ["-5", "10"], "a minus before the first number stays its sign")
	eq(WikiSource._range_ends("-5--3"), ["-5", "-3"], "…and before the second")
	eq(WikiSource._range_ends("Stufe-3"), ["Stufe-3", ""], "a hyphen after a word is no range")
	eq(towns.call("gt", ""), ["Hafen", "Hostile Inn", "Kleinbach", "Neverwinter"], "an empty value does not filter")
	eq(towns.call("gt", "viele"), [], "a value without a number lets nothing pass")
	var f := _field([{"kind": "wiki", "templates": ["location"], "where": [{"field": "population", "op": "gt", "value": "1000"}]}])
	check(WikiSource.fits(ctx, f, "wiki/" + str(d["N"])) and not WikiSource.fits(ctx, f, "wiki/" + str(d["K"])), "fits() with a number op")


func test_select(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var tpl := WikiTpl.get_tpl(wid, "npc")
	var att := WikiTpl.find_field(tpl, "attitude")
	var field := _field([(att["sources"] as Array)[0], {"kind": "smart", "folder": d["F_hostile"]}])
	var ctx := WikiSource.Ctx.new(wid, d["cid1"], Notes.get_note(d["bram"]), tpl)
	var sel := WikiSelect.new().setup(ctx, field, ["opt/friendly", "wiki/" + str(d["mara"]), "wiki/" + str(d["bram"])])
	add_child(sel)
	await frames(1)
	var chips: Array = sel.get_children().filter(func(c: Node) -> bool: return c is Button and str(c.name) != "Pick")
	var texts: Array = chips.map(func(c: Button) -> String: return c.text)
	eq(texts, [I18n.t("Friendly##attitude"), "Mara", "Bram"], "chips: an option shows its label, wiki refs their titles")
	eq(WikiSelect.option_label(field, "hostile"), I18n.t("Hostile##attitude"), "option_label")
	eq(WikiSelect.option_label(field, "grumpy"), "grumpy", "a value that is no option stays")
	if chips.size() == 3:
		check(not (chips[1] as Button).has_theme_color_override("font_color"), "a folder member fits")
		check((chips[2] as Button).has_theme_color_override("font_color"), "a page outside the folder is marked")
	sel.open_picker()
	await frames(2)
	var lists: Array = sel.find_children("*", "ItemList", true, false)
	check(not lists.is_empty(), "the picker opens")
	if not lists.is_empty():
		var list := lists[0] as ItemList
		var items: Array = []
		for i in list.item_count:
			items.append(list.get_item_text(i))
		check(items.has("Cora") and items.has("Dax") and items.has("✓ Mara") and not items.has("Eli"), "the picker lists the folder's entries (%s)" % str(items))
		check(items.has(I18n.t("Hostile##attitude")), "and the options")
	if sel._popup != null and is_instance_valid(sel._popup):
		sel._popup.hide()
	sel.queue_free()
	await frames(1)

# ================================================================ template editor

func _smart_option(ed: Node) -> OptionButton:
	var found: Array = ed.find_children("SmartFolder", "OptionButton", true, false)
	return found[0] as OptionButton if not found.is_empty() else null


func test_tpl_editor(d: Dictionary) -> void:
	var wid: String = d["wid"]
	check(WikiTplEditor.KIND_LABELS.has("smart"), "the template editor names the smart source")
	var ed := WikiTplEditor.new()
	ed.wid = wid
	ed.custom_minimum_size = Vector2(1000, 620)
	add_child(ed)
	ed.select("npc")
	await frames(2)
	var f := WikiTpl.add_field(ed.t, "Rival", "select")
	var key := str(f["key"])
	(WikiTpl.find_field(ed.t, key)["sources"] as Array).append({"kind": "smart", "folder": "", "where": []})
	ed._open_field = key
	ed._restructure()
	await frames(2)
	var o := _smart_option(ed)
	check(o != null, "a smart source shows a folder choice")
	if o == null:
		ed.queue_free()
		return
	eq(str(o.get_item_metadata(o.selected)), "", "nothing chosen yet")
	var heads: Array = []
	var ids: Array = []
	for i in o.item_count:
		if o.is_item_separator(i):
			heads.append(o.get_item_text(i))
		elif not str(o.get_item_metadata(i)).is_empty():
			ids.append(str(o.get_item_metadata(i)))
	eq(heads, [WikiSmart.category_label(wid, "people"), WikiSmart.category_label(wid, "places")], "grouped by category")
	eq(ids, [d["F_hostile"], d["F_nw"], d["F_empty"], d["F_big"]], "every folder of the world, in category order")
	var at := -1
	for i in o.item_count:
		if str(o.get_item_metadata(i)) == str(d["F_hostile"]):
			at = i
	o.select(at)
	o.item_selected.emit(at)
	await frames(3)
	var saved := WikiTpl.find_field(WikiTpl.get_tpl(wid, "npc"), key)
	var smart: Array = (saved.get("sources", []) as Array).filter(func(s: Dictionary) -> bool: return str(s["kind"]) == "smart")
	eq(smart.size(), 1, "the smart source is stored with the template")
	if not smart.is_empty():
		eq(str(smart[0].get("folder", "")), d["F_hostile"], "with the chosen folder")
	o = _smart_option(ed)
	check(o != null and str(o.get_item_metadata(o.selected)) == str(d["F_hostile"]), "the choice shows after the editor redraws")
	var prev: Array = ed.find_children("Preview", "Label", true, false)
	check(not prev.is_empty() and (prev[0] as Label).text.contains("Mara") and (prev[0] as Label).text.contains("Cora"), "the preview lists the folder's entries")
	ed.queue_free()
	await frames(1)
	# a new editor reads it back
	var ed2 := WikiTplEditor.new()
	ed2.wid = wid
	add_child(ed2)
	ed2.select("npc")
	ed2._open_field = key
	ed2._restructure()
	await frames(2)
	var o2 := _smart_option(ed2)
	check(o2 != null and str(o2.get_item_metadata(o2.selected)) == str(d["F_hostile"]), "the choice persists")
	# a deleted folder is shown as missing, not swapped for another
	var t := WikiTpl.get_tpl(wid, "npc")
	for s: Dictionary in WikiTpl.find_field(t, key)["sources"]:
		if str(s["kind"]) == "smart":
			s["folder"] = "gone-folder"
	WikiTpl.save_tpl(wid, t)
	ed2.select("npc")
	ed2._open_field = key
	ed2._restructure()
	await frames(2)
	o2 = _smart_option(ed2)
	check(o2 != null and str(o2.get_item_metadata(o2.selected)) == "gone-folder" and o2.get_item_text(o2.selected) == I18n.t("Missing smart folder"),
		"a missing folder stays chosen and says so")
	# the page editor offers the folder's entries for the new field
	var page_field := WikiTpl.find_field(WikiTpl.get_tpl(wid, "npc"), key)
	for s: Dictionary in page_field["sources"]:
		if str(s["kind"]) == "smart":
			s["folder"] = d["F_hostile"]
	var offered := _titles(WikiSource.candidates(WikiSource.Ctx.new(wid, d["cid1"], Notes.get_note(d["bram"]), WikiTpl.get_tpl(wid, "npc")), page_field))
	eq(offered, ["Cora", "Dax", "Mara"], "a stored field with a smart source lists the folder")
	ed2.queue_free()
	await frames(1)

# ================================================================ Play

func test_play(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid1"]
	var doc := Model.map("Gate", 2000, 1200)
	var item := Library.create_item("map", "Gate", {"doc": doc})
	var s := Campaigns.create_session(cid, "S1")
	var sc := Campaigns.create_scene(cid, str(s["id"]), "At the gate")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	sc = Campaigns.find_scene(str(sc["id"]))
	var view: Control = (load("res://play/play_view.gd") as GDScript).new()
	view.size = Vector2(1500, 900)
	add_child(view)
	Play.start_scene(sc)
	await frames(4)
	var panel := view.find_children("*", "PlayWikiPanel", true, false)[0] as PlayWikiPanel
	panel.rebuild()
	var box_list: Array = panel.find_children("SmartFolders", "VBoxContainer", true, false)
	check(not box_list.is_empty(), "the wiki tab has a smart folder section")
	if box_list.is_empty():
		Play.stop()
		view.queue_free()
		return
	var box := box_list[0] as VBoxContainer
	var folder_buttons := func() -> Array:
		return box.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.has_meta("smart_folder"))
	var fb: Array = folder_buttons.call()
	eq(fb.map(func(b: Button) -> String: return str(b.get_meta("smart_folder"))), [d["F_hostile"], d["F_nw"], d["F_big"]],
		"folders with entries in the campaign, in their order (an empty one is left out)")
	check(box.find_children("*", "Label", true, false).any(func(l: Label) -> bool: return l.text == tr("Smart folders").to_upper()), "under a heading")
	var row_titles := func() -> Array:
		return box.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return not b.has_meta("smart_folder") and not b.text.is_empty()).map(
			func(b: Button) -> String: return b.text)
	eq(row_titles.call(), [], "folded: no entries")
	var counts: Array = box.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)
	check(counts.has("3") and counts.has("2") and counts.has("1"), "each folder shows its count (%s)" % str(counts))
	(fb[0] as Button).pressed.emit()
	await frames(2)
	eq(row_titles.call(), ["Cora", "Dax", "Mara"], "unfolded: the folder's entries as rows")
	check(box.find_children("*", "Button", true, false).any(func(b: Button) -> bool: return b.tooltip_text.contains("–") and b.text.is_empty()),
		"the rows have the knowledge eye")
	fb = folder_buttons.call()
	(fb[0] as Button).pressed.emit()
	await frames(2)
	eq(row_titles.call(), [], "folded again")
	# a token that changes nothing for the tab does not rebuild it
	panel._stale = false
	Play.tokens_changed.emit()
	check(not panel._stale, "a token change without NPC changes does not rebuild the tab")
	var t := Model.token("Guard")
	t["kind"] = "npc"
	t["id"] = "guard1"
	t["pos"] = Store.arr(Vector2(300, 300))
	Play.add_token(t)
	check(panel._stale or panel._queued, "a new NPC token rebuilds it")
	# ⌘K in Play: the folder opens as a card, Play stays
	var host := Control.new()
	host.size = Vector2(1200, 800)
	get_tree().root.add_child(host)
	WikiQuick.toggle(host, view)
	await frames(2)
	var q := WikiQuick._open
	var cards: WikiCardHost = view.call("wiki_cards")
	cards.close_all()
	await frames(1)
	if q != null:
		q._wid = wid
		q._cid = cid
		_nav.clear()
		var row: Dictionary = WikiQuick.results("hostile", wid, cid).filter(func(r: Dictionary) -> bool: return str(r["kind"]) == "smart")[0]
		q._take(row)
		await frames(3)
		eq(_nav.size(), 0, "in Play a folder does not leave Play")
		eq(cards.cards().size(), 1, "it opens as a card over the map")
		var card: WikiCard = cards.cards()[0] if not cards.cards().is_empty() else null
		if card != null:
			eq(card.folder_id, d["F_hostile"], "the folder's card")
			eq(card._title.text, "Hostile folk", "titled with its name")
			var entries: Array = card.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.has_meta("page_id"))
			eq(entries.map(func(b: Button) -> String: return b.text), ["Cora", "Dax", "Mara"], "listing its entries")
			var mara: Array = entries.filter(func(b: Button) -> bool: return b.text == "Mara")
			if not mara.is_empty():
				(mara[0] as Button).pressed.emit()
				await frames(3)
				eq(cards.cards().size(), 2, "an entry opens as a card of its own")
				check(cards.cards().any(func(c: WikiCard) -> bool: return c.page_id == str(d["mara"])), "the entry's page")
			cards.open_folder(wid, d["F_hostile"])
			eq(cards.cards().size(), 2, "the same folder comes to the front")
			# the card follows changes
			var b := Notes.get_note(d["bram"])
			b["extra"]["attitude"] = "hostile"
			Notes.save_note(b)
			await frames(3)
			entries = card.find_children("*", "Button", true, false).filter(func(x: Button) -> bool: return x.has_meta("page_id") and not x.is_queued_for_deletion())
			check(entries.map(func(x: Button) -> String: return x.text).has("Bram"), "a page that comes into the folder shows on the card")
			b = Notes.get_note(d["bram"])
			b["extra"]["attitude"] = "friendly"
			Notes.save_note(b)
	else:
		check(false, "⌘K opens over Play")
	cards.close_all()
	host.queue_free()
	Play.stop()
	await frames(2)
	view.queue_free()
	await frames(1)
