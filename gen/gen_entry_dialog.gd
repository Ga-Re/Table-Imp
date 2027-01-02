class_name GenEntryDialog
extends RefCounted
## One entry of a list (GenLists): its text, group, price, how often it comes and when it may come at all.
##   GenEntryDialog.open(owner, list_id, key)

const WHEN := [["species", "Species"], ["occupation", "Occupation"], ["tavern", "Tavern"], ["place", "Surroundings"]]


static func open(owner: Node, list: String, key: String) -> AcceptDialog:
	var l := GenLists.get_list(list)
	var row := GenLists.row_of(list, key)
	if l.is_empty() or row.is_empty():
		return null
	var plain := bool(l["fixed"]) or (str(l["shape"]) == "species" and not bool(row["own"]))
	var patch := {}
	var cond: Dictionary = (row["if"] as Dictionary).duplicate(true)
	var text := UI.text_edit(str(row["text"]), "", 62, func(_t: String) -> void: pass)
	text.name = "EntryText"
	text.editable = not plain
	text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var box := UI.vbox([UI.form_row(I18n.t("Text"), text, 100)], 10)
	var hint := hint_of(l)
	if not hint.is_empty():
		box.add_child(UI.form_row("", UI.muted(hint, true), 100))
	var groups := GenLists.group_items(l)
	if bool(row["own"]) and GenLists.has_groups(l):
		box.add_child(UI.form_row(I18n.t("Group##gen"), group_field(l, str(row["group"]), func(g: String) -> void: patch["group"] = g), 100))
	elif not str(row["group"]).is_empty():
		box.add_child(UI.form_row(I18n.t("Group##gen"), UI.label(group_text(groups, str(row["group"]))), 100))
	if str(l["shape"]) == "item":
		var gp := UI.spin(0, 1000000, 0.01, int(row["cp"]) / 100.0, func(v: float) -> void: patch["cp"] = roundi(v * 100.0), " " + I18n.t("GP"))
		box.add_child(UI.form_row(I18n.t("Price"), gp, 100))
	var often := UI.option([[I18n.t("Rare##often"), GenLists.RARE], [I18n.t("Normal##often"), GenLists.NORMAL], [I18n.t("Often##often"), GenLists.OFTEN]], int(row["f"]), func(v: Variant) -> void: patch["f"] = int(v))
	often.name = "EntryOften"
	box.add_child(UI.form_row(I18n.t("How often"), often, 100))
	if not str(l["shape"]) in ["culture", "name"]:
		box.add_child(UI.sep())
		box.add_child(UI.muted(I18n.t("Only when … Without a mark it can always come up. What is not known never rules an entry out."), true))
		for w: Array in WHEN:
			box.add_child(_when(str(w[0]), I18n.t(str(w[1])), cond))
	var scroll := UI.scroll(UI.margin(box, 0, 8, 0))
	var d := UI.dialog(owner, I18n.t("Entry of “%s”") % str(l["name"]), scroll, func() -> void:
		var t := text.text.strip_edges()
		if not plain and not t.is_empty() and t != str(row["text"]):
			patch["text"] = t
		if cond != row["if"]:
			patch["if"] = cond
		if not patch.is_empty():
			GenLists.set_entry(list, key, patch), I18n.t("Save"), 560, 520)
	return d


## What an entry of this list has to look like.
static func hint_of(l: Dictionary) -> String:
	var out := PackedStringArray()
	if not str(l["hint"]).is_empty():
		out.append(str(l["hint"]))
	if GenEngine.lang_of() == "de" and str(l["shape"]) in ["mf", "species"]:
		out.append(I18n.t("Two forms: “Wirt / Wirtin”. One word stands for both."))
	elif str(l["shape"]) == "name":
		out.append(I18n.t("A name can have two forms: “Sokolov / Sokolova”, the first one for men, the second one for women."))
	elif GenEngine.lang_of() == "de" and str(l["shape"]) == "noun":
		out.append(I18n.t("Two forms, for “Der …” and “Zum …”: “Lachs / Lachs”, “Rabe / Raben”."))
	return " ".join(out)


static func group_text(groups: Array, key: String) -> String:
	for g: Array in groups:
		if g[0] == key:
			return str(g[1])
	return key


## Dropdown when the groups are given, else a field for a word of one's own.
static func group_field(l: Dictionary, value: String, on: Callable) -> Control:
	var groups := GenLists.group_items(l)
	if groups.is_empty():
		var e := UI.line_edit(I18n.t("Group (optional)"), value, func(t: String) -> void: on.call(t.strip_edges()))
		e.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		e.set_meta("value", func() -> String: return e.text.strip_edges())
		return e
	var o := UI.option(groups.map(func(g: Array) -> Array: return [g[1], g[0]]), value, func(v: Variant) -> void: on.call(str(v)))
	o.fit_to_longest_item = false
	o.clip_text = true
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	o.set_meta("value", func() -> String: return str(UI.option_value(o)))
	return o


static func _choices(what: String) -> Array:
	match what:
		"species":
			return GenEngine.species_list().map(func(s: Dictionary) -> Array: return [str(s["key"]), str(s["label"])])
		"occupation":
			return GenLists.OCCUPATION_TAGS.map(func(t: Array) -> Array: return [t[0], I18n.t(str(t[1]))])
		"tavern":
			return GenEngine.tavern_tiers().map(func(t: Dictionary) -> Array: return [str(t["key"]), str(t["label"])])
	return EnemyDB.ENVIRONMENTS.map(func(e: Array) -> Array: return [e[0], I18n.t(str(e[1]))])


static func _when(what: String, label: String, cond: Dictionary) -> Control:
	var flow := UI.flow([], 4)
	var title := func() -> String:
		var n := (cond.get(what, []) as Array).size()
		return label if n == 0 else "%s (%d)" % [label, n]
	var holder := {}
	for c: Array in _choices(what):
		var chip := UI.chip(str(c[1]), (cond.get(what, []) as Array).has(c[0]), func(on: bool) -> void:
			var list: Array = cond.get(what, [])
			list.erase(c[0])
			if on:
				list.append(c[0])
			if list.is_empty():
				cond.erase(what)
			else:
				cond[what] = list
			((holder["fold"] as Control).get_meta("header") as Button).text = title.call())
		chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		flow.add_child(chip)
	var fold := UI.fold(str(title.call()), UI.margin(flow, 0, 0, 4), cond.has(what))
	holder["fold"] = fold
	return fold


## A condition in words: "Coast, Harbour town · Dwarf".
static func when_text(cond: Dictionary) -> String:
	var out := PackedStringArray()
	for w: Array in WHEN:
		var hit := PackedStringArray()
		for c: Array in _choices(str(w[0])) if cond.has(w[0]) else []:
			if (cond[w[0]] as Array).has(c[0]):
				hit.append(str(c[1]))
		if not hit.is_empty():
			out.append(", ".join(hit))
	return " · ".join(out)
