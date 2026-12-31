class_name SessionLogPanel
extends VBoxContainer
## Reusable, self-contained session-log control (journal/ module).
##
##   var p := SessionLogPanel.new()
##   p.setup()                                   # follows the LIVE session (Play dock tab)
##   p.setup({"campaign_id": cid, "session_id": sid})   # one fixed session (session detail)
##
## opts: campaign_id, session_id (both empty = follow the live session), show_recap (default true),
##       show_summary (default true: "Summary" button opens the summary editor dialog),
##       show_title (default true: session name in the header; false = status line only),
##       list_height (logical px minimum of the entry list, default 160).
## Shows: status header, "Previously on…" recap (fold), quick tags + input for manual entries,
## a filter and the entries (newest first; double-click edits, right-click menu, eye button =
## GM-only toggle). Everything is persisted through the SessionLog autoload.
## journalgap (wave 8): header button "End session …" (ends the log, optionally marks the session
## completed, then opens the summary), menu "Pause / Resume logging", "HP events …" (JournalHpSettings).

## "End session" finished and the summary should open: a host that shows the summary itself (the session
## page's "Summary for next time" fold) connects this; without a connection the panel opens a dialog.
signal summary_requested(campaign_id: String, session_id: String)

var campaign_id := ""
var session_id := ""
var follow_live := true

var _opts: Dictionary = {}
var _kind := "note"
var _gm_only := false
var _filter := ""
var _built := false
var _refresh_queued := false

var _dot: TextureRect
var _title: Label
var _sub: Label
var _actions: HBoxContainer
var _recap_holder: VBoxContainer
var _compose: VBoxContainer
var _chips: Dictionary = {}          # kind -> Button
var _input: LineEdit
var _gm_btn: Button
var _filter_opt: OptionButton
var _count: Label
var _tree: Tree
var _empty: Label
var _idle: Control
var _body: VBoxContainer
var _stale := false                  # the log changed while the panel was hidden
var _listed: Array = []              # copies of the entries the list was made from
var _listed_for := ""                # "session/filter" of the list


## Call before adding the panel to the tree (later calls switch the session, not the layout).
func setup(opts: Dictionary = {}) -> void:
	_opts = opts
	campaign_id = str(opts.get("campaign_id", ""))
	session_id = str(opts.get("session_id", ""))
	follow_live = session_id.is_empty()
	if _built:
		_resolve_session()
		_refresh_all()


func _ready() -> void:
	add_theme_constant_override("separation", UI.s(8))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_build()
	_built = true
	SessionLog.live_changed.connect(_on_live_changed)
	SessionLog.log_changed.connect(_on_log_changed)
	Campaigns.changed.connect(_on_campaigns_changed)
	visibility_changed.connect(func() -> void:
		if _stale and is_visible_in_tree():
			_deferred_refresh())
	_resolve_session()
	_refresh_all()

# ================================================================ build

