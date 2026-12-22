class_name SheetWindow
extends Window
## The character sheet as its own window (design 5.9), opened from Play (token action menu, stat block of a combatant).
##
## A plain, NON-exclusive Window (transient to the main window, UI.sv(1200, 760)) – not UI.dialog, which builds an exclusive
## AcceptDialog that frees itself on close: the map and the initiative stay usable while the sheet is open. One window per
## character is kept in a static map; closing only hides it, so opening the same character again reuses it (and its view).
## While it is hidden its view does not follow the session; it catches up when it is shown again (SheetView.catch_up).
##
## The view kind comes from the place's setting ("sheet_view_play" for place "play", "sheet_view_edit" for "edit") and is
## rebuilt live when that setting changes. The window holds the character's SheetSession (the same live session every other
## sheet of that character uses), so Play's HP / condition changes reach it through the session (Campaigns.changed ->
## session.sync, Play.tokens_changed -> session.refresh). A workspace switch frees every sheet window.

## character id -> SheetWindow
static var _windows: Dictionary = {}
static var _hooked := false

var character_id := ""
## "play" | "edit": the widgets' place and the setting the view kind comes from.
var place := "play"
var session: SheetSession
var view: SheetView
var _host: MarginContainer
var _view_kind := ""
var _stale := false
## The colours the background and the view were built with (a design change reloads the scene, but this window lives on
## under the root – see show_sheet).
var _look := ""


## Opens (or shows again) the sheet window of a character. null when the character is unknown.
static func open(opener: Node, p_character_id: String, p_place: String = "play") -> SheetWindow:
	_ensure_hooks()
	if p_character_id.is_empty() or Campaigns.get_character(p_character_id).is_empty():
		return null
	var w := of(p_character_id)
	if w == null:
		w = SheetWindow.new()
		w.character_id = p_character_id
		w.place = p_place if p_place in ["play", "edit"] else "play"
		_parent_for(opener).add_child(w)
		_windows[p_character_id] = w
	elif w.place != p_place and p_place in ["play", "edit"]:
		w.place = p_place
		w._stale = true
	if not w.show_sheet():
		return null
	return w


## The kept window of a character (shown or hidden), else null.
static func of(p_character_id: String) -> SheetWindow:
	var w: Variant = _windows.get(p_character_id)
	if w is SheetWindow and is_instance_valid(w) and not (w as SheetWindow).is_queued_for_deletion():
		return w
	_windows.erase(p_character_id)
	return null


## Every kept window.
static func all() -> Array[SheetWindow]:
	var out: Array[SheetWindow] = []
	for k: Variant in _windows.keys():
		var w := of(str(k))
		if w != null:
			out.append(w)
	return out


## Frees every sheet window (workspace switch, tests).
static func close_all() -> void:
	for w: SheetWindow in all():
		w._drop_session()
		w.queue_free()
	_windows.clear()


func _init() -> void:
	exclusive = false
	transient = true
	wrap_controls = false
	unresizable = false
	visible = false
	size = Vector2i(UI.sv(1200, 760))
	min_size = Vector2i(UI.sv(640, 420))
	close_requested.connect(hide)
	window_input.connect(_on_window_input)
	var bg := PanelContainer.new()
	bg.name = "Background"
	add_child(bg)
	_apply_look()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_host = MarginContainer.new()
	_host.name = "ViewHost"
	for side: String in ["left", "right", "top", "bottom"]:
		_host.add_theme_constant_override("margin_" + side, UI.s(12))
	bg.add_child(_host)
	App.setting_changed.connect(_on_setting_changed)
	App.language_changed.connect(_on_language_changed)


## Makes sure the session and the view are current and shows the window. -> false when the character is gone.
func show_sheet() -> bool:
	if is_queued_for_deletion():
		return false
	if session == null or session.is_closed() or not is_same(session.doc, Campaigns.get_character(character_id)):
		_drop_session()
		session = SheetSession.open(character_id)
		if session == null:
			hide()
			return false
		session.closed.connect(_on_session_closed)
		session.changed.connect(_on_session_changed)
		_stale = true
	if _look != _look_key():
		# the design changed since the window was built (AppLooks reloads the scene; the kept window survives it)
		_apply_look()
		_stale = true
	if _stale or view == null or not is_instance_valid(view) or _view_kind != view_kind():
		_build_view()
	view.catch_up()
	_update_title()
	if not visible:
		var want := _fitted(size)
		popup_centered(want)
		if size != want:          # popup_centered() falls back to the minimum size: keep the wanted / last size
			size = want
			move_to_center()
	grab_focus()
	return true


