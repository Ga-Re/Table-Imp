class_name ArtMarket
extends VBoxContainer
## Marketplace → Picture styles: the styles on offer and the installed ones as cards.

signal status_changed(text: String)

const CARD_W := 440.0
const THUMB_H := 40.0

var _query := ""
var _flow: HFlowContainer
var _scroll: ScrollContainer
var _empty: Control
var _offers: Array = []
var _loading := true
var _busy := {}                          # style id -> true while it is downloaded


func _ready() -> void:
	add_theme_constant_override("separation", UI.s(12))
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(UI.muted(tr("Pictures in one drawing style for the compendium, wiki, tokens and campaigns, wherever you have no picture of your own. Styles can be mixed per area and per world in the settings. More pictures follow with updates; until then a symbol of the style stands in."), true))
	_flow = UI.flow([], 14)
	_flow.name = "Styles"
	_scroll = UI.scroll(UI.margin(_flow, 2, 2, 4))
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_scroll)
	_empty = Control.new()
	_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_empty)
	ArtPacks.hub().changed.connect(_fill)
	_fill()
	reload(false)


func set_query(q: String) -> void:
	_query = q.strip_edges().to_lower()
	_fill()


func reload(fresh := true) -> void:
	_loading = true
	_offers = await ArtPacks.available(fresh)
	_loading = false
	_fill()


## [[id, offer ({} = only installed)]]
func _list() -> Array:
	var out: Array = []
	var seen := {}
	for e: Dictionary in _offers:
		out.append([str(e["id"]), e])
		seen[str(e["id"])] = true
	for id in ArtPacks.installed():
		if not seen.has(id):
			out.append([id, {}])
	return out


func _fill() -> void:
	if not is_inside_tree():
		return
	UI.clear(_flow)
	UI.clear(_empty)
	var shown := _list().filter(func(x: Array) -> bool:
		return _query.is_empty() or (_name(x) + "\n" + _about(x)).to_lower().contains(_query))
	for x: Array in shown:
		_flow.add_child(_card(x))
	_scroll.visible = not shown.is_empty()
	_empty.visible = shown.is_empty()
	status_changed.emit("" if shown.is_empty() else tr("1 style") if shown.size() == 1 else tr("%d styles") % shown.size())
	if shown.is_empty():
		var es := UI.empty_state("loader", tr("Loading …"), tr("Fetching the list of picture styles.")) if _loading \
			else UI.empty_state("search", tr("Nothing found"), tr("No picture style matches your search.")) if not _query.is_empty() \
			else UI.empty_state("triangle-alert", tr("The list could not be loaded"), tr("Check the internet connection. Installed styles keep working."), tr("Try again"), reload)
		_empty.add_child(UI.full_rect(es))


static func _name(x: Array) -> String:
	return ArtPacks.offer_text(x[1], "name") if not (x[1] as Dictionary).is_empty() else ArtPacks.title(x[0])


static func _about(x: Array) -> String:
	return ArtPacks.offer_text(x[1], "description") if not (x[1] as Dictionary).is_empty() else ArtPacks.description(x[0])


