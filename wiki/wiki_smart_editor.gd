class_name WikiSmartEditor
extends VBoxContainer
## The rule dialog of a smart folder (WikiSmart; decided 21 Dec 2026): name, category (fixed when the folder has one,
## else a choice), the switch "All rules must match" / "At least one rule must match" and the rules as rows
##   [field] [op] [value] [not] [×]
## Fields: template, title, name / short description / tag, text, tag, applies to, players' knowledge, lies / lives in
## and every field of the category's templates. The op fits the field type, the value editor too (number, from–to, text,
## a picker of the field's candidates — WikiSelect — with "Current campaign" where a campaign is chosen, templates, tags,
## applies to, knowledge, scale). "+ Rule", "+ Group" (a box with its own switch, "not" and rows; the dialog nests one
## level, deeper groups made elsewhere still show). Below: which campaigns' entries it looks at besides the world's (the
## current one or all of the world), the sort and a live preview ("12 entries: Name, Name …", PREVIEW_DELAY after the
## last change). OK saves (WikiSmart.save_folder) and calls on_saved(folder).
## A value picker always shows what the rule filters on: a stored value that is no longer offered is shown as it is
## (an unknown campaign, a template of another category) or replaced by the first choice (knowledge, scale) — never a
## row that shows one value while the folder filters on another. Choosing another category drops the rules on fields
## the new category does not have and fits template values and ops to it.
## A value of another world the folder still names (it came along with a template: WikiSmart "missing") shows by its name
## as a marked chip ("Grauenfels (missing in this world)", × removes it); one the world has by now is already its page.

const PREVIEW_DELAY := 0.25
const PREVIEW_NAMES := 8
const UI_DEPTH := 2                      # levels the dialog makes: the top and one level of groups
const MISSING_CHIP_W := 240.0            # widest a value of another world is shown (logical px; longer: cut with "…")

var wid := ""
var cid := ""                            # the current campaign (living values, candidates, the preview)
var draft: Dictionary = {}               # the folder being edited (WikiSmart.clean form)
var fixed_category := false
var preview_count := -1                  # entries the preview found (-1 = not yet)
var _name: LineEdit
var _rules: VBoxContainer
var _preview: Label
var _timer: Timer
var _rebuild_queued := false


## Open the dialog for a folder ({} or {category} = a new one; a WikiSmart.from_filter draft works too).
## campaign_id "": the world's current campaign (WorldContext).
static func open(owner: Node, world_id: String, folder: Dictionary, on_saved: Callable, campaign_id: String = "") -> AcceptDialog:
	var ed := WikiSmartEditor.new()
	ed.setup(world_id, folder, campaign_id if not campaign_id.is_empty() else WorldContext.campaign_id(world_id))
	var title := I18n.t("Edit smart folder") if not str(folder.get("id", "")).is_empty() else I18n.t("New smart folder")
	var d := UI.dialog(owner, title, ed, func() -> void:
		var saved := ed.save()
		if saved.is_empty():
			App.toast(I18n.t("The smart folder could not be saved: its category no longer exists."), "error")
		elif on_saved.is_valid():
			on_saved.call(saved), I18n.t("Save"), 800, 600)
	ed._name.grab_focus.call_deferred()
	return d


func setup(world_id: String, folder: Dictionary, campaign_id: String) -> WikiSmartEditor:
	wid = world_id
	cid = campaign_id
	draft = WikiSmart.resolved(wid, folder)  # values of another world this world has by now: their pages
	var cat := str(draft["category"])
	fixed_category = not cat.is_empty() and not WikiSmart.category_templates(wid, cat).is_empty()
	if not fixed_category:
		var cats := WikiTpl.categories(wid)
		draft["category"] = str(cats[0]["id"]) if not cats.is_empty() else ""
	_build()
	return self


