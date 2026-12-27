class_name PkgImportDialog
extends VBoxContainer
## The import preview of a .timp (wiki stage 6): what the package is (title, author, version, licence, credits,
## description, cover) and every entry with a tick. Entries an earlier import of the same package made are marked
## "already there": skipped (default) or made again as a copy with new ids. NPCs ask for the world (and a campaign),
## travel encounters need a campaign. Nothing is made before "Import".

var pre: Dictionary = {}
var _tree: Tree
var _world: OptionButton
var _camp: OptionButton
var _target: Control
var _camp_row: Control
var _note: Label
var _cond: OptionButton                  # token art (B2): where the package's conditions go ("" = global)
var _cond_only := false                  # review fix B: the package holds conditions only (no world, no campaign)


## Read the package at `path` and show the preview (an alert when it is no package). A big one is read on a worker: the
## preview then opens some frames later.
static func open(owner: Node, path: String) -> void:
	if ExtFile.is_extension(path):               # code, signed: installs into the settings folder (Settings → Extensions)
		ExtPage.install_path(owner, path)
		return
	var p: Dictionary = await PkgProgress.inspect(owner, path)
	if not is_instance_valid(owner):             # the view was closed while a big package was read
		owner = (Engine.get_main_loop() as SceneTree).root
	if not bool(p.get("ok", false)):
		UI.alert(owner, I18n.t("Import package"), I18n.t(str(p.get("error", "This is not a package (not a readable zip file)."))))
		return
	if LanguageDialog.is_language_package(p):    # a language package installs into the settings folder, not a campaign
		LanguageDialog.install_path(owner, path)
		return
	if PackDialog.is_app_package(p):             # so do design and icon packages
		PackDialog.install_path(owner, path)
		return
	# wiki stage 8: an installed package in another version (or changed) is an update
	if not PkgUpdate.installed_for(p).is_empty():
		var rec := PkgUpdate.installed_for(p)
		var plan := PkgUpdate.plan(p)
		if str(rec.get("version", "")) != str(p["manifest"].get("version", "")) or plan.any(func(r: Dictionary) -> bool: return str(r["status"]) in ["update", "new", "conflict", "copy_only"]):
			PkgUpdateDialog.open(owner, p)
			return
	var box := PkgImportDialog.new()
	box.show_package(p)
	UI.dialog(owner, I18n.t("Import package"), box, func() -> void: _import(owner, p, box.choices()), I18n.t("Import"), 620, 560)


func _init() -> void:
	add_theme_constant_override("separation", UI.s(8))