func _build() -> void:
	_dot = UI.icon_rect("circle", 12, AppTheme.FAINT)
	_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_title = UI.h3("")
	_title.clip_text = true
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sub = UI.muted("")
	_sub.clip_text = true
	_sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var show_title := bool(_opts.get("show_title", true))
	_title.visible = show_title
	var titles: Control = UI.vbox([UI.hbox([_dot, _title], 6), _sub], 0) if show_title else UI.hbox([_dot, _sub], 6)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_actions = UI.hbox([], 4)
	_actions.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(UI.hbox([titles, _actions], 6))

	_idle = UI.empty_state("scroll", tr("No session is running"),
		tr("The log starts by itself when you start a session or a scene. Door, combat, encounter and scene events are written automatically; add your own notes any time."))
	_idle.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_idle)

	_body = UI.vbox([], 8)
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_body)
	DropVeil.over(_body, {"takes": func(data: Variant) -> bool: return not tab_drop(data).is_empty(), "plan": func(_at: Vector2, data: Variant) -> Dictionary:
		var p := tab_drop(data)
		p["rect"] = Rect2(Vector2.ZERO, _body.size)
		return p})

	_recap_holder = UI.vbox([], 0)
	_body.add_child(_recap_holder)

	# ---- compose: quick tags + input
	var tags := UI.flow([], 4)
	for k: String in JournalKinds.QUICK_TAGS:
		var chip := UI.chip(JournalKinds.label(k), k == _kind, _on_chip.bind(k))
		chip.icon = UI.icon(JournalKinds.icon(k), 14)
		chip.tooltip_text = tr("Tag the next entry as “%s”") % JournalKinds.label(k)
		_chips[k] = chip
		tags.add_child(chip)
	_input = UI.line_edit(tr("What happened?"))
	_input.tooltip_text = tr("Press Enter to add the entry")
	_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input.text_submitted.connect(func(_t: String) -> void:
		if not LinkSlash.of(_input).is_open():
			_add_manual())
	_input.placeholder_text = tr("What happened? / puts in a link")
	LinkSlash.attach(_input, func() -> String: return campaign_id)
	_gm_btn = UI.icon_button("eye", tr("Visible in player recaps — click to make the entry GM only"), _toggle_gm)
	_gm_btn.toggle_mode = true
	var add := UI.icon_button("plus", tr("Add the entry to the session log (Enter)"), _add_manual)
	_compose = UI.vbox([tags, UI.hbox([_input, _gm_btn, add], 6)], 6)
	_body.add_child(_compose)

	# ---- filter + list
	var pairs: Array = []
	for f: Array in JournalKinds.FILTERS:
		pairs.append([I18n.t(str(f[0])), f[1]])
	_filter_opt = UI.option(pairs, "", func(v: Variant) -> void:
		_filter = str(v)
		_fill_tree())
	_filter_opt.tooltip_text = tr("Show only entries of one kind")
	_count = UI.muted("")
	_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_body.add_child(UI.hbox([_filter_opt, _count], 8))

	_tree = Tree.new()
	_tree.columns = 2
	_tree.hide_root = true
	_tree.select_mode = Tree.SELECT_ROW
	_tree.allow_rmb_select = true
	_tree.set_column_expand(0, false)
	_tree.set_column_custom_minimum_width(0, UI.s(64))
	_tree.set_column_expand(1, true)
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.custom_minimum_size.y = UI.s(float(_opts.get("list_height", 160.0)))
	_tree.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_tree.item_activated.connect(_edit_selected)
	_tree.item_edited.connect(_on_item_edited)
	_tree.item_mouse_selected.connect(_on_item_mouse)
	_tree.button_clicked.connect(_on_tree_button)
	_tree.gui_input.connect(_on_tree_key)
	_body.add_child(SoftEdge.wrap(_tree))
	_empty = UI.muted(tr("No entries yet. Pick a tag, type what happened and press Enter."), true)
	_body.add_child(_empty)

# ================================================================ state

func _resolve_session() -> void:
	if follow_live:
		# live, else a paused session (so "Resume logging" / "End session" stay at hand after Play left the
		# scene); a session the panel showed and the GM just ended stays shown (summary at hand). A new
		# panel with nothing live or paused is idle.
		var l := SessionLog.live()
		if l.is_empty():
			l = SessionLog.paused_session()
		if l.is_empty() and _has_session() and SessionLog.log_state(campaign_id, session_id) == "ended" \
				and SessionLog.recent_session().get("session_id", "") == session_id:
			return
		campaign_id = str(l.get("campaign_id", ""))
		session_id = str(l.get("session_id", ""))


func _has_session() -> bool:
	return not session_id.is_empty() and not Campaigns.get_session(campaign_id, session_id).is_empty()


func _refresh_all() -> void:
	if not _built:
		return
	var has := _has_session()
	_idle.visible = not has
	_body.visible = has
	_refresh_header()
	_fill_recap()
	_fill_tree()


