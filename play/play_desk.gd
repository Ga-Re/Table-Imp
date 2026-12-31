class_name PlayDesk
extends VBoxContainer
## One tab per scene, not per map file. A shared file can have different overlays
## and saved game states. The scene editor hosts the same tab strip in preparation.
signal table_visible(on: bool)

var cid := ""
var sid := ""
var tabs: Array[String] = []
var selected := ""
var all_sessions := false
var _last: Dictionary = {}
var _bar := UI.vbox()
var _home := UI.vbox()
var _prep_bar: VBoxContainer
var _refreshing := false
var _cover: Texture2D                    # the theme picture of the campaign (ThemePictures)
var _cover_file := ""
var _context := ""
var _campaign_selection := ""
var _live: Control
var tools: PlayTools
var _prep_editor: SceneEditorView
var _closed: Array[String] = []          # scenes whose tabs were closed, the last one at the end
var _left := ""                          # the running scene whose tab was closed: it ends as soon as nobody sees it


func setup(live: Control) -> void:
	_live = live
	add_theme_constant_override("separation", 0)
	add_child(_bar)
	add_child(UI.expand(_home))
	add_child(UI.expand(live))
	Play.presentation.changed.connect(_redraw_bars)
	Campaigns.changed.connect(_campaign_changed)
	ArtPacks.hub().changed.connect(_refresh)
	Library.loaded.connect(_refresh)
	App.workspace_changed.connect(_reset)
	Play.tv_changed.connect(func() -> void: _end_left.call_deferred())     # deferred: the window may only be opened anew
	Play.presentation.changed.connect(func() -> void: _end_left.call_deferred())


func _reset() -> void:
	tabs.clear()
	_closed.clear()
	_last.clear()
	cid = ""
	sid = ""
	_context = ""
	_campaign_selection = ""
	show_home()


func _campaign_changed(kind: String, _id: String) -> void:
	if kind in ["campaign", "session", "scene"] and not _refreshing:
		_refreshing = true
		_refresh.call_deferred()


func _refresh() -> void:
	_refreshing = false
	for id in tabs.duplicate():
		if Campaigns.find_scene(id).is_empty():
			tabs.erase(id)
	if not selected.is_empty() and not tabs.has(selected):
		show_home()
	elif selected.is_empty() and is_visible_in_tree():
		show_home()
	else:
		_redraw_bars()


func _context_from_campaigns() -> void:
	var current := WorldContext.campaign_id()
	var sel: Variant = App.get_setting(CampaignView.SETTING_SELECTION, {})
	var chosen := ""
	if sel is Dictionary and str(sel.get("campaign_id", "")) == current:
		chosen = str(sel.get("session_id", ""))
	if current != _context or chosen != _campaign_selection:
		_context = current
		_campaign_selection = chosen
		if not current.is_empty():
			cid = current
			sid = chosen
			all_sessions = false
	var camps := Campaigns.list_campaigns()
	if Campaigns.get_campaign(cid).is_empty():
		cid = "" if camps.is_empty() else str(camps[0].id)
	if Campaigns.get_session(cid, sid).is_empty():
		sid = ""
		var sessions := Campaigns.list_sessions(cid)
		for s in sessions:
			if s.status == "running":
				sid = s.id
				break
			if sid.is_empty() and s.status != "done":
				sid = s.id
		if sid.is_empty() and not sessions.is_empty():
			sid = sessions.back().id


func show_home() -> void:
	selected = ""
	_live.hide()
	_home.show()
	table_visible.emit(false)
	_context_from_campaigns()
	_redraw_bars()
	UI.clear(_home)
	var col := UI.vbox([], 20)
	col.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var center := CenterContainer.new()
	center.add_child(col)
	var scroll := UI.scroll(UI.expand(center))
	_home.add_child(scroll)
	var fit := func() -> void: col.custom_minimum_size.x = clampf(scroll.size.x - UI.s(72), UI.s(560), UI.s(890))
	scroll.resized.connect(fit)
	fit.call()
	col.add_child(_campaign_banner())
	if not cid.is_empty():
		col.add_child(_quick_row())
	col.add_child(UI.vbox([UI.h3(tr("Free play")), UI.hbox([
		_action(tr("Battle map"), "zap", _create.bind(false, "", "")),
		_action(I18n.t("Dungeon##play"), "castle", _create.bind(true, "", "")),
		_action(tr("Map library"), "library", _pick_map.bind("", ""))], 12)], 10))


