class_name WikiFilterPanel
extends VBoxContainer
## The filter of the wiki list (WikiFilter): the choices of each group as chips with the number of entries behind them,
## several at once. Folded away, the choices made stay as small chips; a click on one takes it back.
##   set_open(on)   fill(...) after every change of the entries or the choices   signal changed: the choices were changed

signal changed
signal save_requested

## Tags shown before "+ n more", and from how many tags on there is a field to find one.
const TAGS_SHOWN := 14
## The panel takes at most this share of the list's height.
const MAX_SHARE := 0.55

var prefs: Dictionary = {}
var _picks: HFlowContainer                 # folded: the choices made
var _fold: Collapsible
var _scroll: ScrollContainer
var _box: VBoxContainer
var _foot: HBoxContainer
var _tag_flow: HFlowContainer
var _tag_all := false                      # every tag is shown
var _tag_query := ""
var _tags: Array = []                      # [[tag, count, entries that have it], …], the most used first
var _wid := ""
var _open := false


func _init() -> void:
	add_theme_constant_override("separation", UI.s(6))
	_picks = UI.flow([], 4)
	_picks.name = "FilterPicks"
	_box = UI.vbox([], 12)
	_scroll = UI.scroll(_box)
	_scroll.size_flags_vertical = Control.SIZE_FILL
	_foot = UI.hbox([], 4)
	var inner := UI.vbox([_scroll, _foot], 8)
	_fold = UI.collapsible(UI.panel(UI.margin(inner, 4), "Inset"), false)
	_fold.name = "FilterPanel"
	add_child(_picks)
	add_child(_fold)
	_box.minimum_size_changed.connect(fit)


func is_open() -> bool:
	return _open


func set_open(on: bool, animate: bool = true) -> void:
	_open = on
	_fold.set_expanded(on, animate)
	_show_picks()
	fit()


## The panel is as high as its choices, but leaves the list its room.
func fit() -> void:
	var host := get_parent() as Control
	var room := host.size.y * MAX_SHARE if host != null and host.size.y > 0.0 else float(UI.s(300))
	_scroll.custom_minimum_size.y = minf(_box.get_combined_minimum_size().y, maxf(room, UI.s(150)))


## all: the entries the scope lets through; test: WikiFilter.compile(prefs); can_save: offer the smart folder.
func fill(wid: String, all: Array, test: WikiFilter.Test, has_campaign: bool, can_save: bool) -> void:
	_wid = wid
	_show_picks()
	if not _open:
		return                               # the counts are only worked out while they are seen
	var at := _scroll.scroll_vertical
	UI.clear(_box)
	UI.clear(_foot)
	_kinds(all, test)
	_tag_group(all, test)
	if not test.know_cid.is_empty():
		var states := {}
		for p: Dictionary in all:
			if test.passes(p, "know"):
				var s := Wiki.known(test.know_cid, str(p["id"]))
				states[s] = int(states.get(s, 0)) + 1
		var f := _group("eye", I18n.t("Players' knowledge"))
		for s: String in WikiFilter.KNOW:
			f.add_child(_chip("know", s, I18n.t(str(WikiPagePanel.STATE_LABELS[s])), int(states.get(s, 0)), str(WikiPagePanel.STATE_ICONS[s]), AppTheme.ink(WikiPagePanel.STATE_COLORS[s])))
	if has_campaign:
		var f := _group("globe", I18n.t("Applies to"))
		for s: Array in WikiFilter.SCOPES:
			f.add_child(_single("scope", str(s[0]), I18n.t(str(s[1])), "both"))
	var ages := _group("clock", I18n.t("Last edited"))
	for a: Array in WikiFilter.AGES:
		ages.add_child(_single("age", str(a[0]), I18n.t(str(a[1])), ""))
	var lacks := _group("square-pen", I18n.t("Still to do##wiki filter"))
	for m: Array in WikiFilter.MISSING:
		var n := all.filter(func(p: Dictionary) -> bool: return WikiFilter.Test.lacks(p, str(m[0])) and test.passes(p, "missing")).size()
		lacks.add_child(_chip("missing", str(m[0]), I18n.t(str(m[1])), n))
	var n_on := WikiFilter.count(prefs)
	var clear := UI.button(I18n.t("Reset filters"), "x", _reset, "Flat")
	clear.name = "ResetFilters"
	clear.disabled = n_on == 0
	_foot.add_child(clear)
	if can_save:
		_foot.add_child(UI.spacer())
		var save := UI.icon_button(WikiSmart.DEFAULT_ICON, I18n.t("Save the current filter as a smart folder …"), save_requested.emit, 15)
		save.disabled = n_on == 0
		_foot.add_child(save)
	fit()
	_scroll.set_deferred("scroll_vertical", at)


