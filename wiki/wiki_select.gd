class_name WikiSelect
extends HFlowContainer
## A select field of a wiki page in edit mode (plan docs/PLAN-wiki-merge.md §3.2): the chosen values as chips (× removes;
## an own option shows its label) and a button that opens the picker: search, the candidates of the field's sources
## (strictly filtered, WikiSource; a smart folder source offers the folder's entries like a wiki source),
## "add" for a free value (add_option), "+ New …" to make a wiki page of the source's template and choose it (a players
## source: "+ New player", a new global player).
## Values that no longer pass the filters stay and are marked. Emits changed(refs) on every change.

signal changed(refs: Array)

var ctx: WikiSource.Ctx
var field: Dictionary = {}
var refs: Array = []
var _popup: PopupPanel


func setup(c: WikiSource.Ctx, f: Dictionary, values: Array) -> WikiSelect:
	ctx = c
	field = f
	refs = values.duplicate()
	add_theme_constant_override("h_separation", UI.s(4))
	add_theme_constant_override("v_separation", UI.s(4))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fill()
	return self


func _multi() -> bool:
	return bool(field.get("multi", false))


func _fill() -> void:
	var keep: Node = _popup if is_instance_valid(_popup) else null
	for c: Node in get_children():
		if c != keep:                         # the open picker stays (several values: pick on)
			remove_child(c)
			c.queue_free()
	for r: Variant in refs:
		var ref := str(r)
		var label := option_label(field, ref.substr(4)) if ref.begins_with("opt/") else WikiSource.label_of(ctx, ref)
		var fits := WikiSource.fits(ctx, field, ref) or ref.begins_with("text/")
		var chip := UI.button(label, "", Callable(), "Chip", I18n.t("Does not fit the filters of this field any more") if not fits else "")
		chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		chip.icon = UI.icon("x", 11, AppTheme.MUTED)
		chip.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		chip.pressed.connect(func() -> void:
			refs.erase(ref)
			_fill()
			changed.emit(refs.duplicate()))
		if not fits:
			chip.add_theme_color_override("font_color", AppTheme.WARNING)
		add_child(chip)
	var max_n := int(field.get("max", 0))
	if refs.is_empty() or (_multi() and (max_n <= 0 or refs.size() < max_n)) or not _multi():
		var b := UI.button(I18n.t("Choose …") if refs.is_empty() else (I18n.t("Add …") if _multi() else I18n.t("Change …")), "chevron-down", open_picker, "Flat")
		b.name = "Pick"
		add_child(b)


## The label of an own option of the field ("friendly" → "Friendly" / „Freundlich“, like the page shows it in read mode);
## a value that is no option (a value used before, a free value) stays as it is.
static func option_label(f: Dictionary, value: String) -> String:
	for s: Variant in f.get("sources", []):
		if s is Dictionary:
			for o: Variant in (s as Dictionary).get("options", []):
				if o is Array and (o as Array).size() >= 2 and str(o[0]) == value:
					return I18n.t(str(o[1])) if not str(o[1]).is_empty() else value
	return value


