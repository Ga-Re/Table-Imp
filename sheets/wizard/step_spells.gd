class_name StepSpells
extends WizardStep
## Creation step "Zauber" (design 5.7 step 8, casters only): cantrips and prepared / known spells up to the limits of each
## spellcasting class, picked from the rules package's spell lists in SheetAddPanel.picker (P10). Spells granted by
## features, species or feats come by themselves and are not counted. Below the pickers: the choices that target a known
## cantrip ("known": which cantrip Agonizing Blast or Repelling Blast improves) – they can only be made once the cantrip is
## picked here.
##
## Values: spells ([add_spell args {ref, class, state?}]), "choice:<id>" of those cantrip targets.


func _init() -> void:
	id = "spells"


func title() -> String:
	return I18n.t("Spells")


func applies(before: Dictionary) -> bool:
	if wiz.rules() == null:
		return false
	for sc: Variant in wiz.derive(before).get("spellcasting", []):
		var row: Dictionary = sc
		if int(row.get("cantrips_max", 0)) > 0 or int(row.get("prepared_max", 0)) > 0 or int(row.get("known_max", 0)) > 0:
			return true
	return false


func picks() -> Array:
	return values.get("spells", []) if values.get("spells") is Array else []


## Adds a spell of a class to the list (picker callback; also the test API). A spell only the compendium knows (homebrew,
## ref "") is kept by its name: extra carries name and src of the picker's add_spell args. -> {ok}
func add(ref: String, cls: String, state: String = "", extra: Dictionary = {}) -> Dictionary:
	var now := picks().duplicate(true)
	var nm := str(extra.get("name", "")) if ref.is_empty() else ""
	if ref.is_empty() and nm.is_empty():
		return {"ok": false, "error": I18n.t("This cannot be added here.")}
	for x: Variant in now:
		if x is Dictionary and _key(x) == _key({"ref": ref, "name": nm}) and str(x.get("class", "")) == cls:
			return {"ok": true}
	var a := {"ref": ref, "class": cls}
	if not nm.is_empty():
		a["name"] = nm
		a["src"] = str(extra.get("src", "manual"))
	if not state.is_empty():
		a["state"] = state
	now.append(a)
	wiz.set_step_value(id, "spells", now)
	return {"ok": true}


## A pick's identity: its ref, else (homebrew) its name.
static func _key(x: Dictionary) -> String:
	var ref := str(x.get("ref", ""))
	return ref if not ref.is_empty() else "name:" + str(x.get("name", ""))


## Removes a pick by ref (or, for a homebrew pick, by "name:<name>" – see _key).
func remove(ref: String, cls: String) -> void:
	var now := picks().filter(func(x: Variant) -> bool:
		return not (x is Dictionary and (str(x.get("ref", "")) == ref or _key(x) == ref) and str(x.get("class", "")) == cls))
	wiz.set_step_value(id, "spells", now)


func apply(before: Dictionary) -> Dictionary:
	var doc := before
	var errs: Array[String] = []
	for a: Variant in picks():
		if not (a is Dictionary):
			continue
		var r := wiz.build_action(doc, "add_spell", a)
		doc = r["doc"]
		errs.append_array(r["errors"])
	var rc := StepChoices.apply_choices(wiz, doc, values, targets())
	errs.append_array(rc["errors"])
	return {"ok": true, "doc": rc["doc"], "errors": errs}


## Filter of the cantrip-target choices this page offers.
static func targets() -> Callable:
	return func(cp: Dictionary) -> bool: return cp.has("known")


func validate(_before: Dictionary, after: Dictionary) -> Array[String]:
	return StepChoices.missing(wiz, after, targets())


## Counts per class: {class: {cantrips, cantrips_max, spells, spells_max, counted ("prepared" | "known")}}.
func counts(after: Dictionary) -> Dictionary:
	var rs := wiz.rules()
	var out := {}
	for sc: Variant in wiz.derive(after).get("spellcasting", []):
		var row: Dictionary = sc
		var cls := str(row["class"])
		var known := int(row.get("known_max", -1)) >= 0
		out[cls] = {"cantrips": 0, "cantrips_max": int(row.get("cantrips_max", 0)), "spells": 0,
			"spells_max": int(row.get("known_max", 0)) if known else int(row.get("prepared_max", 0)), "counted": "known" if known else "prepared"}
	for s: Variant in CharCalc.sheet_of(after).get("spells", []):
		if not (s is Dictionary) or str((s as Dictionary).get("src", "class")) != "class":
			continue
		var c := str(s.get("class", ""))
		if not out.has(c):
			continue
		if Store.i(rs.spell(str(s.get("ref", ""))).get("level", 0)) == 0:
			out[c]["cantrips"] = int(out[c]["cantrips"]) + 1
		elif str(s.get("state", "")) in ["prepared", "known"]:
			out[c]["spells"] = int(out[c]["spells"]) + 1
	return out


func build(box: VBoxContainer, before: Dictionary, after: Dictionary) -> void:
	var rs := wiz.rules()
	var da := wiz.derive(after)
	var cnt := counts(after)
	for sc: Variant in da.get("spellcasting", []):
		var row: Dictionary = sc
		var cls := str(row["class"])
		var c: Dictionary = cnt.get(cls, {})
		var col := UI.vbox([], 4)
		col.name = "Class_" + cls
		var lines := I18n.t("Cantrips: %d of %d") % [int(c.get("cantrips", 0)), int(c.get("cantrips_max", 0))]
		lines += " · " + (I18n.t("Known spells: %d of %d") if str(c.get("counted", "")) == "known" else I18n.t("Prepared spells: %d of %d")) \
			% [int(c.get("spells", 0)), int(c.get("spells_max", 0))]
		col.add_child(WizardSteps.text(lines, "Muted"))
		var list := UI.flow([], 6)
		for a: Variant in picks():
			if not (a is Dictionary) or str(a.get("class", "")) != cls:
				continue
			var ref := str(a.get("ref", ""))
			var key := _key(a)
			var label := wiz.name_of("spell", ref) if not ref.is_empty() else str(a.get("name", ""))
			var chip := UI.chip(label + "  ×", true, func(_on: bool) -> void: remove(key, cls))
			chip.name = "Picked_" + (ref if not ref.is_empty() else Store.slugify(str(a.get("name", "")), 60))
			chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			list.add_child(chip)
		col.add_child(list)
		var p := SheetAddPanel.picker({"doc": after, "rs": rs, "derived": da, "campaign": wiz.campaign()}, "spell", {"class": cls, "max_level": int(row.get("max_level", 0)),
			"on_pick": func(pick: Dictionary) -> Dictionary:
				var args: Dictionary = pick.get("args", {}) if pick.get("args") is Dictionary else {}
				return add(str(args.get("ref", pick.get("slug", ""))), cls, str(args.get("state", "")), args)})
		p.name = "Picker_" + cls
		p.custom_minimum_size.y = UI.s(240)
		col.add_child(p)
		box.add_child(WizardSteps.group(wiz.name_of("class", cls), col))
	StepChoices.add_forms(box, self, before, after, targets())