func _action(label: String, icon: String, fn: Callable) -> Button:
	var b := UI.button(label, icon, fn)
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.custom_minimum_size.y = UI.s(48)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return b


func _campaign_banner() -> Control:
	var holder := PanelContainer.new()
	holder.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	holder.clip_contents = true
	holder.custom_minimum_size.y = UI.s(244)
	var art := TextureRect.new()
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	var theme_file := ThemePictures.of(cid)
	if _cover == null or theme_file != _cover_file:
		_cover_file = theme_file
		var img := AppAssets.image(ArtPacks.file_of(theme_file))
		_cover = ImageTexture.create_from_image(img) if img != null else null
	art.texture = _cover
	holder.add_child(art)
	var camp := Campaigns.get_campaign(cid)
	var cover_id := str(camp.get("cover_asset", ""))
	if not cover_id.is_empty():
		var ref: WeakRef = weakref(art)          # the page may be closed before the picture arrives
		Library.request_texture(cover_id, func(tex: Texture2D) -> void:
			var a := ref.get_ref() as TextureRect
			if tex != null and a != null:
				a.texture = tex, 1536)
	var gradient := GradientTexture2D.new()
	gradient.gradient = Gradient.new()
	gradient.gradient.colors = PackedColorArray([Color(0.018, 0.045, 0.04, 0.94), Color(0.01, 0.02, 0.02, 0.08)])
	var shade := TextureRect.new()
	shade.texture = gradient
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	holder.add_child(shade)
	var box := UI.vbox([], 12)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	holder.add_child(UI.margin(box, 32))
	var eyebrow := UI.label(tr("CAMPAIGN"), "Small")
	eyebrow.add_theme_color_override("font_color", Color("#a5e5d6"))
	box.add_child(eyebrow)
	if camp.is_empty():
		var title := UI.h1(tr("Choose your first adventure"))
		title.add_theme_color_override("font_color", Color.WHITE)
		box.add_child(title)
		box.add_child(UI.hbox([UI.primary(tr("Go to campaigns"), "plus", func() -> void: App.navigate("campaigns"))]))
		return holder
	var campaign := _chooser(str(camp.name), _campaign_menu, 31)
	box.add_child(campaign)
	var session := Campaigns.get_session(cid, sid)
	var actions := UI.hbox([], 8)
	if not session.is_empty():
		box.add_child(_chooser(str(session.title), _session_menu, 16))
		var scenes := Campaigns.list_scenes(cid, sid)
		if not scenes.is_empty():
			var resume: bool = session.status == "running" or _last.has(sid)
			actions.add_child(UI.primary(tr("Resume session") if resume else I18n.t("Start session##play"), "play", _resume))
			actions.add_child(UI.button(tr("Scenes"), "layers", _scenes.bind(cid, sid)))
		else:
			actions.add_child(UI.primary(tr("New tab"), "plus", _new_tab))
		if not str(session.summary).strip_edges().is_empty():
			actions.add_child(UI.button(I18n.t("Recap##play"), "scroll", func() -> void:
				UI.dialog(self, I18n.t("Recap##play"), UI.scroll(UI.paragraph(str(session.summary))), Callable(), tr("Close"), 540, 300)))
	else:
		actions.add_child(UI.primary(tr("New session"), "plus", func() -> void:
			UI.prompt(self, tr("New session"), tr("Title"), tr("Session 1"), func(t: String) -> void:
				sid = Campaigns.create_session(cid, t).id
				show_home())))
	actions.add_child(UI.icon_button("arrow-up-right", tr("Open in campaigns"), func() -> void:
		App.navigate("campaigns", {"campaign_id": cid, "session_id": sid})))
	box.add_child(actions)
	return holder