func _reset() -> void:
	WikiFilter.reset(prefs)
	_tag_query = ""
	changed.emit()

# ================================================================ groups

## A titled group; -> the flow its chips go into. extra: a control at the right end of the title.
func _group(icon: String, title: String, extra: Control = null) -> HFlowContainer:
	var l := UI.label(title, "Small")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_color_override("font_color", AppTheme.MUTED)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var head := UI.hbox([UI.icon_rect(icon, 13, AppTheme.MUTED), l], 6)
	if extra != null:
		head.add_child(extra)
	var f := UI.flow([], 5)
	_box.add_child(UI.vbox([head, f], 5))
	return f


## Categories; below a chosen one its templates, to narrow it down.
func _kinds(all: Array, test: WikiFilter.Test) -> void:
	var n := {}
	var there := {}
	for p: Dictionary in all:
		var k := Wiki.kind_of(p)
		there[k] = true
		if test.passes(p, "kind"):
			n[k] = int(n.get(k, 0)) + 1
	var f := _group("layers", I18n.t("Categories and templates"))
	for c: Dictionary in WikiTpl.categories(_wid):
		var id := str(c["id"])
		var keys: Array = (c["templates"] as Array).filter(func(k: String) -> bool: return there.has(k) or test.tpls.has(k))
		var on := test.cats.has(id) or test.refined.has(id)
		if keys.is_empty() and not on:
			continue
		var sum := 0
		for k: String in keys:
			sum += int(n.get(k, 0))
		var first := WikiTpl.get_tpl(_wid, str(keys[0])) if not keys.is_empty() else {}
		var chip := _button(I18n.t(str(c["label"])), sum, on, str(first.get("icon", "folder")), AppTheme.ink(Color(str(first.get("color", WikiTpl.DEFAULT_COLOR)))))
		chip.pressed.connect(func() -> void:
			# off: its templates go with it
			WikiFilter.put(prefs, "tpl", WikiFilter.picked(prefs, "tpl").filter(func(k: String) -> bool: return WikiTpl.category_of(_wid, k) != id))
			var cats := WikiFilter.picked(prefs, "cat")
			cats.erase(id)
			if not on:
				cats.append(id)
			WikiFilter.put(prefs, "cat", cats)
			changed.emit())
		f.add_child(chip)
		if on and keys.size() > 1:
			var sub := UI.flow([], 5)
			for k: String in keys:
				var t := WikiTpl.get_tpl(_wid, k)
				sub.add_child(_chip("tpl", k, I18n.t(str(t.get("label", k))), int(n.get(k, 0)), str(t.get("icon", "file-text")), AppTheme.ink(Color(str(t.get("color", WikiTpl.DEFAULT_COLOR))))))
			var line := ColorRect.new()
			line.color = Color(AppTheme.ACCENT, 0.5)
			line.custom_minimum_size.x = UI.s(2)
			sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			f.get_parent().add_child(UI.margin(UI.hbox([line, sub], 8), 0, 4, 0))


