extends Node
## gen/ review round 2 (docs/reports/fix-input/w7-gen.md "Round 2"), one regression block per finding:
##  R2-1 rows starting with "5.000" / "12:30" / "2.5" keep their number (also through the editor autosave)
##  R2-2 quick popup: Re-roll after a table roll rolls the table again (not a name)
##  R2-3 quick popup: table list follows created / deleted tables; a deleted table toasts instead of silence
##  R2-4 magic item sources: one compendium pass, cached per tab show, invalidated on Compendium.changed
##  R2-5 [[encounter:…]] references read the encounter tables once per roll (ctx cache)

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _rows(p: Dictionary) -> Array:
	var out: Array = []
	for r: Dictionary in p.get("rows", []):
		out.append(str(r["text"]))
	return out


func _ms(t0: int) -> float:
	return (Time.get_ticks_usec() - t0) / 1000.0


func run() -> void:
	I18n.setup("en")
	_r1_numbers()
	await _r1_panel_autosave()
	await _r2_quick_reroll()
	await _r3_quick_list()
	await _r4_magic_sources()
	_r5_encounter_cache()
	I18n.setup("en")
	print("gen_fix_r2_test: %d failures" % failures)


# ---------------------------------------------------------------- R2-1

func _r1_numbers() -> void:
	var p := GenTables.parse("5.000 Goldstücke in einer Truhe\n12:30 the bells ring\n2.5 gp toll at the bridge")
	check(_rows(p) == ["5.000 Goldstücke in einer Truhe", "12:30 the bells ring", "2.5 gp toll at the bridge"],
		"R2-1 leading numbers with '.' ':' + digit stay row text: %s" % [_rows(p)])
	check(GenTables.die_size(p) == 3, "R2-1 three plain rows → 1–3, got %d" % GenTables.die_size(p))
	p = GenTables.parse("1) 3:1 odds\n2. 5.000 GP\n3: 12:30 bells\n4 | 2.5 gp")
	check(_rows(p) == ["3:1 odds", "5.000 GP", "12:30 bells", "2.5 gp"] and GenTables.die_size(p) == 4,
		"R2-1 real face separators still work: %s" % [_rows(p)])
	p = GenTables.parse("1. 5 gp\n2. 10 gp")
	check(_rows(p) == ["5 gp", "10 gp"], "R2-1 '1. 5 gp' (space before the digit) is face 1: %s" % [_rows(p)])
	p = GenTables.parse("1-3: Clear\n4-6: Rain")
	check(_rows(p) == ["Clear", "Rain"] and GenTables.die_size(p) == 6, "R2-1 range rows unchanged: %s" % [_rows(p)])
	p = GenTables.parse("2.5 gp toll\n10:00 market opens")
	var back := GenTables.parse(GenTables.to_text(GenTables.create("RT", p["rows"])))
	check(_rows(back) == ["2.5 gp toll", "10:00 market opens"], "R2-1 to_text → parse keeps the numbers: %s" % [_rows(back)])


func _r1_panel_autosave() -> void:
	var v: Control = (load("res://gen/gen_view.gd") as GDScript).new()
	v.size = Vector2(1100, 680)
	add_child(v)
	await get_tree().process_frame
	v.call("open", {"tab": "tables"})
	await get_tree().process_frame
	var panel: GenTablesPanel = v.get("_tables")
	panel.call("_new_table")
	await get_tree().process_frame
	var te: TextEdit = panel.get("_text")
	te.text = "5.000 Goldstücke in einer Truhe\n12:30 the bells ring\n2.5 gp toll at the bridge\nNichts"
	panel.call("_save_now")
	var cur: Dictionary = panel.get("_cur")
	var saved := GenTables.get_table(str(cur["id"]))
	check(_rows(saved) == ["5.000 Goldstücke in einer Truhe", "12:30 the bells ring", "2.5 gp toll at the bridge", "Nichts"],
		"R2-1 editor autosave stores the rows unchanged: %s" % [_rows(saved)])
	GenTables.delete(str(cur["id"]))
	v.queue_free()
	await get_tree().process_frame


