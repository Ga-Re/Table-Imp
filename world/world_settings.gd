class_name WorldSettings
extends HBoxContainer
## Settings tab of the world view: a sub-navigation on the left (General, Time & measures, Content, Sharing & sync)
## and the rows of the chosen group on the right. Every change is saved at once; everything here applies to all
## campaigns of the world (rule system and house rules stay with each campaign).

const GROUPS := [
	["general", "General##world settings", "globe"],
	["time", "Time & measures", "calendar"],
	["content", "Content", "book-open"],
	["share", "Sharing & sync", "refresh-cw"],
]

var view: WorldView
var _wid := ""
var _group := "general"
var _nav: VBoxContainer
var _body: VBoxContainer
var _name_edit: LineEdit
var _desc: MarkdownEditor
var _desc_timer: Timer


func _init() -> void:
	add_theme_constant_override("separation", UI.s(22))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	_desc_timer = Timer.new()
	_desc_timer.one_shot = true
	_desc_timer.wait_time = 0.6
	_desc_timer.timeout.connect(_save_description)
	add_child(_desc_timer)
	_nav = UI.vbox([], 2)
	_nav.name = "Groups"
	_nav.custom_minimum_size.x = UI.s(200)
	for g: Array in GROUPS:
		var key := str(g[0])
		var b := UI.button(tr(str(g[1])), str(g[2]), show_group.bind(key), "Flat")
		b.name = "Group_" + key
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.toggle_mode = true
		_nav.add_child(b)
	var note := UI.muted(tr("Changes are saved right away and apply to every campaign of this world."), true)
	note.custom_minimum_size.x = UI.s(190)
	var gap := Control.new()
	gap.custom_minimum_size.y = UI.s(10)
	_nav.add_child(gap)
	_nav.add_child(note)
	add_child(_nav)
	_body = UI.vbox([], 12)
	_body.name = "GroupBody"
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sc := UI.scroll(UI.margin(_body, 0, 2, 4))
	sc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(sc)
	_rebuild()


func set_world(wid: String) -> void:
	_save_description()
	_wid = wid
	_rebuild()


func show_group(key: String) -> void:
	if not GROUPS.any(func(g: Array) -> bool: return g[0] == key):
		return
	_save_description()
	_group = key
	_rebuild()


func current_group() -> String:
	return _group


## Rebuild from the stored world unless the user is typing here.
func sync() -> void:
	if not CampaignUi.text_focus_inside(self):
		_rebuild()


func focus_name() -> void:
	show_group("general")
	if is_instance_valid(_name_edit):
		_name_edit.grab_focus.call_deferred()
		_name_edit.select_all.call_deferred()


func _rebuild() -> void:
	if _body == null:
		return
	for b: Node in _nav.get_children():
		if b is Button:
			(b as Button).set_pressed_no_signal(b.name == "Group_" + _group)
	UI.clear(_body)
	_desc = null
	_name_edit = null
	if Wiki.get_world(_wid).is_empty():
		return
	match _group:
		"general":
			_build_general()
		"time":
			_build_time()
		"content":
			_build_content()
		"share":
			_build_share()


## A setting: title and hint on the left, the control on the right.
func _row(title: String, hint: String, control: Control, name_: String = "") -> Control:
	var t := UI.vbox([UI.label(title, "Bold")], 2)
	if not hint.is_empty():
		t.add_child(UI.muted(hint, true))
	t.custom_minimum_size.x = UI.s(220)
	t.size_flags_horizontal = Control.SIZE_FILL
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := UI.hbox([t, control], 18)
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE, 8.0, AppTheme.BORDER, 1.0, 14.0, 12.0))
	p.add_child(row)
	if not name_.is_empty():
		p.name = name_
	return p


func _value(text: String) -> Label:
	var l := UI.label(text)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	CampaignUi.ellipsis(l)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.tooltip_text = text
	return l

# ================================================================ general

