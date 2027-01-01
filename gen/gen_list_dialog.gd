class_name GenListDialog
extends VBoxContainer
## What an own list is for (GenLists): it adds to a list of the app, takes its place, makes a new row in the results of a
## generator, is a name culture, or is only there to be named in patterns and roll tables. New lists and existing ones.
##   GenListDialog.open(owner, "", {"mode": "add", "target": "npc.quirks"}, func(id: String) -> void: …)

const MODES := [["add", "Adds to a list", "Its entries come up together with those of the list."],
	["replace", "Takes the place of a list", "Only its entries come up as long as it is switched on."],
	["row", "A new row in the result", "Every result of the generator gets one more line out of it."],
	["culture", "A name culture", "Names for people and places. The group says what a name is: first name, family name, place."],
	["free", "Only to refer to", "For patterns, own generators and roll tables: [[list:Name of the list]]."]]
const LABEL := 118.0

var def := {}
var copy_target := false
var _new := true
var _name: LineEdit
var _more: VBoxContainer
var _hint: Label


static func open(owner: Node, id: String, start: Dictionary, then: Callable) -> AcceptDialog:
	var f := GenListDialog.new()
	f._new = id.is_empty()
	f.def = {"name": I18n.t("New list"), "mode": "add", "target": "npc.quirks", "row": {"gen": "npc", "label": "", "chance": 100, "gm": false}, "species": "", "learn": true}
	if not id.is_empty():
		var l := GenLists.get_list(id)
		start = {"name": l["name"], "mode": l["mode"], "target": l["target"], "row": l["row"], "species": l["species"], "learn": l["learn"]}
	for k: String in start:
		if k == "row":
			(f.def["row"] as Dictionary).merge(start["row"], true)
		elif not str(start[k]).is_empty():
			f.def[k] = start[k]
	f._build()
	var d := UI.dialog(owner, I18n.t("New list") if id.is_empty() else I18n.t("Settings of the list"), f, func() -> void:
		var out := f.result()
		if not id.is_empty():
			GenLists.update_list(id, out)
			then.call(id)
			return
		var entries: Array = GenLists.copy_entries(str(out["target"])) if f.copy_target and out["mode"] == "replace" else []
		then.call(GenLists.create_list(out, entries)), I18n.t("Create") if id.is_empty() else I18n.t("Save"), 520, 340)
	f._name.grab_focus.call_deferred()
	f._name.select_all.call_deferred()
	return d


func _build() -> void:
	add_theme_constant_override("separation", UI.s(10))
	_name = UI.line_edit(I18n.t("Name"), str(def["name"]), func(t: String) -> void: def["name"] = t.strip_edges())
	_name.name = "ListName"
	_name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(UI.form_row(I18n.t("Name"), _name, LABEL))
	var mode := UI.option(MODES.map(func(m: Array) -> Array: return [I18n.t(str(m[1])), m[0]]), def["mode"], func(v: Variant) -> void:
		def["mode"] = str(v)
		_fill())
	mode.name = "ListMode"
	add_child(UI.form_row(I18n.t("What it does"), mode, LABEL))
	_hint = UI.muted("", true)
	_hint.custom_minimum_size.x = UI.s(360)      # it wraps from the start: the window would be opened far too tall
	add_child(UI.form_row("", _hint, LABEL))
	_more = UI.vbox([], 10)
	add_child(_more)
	_fill()


func _fill() -> void:
	for m: Array in MODES:
		if m[0] == def["mode"]:
			_hint.text = I18n.t(str(m[2]))
	UI.clear(_more)
	match str(def["mode"]):
		"add", "replace":
			var items := GenLists.all().filter(func(l: Dictionary) -> bool: return l["from"] == "base" and not bool(l["fixed"])).map(func(l: Dictionary) -> Array:
				return ["%s: %s" % [users_text(l, 1), l["name"]], l["id"]])
			if not items.any(func(i: Array) -> bool: return i[1] == def["target"]):
				def["target"] = items[0][1]
			var t := _option(items, def["target"], func(v: Variant) -> void: def["target"] = str(v))
			t.name = "ListTarget"
			_more.add_child(UI.form_row(I18n.t("Which list"), t, LABEL))
			if _new and def["mode"] == "replace":
				var c := UI.check(I18n.t("Start with its entries"), copy_target, func(on: bool) -> void: copy_target = on)
				c.name = "CopyTarget"
				_more.add_child(UI.form_row("", c, LABEL))
		"row":
			var row: Dictionary = def["row"]
			var gens := GenLists.GENS.filter(func(g: Array) -> bool: return g[0] != "names").map(func(g: Array) -> Array: return [I18n.t(str(g[1])), g[0]])
			for d: Dictionary in GenKit.all():
				gens.append([GenEngine.loc(d["name"]), "own:" + str(d["id"])])
			var gen := _option(gens, row["gen"], func(v: Variant) -> void: row["gen"] = str(v))
			gen.name = "RowGen"
			_more.add_child(UI.form_row(I18n.t("Generator"), gen, LABEL))
			var label := UI.line_edit(I18n.t("As the list"), GenEngine.loc(row["label"]), func(t: String) -> void: row["label"] = t.strip_edges())
			label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			_more.add_child(UI.form_row(I18n.t("Label##gen"), label, LABEL))
			var chance := UI.spin(1, 100, 1, float(row["chance"]), func(v: float) -> void: row["chance"] = int(v), " %")
			chance.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			var gm := UI.toggle(I18n.t("Only for you"), bool(row["gm"]), func(on: bool) -> void: row["gm"] = on)
			gm.tooltip_text = I18n.t("Only for you: players never see this line")
			_more.add_child(UI.form_row(I18n.t("Comes up"), UI.flow([chance, gm], 12), LABEL))
		"culture":
			var sp: Array = [[I18n.t("Nobody by itself"), ""]] + GenEngine.species_list().map(func(s: Dictionary) -> Array: return [str(s["label"]), str(s["key"])])
			_more.add_child(UI.form_row(I18n.t("Usual for"), _option(sp, def["species"], func(v: Variant) -> void: def["species"] = str(v)), LABEL))
			var learn := UI.check(I18n.t("Make new names after the pattern of these"), bool(def["learn"]), func(on: bool) -> void: def["learn"] = on)
			_more.add_child(UI.form_row("", learn, LABEL))


func _option(items: Array, value: Variant, on: Callable) -> OptionButton:
	var o := UI.option(items, value, on)
	o.fit_to_longest_item = false
	o.clip_text = true
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return o


func result() -> Dictionary:
	var out := def.duplicate(true)
	if str(out["name"]).is_empty():
		out["name"] = I18n.t("New list")
	if out["mode"] == "row" and str(out["row"]["label"]).is_empty():
		out["row"]["label"] = out["name"]
	return out


## Names of the generators that draw from a list: "NPC, Tavern".
static func users_text(l: Dictionary, most := 9) -> String:
	var out := PackedStringArray()
	for u: String in (l["users"] as Array).slice(0, most):
		out.append(GenKit.name_of(u.substr(4)) if u.begins_with("own:") else gen_name(u))
	for d: Dictionary in GenKit.all():
		if out.size() < most and GenKit.lists_of(str(d["id"])).has(l["id"]):
			out.append(GenEngine.loc(d["name"]))
	return ", ".join(out)


static func gen_name(key: String) -> String:
	for g: Array in GenLists.GENS:
		if g[0] == key:
			return I18n.t(str(g[1]))
	return key
