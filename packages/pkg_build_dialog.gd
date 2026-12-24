class_name PkgBuildDialog
extends VBoxContainer
## "Build a package" (wiki stage 6): title, author, version, licence, credits, description, cover picture, and the
## entries of all areas to tick. Things the ticked entries need (an NPC's own stat block, the monsters of an encounter
## table) come along by themselves. Saved as <title>.timp where the GM chooses.

const SETTING := "package_author"

var _title: LineEdit
var _author: LineEdit
var _version: LineEdit
var _license: OptionButton
var _attrib: LineEdit
var _desc: TextEdit
var _cover := ""
var _cover_label: Label
var _search: LineEdit
var _wait: Timer                         # typing: the list is filtered after a short pause
var _folders: CheckBox                   # the library folders of the pictures and maps go along
var _tree: Tree
var _count: Label
var _picked: Dictionary = {}             # "area|id" -> true
var _id := ""                            # wiki stage 8: a new version of a built package keeps its id
var _changes: TextEdit                   # "What's new" (a new version)
var _connected: Button                   # wiki stage 7: "+ n connected pages"


## Open the dialog; preselect: [[area, id]] ticked from the start (export from a context menu). prev: a built package
## (Packages.built()) – its new version: same id, contents and details, the next version suggested, "What's new".
static func open(owner: Node, preselect: Array = [], prev: Dictionary = {}) -> void:
	var box := PkgBuildDialog.new()
	if not prev.is_empty():
		box.use_previous(prev)
	for p: Array in preselect:
		box._picked["%s|%s" % [p[0], p[1]]] = true
	if preselect.size() == 1:
		for it: Dictionary in PkgAreas.items(str(preselect[0][0])):
			if str(it["id"]) == str(preselect[0][1]):
				box._title.text = str(it["title"])
	box._fill()
	UI.dialog(owner, I18n.t("Build a package"), box, func() -> void: box._save(owner), I18n.t("Save package …"), 640, 620)


func _init() -> void:
	add_theme_constant_override("separation", UI.s(8))
	_title = UI.line_edit(tr("Title of the package"))
	_author = UI.line_edit(tr("Your name or group"), str(App.get_setting(SETTING, "")))
	_version = UI.line_edit("1.0", "1.0")
	_version.custom_minimum_size.x = UI.s(80)
	_license = UI.option(Packages.LICENSES.map(func(l: Array) -> Array: return [tr(str(l[1])), str(l[0])]), "CC-BY-4.0")
	_attrib = UI.line_edit(tr("Credits, e.g. “Map art by …” (optional)"))
	_desc = UI.text_edit("", tr("What is in it? (optional)"), 60)
	_cover_label = UI.muted(tr("No cover picture"))
	var cover := UI.button(tr("Cover picture …"), "image", func() -> void:
		UI.pick_file(self, func(p: String) -> void:
			_cover = p
			_cover_label.text = p.get_file(), "open", ["*.png,*.jpg,*.jpeg,*.webp;" + tr("Pictures")], tr("Cover picture")), "Flat")
	for c: Control in [_title, _author, _attrib]:
		c.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(UI.form_row(tr("Title"), _title))
	add_child(UI.form_row(tr("Author"), UI.hbox([_author, UI.label(tr("Version")), _version], 8)))
	add_child(UI.form_row(tr("Licence"), _license))
	add_child(UI.form_row(tr("Credits"), _attrib))
	add_child(UI.form_row(tr("Description"), _desc))
	_changes = UI.text_edit("", tr("What changed since the last version?"), 50)
	var ch_row := UI.form_row(tr("What's new"), _changes)
	ch_row.name = "ChangesRow"
	ch_row.visible = false
	add_child(ch_row)
	add_child(UI.form_row("", UI.hbox([cover, _cover_label], 8)))
	_folders = UI.check(tr("Include folder names"), true)
	_folders.tooltip_text = tr("The names of your library folders go into the package, so that its pictures and maps are sorted the same way elsewhere. Switch it off to keep the names to yourself.")
	add_child(UI.form_row("", _folders))
	add_child(UI.sep())
	_search = UI.search_box(tr("Search …"), func(_t: String) -> void: _wait.start())
	_wait = Timer.new()
	_wait.one_shot = true
	_wait.wait_time = 0.15
	_wait.timeout.connect(_filter)
	add_child(_wait)
	_count = UI.muted("")
	add_child(UI.hbox([_search, _count], 8))
	_tree = Tree.new()
	_tree.hide_root = true
	_tree.custom_minimum_size = UI.sv(600, 260)
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_tree.item_edited.connect(_on_edited)
	add_child(_tree)
	_connected = UI.button("", "waypoints", _take_connected, "Flat", tr("Pages connected with the ticked pages (lives in, member of …)"))
	_connected.visible = false
	_connected.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_connected.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_child(_connected)
	add_child(UI.muted(tr("What the ticked entries need comes along: an NPC's own stat block, the own monsters of an encounter table, pictures and tokens. A world brings its pages, NPCs, world maps and calendar; an adventure its world, maps, notes and travel encounters."), true))