func _chooser(title: String, action: Callable, font_size: int) -> Button:
	var b := UI.button(title, "chevron-down", action, "Flat", title)
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.clip_text = true
	b.add_theme_font_size_override("font_size", UI.s(font_size))
	b.custom_minimum_size.x = minf(UI.s(490), b.get_theme_font("font").get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, UI.s(font_size)).x + UI.s(54))
	for state in ["font_color", "icon_normal_color"]:
		b.add_theme_color_override(state, Color.WHITE)
	return b


func _campaign_menu() -> void:
	var items: Array = []
	for c in Campaigns.list_campaigns():
		items.append([c.name, "check" if c.id == cid else "scroll", _choose.bind(c.id, "")])
	UI.context_menu(self, items)


func _session_menu() -> void:
	var items: Array = []
	for s in Campaigns.list_sessions(cid):
		items.append([s.title, "check" if s.id == sid else "calendar", _choose.bind(cid, s.id)])
	UI.context_menu(self, items)


func _choose(campaign: String, session: String) -> void:
	_context_from_campaigns()
	cid = campaign
	sid = session
	all_sessions = false
	show_home()


func _resume() -> void:
	var rows := Campaigns.list_scenes(cid, sid)
	for sc in rows:
		if sc.id == _last.get(sid, ""):
			open_scene(sc)
			return
	for sc in rows:
		if sc.status == "active":
			open_scene(sc)
			return
	for sc in rows:
		if sc.status != "done":
			open_scene(sc)
			return
	if not rows.is_empty():
		open_scene(rows[0])


func quick_scenes() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var sessions := [sid]
	if all_sessions:
		for s in Campaigns.list_sessions(cid):
			if s.id != sid:
				sessions.append(s.id)
	for key: String in sessions:
		if key.is_empty():
			continue
		for sc in Campaigns.list_scenes(cid, key):
			if not str(sc.map_id).is_empty():
				out.append(sc)
	return out


func _quick_row() -> Control:
	var cards := UI.hbox([], 10)
	var rows := quick_scenes()
	for sc in rows:
		var line := str(Campaigns.get_session(cid, sc.session_id).title) if all_sessions else PlayPanel.scene_kind_label(sc.kind)
		cards.add_child(_scene_card(sc, line))
	var strip := UI.scroll(cards, true)
	strip.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	strip.custom_minimum_size.y = UI.s(85)
	var head := UI.hbox([UI.h3(I18n.t("Quick access##play")), UI.spacer(),
		UI.chip(I18n.t("Session##play"), not all_sessions, _scope.bind(false)),
		UI.chip(tr("Entire campaign"), all_sessions, _scope.bind(true))], 4)
	if rows.size() > 3:
		for sign_x: int in [-1, 1]:
			head.add_child(UI.icon_button("chevron-left" if sign_x < 0 else "chevron-right", tr("Scroll maps"),
				func() -> void: strip.scroll_horizontal += sign_x * UI.s(292)))
	var box := UI.vbox([head], 9)
	if rows.is_empty():
		box.add_child(UI.hbox([UI.muted(tr("No maps here yet.")), UI.button(tr("Open map"), "plus", _pick_map.bind(cid, sid), "Flat")]))
	else:
		strip.resized.connect(func() -> void:
			var width := maxf(UI.s(170), (strip.size.x - UI.s(22)) / 3)
			for card: Control in cards.get_children():
				card.custom_minimum_size.x = width)
		box.add_child(strip)
	return box


func _scope(_pressed: bool, whole: bool) -> void:
	all_sessions = whole
	show_home()


func _scene_card(sc: Dictionary, detail: String) -> Control:
	var title := UI.h3(str(sc.title))
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var sub := UI.muted(detail)
	for label in [title, sub]:
		label.clip_text = true
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var row := UI.hbox([CampaignUi.thumb(sc.map_id, 72, 48, "map"), UI.expand(UI.vbox([title, sub], 2), true, false), UI.icon_rect("chevron-right", 14)])
	return CampaignUi.click_card(row, open_scene.bind(sc), 170, 68, str(sc.title))