func show_package(p: Dictionary) -> void:
	pre = p
	var m: Dictionary = p["manifest"]
	# ---- what it is
	var head := UI.hbox([], 12)
	var cover := str(m.get("cover", ""))
	if not cover.is_empty() and (p["files"] as DmcPack.Files).has_file(cover):
		var img := Image.new()
		var bytes: PackedByteArray = (p["files"] as DmcPack.Files).bytes(cover)
		var ext := cover.get_extension().to_lower()
		var ok := img.load_png_from_buffer(bytes) if ext == "png" else (img.load_webp_from_buffer(bytes) if ext == "webp" else img.load_jpg_from_buffer(bytes))
		if ok == OK:
			var tr_ := TextureRect.new()
			tr_.texture = ImageTexture.create_from_image(img)
			tr_.custom_minimum_size = UI.sv(110, 110)
			tr_.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tr_.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
			head.add_child(tr_)
	var lic: Dictionary = m.get("license", {}) if m.get("license") is Dictionary else {}
	var lic_text := str(lic.get("spdx", "")) if not str(lic.get("spdx", "")).is_empty() else tr("All rights reserved")
	var lines := UI.vbox([_plain(UI.h2(str(m.get("title", "")))),
		_plain(UI.muted("%s · %s %s · %s" % [str(m.get("author", "")) if not str(m.get("author", "")).is_empty() else tr("Unknown author"), tr("Version"), m.get("version", ""), lic_text]))], 4)
	if not str(m.get("attribution", "")).is_empty():
		lines.add_child(_plain(UI.muted(str(m["attribution"]), true)))
	if not str(m.get("description", "")).is_empty():
		var d := _plain(UI.paragraph(str(m["description"])))
		lines.add_child(d)
	lines.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(lines)
	add_child(head)
	# ---- entries
	var there := (p["entries"] as Array).filter(func(e: Dictionary) -> bool: return not str(e["existing"]).is_empty()).size()
	var bar := UI.hbox([UI.label(tr("Contents"), "Bold"), UI.spacer()], 8)
	if there > 0:
		bar.add_child(UI.muted(tr("%d already there:") % there))
		bar.add_child(UI.button(tr("Skip all"), "", func() -> void: _all_existing(false), "Flat"))
		bar.add_child(UI.button(tr("Copy all"), "", func() -> void: _all_existing(true), "Flat"))
	add_child(bar)
	_tree = Tree.new()
	_tree.hide_root = true
	_tree.columns = 2
	_tree.set_column_expand(1, false)
	_tree.set_column_custom_minimum_width(1, UI.s(230))
	_tree.custom_minimum_size = UI.sv(580, 240)
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_tree.item_edited.connect(_on_edited)
	add_child(_tree)
	var root := _tree.create_item()
	for area: String in Packages.ORDER:
		var list := (p["entries"] as Array).filter(func(e: Dictionary) -> bool: return str(e["area"]) == area)
		if list.is_empty():
			continue
		var g := _tree.create_item(root)
		g.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
		g.set_editable(0, true)
		g.set_checked(0, true)
		g.set_text(0, "%s (%d)" % [PkgAreas.label(area), list.size()])
		g.set_icon(0, UI.icon(PkgAreas.icon(area), 15, AppTheme.ACCENT))
		g.set_metadata(0, "area:" + area)
		for e: Dictionary in list:
			var row := _tree.create_item(g)
			row.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
			row.set_editable(0, true)
			row.set_checked(0, true)
			row.set_text(0, str(e["title"]))
			row.set_metadata(0, str(e["id"]))
			if not str(e["existing"]).is_empty():
				row.set_cell_mode(1, TreeItem.CELL_MODE_RANGE)
				row.set_text(1, "%s,%s" % [tr("Skip (already there)"), tr("Make a copy")])
				row.set_range_config(1, 0, 1, 1)
				row.set_range(1, 0)
				row.set_editable(1, true)
				row.set_custom_color(1, AppTheme.WARNING)
	# ---- where NPCs and travel encounters go
	var areas := {}
	var world_entry := {}
	var camp_entry := {}
	for e: Dictionary in p["entries"]:
		areas[str(e["area"])] = true
		if str(e["area"]) == "world":
			world_entry = e
		elif str(e["area"]) == "campaign":
			camp_entry = e
	var wants_world := areas.has("world") or areas.has("pages") or areas.has("campaign") or areas.has("templates")
	# review fix B: a pure condition set needs no world – just looking at it must not make "General"
	_cond_only = not areas.is_empty() and areas.keys().all(func(a: Variant) -> bool: return str(a) in [PkgConditions.AREA, PkgCompArt.AREA])
	var first := _first_world() if not _cond_only else ""   # may make the world "General": before the list is built
	_world = UI.option(Wiki.worlds().map(func(w: Dictionary) -> Array: return [str(w["name"]), str(w["id"])]), first, func(_v: Variant) -> void: _fill_campaigns())
	_world.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_camp = UI.option([], "")
	_camp.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_fill_campaigns()
	_note = UI.muted("", true)
	_camp_row = UI.form_row(tr("Campaign"), _camp)
	_target = UI.vbox([UI.form_row(tr("World"), _world), _camp_row, _note], 6)
	_target.visible = areas.has("npcs") or areas.has("travel") or wants_world
	_note.text = tr("NPCs get their wiki pages in this world. Travel encounters need a campaign.") if areas.has("travel") else tr("NPCs get their wiki pages in this world.")
	if wants_world:
		# wiki stage 7: a new world from the package, or pages merged into an existing one (same title and kind = same page)
		var wname := str(world_entry.get("title", m.get("title", "")))
		var items: Array = [[tr("New world “%s”") % wname, "new"]]
		items.append_array(Wiki.worlds().map(func(w: Dictionary) -> Array: return [str(w["name"]), str(w["id"])]))
		var had := str(world_entry.get("existing", ""))
		UI.option_set_items(_world, items, had if not had.is_empty() else "new")
		_fill_campaigns()
		_note.text = tr("In an existing world, pages with the same title and kind are kept as they are; the others are added.")
	if not camp_entry.is_empty():
		_camp_row.visible = false
		_note.text += "\n" + tr("The adventure becomes a new campaign “%s” in this world. It starts fresh: the players know nothing yet.") % str(camp_entry["title"])
	add_child(_target)
	if areas.has(PkgConditions.AREA) or areas.has(PkgCompArt.AREA):
		add_child(_conditions_row(not areas.has(PkgConditions.AREA)))


func _plain(l: Label) -> Label:
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = UI.s(380)
	return l