func open_picker() -> void:
	if _popup != null and is_instance_valid(_popup):
		_popup.queue_free()
	_popup = PopupPanel.new()
	var search := UI.search_box(I18n.t("Search …"))
	var list := ItemList.new()
	list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	list.custom_minimum_size = UI.sv(320, 260)
	list.select_mode = ItemList.SELECT_SINGLE
	var extra := UI.vbox([], 4)
	var box := UI.vbox([search, list, extra], 6)
	_popup.add_child(UI.margin(box, 8))
	var rows: Array = []                       # filled in place: the lambdas below see the same array
	var fill := func(q: String) -> void:
		list.clear()
		rows.clear()
		rows.append_array(WikiSource.candidates(ctx, field, q, 200))
		for it: Dictionary in rows:
			var on := refs.has(str(it["ref"]))
			var label := ("✓ " if on else "") + str(it["label"])
			list.add_item(label, UI.icon(str(it.get("icon", "circle")) if not str(it.get("icon", "")).is_empty() else "circle", 14, AppTheme.MUTED))
		UI.clear(extra)
		var t := q.strip_edges()
		if not t.is_empty() and bool(field.get("add_option", false)) and not rows.any(func(it: Dictionary) -> bool: return str(it["label"]).to_lower() == t.to_lower()):
			extra.add_child(UI.button(I18n.t("Use “%s”") % t, "plus", func() -> void:
				_pick("text/" + t)
				_popup.hide(), "Flat"))
		var tpl_key := _create_template()
		if bool(field.get("create", false)) and not tpl_key.is_empty():
			var tl := I18n.t(str(WikiTpl.get_tpl(ctx.wid, tpl_key).get("label", tpl_key)))
			extra.add_child(UI.button(I18n.t("+ New %s “%s”") % [tl, t] if not t.is_empty() else I18n.t("+ New %s …") % tl, "file-plus", func() -> void:
				_popup.hide()
				_create(tpl_key, t), "Flat"))
		if bool(field.get("create", false)) and _has_source("players"):
			var nb := UI.button(I18n.t("+ New player “%s”") % t if not t.is_empty() else I18n.t("+ New player …"), "user-plus", func() -> void:
				_popup.hide()
				_new_player(t), "Flat")
			nb.name = "NewPlayer"
			extra.add_child(nb)
	search.text_changed.connect(func(q: String) -> void: fill.call(q))
	var last := [-1, 0]                        # [row, time] of the last click: a double click picks once
	var choose := func(i: int) -> void:
		if i < 0 or i >= rows.size() or not is_instance_valid(_popup):
			return
		_pick(str(rows[i]["ref"]))
		if not _multi():
			_popup.hide()
		else:
			fill.call(search.text)
	# the list is cleared and filled again on a pick: not inside its own signal
	list.item_activated.connect(func(i: int) -> void:
		if int(last[0]) == i and Time.get_ticks_msec() - int(last[1]) < 600:
			return
		choose.call_deferred(i))
	list.item_clicked.connect(func(i: int, _at: Vector2, mb: int) -> void:
		if mb == MOUSE_BUTTON_LEFT:
			var now := Time.get_ticks_msec()
			if int(last[0]) == i and now - int(last[1]) < 600:
				return                               # the second press of a double click (a multi field would undo the pick)
			last[0] = i
			last[1] = now
			choose.call_deferred(i))
	search.text_submitted.connect(func(_q: String) -> void:
		if not rows.is_empty():
			_pick(str(rows[0]["ref"]))
			if not _multi():
				_popup.hide())
	fill.call("")
	_popup.popup_hide.connect(_popup.queue_free)
	add_child(_popup)
	var at := get_screen_position() + Vector2(0, size.y)
	_popup.popup(Rect2i(Vector2i(at), Vector2i(UI.s(340), 0)))
	search.grab_focus.call_deferred()


func _pick(ref: String) -> void:
	if refs.has(ref):
		if _multi():
			refs.erase(ref)
	elif _multi():
		refs.append(ref)
	else:
		refs = [ref]
	_fill()
	changed.emit(refs.duplicate())


func _has_source(kind: String) -> bool:
	return (field.get("sources", []) as Array).any(func(x: Variant) -> bool: return x is Dictionary and str((x as Dictionary).get("kind", "")) == kind)


## "+ New player" of a players source: a new global player (PlayerWindow.create_player, next free colour) is chosen.
func _new_player(title: String) -> void:
	var make := func(t: String) -> void:
		var p := PlayerWindow.create_player(t)
		_pick("player/" + str(p["id"]))
	if not title.strip_edges().is_empty():
		make.call(title)
		return
	UI.prompt(self, I18n.t("New player"), I18n.t("Name"), "", make)


## The template a "+ New" makes: the first wiki template of the field's sources that is switched on.
func _create_template() -> String:
	for s: Dictionary in field.get("sources", []):
		if str(s.get("kind", "")) == "wiki":
			for k: Variant in WikiSource.wiki_templates(ctx.wid, s):
				if WikiTpl.is_on(ctx.wid, str(k)):
					return str(k)
	return ""


func _create(tpl_key: String, title: String) -> void:
	var make := func(t: String) -> void:
		var cid := ctx.cid if WikiScope.default_scope(ctx.wid, tpl_key, ctx.cid) == "campaign" else ""
		var n := Wiki.new_entry(ctx.wid, tpl_key, t, cid)
		if n.is_empty():
			return
		ctx.forget()                              # the new page is a candidate now
		_pick("wiki/" + str(n["id"]))
	if not title.strip_edges().is_empty():
		make.call(title)
		return
	UI.prompt(self, I18n.t("New %s") % I18n.t(str(WikiTpl.get_tpl(ctx.wid, tpl_key).get("label", tpl_key))), I18n.t("Name"), "", make)
