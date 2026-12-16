class_name SessionDetailPanel
extends CampaignDetailBase
## Session level — the planning hub, in tabs (overview, scenes, preparation, recap & log, notes): master data, ordered scene cards, prep checklist, recap,
## session notes, "Start session" / "Finish session".

var _crumb: Button
var _title: Label
var _badge_box: HBoxContainer
var _reopen_btn: Button
var _start_btn: Button
var _finish_btn: Button
var _date: CampaignDateField
var _scenes_box: VBoxContainer
var _check_box: VBoxContainer
var _check_info: Label
var _check_add: LineEdit
var _notes_box: VBoxContainer
var _glance_box: HFlowContainer
var _journal_card: Control


func build() -> void:
	kind = "session"
	_crumb = UI.button("", "chevron-left", func() -> void: view.select_campaign(str(doc["campaign_id"])), "Flat", tr("Go to the campaign"))
	_crumb.alignment = HORIZONTAL_ALIGNMENT_LEFT
	CampaignUi.ellipsis(_crumb)
	_title = UI.h1("")
	CampaignUi.ellipsis(_title)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_badge_box = UI.hbox([], 6)
	var titles := UI.vbox([_crumb, UI.hbox([_title, _badge_box], 10)], 0)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# the header buttons are made once and shown by status (the header moves them into "⋯" when there is no room)
	_reopen_btn = UI.button(tr("Reopen"), "rotate-ccw", _reopen, "", tr("Set the session back to “Planned”"))
	_start_btn = UI.primary(tr("Start session"), "play", func() -> void: view.start_session(doc))
	_start_btn.tooltip_text = tr("Sets the session to “Running” and starts the first scene that has not been played yet.")
	_finish_btn = UI.button(tr("Finish"), "check-check", func() -> void: view.finish_session(doc), "", tr("Finish the session: status “Completed”, active scenes count as played"))
	var more := UI.icon_button("ellipsis", tr("More actions"), func() -> void: view.show_menu(view.meta_for("session", doc)))
	tab_page(UI.header_with(titles, [_reopen_btn, _start_btn, _finish_btn, more]))
	var body := add_tab("overview", tr("Overview"), "layout-dashboard")

	_date = CampaignDateField.new()
	_date.set_date(str(doc["date"]))
	_date.date_changed.connect(func(iso: String) -> void:
		doc["date"] = iso
		changed(true))
	_syncers.append(func() -> void: _date.set_date(str(doc["date"])))
	var number := bind_spin("number", 0, 9999)
	number.tooltip_text = tr("Sessions are sorted by their number.")
	var grid := UI.grid(2, [
		UI.form_row(tr("Title"), bind_line("title", tr("Session title")), 70),
		UI.form_row(tr("Date"), _date, 70),
		UI.form_row(tr("Number"), number, 70),
		UI.form_row(tr("Status"), bind_option("status", CampaignOps.localized(CampaignOps.SESSION_STATUS)), 70),
	])
	grid.add_theme_constant_override("h_separation", UI.s(28))
	for row in grid.get_children():
		(row as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(CampaignUi.card(tr("Session"), grid, [], "calendar"))
	_glance_box = UI.flow([], 10)
	body.add_child(CampaignUi.card(tr("At a glance"), _glance_box, [], "list-checks"))

	body = add_tab("scenes", tr("Scenes"), "map")
	_scenes_box = UI.vbox([], 8)
	body.add_child(CampaignUi.card(tr("Scenes"), _scenes_box, [
		UI.button(tr("New scene"), "plus", func() -> void: view.new_scene(str(doc["campaign_id"]), str(doc["id"]))),
	], "map"))

	body = add_tab("prep", tr("Preparation"), "list-checks")
	_check_info = UI.muted("")
	_check_box = UI.vbox([], 4)
	_check_add = UI.line_edit(tr("New item, e.g. “Print handouts” — press Enter to add"))
	_check_add.text_submitted.connect(func(_t: String) -> void: _add_check())
	var add_row := UI.hbox([_check_add, UI.button(tr("Add"), "plus", _add_check)], 8)
	body.add_child(CampaignUi.card(tr("Preparation"), UI.vbox([_check_box, add_row], 8), [_check_info], "list-checks"))

	body = add_tab("recap", tr("Recap & log"), "history")
	var recap := bind_markdown("summary", 240)
	body.add_child(CampaignUi.card(tr("Recap"), UI.vbox([
		UI.muted(tr("What happened? The recap helps you pick up the story next session."), true), recap], 8), [], "history"))

	_add_journal_card(body)   # wave 7 journal (F2)

	body = add_tab("notes", tr("Notes"), "notebook-pen")
	_notes_box = UI.vbox([], 6)
	body.add_child(CampaignUi.card(tr("Session notes"), _notes_box, [UI.button(tr("New note"), "plus", _new_note)], "notebook-pen"))

	_refresh_header()
	_fill_scenes()
	_fill_checklist()
	_fill_notes()
	_fill_glance()
	_apply_modules()
	tabs_done()


func sync() -> bool:
	super.sync()
	_refresh_header()
	_fill_scenes()
	_fill_notes()
	_fill_glance()
	_apply_modules()
	return rebuild_box(_check_box, _fill_checklist_rows)


func tab_shown(key: String) -> void:
	if key == "overview":
		_fill_glance()


func _apply_modules() -> void:
	var cid := str(doc["campaign_id"])
	hide_module_tabs(cid, {_tab_keys.find("notes"): "notes"})
	if _journal_card != null:
		_journal_card.visible = CampaignSettings.module_on(cid, "log")


## Overview tiles: what is in this session, each opens its tab.
func _fill_glance() -> void:
	UI.clear(_glance_box)
	var p := CampaignOps.session_progress(doc)
	var notes := Notes.notes_for_session(str(doc["id"])).size()
	var tiles: Array = [
		["scenes", "map", tr("Scenes"), tr("%d of %d played") % [p["scenes_done"], p["scenes"]] if int(p["scenes"]) > 0 else tr("No scenes yet")],
		["prep", "list-checks", tr("Preparation"), tr("%d of %d done") % [p["checklist_done"], p["checklist"]] if int(p["checklist"]) > 0 else tr("Nothing on the list")],
		["recap", "history", tr("Recap & log"), tr("Recap written") if not str(doc.get("summary", "")).strip_edges().is_empty() else tr("No recap yet")],
	]
	if CampaignSettings.module_on(str(doc["campaign_id"]), "notes"):
		tiles.append(["notes", "notebook-pen", tr("Notes"), CampaignOps.plural(notes, tr("%d note"), tr("%d notes"))])
	for t: Array in tiles:
		var key := str(t[0])
		_glance_box.add_child(CampaignUi.click_card(UI.hbox([UI.icon_rect(str(t[1]), 20, AppTheme.ACCENT),
			UI.vbox([UI.label(str(t[2])), UI.muted(str(t[3]))], 0)], 12), func() -> void: show_tab(key), 190, 58, tr("Switch to this tab")))


func uses_item(id: String) -> bool:
	for sc in Campaigns.list_scenes(str(doc["campaign_id"]), str(doc["id"])):
		if str(sc["map_id"]) == id:
			return true
	return false


func field_changed(key: String) -> void:
	if key in ["title", "number", "status"]:
		_refresh_header()

# ---------------------------------------------------------------- header

func _refresh_header() -> void:
	var campaign := Campaigns.get_campaign(str(doc["campaign_id"]))
	_crumb.text = str(campaign.get("name", tr("Campaign")))
	_title.text = CampaignOps.session_label(doc)
	_title.tooltip_text = _title.text      # the header title is cut off in narrow windows
	_title.mouse_filter = Control.MOUSE_FILTER_PASS
	UI.clear(_badge_box)
	_badge_box.add_child(CampaignUi.status_badge(CampaignOps.SESSION_STATUS, str(doc["status"])))
	var status := str(doc["status"])
	_reopen_btn.visible = status == "done"
	_start_btn.visible = status != "done"
	_finish_btn.visible = status != "done"
	_start_btn.text = tr("Resume") if status == "running" else tr("Start session")


func _reopen() -> void:
	doc["status"] = "planned"
	changed(true)
	super.sync()
	_refresh_header()

# ---------------------------------------------------------------- scenes

func _fill_scenes() -> void:
	UI.clear(_scenes_box)
	var cid := str(doc["campaign_id"])
	var sid := str(doc["id"])
	var scenes := Campaigns.list_scenes(cid, sid)
	if scenes.is_empty():
		_scenes_box.add_child(CampaignUi.empty_actions("map", tr("No scenes yet"),
			tr("Scenes are the building blocks of the evening: a place or an event with a map, handouts, an encounter, music and notes."),
			[[tr("Create first scene"), "plus", func() -> void: view.new_scene(cid, sid), true]]))
		return
	var p := CampaignOps.session_progress(doc)
	_scenes_box.add_child(UI.hbox([CampaignUi.progress(float(p["scenes_done"]) / maxf(1.0, float(p["scenes"]))), UI.muted(tr("%d of %d played") % [p["scenes_done"], p["scenes"]])], 10))
	for n in scenes.size():
		_scenes_box.add_child(_scene_card(scenes[n], n, scenes.size()))
	_scenes_box.add_child(UI.muted(tr("Tip: drag scenes in the tree on the left to reorder them or move them to another session."), true))


func _scene_card(sc: Dictionary, index: int, count: int) -> Control:
	var kind_name := CampaignOps.label_of(CampaignOps.SCENE_KINDS, str(sc["kind"]))
	var title := UI.button(str(sc["title"]), CampaignOps.kind_icon(str(sc["kind"])), func() -> void: view.select_scene(sc), "Flat", tr("%s — open scene") % kind_name)
	title.alignment = HORIZONTAL_ALIGNMENT_LEFT
	CampaignUi.ellipsis(title)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", UI.s(15))
	var parts: Array = [kind_name]
	if not str(sc["map_id"]).is_empty():
		parts.append(tr("Map: %s") % CampaignUi.item_name(str(sc["map_id"]), tr("not found")))
	var handouts := (sc["handouts"] as Array).size()
	if handouts > 0:
		parts.append(CampaignOps.plural(int(handouts), tr("%d handout"), tr("%d handouts")))
	var enemies := EncounterMath.total_count(sc["encounter"])
	if enemies > 0:
		parts.append(CampaignOps.plural(enemies, tr("%d creature"), tr("%d creatures")))
	var notes := CampaignOps.scene_note_count(str(sc["id"]))
	if notes > 0:
		parts.append(CampaignOps.plural(int(notes), tr("%d note"), tr("%d notes")))
	var sounds := (sc["playlist"] as Array).size()
	if sounds > 0:
		parts.append(CampaignOps.plural(int(sounds), tr("%d sound"), tr("%d sounds")))
	var info := UI.muted(" · ".join(PackedStringArray(parts)))
	CampaignUi.ellipsis(info)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var mid := UI.vbox([title, UI.hbox([UI.min_size(Control.new(), 4, 0), CampaignUi.status_badge(CampaignOps.SCENE_STATUS, str(sc["status"])), info], 8)], 2)
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var row := UI.hbox([
		UI.label("%d" % (index + 1), "Muted"),
		CampaignUi.thumb(str(sc["map_id"]), 92, 58, "map"),
		mid,
		CampaignUi.shift_buttons(index, count, func(delta: int) -> void: view.shift_scene(sc, delta)),
		UI.icon_button("play", tr("Start scene"), func() -> void: view.start_scene(sc)),
		UI.icon_button("ellipsis", tr("More actions"), func() -> void: view.show_menu(view.meta_for("scene", sc))),
	], 10)
	(row.get_child(0) as Label).custom_minimum_size.x = UI.s(18)
	(row.get_child(0) as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	return UI.panel(row, "Inset")

# ---------------------------------------------------------------- checklist

func _fill_checklist() -> void:
	UI.clear(_check_box)
	_fill_checklist_rows()


func _fill_checklist_rows() -> void:
	var items: Array = doc["prep_checklist"]
	var done := 0
	for n in items.size():
		if not (items[n] is Dictionary):
			items[n] = {"text": str(items[n]), "done": false}
		var item: Dictionary = items[n]
		if bool(item.get("done", false)):
			done += 1
		_check_box.add_child(_check_row(item, n, items.size()))
	if items.is_empty():
		_check_box.add_child(UI.muted(tr("No items yet. What do you need to remember before game night? Maps finished, handouts printed, minis packed …"), true))
	_check_info.text = tr("%d of %d done") % [done, items.size()] if not items.is_empty() else ""


func _check_row(item: Dictionary, index: int, count: int) -> Control:
	var edit := UI.line_edit("", str(item.get("text", "")))
	var tint := func() -> void:
		if bool(item.get("done", false)):
			edit.add_theme_color_override("font_color", AppTheme.FAINT)
		else:
			edit.remove_theme_color_override("font_color")
	tint.call()
	edit.text_changed.connect(func(t: String) -> void:
		item["text"] = t
		changed())
	var cb := CampaignUi.check("", bool(item.get("done", false)), func(on: bool) -> void:
		item["done"] = on
		changed(true)
		tint.call()
		_update_check_info())
	cb.tooltip_text = I18n.t("Done##checklist item")
	return UI.hbox([
		cb, edit,
		CampaignUi.shift_buttons(index, count, _shift_check.bind(index)),
		UI.icon_button("x", tr("Remove item"), _remove_check.bind(item), 15),
	], 6)


func _shift_check(delta: int, index: int) -> void:
	if CampaignOps.shift_item(doc["prep_checklist"], index, delta):
		changed(true)
		_fill_checklist.call_deferred()


func _remove_check(item: Dictionary) -> void:
	var items: Array = doc["prep_checklist"]
	for n in items.size():
		if is_same(items[n], item):
			items.remove_at(n)
			break
	changed(true)
	_fill_checklist.call_deferred()


func _update_check_info() -> void:
	var p := CampaignOps.session_progress(doc)
	_check_info.text = tr("%d of %d done") % [p["checklist_done"], p["checklist"]] if int(p["checklist"]) > 0 else ""


func _add_check() -> void:
	if CampaignOps.checklist_add(doc, _check_add.text):
		_check_add.clear()
		changed(true)
		_fill_checklist()
	_check_add.grab_focus()

# ---------------------------------------------------------------- notes

func _fill_notes() -> void:
	UI.clear(_notes_box)
	_notes_box.add_child(CampaignUi.note_list(Notes.notes_for_session(str(doc["id"])),
		tr("No notes for this session yet. Notes also appear in the Notes view and are synced along.")))


func _new_note() -> void:
	UI.prompt(self, tr("New note"), tr("Note title"), tr("Notes %s") % CampaignOps.session_label(doc), func(title: String) -> void:
		var n := Notes.create_note(str(doc["campaign_id"]), title, {"type": "session", "session": doc["id"]})
		CampaignUi.open_note(str(n["id"])))

# ---------------------------------------------------------------- session log (wave 7, journal/ module)
# BEGIN journal integration — owned by the journal agent (journal/README.md). Keep minimal.

## "Session log" card: the reusable SessionLogPanel for this session (view / add / edit entries,
## "Previously on …") and the end-of-session summary editor (generate, edit, save as note).
func _add_journal_card(body: VBoxContainer) -> void:
	var log_panel := SessionLogPanel.new()
	log_panel.setup({"campaign_id": str(doc["campaign_id"]), "session_id": str(doc["id"]),
		"show_title": false, "show_summary": false, "list_height": 220})
	var summary := SessionSummaryEditor.new()
	summary.setup(str(doc["campaign_id"]), str(doc["id"]), 220)
	var fold := UI.fold(tr("Summary for next time"), UI.margin(summary, 0, 0, 6), str(doc["status"]) == "done")
	_journal_card = CampaignUi.card(tr("Session log"), UI.vbox([log_panel, UI.sep(), fold], 10), [], "scroll")
	body.add_child(_journal_card)
	# journalgap (wave 8): "End session" / Finish → the summary unfolds here (animated) instead of a dialog
	_summary_fold = fold
	log_panel.summary_requested.connect(_on_session_ended)
	SessionLog.session_ended.connect(_on_session_ended)


var _summary_fold: VBoxContainer   # journalgap (wave 8)


func _on_session_ended(_cid: String, sid: String) -> void:   # journalgap (wave 8)
	if sid != str(doc.get("id", "")) or not is_instance_valid(_summary_fold):
		return
	show_tab("recap")
	if not (_summary_fold.get_meta("collapsible") as Collapsible).is_expanded():
		(_summary_fold.get_meta("header") as Button).pressed.emit()
# END journal integration
