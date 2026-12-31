class_name PlayHandoutsPanel
extends PlayPanel
## Dock tab "Handouts": the scene's handouts with thumbnails → show on the TV / hide, queue,
## auto-close timer, ad-hoc image or text.

var _body: VBoxContainer
var _seconds := 0.0


func setup() -> void:
	Play.scene_changed.connect(invalidate)
	Play.state_changed.connect(invalidate)
	_seconds = float(App.get_setting("play_handout_seconds", 0.0))
	_body = UI.vbox([], 8)
	add_child(UI.scroll(_body))


func rebuild() -> void:
	UI.clear(_body)
	var sc: Dictionary = Play.active_scene()
	if sc.is_empty():
		_body.add_child(UI.muted(tr("No scene running."), true))
		return
	# ---- now showing
	var cur: Dictionary = Play.current_handout()
	var status := UI.vbox([], 6)
	if cur.is_empty():
		status.add_child(UI.hbox([UI.icon_rect("tv", 16, AppTheme.FAINT), UI.muted(tr("No handout on the player display."), true)], 8))
	else:
		var l := PlayPanel.title_label(tr("On the TV: %s") % str(cur.get("title", tr("Handout"))))
		l.add_theme_color_override("font_color", AppTheme.ACCENT)
		status.add_child(UI.hbox([UI.icon_rect("cast", 16, AppTheme.ACCENT), l, UI.button(I18n.t("Hide##handout"), "eye-off", func() -> void: Play.clear_handout(), "Primary")], 8))
		var q := Play.queued_handouts()
		if not q.is_empty():
			var names := PackedStringArray()
			for h in q:
				names.append(str(h.get("title", tr("Handout"))))
			status.add_child(UI.muted(tr("Up next: %s") % ", ".join(names), true))
		if not Play.is_player_window_open():
			status.add_child(UI.muted(tr("The player display is closed – the handout appears as soon as it is opened."), true))
	var secs := UI.spin(0, 600, 5, _seconds, func(v: float) -> void:
		_seconds = v
		App.set_setting("play_handout_seconds", v), " s")
	secs.tooltip_text = tr("Hide handouts automatically after this time (0 = until you hide them)")
	status.add_child(UI.form_row(tr("Auto-hide after"), secs, 150))
	_body.add_child(UI.panel(status, "Inset"))
	var given: Dictionary = Play.given_handouts()
	for ch_id: String in given:
		var who := str(Campaigns.get_character(ch_id).get("name", "?"))
		var only := PlayPanel.title_label(tr("Only %s: %s") % [who, str((given[ch_id] as Dictionary).get("title", tr("Handout")))])
		only.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		only.tooltip_text = tr("Shown on this player's phone, not on the player display")
		only.mouse_filter = Control.MOUSE_FILTER_PASS
		_body.add_child(UI.hbox([UI.icon_rect("smartphone", 16, AppTheme.ACCENT), only,
			UI.button(tr("Take back"), "", func() -> void: Play.take_handout(ch_id), "Flat")], 8))
	# ---- scene handouts
	var list: Array = sc.get("handouts", [])
	_body.add_child(UI.label(tr("SCENE HANDOUTS (%d)") % list.size(), "Small"))
	if list.is_empty():
		_body.add_child(UI.muted(tr("This scene has no handouts. Create them in the campaign view or show an image ad hoc below."), true))
	for h in list:
		if h is Dictionary:
			_body.add_child(_row(h, cur))
	_body.add_child(UI.sep())
	_body.add_child(UI.flow([
		UI.button(tr("Image from library …"), "image", func() -> void:
			AssetPicker.pick(self, {"kind": ["image", "handout"]}, func(it: Dictionary) -> void:
				Play.show_handout({"title": str(it.get("name", tr("Image"))), "asset_id": str(it.get("id", "")), "caption": ""}, _seconds), tr("Choose an image for the players"))),
		_atlas_button(str(sc.get("campaign_id", ""))),
		UI.button(tr("Show text …"), "type", _show_text),
	], 6))