# ---------------------------------------------------------------- R2-2 / R2-3

func _items(q: GenQuickPopup) -> Array:
	var out: Array = []
	var tb: OptionButton = q.get("_table")
	for i in tb.item_count:
		out.append(tb.get_item_text(i))
	return out


func _select(q: GenQuickPopup, name: String) -> bool:
	var tb: OptionButton = q.get("_table")
	for i in tb.item_count:
		if tb.get_item_text(i) == name:
			tb.select(i)
			return true
	return false


func _reroll_button(n: Node) -> Button:
	for c in n.get_children():
		if c is Button and (c as Button).tooltip_text == I18n.t("Re-roll"):
			return c
		var b := _reroll_button(c)
		if b != null:
			return b
	return null


func _r2_quick_reroll() -> void:
	var t := GenTables.create("QuickT", [{"weight": 1, "text": "quick row A"}, {"weight": 1, "text": "quick row B"}])
	var q := GenQuickPopup.new()
	add_child(q)
	await get_tree().process_frame
	q.generate("name")
	check(_select(q, "QuickT"), "R2-2 QuickT listed")
	q.call("_roll_table")
	check(str(q.result.get("kind", "")) == "table" and str(q.result.get("title", "")) == "QuickT", "R2-2 table rolled")
	var b := _reroll_button(q)
	check(b != null, "R2-2 re-roll button found")
	if b != null:
		b.pressed.emit()
		check(str(q.result.get("kind", "")) == "table" and str(q.result.get("title", "")) == "QuickT",
			"R2-2 re-roll after a table roll rolls the table again: kind=%s title=%s" % [q.result.get("kind"), q.result.get("title")])
		q.generate("name")
		b.pressed.emit()
		check(str(q.result.get("kind", "")) == "npc" and (q.result.get("fields", []) as Array).size() == 2,
			"R2-2 re-roll after Name still makes a name")
	q.queue_free()
	GenTables.delete(str(t["id"]))
	await get_tree().process_frame


func _r3_quick_list() -> void:
	var t1 := GenTables.create("Early", [{"weight": 1, "text": "early row"}])
	var q := GenQuickPopup.new()
	add_child(q)
	await get_tree().process_frame
	check("Early" in _items(q), "R2-3 table listed at build: %s" % [_items(q)])
	# a table made later in Generators: PlayGenPanel.rebuild() → setup()
	var t2 := GenTables.create("Made later", [{"weight": 1, "text": "later row"}])
	check(_select(q, "Early"), "R2-3 select Early")
	q.setup({"tier": "t2"})
	check("Made later" in _items(q), "R2-3 setup() refills the list: %s" % [_items(q)])
	var tb: OptionButton = q.get("_table")
	check(tb.get_item_text(tb.selected) == "Early", "R2-3 selection kept by id after refill: %s" % tb.get_item_text(tb.selected))
	# a table made while the dock tab was hidden: hide/show refills
	var t3 := GenTables.create("While hidden", [{"weight": 1, "text": "hidden row"}])
	q.visible = false
	await get_tree().process_frame
	q.visible = true
	await get_tree().process_frame
	check("While hidden" in _items(q), "R2-3 showing the popup refills the list: %s" % [_items(q)])
	# a table deleted in Generators, then rolled from the popup
	q.generate("rumour")
	var before: Dictionary = q.result
	check(_select(q, "Early"), "R2-3 select Early again")
	GenTables.delete(str(t1["id"]))
	var toasts: Array = []
	var on_toast := func(text: String, kind: String) -> void: toasts.append([text, kind])
	App.toast_requested.connect(on_toast)
	q.call("_roll_table")
	App.toast_requested.disconnect(on_toast)
	check(q.result == before, "R2-3 deleted table: the old result stays")
	check(toasts.size() == 1 and str(toasts[0][0]) == I18n.t("This table no longer exists.") and str(toasts[0][1]) == "warning",
		"R2-3 deleted table: a warning toast appears: %s" % [toasts])
	check(not ("Early" in _items(q)), "R2-3 deleted table removed from the list: %s" % [_items(q)])
	q.queue_free()
	GenTables.delete(str(t2["id"]))
	GenTables.delete(str(t3["id"]))
	await get_tree().process_frame
	# empty list → disabled placeholder, a new table enables it again
	var q2 := GenQuickPopup.new()
	add_child(q2)
	await get_tree().process_frame
	var tb2: OptionButton = q2.get("_table")
	var had_tables := not tb2.disabled
	var t4 := GenTables.create("Fresh", [{"weight": 1, "text": "fresh row"}])
	q2.setup({})
	check(not tb2.disabled and "Fresh" in _items(q2), "R2-3 list enabled with a new table (had tables before: %s): %s" % [had_tables, _items(q2)])
	q2.queue_free()
	GenTables.delete(str(t4["id"]))
	await get_tree().process_frame