func _tag_group(all: Array, test: WikiFilter.Test) -> void:
	var n := {}
	var names := {}                          # lower case -> as written
	var total := {}                          # the order: it stays while the choices change
	for p: Dictionary in all:
		var hit := test.passes(p, "tag")
		for t: Variant in p.get("tags", []):
			var low := str(t).to_lower()
			if not names.has(low):
				names[low] = str(t)
			total[low] = int(total.get(low, 0)) + 1
			if hit:
				n[low] = int(n.get(low, 0)) + 1
	for key: String in ["tag", "not_tag"]:
		for t: String in WikiFilter.picked(prefs, key):
			if not names.has(t.to_lower()):
				names[t.to_lower()] = t          # chosen, but no entry has it here: it can still be taken back
	if names.is_empty():
		return
	_tags = names.keys().map(func(k: String) -> Array: return [names[k], int(n.get(k, 0)), int(total.get(k, 0))])
	_tags.sort_custom(func(a: Array, b: Array) -> bool:
		return a[2] > b[2] if a[2] != b[2] else str(a[0]).naturalnocasecmp_to(str(b[0])) < 0)
	var mode: Button = null
	if WikiFilter.picked(prefs, "tag").size() > 1:
		var every := bool(prefs.get("tag_all", false))
		mode = _button(I18n.t("All of them##tags") if every else I18n.t("One of them##tags"), -1, every)
		mode.tooltip_text = I18n.t("One of the chosen tags is enough, or an entry needs all of them")
		mode.pressed.connect(func() -> void:
			prefs["tag_all"] = not every
			changed.emit())
		mode.name = "TagMode"
	_tag_flow = _group("hash", I18n.t("Tags"), mode)
	_tag_flow.name = "TagChips"
	if _tags.size() > TAGS_SHOWN:
		var find := UI.search_box(I18n.t("Find a tag …"), func(t: String) -> void:
			_tag_query = t
			_fill_tags())
		find.text = _tag_query
		_tag_flow.get_parent().add_child(find)
		_tag_flow.get_parent().move_child(find, 1)
	_fill_tags()


func _fill_tags() -> void:
	UI.clear(_tag_flow)
	var on := WikiFilter.picked(prefs, "tag").map(func(t: String) -> String: return t.to_lower())
	var off := WikiFilter.picked(prefs, "not_tag").map(func(t: String) -> String: return t.to_lower())
	var q := _tag_query.strip_edges().trim_prefix("#").to_lower()
	var left := 0
	var shown := 0
	for t: Array in _tags:
		var low := str(t[0]).to_lower()
		var chosen := on.has(low) or off.has(low)
		if not q.is_empty() and not low.contains(q) and not chosen:
			continue
		if not chosen and q.is_empty() and not _tag_all and shown >= TAGS_SHOWN:
			left += 1
			continue
		shown += 1
		_tag_flow.add_child(_tag_chip(str(t[0]), int(t[1]), on.has(low), off.has(low)))
	if left > 0 or (_tag_all and _tags.size() > TAGS_SHOWN and q.is_empty()):
		var more := UI.button(I18n.t("+ %d more") % left if left > 0 else I18n.t("Show fewer"), "", func() -> void:
			_tag_all = not _tag_all
			_fill_tags.call_deferred(), "Flat")
		more.add_theme_font_size_override("font_size", UI.s(12))
		_tag_flow.add_child(more)


## Click: with this tag; right click: without it; again: back.
func _tag_chip(tag: String, n: int, on: bool, off: bool) -> Button:
	var b := _button(("− #" if off else "#") + tag, -1 if off else n, on or off, "", AppTheme.ACCENT)
	b.tooltip_text = I18n.t("Click: only entries with this tag. Right click: only entries without it.")
	if off:
		for c: String in ["font_color", "font_pressed_color", "font_hover_color", "font_hover_pressed_color"]:
			b.add_theme_color_override(c, AppTheme.DANGER)
	b.button_mask = MOUSE_BUTTON_MASK_LEFT
	b.pressed.connect(_pick_tag.bind(tag, false))
	b.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			b.accept_event()
			_pick_tag(tag, true))
	return b


func _pick_tag(tag: String, without: bool) -> void:
	var same := func(t: String) -> bool: return t.to_lower() != tag.to_lower()
	var on := WikiFilter.picked(prefs, "tag")
	var off := WikiFilter.picked(prefs, "not_tag")
	var had := on.size() + off.size()
	var key := "not_tag" if without else "tag"
	var was := not WikiFilter.picked(prefs, key).all(same)
	on = on.filter(same)
	off = off.filter(same)
	if not was and (without or on.size() + off.size() == had):
		(off if without else on).append(tag)
	WikiFilter.put(prefs, "tag", on)
	WikiFilter.put(prefs, "not_tag", off)
	changed.emit()

# ================================================================ chips