## The entries of all areas (read once, when the dialog opens); the search only hides rows: _filter().
func _fill() -> void:
	_tree.clear()
	var root := _tree.create_item()
	for a: Array in PkgAreas.AREAS:
		var area := str(a[0])
		var list := PkgAreas.items(area)
		if list.is_empty():
			continue
		var g := _tree.create_item(root)
		g.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
		g.set_editable(0, true)
		g.set_icon(0, UI.icon(PkgAreas.icon(area), 15, AppTheme.ACCENT))
		g.set_metadata(0, "area:" + area)
		for it: Dictionary in list:
			var row := _tree.create_item(g)
			row.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
			row.set_editable(0, true)
			row.set_text(0, str(it["title"]) + ("   ·  " + str(it["sub"]) if not str(it["sub"]).is_empty() else ""))
			row.set_metadata(0, "%s|%s" % [area, it["id"]])
			row.set_meta("find", str(it["title"]).to_lower())
	_filter()


## Show the rows the search finds, with their ticks; the area row counts and ticks only these.
func _filter() -> void:
	var q := _search.text.strip_edges().to_lower()
	var g := _tree.get_root().get_first_child() if _tree.get_root() != null else null
	while g != null:
		var n := 0
		var ticked := 0
		var row := g.get_first_child()
		while row != null:
			row.visible = q.is_empty() or str(row.get_meta("find")).contains(q)
			row.set_checked(0, _picked.has(str(row.get_metadata(0))))
			if row.visible:
				n += 1
				ticked += int(row.is_checked(0))
			row = row.get_next()
		g.visible = n > 0
		g.set_text(0, "%s (%d)" % [PkgAreas.label(str(g.get_metadata(0)).trim_prefix("area:")), n])
		g.set_checked(0, ticked == n)
		g.collapsed = ticked == 0 and q.is_empty()
		g = g.get_next()
	_count.text = tr("%d chosen") % _picked.size()
	_update_connected()


## Pages connected with the ticked pages that are not ticked yet.
func connected_pages() -> Array:
	var out: Array = []
	var seen := {}
	for k: String in _picked:
		if not k.begins_with("pages|"):
			continue
		var n := Notes.get_note(k.trim_prefix("pages|"))
		if n.is_empty():
			continue
		for l: Dictionary in Wiki.links(n) + Wiki.reverse(n):
			var id := str(l.get("id", ""))
			if not id.is_empty() and not _picked.has("pages|" + id) and not seen.has(id):
				seen[id] = true
				out.append(id)
	return out


func _update_connected() -> void:
	var n := connected_pages().size()
	_connected.visible = n > 0
	_connected.text = tr("+ %d connected pages") % n if n != 1 else tr("+ 1 connected page")


func _take_connected() -> void:
	for id: String in connected_pages():
		_picked["pages|" + id] = true
	_filter()


func _on_edited() -> void:
	var it := _tree.get_edited()
	if it != null:
		_tick(it)


func _tick(it: TreeItem) -> void:
	var meta := str(it.get_metadata(0))
	var on := it.is_checked(0)
	if meta.begins_with("area:"):
		var c := it.get_first_child()
		while c != null:
			if c.visible:                     # not the ones the search hides
				c.set_checked(0, on)
				_pick(str(c.get_metadata(0)), on)
			c = c.get_next()
		it.collapsed = false
	else:
		_pick(meta, on)
	_count.text = tr("%d chosen") % _picked.size()
	_update_connected()


func _pick(key: String, on: bool) -> void:
	if on:
		_picked[key] = true
	else:
		_picked.erase(key)