func _remember(sc: Dictionary) -> void:
	cid = sc.campaign_id
	sid = sc.session_id
	selected = sc.id
	_last[sid] = selected
	if _left == selected:
		_left = ""
	if not tabs.has(selected):
		tabs.append(selected)


func open_scene(sc: Dictionary, stamp_id: String = "") -> void:
	if sc.is_empty() or Campaigns.find_scene(sc.id).is_empty():
		return
	if sc.id == Play.active_scene().get("id"):
		App.navigate("play", {"scene_id": sc.id, "stamp_id": stamp_id})
		return
	_remember(sc)
	if Library.get_item(sc.map_id).get("kind") == "map":
		App.navigate("scene_editor", {"scene_id": selected, "play_desk": self, "stamp_id": stamp_id})
	else:
		App.navigate("play", {"preview": sc.id})


func preview(sc: Dictionary) -> void:
	if sc.is_empty():
		show_home()
		return
	_remember(sc)
	_live.hide()
	table_visible.emit(false)
	_home.show()
	UI.clear(_home)
	_redraw_bars()
	var actions := UI.hbox([UI.h2(str(sc.title)), UI.spacer(), UI.muted(tr("Private")),
		UI.primary(tr("Present"), "cast", present.bind(sc))])
	_home.add_child(UI.margin(actions))
	var doc := Play.scene_doc_for(sc.map_id, {})
	if doc.is_empty():
		_home.add_child(UI.margin(UI.paragraph(str(sc.description)), 26))
	else:
		var map_preview := MapView.new()
		_home.add_child(UI.expand(map_preview))
		map_preview.set_map(doc)
		map_preview.fit.call_deferred(false)


func show_table() -> void:
	if not Play.is_running():
		show_home()
		return
	_remember(Play.active_scene())
	UI.clear(_home)
	_home.hide()
	_live.show()
	_redraw_bars()
	table_visible.emit(true)


func present(sc: Dictionary) -> void:
	if not str(sc.map_id).is_empty() and not Library.has_item(sc.map_id):
		App.toast(tr("The scene's map was not found in the library."), "warning")
		return
	Play.presentation.enable()
	Play.start_scene(sc)
	if Play.has_map() and not FileAccess.file_exists(Campaigns.scene_dir(sc).path_join("state.json")):
		Play.set_tv_mode("fit")
		Play.apply_tv()
	Play.presentation.publish()


func editor_bar(editor: SceneEditorView = null) -> Control:
	_prep_editor = editor
	_prep_bar = UI.vbox([], 0)
	_redraw_bars()
	return _prep_bar


func _redraw_bars() -> void:
	if not is_inside_tree():
		return
	for holder in [_bar, _prep_bar]:
		if is_instance_valid(holder):
			UI.clear(holder)
			holder.add_child(_tabs(holder == _bar and _live.visible))
			var tray := LibTray.new().setup(cid, sid)
			tray.activated.connect(use_tray.bind(holder == _prep_bar))
			holder.add_child(tray)


