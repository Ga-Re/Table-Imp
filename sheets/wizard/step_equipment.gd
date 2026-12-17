class_name StepEquipment
extends WizardStep
## Creation step "Ausrüstung" (design 5.7 step 9, 3.2 equip format): 2024 – one of the class's N options (Fighter A, B or
## C = 155 GP only) and background option A or B, with the picks inside an option (instrument, holy symbol; the Soldier's
## gaming set is "the same as" its tool choice); 2014 – one alternative per group (category picks) or the rolled starting
## wealth instead, plus the fixed items. CharBuild.apply_starting_equipment adds the items and RETURNS the gold; this step
## puts it into the character's purse of the campaign (CampaignMoney.give, so custom currencies work). Armor the character
## is trained in, a shield and the weapons are equipped.
##
## Values: class ({option} | {groups: {gid: index}} | {wealth: gp}), background (same), "pick:<scope>:<pick id>" → slug
## (or [slugs] for n > 1).


func _init() -> void:
	id = "equipment"


func title() -> String:
	return I18n.t("Equipment")


func applies(before: Dictionary) -> bool:
	var rs := wiz.rules()
	if rs == null:
		return false
	return not class_equip(before).is_empty() or not bg_equip(before).is_empty()


func class_equip(doc: Dictionary) -> Dictionary:
	var c := StepBackground._class_of(doc)
	var e: Variant = wiz.rules().klass(c).get("equip", {})
	return e if e is Dictionary else {}


func bg_equip(doc: Dictionary) -> Dictionary:
	var b := str((CharCalc.sheet_of(doc).get("background", {}) as Dictionary).get("ref", "")) if CharCalc.sheet_of(doc).get("background") is Dictionary else ""
	var e: Variant = wiz.rules().background(b).get("equip", {})
	return e if e is Dictionary else {}


## The selection of a part (class / background) with defaults: the first option; every group's first alternative.
func selection(scope: String, eq: Dictionary) -> Dictionary:
	var v: Variant = values.get(scope)
	if v is Dictionary and not (v as Dictionary).is_empty():
		return v
	if eq.get("options") is Array and not (eq["options"] as Array).is_empty():
		return {"option": str((eq["options"][0] as Dictionary).get("id", "A"))}
	if eq.get("groups") is Array:
		var g := {}
		for grp: Variant in eq["groups"]:
			if grp is Dictionary:
				g[str(grp.get("id", ""))] = 0
		return {"groups": g}
	return {}


## Pick entries {key, pick, from, n, scope} inside the chosen alternatives and fixed items (no "same_as" picks).
func pick_entries(scope: String, eq: Dictionary) -> Array:
	var sel := selection(scope, eq)
	var lists: Array = []
	if sel.has("wealth"):
		return []
	if eq.get("options") is Array:
		for o: Variant in eq["options"]:
			if o is Dictionary and str(o.get("id", "")) == str(sel.get("option", "")):
				lists.append(o.get("items", []))
	elif eq.get("groups") is Array:
		var chosen: Dictionary = sel.get("groups", {}) if sel.get("groups") is Dictionary else {}
		for g: Variant in eq["groups"]:
			if not (g is Dictionary):
				continue
			var alts: Array = g.get("from", []) if g.get("from") is Array else []
			var idx := Store.i(chosen.get(str(g.get("id", "")), 0)) if alts.size() > 1 else 0
			if idx >= 0 and idx < alts.size():
				lists.append(alts[idx])
		lists.append(eq.get("fixed", []))
	var out: Array = []
	for l: Variant in lists:
		for it: Variant in (l if l is Array else []):
			if it is Dictionary and (it as Dictionary).has("pick") and not (it as Dictionary).has("same_as"):
				out.append({"key": "equip:%s:%s" % [scope, str(it["pick"])], "pick": str(it["pick"]), "from": it.get("from", []),
					"n": maxi(1, Store.i(it.get("n", 1), 1)), "scope": scope})
	return out


func picks(before: Dictionary) -> Dictionary:
	var out := {}
	for scope: String in ["class", "background"]:
		var eq := class_equip(before) if scope == "class" else bg_equip(before)
		for e: Dictionary in pick_entries(scope, eq):
			var v: Variant = values.get("pick:" + str(e["key"]).trim_prefix("equip:"))
			if v != null and not (v is String and (v as String).is_empty()):
				out[e["key"]] = v
	return out


func apply(before: Dictionary) -> Dictionary:
	var a := {"picks": picks(before)}
	var ce := class_equip(before)
	var be := bg_equip(before)
	if not ce.is_empty():
		a["class"] = selection("class", ce)
	if not be.is_empty():
		a["background"] = selection("background", be)
	var n0 := (CharCalc.sheet_of(before).get("items", []) as Array).size() if CharCalc.sheet_of(before).get("items") is Array else 0
	var r := wiz.build_action(before, "apply_starting_equipment", a)
	var doc: Dictionary = r["doc"]
	var errs: Array[String] = r["errors"]
	if not errs.is_empty():
		return {"ok": true, "doc": doc, "errors": errs}
	doc = equip_new(doc, n0)
	var gp := int((r.get("result", {}) as Dictionary).get("gp", 0))
	if gp > 0:
		var cid := str(wiz.get("campaign_id")) if wiz.get("campaign_id") != null else ""
		CampaignMoney.give(CampaignMoney.coins(cid), CampaignMoney.character_purse(doc, cid), gp * 100.0)
	return {"ok": true, "doc": doc, "errors": errs}