## Token art (B2): the target of the package's conditions – global (every world) or one world.
func _conditions_row(pictures_only := false) -> Control:
	var items: Array = [[tr("Global (every world)"), ""]]
	for w: Dictionary in Wiki.worlds():
		items.append([tr("World: %s") % str(w["name"]), str(w["id"])])
	_cond = UI.option(items, "")
	_cond.name = "ConditionsTarget"
	_cond.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_cond.clip_text = true                                   # gate: a long world name never widens the dialog
	_cond.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var hint := UI.muted(tr("Pictures of compendium entries go to every world, or only to one world.") if pictures_only \
		else tr("Own conditions and condition pictures go to every world, or only to one world."), true)
	hint.custom_minimum_size.x = UI.s(380)                   # gate: a wrapping label needs a width (else one word per line)
	var row := UI.vbox([UI.form_row(tr("Pictures") if pictures_only else tr("Conditions"), _cond), hint], 6)
	row.name = "ConditionsRow"
	return row


## The world of the campaign in use, else of the first campaign, else "General".
func _first_world() -> String:
	var cid := AppLinks.context_campaign()
	if not cid.is_empty() and not Campaigns.get_campaign(cid).is_empty():
		return str(Wiki.world_of(cid).get("id", ""))
	var camps := Campaigns.list_campaigns()
	if not camps.is_empty():
		return str(Wiki.world_of(str(camps[0]["id"])).get("id", ""))
	return str(Wiki.general_world().get("id", ""))


func _fill_campaigns() -> void:
	var wid := str(UI.option_value(_world))
	var items: Array = [[I18n.t("No campaign##package"), ""]]
	for c: Dictionary in Wiki.campaigns_of(wid):
		items.append([str(c["name"]), str(c["id"])])
	var ctx := AppLinks.context_campaign()
	var pick := ctx if not ctx.is_empty() and items.any(func(i: Array) -> bool: return str(i[1]) == ctx) else (str(items[1][1]) if items.size() > 1 else "")
	UI.option_set_items(_camp, items, pick)


func _on_edited() -> void:
	var it := _tree.get_edited()
	if it == null or _tree.get_edited_column() != 0:
		return
	if str(it.get_metadata(0)).begins_with("area:"):
		var c := it.get_first_child()
		while c != null:
			c.set_checked(0, it.is_checked(0))
			c = c.get_next()


func _all_existing(copy: bool) -> void:
	for it: TreeItem in _rows():
		if it.get_cell_mode(1) == TreeItem.CELL_MODE_RANGE:
			it.set_range(1, 1 if copy else 0)


func _rows() -> Array:
	var out: Array = []
	var g := _tree.get_root().get_first_child()
	while g != null:
		var c := g.get_first_child()
		while c != null:
			out.append(c)
			c = c.get_next()
		g = g.get_next()
	return out


## The choices: {skip: {entry: true}, copy: {entry: true}, world_id, campaign_id, conditions_target (only with conditions)}.
func choices() -> Dictionary:
	var skip := {}
	var copy := {}
	for it: TreeItem in _rows():
		var id := str(it.get_metadata(0))
		if not it.is_checked(0):
			skip[id] = true
		elif it.get_cell_mode(1) == TreeItem.CELL_MODE_RANGE and int(it.get_range(1)) == 1:
			copy[id] = true
	var out := {"skip": skip, "copy": copy, "world_id": str(UI.option_value(_world)) if not _cond_only else "", "campaign_id": str(UI.option_value(_camp)) if _camp_row.visible and not _cond_only else ""}
	if _cond != null:
		out["conditions_target"] = str(UI.option_value(_cond))
	return out


## The import behind "Import", over several frames.
static func _import(owner: Node, p: Dictionary, chosen: Dictionary) -> void:
	var title := str(p["manifest"].get("title", ""))
	_report(title, await PkgProgress.run(owner, I18n.t("Import package"), I18n.t("Importing “%s” …") % title, Packages.install_job(p, chosen)))


## The import at once (blocks; tests).
func run() -> Dictionary:
	var r := Packages.install(pre, choices())
	_report(str(pre["manifest"].get("title", "")), r)
	return r


static func _report(title: String, r: Dictionary) -> void:
	var text := I18n.t("%d made, %d already there") % [int(r["made"]), int(r["skipped"])]
	if int(r["failed"]) > 0:
		text += " · " + I18n.t("%d could not be made (travel encounters need a campaign)") % int(r["failed"])
	App.toast(I18n.t("“%s” imported: %s") % [title, text], "success" if int(r["failed"]) == 0 else "warning")