## The design colours as a key (background, surface, text, accent).
static func _look_key() -> String:
	return "%s|%s|%s|%s" % [AppTheme.BG.to_html(), AppTheme.SURFACE.to_html(), AppTheme.TEXT.to_html(), AppTheme.ACCENT.to_html()]


## The background in the current design colours.
func _apply_look() -> void:
	_look = _look_key()
	var bg := get_node_or_null("Background") as PanelContainer
	if bg != null:
		bg.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.BG, 0.0))


## The view kind of this window's place from the settings (5.4).
func view_kind() -> String:
	return SheetViews.kind_for("sheet_view_" + place)


## Rebuilds the view (setting / language change, new session).
func _build_view() -> void:
	_stale = false
	for c: Node in _host.get_children():
		_host.remove_child(c)
		c.queue_free()
	view = null
	if session == null:
		return
	_view_kind = view_kind()
	view = SheetViews.make(_view_kind, session, place)
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# table, sidebar and tabs lay themselves out in the window (5.1); paper and the generic view scroll inside it
	if _view_kind in ["table", "sidebar", "tabs"] and not view.has_meta("sheet_missing"):
		_host.add_child(view)
	else:
		_host.add_child(UI.scroll(view))


## The size clamped to the space of the embedding window (a small main window gets a smaller sheet window).
func _fitted(want: Vector2i) -> Vector2i:
	var out := want.max(min_size)
	var parent := get_parent()
	if is_embedded() and parent != null:
		var vp: Viewport = parent if parent is Viewport else parent.get_viewport()
		var room := Vector2i(vp.get_visible_rect().size) if vp != null else Vector2i.ZERO
		if room.x > 0 and room.y > 0:
			out = out.min(room).max(Vector2i(mini(min_size.x, room.x), mini(min_size.y, room.y)))
	return out


## "Name · Species · Class 5 (Subclass) · Background – character sheet": the table view has no identity section.
func _update_title() -> void:
	var nm := str(session.doc.get("name", "")) if session != null else ""
	if not nm.is_empty():
		var who := SheetSnapshot.line(session.doc)
		nm = nm if who.is_empty() else "%s · %s" % [nm, who]
	title = I18n.t("%s – character sheet") % nm if not nm.is_empty() else I18n.t("Character sheet")


func _drop_session() -> void:
	if session != null:
		if session.closed.is_connected(_on_session_closed):
			session.closed.disconnect(_on_session_closed)
		if session.changed.is_connected(_on_session_changed):
			session.changed.disconnect(_on_session_changed)
		session.flush()
	session = null


## The session closed (character deleted, workspace switch): hide; the next open() starts a new session.
func _on_session_closed() -> void:
	_drop_session()
	_stale = true
	if Campaigns.get_character(character_id).is_empty():
		hide()
	elif visible:
		show_sheet.call_deferred()


func _on_session_changed(_keys: Array) -> void:
	_update_title()


func _on_setting_changed(key: String) -> void:
	if key != "sheet_view_" + place:
		return
	_stale = true
	if visible:
		_build_view()


func _on_language_changed() -> void:
	_stale = true
	if visible and session != null:
		_build_view()
		_update_title()


func _on_window_input(e: InputEvent) -> void:
	if e is InputEventKey and (e as InputEventKey).pressed and (e as InputEventKey).keycode == KEY_ESCAPE:
		hide()
		set_input_as_handled()


static func _parent_for(opener: Node) -> Node:
	# the main window keeps the sheet windows alive across dialogs and panels that close
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.root != null:
		return tree.root
	return opener


static func _ensure_hooks() -> void:
	if _hooked:
		return
	_hooked = true
	App.workspace_changed.connect(close_all)