## Equips the new items: the best body armor the character is trained in, a shield when trained, every weapon.
func equip_new(doc: Dictionary, from_index: int) -> Dictionary:
	var rs := wiz.rules()
	var d := wiz.derive(doc)
	var trained: Array = (d.get("profs", {}) as Dictionary).get("armor", []) if d.get("profs") is Dictionary else []
	var items: Array = CharCalc.sheet_of(doc).get("items", [])
	var best := ""
	var best_ac := -1
	var on: Array = []
	for i in range(from_index, items.size()):
		var it: Dictionary = items[i]
		var ar := CharCalc.armor_of(it, rs)
		if not ar.is_empty():
			var cat := str(ar.get("cat", ""))
			if cat == "shield":
				if "shield" in trained:
					on.append(str(it["uid"]))
			elif cat in trained and Store.i(ar.get("base", 0)) > best_ac:
				best_ac = Store.i(ar.get("base", 0))
				best = str(it["uid"])
		elif not CharCalc.weapon_of(it, rs).is_empty():
			on.append(str(it["uid"]))
	if not best.is_empty():
		on.append(best)
	var out := doc
	for uid: String in on:
		var r := CharBuild.apply_raw(out, rs, "update_item", {"uid": uid, "equipped": true})
		if bool(r.get("ok", false)):
			out = r["doc"]
	return out


