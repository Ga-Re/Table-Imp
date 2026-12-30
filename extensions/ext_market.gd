class_name ExtMarket
extends VBoxContainer
## Marketplace → Extensions: the extensions of ExtCatalog as cards, each with its state and one button (install, update, set up).

signal status_changed(text: String)

const CARD_W := 340.0

var _query := ""
var _notes: VBoxContainer
var _flow: HFlowContainer
var _scroll: ScrollContainer
var _empty: Control
var _queued := false
var _pics := {}                          # "id version" -> Texture2D (null = none)


func _ready() -> void:
	add_theme_constant_override("separation", UI.s(12))
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(UI.muted(tr("Functions that not everybody needs, made and signed by the author of Table Imp. They belong to this computer. Each world can switch them off in its settings."), true))
	_notes = UI.vbox([], 8)
	add_child(_notes)
	_flow = UI.flow([], 14)
	_flow.name = "Offers"
	_scroll = UI.scroll(UI.margin(_flow, 2, 2, 4))
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_scroll)
	_empty = Control.new()
	_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_empty)
	ExtCatalog.bus().changed.connect(_later)
	Extensions.bus().changed.connect(_later)
	_fill()


func set_query(q: String) -> void:
	_query = q.strip_edges().to_lower()
	_later()


## Installing tells of itself several times: filled once.
func _later() -> void:
	if not _queued:
		_queued = true
		_fill.call_deferred()


func _fill() -> void:
	_queued = false
	if not is_inside_tree():
		return
	for c: Node in [_notes, _flow, _empty]:
		UI.clear(c)
	var all := ExtCatalog.list()
	var shown := all.filter(func(x: Dictionary) -> bool: return _query.is_empty() or _words(x["entry"]).contains(_query))
	if Extensions.safe_mode:
		_notes.add_child(_note(tr("Table Imp was not closed properly last time. The extensions are off for safety."), tr("Switch on again"), Extensions.leave_safe_mode))
	if not ExtCatalog.error.is_empty() and not all.is_empty():
		_notes.add_child(_note(I18n.t(ExtCatalog.error) + " " + tr("The saved list is shown."), tr("Try again"), func() -> void: ExtCatalog.refresh(true)))
	_notes.visible = _notes.get_child_count() > 0
	_scroll.visible = not shown.is_empty()
	_empty.visible = shown.is_empty()
	status_changed.emit("" if shown.is_empty() else (tr("1 extension") if shown.size() == 1 else tr("%d extensions") % shown.size()))
	for x: Dictionary in shown:
		_flow.add_child(_card(x))
	if not shown.is_empty():
		return
	var es: Control
	if not all.is_empty():
		es = UI.empty_state("search", tr("Nothing found"), tr("No extension matches your search."))
	elif ExtCatalog.loading:
		es = UI.empty_state("loader", tr("Loading …"), tr("Fetching the list of extensions."))
	elif not ExtCatalog.error.is_empty():
		es = UI.empty_state("triangle-alert", I18n.t(ExtCatalog.error), tr("Check the internet connection. Installed extensions keep working."), tr("Try again"), func() -> void: ExtCatalog.refresh(true))
	else:
		es = UI.empty_state("puzzle", tr("No extensions yet"), tr("As soon as there are some, they appear here."))
	_empty.add_child(UI.full_rect(es))


static func _words(e: Dictionary) -> String:
	return (ExtFile.text(e.get("name", "")) + "\n" + ExtFile.text(e.get("description", ""))).to_lower()


func _note(text: String, action: String, go: Callable) -> Control:
	var b := UI.button(action, "", go)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return UI.panel(UI.hbox([UI.icon_rect("triangle-alert", 16, AppTheme.WARNING), UI.muted(text, true), b], 10), "Inset")


## [text, colour, icon] of the badge on the picture; [] = none.
func _badge(state: String) -> Array:
	match state:
		"installed":
			return [tr("Installed"), AppTheme.SUCCESS.darkened(0.2), "check"]
		"off":
			return [tr("Installed, switched off"), AppTheme.SURFACE3, "power"]
		"update":
			return [tr("Update available"), AppTheme.WARNING.darkened(0.4), "refresh-cw"]
		"restart":
			return [tr("Restart needed"), AppTheme.WARNING.darkened(0.4), "refresh-cw"]
		"broken":
			return [tr("Does not work"), AppTheme.DANGER.darkened(0.3), "triangle-alert"]
	return []