func _tabs(playing: bool) -> Control:
	var overview := UI.button(I18n.t("Overview##play"), "house", func() -> void: App.navigate("play", {"overview": true}), "Flat")
	overview.toggle_mode = true
	overview.set_pressed_no_signal(selected.is_empty())
	var row := UI.hbox([], 3)
	row.size_flags_vertical = SIZE_EXPAND_FILL
	var strip := UI.scroll(row, true)
	strip.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	strip.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	strip.custom_minimum_size.y = UI.s(36)
	var more: Array = []
	var front: Button = null
	for id in tabs:
		var sc := Campaigns.find_scene(id)
		if sc.is_empty() or (not selected.is_empty() and sc.session_id != sid):
			continue
		var shared: bool = Play.presentation.picture.get("id") == id
		var b := UI.button(str(sc.title), "cast" if shared else "map", open_scene.bind(sc), "Flat", str(sc.title))
		if not shared and not str(sc.map_id).is_empty():
			var ref := weakref(b) as WeakRef
			Library.request_thumbnail(sc.map_id, func(tex: Texture2D) -> void:
				var target := ref.get_ref() as Button
				if target != null and tex != null:
					target.icon = tex
					target.add_theme_constant_override("icon_max_width", UI.s(28)), 64)
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.toggle_mode = true
		b.set_pressed_no_signal(id == selected)
		if shared:
			b.add_theme_color_override("icon_normal_color", AppTheme.ACCENT)
		if b.get_combined_minimum_size().x > UI.s(166):
			b.clip_text = true
			b.custom_minimum_size.x = UI.s(166)
		b.set_meta("scene", id)
		b.set_drag_forwarding(func(_at: Vector2) -> Variant:
			DragCard.put(b, str(sc.title), b.icon)
			return {"type": "dmc_scene_tab", "scene": id, "name": str(sc.title)}, Callable(), Callable())
		row.add_child(b)
		row.add_child(UI.icon_button("x", tr("Close tab"), _close.bind(id), 14))
		row.add_child(UI.sep(true))
		if id == selected:
			front = b
		more.append([str(sc.title), "map", open_scene.bind(sc)])
	DropVeil.over(row, {"takes": func(data: Variant) -> bool: return DragData.type_of(data) == "dmc_scene_tab",
		"plan": _tab_plan.bind(row)})
	var plus := UI.icon_button("plus", tr("New tab"), _new_tab)
	plus.name = "NewTab"
	var overflow := UI.icon_button("chevron-down", tr("Open tabs"), func() -> void: UI.context_menu(self, more))
	var bar := UI.hbox([overview, UI.sep(true), TabRoom.new().setup(strip, row, plus, overflow, front)], 5)
	if not cid.is_empty():
		bar.add_child(UI.icon_button("key", I18n.t("Campaign keys"), PlayKeys.edit.bind(self, cid)))
	var all_settings := func() -> void: App.navigate("play", {"tab": "tv"})
	bar.add_child(PlayTvButton.new().setup(playing, selected, all_settings if playing else Callable()))
	return UI.panel(UI.margin(bar, 0, 8, 3), "Toolbar")


## Where a dragged scene tab lands in the row (the tabs of other sessions keep their place in the list).
func _tab_plan(at: Vector2, data: Variant, row: Control) -> Dictionary:
	var id := str(data["scene"])
	var shown: Array = row.get_children().filter(func(c: Node) -> bool: return c.has_meta("scene"))
	var before := ""                     # scene id the tab goes in front of ("" = behind the last)
	var x := 0.0
	var end := 0.0
	for i in shown.size():
		var b: Control = shown[i]
		var close: Control = row.get_child(b.get_index() + 1)
		end = close.position.x + close.size.x
		if before.is_empty() and at.x < b.position.x + (end - b.position.x) * 0.5:
			before = str(b.get_meta("scene"))
			x = b.position.x
			break
	if before.is_empty():
		x = end
	var ids := shown.map(func(b: Node) -> String: return str(b.get_meta("scene")))
	var from := ids.find(id)
	var to := ids.find(before) if not before.is_empty() else ids.size()
	if from >= 0 and (to == from or to == from + 1):
		return {"ok": false, "text": I18n.t("Stays where it is"), "run": Callable()}
	return {"ok": true, "text": I18n.t("Before “%s”") % str(Campaigns.find_scene(before).get("title", "")) if not before.is_empty() else I18n.t("Behind the last tab"),
		"line": [Vector2(x, 0), Vector2(x, row.size.y)], "run": func() -> void: move_tab(id, before)}


## Puts a scene tab in front of another one ("" = behind the last).
func move_tab(id: String, before: String) -> void:
	tabs.erase(id)
	var i := tabs.find(before) if not before.is_empty() else -1
	if i < 0:
		tabs.append(id)
	else:
		tabs.insert(i, id)
	_redraw_bars.call_deferred()


