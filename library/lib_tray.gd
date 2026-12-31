class_name LibTray
extends HBoxContainer
## Same session references on the library, play desk and private editor.
signal activated(id: String)
var cid := ""
var sid := ""
var editable := false
var _items: HBoxContainer
var _scope: Button


func setup(c: String, s: String, library := false) -> LibTray:
	cid = c
	sid = s
	editable = library
	return self


func _ready() -> void:
	_scope = UI.button(I18n.t("Session tray"), "list", _choose, "Flat") if editable else UI.button(I18n.t("Session tray"), "list", _check, "Flat")
	_scope.clip_text = true
	_scope.custom_minimum_size.x = UI.s(212 if editable else 158)
	add_child(_scope)
	_items = UI.hbox([], 4)
	var sc := UI.scroll(_items, true)
	sc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.custom_minimum_size.y = UI.s(44)
	sc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(sc)
	for n: Control in [self, sc, _items, _scope]:
		n.set_drag_forwarding(Callable(), _can_drop, _drop)
	if editable:
		add_child(UI.icon_button("layers", I18n.t("Encounter sets"), func() -> void: LibEncounter.browse(self, Callable(), add)))
		add_child(UI.icon_button("list-checks", I18n.t("Session check"), _check))
		Campaigns.changed.connect(_on_campaign)
		Library.loaded.connect(reset)
	else:
		add_child(UI.icon_button("library", I18n.t("Library"), func() -> void: App.navigate("library", {"tray_session": sid, "tray_campaign": cid})))
	Library.organizer.changed.connect(_changed)
	Library.changed.connect(refresh)
	Library.item_changed.connect(_item_changed)
	refresh()


func _item_changed(id: String) -> void:
	if Library.organizer.tray(sid).has({"id": id}):
		refresh()


func _changed(section: String) -> void:
	if section in ["trays", "sets", "groups"]:
		refresh()


func _on_campaign(kind: String, _id: String) -> void:
	if kind in ["campaign", "session"]:
		refresh()


func reset() -> void:
	cid = ""
	sid = ""
	refresh()


func _default_session() -> void:
	if not Campaigns.get_session(cid, sid).is_empty():
		return
	var current := WorldContext.campaign_id()
	var sel: Dictionary = App.get_setting(CampaignView.SETTING_SELECTION, {})
	var campaigns := Campaigns.list_campaigns()
	cid = ""
	sid = ""
	for c in campaigns:
		var sessions := Campaigns.list_sessions(c.id)
		if sessions.is_empty() or (not sid.is_empty() and c.id != current):
			continue
		cid = c.id
		sid = sessions.back().id
		for s in sessions:
			if s.status == "running":
				sid = s.id
			if s.id == sel.get("session_id"):
				sid = s.id
				break


func refresh() -> void:
	if editable:
		_default_session()
	var session := Campaigns.get_session(cid, sid)
	var sets := Library.organizer.records("sets")
	UI.clear(_items)
	var refs := Library.organizer.tray(sid)
	visible = editable or not refs.is_empty()
	_scope.text = I18n.t("Session tray") + (" · " + str(session.title) if editable and not session.is_empty() else "")
	_scope.tooltip_text = str(Campaigns.get_campaign(cid).get("name", "")) + " · " + str(session.get("title", ""))
	if refs.is_empty():
		var hint := UI.muted(I18n.t("Drag entries here") if not session.is_empty() else I18n.t("Choose a session first."))
		hint.size_flags_vertical = Control.SIZE_EXPAND_FILL
		hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_items.add_child(hint)
	for ref: Dictionary in refs:
		var id: String = ref.id
		var it: Dictionary = sets.get(id, Library.get_item(id))
		var group := Library.organizer.group(id)
		var title: String = group.get("name", it.get("name", I18n.t("Missing file")))
		if not group.is_empty() and group.cover != id:
			for m: Dictionary in group.items:
				if m.id == id:
					title += " · " + str(m.name)
		var b := UI.button(title, "layers" if sets.has(id) else "image", activated.emit.bind(id), "Flat", title)
		b.disabled = it.is_empty()
		b.clip_text = true
		b.custom_minimum_size.x = UI.s(clampi(title.length() * 8 + 50, 86, 169))
		b.add_theme_constant_override("icon_max_width", UI.s(28))
		b.set_drag_forwarding(Callable(), _can_drop, _drop)
		if not sets.has(id):
			Library.request_thumbnail(id, EdTexturePalette.icon_to.bind(b))
		_items.add_child(b)
		if editable:
			_items.add_child(UI.icon_button("x", I18n.t("Remove from tray"), _remove.bind(id), 14))