func _build_general() -> void:
	var w := Wiki.get_world(_wid)
	_name_edit = UI.line_edit(tr("Name of the world"), str(w["name"]))
	_name_edit.name = "NameEdit"
	_name_edit.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var apply := func() -> void:
		var n := _name_edit.text.strip_edges()
		if not n.is_empty() and n != str(Wiki.get_world(_wid).get("name", "")):
			Wiki.rename_world(_wid, n)
	_name_edit.text_submitted.connect(func(_t: String) -> void: apply.call())
	_name_edit.focus_exited.connect(apply)
	_body.add_child(_row(tr("Name"), tr("Also the name of its folder in the notes."), _name_edit, "NameRow"))
	_body.add_child(_row(tr("Title picture"), tr("Shown at the top of the world page."), _cover_control(w), "CoverRow"))
	_body.add_child(_row(tr("Colour on the start screen"), tr("The colour of this world's tile: its frame and glow under the pointer, its chips and its button."),
		StartLook.color_row(_wid, str(w.get("accent", "")), func(hex: String) -> void:
			var doc := Wiki.get_world(_wid)
			if doc.is_empty():
				return
			doc["accent"] = hex
			Wiki.save_world(doc)), "ColourRow"))
	_desc = MarkdownEditor.new()
	_desc.custom_minimum_size.y = UI.s(220)
	_desc.text = str(w.get("description", ""))
	_desc.text_changed.connect(func(_t: String) -> void: _desc_timer.start())
	_body.add_child(_row(tr("Description"), tr("What the world is about – for you, not for the players."), _desc, "DescriptionRow"))


func _cover_control(w: Dictionary) -> Control:
	var c := WorldOps.cover(w)
	var maps := Atlas.world_maps(_wid)
	var box := UI.vbox([], 8)
	var kind := UI.option([[tr("A world map"), "map"], [tr("An own picture"), "own"]], c["kind"], func(v: Variant) -> void:
		WorldOps.set_cover(Wiki.get_world(_wid), {"kind": str(v)})
		_rebuild.call_deferred())
	kind.name = "CoverKind"
	box.add_child(kind)
	if c["kind"] == "map":
		if maps.is_empty():
			box.add_child(UI.muted(tr("This world has no map yet: add one under World maps."), true))
		else:
			var items: Array = []
			for m: Dictionary in maps:
				items.append([str(m.get("name", "")), str(m["id"])])
			var sel := str(c["map_id"]) if maps.any(func(m: Dictionary) -> bool: return str(m["id"]) == str(c["map_id"])) else str(maps[0]["id"])
			var pick := UI.option(items, sel, func(v: Variant) -> void: WorldOps.set_cover(Wiki.get_world(_wid), {"map_id": str(v)}))
			pick.name = "CoverMap"
			pick.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			box.add_child(pick)
	else:
		var wid := _wid
		var chosen := func(item: Dictionary) -> void:
			WorldOps.set_cover(Wiki.get_world(wid), {"asset_id": str(item.get("id", ""))})
			if is_instance_valid(self):
				_rebuild.call_deferred()
		var choose := func() -> void: AssetPicker.pick(self, {"kind": "image"}, chosen, tr("Choose title picture"))
		var well := AnimThumb.well_button(120, tr("Click to choose the picture"), choose)
		well.name = "CoverWell"
		AssetPicker.drop_on(well, {"kind": "image"}, chosen)
		var thumb: AnimThumb = well.get_meta("thumb")
		thumb.cover = true
		thumb.asset = str(c["asset_id"])
		var row := UI.hbox([well], 10)
		if not str(c["asset_id"]).is_empty():
			var rm := UI.icon_button("x", tr("Remove picture"), func() -> void:
				WorldOps.set_cover(Wiki.get_world(_wid), {"asset_id": ""})
				_rebuild.call_deferred())
			rm.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			row.add_child(rm)
		box.add_child(row)
	return box


func _save_description() -> void:
	if _desc == null or not is_instance_valid(_desc):
		return
	if _desc_timer != null:
		_desc_timer.stop()
	var w := Wiki.get_world(_wid)
	if w.is_empty() or str(w.get("description", "")) == _desc.text:
		return
	w["description"] = _desc.text
	Wiki.save_world(w)

# ================================================================ time & measures

func _build_time() -> void:
	var cal := UI.hbox([_value(calendar_text()), UI.button(tr("Change calendar …"), "calendar", _change_calendar)], 10)
	_body.add_child(_row(tr("Calendar"), tr("Months, weekdays and holidays; each campaign keeps its own date."), cal, "CalendarRow"))
	var names := PackedStringArray()
	for coin: Dictionary in CampaignMoney.coins_of(Wiki.section(_wid, "currency", CampaignMoney.defaults())):
		names.append("%s (%s)" % [coin["name"], CampaignMoney.short_of(coin)])
	var cur := UI.hbox([_value(", ".join(names)), UI.button(tr("Change currency …"), "pencil", _edit_currency)], 10)
	_body.add_child(_row(tr("Currency"), tr("Purses of all campaigns of this world are exchanged automatically."), cur, "CurrencyRow"))
	var wid := _wid
	var units := CampaignUnits.form(Wiki.section(wid, "units", CampaignUnits.defaults()), func() -> void: Wiki.save_world(Wiki.get_world(wid)))
	_body.add_child(_row(tr("Units of length"), tr("Used for distances on maps and in travel."), units, "UnitsRow"))


