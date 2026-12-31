class_name SeHandoutsPanel
extends PlayPanel
## Panel "Handouts" of the scene editor: what the players will get to see in this scene – look at it, name it, put it in
## order, add pictures and texts. Showing happens in Play. The list belongs to the scene record (undo).

var ed: SceneEditorView
var ops: SeFlowEdit
var _list: VBoxContainer
var _sig := 0


func _init(p_ed: SceneEditorView) -> void:
	super()
	ed = p_ed
	ops = SeFlowEdit.new(p_ed)


func setup() -> void:
	_list = UI.vbox([], 6)
	add_child(UI.scroll(_list))
	add_child(UI.flow([UI.button(tr("From library"), "library", _from_library), UI.button(tr("Import file"), "upload", _import),
		UI.button(tr("Text handout"), "file-plus", _new_text)], 6))
	add_child(UI.muted(tr("They are shown to the players in Play."), true))
	FileDrop.on(self, func(files: PackedStringArray) -> bool:
		var pics := PackedStringArray(Array(files).filter(func(f: String) -> bool: return AssetPicker.accepts({"kind": "handout"}, f)))
		if not pics.is_empty():
			_add_files(pics)
		return not pics.is_empty())
	ed.record_changed.connect(func() -> void:
		if ops.handouts().hash() != _sig:
			invalidate())


func rebuild() -> void:
	UI.clear(_list)
	var all := ops.handouts()
	_sig = all.hash()
	if all.is_empty():
		_list.add_child(UI.muted(tr("Pictures, letters and texts you want to show the players on the player display."), true))
	for i in all.size():
		_list.add_child(_row(all[i], i, all.size()))


func _row(h: Dictionary, index: int, count: int) -> Control:
	var id := str(h.get("id", ""))
	var asset := str(h.get("asset_id", ""))
	var is_text := not str(h.get("note_id", "")).is_empty()
	var title := UI.line_edit(tr("Title"), str(h.get("title", "")), func(t: String) -> void:
		_sig = -1
		ed.edit_record_quiet(tr("Rename handout"), func(r: Dictionary) -> void:
			for other: Dictionary in r["handouts"]:
				if str(other.get("id", "")) == id:
					other["title"] = t, "handout:" + id)
		_sig = ops.handouts().hash())
	var kind := UI.muted(tr("Text handout") if is_text else (tr("No content") if asset.is_empty() else CampaignUi.item_name(asset)))
	kind.clip_text = true
	kind.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	kind.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var tools := UI.hbox([kind], 0)
	if is_text:
		tools.add_child(UI.icon_button("pencil", tr("Edit text"), func() -> void: HandoutDialogs.edit_text(self, h), 15))
	tools.add_child(UI.icon_button("eye", tr("Preview"), func() -> void: HandoutDialogs.preview(self, h), 15))
	tools.add_child(CampaignUi.shift_buttons(index, count, func(delta: int) -> void:
		ed.edit_record(tr("Move handout"), func(r: Dictionary) -> void: CampaignOps.shift_item(r["handouts"], index, delta))))
	tools.add_child(UI.icon_button("trash-2", tr("Remove handout"), _remove.bind(id), 15))
	var mid := UI.vbox([title, tools], 2)
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.panel(UI.hbox([CampaignUi.thumb("" if is_text else asset, 52, 52, "file-text" if is_text else "image"), mid], 8), "Inset")


## The text of a text handout stays among the notes of the scene, so undo brings everything back.
func _remove(id: String) -> void:
	ed.edit_record(tr("Remove handout"), func(r: Dictionary) -> void:
		r["handouts"] = (r["handouts"] as Array).filter(func(h: Dictionary) -> bool: return str(h.get("id", "")) != id))


func _add(items: Array) -> void:
	ed.edit_record(tr("New handout"), func(r: Dictionary) -> void:
		if not r.get("handouts") is Array:
			r["handouts"] = []
		for it: Dictionary in items:
			CampaignOps.add_handout(r, str(it.get("name", tr("Handout"))), str(it.get("id", ""))))


func _from_library() -> void:
	AssetPicker.pick(self, {"kind": ["image", "handout"]}, func(it: Dictionary) -> void:
		if not it.is_empty():
			_add([it]), tr("Choose handout"))


func _import() -> void:
	UI.pick_file(self, _add_files, "open_many", [SceneDetailPanel.IMAGE_PATTERNS + ";" + tr("Images")], tr("Import handout files"))


func _add_files(paths: PackedStringArray) -> void:
	var sid := ed.scene.scene_id()
	var items := []
	for path in paths:
		var it := Library.import_file(path, {"category": "handout", "tags": ["handout"]})
		if not it.is_empty():
			items.append(it)
		await get_tree().process_frame
	if not items.is_empty() and ed.scene.scene_id() == sid:
		_add(items)
	if items.size() < paths.size():
		App.toast(CampaignOps.plural(paths.size() - items.size(), I18n.t("%d file could not be imported into the library."), I18n.t("%d files could not be imported into the library.")), "error")


func _new_text() -> void:
	UI.prompt(self, tr("Text handout"), tr("Title (e.g. “Letter from the mayor”)"), tr("Letter"), func(title: String) -> void:
		var id := ops.add_text_handout(title)
		for h: Dictionary in ops.handouts():
			if str(h.get("id", "")) == id:
				HandoutDialogs.edit_text(self, h))