func _refresh_header() -> void:
	UI.clear(_actions)
	if not _has_session():
		_title.text = tr("Session log")
		_sub.text = tr("Not running")
		_dot.texture = UI.icon("circle", 12, AppTheme.FAINT)
		return
	var s := Campaigns.get_session(campaign_id, session_id)
	_title.text = CampaignOps.session_label(s)
	_title.tooltip_text = _title.text
	var live: bool = SessionLog.is_live() and SessionLog.live().get("session_id", "") == session_id
	var paused := not live and SessionLog.is_paused(session_id)
	var state := SessionLog.log_state(campaign_id, session_id)
	_dot.texture = UI.icon("circle-dot" if live else ("circle-pause" if paused else ("circle-stop" if state == "ended" else "circle")), 12,
		AppTheme.DANGER if live else (AppTheme.WARNING if paused else AppTheme.FAINT))
	var mins := JournalStore.played_minutes(SessionLog.get_log(campaign_id, session_id))
	var parts := PackedStringArray()
	if live:
		parts.append(tr("Live – events are logged automatically"))
	elif paused and SessionLog.pause_reason(session_id) == "gm":
		parts.append(tr("Paused – nothing is logged"))
	elif paused or state == "paused":
		parts.append(tr("Paused until you play on"))
	elif state == "ended":
		parts.append(tr("Session ended"))
	else:
		parts.append(tr("Not live"))
	if mins > 0:
		parts.append(tr("played %s") % JournalSummary.duration(mins))
	_sub.text = " · ".join(parts)
	_sub.tooltip_text = _sub.text + ("\n" + tr("Logging continues by itself when you start a scene of this session again.") if paused and SessionLog.pause_reason(session_id) != "gm" else "")
	if live or state == "paused":
		_actions.add_child(UI.icon_button("circle-stop", tr("End session … (the log stops and the summary opens)"), _confirm_end))
	if bool(_opts.get("show_summary", true)):
		_actions.add_child(UI.icon_button("file-text", tr("End-of-session summary: generate, edit, save as note"), _open_summary))
	_actions.add_child(UI.icon_button("ellipsis", tr("More actions"), _menu))


func _fill_recap() -> void:
	UI.clear(_recap_holder)
	if not bool(_opts.get("show_recap", true)) or not _has_session():
		return
	var prev := SessionLog.previously_on(campaign_id, session_id)
	if prev.is_empty():
		return
	var box := UI.vbox([], 6)
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.scroll_active = false
	rt.selection_enabled = true
	rt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	rt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var text := str(prev.get("text", ""))
	if not str(prev.get("next_time", "")).is_empty():
		text += ("\n\n" if not text.is_empty() else "") + "**" + tr("Notes for next time") + "**\n" + str(prev["next_time"])
	rt.text = Markdown.to_bbcode(text)
	AppLinks.wire(rt, self)
	box.add_child(UI.muted(CampaignOps.session_label(prev["session"]), false))
	box.add_child(rt)
	var panel := UI.panel(UI.margin(box, 0, 10, 8), "Inset")
	# open while the new session has barely started, folded afterwards
	var fresh := _real_entries() < 3
	_recap_holder.add_child(UI.fold(tr("Previously on …"), panel, fresh))


func _real_entries() -> int:
	var n := 0
	for e: Dictionary in SessionLog.entries(campaign_id, session_id):
		if JournalKinds.group(str(e["kind"])) != "system":
			n += 1
	return n


func _fill_tree() -> void:
	if not _built:
		return
	_listed = []
	_listed_for = ""
	_tree.clear()
	_tree.create_item()
	if not _has_session():
		return
	_add_rows(SessionLog.entries(campaign_id, session_id), 0)


## The log changed: new entries are added to the list; it is built anew only when an entry it shows changed or went
## (and not at all when the entries are the same, e.g. while the summary is typed).
func _update_tree() -> void:
	if not _has_session() or _tree.get_root() == null or _listed_for != "%s/%s" % [session_id, _filter]:
		_fill_tree()
		return
	var all: Array = SessionLog.entries(campaign_id, session_id)
	var n := _listed.size()
	if all.size() < n or all.slice(0, n) != _listed:
		_fill_tree()
	elif all.size() > n:
		_add_rows(all, n)