func _row(h: Dictionary, cur: Dictionary) -> Control:
	var showing: bool = not cur.is_empty() and str(cur.get("id", "")) == str(h.get("id", "?"))
	var thumb := TextureRect.new()
	thumb.custom_minimum_size = UI.sv(56, 42)
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	thumb.clip_contents = true
	var asset := str(h.get("asset_id", ""))
	if not asset.is_empty() and Library.has_item(asset):
		Library.request_thumbnail(asset, func(tex: Variant) -> void:
			if is_instance_valid(thumb) and tex is Texture2D:
				thumb.texture = tex, 128)
		thumb.tooltip_text = str(h.get("title", tr("Handout")))
		LibHover.attach(thumb, func(_at: Vector2) -> Variant: return asset)
	else:
		thumb.texture = UI.icon("file-text", 24, AppTheme.MUTED)
		thumb.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	var title := PlayPanel.title_label(str(h.get("title", tr("Handout"))))
	var sub := UI.label(tr("shown") if bool(h.get("shown", false)) else tr("not shown yet"), "Small")
	if bool(h.get("shown", false)):
		sub.add_theme_color_override("font_color", AppTheme.SUCCESS)
	var texts := UI.vbox([title, sub], 0)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var show := UI.icon_button("eye-off" if showing else "cast", I18n.t("Hide##handout") if showing else tr("Show to the players"), func() -> void:
		if showing:
			Play.clear_handout()
		else:
			Play.show_handout(h, _seconds))
	var queue := UI.icon_button("list-plus", tr("Show after the current handout (queue)"), func() -> void: Play.queue_handout(h, _seconds))
	queue.disabled = cur.is_empty() or showing
	var row := UI.hbox([thumb, texts, queue, show], 8)
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8.0, AppTheme.ACCENT if showing else AppTheme.BORDER, 1.5 if showing else 1.0, 8.0, 6.0))
	p.add_child(row)
	p.mouse_default_cursor_shape = Control.CURSOR_DRAG
	p.tooltip_text = tr("Drag onto the map: a marker that opens it · onto a player's name: only on that phone")
	p.set_drag_forwarding(func(_at: Vector2) -> Variant:
		DragCard.put(p, str(h.get("title", tr("Handout"))), thumb.texture if not asset.is_empty() and thumb.texture != null else "file-text")
		return DragData.handout(h), Callable(), Callable())
	return p


func _show_text() -> void:
	var title := UI.line_edit(tr("Heading (optional)"))
	# rich-text editor like every other Markdown field of the app (review finding 10)
	var text := MarkdownEditor.new()
	text.placeholder = tr("Text for the players …")
	text.custom_minimum_size = UI.sv(560, 260)
	text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var box := UI.vbox([title, text], 8)
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	UI.dialog(self, tr("Show text on the player display"), box, func() -> void:
		text.flush()
		var md: String = text.text
		if md.strip_edges().is_empty() and title.text.strip_edges().is_empty():
			return
		Play.show_handout({"title": title.text.strip_edges() if not title.text.strip_edges().is_empty() else tr("Text"), "text": md, "caption": title.text.strip_edges()}, _seconds), I18n.t("Show##play"), 600, 380)


func _atlas_button(cid: String) -> Button:
	var b := UI.button(tr("World map …"), "globe", _show_atlas)
	b.visible = CampaignSettings.module_on(cid, "atlas")
	return b


## Show one of the campaign's world maps with the revealed places.
func _show_atlas() -> void:
	var cid := str(Play.active_scene().get("campaign_id", ""))
	var maps := Atlas.maps(cid)
	var items: Array = []
	for m: Dictionary in maps:
		items.append([str(m["name"]), "globe", func() -> void: AtlasPanel.present(cid, str(m["id"]))])
	if items.is_empty():
		items.append([tr("This campaign has no world map yet"), "info", Callable()])
	items.append_array([null, [tr("Open world maps"), "arrow-right", func() -> void: App.navigate("play", {"world": true})]])
	UI.context_menu(self, items)