func _choose(pending: Array = []) -> void:
	var menu := []
	for c in Campaigns.list_campaigns():
		for s in Campaigns.list_sessions(c.id):
			menu.append([c.name + " · " + s.title, "check" if sid == s.id else "calendar", func() -> void:
				cid = c.id
				sid = s.id
				refresh()
				if not pending.is_empty():
					add(pending)])
	if menu.is_empty():
		App.toast(I18n.t("Create a campaign session first."))
	else:
		UI.context_menu(self, menu)


func add(ids: Array) -> void:
	if sid.is_empty():
		_choose(ids)
	else:
		Library.organizer.arrange(cid, sid, ids)


func _remove(id: String) -> void:
	Library.organizer.arrange(cid, sid, [id], true)


func _can_drop(_at: Vector2, d: Variant) -> bool:
	return d is Dictionary and d.get("type") == "library_item"


func _drop(_at: Vector2, d: Variant) -> void:
	add(d.get("ids", [d.id]))


func _check() -> void:
	var missing := PackedStringArray()
	var check := {}
	var sets := Library.organizer.records("sets")
	for m: Dictionary in Library.organizer.tray(sid):
		if sets.has(m.id):
			for part: Dictionary in sets[m.id].items:
				check[part.id] = sets[m.id].name
		else:
			check[m.id] = m.id
	var docs := {}
	for sc in Campaigns.list_scenes(cid, sid):
		for file: String in ["scene.json", "state.json"]:
			docs[Campaigns.scene_dir(sc).path_join(file)] = sc.title
		if not sc.map_id.is_empty():
			check[sc.map_id] = sc.title
	for id: String in check:
		if Library.get_item(id).get("kind") == "map":
			docs[Library.doc_path(id)] = check[id]
	var body := UI.vbox([UI.muted(I18n.t("Checking saved references …"))])
	var win := UI.dialog(self, I18n.t("Session check"), UI.scroll(body), Callable(), I18n.t("Close"), 480, 290)
	App.workspace_leaving.connect(win.queue_free)
	var refs: Dictionary = await Store.run_async(_collect.bind(docs))
	if not is_instance_valid(body):
		return
	UI.clear(body)
	check.merge(refs)
	for id: String in check:
		var it := Library.get_item(id)
		var path := Library.doc_path(id) if it.get("kind") in ["map", "light", "composite", "creature"] else Library.file_path(id)
		if it.is_empty() or path.is_empty() or not FileAccess.file_exists(path):
			missing.append(str(it.get("name", check[id])))
	body.add_child(UI.label(I18n.t("Checked entries: %d") % check.size()))
	body.add_child(UI.muted(I18n.t("Missing files: %d") % missing.size()))
	if not missing.is_empty():
		body.add_child(UI.muted("\n".join(missing), true))
	for b: Dictionary in LibBiomes.list_all():
		var issues := PackedStringArray()
		for role: String in b.sources:
			var src: Dictionary = b.sources[role]
			var id := str(src.get("asset_id", ""))
			if not id.is_empty() and not FileAccess.file_exists(Library.file_path(id)) and role in LibBiomes.ROLES:
				issues.append(LibBiomes.role_names()[LibBiomes.ROLES.find(role)])
		for id: String in b.get("variants", []):
			if not FileAccess.file_exists(Library.file_path(id)):
				issues.append(I18n.t("Missing file"))
		if not issues.is_empty():
			body.add_child(UI.button(b.name + " · " + ", ".join(issues), "trees", func() -> void: LibBiomeEditor.edit(body, b)))


static func _collect(paths: Dictionary) -> Dictionary:
	var ids := {}
	var pattern := RegEx.create_from_string(r'"[a-z_]*(?:asset_id|_asset|preset_id)"\s*:\s*"([^"]+)"')
	for path: String in paths:
		if not FileAccess.file_exists(path):
			continue
		var text := FileAccess.get_file_as_string(path)
		for match_ref in pattern.search_all(text):
			ids[match_ref.get_string(1)] = paths[path] + " · " + match_ref.get_string(1)
	return ids


static func preview(host: Node, id: String) -> void:
	var detail := LibDetail.new()
	var win := UI.dialog(host, str(Library.get_item(id).get("name", "")), detail, Callable(), I18n.t("Close"), 420, 540)
	App.workspace_leaving.connect(win.queue_free)
	detail.show_items(PackedStringArray([id]))
	detail.action_requested.connect(func(_action: String, ids: PackedStringArray) -> void:
		win.queue_free()
		App.navigate("library", {"item_id": ids[0]}))