func _card(x: Array) -> Control:
	var id := str(x[0])
	var offer: Dictionary = x[1]
	var here := ArtPacks.is_installed(id)
	var used := ArtPacks.style_of(ArtPacks.ALL, "-") == id
	var update := here and ArtPacks.has_update(offer)
	var area := Control.new()
	area.custom_minimum_size = UI.sv(CARD_W - 24, 232)
	area.clip_contents = true
	area.add_child(UI.full_rect(UI.icon_rect("image", 48, AppTheme.MUTED)))
	var rect := TextureRect.new()
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	area.add_child(UI.full_rect(rect))
	rect.name = "Picture"
	_show_preview(rect, area.get_child(0), id, offer)
	if here:
		var b := MarketCard.badge(tr("Update available"), AppTheme.WARNING.darkened(0.4), AppTheme.TEXT, "refresh-cw") if update \
			else MarketCard.badge(tr("In use") if used else tr("Installed"), AppTheme.SUCCESS.darkened(0.2), AppTheme.TEXT, "check")
		b.size_flags_vertical = Control.SIZE_SHRINK_END
		area.add_child(UI.full_rect(UI.margin(b, 8)))
	var title := UI.label(_name(x), "H3")
	var about := UI.muted(_about(x), true)
	for l: Label in [title, about]:
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var facts := PackedStringArray([tr("Version %s") % str(offer.get("version", ArtPacks.version(id)))])
	facts.append(tr("%d pictures") % (Store.i(offer.get("pictures", 0)) if not offer.is_empty() else ArtPacks.count(id)))
	if Store.i(offer.get("size", 0)) > 0 and (not here or update):
		facts.append(Store.human_size(float(offer["size"])))
	var gap := UI.spacer()
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var rows := UI.vbox([area, _references(id, offer), title, UI.label(" · ".join(facts), "Small"), about, gap, _buttons(id, offer, here, used, update)], 8)
	rows.custom_minimum_size.x = UI.s(CARD_W - 24)
	var c := UI.panel(rows, "Card")
	c.name = "Style_" + id
	return c


## The pictures that show the style, small and in a row; a click shows one large.
func _references(id: String, offer: Dictionary) -> Control:
	var refs := ArtPacks.references(id, offer)
	var row := GridContainer.new()
	row.columns = maxi(1, refs.size() if refs.size() <= 8 else 6)
	for side: String in ["h_separation", "v_separation"]:
		row.add_theme_constant_override(side, UI.s(6))
	row.name = "References"
	row.visible = not refs.is_empty()
	for i in refs.size():
		var b := Button.new()
		b.name = "Ref%d" % i
		b.theme_type_variation = "Flat"
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = UI.sv(30, THUMB_H)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.clip_contents = true
		b.tooltip_text = str(refs[i]["title"])
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.pressed.connect(func() -> void: ArtLook.show_references(self, id, offer, i))
		var pic := TextureRect.new()
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(UI.full_rect(pic))
		ArtLook.load_reference(refs[i], pic)
		row.add_child(b)
	return row


func _buttons(id: String, offer: Dictionary, here: bool, used: bool, update: bool) -> Control:
	var row := UI.hbox([], 8)
	if not here or update:
		var go := UI.primary(tr("Loading …") if _busy.has(id) else I18n.t("Update##art") if update else I18n.t("Install##art"), "download", _get_style.bind(id, offer))
		go.name = "Go"
		go.disabled = _busy.has(id)
		row.add_child(go)
	if here and not used:
		var use := UI.button(tr("Use it"), "check", func() -> void: ArtPacks.choose(ArtPacks.ALL, id))
		use.name = "Use"
		row.add_child(use)
	if here:
		var set_up := UI.button(tr("Settings"), "settings", func() -> void: App.navigate("settings", {"tab": "art"}))
		set_up.name = "SetUp"
		row.add_child(set_up)
		if not ArtPacks.guide(id).is_empty():
			row.add_child(UI.icon_button("sparkles", tr("Description for picture AIs …"), func() -> void: ArtLook.show_guide(self, id)))
		var bin := UI.icon_button("trash-2", tr("Remove style"), func() -> void:
			UI.confirm(self, tr("Remove style"), tr("Remove “%s” from this computer? Your own pictures stay.") % ArtPacks.title(id), ArtPacks.remove.bind(id), tr("Remove")))
		bin.name = "Remove"
		row.add_child(bin)
	return row


func _get_style(id: String, offer: Dictionary) -> void:
	_busy[id] = true
	_fill()
	await ArtLook.get_style(self, offer)
	_busy.erase(id)
	_fill()


func _show_preview(rect: TextureRect, empty: Control, id: String, offer: Dictionary) -> void:
	var tex := await ArtPacks.preview(id, offer)
	if tex != null and is_instance_valid(rect):
		rect.texture = tex
		empty.visible = false
