class_name PlayScenePanel
extends PlayPanel
## Dock tab "Scene": read-aloud text, GM notes of the scene (Notes.notes_for_scene), quick note.

var _body: VBoxContainer
var _open_notes: Dictionary = {}


func setup() -> void:
	Play.scene_changed.connect(invalidate)
	Play.state_changed.connect(invalidate)
	Notes.changed.connect(func(_id: String) -> void: invalidate())
	_body = UI.vbox([], 10)
	# scene editor P7: the scene's triggers (also here: the initiative tab may be switched off for the campaign)
	var col := UI.vbox([_body, PlayFlowSection.new()], 14)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(UI.scroll(col))


func rebuild() -> void:
	UI.clear(_body)
	var sc: Dictionary = Play.active_scene()
	if sc.is_empty():
		_body.add_child(UI.muted(tr("No scene running."), true))
		return
	var session: Dictionary = Campaigns.get_session(str(sc["campaign_id"]), str(sc["session_id"]))
	var sub := PackedStringArray()
	if not Play.active_campaign().is_empty():
		sub.append(str(Play.active_campaign().get("name", "")))
	if not session.is_empty():
		sub.append(str(session.get("title", "")))
	sub.append(PlayPanel.scene_kind_label(str(sc.get("kind", ""))))
	var title := UI.h2(str(sc.get("title", tr("Scene"))))
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.add_child(UI.vbox([title, UI.muted(" · ".join(sub), true)], 2))
	var desc := str(sc.get("description", "")).strip_edges()
	if desc.is_empty():
		_body.add_child(UI.muted(tr("No read-aloud text. The scene's description and notes are edited in the campaign view."), true))
	else:
		_body.add_child(UI.panel(PlayPanel.rich(desc, "scenes"), "Inset"))
	# ---- notes
	var notes: Array[Dictionary] = Notes.notes_for_scene(str(sc["id"]))
	_body.add_child(UI.label(tr("NOTES (%d)") % notes.size(), "Small"))
	for n in notes:
		_body.add_child(_note_row(n))
	_add_rules(str(sc.get("campaign_id", "")))
	var quick := UI.text_edit("", tr("Quick note about the scene …"), 64)
	var save := UI.button(tr("Save note"), "notebook-pen", func() -> void:
		var text := quick.text.strip_edges()
		if text.is_empty():
			return
		var first := text.split("\n")[0].strip_edges()
		if first.length() > 48:
			first = first.left(48) + "…"
		Notes.create_note(str(sc["campaign_id"]), first, {"type": "note", "session": str(sc["session_id"]), "scene": str(sc["id"]), "body": text})
		quick.text = ""
		App.toast(tr("Note saved."), "success"))
	save.size_flags_horizontal = Control.SIZE_SHRINK_END
	_body.add_child(UI.vbox([quick, save], 6))
	_body.add_child(UI.sep())
	var actions := UI.flow([
		UI.button(tr("Open in campaign"), "scroll", func() -> void: App.navigate("campaigns", {"scene_id": sc["id"]})),
		UI.button(tr("Reset scene"), "rotate-ccw", func() -> void:
			UI.confirm(self, tr("Reset scene?"), tr("Token positions, doors, lights, initiative and the explored fog of this scene will be lost. The map is reloaded from the library."), func() -> void: Play.reset_scene(), tr("Reset"))),
		UI.button(tr("Stop playing"), "circle-stop", func() -> void: Play.stop(), "", tr("Save the state and close the scene")),
	], 6)
	_body.add_child(actions)


func _note_row(n: Dictionary) -> Control:
	var id := str(n["id"])
	# foldable note: the body is loaded on first expand and folds open / shut smoothly
	var holder := UI.vbox([], 0)
	var fold := UI.collapsible(holder, false)
	var fill := func() -> void:
		if holder.get_child_count() == 0:
			var full: Dictionary = Notes.get_note(id)
			var body := str(full.get("body", "")).strip_edges()
			holder.add_child(UI.panel(PlayPanel.rich(body if not body.is_empty() else tr("*Empty*"), "notes"), "Inset"))
	var head := UI.button(str(n.get("title", tr("Note"))), "chevron-right", Callable(), "Flat")
	head.alignment = HORIZONTAL_ALIGNMENT_LEFT
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.clip_text = true
	if bool(_open_notes.get(id, false)):
		fill.call()
		fold.set_expanded(true, false)
		head.icon = UI.icon("chevron-down", 16)
	head.pressed.connect(func() -> void:
		var open := not fold.is_expanded()
		_open_notes[id] = open
		if open:
			fill.call()
		fold.expanded = open
		head.icon = UI.icon("chevron-down" if open else "chevron-right", 16))
	var edit := UI.icon_button("external-link", tr("Open in the wiki"), func() -> void: App.navigate("notes", {"note_id": id}), 15)
	return UI.vbox([UI.hbox([head, edit], 2), fold], 4)


## Foldable reminder list of the campaign's house rules (CampaignRules).
func _add_rules(cid: String) -> void:
	var rules := CampaignRules.active(cid)
	if rules.is_empty():
		return
	var list := UI.vbox([], 6)
	for r: Array in rules:
		var name := UI.label(str(r[0]))
		name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		list.add_child(UI.vbox([name] if str(r[1]).is_empty() else [name, UI.muted(str(r[1]), true)], 0))
	list.add_child(UI.button(tr("Show to players"), "tv", func() -> void: Play.show_handout({"title": tr("House rules"), "text": CampaignRules.markdown(cid)}), "Flat"))
	var fold := UI.fold(tr("House rules (%d)") % rules.size(), UI.margin(list, 0, 8, 4), bool(App.get_setting("play_rules_open", false)), func(on: bool) -> void: App.set_setting("play_rules_open", on))
	_body.add_child(fold)
