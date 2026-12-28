class_name CampaignView
extends Control
## View "campaigns": three-level planning workspace.
##   left:  tree of campaigns → sessions → scenes (search, drag & drop, context menus)
##   right: detail panel of the selected campaign / session / scene
##
## The detail panels edit the cached `Campaigns` documents in place and report through
## `touch()`; the view autosaves them with a debounce, keeps the tree in step and feeds external
## changes (Campaigns / Notes / Library signals) back into the open panel without stealing focus.
##
## open(args): {campaign_id, session_id, scene_id} (any subset; a scene id alone is enough).

const SAVE_DELAY := 0.7
const REFRESH_DELAY := 0.06
const RETRY_DELAY := 1.0
const SETTING_SELECTION := "campaigns_selection"
const SETTING_HIDE_DONE := "campaigns_hide_done"

## Tab of the scene panel that was open last (kept while switching between scenes).
var scene_tab := 0
## Last open tab of the campaign / session page (kind -> tab key).
var page_tabs := {"campaign": "overview", "session": "overview"}

var _tree: CampaignTree
var _search: LineEdit
var _hide_done: Button
var _tree_hint: Label
var _host: Control
var _panel: CampaignDetailBase
var _sel: Dictionary = {}                # {kind, campaign_id, session_id, scene_id} ({} = nothing)
var _dirty: Dictionary = {}              # "kind:id" -> [kind, doc]
var _own := 0                            # > 0 while the view itself writes (suppresses panel sync)
var _need_tree := false
var _need_panel := false
var _restored := false
var _save_timer: Timer
var _refresh_timer: Timer
var _retry_timer: Timer
var _search_timer: Timer


func _ready() -> void:
	_build()
	Campaigns.changed.connect(_on_campaigns_changed)
	Wiki.bus().changed.connect(func(_wid: String) -> void: _queue_refresh(true, _own == 0))
	Notes.changed.connect(_on_notes_changed)
	Library.item_changed.connect(_on_library_item_changed)
	if Library.has_signal("loaded"):
		Library.connect("loaded", _on_library_bulk)
	if Library.has_signal("changed"):
		Library.connect("changed", _on_library_bulk)
	visibility_changed.connect(_on_visibility_changed)
	WorldContext.bus().changed.connect(_on_context_changed)
	_tree.only_campaign = WorldContext.campaign_id()
	_tree.rebuild()
	_restore_selection()
	_update_tree_hint()


func _exit_tree() -> void:
	flush()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if _save_timer != null:
			flush_editors()
			flush()

# ================================================================ build

func _build() -> void:
	_save_timer = _timer(SAVE_DELAY, flush)
	_refresh_timer = _timer(REFRESH_DELAY, _do_refresh)
	_retry_timer = _timer(RETRY_DELAY, func() -> void: _queue_refresh(false, true))
	_search_timer = _timer(0.15, _apply_filter)

	_search = UI.search_box(tr("Sessions, scenes …"), func(_t: String) -> void: _search_timer.start())
	_hide_done = UI.icon_button("eye-off", tr("Hide completed sessions and played scenes"), Callable(), 16)
	_hide_done.toggle_mode = true
	_hide_done.theme_type_variation = "Tool"
	_hide_done.button_pressed = bool(App.get_setting(SETTING_HIDE_DONE, false))
	_hide_done.toggled.connect(func(on: bool) -> void:
		App.set_setting(SETTING_HIDE_DONE, on)
		_apply_filter())

	_tree = CampaignTree.new()
	_tree.single = true
	_tree.hide_done = _hide_done.button_pressed
	_tree.item_selected.connect(_on_tree_selected)
	_tree.item_mouse_selected.connect(func(_pos: Vector2, button: int) -> void:
		if button == MOUSE_BUTTON_RIGHT:
			show_menu(_tree.selected_meta()))
	_tree.item_activated.connect(_on_tree_activated)
	_tree.item_dropped.connect(_on_tree_dropped)
	_tree.add_requested.connect(_on_tree_add)
	_tree.gui_input.connect(_on_tree_input)

	_tree_hint = UI.muted("", true)
	_tree_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_tree_hint.visible = false

	var add := UI.button(tr("Session"), "plus", func() -> void:
		var cid := WorldContext.campaign_id()
		if not cid.is_empty():
			new_session(cid), "", tr("Plan the next session of this campaign"))
	add.name = "NewSession"
	var head := UI.hbox([UI.h3(tr("Sessions & scenes")), UI.spacer(), add], 8)
	var left := UI.vbox([head, UI.hbox([_search, _hide_done], 6), SoftEdge.wrap(_tree), _tree_hint], 10)
	var left_panel := UI.panel(UI.margin(left, 0, 12, 14), "Sidebar")
	left_panel.custom_minimum_size.x = UI.s(240)

	_host = Control.new()
	_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_host.custom_minimum_size.x = UI.s(580)
	_host.clip_contents = true

	add_child(UI.full_rect(UI.hsplit(left_panel, _host, 330)))