## ⌘⇧T: the tab closed last comes back.
func reopen() -> bool:
	while not _closed.is_empty():
		var sc := Campaigns.find_scene(_closed.pop_back())
		if not sc.is_empty() and not tabs.has(str(sc.id)):
			open_scene(sc)
			return true
	return false


func _closed_title() -> String:
	for i in range(_closed.size() - 1, -1, -1):
		var sc := Campaigns.find_scene(_closed[i])
		if not sc.is_empty() and not tabs.has(str(sc.id)):
			return str(sc.title)
	return ""


func _unhandled_key_input(e: InputEvent) -> void:
	var k := KeyMap.read("play", e)
	if k != null and k.pressed and not k.echo and k.keycode == KEY_T and k.shift_pressed and k.is_command_or_control_pressed() \
			and (is_visible_in_tree() or (is_instance_valid(_prep_bar) and _prep_bar.is_visible_in_tree())):
		get_viewport().set_input_as_handled()
		if not reopen():
			App.toast(tr("No closed tab to bring back."), "info")


func _close(id: String) -> void:
	tabs.erase(id)
	_closed.erase(id)
	_closed.append(id)
	if id == Play.active_scene().get("id"):
		_left = id
	if selected == id:
		App.navigate("play", {"overview": true})
	else:
		_redraw_bars()
	_end_left()


## A running scene without a tab goes on (with its music and sounds) only as long as the players see it.
func _end_left() -> void:
	if _left.is_empty():
		return
	var running: bool = Play.active_scene().get("id") == _left
	if running and Play.is_player_window_open() and (not Play.presentation.enabled or Play.presentation.pending
			or Play.presentation.picture.get("id") == _left):
		return
	_left = ""
	if running:
		var title := str(Play.active_scene().get("title", ""))
		Play.stop(Play.is_player_window_open())
		App.toast(tr("“%s” has ended, its state is saved.") % title, "info")


## "+": what the new tab shows. Scenes are chosen right in the menu.
func _new_tab() -> void:
	UI.context_menu(self, new_tab_items())


func new_tab_items() -> Array:
	var session := Campaigns.get_session(cid, sid)
	var where := tr("Free play") if cid.is_empty() else str(Campaigns.get_campaign(cid).get("name", ""))
	if not session.is_empty():
		where += " · " + str(session.title)
	var items: Array = [where]
	var scenes: Array = []
	if not session.is_empty():
		for sc in Campaigns.list_scenes(cid, sid):
			scenes.append([str(sc.title), "check" if tabs.has(sc.id) else ("map" if not str(sc.map_id).is_empty() else "film"), open_scene.bind(sc)])
	if not scenes.is_empty():
		items.append([tr("Open scene"), "film", scenes])
	items.append_array([
		[tr("Open map") + " …", "library", _pick_map.bind(cid, sid)],
		null,
		[tr("Create battle map") + " …", "zap", _create.bind(false, cid, sid)],
		[tr("Create dungeon") + " …", "castle", _create.bind(true, cid, sid)]])
	var back := _closed_title()
	if not back.is_empty():
		items.append_array([null, [tr("Bring back “%s” (⇧⌘T)") % back, "undo-2", reopen]])
	if not session.is_empty():
		items.append_array([null, [I18n.t("Session tray"), "list-plus", func() -> void: App.navigate("library", {"tray_session": sid, "tray_campaign": cid})]])
	return items


func _scenes(c: String, s: String) -> void:
	var rows := UI.vbox([], 6)
	var d := UI.dialog(self, tr("Open scene"), UI.scroll(rows), Callable(), tr("Cancel"), 460, 360)
	for sc in Campaigns.list_scenes(c, s):
		var b := UI.button(str(sc.title), "map" if sc.map_id != "" else "film", func() -> void:
			d.hide()
			d.queue_free()
			open_scene(sc))
		b.clip_text = true
		rows.add_child(b)
	if rows.get_child_count() == 0:
		rows.add_child(UI.muted(tr("No scenes yet.")))