func _build() -> void:
	name = "WikiSmartEditor"
	custom_minimum_size = UI.sv(760, 505)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", UI.s(8))
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = PREVIEW_DELAY
	_timer.timeout.connect(refresh_preview)
	add_child(_timer)
	_name = UI.line_edit(I18n.t("e.g. NPCs in Neverwinter"), str(draft["name"]), func(v: String) -> void: draft["name"] = v)
	_name.name = "Name"
	_name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var look := UI.icon_button(WikiSmart.icon_of(draft), I18n.t("Symbol and colour …"), Callable(), 18)
	look.name = "Look"
	look.add_theme_color_override("icon_normal_color", WikiSmart.color_of(draft))
	look.pressed.connect(func() -> void:
		WikiLook.pick(self, str(draft["name"]), str(draft["icon"]), str(draft.get("color", "")), WikiSmart.DEFAULT_ICON, AppTheme.ACCENT, func(icon: String, color: String) -> void:
			draft["icon"] = icon
			draft["color"] = color
			look.icon = UI.icon(WikiSmart.icon_of(draft), 18)
			look.add_theme_color_override("icon_normal_color", WikiSmart.color_of(draft))))
	add_child(UI.form_row(I18n.t("Name"), UI.hbox([look, _name], 6)))
	var cat_control: Control
	if fixed_category:
		cat_control = UI.label(WikiSmart.category_label(wid, str(draft["category"])))
	else:
		var cats: Array = WikiTpl.categories(wid).map(func(c: Dictionary) -> Array: return [I18n.t(str(c["label"])), str(c["id"])])
		cat_control = _opt(cats, str(draft["category"]), func(v: Variant) -> void:
			draft["category"] = str(v)
			fit_rules(draft["rules"])
			_rebuild_later()
			_changed())
	cat_control.name = "Category"
	cat_control.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(UI.form_row(I18n.t("Category"), cat_control))
	_rules = UI.vbox([], 6)
	_rules.name = "Rules"
	var sc := UI.scroll(UI.margin(_rules, 2))
	sc.custom_minimum_size.y = UI.s(250)
	add_child(sc)
	var camps := _opt([[I18n.t("Current campaign"), "current"], [I18n.t("All campaigns"), "all"]], str(draft["campaigns"]), func(v: Variant) -> void:
		draft["campaigns"] = str(v)
		_changed())
	camps.name = "Campaigns"
	camps.tooltip_text = I18n.t("Whose entries the folder looks at besides the world's: the current campaign's or those of every campaign of the world")
	add_child(UI.form_row(I18n.t("Campaigns"), camps))
	var sort := _opt([[I18n.t("A–Z"), "az"], [I18n.t("Last edited"), "recent"]], str(draft["sort"]), func(v: Variant) -> void:
		draft["sort"] = str(v)
		_changed())
	sort.name = "Sort"
	add_child(UI.form_row(I18n.t("Sort"), sort))
	_preview = UI.muted("", true)
	_preview.name = "Preview"
	_preview.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(_preview)
	rebuild()
	refresh_preview()

# ================================================================ rows

## Build the rule rows again (after a rule or group was added or removed, or a field / op changed its value editor).
func rebuild() -> void:
	_rebuild_queued = false
	UI.clear(_rules)
	var top: Dictionary = draft["rules"]
	_rules.add_child(_mode_switch(top))
	_fill_items(_rules, top, 1)
	_rules.add_child(UI.hbox([UI.button(I18n.t("+ Rule"), "", func() -> void: add_rule(), "Flat"),
		UI.button(I18n.t("+ Group"), "", func() -> void: add_group(), "Flat")], 6))


## A rebuild after the signal that asked for it (an option must not be freed inside its own signal).
func _rebuild_later() -> void:
	if _rebuild_queued:
		return
	_rebuild_queued = true
	_rebuild_now.call_deferred()


func _rebuild_now() -> void:
	if _rebuild_queued:
		rebuild()


func _fill_items(box: VBoxContainer, g: Dictionary, depth: int) -> void:
	var items: Array = g["items"]
	if items.is_empty() and depth == 1:
		box.add_child(UI.muted(I18n.t("No rules yet: the folder shows every entry of its category."), true))
	for i in items.size():
		var it: Dictionary = items[i]
		box.add_child(_group_box(it, items, i, depth + 1) if it.has("items") else _rule_row(it, items, i))