func _timer(wait: float, on_timeout: Callable) -> Timer:
	var t := Timer.new()
	t.one_shot = true
	t.wait_time = wait
	t.timeout.connect(on_timeout)
	add_child(t)
	return t

# ================================================================ navigation / selection

## Views contract: {campaign_id, session_id, scene_id}. Without ids the last selection is kept.
func open(args: Dictionary) -> void:
	var scene_id := str(args.get("scene_id", ""))
	var session_id := str(args.get("session_id", ""))
	var campaign_id := str(args.get("campaign_id", ""))
	if not scene_id.is_empty():
		var sc := Campaigns.find_scene(scene_id)
		if not sc.is_empty():
			select_scene(sc)
			return
	if not session_id.is_empty():
		var s := _find_session(campaign_id, session_id)
		if not s.is_empty():
			select_session(str(s["campaign_id"]), session_id)
			_open_tab(args)
			return
	if not campaign_id.is_empty() and not Campaigns.get_campaign(campaign_id).is_empty():
		select_campaign(campaign_id)
		_open_tab(args)
		return
	var world_id := str(args.get("world_id", ""))
	if not world_id.is_empty() and select_world(world_id):
		return
	if _sel.is_empty() or _doc_for(_sel).is_empty() or str(_sel.get("campaign_id", "")) != WorldContext.campaign_id():
		_restore_selection()


## open({…, tab = "<tab key>"}): overview | sessions | atlas (+ place_id, region_id, map_id, add_map) | party | calendar | notes | settings (campaign page),
## overview | scenes | prep | recap | notes (session page).
func _open_tab(args: Dictionary) -> void:
	if args.has("tab") and _panel != null:
		_panel.show_tab(str(args["tab"]))
		if args.has("place_id") and _panel is CampaignDetailPanel:
			(_panel as CampaignDetailPanel).atlas.show_place(str(args["place_id"]))
		if args.has("region_id") and _panel is CampaignDetailPanel:
			(_panel as CampaignDetailPanel).atlas.show_region(str(args["region_id"]))
		if args.has("map_id") and _panel is CampaignDetailPanel:
			(_panel as CampaignDetailPanel).atlas.show_map(str(args["map_id"]))
		if bool(args.get("add_map", false)) and _panel is CampaignDetailPanel:
			(_panel as CampaignDetailPanel).atlas.add_map_dialog()
		if bool(args.get("setup", false)):
			for p in _panel.find_children("*", "CalendarPanel", true, false):
				(p as CalendarPanel).open_setup()


## integrate (wave 9, notesimg request): pictures dropped from Finder onto a note editor of the detail page (scene
## note, session summary) are stored next to that note and inserted at the drop point. Anything else → library.
func handle_files_dropped(files: PackedStringArray) -> bool:
	var pos := get_global_mouse_position()
	for c in find_children("*", "Control", true, false):
		if c is MarkdownEditor:
			var ed := c as MarkdownEditor
			if ed.is_visible_in_tree() and ed.get_global_rect().has_point(pos) and ed.drop_files(files, pos):
				return true
	return false


## Metadata of the current selection: {kind, campaign_id, session_id, scene_id} ({} = nothing).
func selection() -> Dictionary:
	return _sel.duplicate()


## The open detail panel (null while an empty state is shown).
func detail_panel() -> CampaignDetailBase:
	return _panel


func tree() -> CampaignTree:
	return _tree


static func meta_for(kind: String, doc: Dictionary) -> Dictionary:
	match kind:
		"world":
			return {"kind": "world", "world_id": str(doc.get("id", "")), "campaign_id": "", "session_id": "", "scene_id": ""}
		"campaign":
			return {"kind": "campaign", "campaign_id": str(doc.get("id", "")), "session_id": "", "scene_id": ""}
		"session":
			return {"kind": "session", "campaign_id": str(doc.get("campaign_id", "")), "session_id": str(doc.get("id", "")), "scene_id": ""}
		"scene":
			return {"kind": "scene", "campaign_id": str(doc.get("campaign_id", "")), "session_id": str(doc.get("session_id", "")), "scene_id": str(doc.get("id", ""))}
	return {}


