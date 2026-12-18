extends SheetWidget
## Class features (template "features", design 4.4 / 5.2 / 3.3): the features of derived.features grouped by class and
## subclass, each with its level, the values chosen for it, use pips (class resources: session.act("use_resource")) and its
## rules text from the compendium (RulesRefs.feature_text – the "Stufe N: <Name>" section of the class entry) rendered with
## the term links of the sheet. Free classes (no rules data) are listed with their level. Play place: compact (names and
## uses); preview: names only. A feature with option lists (Eldritch Invocations, Metamagic, Pact Boon …) lists the chosen
## options of all its choice points, each with its own choice (the cantrip of Agonizing Blast) and – outside play and
## preview – its short rules text from the rules package (derived.options).

var _list: VBoxContainer
var _status: Label
var _open: Dictionary = {}     # feature id -> text shown


func _build() -> void:
	_list = UI.vbox([], 4)
	add_child(_list)
	_status = SheetGearUI.status_line()
	add_child(_status)


func wants(keys: Array) -> bool:
	if keys.is_empty():
		return true
	for k: Variant in keys:
		var s := str(k)
		if s.begins_with("sheet.levels") or s.begins_with("sheet.subclasses") or s.begins_with("sheet.choices") or s.begins_with("sheet.resources") \
				or s.begins_with("sheet.classes_free") or s == "abilities":
			return true
	return false


func refresh() -> void:
	if _list == null or session == null:
		return
	UI.clear(_list)
	var rows: Array = session.derived.get("features", []) if session.derived.get("features") is Array else []
	var cur := ""
	var sys := SheetGearUI.system_of(session)
	for f: Variant in rows:
		if not (f is Dictionary):
			continue
		var src := str((f as Dictionary).get("src", ""))
		if src != cur:
			cur = src
			var t := SheetGearUI.group_title(_owner_name(src))
			t.set_meta("group", src)
			_list.add_child(t)
		_list.add_child(_row(f, sys))
	for c: Variant in session.derived.get("classes", []):
		if c is Dictionary and bool((c as Dictionary).get("free", false)):
			var l := SheetGearUI.rich("%s · %s" % [SheetGearUI.link_bb("%s %d" % [str(c.get("name", "")), Store.i(c.get("level", 1))], "", true),
				SheetWidget.esc(I18n.t("No rules data"))])
			l.name = "FreeClass"
			_list.add_child(l)
	if _list.get_child_count() == 0:
		_list.add_child(UI.muted(I18n.t("No class features yet."), true))


func _owner_name(src: String) -> String:
	var kind := src.get_slice(":", 0)
	var slug := src.get_slice(":", 1)
	if kind in ["class", "subclass"]:
		return session.name_of(kind, slug)
	return RuleSet.pretty(src)


func _row(f: Dictionary, sys: String) -> Control:
	var fid := str(f.get("id", ""))
	var box := UI.vbox([], 2)
	box.set_meta("feature", fid)
	var line := UI.hbox([], 6)
	box.add_child(line)
	var body: RichTextLabel = null
	if place != "preview" and place != "play":
		var md := text_of(f, sys)
		if not md.is_empty():
			body = SheetGearUI.rich(SheetGearUI.rules_bb(md, sys))
			body.name = "Text"
			line.add_child(SheetGearUI.fold_button(body, bool(_open.get(fid, false)), func(o: bool) -> void: _open[fid] = o))
	var title := SheetGearUI.rich(SheetGearUI.link_bb(str(f.get("name", "")), "", true))
	title.name = "Name"
	line.add_child(title)
	if Store.i(f.get("level", 0)) > 0:
		line.add_child(UI.label(I18n.t("Level %d") % Store.i(f["level"]), "Small"))
	var uses: Variant = f.get("uses")
	if uses is Dictionary and Store.i((uses as Dictionary).get("max", 0)) > 0:
		var u: Dictionary = uses
		var p := SheetGearUI.pips(Store.i(u["max"]), Store.i(u.get("used", 0)), editable(), func(delta: int) -> void: _use(fid, delta))
		p.name = "Uses"
		p.tooltip_text = SheetGearUI.reset_text(str(u.get("reset", "")))
		box.add_child(p)
	var ids: Array = f.get("choices", []) if f.get("choices") is Array else ([str(f.get("choice", ""))] if not str(f.get("choice", "")).is_empty() else [])
	var opts := options_of(ids)
	var chosen := PackedStringArray()
	for cid: Variant in ids:
		if not _has_options(opts, str(cid)):
			var t := _chosen_text(str(cid))
			if not t.is_empty():
				chosen.append(t)
	for o: Dictionary in opts:
		chosen.append(option_label(o))
	if not chosen.is_empty():
		box.add_child(SheetGearUI.detail(I18n.t("Chosen: %s") % ", ".join(chosen)))
	if place != "preview" and place != "play":
		for o2: Dictionary in opts:
			if not str(o2.get("text", "")).is_empty():
				var l := SheetGearUI.detail("%s: %s" % [option_label(o2), str(o2["text"])])
				l.name = "Option_" + str(o2.get("ref", ""))
				l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				box.add_child(l)
	if body != null:
		box.add_child(body)
	return box


