extends ScrollContainer
## Detail form of one player (name, contact, color, notes, active) + their characters as cards.
## Autosaves with a debounce; never rebuilds the fields while the user is typing in them.

signal character_requested(id: String)

const SAVE_DELAY := 0.6

var _id := ""
var _doc: Dictionary = {}
var _dirty := false
var _saving := false
var _stale := false
var _timer: Timer
var _stale_timer: Timer
var _body: VBoxContainer
var _fields: VBoxContainer
var _cards: HFlowContainer
var _cards_title: Label
var _cards_dirty := false


func _init() -> void:
	SoftEdge.on(self)
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body = UI.vbox([], 14)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(UI.margin(_body, 0, 14, 4))
	(get_child(0) as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# the first card lines up with the top edge of the list on the left
	(get_child(0) as Control).add_theme_constant_override("margin_top", 0)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = SAVE_DELAY
	_timer.timeout.connect(flush)
	add_child(_timer)
	_stale_timer = Timer.new()
	_stale_timer.wait_time = 0.5
	_stale_timer.timeout.connect(_check_stale)
	add_child(_stale_timer)
	visibility_changed.connect(func() -> void:
		if _cards_dirty and is_visible_in_tree():
			_refresh_cards())


func current_id() -> String:
	return _id


## Show a player ("" or unknown id clears the panel). Pending edits of the previous one are saved.
func edit(id: String) -> void:
	flush()
	_doc = Campaigns.get_player(id)
	_id = id if not _doc.is_empty() else ""
	_stale = false
	_stale_timer.stop()
	_rebuild()
	scroll_vertical = 0


## Drop the current player without saving (used after deletion).
func clear() -> void:
	_dirty = false
	_timer.stop()
	_id = ""
	_doc = {}
	UI.clear(_body)


## Write pending changes now.
func flush() -> void:
	_timer.stop()
	if not _dirty:
		return
	_dirty = false
	if _id.is_empty() or Campaigns.get_player(_id).is_empty():
		return
	_saving = true
	Campaigns.save_player(_doc)
	_saving = false


## Called by the view for every Campaigns.changed.
func sync(kind: String, changed_id: String) -> void:
	if _id.is_empty() or _saving:
		return
	if kind == "player" and (changed_id == _id or changed_id.is_empty()):
		var fresh: Dictionary = Campaigns.get_player(_id)
		if fresh.is_empty():
			clear()
			return
		_doc = fresh
		if PeopleUtil.has_focus_inside(_fields):
			_stale = true
			_stale_timer.start()
		else:
			_rebuild()
	elif kind == "character":
		_refresh_cards()


## Called by the view when the Library index changed (portrait thumbnails).
func library_changed() -> void:
	if not _id.is_empty():
		_refresh_cards()


func _check_stale() -> void:
	if not _stale or _id.is_empty():
		_stale_timer.stop()
		return
	if not PeopleUtil.has_focus_inside(_fields):
		_stale = false
		_stale_timer.stop()
		_rebuild()


func _touch() -> void:
	_dirty = true
	_timer.start()


func _rebuild() -> void:
	UI.clear(_body)
	_fields = null
	_cards = null
	if _doc.is_empty():
		return
	var color := UI.color_button(str(_doc.get("color", "#e0a84a")), func(c: String) -> void:
		_doc["color"] = c
		_touch())
	color.tooltip_text = tr("Player color (lists, token frames)")
	var name_edit := UI.line_edit(tr("Name"), str(_doc.get("name", "")), func(t: String) -> void:
		_doc["name"] = t
		_touch())
	name_edit.add_theme_font_size_override("font_size", UI.s(18))
	var active := UI.toggle(tr("Active"), bool(_doc.get("active", true)), func(on: bool) -> void:
		_doc["active"] = on
		_touch())
	active.tooltip_text = tr("Inactive players are kept but greyed out.")
	PeopleUtil.style_check(active)
	var contact := UI.line_edit(tr("Email, phone, Discord …"), str(_doc.get("contact", "")), func(t: String) -> void:
		_doc["contact"] = t
		_touch())
	var notes := UI.text_edit(str(_doc.get("notes", "")), tr("Preferences, boundaries, availability …"), 110, func(t: String) -> void:
		_doc["notes"] = t
		_touch())
	_fields = UI.vbox([
		UI.hbox([color, name_edit, active], 10),
		UI.form_row(tr("Contact"), contact, 90),
		UI.form_row(tr("Notes"), notes, 90),
	], 10)
	# label of the multi-line field sits at its first line, not at its vertical centre
	var notes_label := _fields.get_child(2).get_child(0) as Control
	notes_label.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	notes_label.custom_minimum_size.y = UI.s(30)
	(notes_label as Label).vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_body.add_child(UI.panel(_fields, "Card"))

	_cards_title = UI.h2(tr("Characters"))
	var assign := UI.button(tr("Assign existing"), "link", _assign_menu, "Flat", tr("Assign a character that has no player"))
	var create := UI.button(tr("New character"), "plus", _quick_create)
	_cards_title.clip_text = true
	_cards_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(UI.hbox([_cards_title, assign, create]))
	_cards = UI.flow([], 12)
	_body.add_child(_cards)
	_refresh_cards()

	_body.add_child(UI.sep())
	var del := UI.button(tr("Delete player"), "trash-2", _delete, "Danger")
	var created := PeopleUtil.date_text(str(_doc.get("created", "")))
	var info := UI.muted((tr("Created on %s") % created) if not created.is_empty() else "")
	info.clip_text = true
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(UI.hbox([info, del]))


func _refresh_cards() -> void:
	if _cards == null or not is_instance_valid(_cards):
		return
	if not is_visible_in_tree():             # hidden tab: rebuild lazily when shown again
		_cards_dirty = true
		return
	_cards_dirty = false
	UI.clear(_cards)
	var chars := Campaigns.characters_of_player(_id)
	_cards_title.text = tr("Characters (%d)") % chars.size() if not chars.is_empty() else tr("Characters")
	if chars.is_empty():
		_cards.add_child(UI.muted(tr("This player has no character yet.")))
		return
	for ch in chars:
		_cards.add_child(_card(ch))


func _card(ch: Dictionary) -> Control:
	var id := str(ch["id"])
	var thumb := TextureRect.new()
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.custom_minimum_size = UI.sv(52, 52)
	thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	thumb.texture = UI.icon("user", 30, AppTheme.FAINT)
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	var asset := str(ch.get("portrait_asset", ""))
	if asset.is_empty():
		asset = str(ch.get("token_asset", ""))
	if not asset.is_empty():
		# weak reference: the card may be rebuilt (freed) before the thumbnail arrives
		var thumb_ref: WeakRef = weakref(thumb)
		var on_thumb := func(t: Texture2D) -> void:
			var target := thumb_ref.get_ref() as TextureRect
			if t != null and target != null:
				target.texture = t
				target.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		Library.request_thumbnail(asset, on_thumb, 128)
	var status := str(ch.get("status", "active"))
	var title := UI.h3(str(ch.get("name", "")))
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.custom_minimum_size.x = UI.s(150)
	var texts := UI.vbox([title, UI.muted(PeopleUtil.summary_line(ch))], 2)
	if status != "active":
		title.add_theme_color_override("font_color", AppTheme.MUTED)
		texts.add_child(UI.label(PeopleUtil.status_label(status), "Small"))
	else:
		texts.add_child(UI.label(tr("AC %d · HP %s") % [Store.i(ch.get("ac", 10)), PeopleUtil.hp_text(ch)], "Small"))
	var row := UI.hbox([thumb, texts], 12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var m := UI.margin(row, 0, 12, 10)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var b := Button.new()
	b.theme_type_variation = "Flat"
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = tr("Open character sheet")
	LibHover.attach(b, func(_at: Vector2) -> Variant: return asset)
	b.custom_minimum_size = UI.sv(250, 76)
	b.pressed.connect(func() -> void: character_requested.emit(id))
	b.add_child(UI.full_rect(m))
	# the button has no layout of its own: grow it with its content so long class lines fit
	var fit := func() -> void:
		if is_instance_valid(b) and is_instance_valid(m):
			var need := m.get_combined_minimum_size()
			b.custom_minimum_size = Vector2(maxf(need.x, UI.s(250)), maxf(need.y, UI.s(76)))
	m.minimum_size_changed.connect(fit)
	fit.call_deferred()
	var p := UI.panel(b, "Card")
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 10, AppTheme.BORDER, 1, 0, 0))
	return p