## Rows of the entries from `from` on; the newest is on top.
func _add_rows(all: Array, from: int) -> void:
	var root := _tree.get_root()
	var place := 0
	for i in range(all.size() - 1, from - 1, -1):
		var e: Dictionary = all[i]
		var g := JournalKinds.group(str(e["kind"]))
		if not _filter.is_empty() and g != _filter:
			continue
		var it := _tree.create_item(root, place if from > 0 else -1)
		place += 1
		it.set_metadata(0, str(e["id"]))
		it.set_text(0, JournalStore.clock(e))
		it.set_custom_color(0, AppTheme.FAINT)
		it.set_text(1, _row_text(Markdown.plain_inline(str(e["text"]))))
		# journalgap-fix: long entries wrap instead of being cut off before their numbers ("… (5/2…") in the
		# 340-px Play dock; the full text also leads the tooltip
		it.set_autowrap_mode(1, TextServer.AUTOWRAP_WORD_SMART)
		it.set_icon(1, UI.icon(JournalKinds.icon(str(e["kind"])), 16, _group_color(g)))
		if g == "system" or g == "dice":
			it.set_custom_color(1, AppTheme.MUTED)
		var tip := PackedStringArray([Markdown.plain_inline(str(e["text"])), JournalKinds.label(str(e["kind"]))])
		if not str(e.get("game_time", "")).is_empty():
			tip.append(tr("In-game: %s") % str(e["game_time"]))
			var game: Variant = e.get("game", {})
			var day_text := str((game as Dictionary).get("day_text", "")) if game is Dictionary else ""
			if not day_text.is_empty():
				tip.append(day_text)   # calendar-fix request: CampaignCalendar.stamp().day_text ("Day 3 …")
		if bool(e.get("gm_only", false)):
			tip.append(tr("GM only"))
		it.set_tooltip_text(1, tip[0] + "\n" + " · ".join(tip.slice(1)))
		it.set_tooltip_text(0, str(e["time"]).replace("T", " "))
		var gm := bool(e.get("gm_only", false))
		if e.has("fight"):
			it.add_button(1, UI.icon("chart-column", 15, AppTheme.TEXT), 1, false, tr("Evaluation of the fight"))
		it.add_button(1, UI.icon("eye-off" if gm else "eye", 15, AppTheme.WARNING if gm else AppTheme.FAINT), 0, false,
			tr("GM only – click to show it in player recaps") if gm else tr("Visible in player recaps – click to make it GM only"))
	_listed.append_array(all.slice(from).map(func(e: Dictionary) -> Dictionary: return e.duplicate(true)))
	_listed_for = "%s/%s" % [session_id, _filter]
	var shown := root.get_child_count()
	_count.text = (tr("%d entry") if shown == 1 else tr("%d entries")) % shown
	_empty.visible = all.is_empty()
	_empty.text = tr("No entries yet. Pick a tag, type what happened and press Enter.")
	_tree.visible = not all.is_empty()


## Row text of an entry: a short closing "(…)" group — the HP numbers "(5/27 HP)" — is kept on one line
## when the row wraps (no-break spaces, display only; editing uses the stored text).
static func _row_text(text: String) -> String:
	var open := text.rfind("(")
	if not text.ends_with(")") or open < 1 or text.length() - open > 16:
		return text
	return text.substr(0, open) + text.substr(open).replace(" ", "\u00a0")


static func _group_color(g: String) -> Color:
	match g:
		"combat":
			return AppTheme.DANGER
		"loot":
			return AppTheme.ACCENT
		"npc", "decision":
			return AppTheme.INFO
		"quest":
			return AppTheme.WARNING
		"place", "time":
			return AppTheme.SUCCESS
		"system", "dice":
			return AppTheme.FAINT
	return AppTheme.MUTED

# ================================================================ actions

func _on_chip(on: bool, kind: String) -> void:
	if on:
		_kind = kind
	elif _kind == kind:
		_kind = "note"
	for k: String in _chips:
		(_chips[k] as Button).set_pressed_no_signal(k == _kind)
	var hints := {
		"note": "What happened?",
		"decision": "What did the players decide?",
		"npc": "Whom did they meet?",
		"loot": "What did they find?",
		"quest": "Which quest or lead?",
		"rule": "Which ruling did you make?",
	}
	_input.placeholder_text = tr(str(hints.get(_kind, hints["note"])))
	_input.grab_focus()