## Worlds have their own view (December 2026): a world asked for here opens there.
func select_world(world_id: String) -> bool:
	if Wiki.get_world(world_id).is_empty():
		return false
	App.navigate.call_deferred("world", {"world_id": world_id})
	return true


func select_campaign(campaign_id: String) -> bool:
	return _select(meta_for("campaign", Campaigns.get_campaign(campaign_id)))


func select_session(campaign_id: String, session_id: String) -> bool:
	return _select(meta_for("session", Campaigns.get_session(campaign_id, session_id)))


func select_scene(scene: Dictionary) -> bool:
	return _select(meta_for("scene", scene))


func _find_session(campaign_id: String, session_id: String) -> Dictionary:
	if not campaign_id.is_empty():
		return Campaigns.get_session(campaign_id, session_id)
	for c in Campaigns.list_campaigns():
		var s := Campaigns.get_session(str(c["id"]), session_id)
		if not s.is_empty():
			return s
	return {}


func _doc_for(meta: Dictionary) -> Dictionary:
	match str(meta.get("kind", "")):
		"world":
			return Wiki.get_world(str(meta.get("world_id", "")))
		"campaign":
			return Campaigns.get_campaign(str(meta["campaign_id"]))
		"session":
			return Campaigns.get_session(str(meta["campaign_id"]), str(meta["session_id"]))
		"scene":
			return Campaigns.get_scene(str(meta["campaign_id"]), str(meta["session_id"]), str(meta["scene_id"]))
	return {}


func _select(meta: Dictionary, reveal: bool = true) -> bool:
	if str(meta.get("kind", "")) == "world":
		return select_world(str(meta.get("world_id", "")))
	var doc := _doc_for(meta)
	if doc.is_empty():
		return false
	_show_campaign(str(meta.get("campaign_id", "")))
	_sel = meta
	App.set_setting(SETTING_SELECTION, meta)
	_show_panel(str(meta["kind"]), doc)
	# when the item is hidden by the search / filter the detail still opens
	_tree.select_key(CampaignTree.meta_key(meta), reveal)
	return true


func _restore_selection() -> void:
	_restored = true
	var saved: Variant = App.get_setting(SETTING_SELECTION, {})
	# the remembered item only while it belongs to the current campaign
	if saved is Dictionary and not (saved as Dictionary).is_empty() and str((saved as Dictionary).get("campaign_id", "")) == WorldContext.campaign_id():
		var meta: Dictionary = saved
		for k in ["kind", "world_id", "campaign_id", "session_id", "scene_id"]:
			meta[k] = str(meta.get(k, ""))
		if _select(meta):
			return
		# the remembered scene / session is gone: fall back to its parents
		if select_session(meta["campaign_id"], meta["session_id"]) or select_campaign(meta["campaign_id"]):
			return
	_select_fallback()


## Select the current campaign of the current world (WorldContext), else show the welcome state (no campaign at
## all) or the empty state of the world.
func _select_fallback() -> void:
	var cid := WorldContext.campaign_id()
	if not cid.is_empty() and select_campaign(cid):
		return
	_sel = {}
	_show_campaign("")
	if Campaigns.list_campaigns().is_empty():
		_show_welcome()
	else:
		_show_world_empty()


## The tree lists the current campaign only: another one selected becomes current.
func _show_campaign(cid: String) -> void:
	if not cid.is_empty():
		WorldContext.set_campaign(cid)
	if _tree.only_campaign != cid:
		_tree.only_campaign = cid
		_tree.rebuild()
		_update_tree_hint()


func _on_context_changed() -> void:
	var cid := WorldContext.campaign_id()
	if cid != _tree.only_campaign or str(_sel.get("campaign_id", "")) != cid:
		if cid.is_empty() or not select_campaign(cid):
			_select_fallback()


## The current world has no campaign yet (others have).
func _show_world_empty() -> void:
	_clear_host()
	var wid := WorldContext.world_id()
	var name := str(Wiki.get_world(wid).get("name", ""))
	var e := UI.empty_state("scroll", tr("No campaign plays in %s yet") % name,
		tr("A campaign is the story you play with your group in this world."), tr("New campaign"), func() -> void: new_campaign(wid))
	e.name = "WorldEmpty"
	_host.add_child(UI.full_rect(e))


# ================================================================ detail host

func _clear_host() -> void:
	if _panel != null:
		flush_editors()
		flush()
		_panel = null
	_retry_timer.stop()
	UI.clear(_host)


