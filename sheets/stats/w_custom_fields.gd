extends SheetWidget
## The template's own fields (design 4.4 "custom_fields"): params.keys picks and orders them (default: every field of the
## template). Types: int (SpinBox, min/max/default), text (line, max length), bool (check box), choice (options). Values
## live in sheet.custom.<key>; a template update never loses them (unknown keys are kept).

const H := preload("res://sheets/stats/stat_kit.gd")

var _flow: HFlowContainer


func _build() -> void:
	_flow = UI.flow([], 12)
	_flow.name = "Fields"
	add_child(_flow)


func wants(_keys: Array) -> bool:
	return true


func refresh() -> void:
	if session == null or _flow == null or PeopleUtil.has_focus_inside(_flow):
		return
	UI.clear(_flow)
	var t := session.template
	var fields: Dictionary = t.data.get("fields", {}) if t != null and t.data.get("fields") is Dictionary else {}
	var keys: Array = params.get("keys") if params.get("keys") is Array and not (params["keys"] as Array).is_empty() else fields.keys()
	var n := 0
	for k: Variant in keys:
		var fd: Variant = fields.get(str(k))
		if fd is Dictionary:
			var c := _control(str(k), fd)
			if c != null:
				_flow.add_child(c)
				n += 1
	if n == 0:
		_flow.add_child(UI.muted(I18n.t("This sheet template has no own fields."), true))


func _value(key: String, fd: Dictionary) -> Variant:
	var custom: Variant = SheetDoc.dig(session.doc, ["sheet", "custom"])
	if custom is Dictionary and (custom as Dictionary).has(key):
		return custom[key]
	return fd.get("default")


func _control(key: String, fd: Dictionary) -> Control:
	var title := SheetTemplate.text_of(fd.get("label", ""), RuleSet.pretty(key))
	var path := "sheet.custom." + key
	var v: Variant = _value(key, fd)
	var c: Control
	match str(fd.get("type", "")):
		"int":
			var sp := UI.spin(float(fd.get("min", -9999)), float(fd.get("max", 9999)), 1, float(Store.i(v, 0)), func(nv: float) -> void:
				H.report(session.set_value(path, int(nv))))
			sp.custom_minimum_size.x = UI.s(90)
			sp.editable = editable()
			c = sp
		"text":
			var e := H.line(str(v) if v != null else "", "", func(t: String) -> void: H.report(session.set_value(path, t)), not editable())
			e.max_length = clampi(Store.i(fd.get("max", 200), 200), 1, 4000)
			e.custom_minimum_size.x = UI.s(160)
			c = e
		"bool":
			var cb := UI.check("", bool(v) if v != null else false, func(on: bool) -> void: H.report(session.set_value(path, on)))
			cb.disabled = not editable()
			c = cb
		"choice":
			var items: Array = [["—", ""]]
			for op: Variant in fd.get("options", []) if fd.get("options") is Array else []:
				if op is String:
					items.append([op, op])
				elif op is Dictionary:
					items.append([SheetTemplate.text_of((op as Dictionary).get("label", op["value"]), str(op["value"])), str(op["value"])])
			var o := UI.option(items, str(v) if v != null else "", func(nv: Variant) -> void:
				H.report(session.set_value(path, H.text_or_null(str(nv)))))
			o.disabled = not editable()
			c = o
		_:
			return null
	c.name = "Field_" + key
	c.set_meta("custom_key", key)
	return H.field(title, c, 100)