func _mode_switch(g: Dictionary) -> OptionButton:
	var o := _opt([[I18n.t("All rules must match"), "and"], [I18n.t("At least one rule must match"), "or"]], str(g["mode"]), func(v: Variant) -> void:
		g["mode"] = str(v)
		_changed())
	o.name = "Mode"
	o.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	o.fit_to_longest_item = true
	o.clip_text = false
	return o


func _group_box(g: Dictionary, items: Array, i: int, depth: int) -> Control:
	var neg := UI.check(I18n.t("not##smart"), bool(g["not"]), func(on: bool) -> void:
		g["not"] = on
		_changed())
	neg.tooltip_text = I18n.t("Turn the group round: entries that do NOT match it")
	var rm := UI.icon_button("x", I18n.t("Remove the group"), func() -> void:
		items.remove_at(i)
		_rebuild_later()
		_changed(), 13)
	var rows := UI.vbox([UI.hbox([_mode_switch(g), neg, UI.spacer(), rm], 6)], 6)
	_fill_items(rows, g, depth)
	var foot := UI.hbox([UI.button(I18n.t("+ Rule"), "", func() -> void: add_rule(g), "Flat")], 6)
	if depth < UI_DEPTH:
		foot.add_child(UI.button(I18n.t("+ Group"), "", func() -> void: add_group(g), "Flat"))
	rows.add_child(foot)
	var p := UI.panel(UI.margin(rows, 8), "Card")
	p.name = "Group"
	p.set_meta("smart", "group")
	return p


func _rule_row(r: Dictionary, items: Array, i: int) -> Control:
	var cat := str(draft["category"])
	var field_items: Array = []
	for fd: Dictionary in WikiSmart.fields(wid, cat):
		field_items.append([str(fd["label"]), str(fd["key"])])
	if not field_items.any(func(x: Array) -> bool: return str(x[1]) == str(r["field"])):
		field_items.append([WikiSmart.field_label(wid, cat, str(r["field"])), str(r["field"])])
	var fo := _opt(field_items, str(r["field"]), func(v: Variant) -> void:
		r["field"] = str(v)
		var ops := WikiSmart.ops_for(wid, cat, str(v))
		if not ops.has(str(r["op"])):
			r["op"] = str(ops[0])
		r["value"] = WikiSmart.default_value(wid, cat, str(r["field"]), str(r["op"]))
		_rebuild_later()
		_changed())
	fo.name = "Field"
	fo.custom_minimum_size.x = UI.s(190)
	var op_items: Array = WikiSmart.ops_for(wid, cat, str(r["field"])).map(func(o: String) -> Array: return [WikiSmart.op_label(o), o])
	if not op_items.any(func(x: Array) -> bool: return str(x[1]) == str(r["op"])):
		op_items.append([WikiSmart.op_label(str(r["op"])), str(r["op"])])
	var oo := _opt(op_items, str(r["op"]), func(v: Variant) -> void:
		var before := WikiSmart.value_kind(wid, cat, str(r["field"]), str(r["op"]))
		r["op"] = str(v)
		if WikiSmart.value_kind(wid, cat, str(r["field"]), str(r["op"])) != before:
			r["value"] = WikiSmart.default_value(wid, cat, str(r["field"]), str(r["op"]))
			_rebuild_later()
		_changed())
	oo.name = "Op"
	oo.custom_minimum_size.x = UI.s(175)
	var val := _value_editor(r)
	val.name = "Value"
	val.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var neg := UI.check(I18n.t("not##smart"), bool(r["not"]), func(on: bool) -> void:
		r["not"] = on
		_changed())
	neg.name = "Not"
	neg.tooltip_text = I18n.t("Turn the rule round: entries that do NOT match it")
	var rm := UI.icon_button("x", I18n.t("Remove the rule"), func() -> void:
		items.remove_at(i)
		_rebuild_later()
		_changed(), 13)
	var row := UI.hbox([fo, oo, val, neg, rm], 6)
	row.name = "Rule"
	row.set_meta("smart", "rule")
	return row