func _button(text: String, n: int, on: bool, icon: String = "", color: Color = Color.WHITE) -> Button:
	var b := UI.chip(text if n < 0 else "%s  %d" % [text, n], on)
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if not icon.is_empty():
		b.icon = UI.icon(icon, 13, color)
		b.add_theme_constant_override("h_separation", UI.s(5))
	if n == 0 and not on:
		b.modulate.a = 0.45                    # nothing behind it with the other choices
	return b


func _chip(key: String, value: String, text: String, n: int, icon: String = "", color: Color = Color.WHITE) -> Button:
	var b := _button(text, n, WikiFilter.picked(prefs, key).has(value), icon, color)
	b.pressed.connect(func() -> void:
		WikiFilter.toggle(prefs, key, value)
		changed.emit())
	return b


## One of several (scope, age); the chosen one again: back to the default.
func _single(key: String, value: String, text: String, default: String) -> Button:
	var on := str(prefs.get(key, default)) == value
	var b := _button(text, -1, on)
	b.pressed.connect(func() -> void:
		if on or value == default:
			prefs.erase(key)
		else:
			prefs[key] = value
		changed.emit())
	return b


## [[text, Callable that takes the choice back], …]
func picks() -> Array:
	var out: Array = []
	var drop := func(key: String, value: String) -> Callable: return func() -> void: WikiFilter.toggle(prefs, key, value)
	var tpls := WikiFilter.picked(prefs, "tpl")
	var refined := tpls.map(func(k: String) -> String: return WikiTpl.category_of(_wid, k))
	var labels := {}
	for c: Dictionary in WikiTpl.categories(_wid):
		labels[str(c["id"])] = I18n.t(str(c["label"]))
	for id: String in WikiFilter.picked(prefs, "cat"):
		if not refined.has(id):                # its templates tell it already
			out.append([str(labels.get(id, id)), drop.call("cat", id)])
	for k: String in tpls:
		var cat := WikiTpl.category_of(_wid, k)
		out.append([I18n.t(str(WikiTpl.get_tpl(_wid, k).get("label", k))), func() -> void:
			WikiFilter.toggle(prefs, "tpl", k)
			# the last template of a category: the category goes too (it would widen the list)
			if not WikiFilter.picked(prefs, "tpl").any(func(x: String) -> bool: return WikiTpl.category_of(_wid, x) == cat):
				WikiFilter.put(prefs, "cat", WikiFilter.picked(prefs, "cat").filter(func(c: String) -> bool: return c != cat))])
	for t: String in WikiFilter.picked(prefs, "tag"):
		out.append(["#" + t, drop.call("tag", t)])
	for t: String in WikiFilter.picked(prefs, "not_tag"):
		out.append(["− #" + t, drop.call("not_tag", t)])
	for s: String in WikiFilter.picked(prefs, "know"):
		out.append([I18n.t(str(WikiPagePanel.STATE_LABELS.get(s, s))), drop.call("know", s)])
	for m: Array in WikiFilter.MISSING:
		if WikiFilter.picked(prefs, "missing").has(m[0]):
			out.append([I18n.t(str(m[1])), drop.call("missing", str(m[0]))])
	for a: Array in WikiFilter.AGES:
		if str(prefs.get("age", "")) == str(a[0]):
			out.append([I18n.t(str(a[1])), func() -> void: prefs.erase("age")])
	for s: Array in WikiFilter.SCOPES:
		if s[0] != "both" and WikiFilter.scope(prefs) == str(s[0]):
			out.append([I18n.t(str(s[1])), func() -> void: prefs.erase("scope")])
	return out


func _show_picks() -> void:
	UI.clear(_picks)
	var list := picks() if not _open and not _wid.is_empty() else []
	_picks.visible = not list.is_empty()
	for p: Array in list:
		var b := UI.chip(str(p[0]), true)
		b.toggle_mode = false
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.icon = UI.icon("x", 11, AppTheme.MUTED)
		b.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		b.tooltip_text = I18n.t("Take this filter back")
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.add_theme_color_override("font_color", AppTheme.ACCENT)
		b.pressed.connect(func() -> void:
			(p[1] as Callable).call()
			changed.emit())
		_picks.add_child(b)
	if list.size() > 1:
		var clear := UI.icon_button("x", I18n.t("Reset filters"), _reset, 13)
		clear.focus_mode = Control.FOCUS_NONE
		_picks.add_child(clear)