func calendar_text() -> String:
	var wc: Variant = Wiki.get_world(_wid).get("calendar", {})
	var def: Dictionary = (wc as Dictionary).get("def", {}) if wc is Dictionary and (wc as Dictionary).get("def") is Dictionary else {}
	if def.is_empty():
		def = CalendarDef.template("gregorian")
	var key := str(def.get("template", ""))
	var label := I18n.t(CalendarDef.TEMPLATE_LABELS["custom"])
	for c: Array in CalendarFiles.choices():
		if c[1] == key:
			label = str(c[0])
	return label


## The calendar setup lives on the calendar tab of a campaign; what it changes there applies to the whole world.
func _change_calendar() -> void:
	var cid := WorldContext.campaign_id(_wid)
	if cid.is_empty():
		UI.alert(self, tr("Calendar"), tr("Create a campaign in this world first: the calendar is set up on its calendar tab and then applies to the whole world."))
		return
	App.navigate("campaigns", {"campaign_id": cid, "tab": "calendar", "setup": true})


func _edit_currency() -> void:
	var wid := _wid
	var cur := Wiki.section(wid, "currency", CampaignMoney.defaults()).duplicate(true)
	var content := UI.vbox([CampaignMoney.form(cur, func() -> void: pass),
		UI.muted(tr("Purses of all campaigns of this world are exchanged automatically."), true)], 12)
	UI.dialog(self, tr("Currency"), UI.margin(content, 4), func() -> void:
		var camps := Wiki.campaigns_of(wid)
		if camps.is_empty():
			var w := Wiki.get_world(wid)
			Wiki.section(wid, "currency", CampaignMoney.defaults()).merge(cur, true)
			Wiki.save_world(w)
		else:
			CampaignMoney.set_currency(camps[0], cur)
		_rebuild(), tr("Apply"), 560, 300)

# ================================================================ content

func _build_content() -> void:
	var comp := UI.hbox([_value(conditions_text()), UI.button(tr("Open compendium"), "book", func() -> void:
		App.navigate("compendium", {"world": _wid, "type": "condition"}))], 10)
	_body.add_child(_row(tr("Compendium of this world"), tr("Own entries and changed conditions apply only in this world."), comp, "CompendiumRow"))

	var chips: Array = []
	for k: Array in Wiki.kinds(_wid):
		var c := UI.chip(Wiki.kind_label(_wid, str(k[0])))
		c.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		chips.append(c)
	var kinds := UI.vbox([UI.flow(chips, 5), UI.button(tr("Own page kind …"), "plus", _add_kind, "Flat")], 8)
	(kinds.get_child(1) as Button).size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_body.add_child(_row(tr("Wiki page kinds"), tr("Places, factions, gods … and kinds of your own."), kinds, "KindsRow"))

	var own := (Wiki.get_world(_wid).get("templates", {}) as Dictionary).size() if Wiki.get_world(_wid).get("templates") is Dictionary else 0
	var tpl := UI.hbox([_value(tr("Built-in templates") if own == 0 else (tr("1 own template") if own == 1 else tr("%d own templates") % own)),
		UI.button(tr("Edit templates …"), "pencil", edit_templates)], 10)
	_body.add_child(_row(tr("Templates"), tr("The headings a new wiki page of a kind starts with."), tpl, "TemplatesRow"))


func conditions_text() -> String:
	var data := ConditionStore.world_data(_wid)
	var own := 0
	for e: Variant in data.get("custom", []):
		if e is Dictionary and not bool((e as Dictionary).get("removed", false)):
			own += 1
	var n_changed := (data.get("defs", {}) as Dictionary).size() if data.get("defs") is Dictionary else 0
	if own == 0 and n_changed == 0:
		return tr("Uses the global compendium")
	var parts := PackedStringArray()
	parts.append(tr("1 own condition") if own == 1 else tr("%d own conditions") % own)
	parts.append(tr("1 change of the global ones") if n_changed == 1 else tr("%d changes of the global ones") % n_changed)
	return " · ".join(parts)