func _opt(items: Array, selected: Variant, cb: Callable) -> OptionButton:
	var o := UI.option(items, selected, cb)
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	o.fit_to_longest_item = false
	o.clip_text = true
	return o

# ================================================================ value editors

func _value_editor(r: Dictionary) -> Control:
	var cat := str(draft["category"])
	var v: Variant = r.get("value", "")
	match WikiSmart.value_kind(wid, cat, str(r["field"]), str(r["op"])):
		"none":
			return UI.spacer()
		"number":
			var le := UI.line_edit(I18n.t("Number##value"), _num_text(v), func(t: String) -> void:
				var n: Variant = WikiSmart.number_of(t)
				r["value"] = n if n != null else ""
				_changed())
			le.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			return le
		"range":
			var vals: Array = v if v is Array and (v as Array).size() == 2 else ["", ""]
			r["value"] = vals
			var edits: Array = []
			for k in 2:
				var kk := k
				var le := UI.line_edit(I18n.t("from##range") if k == 0 else I18n.t("to##range"), _num_text(vals[k]), func(t: String) -> void:
					var n: Variant = WikiSmart.number_of(t)
					vals[kk] = n if n != null else ""
					_changed())
				le.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				edits.append(le)
			return UI.hbox([edits[0], UI.label("–"), edits[1]], 4)
		"template":
			var items: Array = WikiSmart.category_templates(wid, cat).map(func(k: String) -> Array:
				return [I18n.t(str(WikiTpl.get_tpl(wid, k).get("label", k))), k])
			var cur := str(v[0]) if v is Array and not (v as Array).is_empty() else str(v)
			if cur.strip_edges().is_empty():
				cur = _fit_value(r, items, cur)
			elif not _offers(items, cur):            # a template of another category (or gone): shown as it is
				var t := WikiTpl.get_tpl(wid, cur)
				items.append([I18n.t(str(t.get("label", cur))) if not t.is_empty() else cur, cur])
			return _opt(items, cur, func(x: Variant) -> void:
				r["value"] = str(x)
				_changed())
		"tag":
			var tags := _tags()
			var cur := str(v).trim_prefix("#")
			if tags.is_empty():
				var le := UI.line_edit(I18n.t("Tag##smart"), cur, func(t: String) -> void:
					r["value"] = t.strip_edges().trim_prefix("#")
					_changed())
				le.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				return le
			if not cur.is_empty() and not tags.has(cur):
				tags.append(cur)
			if cur.is_empty():
				r["value"] = str(tags[0])
			return _opt(tags.map(func(t: String) -> Array: return ["#" + t, t]), str(r["value"]), func(x: Variant) -> void:
				r["value"] = str(x)
				_changed())
		"scope":
			var items: Array = [[I18n.t("World"), "world"], [I18n.t("Any campaign"), "campaign"], [I18n.t("Current campaign"), "current"]]
			for c: Dictionary in Wiki.campaigns_of(wid):
				items.append([str(c.get("name", "")), "campaign/" + str(c["id"])])
			var cur := "current" if v is Dictionary else str(v)
			if not cur.begins_with("campaign/"):
				cur = _fit_value(r, items, cur)
			elif not _offers(items, cur):            # a campaign that is gone (or of another world): shown as it is
				items.append([WikiSmart.scope_label(cur, _missing()), cur])
			return _opt(items, cur, func(x: Variant) -> void:
				r["value"] = str(x)
				_changed())
		"known":
			var items: Array = WikiSmart.KNOWN_VALUES.map(func(k: String) -> Array: return [I18n.t(str(WikiSmart.KNOWN_LABELS[k])), k])
			return _opt(items, _fit_value(r, items, str(v)), func(x: Variant) -> void:
				r["value"] = str(x)
				_changed())
		"scale":
			var items: Array = []
			for k in WikiTplStd.SCALE.size():
				items.append([I18n.t(WikiTplStd.SCALE_LABELS[k]), WikiTplStd.SCALE[k]])
			return _opt(items, _fit_value(r, items, str(v)), func(x: Variant) -> void:
				r["value"] = str(x)
				_changed())
		"ref":
			return _ref_editor(r)
	var le := UI.line_edit(I18n.t("Text"), "" if v is Array or v is Dictionary else str(v), func(t: String) -> void:
		r["value"] = t
		_changed())
	le.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return le