func _toggle_gm() -> void:
	_gm_only = _gm_btn.button_pressed
	_gm_btn.icon = UI.icon("eye-off" if _gm_only else "eye", 18, AppTheme.WARNING if _gm_only else Color.WHITE)
	_gm_btn.tooltip_text = tr("GM only – hidden from player recaps") if _gm_only else tr("Visible in player recaps — click to make the entry GM only")


## Dropped on the log or on its tab: a generator result, an entry or a creature becomes a line of the log.
func tab_drop(data: Variant) -> Dictionary:
	var md := DragData.markdown(data)
	if md.is_empty():
		return {}
	if not _has_session():
		return {"ok": false, "text": I18n.t("No session is running"), "run": Callable()}
	if DragData.type_of(data) == "dmc_gen":
		md = GenEngine.one_line(data["result"])
	return {"ok": true, "text": I18n.t("Into the log"), "run": func() -> void:
		add_manual(md, "loot" if DragData.type_of(data) == "dmc_gen" and str(data["result"].get("kind", "")) == "treasure" else "note")
		App.toast(I18n.t("Written into the log."), "success")}


## Add the typed entry (public for scripted use / tests). Returns the entry ({} if nothing added).
func add_manual(text: String, kind: String = "", gm_only: bool = false) -> Dictionary:
	if not _has_session() or text.strip_edges().is_empty():
		return {}
	var k := kind if not kind.is_empty() else _kind
	var t := text.strip_edges()
	# quick tags with a pattern ("Loot: %s") prefix the typed text unless it already says so
	if k != "note" and JournalKinds.is_known(k) and str(JournalKinds.info(k)["text"]).count("%s") == 1:
		t = JournalKinds.text_for(k, [t])
	return SessionLog.add_to(campaign_id, session_id, k, t, {"gm_only": gm_only, "auto": false})


func _add_manual() -> void:
	if add_manual(LinkSlash.of(_input).markdown_of(_input.text), _kind, _gm_only).is_empty():
		return
	_input.clear()
	LinkSlash.of(_input).forget()
	_input.grab_focus()


func _selected_id() -> String:
	var it := _tree.get_selected()
	return str(it.get_metadata(0)) if it != null else ""


func _entry(id: String) -> Dictionary:
	return JournalStore.find_entry(SessionLog.get_log(campaign_id, session_id), id)


## A small window: the text with plain names, "/" adds links (a spell that was cast, for example), Enter saves.
func _edit_selected() -> void:
	var id := _selected_id()
	var e := _entry(id)
	if e.is_empty():
		return
	var md := str(e["text"])
	var line := UI.line_edit(tr("What happened? / puts in a link"), Markdown.plain_inline(md))
	line.custom_minimum_size.x = UI.s(480)
	var slash := LinkSlash.attach(line, func() -> String: return campaign_id)
	slash.remember_links(md)
	var save := func() -> void:
		var t := slash.markdown_of(line.text).strip_edges()
		if not t.is_empty():
			SessionLog.update_entry(campaign_id, session_id, id, {"text": t})
	var d := UI.dialog(self, tr("Edit text"), UI.vbox([line, UI.muted(tr("Type / to link a character, a spell, a creature …"), true)], 8), save, tr("Save"), 520)
	line.text_submitted.connect(func(_t: String) -> void:
		if not slash.is_open():
			save.call()
			d.queue_free())
	line.call_deferred("grab_focus")


func _on_item_edited() -> void:
	var it := _tree.get_edited()
	if it == null:
		return
	it.set_editable(1, false)
	var id := str(it.get_metadata(0))
	if not it.get_text(1).strip_edges().is_empty():
		SessionLog.update_entry(campaign_id, session_id, id, {"text": it.get_text(1).replace("\u00a0", " ")})
	else:
		it.set_text(1, _row_text(str(_entry(id).get("text", ""))))


func _on_tree_button(item: TreeItem, _column: int, button: int, _mouse: int) -> void:
	var id := str(item.get_metadata(0))
	var e := _entry(id)
	if button == 1:
		PlayFightReport.open(self, e.get("fight", {}))
		return
	if not e.is_empty():
		SessionLog.update_entry(campaign_id, session_id, id, {"gm_only": not bool(e.get("gm_only", false))})