## sheet v1: with the creation assistant (WizardCreate, P13, loaded by path – design 7.0) a menu offers it next to the
## empty sheet; without it the empty sheet is created right away.
func _quick_create() -> void:
	if _id.is_empty():
		return
	if SheetToolbar.wizard(SheetToolbar.WIZARD_CREATE) != null:
		UI.context_menu(self, quick_create_items())
		return
	_quick_create_empty()


## The entries of the quick create menu: [label, icon, Callable].
func quick_create_items() -> Array:
	var pid := _id
	return [
		[tr("With the assistant …"), "sparkles", func() -> void: SheetToolbar.open_create_wizard(self, {"player_id": pid, "campaign_id": ""})],
		[tr("Empty sheet …"), "file-text", _quick_create_empty],
	]


func _quick_create_empty() -> void:
	if _id.is_empty():
		return
	var pid := _id
	UI.prompt(self, tr("New character"), tr("Character name"), tr("New character"), func(char_name: String) -> void:
		var ch := Model.character(char_name)
		ch["player_id"] = pid
		Campaigns.save_character(ch)
		App.toast(tr("Character “%s” created.") % char_name, "success"))


func _assign_menu() -> void:
	var items: Array = []
	for ch in Campaigns.list_characters():
		if Campaigns.get_player(str(ch.get("player_id", ""))).is_empty():
			var cid := str(ch["id"])
			items.append(["%s — %s" % [ch.get("name", ""), PeopleUtil.class_line(ch)], "", _assign.bind(cid)])
	if items.is_empty():
		App.toast(tr("All characters are already assigned to a player."), "info")
		return
	UI.context_menu(self, items)


func _assign(character_id: String) -> void:
	var ch: Dictionary = Campaigns.get_character(character_id)
	if ch.is_empty() or _id.is_empty():
		return
	ch["player_id"] = _id
	Campaigns.save_character(ch)


func _delete() -> void:
	if _id.is_empty():
		return
	var id := _id
	var n := Campaigns.characters_of_player(id).size()
	var text := tr("Delete “%s”?") % _doc.get("name", "")
	if n > 0:
		text += "\n\n" + (tr("1 character will be kept and will no longer be assigned to a player.") if n == 1 else tr("%d characters will be kept and will no longer be assigned to a player.") % n)
	var on_ok := func() -> void:
		if _id == id:
			clear()
		Campaigns.delete_player(id)
		App.toast(tr("Player deleted."), "info")
	UI.confirm(self, tr("Delete player"), text, on_ok, tr("Delete"))
