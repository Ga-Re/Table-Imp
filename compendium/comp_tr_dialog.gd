extends VBoxContainer
## "More translations …" of the compendium's sources tab: the translation packs offered in the app's repository
## (OfficialPacks, index type "compendium_translation") with title, description in the interface language, size,
## contents per type and licence – Install, "Update to <version>" or "Installed" – plus "Choose file …" for an
## own pack file. Built by the compendium view: new(), set on_pick_file, put into UI.dialog, then load_offers().

const Render := preload("res://compendium/compendium_render.gd")

## The repository's offers were read (not emitted when they could not be loaded).
signal offers_loaded(offers: Array[Dictionary])

## Called by "Choose file …" with this box as the owner of its windows (the view's file picker for own pack files).
var on_pick_file: Callable = Callable()
var _list: VBoxContainer
var _status: Label
var _offers: Array[Dictionary] = []
var _loading := true
var _busy := false


func _init() -> void:
	add_theme_constant_override("separation", UI.s(10))
	custom_minimum_size = UI.sv(680, 460)
	add_child(_wrap(tr("Translation packs lay German names and texts over the English entries of your compendium sources; numbers and values stay those of the source. The official packs come from the Table Imp repository; every download is checked before it is installed.")))
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list = UI.vbox([], 8)
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_list)
	add_child(scroll)
	_status = _wrap("")
	add_child(_status)
	add_child(UI.hbox([UI.button(tr("Choose file …"), "file-text", func() -> void:
		if on_pick_file.is_valid():
			on_pick_file.call(self), "", tr("Install your own translation pack (JSON file in the pack format)"))], 8))
	Compendium.changed.connect(_on_changed)
	_rebuild()


## Read the offers of the repository (await). Without a connection the status line says so.
func load_offers() -> void:
	_loading = true
	_rebuild()
	_offers = await Compendium.official_translations()
	_loading = false
	if is_instance_valid(_list):
		_rebuild()
	if not _offers.is_empty():
		offers_loaded.emit(_offers.duplicate(true))


## The offers as last loaded (tests).
func offers() -> Array[Dictionary]:
	return _offers


func _on_changed() -> void:
	if _busy or not is_instance_valid(_list):
		return
	# installed versions may have changed (an install, a removal, a file pack of the same id)
	_refresh_installed()
	_rebuild()


func _refresh_installed() -> void:
	for o in _offers:
		Compendium.mark_offer(o)


func _wrap(text: String) -> Label:
	var l := UI.muted(text, true)
	l.custom_minimum_size.x = UI.s(640)
	return l


func _rebuild() -> void:
	UI.clear(_list)
	for o in _offers:
		_list.add_child(_card(o))
	if _loading:
		_status.text = tr("Looking for translation packs …")
	elif _offers.is_empty() and not OfficialPacks.is_loaded():
		_status.text = tr("The list of translation packs could not be loaded. Check the internet connection; you can still install a pack file.")
	elif _offers.is_empty():
		_status.text = tr("No translation packs are offered at the moment.")
	else:
		_status.text = ""


## Description of an offer in the interface language (descriptions.de / .en), else "description".
static func description_of(o: Dictionary) -> String:
	var ds: Variant = o.get("descriptions")
	if ds is Dictionary:
		var d: Dictionary = ds
		for k: String in [I18n.language, "en"]:
			if not str(d.get(k, "")).is_empty():
				return str(d[k])
		for k: Variant in d:
			if not str(d[k]).is_empty():
				return str(d[k])
	return str(o.get("description", ""))


## "339 Spells · 331 Monsters …" of an offer's counts.
static func counts_text(counts: Variant) -> String:
	if not (counts is Dictionary):
		return ""
	var parts := PackedStringArray()
	var keys: Array = Compendium.TYPES.duplicate()
	for k: Variant in counts:
		if not keys.has(k):
			keys.append(k)
	for k: Variant in keys:
		var n := int((counts as Dictionary).get(k, 0))
		if n > 0:
			parts.append("%d %s" % [n, Compendium.type_label(str(k), n != 1)])
	return " · ".join(parts)