func _on_item_mouse(_pos: Vector2, button: int) -> void:
	if button == MOUSE_BUTTON_RIGHT:
		_entry_menu(_selected_id())


func _on_tree_key(ev: InputEvent) -> void:
	var k := ev as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	if k.keycode == KEY_BACKSPACE or k.keycode == KEY_DELETE:
		var id := _selected_id()
		if not id.is_empty():
			_confirm_delete(id)
			_tree.accept_event()


func _entry_menu(id: String) -> void:
	var e := _entry(id)
	if e.is_empty():
		return
	var gm := bool(e.get("gm_only", false))
	var items: Array = []
	if e.has("fight"):
		items.append([tr("Evaluation of the fight"), "chart-column", func() -> void: PlayFightReport.open(self, e["fight"])])
	for l: Array in links_in(str(e["text"])):           # what the entry links to: its window
		items.append([str(l[0]), AppLinks.kind_icon(str(AppLinks.parse(str(l[1])).get("kind", ""))), AppLinks.show.bind(self, str(l[1]))])
	if not items.is_empty():
		items.append(null)
	items.append_array([
		[tr("Edit text"), "pencil", _edit_selected],
		[tr("Show in player recaps") if gm else tr("Make GM only"), "eye" if gm else "eye-off",
			func() -> void: SessionLog.update_entry(campaign_id, session_id, id, {"gm_only": not gm})],
		null,
	])
	for k: String in JournalKinds.QUICK_TAGS:
		if k != str(e["kind"]):
			items.append([tr("Tag as “%s”") % JournalKinds.label(k), JournalKinds.icon(k),
				func() -> void: SessionLog.update_entry(campaign_id, session_id, id, {"kind": k})])
	items.append(null)
	items.append([tr("Delete entry"), "trash-2", _confirm_delete.bind(id)])
	UI.context_menu(self, items)


## [[shown text, href], …] of the links of the app in a Markdown text.
static func links_in(md: String) -> Array:
	var out: Array = []
	var re := RegEx.create_from_string("\\[([^\\]]+)\\]\\((dmc:[^)\\s]+)\\)")
	for m in re.search_all(md):
		out.append([m.get_string(1), m.get_string(2)])
	return out


func _confirm_delete(id: String) -> void:
	var e := _entry(id)
	if e.is_empty():
		return
	UI.confirm(self, tr("Delete entry"), tr("Delete “%s” from the session log?") % Markdown.plain_inline(str(e["text"])),
		func() -> void: SessionLog.remove_entry(campaign_id, session_id, id), tr("Delete"))


func _menu() -> void:
	var items: Array = [
		[tr("Export log as Markdown …"), "download", _export],
		[tr("Copy log to clipboard"), "copy", func() -> void:
			DisplayServer.clipboard_set(SessionLog.export_markdown(campaign_id, session_id))
			App.toast(tr("Session log copied."), "success")],
	]
	var live: bool = SessionLog.is_live() and SessionLog.live().get("session_id", "") == session_id
	var state := SessionLog.log_state(campaign_id, session_id)
	items.append(null)
	if live:
		items.append([tr("Pause logging"), "pause", func() -> void: SessionLog.pause("gm")])
	elif state == "paused":
		items.append([tr("Resume logging"), "circle-play", func() -> void: SessionLog.resume(campaign_id, session_id)])
	else:
		items.append([tr("Log live now"), "circle-play", func() -> void: SessionLog.start(campaign_id, session_id)])
	if live or state == "paused":
		items.append([tr("End session …"), "circle-stop", _confirm_end])
	items.append([tr("HP events …"), "heart-pulse", _open_hp_settings])
	items.append(null)
	items.append([tr("Clear log …"), "trash-2", _confirm_clear])
	UI.context_menu(self, items)


func _confirm_clear() -> void:
	UI.confirm(self, tr("Clear log"), tr("Delete all entries of this session log? The summary text stays."),
		func() -> void: SessionLog.clear_log(campaign_id, session_id), tr("Clear"))