func validate(before: Dictionary, _after: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for scope: String in ["class", "background"]:
		var eq := class_equip(before) if scope == "class" else bg_equip(before)
		for e: Dictionary in pick_entries(scope, eq):
			var v: Variant = values.get("pick:" + str(e["key"]).trim_prefix("equip:"))
			var n := int(e["n"])
			if v == null or (v is String and (v as String).is_empty()) or (v is Array and (v as Array).size() != n):
				out.append(I18n.t("Choose: %s") % _pick_label(str(e["pick"])))
	return out


func build(box: VBoxContainer, before: Dictionary, after: Dictionary) -> void:
	var ce := class_equip(before)
	if not ce.is_empty():
		box.add_child(WizardSteps.group(I18n.t("Class equipment"), _part("class", ce, before)))
	var be := bg_equip(before)
	if not be.is_empty():
		box.add_child(WizardSteps.group(I18n.t("Background equipment"), _part("background", be, before)))
	var cid := str(wiz.get("campaign_id")) if wiz.get("campaign_id") != null else ""
	var purse: Dictionary = (after.get("purses", {}) as Dictionary).get(cid, {}) if after.get("purses") is Dictionary else {}
	var coins := CampaignMoney.coins(cid)
	var money := WizardSteps.text(I18n.t("Money: %s") % CampaignMoney.purse_text(coins, purse))
	money.name = "Money"
	box.add_child(money)


func _part(scope: String, eq: Dictionary, _before: Dictionary) -> Control:
	var col := UI.vbox([], 6)
	col.name = "Equip_" + scope
	var sel := selection(scope, eq)
	if eq.get("options") is Array:
		var flow := UI.vbox([], 4)
		for o: Variant in eq["options"]:
			if not (o is Dictionary):
				continue
			var oid := str(o.get("id", ""))
			var text := "%s: %s" % [oid, _items_text(o.get("items", []))]
			if Store.i(o.get("gp", 0)) > 0:
				text += (" + " if not (o.get("items", []) as Array).is_empty() else "") + I18n.t("%d GP") % Store.i(o["gp"])
			var chip := UI.chip(text, str(sel.get("option", "")) == oid and not sel.has("wealth"), func(_on: bool) -> void:
				wiz.set_step_value(id, scope, {"option": oid}))
			chip.name = "Option_" + oid
			chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			chip.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			chip.tooltip_text = text
			chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			chip.clip_text = true
			flow.add_child(chip)
		col.add_child(flow)
	elif eq.get("groups") is Array:
		var wealth := sel.has("wealth")
		var chosen: Dictionary = sel.get("groups", {}) if sel.get("groups") is Dictionary else {}
		if not wealth:
			for g: Variant in eq["groups"]:
				if not (g is Dictionary):
					continue
				var gid := str(g.get("id", ""))
				var alts: Array = g.get("from", []) if g.get("from") is Array else []
				if alts.size() <= 1:
					if alts.size() == 1:
						col.add_child(WizardSteps.text("• " + _items_text(alts[0]), "Muted"))
					continue
				var items: Array = []
				for i in alts.size():
					items.append([_items_text(alts[i]), i])
				var o2 := UI.option(items, Store.i(chosen.get(gid, 0)), func(v: Variant) -> void:
					var g2: Dictionary = chosen.duplicate()
					g2[gid] = int(v)
					wiz.set_step_value(id, scope, {"groups": g2}))
				o2.name = "Group_" + gid
				col.add_child(o2)
			if not (eq.get("fixed", []) as Array).is_empty():
				col.add_child(WizardSteps.text(I18n.t("Also: %s") % _items_text(eq["fixed"]), "Muted"))
			if Store.i(eq.get("gp", 0)) > 0:
				col.add_child(WizardSteps.text(I18n.t("%d GP") % Store.i(eq["gp"]), "Muted"))
		var w: Dictionary = eq.get("wealth", {}) if eq.get("wealth") is Dictionary else {}
		if not w.is_empty():
			var wt := I18n.t("Starting wealth instead: %s × %d GP") % [str(w.get("dice", "")), Store.i(w.get("mul", 1), 1)]
			var wb := UI.check(wt, wealth, func(on: bool) -> void:
				if on:
					roll_wealth(scope)
				else:
					wiz.set_step_value(id, scope, {}))
			wb.name = "Wealth_" + scope
			col.add_child(wb)
			if wealth:
				col.add_child(UI.label(I18n.t("Rolled: %d GP") % Store.i(sel["wealth"])))
	for e: Dictionary in pick_entries(scope, eq):
		var key := "pick:" + str(e["key"]).trim_prefix("equip:")
		var vals := wiz.rules().list_values(e["from"])
		var items2: Array = [[I18n.t("(choose)"), ""]]
		for v: Variant in vals:
			items2.append([_item_name(str(v)), str(v)])
		var n := int(e["n"])
		var cur: Variant = values.get(key)
		for k in n:
			var sel_v := ""
			if cur is Array and k < (cur as Array).size():
				sel_v = str(cur[k])
			elif cur is String:
				sel_v = str(cur)
			var o3 := UI.option(items2, sel_v, func(v: Variant) -> void: _set_pick(key, k, n, str(v)))
			o3.name = "Pick_%s_%d" % [str(e["pick"]), k]
			col.add_child(UI.form_row(_pick_label(str(e["pick"])), o3))
	return col


func _set_pick(key: String, k: int, n: int, v: String) -> void:
	if n <= 1:
		wiz.set_step_value(id, key, v)
		return
	var cur: Array = (values.get(key, []) as Array).duplicate() if values.get(key) is Array else []
	while cur.size() < n:
		cur.append("")
	cur[k] = v
	var full := cur.filter(func(x: Variant) -> bool: return not str(x).is_empty())
	wiz.set_step_value(id, key, full if full.size() == n else cur.filter(func(x: Variant) -> bool: return not str(x).is_empty()))


## Rolls the starting wealth (dice × mul GP) through the dice tray and takes it instead of the items. -> GP
func roll_wealth(scope: String) -> int:
	var before := wiz.doc_before(wiz.index_of(id))
	var eq := class_equip(before) if scope == "class" else bg_equip(before)
	var w: Dictionary = eq.get("wealth", {}) if eq.get("wealth") is Dictionary else {}
	var res := DiceTray.roll(str(w.get("dice", "1d4")), {"kind": "starting_wealth", "who": str(before.get("name", "")), "label": I18n.t("Starting wealth")})
	var gp := Store.i(res.get("total", 0)) * Store.i(w.get("mul", 1), 1)
	wiz.set_step_value(id, scope, {"wealth": gp})
	return gp


func _item_name(slug: String) -> String:
	var rs := wiz.rules()
	var ref := rs.item_ref(slug)
	if not ref.is_empty():
		return wiz.name_of("item", ref)
	var t := rs.name_of("tool", slug)
	return t if t != RuleSet.pretty(slug) else rs.name_of("item", slug)


func _items_text(list: Variant) -> String:
	var parts := PackedStringArray()
	for it: Variant in (list if list is Array else []):
		if not (it is Dictionary):
			continue
		var n := Store.i(it.get("n", 1), 1)
		var nm := ""
		if it.has("ref"):
			nm = _item_name(str(it["ref"]))
		else:
			nm = _pick_label(str(it.get("pick", "")))
		parts.append(("%d× %s" % [n, nm]) if n > 1 else nm)
	return ", ".join(parts) if not parts.is_empty() else I18n.t("nothing")


func _pick_label(pick: String) -> String:
	match pick:
		"instrument":
			return I18n.t("Musical instrument of your choice")
		"gaming":
			return I18n.t("Gaming set of your choice")
		"holy-symbol":
			return I18n.t("Holy symbol of your choice")
		"martial":
			return I18n.t("Martial weapon of your choice")
		"simple":
			return I18n.t("Simple weapon of your choice")
		"artisan":
			return I18n.t("Artisan's tools of your choice")
	return I18n.t("%s of your choice") % RuleSet.pretty(pick)