func _show_panel(kind: String, doc: Dictionary) -> void:
	if _panel != null and is_instance_valid(_panel) and _panel.kind == kind and is_same(_panel.doc, doc):
		return
	_clear_host()
	var p: CampaignDetailBase
	match kind:
		"campaign":
			p = CampaignDetailPanel.new()
		"session":
			p = SessionDetailPanel.new()
		_:
			p = SceneDetailPanel.new()
	p.setup(self, doc)
	_panel = p
	_host.add_child(UI.full_rect(p))


func _show_welcome() -> void:
	_clear_host()
	var steps := UI.vbox([], 8)
	for def: Array in [
		["scroll", tr("1 · Campaign"), tr("The big story: name, rule system, your group and the lore of the world.")],
		["calendar", tr("2 · Session"), tr("One evening of play with a date, prep checklist and recap.")],
		["map", tr("3 · Scene"), tr("A place or an event: map, handouts, encounter, music and notes – ready to play with one click.")],
	]:
		var text := UI.vbox([UI.h3(str(def[1])), UI.muted(str(def[2]), true)], 2)
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		steps.add_child(UI.panel(UI.hbox([UI.icon_rect(str(def[0]), 22, AppTheme.ACCENT), text], 12), "Inset"))
	steps.custom_minimum_size.x = UI.s(460)
	var title := UI.h1(tr("Welcome, Game Master!"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var sub := UI.label(tr("This is where you plan your adventures on three levels."), "Muted")
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var start := UI.primary(tr("Create first campaign"), "plus", new_campaign)
	start.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var icon := UI.icon_rect("scroll", 44, AppTheme.FAINT)
	var v := UI.vbox([icon, title, sub, steps, start], 12)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	var c := CenterContainer.new()
	c.add_child(v)
	_host.add_child(UI.full_rect(c))

# ================================================================ autosave

## Called by the detail panels after `doc` was edited in place. Saves debounced (immediately for
## discrete actions) and mirrors the edit in the tree right away.
func touch(kind: String, doc: Dictionary, immediate: bool = false) -> void:
	if doc.is_empty():
		return
	_dirty["%s:%s" % [kind, doc.get("id", "")]] = [kind, doc]
	_queue_refresh(true, false)
	if immediate:
		flush()
	else:
		_save_timer.start()


## Write all pending edits now.
func flush() -> void:
	if _save_timer != null:
		_save_timer.stop()
	if _dirty.is_empty():
		return
	var pending := _dirty.values()
	_dirty.clear()
	begin_own()
	for entry: Array in pending:
		var kind: String = entry[0]
		var doc: Dictionary = entry[1]
		# only documents that are still the live cached instance (not deleted / reloaded meanwhile)
		if not is_same(_doc_for(meta_for(kind, doc)), doc):
			continue
		match kind:
			"world":
				Wiki.save_world(doc)
			"campaign":
				Campaigns.save_campaign(doc)
			"session":
				Campaigns.save_session(doc)
			"scene":
				Campaigns.save_scene(doc)
	end_own()


## True while edits wait for the autosave.
func has_pending() -> bool:
	return not _dirty.is_empty()


## Push text that still sits in a debounced Markdown editor of the open panel into its document.
func flush_editors() -> void:
	if _panel != null and is_instance_valid(_panel):
		_flush_editors_in(_panel)


func _flush_editors_in(node: Node) -> void:
	if node is MarkdownEditor:
		(node as MarkdownEditor).flush()
		return
	for c in node.get_children():
		_flush_editors_in(c)


## Bracket writes the open panel triggers itself (its controls are already up to date), so the
## resulting Campaigns / Notes signals do not rebuild what the user is working in.
func begin_own() -> void:
	_own += 1


func end_own() -> void:
	_own = maxi(0, _own - 1)

# ================================================================ refresh

func _queue_refresh(tree_too: bool, panel_too: bool) -> void:
	_need_tree = _need_tree or tree_too
	_need_panel = _need_panel or panel_too
	if is_visible_in_tree() and _refresh_timer.is_stopped():
		_refresh_timer.start()


## Apply queued refreshes now (also used by tests instead of waiting for the timer).
func refresh_now() -> void:
	_refresh_timer.stop()
	_do_refresh()


func _do_refresh() -> void:
	if _need_tree:
		_need_tree = false
		_tree.rebuild()
		_validate_selection()
		_update_tree_hint()
	if _need_panel:
		_need_panel = false
		if _panel != null and is_instance_valid(_panel) and not _panel.sync():
			_retry_timer.start()


## Keep selection and panel consistent with the data after any change.
func _validate_selection() -> void:
	if _panel != null and is_instance_valid(_panel):
		# follow the open document (a scene may have moved to another session)
		var meta := meta_for(_panel.kind, _panel.doc)
		if is_same(_doc_for(meta), _panel.doc):
			if meta != _sel:
				_sel = meta
				App.set_setting(SETTING_SELECTION, meta)
			_tree.select_key(CampaignTree.meta_key(_sel))
			return
		# same ids but a new instance (workspace reload): reopen on the fresh document
		if not _doc_for(meta).is_empty():
			_dirty.clear()
			_panel = null
			UI.clear(_host)
			_select(meta, false)
			return
		# the document is gone: parent session, then campaign, then anything
		_dirty.erase("%s:%s" % [_panel.kind, _panel.doc.get("id", "")])
		_panel = null
		UI.clear(_host)
		if select_session(str(meta["campaign_id"]), str(meta["session_id"])) or select_campaign(str(meta["campaign_id"])):
			return
		_select_fallback()
		return
	if _doc_for(_sel).is_empty():
		_select_fallback()


func _update_tree_hint() -> void:
	var text := ""
	if _tree.item_count() == 0:
		if WorldContext.campaign_id().is_empty():
			text = tr("No campaign in this world yet.")
		elif not _tree.filter_text.strip_edges().is_empty():
			text = tr("No matches for “%s”.") % _tree.filter_text.strip_edges()
		else:
			text = tr("Everything is hidden – the “Hide completed” filter is active.")
	_tree_hint.text = text
	_tree_hint.visible = not text.is_empty()
	_tree.visible = text.is_empty()


func _apply_filter() -> void:
	_tree.filter_text = _search.text
	_tree.hide_done = _hide_done.button_pressed
	_tree.rebuild()
	_tree.select_key(CampaignTree.meta_key(_sel))
	_update_tree_hint()


func _on_campaigns_changed(kind: String, id: String) -> void:
	if kind == "campaign" and id.is_empty():
		# bulk reload (workspace switch): cached documents were replaced
		_dirty.clear()
	_queue_refresh(true, _own == 0)


func _on_notes_changed(_id: String) -> void:
	if _own == 0:
		_queue_refresh(false, true)


func _on_library_item_changed(id: String) -> void:
	if _panel != null and is_instance_valid(_panel) and _panel.uses_item(id):
		_queue_refresh(false, true)


func _on_library_bulk() -> void:
	if _panel != null and is_instance_valid(_panel):
		_queue_refresh(false, true)


func _on_visibility_changed() -> void:
	if is_visible_in_tree():
		if _need_tree or _need_panel:
			_refresh_timer.start()
		_update_tree_hint()
	else:
		flush_editors()
		flush()

# ================================================================ tree interaction

func _on_tree_selected() -> void:
	var meta := _tree.selected_meta()
	if not meta.is_empty() and meta != _sel:
		_select(meta, false)


func _on_tree_activated() -> void:
	var item := _tree.get_selected()
	if item != null and item.get_child_count() > 0:
		item.collapsed = not item.collapsed


func _on_tree_add(meta: Dictionary) -> void:
	match str(meta.get("kind", "")):
		"world":
			new_campaign(str(meta["world_id"]))
		"campaign":
			new_session(str(meta["campaign_id"]))
		"session":
			new_scene(str(meta["campaign_id"]), str(meta["session_id"]))


func _on_tree_input(event: InputEvent) -> void:
	var e := event as InputEventKey
	if e == null or not e.pressed or e.echo:
		return
	var meta := _tree.selected_meta()
	if meta.is_empty():
		return
	if e.keycode == KEY_F2 or (e.keycode == KEY_ENTER and not (e.meta_pressed or e.ctrl_pressed)):
		rename(meta)
		_tree.accept_event()
	elif e.keycode == KEY_DELETE or (e.keycode == KEY_BACKSPACE and (e.meta_pressed or e.ctrl_pressed)):
		delete(meta)
		_tree.accept_event()
	elif UI.is_duplicate_key(e):  # integrate (wave 8): plain ⌘D only (⌘⇧D = dice tray)
		duplicate_item(meta)
		_tree.accept_event()


func _on_tree_dropped(drag: Dictionary, target: Dictionary, section: int) -> void:
	drop(drag, target, section)


## Apply a tree drop. section: -1 before target, 0 on target, 1 after target. False if not allowed.
func drop(drag: Dictionary, target: Dictionary, section: int) -> bool:
	if not CampaignOps.can_drop(drag, target):
		return false
	flush()
	var ok := false
	if drag["kind"] == "scene":
		var scene := _doc_for(drag)
		if target["kind"] == "session":
			ok = CampaignOps.move_scene(scene, str(target["session_id"]), -1)
		else:
			ok = CampaignOps.move_scene_next_to(scene, _doc_for(target), section >= 0)
		if ok and str(drag["session_id"]) != str(scene["session_id"]):
			var s := Campaigns.get_session(str(scene["campaign_id"]), str(scene["session_id"]))
			App.toast(tr("“%s” moved to %s.") % [scene["title"], CampaignOps.session_label(s)], "success")
	else:
		ok = CampaignOps.move_session_next_to(_doc_for(drag), _doc_for(target), section >= 0)
	refresh_now()
	return ok

# ================================================================ context menu

## Context menu for a tree / card item. meta: see meta_for().
func show_menu(meta: Dictionary) -> void:
	var doc := _doc_for(meta)
	if doc.is_empty():
		return
	UI.context_menu(self, menu_items(meta))


## Menu definition for UI.context_menu (exposed for tests).
func menu_items(meta: Dictionary) -> Array:
	var doc := _doc_for(meta)
	var cid := str(meta.get("campaign_id", ""))
	var sid := str(meta.get("session_id", ""))
	match str(meta.get("kind", "")):
		"world":
			var wid := str(meta.get("world_id", ""))
			var w_items: Array = [
				[tr("New campaign …"), "plus", new_campaign.bind(wid)],
				[tr("Wiki of the world"), "book-open", App.navigate.bind("notes", {"campaign_id": "", "folder": str(doc.get("folder", ""))})],
				null,
				[tr("Rename …"), "pencil", rename.bind(meta)],
			]
			if Wiki.campaigns_of(wid).is_empty():
				w_items.append_array([null, [tr("Delete world …"), "trash-2", delete.bind(meta)]])
			return w_items
		"campaign":
			return [
				[tr("New session"), "plus", new_session.bind(cid)],
				null,
				[tr("Rename …"), "pencil", rename.bind(meta)],
				[tr("Duplicate campaign"), "copy", duplicate_item.bind(meta)],
				[tr("Campaign notes"), "notebook-pen", App.navigate.bind("notes", {"campaign_id": cid})],
				[tr("Show in Finder"), "folder-open", _reveal.bind(Campaigns.campaign_dir(cid))],
				null,
				[tr("Delete campaign …"), "trash-2", delete.bind(meta)],
			]
		"session":
			var s_items: Array = [[tr("New scene …"), "plus", new_scene.bind(cid, sid)]]
			if str(doc["status"]) == "done":
				s_items.append([tr("Reopen"), "rotate-ccw", _reopen_session.bind(doc)])
			else:
				s_items.append([tr("Start session"), "play", start_session.bind(doc)])
				s_items.append([tr("Finish session"), "check-check", finish_session.bind(doc)])
			s_items.append_array([
				null,
				[tr("Rename …"), "pencil", rename.bind(meta)],
				[tr("Duplicate session"), "copy", duplicate_item.bind(meta)],
				null,
				[tr("Delete session …"), "trash-2", delete.bind(meta)],
			])
			return s_items
		"scene":
			var list := Campaigns.list_scenes(cid, sid)
			var idx := list.find(doc)
			var items: Array = [
				[tr("Start scene"), "play", start_scene.bind(doc)],
				null,
				[tr("Rename …"), "pencil", rename.bind(meta)],
				[tr("Duplicate scene"), "copy", duplicate_item.bind(meta)],
				[tr("Move to another session …"), "move", move_scene_dialog.bind(doc)],
			]
			if idx > 0:
				items.append([tr("Move up"), "arrow-up", shift_scene.bind(doc, -1)])
			if idx >= 0 and idx < list.size() - 1:
				items.append([tr("Move down"), "arrow-down", shift_scene.bind(doc, 1)])
			items.append(null)
			items.append([tr("Delete scene …"), "trash-2", delete.bind(meta)])
			return items
	return []


func _reveal(path: String) -> void:
	UI.reveal(path)


func _reopen_session(session: Dictionary) -> void:
	session["status"] = "planned"
	Campaigns.save_session(session)

# ================================================================ create

## Step-by-step dialog (CampaignWizard), then create the campaign.
## world_id: the world the wizard proposes ("" = the one of the selected item, if any).
func new_campaign(world_id: String = "") -> void:
	var wid := world_id
	if wid.is_empty():
		wid = str(_sel.get("world_id", ""))
	if wid.is_empty() and not str(_sel.get("campaign_id", "")).is_empty():
		wid = str(Campaigns.get_campaign(str(_sel["campaign_id"])).get("world_id", ""))
	CampaignWizard.open(self, func(opts: Dictionary) -> void: create_campaign(str(opts["name"]), opts), wid)


## Create a campaign and open it. opts: see CampaignOps.create_campaign.
func create_campaign(name: String = "", opts: Dictionary = {}) -> Dictionary:
	flush()
	var c := CampaignOps.create_campaign(name, opts)
	page_tabs["campaign"] = "overview"
	_after_create()
	select_campaign(str(c["id"]))
	return c


## Create the next session of a campaign and open it ({} if the campaign is unknown).
func new_session(campaign_id: String) -> Dictionary:
	flush()
	var s := CampaignOps.create_session(campaign_id)
	if s.is_empty():
		return s
	_after_create()
	select_session(campaign_id, str(s["id"]))
	return s


## Prompt for a title and create a scene at the end of the session.
func new_scene(campaign_id: String, session_id: String) -> void:
	UI.prompt(self, tr("New scene"), tr("Scene title (e.g. “The Yawning Portal tavern”)"), tr("New scene"),
		func(title: String) -> void: create_scene(campaign_id, session_id, title))


## Create a scene and open it ({} if the session is unknown).
func create_scene(campaign_id: String, session_id: String, title: String = "", kind: String = "exploration") -> Dictionary:
	flush()
	var sc := CampaignOps.create_scene(campaign_id, session_id, title, kind)
	if sc.is_empty():
		return sc
	scene_tab = 0
	_after_create()
	select_scene(sc)
	return sc


func _after_create() -> void:
	# a new item must not be hidden by a stale search
	if not _search.text.is_empty():
		_search.text = ""
		_tree.filter_text = ""
	_need_tree = true
	refresh_now()

# ================================================================ rename / duplicate / move / delete

func rename(meta: Dictionary) -> void:
	var doc := _doc_for(meta)
	if doc.is_empty():
		return
	var kind := str(meta["kind"])
	var key := "name" if kind == "campaign" or kind == "world" else "title"
	var what: String = {"world": tr("Rename world"), "campaign": tr("Rename campaign"), "session": tr("Rename session"), "scene": tr("Rename scene")}[kind]
	UI.prompt(self, what, tr("New name"), str(doc[key]), func(text: String) -> void: apply_rename(meta, text))


## Rename without a dialog. False if the item is unknown or the text is empty.
func apply_rename(meta: Dictionary, text: String) -> bool:
	var doc := _doc_for(meta)
	var t := text.strip_edges()
	if doc.is_empty() or t.is_empty():
		return false
	flush()
	match str(meta["kind"]):
		"world":
			Wiki.rename_world(str(doc["id"]), t)
			_need_tree = true
			_need_panel = true
			refresh_now()
		"campaign":
			doc["name"] = t
			Campaigns.save_campaign(doc)
		"session":
			doc["title"] = t
			Campaigns.save_session(doc)
		"scene":
			doc["title"] = t
			Campaigns.save_scene(doc)
	return true


## Deep copy of a campaign / session / scene; the copy is opened. Returns the copy.
func duplicate_item(meta: Dictionary) -> Dictionary:
	var doc := _doc_for(meta)
	if doc.is_empty():
		return {}
	flush_editors()
	flush()
	var copy := {}
	var kind := str(meta["kind"])
	match kind:
		"campaign":
			copy = CampaignOps.duplicate_campaign(doc)
		"session":
			copy = CampaignOps.duplicate_session(doc)
		"scene":
			copy = CampaignOps.duplicate_scene(doc)
	if copy.is_empty():
		App.toast(tr("Duplicating failed."), "error")
		return copy
	_need_tree = true
	refresh_now()
	_select(meta_for(kind, copy))
	App.toast(tr("“%s” created.") % (copy["name"] if kind == "campaign" else copy["title"]), "success")
	return copy


## Dialog: choose another session of the same campaign for a scene.
func move_scene_dialog(scene: Dictionary) -> void:
	var pairs: Array = []
	for s in Campaigns.list_sessions(str(scene["campaign_id"])):
		if s["id"] != scene["session_id"]:
			pairs.append([CampaignOps.session_label(s), str(s["id"])])
	if pairs.is_empty():
		App.toast(tr("This campaign has no other session. Create another session first."), "info")
		return
	var opt := UI.option(pairs, pairs[0][1])
	var content := UI.vbox([UI.muted(tr("“%s” is placed at the end of the chosen session. Map, handouts and notes move along.") % scene["title"], true), UI.form_row(tr("Target session"), opt, 100)], 10)
	UI.dialog(self, tr("Move scene"), content, func() -> void: move_scene_to(scene, str(UI.option_value(opt))), tr("Move"), 440)


## Move a scene to another session of its campaign (appended) and keep it selected.
func move_scene_to(scene: Dictionary, session_id: String) -> bool:
	flush()
	var ok := CampaignOps.move_scene(scene, session_id)
	_need_tree = true
	refresh_now()
	if ok:
		var s := Campaigns.get_session(str(scene["campaign_id"]), session_id)
		App.toast(tr("“%s” moved to %s.") % [scene["title"], CampaignOps.session_label(s)], "success")
	return ok


func shift_scene(scene: Dictionary, delta: int) -> bool:
	flush()
	var ok := CampaignOps.shift_scene(scene, delta)
	refresh_now()
	return ok


## Ask, then move the item to the trash.
func delete(meta: Dictionary) -> void:
	var doc := _doc_for(meta)
	if doc.is_empty():
		return
	var title := ""
	var text := ""
	match str(meta["kind"]):
		"world":
			title = tr("Delete world")
			text = tr("“%s” will be moved to the trash. Its wiki pages stay as notes.") % doc["name"]
			var n := Atlas.world_maps(str(doc["id"])).size()
			if n > 0:
				text += "\n" + (tr("Its world maps (%d) go to the trash with it.") % n)
		"campaign":
			var p := CampaignOps.campaign_progress(str(doc["id"]))
			title = tr("Delete campaign")
			text = tr("“%s” with its sessions (%d), scenes (%d) and all notes of the campaign will be moved to the trash.") % [doc["name"], p["sessions"], p["scenes"]]
		"session":
			var n := Campaigns.list_scenes(str(doc["campaign_id"]), str(doc["id"])).size()
			title = tr("Delete session")
			text = (tr("“%s” with %d scene will be moved to the trash. Notes are kept as notes of the campaign.") if n == 1 else tr("“%s” with %d scenes will be moved to the trash. Notes are kept as notes of the campaign.")) % [CampaignOps.session_label(doc), n]
		"scene":
			title = tr("Delete scene")
			text = tr("“%s” will be moved to the trash. Text handouts of the scene are deleted with it, other notes stay with the session. The map and library files stay in the library.") % doc["title"]
	UI.confirm(self, title, text, func() -> void: apply_delete(meta), tr("Delete"))


## Delete without asking (Store.trash through Campaigns). False if the item is unknown.
func apply_delete(meta: Dictionary) -> bool:
	var doc := _doc_for(meta)
	if doc.is_empty():
		return false
	flush_editors()
	flush()
	var kind := str(meta["kind"])
	var label := str(doc["name"] if kind == "campaign" or kind == "world" else doc["title"])
	match kind:
		"world":
			if not Wiki.campaigns_of(str(doc["id"])).is_empty():
				return false
			Wiki.delete_world(str(doc["id"]))
		"campaign":
			CampaignOps.delete_campaign(doc)
		"session":
			CampaignOps.delete_session(doc)
		"scene":
			CampaignOps.delete_scene(doc)
	_need_tree = true
	refresh_now()
	App.toast(tr("“%s” moved to the trash.") % label, "info")
	return true

# ================================================================ play flow

## Sets the session running and starts its first unplayed scene (Play.start_scene).
func start_session(session: Dictionary) -> Dictionary:
	flush_editors()
	flush()
	var sc := CampaignOps.start_session(session)
	if sc.is_empty():
		var any := not Campaigns.list_scenes(str(session["campaign_id"]), str(session["id"])).is_empty()
		App.toast(tr("The session is running – all scenes have already been played.") if any else tr("The session is running. Create a scene to play with a map and handouts."), "info")
	return sc


func finish_session(session: Dictionary) -> void:
	flush_editors()
	flush()
	CampaignOps.finish_session(session)
	if str(session.get("summary", "")).strip_edges().is_empty():
		App.toast(tr("Session finished. Write down what happened under “Recap”."), "success")
	else:
		App.toast(tr("Session finished."), "success")


func start_scene(scene: Dictionary) -> void:
	flush_editors()
	flush()
	CampaignOps.start_scene(scene)


## Cmd/Ctrl+F jumps into the tree filter.
func _unhandled_key_input(event: InputEvent) -> void:
	var e := event as InputEventKey
	if e == null or not e.pressed or e.echo or not is_visible_in_tree():
		return
	if e.keycode == KEY_F and (e.meta_pressed or e.ctrl_pressed) and is_instance_valid(_search) and _search.is_visible_in_tree():
		_search.grab_focus()
		_search.select_all()
		get_viewport().set_input_as_handled()