func _export() -> void:
	var s := Campaigns.get_session(campaign_id, session_id)
	var md := SessionLog.export_markdown(campaign_id, session_id)
	UI.pick_file(self, func(path: String) -> void:
		var p := path if path.get_extension().to_lower() == "md" else path + ".md"
		if Store.write_text(p, md, false):
			App.toast(tr("Exported to %s") % p.get_file(), "success")
		else:
			App.toast(tr("Could not write %s") % p, "error"),
		"save", ["*.md;Markdown"], tr("Export session log"), JournalSummary.export_name(s, "log"))


## "End session …": confirm (optionally marking the session completed), end the log, open the summary.
func _confirm_end() -> void:
	var s := Campaigns.get_session(campaign_id, session_id)
	if s.is_empty():
		return
	UI.dialog(self, tr("End session?"), end_dialog_content(), func() -> void:
		end_session(_end_check != null and is_instance_valid(_end_check) and _end_check.button_pressed), tr("End session"), 460)


var _end_check: CheckBox


## Content of the "End session?" dialog (public so screenshots can show it inside the view).
func end_dialog_content() -> Control:
	var s := Campaigns.get_session(campaign_id, session_id)
	var box := UI.vbox([UI.muted(tr("The session log stops and writes “Session ended”. The summary opens so you can note what happened. Starting the session again later continues the same log."), true)], 10)
	_end_check = null
	if str(s.get("status", "")) != "done":
		_end_check = UI.check(tr("Also mark the session as completed"), true)
		box.add_child(_end_check)
	box.custom_minimum_size.x = UI.s(420)
	return box


## Ends the shown session (SessionLog.end), marks it completed when asked (CampaignOps.finish_session)
## and opens the summary editor. Returns false if there was nothing to end (public for tests / scripts).
func end_session(mark_completed: bool = false, open_summary: bool = true) -> bool:
	var s := Campaigns.get_session(campaign_id, session_id)
	if s.is_empty():
		return false
	var ended := SessionLog.end(campaign_id, session_id)
	if mark_completed and str(s.get("status", "")) != "done":
		CampaignOps.finish_session(s)
		ended = true
	if ended and open_summary and is_inside_tree():
		if summary_requested.get_connections().is_empty():
			# ids bound now: a live-following panel may switch sessions before the dialog opens
			_open_summary.call_deferred(campaign_id, session_id)
		else:
			summary_requested.emit(campaign_id, session_id)
	return ended


func _open_hp_settings() -> void:
	var ctl := JournalHpSettings.new()
	ctl.setup(campaign_id)
	ctl.custom_minimum_size.x = UI.s(460)
	var camp := str(Campaigns.get_campaign(campaign_id).get("name", ""))
	UI.dialog(self, (tr("HP events – %s") % camp) if not camp.is_empty() else tr("HP events"), ctl, Callable(), tr("Close"), 500)


func _open_summary(cid: String = "", sid: String = "") -> void:
	var c := cid if not sid.is_empty() else campaign_id
	var s := sid if not sid.is_empty() else session_id
	if Campaigns.get_session(c, s).is_empty() or not is_inside_tree():
		return
	var ed := SessionSummaryEditor.new()
	ed.setup(c, s, 380)
	ed.custom_minimum_size = UI.sv(680, 460)
	UI.dialog(self, tr("Summary – %s") % CampaignOps.session_label(Campaigns.get_session(c, s)), ed, Callable(), tr("Close"), 720, 560)

# ================================================================ signals

func _on_live_changed() -> void:
	if follow_live:
		_resolve_session()
		_refresh_all()
	else:
		_refresh_header()


func _on_log_changed(sid: String) -> void:
	if sid != session_id or _refresh_queued:
		return
	_refresh_queued = true
	_deferred_refresh.call_deferred()


func _deferred_refresh() -> void:
	_refresh_queued = false
	if not is_visible_in_tree():
		_stale = true                    # caught up when the tab is shown
		return
	_stale = false
	if _tree.get_edited() != null and _tree.has_focus():
		return
	_refresh_header()
	_update_tree()


func _on_campaigns_changed(kind: String, id: String) -> void:
	if kind == "session" and id == session_id:
		_refresh_header()