## The chosen options (derived.options) of the given choice points, in the order they were taken.
func options_of(choice_ids: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for o: Variant in session.derived.get("options", []):
		if o is Dictionary and str((o as Dictionary).get("choice", "")) in choice_ids:
			out.append(o)
	return out


static func _has_options(opts: Array[Dictionary], cid: String) -> bool:
	for o: Dictionary in opts:
		if str(o.get("choice", "")) == cid:
			return true
	return false


## "Agonizing Blast (Eldritch Blast)": the option's name with the values of its own choices.
func option_label(o: Dictionary) -> String:
	var parts := PackedStringArray()
	for sc: Variant in o.get("sub", []):
		if not (sc is Dictionary):
			continue
		for v: Variant in (sc as Dictionary).get("values", []):
			parts.append(session.name_of(str(sc.get("kind", "")) if str(sc.get("kind", "")) in ["spell", "feat", "skill", "language", "tool"] else "feature", str(v)))
	var nm := str(o.get("name", ""))
	return "%s (%s)" % [nm, ", ".join(parts)] if not parts.is_empty() else nm


## Markdown of a feature from the compendium ("" when no source has it).
func text_of(f: Dictionary, sys: String) -> String:
	if sys.is_empty():
		return ""
	var ref: Dictionary = f.get("text_ref", {}) if f.get("text_ref") is Dictionary else {}
	var names: Dictionary = {}
	if session.rs != null:
		var n: Variant = session.rs.feature(str(f.get("id", ""))).get("name")
		if n is Dictionary:
			names = (n as Dictionary).duplicate()
	if names.is_empty():
		names = {"en": str(f.get("name", ""))}
	names["shown"] = str(f.get("name", ""))
	var kind := str(ref.get("kind", ""))
	var slug := str(ref.get("slug", ""))
	if kind.is_empty() or slug.is_empty():
		return ""
	return RulesRefs.feature_text(sys, kind, slug, names, Store.i(f.get("level", 0)))


## Display text of the values chosen for a choice point.
func _chosen_text(cid: String) -> String:
	if cid.is_empty():
		return ""
	var vals: Variant = (SheetGearUI.sheet_of(session.doc).get("choices", {}) as Dictionary).get(cid, [])
	if not (vals is Array) or (vals as Array).is_empty():
		return ""
	var kind := ""
	for c: Variant in session.derived.get("choices", []):
		if c is Dictionary and str((c as Dictionary).get("id", "")) == cid:
			kind = str((c as Dictionary).get("kind", ""))
	var out := PackedStringArray()
	for v: Variant in vals:
		out.append(session.name_of(kind if not kind.is_empty() else "feature", str(v)))
	return ", ".join(out)


func _use(fid: String, delta: int) -> void:
	SheetGearUI.report(_status, session.act("use_resource", {"id": resource_id(fid), "delta": delta}))


## The resource id of a feature (its "resource" effect; else the feature id).
func resource_id(fid: String) -> String:
	if session.rs != null:
		for e: Variant in session.rs.feature(fid).get("effects", []):
			if e is Dictionary and str((e as Dictionary).get("op", "")) == "resource":
				return str((e as Dictionary).get("id", fid))
	return fid