# ---------------------------------------------------------------- R2-4

func _r4_magic_sources() -> void:
	var comp: Node = get_tree().root.get_node_or_null("Compendium")
	if comp == null:
		check(false, "R2-4 Compendium autoload missing")
		return
	var rows0: Array[Dictionary] = comp.get("_rows")
	var names0: PackedStringArray = comp.get("_names")
	var man: Dictionary = comp.get("_manifests")
	var rows: Array[Dictionary] = rows0.duplicate()
	var names: PackedStringArray = names0.duplicate()
	var systems := ["dnd5e-2024", "dnd5e-2014", "a5e", "black-flag", "dnd5e-2014", "a5e", "pf2e", "dnd5e-2014"]
	var types := ["monster", "spell", "item", "magic_item", "feat", "condition", "monster", "spell", "magic_item", "item"]
	var added: Array[String] = []
	for si in 8:
		var sid := "r2big%d" % si
		added.append(sid)
		man[sid] = {"id": sid, "name": "Big source %d" % si, "system": systems[si], "license": "CC-BY-4.0", "attribution": "x", "enabled": true}
		for k in 5000:
			var ty: String = types[k % types.size()]
			var r := {"id": "%s:%s:%d" % [sid, ty, k], "source": sid, "system": systems[si], "type": ty, "name": "Thing %d %d" % [si, k],
				"summary": "", "tags": ["category:wondrous"], "num": float((k % 5) + 1), "license": "CC-BY-4.0", "_b": 0}
			rows.append(r)
			names.append(str(r["name"]).to_lower())
	comp.set("_rows", rows)
	comp.set("_names", names)
	# same answer as counting per source
	var t0 := Time.get_ticks_usec()
	var ms := GenEngine.magic_sources()
	var t_sources := _ms(t0)
	var ok := ms.size() == 7          # pf2e never offered
	for m: Dictionary in ms:
		var n := int(comp.call("count", ["magic_item"], {"source": str(m["id"])}))
		if n != int(m["count"]):
			ok = false
	check(ok, "R2-4 one-pass counts equal per-source counts (%d sources)" % ms.size())
	# the view: one scan per tab show, none per Generate
	var v: Control = (load("res://gen/gen_view.gd") as GDScript).new()
	v.size = Vector2(1100, 680)
	add_child(v)
	await get_tree().process_frame
	t0 = Time.get_ticks_usec()
	v.call("_show_tab", 4)
	var t_tr := _ms(t0)
	t0 = Time.get_ticks_usec()
	v.call("_show_tab", 5)
	var t_shop := _ms(t0)
	t0 = Time.get_ticks_usec()
	for i in 10:
		v.call("_kind_opts", "shop")
	var t_ko := _ms(t0) / 10.0
	print("R2-4 timings (40,000 rows): magic_sources %.1f ms, Treasure tab %.1f ms, Shop tab %.1f ms, _kind_opts %.2f ms" % [t_sources, t_tr, t_shop, t_ko])
	check(t_ko < maxf(2.0, t_sources * 0.25), "R2-4 _kind_opts reuses the cached sources: %.2f ms (scan %.1f ms)" % [t_ko, t_sources])
	check(t_tr < 150.0 and t_shop < 150.0, "R2-4 tab switch with 40,000 rows under 150 ms (was 310): %.1f / %.1f" % [t_tr, t_shop])
	var opt: OptionButton = v.get("_tr_magic")
	check(opt.item_count == 2 + 7, "R2-4 picker lists auto + srd + 7 sources: %d" % opt.item_count)
	# Compendium.changed invalidates the cache (a new source appears without switching tabs)
	man["r2late"] = {"id": "r2late", "name": "Late source", "system": "dnd5e-2024", "license": "CC-BY-4.0", "attribution": "x", "enabled": true}
	added.append("r2late")
	rows.append({"id": "r2late:magic_item:1", "source": "r2late", "system": "dnd5e-2024", "type": "magic_item", "name": "Late wand",
		"summary": "", "tags": [], "num": 2.0, "license": "CC-BY-4.0", "_b": 0})
	names.append("late wand")
	comp.set("_rows", rows)
	comp.set("_names", names)
	var cache_before: Array = v.get("_msrc")
	check(cache_before.size() == 7, "R2-4 cache holds the 7 sources")
	comp.emit_signal("changed")
	await get_tree().process_frame
	await get_tree().process_frame
	check(opt.item_count == 2 + 8, "R2-4 Compendium.changed refreshes the visible picker: %d items" % opt.item_count)
	v.queue_free()
	await get_tree().process_frame
	# restore
	for sid in added:
		man.erase(sid)
	comp.set("_rows", rows0)
	comp.set("_names", names0)