func _card(x: Dictionary) -> Control:
	var id := str(x["id"])
	var e: Dictionary = x["entry"]
	var state := str(x["state"])
	var area := Control.new()
	area.custom_minimum_size = UI.sv(CARD_W - 24, 176)
	area.clip_contents = true
	area.add_child(UI.full_rect(UI.icon_rect("puzzle", 48, AppTheme.MUTED)))
	var rect := TextureRect.new()
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	area.add_child(UI.full_rect(rect))
	_show_picture(rect, area.get_child(0), x)
	var here := bool((x["package"] as Dictionary).get("installed", false))
	var badge := _badge(state) if state != "too_new" or not here else [tr("New version"), AppTheme.WARNING.darkened(0.4), "refresh-cw"]
	if not badge.is_empty():
		var b := MarketCard.badge(str(badge[0]), badge[1], AppTheme.TEXT, str(badge[2]))
		b.size_flags_vertical = Control.SIZE_SHRINK_END
		area.add_child(UI.full_rect(UI.margin(b, 8)))
	var title := UI.label(ExtFile.text(e.get("name", id)), "H3")
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var about := UI.muted(ExtFile.text(e.get("description", "")), true)
	for l: Label in [title, about]:
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var facts := tr("Version %s") % str(e["version"])
	if state == "update" or (state == "too_new" and here):
		facts += " · " + tr("installed: %s") % str((x["package"]["manifest"] as Dictionary).get("version", "?"))
	if Store.i(e.get("size", 0)) > 0:
		facts += " · " + Store.human_size(float(e["size"]))
	var rows := UI.vbox([area, title, UI.label(facts, "Small"), about], 8)
	var news := ExtFile.text(e.get("news", ""))
	if not news.is_empty():
		var n := UI.muted(tr("New: %s") % news, true)
		n.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		rows.add_child(n)
	if state == "broken":
		rows.add_child(_warn(I18n.t(str(x["package"]["error"]))))
	elif state == "restart":
		rows.add_child(_warn(tr("The new version works after a restart of Table Imp.")))
	elif state == "too_new":
		rows.add_child(_warn(tr("Version %s needs Table Imp %s or newer.") % [str(e["version"]), str(e.get("min_app", ""))]))
	var gap := UI.spacer()
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rows.add_child(gap)
	rows.add_child(_action(id, state, here))
	rows.custom_minimum_size.x = UI.s(CARD_W - 24)
	var c := UI.panel(rows, "Card")
	c.name = "Offer_" + id
	return c


func _warn(text: String) -> Label:
	var l := UI.muted(text, true)
	l.add_theme_color_override("font_color", AppTheme.WARNING)
	return l


func _action(id: String, state: String, here: bool) -> Control:
	var row := UI.hbox([], 8)
	if state in ["get", "update", "busy"]:
		var go := UI.primary(tr("Loading …") if state == "busy" else (tr("Update##ext") if state == "update" else tr("Install##ext")), "download", func() -> void: ExtPage.get_online(id, self))
		go.name = "Go"
		go.disabled = state == "busy"
		row.add_child(go)
	if state == "restart":
		row.add_child(ExtPage.restart_button())
	if here:
		var set_up := UI.button(tr("Settings"), "settings", func() -> void:
			ExtPage.chosen = id
			App.navigate("settings", {"tab": "extensions"}))
		set_up.name = "SetUp"
		row.add_child(set_up)
	return row


func _show_picture(rect: TextureRect, empty: Control, x: Dictionary) -> void:
	var key := "%s %s" % [x["id"], x["entry"]["version"]]
	if not _pics.has(key):
		var img: Image = await ExtCatalog.picture(x["entry"])
		if img == null:
			img = (x["package"] as Dictionary).get("picture")
		if img == null:
			return                               # asked again at the next filling
		_pics[key] = ImageTexture.create_from_image(img)
	if is_instance_valid(rect):
		rect.texture = _pics[key]
		empty.visible = false