func _add_kind() -> void:
	var wid := _wid
	UI.prompt(self, tr("Own page kind"), tr("Name"), "", func(label: String) -> void:
		if label.strip_edges().is_empty():
			return
		Wiki.add_kind(wid, label)
		_rebuild())


## One template per kind: pick the kind, edit its text, save or go back to the built-in headings.
func edit_templates() -> void:
	var wid := _wid
	var items: Array = []
	for k: Array in Wiki.kinds(wid):
		if str(k[0]) != "npc":
			items.append([Wiki.kind_label(wid, str(k[0])), str(k[0])])
	var edits := {}
	var text := UI.text_edit("")
	text.custom_minimum_size = UI.sv(520, 260)
	text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var state := {"key": str(items[0][1])}
	text.text = Wiki.template(wid, state["key"])
	var pick := UI.option(items, state["key"], func(v: Variant) -> void:
		edits[state["key"]] = text.text
		state["key"] = str(v)
		text.text = str(edits.get(state["key"], Wiki.template(wid, state["key"]))))
	pick.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var reset := UI.button(tr("Built-in headings"), "rotate-ccw", func() -> void:
		text.text = Wiki.default_template(state["key"]), "Flat")
	var content := UI.vbox([UI.hbox([UI.label(tr("Page kind")), pick, UI.spacer(), reset], 10), text], 10)
	UI.dialog(self, tr("Templates"), UI.margin(content, 4), func() -> void:
		edits[state["key"]] = text.text
		for key: String in edits:
			var t := str(edits[key])
			if t == Wiki.template(wid, key):
				continue
			Wiki.set_template(wid, key, null if t == Wiki.default_template(key) else t)
		_rebuild(), tr("Save"), 640, 420)

# ================================================================ sharing & sync

func _build_share() -> void:
	var box := UI.vbox([], 6)
	var targets := WorldOps.sync_targets(_wid)
	if targets.is_empty():
		box.add_child(UI.muted(tr("This world is not synced. Sync targets are set up in the notes."), true))
	for t: Dictionary in targets:
		var last := str(t.get("last_sync", ""))
		var name := UI.label(str(t.get("name", "")), "Bold")
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var line := UI.muted(tr("Last sync: %s") % SyncPanel.fmt_stamp(last) if not last.is_empty() else tr("Not synced yet"))
		box.add_child(UI.hbox([name, line], 10))
	var buttons := UI.hbox([], 8)
	if not targets.is_empty():
		var now := UI.button(tr("Sync now"), "refresh-cw", func() -> void: WorldOps.sync_now(_wid))
		now.disabled = NotesSync.is_syncing()
		buttons.add_child(now)
	buttons.add_child(UI.button(tr("Sync settings"), "settings", func() -> void: App.navigate("notes", {"panel": "sync"}), "Flat"))
	box.add_child(buttons)
	_body.add_child(_row(tr("Sync"), tr("Where the wiki pages of this world are kept in step."), box, "SyncRow"))

	var w := Wiki.get_world(_wid)
	var pk: Dictionary = w.get("package", {}) if w.get("package") is Dictionary else {}
	var pbox := UI.vbox([], 8)
	if pk.is_empty():
		pbox.add_child(UI.muted(tr("Made in this app, not loaded from a package."), true))
	else:
		var v := str(pk.get("version", ""))
		var origin := _value(tr("From the package “%s”") % str(pk.get("title", "")) + (" · " + tr("version %s") % v if not v.is_empty() else ""))
		origin.name = "PackageOrigin"
		pbox.add_child(origin)
	var pbuttons := UI.hbox([], 8)
	if not pk.is_empty():
		pbuttons.add_child(UI.button(tr("Load newer version …"), "download", func() -> void:
			UI.pick_file(self, func(p: String) -> void: PkgImportDialog.open(self, p), "open", ["*.timp;" + tr("Table Imp package")], tr("Import package")), "Flat"))
	pbuttons.add_child(UI.button(tr("Save as package …"), "package", func() -> void: PkgBuildDialog.open(self, [["world", _wid]]), "Flat"))
	pbox.add_child(pbuttons)
	_body.add_child(_row(tr("Package"), tr("Share the world with others or keep it up to date."), pbox, "PackageRow"))