# ---------------------------------------------------------------- R2-5

func _r5_encounter_cache() -> void:
	if not ResourceLoader.exists("res://enemies/encounter_tables.gd"):
		check(false, "R2-5 enemies module missing")
		return
	var et: GDScript = load("res://enemies/encounter_tables.gd")
	var made: Array[String] = []
	for i in 30:
		var e: Dictionary = et.call("create", "R2Enc%d" % i, "")
		e["rows"] = [{"weight": 1, "kind": "text", "text": "wolves %d" % i}]
		et.call("save", e)
		made.append(str(e["id"]))
	var ctx := GenTables.new_context()
	var r := RandomNumberGenerator.new()
	r.seed = 5
	var txt := GenTables.expand("[[encounter:r2enc5]] / [[encounter:%s]] / [[encounter:Nope]]" % made[7], r, 0, {}, [], ctx)
	check(txt == "wolves 5 / wolves 7 / [Nope?]", "R2-5 by name (any case), by id, unknown: %s" % txt)
	check(bool(ctx.get("enc_loaded", false)) and (ctx["enc_by_id"] as Dictionary).size() >= 30, "R2-5 encounter tables cached in ctx")
	var row := ""
	for _i in 200:
		row += "[[encounter:R2Enc5]] "
	var t := GenTables.create("R2CostEnc", [{"weight": 1, "text": row}])
	var t0 := Time.get_ticks_usec()
	var res := GenTables.roll_result(t, {"count": 10}, 11)
	var dt := _ms(t0)
	print("R2-5 200 × [[encounter:…]], 10× roll, 30 encounter tables: %.0f ms (was 2,761)" % dt)
	check(GenEngine.field_text(res, "result").begins_with("wolves 5"), "R2-5 result text: %s" % GenEngine.field_text(res, "result").left(40))
	check(dt < 600.0, "R2-5 encounter refs no longer reread every table file: %.0f ms" % dt)
	GenTables.delete(str(t["id"]))
	for id in made:
		et.call("delete", id)