## Fill in a built package for its next version.
func use_previous(prev: Dictionary) -> void:
	_id = str(prev.get("id", ""))
	_title.text = str(prev.get("title", ""))
	_author.text = str(prev.get("author", _author.text))
	_version.text = Packages.next_version(str(prev.get("version", "1.0")))
	var lic: Dictionary = prev.get("license", {}) if prev.get("license") is Dictionary else {}
	UI.option_select(_license, str(lic.get("spdx", "CC-BY-4.0")))
	_attrib.text = str(prev.get("attribution", ""))
	_desc.text = str(prev.get("description", ""))
	_cover = str(prev.get("cover", ""))
	if not _cover.is_empty():
		_cover_label.text = _cover.get_file()
	_folders.button_pressed = bool(prev.get("folders", true))
	for p: Variant in prev.get("picks", []):
		if p is Array and (p as Array).size() == 2:
			_picked["%s|%s" % [p[0], p[1]]] = true
	(find_child("ChangesRow", true, false) as Control).visible = true


func picks() -> Array:
	return _picked.keys().map(func(k: String) -> Array: return [k.get_slice("|", 0), k.substr(k.find("|") + 1)])


func info() -> Dictionary:
	var spdx := str(UI.option_value(_license))
	var lic := {"spdx": spdx, "name": "", "url": ""}
	for l: Array in Packages.LICENSES:
		if str(l[0]) == spdx:
			lic["name"] = I18n.t(str(l[1])) if spdx.is_empty() else spdx
			lic["url"] = str(l[2])
	return {"title": _title.text.strip_edges() if not _title.text.strip_edges().is_empty() else tr("My package"), "author": _author.text,
		"version": _version.text if not _version.text.strip_edges().is_empty() else "1.0", "license": lic, "attribution": _attrib.text,
		"description": _desc.text, "cover": _cover, "id": _id, "changes": _changes.text.strip_edges(), "folders": _folders.button_pressed}


func _save(owner: Node) -> void:
	if _picked.is_empty():
		UI.alert(owner, tr("Build a package"), tr("Choose at least one entry."))
		return
	App.set_setting(SETTING, _author.text.strip_edges())
	var inf := info()
	var picks_now := picks()
	var scan := Packages.scan(picks_now)
	if (scan["foreign"] as Dictionary).is_empty():
		_ask_path(owner, inf, picks_now)
		return
	# wiki stage 7: foreign pictures and sounds – the GM may let single ones go along
	var box := UI.vbox([], 8)
	var maps: Dictionary = scan["foreign_maps"]
	box.add_child(UI.muted(tr("These pictures and sounds come from sources without a free licence. They go into the package only as a name; whoever has them too gets them. Tick the ones you may pass on."), true))
	if not maps.is_empty():
		box.add_child(UI.muted(tr("%d maps use such pictures: they also go along as one finished picture (walls, doors and light stay).") % maps.size() if maps.size() != 1
			else tr("1 map uses such pictures: it also goes along as one finished picture (walls, doors and light stay)."), true))
	var checks := {}
	var list := UI.vbox([], 2)
	for id: String in scan["foreign"]:
		var f: Dictionary = scan["foreign"][id]
		var cb := UI.check("%s  ·  %s" % [f["name"], f["source"]] if not str(f["source"]).is_empty() else str(f["name"]), false)
		cb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		checks[id] = cb
		list.add_child(cb)
	var sc := UI.scroll(list)
	sc.custom_minimum_size = UI.sv(480, 220)
	box.add_child(sc)
	UI.dialog(owner, tr("Foreign pictures and sounds"), box, func() -> void:
		var ov := {}
		for id: String in checks:
			if (checks[id] as CheckBox).button_pressed:
				ov[id] = true
		inf["overrides"] = ov
		_render_then_save(owner, inf, picks_now, Packages.scan(picks_now, ov)["foreign_maps"]), tr("Next"), 520)


## Render the maps that use foreign pictures (one finished picture each), then ask where to save.
func _render_then_save(owner: Node, inf: Dictionary, picks_now: Array, maps: Dictionary) -> void:
	var renders := {}
	for id: String in maps:
		App.toast(tr("Drawing the map “%s” …") % maps[id], "info")
		var img: Image = await AtlasImage.render(Library.load_doc(id))
		if img != null:
			renders[id] = img
	inf["renders"] = renders
	_ask_path(owner, inf, picks_now)


func _ask_path(owner: Node, inf: Dictionary, picks_now: Array) -> void:
	UI.pick_file(owner, func(path: String) -> void:
		var r := Packages.build(path, inf, picks_now)
		if bool(r["ok"]):
			App.toast(tr("Package saved: %s (%d entries)") % [str(r["path"]).get_file(), int(r["entries"])], "success")
		else:
			App.toast(tr(str(r["error"])), "error"), "save", ["*.timp;" + tr("Table Imp package")], tr("Save package"),
		Store.safe_filename(str(inf["title"])) + ".timp")