func _pick_map(c: String, s: String) -> void:
	AssetPicker.pick_map(self, func(item: Dictionary) -> void:
		if item.get("kind") == "map":
			add_map(item, c, s)
		else:
			CampaignOps.map_for_asset(self, item, func(it: Dictionary, _new: bool) -> void:
				add_map(it, c, s)), tr("Open map"))


func _create(dungeon: bool, c: String, s: String) -> void:
	PlayQuickMap.dialog(self, dungeon, func(item: Dictionary, start: Vector2) -> void: add_map(item, c, s, start))


func add_map(item: Dictionary, c: String, s: String, start: Vector2 = Vector2.INF) -> Dictionary:
	if item.is_empty():
		return {}
	if c.is_empty():
		for camp in Campaigns.list_campaigns():
			if camp.get("free_play", false):
				c = camp.id
				break
		if c.is_empty():
			var camp := Campaigns.create_campaign(tr("Free play"), WorldContext.world_id())
			camp.free_play = true
			Campaigns.save_campaign(camp)
			c = camp.id
		var sessions := Campaigns.list_sessions(c)
		if not sessions.is_empty():
			s = sessions.back().id
	if Campaigns.get_campaign(c).is_empty():
		return {}
	if s.is_empty():
		s = Campaigns.create_session(c).id
	if Campaigns.get_session(c, s).is_empty():
		return {}
	for existing in Campaigns.list_scenes(c, s):
		if existing.map_id == item.id:
			open_scene(existing)
			return existing
	var sc := Campaigns.create_scene(c, s, item.name)
	sc.map_id = item.id
	if start != Vector2.INF:
		sc.start_points = [Model.start_point(start)]
	if start != Vector2.INF or item.get("tags", []).has("battlemap"):
		sc.kind = "combat"
	if not Campaigns.save_scene(sc):
		App.toast(tr("The scene's changes could not be saved."), "error")
		return {}
	open_scene(sc)
	return sc
func use_tray(id: String, private: bool, expected := "", from_library := false) -> void:
	if not expected.is_empty() and selected != expected:
		return
	var it := Library.get_item(id)
	var data: Dictionary = Library.organizer.records("sets").get(id, {})
	if not data.is_empty() and not LibEncounter.ready_set(data):
		App.toast(I18n.t("Missing file"))
		return
	if not it.is_empty():
		Library.organizer.remember(id)
		if it.kind == "map":
			add_map(it, cid, sid)
			return
		if Library.is_map_picture(it):
			var c := cid
			var s := sid
			CampaignOps.map_for_asset(self, it, func(item: Dictionary, _new: bool) -> void: add_map(item, c, s))
			return
		if it.kind not in ["image", "composite", "light", "creature"] or Library.folders.cat_of(it) == "surface":
			LibTray.preview(self, id)
			return
	elif data.is_empty():
		return
	if private and is_instance_valid(_prep_editor):
		if _prep_editor.scene.scene_id() != selected or _prep_editor.is_test_running():
			return
		if data.is_empty():
			_prep_editor.use_asset(it)
		else:
			_prep_editor.set_tool("asset")
			_prep_editor.get_tool("asset").call("arm_set", data)
		return
	if from_library or not _live.visible or not Play.has_map():
		var sc := Campaigns.find_scene(str(_last.get(sid, "")))
		if sc.is_empty() or Library.get_item(sc.map_id).get("kind") != "map":
			var menu := []
			for scene in Campaigns.list_scenes(cid, sid):
				if Library.get_item(scene.map_id).get("kind") == "map":
					menu.append([scene.title, "map", open_scene.bind(scene, id)])
			if menu.is_empty():
				App.toast(I18n.t("Open a map in this session first."))
			else:
				UI.context_menu(self, menu)
		else:
			open_scene(sc, id)
		return
	if not data.is_empty():
		_stamp(data, false, selected)
	elif it.kind in ["image", "composite"]:
		var choose := func(aid: String, mixed: bool) -> void:
			_stamp({"name": Library.get_item(aid).name, "items": [{"id": aid, "x": 0, "y": 0, "hidden": false}]}, mixed, selected)
		if Library.organizer.group(id).is_empty():
			choose.call(id, false)
		else:
			var box := UI.vbox()
			var win := UI.dialog(self, Library.organizer.group(id).name, box, Callable(), I18n.t("Cancel"))
			App.workspace_leaving.connect(win.queue_free)
			box.add_child(LibVariants.picker(id, false, func(aid: String, mixed: bool) -> void:
				win.queue_free()
				choose.call(aid, mixed)))
	else:
		LibTray.preview(self, id)


