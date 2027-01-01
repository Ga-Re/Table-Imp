class_name ListMarket
extends VBoxContainer
## Marketplace → Generator lists: the list packages on offer and the installed ones as cards (GenPacks).

signal status_changed(text: String)

const CARD_W := 400.0

var _query := ""
var _flow: HFlowContainer
var _scroll: ScrollContainer
var _empty: Control
var _offers: Array = []
var _loading := true
var _busy := {}                          # package id -> true while it is downloaded


func _ready() -> void:
	add_theme_constant_override("separation", UI.s(12))
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(UI.muted(tr("Lists and whole generators for certain surroundings, in English and German. They work beside the lists of the app and your own; switch them on or off for each selection under Generators → Lists."), true))
	_flow = UI.flow([], 14)
	_flow.name = "Packages"
	_scroll = UI.scroll(UI.margin(_flow, 2, 2, 4))
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_scroll)
	_empty = Control.new()
	_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_empty)
	GenPacks.hub().changed.connect(_fill)
	GenLists.hub().changed.connect(_fill)
	_fill()
	reload(false)


func set_query(q: String) -> void:
	_query = q.strip_edges().to_lower()
	_fill()


func reload(fresh := true) -> void:
	_loading = true
	_offers = await GenPacks.available(fresh)
	_loading = false
	_fill()


## [[id, offer ({} = only installed)]]
func _list() -> Array:
	var out: Array = []
	var seen := {}
	for e: Dictionary in _offers:
		out.append([str(e["id"]), e])
		seen[str(e["id"])] = true
	for id: String in GenPacks.installed():
		if not seen.has(id):
			out.append([id, {}])
	return out


func _fill() -> void:
	if not is_inside_tree():
		return
	UI.clear(_flow)
	UI.clear(_empty)
	var shown := _list().filter(func(x: Array) -> bool:
		return _query.is_empty() or " ".join(PackedStringArray([_text(x, "name"), _text(x, "description")] + _names(x, "lists") + _names(x, "generators"))).to_lower().contains(_query))
	for x: Array in shown:
		_flow.add_child(_card(x))
	_scroll.visible = not shown.is_empty()
	_empty.visible = shown.is_empty()
	status_changed.emit("" if shown.is_empty() else tr("1 package") if shown.size() == 1 else tr("%d packages") % shown.size())
	if shown.is_empty():
		var es := UI.empty_state("loader", tr("Loading …"), tr("Fetching the list packages.")) if _loading \
			else UI.empty_state("search", tr("Nothing found"), tr("No list package matches your search.")) if not _query.is_empty() \
			else UI.empty_state("triangle-alert", tr("The list could not be loaded"), tr("Check the internet connection. Installed packages keep working."), tr("Try again"), reload)
		_empty.add_child(UI.full_rect(es))


## Name and description: of the installed package, else of the offer.
static func _text(x: Array, key: String) -> String:
	var from: Dictionary = x[1] if not (x[1] as Dictionary).is_empty() else GenPacks.pack(x[0])
	return GenEngine.loc(from.get(key, ""))


## Names of the lists or generators.
static func _names(x: Array, key: String) -> Array:
	var offer: Dictionary = x[1]
	if offer.get(key) is Array:
		return (offer[key] as Array).map(func(n: Variant) -> String: return GenEngine.loc(n))
	return (GenPacks.pack(x[0]).get(key, []) as Array).map(func(l: Dictionary) -> String: return GenEngine.loc(l["name"]))