## Pages / options to choose (several = any of them); "Current campaign" where the field names a campaign. Values of
## another world (the folder's missing ones) are marked chips before the picker and stay in the value until removed.
func _ref_editor(r: Dictionary) -> Control:
	var cat := str(draft["category"])
	var field := str(r["field"])
	var v: Variant = r.get("value", [])
	var refs: Array = (v as Array).duplicate() if v is Array else ([] if v is Dictionary or WikiSmart.is_blank(v) else [str(v)])
	var miss := _missing()
	var gone: Array = refs.filter(func(x: Variant) -> bool: return miss.has(str(x)))
	refs = refs.filter(func(x: Variant) -> bool: return not miss.has(str(x)))
	var sel := WikiSelect.new().setup(WikiSource.Ctx.new(wid, cid), WikiSmart.picker_field(wid, cat, field), refs)
	sel.name = "RefPicker"
	sel.changed.connect(func(now: Array) -> void:
		r["value"] = gone + now
		_changed())
	var box := UI.hbox([], 6)
	var chips: Array = []
	for g: Variant in gone:
		chips.append(_missing_chip(r, gone, str(g), miss[str(g)], sel))
	if WikiSmart.offers_campaign(wid, cat, field):
		var cur := v is Dictionary
		var chk := UI.check(I18n.t("Current campaign"), cur, func(on: bool) -> void:
			r["value"] = {"campaign": true} if on else gone + sel.refs
			sel.visible = not on
			for c: Variant in chips:
				if is_instance_valid(c):
					(c as Control).visible = not on
			_changed())
		chk.name = "CurrentCampaign"
		sel.visible = not cur
		box.add_child(chk)
	if chips.is_empty():
		box.add_child(sel)
		return box
	# the marked values wrap like the picker's own chips (each one would else widen the dialog by its whole width)
	var flow := UI.flow([], 6)
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for c: Control in chips:
		flow.add_child(c)
	flow.add_child(sel)
	box.add_child(flow)
	return box


## The folder's values of another world ({value: name}; WikiSmart "missing").
func _missing() -> Dictionary:
	return draft["missing"] if draft.get("missing") is Dictionary else {}


## A value of another world the rule still names: its name, marked; pressing it removes it from the rule.
func _missing_chip(r: Dictionary, gone: Array, ref: String, name_of: Dictionary, sel: WikiSelect) -> Button:
	var camp := str(name_of.get("kind", "")) == "campaign"
	var label := WikiSmart.missing_label(name_of)
	var chip := UI.button(label, "", Callable(), "Chip", label + "\n" + (
		I18n.t("Not in this world. The rule works as soon as a campaign with this name exists here.") if camp
		else I18n.t("Not in this world. The rule works as soon as an entry with this name exists here.")))
	chip.name = "MissingRef"                                  # (the first one of a rule; each has the meta "missing")
	chip.set_meta("missing", ref)
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER   # like the picker's chips, not as tall as the row
	chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	chip.icon = UI.icon("x", 11, AppTheme.MUTED)
	chip.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	chip.add_theme_color_override("font_color", AppTheme.WARNING)
	# a long name is cut with "…" (the whole of it in the tooltip): the chip is never wider than MISSING_CHIP_W
	var full := chip.get_combined_minimum_size().x
	if full > UI.s(MISSING_CHIP_W):
		chip.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		chip.custom_minimum_size.x = UI.s(MISSING_CHIP_W)
	chip.pressed.connect(func() -> void:
		gone.erase(ref)
		r["value"] = gone + sel.refs
		chip.hide()
		chip.queue_free()
		_changed())
	return chip