func _stamp(data: Dictionary, mixed: bool, scene_id: String) -> void:
	if not Play.has_map() or Play.active_scene().get("id") != scene_id:
		return
	if mixed:
		data.items[0].id = Library.organizer.next_variant(data.items[0].id)
		data.name = Library.get_item(data.items[0].id).name
	tools.begin_stamp(func(pos: Vector2, angle: float) -> void:
		if Play.active_scene().get("id") != scene_id or not LibEncounter.ready_set(data):
			return
		var deg := angle if is_finite(angle) else (randf_range(-180, 180) if mixed else 0.0)
		var spots := LibEncounter.positions(data, pos, Play.get_view().get_cell_px(), deg)
		Play.items.begin_batch()
		for i in spots.size():
			var m: Dictionary = data.items[i]
			var hit := Play.items.place(m.id, spots[i], "prop")
			if hit.is_empty():
				continue
			if data.has("id"):
				Play.items.move_item(hit.id, spots[i], false)
			if is_finite(angle) or mixed:
				Play.items.rotate_item(hit.id, deg, not data.has("id"))
			if mixed:
				Play.items.scale_by(hit.id, randf_range(0.85, 1.15))
			if m.hidden:
				Play.items.set_gm(hit.id, true)
		Play.items.end_batch()
		if mixed:
			_stamp(data, true, scene_id), data.name)


## The tabs with "+" right behind the last one. More tabs than room: they scroll, "+" and the list of all tabs stay in sight.
class TabRoom:
	extends Container

	var _strip: ScrollContainer
	var _row: Control
	var _plus: Button
	var _more: Button
	var _front: Button

	func setup(strip: ScrollContainer, row: Control, plus: Button, more: Button, front: Button) -> TabRoom:
		_front = front
		_strip = strip
		_row = row
		_plus = plus
		_more = more
		for c: Control in [strip, plus, more]:
			add_child(c)
		size_flags_horizontal = SIZE_EXPAND_FILL
		row.minimum_size_changed.connect(queue_sort)
		return self

	func _get_minimum_size() -> Vector2:
		var m := Vector2.ZERO
		if _strip != null:
			for c: Control in [_strip, _plus, _more]:
				m.y = maxf(m.y, c.get_combined_minimum_size().y)
			m.x = _plus.get_combined_minimum_size().x + _more.get_combined_minimum_size().x + UI.s(10)
		return m

	func _notification(what: int) -> void:
		if what != NOTIFICATION_SORT_CHILDREN or _strip == null:
			return
		var gap := UI.s(5)
		var want := _row.get_combined_minimum_size().x
		var plus := _plus.get_combined_minimum_size().x
		var more := _more.get_combined_minimum_size().x
		var tight := want + gap + plus > size.x
		_more.visible = tight
		var tabs := maxf(0.0, size.x - plus - more - gap * 2.0) if tight else want
		fit_child_in_rect(_strip, Rect2(0, 0, tabs, size.y))
		fit_child_in_rect(_plus, Rect2(tabs + gap, 0, plus, size.y))
		fit_child_in_rect(_more, Rect2(tabs + gap * 2.0 + plus, 0, more, size.y))
		_show_front.call_deferred()

	## The open tab stays in sight when the room changes.
	func _show_front() -> void:
		if is_instance_valid(_front) and _front.is_inside_tree():
			_strip.ensure_control_visible(_front)