func _card(x: Array) -> Control:
	var id := str(x[0])
	var offer: Dictionary = x[1]
	var here := GenPacks.is_installed(id)
	var update := here and GenPacks.has_update(offer)
	var icon := str(offer.get("icon", GenPacks.pack(id).get("icon", "list")))
	var title := UI.label(_text(x, "name"), "H3")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var head := UI.hbox([UI.icon_rect(icon if UI.has_icon(icon) else "list", 26, AppTheme.ACCENT), title], 10)
	if here:
		head.add_child(MarketCard.badge(tr("Update available"), AppTheme.WARNING.darkened(0.4), AppTheme.TEXT, "refresh-cw") if update \
			else MarketCard.badge(tr("Installed"), AppTheme.SUCCESS.darkened(0.2), AppTheme.TEXT, "check"))
	var about := UI.muted(_text(x, "description"), true)
	var facts := PackedStringArray([tr("Version %s") % str(offer.get("version", GenPacks.version(id)))])
	facts.append(tr("%d entries") % (Store.i(offer.get("entries", 0)) if not offer.is_empty() else int(GenPacks.facts(id).get("entries", 0))))
	var rows := UI.vbox([head, UI.label(" · ".join(facts), "Small"), about], 8)
	for part: Array in [["lists", tr("Lists: %s"), "list"], ["generators", tr("Generators: %s"), "wand-sparkles"]]:
		var names := _names(x, str(part[0]))
		if not names.is_empty():
			var l := UI.label(str(part[1]) % ", ".join(PackedStringArray(names)))
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var ic := UI.icon_rect(str(part[2]), 15, AppTheme.MUTED)
			ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			rows.add_child(UI.hbox([ic, l], 8))
	var some := (offer.get("examples", []) as Array).map(func(e: Variant) -> String: return "– " + GenEngine.loc(e)) if offer.get("examples") is Array else []
	if not some.is_empty():
		var ex := UI.muted("\n".join(PackedStringArray(some)), true)
		ex.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		rows.add_child(UI.panel(ex, "Inset"))
	for l: Label in [title, about]:
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var gap := UI.spacer()
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rows.add_child(gap)
	if here:
		var on := UI.toggle(tr("Used in the selection “%s”") % GenLists.set_name_of(GenLists.active()), GenPacks.used(id), func(v: bool) -> void: GenPacks.use(id, v))
		on.name = "Used"
		on.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		on.tooltip_text = tr("Switches all lists of the package on or off. Its generators are always there.")
		on.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		rows.add_child(on)
	rows.add_child(_buttons(id, offer, here, update))
	rows.custom_minimum_size.x = UI.s(CARD_W - 24)
	var c := UI.panel(rows, "Card")
	c.name = "Pack_" + id
	return c


func _buttons(id: String, offer: Dictionary, here: bool, update: bool) -> Control:
	var row := UI.hbox([], 8)
	if not here or update:
		var go := UI.primary(tr("Loading …") if _busy.has(id) else I18n.t("Update##art") if update else I18n.t("Install##art"), "download", _get_pack.bind(id, offer))
		go.name = "Go"
		go.disabled = _busy.has(id)
		row.add_child(go)
	if here:
		var lists: Array = GenPacks.pack(id).get("lists", [])
		if not lists.is_empty():
			row.add_child(UI.button(tr("Look at the lists"), "list", func() -> void: App.navigate("generators", {"tab": "lists", "list": lists[0]["id"]})))
		for g: Dictionary in GenPacks.pack(id).get("generators", []):
			var b := UI.button(GenEngine.loc(g["name"]), str(g["icon"]), func() -> void: App.navigate("generators", {"tab": "own:" + str(g["id"])}), "Flat", tr("Open this generator"))
			b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			row.add_child(b)
		var gap := UI.spacer()
		row.add_child(gap)
		var bin := UI.icon_button("trash-2", tr("Remove package"), func() -> void:
			UI.confirm(self, tr("Remove package"), tr("Remove “%s”? What you rolled with it stays in the history.") % GenPacks.title(id), GenPacks.remove.bind(id), tr("Remove")))
		bin.name = "Remove"
		row.add_child(bin)
	return row


func _get_pack(id: String, offer: Dictionary) -> void:
	_busy[id] = true
	_fill()
	var first := not GenPacks.is_installed(id)
	var r := await GenPacks.download(offer)
	_busy.erase(id)
	if not bool(r["ok"]):
		if is_inside_tree():
			UI.alert(self, tr("Generator lists"), I18n.t(str(r["error"])))
	elif first:
		welcome(str(r["id"]))
	_fill()


## A package that was not there before is used at once, in the selection that is chosen.
static func welcome(id: String) -> void:
	GenPacks.use(id, true)
	App.offer(I18n.t("“%s” is installed and used in the selection “%s”.") % [GenPacks.title(id), GenLists.set_name_of(GenLists.active())], I18n.t("Generators"),
		func() -> void: App.navigate("generators", {}), "success")


## A package file: asked first, then installed.
static func install_path(owner: Node, path: String) -> void:
	var before := GenPacks.installed()
	var r := GenPacks.install_file(path)
	if not bool(r["ok"]):
		UI.alert(owner, I18n.t("Install package"), I18n.t(str(r["error"])))
	elif before.has(r["id"]):
		App.toast(I18n.t("“%s” is installed.") % r["name"], "success")
	else:
		welcome(str(r["id"]))