func _offers(items: Array, value: String) -> bool:
	return items.any(func(x: Array) -> bool: return str(x[1]) == value)


## The value an option shows: the stored one when it is offered, else the rule takes the first choice (stored too).
func _fit_value(r: Dictionary, items: Array, value: String) -> String:
	if items.is_empty() or _offers(items, value):
		return value
	r["value"] = str(items[0][1])
	_changed()
	return str(items[0][1])


## After the category changed: rules on fields the category does not have go, ops that do not fit become the field's
## first one (with its first value), template values not of the category become its first template. Groups that end up
## empty stay (they do not filter).
func fit_rules(g: Dictionary) -> void:
	var cat := str(draft["category"])
	var items: Array = g.get("items", [])
	for i in range(items.size() - 1, -1, -1):
		var it: Dictionary = items[i]
		if it.has("items"):
			fit_rules(it)
			continue
		var field := str(it.get("field", ""))
		if field.begins_with("f:") and WikiSmart.field_def(wid, cat, field).is_empty():
			items.remove_at(i)
			continue
		var ops := WikiSmart.ops_for(wid, cat, field)
		if not ops.has(str(it.get("op", ""))):
			it["op"] = str(ops[0])
			it["value"] = WikiSmart.default_value(wid, cat, field, str(it["op"]))
		elif field == "template":
			var keys := WikiSmart.category_templates(wid, cat)
			var vals: Array = it["value"] if it["value"] is Array else [it["value"]]
			if not WikiSmart.is_blank(it["value"]) and not vals.all(func(x: Variant) -> bool: return keys.has(str(x))):
				it["value"] = WikiSmart.default_value(wid, cat, field, str(it["op"]))


func _tags() -> Array:
	var seen := {}
	for p: Dictionary in Wiki.pages(wid):
		for t: Variant in p.get("tags", []):
			seen[str(t)] = true
	var out: Array = seen.keys()
	out.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	return out


func _num_text(v: Variant) -> String:
	var n: Variant = WikiSmart.number_of(v)
	return WikiSmart.format_number(n) if n != null else ""

# ================================================================ editing (also for tests)

## A new rule (title contains …, not filtering until something is typed) in the group ({} = the top). Returns it.
func add_rule(group: Dictionary = {}) -> Dictionary:
	var g: Dictionary = group if not group.is_empty() else draft["rules"]
	var r := {"field": "title", "op": "contains", "value": "", "not": false}
	(g["items"] as Array).append(r)
	rebuild()
	_changed()
	return r


## A new group ("at least one must match", with one empty rule) in the group ({} = the top). Returns it.
func add_group(parent: Dictionary = {}) -> Dictionary:
	var p: Dictionary = parent if not parent.is_empty() else draft["rules"]
	var g := {"mode": "or", "not": false, "items": [{"field": "title", "op": "contains", "value": "", "not": false}]}
	(p["items"] as Array).append(g)
	rebuild()
	_changed()
	return g


func _changed() -> void:
	if _timer != null and _timer.is_inside_tree():
		_timer.start()
	else:
		refresh_preview()


## The preview now: how many entries the rules find and the first names.
func refresh_preview() -> void:
	var found := WikiSmart.pages(wid, draft, cid)
	preview_count = found.size()
	var names := PackedStringArray()
	for i in mini(found.size(), PREVIEW_NAMES):
		names.append(str(found[i]["title"]))
	if found.is_empty():
		_preview.text = I18n.t("No entry matches the rules yet.")
	elif found.size() == 1:
		_preview.text = I18n.t("1 entry: %s") % names[0]
	else:
		_preview.text = I18n.t("%d entries: %s") % [found.size(), ", ".join(names) + (" …" if found.size() > PREVIEW_NAMES else "")]
	_preview.tooltip_text = WikiSmart.describe(wid, draft)


## Store the folder (WikiSmart.save_folder). Returns the stored folder ({} = not saved).
func save() -> Dictionary:
	draft["name"] = _name.text.strip_edges()
	var saved := WikiSmart.save_folder(wid, draft)
	if not saved.is_empty():
		draft = saved
	return saved