func _card(o: Dictionary) -> Control:
	var title := UI.label(str(o.get("title", o["id"])), "Bold")
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var col := UI.vbox([title], 4)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var desc := description_of(o)
	if not desc.is_empty():
		var d := UI.muted(desc, true)
		d.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		col.add_child(d)
	var facts := PackedStringArray()
	if int(o.get("size", 0)) > 0:
		facts.append(tr("Size: %s") % String.humanize_size(int(o["size"])))
	if not str(o.get("version", "")).is_empty():
		facts.append(tr("Version %s") % str(o["version"]))
	if not str(o.get("license", "")).is_empty():
		facts.append(tr("License: %s") % str(o["license"]))
	var info := UI.label(" · ".join(facts), "Small")
	info.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	col.add_child(info)
	var ct := counts_text(o.get("counts"))
	if not ct.is_empty():
		var c := UI.label(ct, "Small")
		c.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		c.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		col.add_child(c)
	var attribution := str(o.get("attribution", "")).strip_edges()
	if not attribution.is_empty():
		# the pack's whole attribution (licence requirement), selectable, its web addresses clickable
		var at := RichTextLabel.new()
		at.bbcode_enabled = true
		at.fit_content = true
		at.scroll_active = false
		at.selection_enabled = true
		at.context_menu_enabled = true
		at.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		at.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		at.add_theme_font_size_override("normal_font_size", UI.s(12))
		at.text = "[color=#%s]%s[/color]" % [AppTheme.MUTED.to_html(false), Render.linked_bb(attribution)]
		at.meta_clicked.connect(func(meta: Variant) -> void: UI.open_link(str(meta)))
		col.add_child(UI.vbox([UI.label(tr("Attribution"), "Small"), at], 2))
	if bool(o.get("own", false)):
		var mine := UI.label(tr("Your own translation pack with the id “%s” is installed. Installing this pack replaces it.") % str(o["id"]), "Small")
		mine.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		mine.add_theme_color_override("font_color", AppTheme.WARNING)
		col.add_child(mine)
	var systems: Array = o.get("systems", []) if o.get("systems") is Array else []
	if not systems.is_empty() and not Compendium.has_source_for(systems, true):
		var need := PackedStringArray()
		for sys: Variant in systems:
			need.append(system_short(str(sys)))
		var hint := UI.label(tr("For this translation you need a source with %s.") % " / ".join(need), "Small")
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.add_theme_color_override("font_color", AppTheme.WARNING)
		col.add_child(hint)
	var buttons := UI.vbox([], 6)
	buttons.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var installed := str(o.get("installed", ""))
	if bool(o.get("own", false)):
		buttons.add_child(UI.button(tr("Install"), "download", func() -> void: _confirm_replace(o)))
	elif installed.is_empty():
		buttons.add_child(UI.primary(tr("Install"), "download", func() -> void: _install(o)))
	elif bool(o.get("update", false)):
		buttons.add_child(UI.button(tr("Update to %s") % str(o.get("version", "")), "download", func() -> void: _install(o)))
	else:
		buttons.add_child(UI.muted(tr("Installed")))
	if _busy:
		for b in buttons.get_children():
			if b is Button:
				(b as Button).disabled = true
	return UI.panel(UI.margin(UI.hbox([col, buttons], 12), 10), "Card")


## "SRD 5.2 (2024)" style short label of a rules system.
static func system_short(system: String) -> String:
	match system:
		"dnd5e-2014":
			return I18n.t("SRD 5.1 (2014)")
		"dnd5e-2024":
			return I18n.t("SRD 5.2 (2024)")
	return Compendium.system_label(system)


## An own pack uses the offer's id: installing the offer replaces it, so ask first.
func _confirm_replace(o: Dictionary) -> void:
	UI.confirm(self, tr("Replace translation?"),
		tr("Your own translation pack “%s” uses the same id. Replace it with the official pack?") % str(o["id"]),
		func() -> void: _install(o), tr("Replace"))


func _install(o: Dictionary) -> void:
	if _busy:
		return
	_busy = true
	_rebuild()
	_status.text = tr("Downloading “%s” …") % str(o.get("title", o["id"]))
	var r: Dictionary = await Compendium.install_official_translation(o)
	_busy = false
	if not is_instance_valid(_list):
		return
	_refresh_installed()
	_rebuild()
	if bool(r["ok"]):
		var name := str(CompTranslations.get_pack(str(r["id"])).get("name", o.get("title", r["id"])))
		_status.text = tr("Translation “%s” installed.") % name
		App.toast(tr("Translation “%s” installed.") % name, "success")
	else:
		_status.text = str(r["error"])
