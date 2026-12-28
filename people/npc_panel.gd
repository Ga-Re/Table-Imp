extends ScrollContainer
## Edit form for one NPC (gengap, wave 8). Autosaves with a debounce like the character sheet and never
## rebuilds itself while the user types in one of its fields.

## Another NPC should be shown (after "Duplicate").
signal npc_requested(id: String)

const SAVE_DELAY := 0.6
## Titles of wiki pages (the NPC's own, its place, its faction): saved when the field is left, never half typed – saving
## renames the page with the links to it, or makes a page for the place.
const TITLES := ["name", "location", "faction"]

var _id := ""
var _doc: Dictionary = {}
var _base: Dictionary = {}               # _doc as last read or saved: what differs was edited here
var _typed: Dictionary = {}              # key of TITLES -> text of a field that still has the focus
var _dirty := false
var _saving := false
var _stale := false
var _timer: Timer
var _stale_timer: Timer
var _body: VBoxContainer
var _notes: MarkdownEditor
var _campaign_box: HFlowContainer
var _links_box: VBoxContainer
var _sb_box: HBoxContainer
var _thumb_refresh: Callable = Callable()


func _init() -> void:
	SoftEdge.on(self)
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body = UI.vbox([], 12)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var m := UI.margin(_body, 0, 14, 4)
	m.add_theme_constant_override("margin_top", 0)
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(m)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = SAVE_DELAY
	_timer.timeout.connect(_save)
	add_child(_timer)
	App.workspace_leaving.connect(flush)
	NpcStore.bus().changed.connect(sync)
	_stale_timer = Timer.new()
	_stale_timer.wait_time = 0.5
	_stale_timer.timeout.connect(_check_stale)
	add_child(_stale_timer)


func _exit_tree() -> void:
	flush()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		flush()


func current_id() -> String:
	return _id


## Show an NPC ("" or unknown id clears the form). Pending edits of the previous one are saved.
func edit(id: String) -> void:
	flush()
	_doc = NpcStore.get_npc(id)
	_id = id if not _doc.is_empty() else ""
	if not _doc.is_empty():
		NpcStore.normalize(_doc)
	_base = _doc.duplicate(true)
	_stale = false
	_stale_timer.stop()
	_rebuild()
	scroll_vertical = 0


func clear() -> void:
	_dirty = false
	_timer.stop()
	_stale = false
	_id = ""
	_doc = {}
	_base = {}
	_typed.clear()
	_notes = null
	UI.clear(_body)


## Write pending changes now, also a name that is still being typed.
func flush() -> void:
	if _notes != null and is_instance_valid(_notes):
		_notes.flush()
	for key: String in _typed.keys():
		if str(_doc.get(key, "")) != str(_typed[key]):
			_put(key, _typed[key])
	_typed.clear()
	_save()


func _save() -> void:
	_timer.stop()
	if not _dirty:
		return
	_dirty = false
	var now := NpcStore.get_npc(_id) if not _id.is_empty() else {}
	if now.is_empty():
		return
	_take(now)
	_saving = true
	NpcStore.save(_doc)                      # the same dictionary goes on: the fields and the actions card write into it
	_base = _doc.duplicate(true)
	_saving = false


## NpcStore.bus().changed.
func sync(changed_id: String) -> void:
	if _id.is_empty() or _saving or (not changed_id.is_empty() and changed_id != _id):
		return
	var fresh := NpcStore.get_npc(_id)
	if fresh.is_empty():
		clear()
		return
	if _notes != null and is_instance_valid(_notes):
		_notes.flush()
	_take(fresh)
	if PeopleUtil.has_focus_inside(self):
		_stale = true
		_stale_timer.start()
	else:
		_rebuild()


## The values of the store; what was edited here and is not saved yet stays.
func _take(fresh: Dictionary) -> void:
	NpcStore.normalize(fresh)
	for k: Variant in fresh:
		if _doc.get(k) == _base.get(k) and _doc.get(k) != fresh[k]:
			_doc[k] = fresh[k]
	_base = fresh.duplicate(true)


## Campaign list changed (names / new campaigns).
func campaigns_changed() -> void:
	_refresh_campaign_chips()


func library_changed() -> void:
	if _thumb_refresh.is_valid():
		_thumb_refresh.call()


func _check_stale() -> void:
	if not _stale or _id.is_empty():
		_stale_timer.stop()
		return
	if not PeopleUtil.has_focus_inside(self):
		_stale = false
		_stale_timer.stop()
		_rebuild()


func _touch() -> void:
	_dirty = true
	if _timer.is_inside_tree():
		_timer.start()


func _put(key: String, value: Variant) -> void:
	_typed.erase(key)
	_doc[key] = value
	_touch()

# ================================================================ build

func _rebuild() -> void:
	var keep_scroll := scroll_vertical
	if _notes != null and is_instance_valid(_notes):
		_notes.flush()
	_notes = null
	_thumb_refresh = Callable()
	UI.clear(_body)
	if _doc.is_empty():
		return
	NpcStore.normalize(_doc)
	_body.add_child(_build_identity())
	_body.add_child(_build_roleplay())
	_body.add_child(_build_statblock())
	_body.add_child(_build_campaigns())
	_body.add_child(_build_links())
	_body.add_child(_card(tr("In conversation"), NpcActions.editor(self, _doc, _touch)))
	_body.add_child(_build_notes())
	_body.add_child(_build_footer())
	set_deferred("scroll_vertical", keep_scroll)


func _card(title: String, content: Control) -> Control:
	return UI.card(title, content)


func _field(title: String, control: Control, min_w: float = 130.0, expand: bool = true) -> VBoxContainer:
	var v := UI.vbox([UI.label(title, "Small"), control], 3)
	v.custom_minimum_size.x = UI.s(min_w)
	if expand:
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return v


func _text(key: String, placeholder: String = "") -> LineEdit:
	var e := UI.line_edit(placeholder, str(_doc.get(key, "")))
	if TITLES.has(key):
		e.text_changed.connect(func(t: String) -> void: _typed[key] = t)
		e.text_submitted.connect(func(_t: String) -> void: flush())
		e.focus_exited.connect(func() -> void:
			if _typed.has(key):
				flush())
	else:
		e.text_changed.connect(func(t: String) -> void: _put(key, t))
	e.name = "Npc_" + key
	e.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return e


## Free text with a menu of the values other NPCs use (factions, locations …).
func _suggest(key: String, placeholder: String) -> Control:
	var e := _text(key, placeholder)
	var b := UI.icon_button("chevron-down", tr("Values used by other NPCs"), Callable(), 14)
	b.visible = not NpcStore.values_of(key).is_empty()
	var owner_id := _id
	b.pressed.connect(func() -> void:
		var items: Array = []
		for v in NpcStore.values_of(key):
			var value := v
			items.append([value, "", func() -> void:
				if _id == owner_id and is_instance_valid(e):
					e.text = value
					_put(key, value)])
		if not items.is_empty():
			UI.context_menu(self, items.slice(0, 40)))
	return UI.hbox([e, b], 2)


func _build_identity() -> Control:
	var portrait := UI.vbox([_portrait_slot(), _token_slot()], 8)   # token art (A3): the token well under the portrait
	portrait.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var name_edit := _text("name", tr("NPC name"))
	name_edit.add_theme_font_size_override("font_size", UI.s(20))
	var att_items: Array = []
	for a in NpcStore.ATTITUDES:
		att_items.append([NpcStore.attitude_label(a), a])
	var attitude := UI.option(att_items, str(_doc.get("attitude", "")), func(v: Variant) -> void:
		_put("attitude", str(v))
		flush()
		if _thumb_refresh.is_valid():
			_thumb_refresh.call())   # token art (A3): the token's ring colour follows the attitude
	attitude.tooltip_text = tr("Attitude towards the party")
	var st_items: Array = []
	for s in NpcStore.STATUSES:
		st_items.append([NpcStore.status_label(s), s])
	var status := UI.option(st_items, str(_doc.get("status", "alive")), func(v: Variant) -> void:
		_put("status", str(v))
		flush())
	var fields := UI.flow([
		_field(tr("Species"), _text("species", tr("e.g. Dwarf")), 140),
		_field(tr("Gender"), _text("gender"), 100),
		_field(tr("Age"), _text("age"), 100),
		_field(tr("Occupation / role"), _suggest("occupation", tr("e.g. Innkeeper")), 160),
		_field(tr("Location"), _suggest("location", tr("Where to find them")), 160),
		_field(tr("Faction"), _suggest("faction", tr("Affiliation")), 160),
		_field(tr("Attitude"), attitude, 120, false),
		_field(tr("Status"), status, 120, false),
	], 10)
	var tags := UI.line_edit(tr("Tags, separated by commas"), ", ".join(PackedStringArray(_doc.get("tags", []))), func(t: String) -> void:
		var out: Array = []
		for p in t.split(","):
			if not p.strip_edges().is_empty() and not out.has(p.strip_edges()):
				out.append(p.strip_edges())
		_put("tags", out))
	tags.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var right := UI.vbox([name_edit, fields, _field(tr("Tags"), tags)], 10)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.panel(UI.hbox([portrait, right], 16), "Card")


func _build_roleplay() -> Control:
	var box := UI.vbox([], 8)
	for f: Array in NpcStore.TEXT_FIELDS:
		var key := str(f[0])
		var te := UI.text_edit(str(_doc.get(key, "")), "", 44, func(t: String) -> void: _put(key, t))
		te.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		te.scroll_fit_content_height = true
		te.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var title := I18n.t(str(f[1]))
		var label := UI.label(title, "Small")
		if key == "secret":
			label = UI.label(tr("%s (only you see this)") % title, "Small")
		box.add_child(UI.vbox([label, te], 3))
	return _card(tr("Roleplay"), box)


func _build_statblock() -> Control:
	_sb_box = UI.hbox([], 8)
	_refresh_statblock()
	return _card(tr("Stat block"), UI.vbox([_sb_box,
		UI.muted(tr("Link an enemy from your bestiary or a compendium monster, e.g. “Guard” or “Mage”, for combat."), true)], 6))


func _refresh_statblock() -> void:
	if _sb_box == null or not is_instance_valid(_sb_box):
		return
	UI.clear(_sb_box)
	var sb: Dictionary = _doc.get("statblock", {})
	var ref := str(sb.get("ref", ""))
	if ref.is_empty():
		_sb_box.add_child(UI.muted(tr("No stat block linked.")))
		_sb_box.add_child(UI.spacer())
		_sb_box.add_child(UI.button(tr("Link stat block …"), "link", _pick_statblock, "Flat"))
		return
	var rec := EnemyDB.record(ref)
	var name := str(sb.get("name", ""))
	var l := UI.label(name if rec.is_empty() else "%s · %s %s" % [rec.get("name", name), tr("CR"), rec.get("cr", "?")])
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.clip_text = true
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sb_box.add_child(UI.icon_rect("skull", 16, AppTheme.MUTED))
	_sb_box.add_child(l)
	if rec.is_empty():
		_sb_box.add_child(UI.muted(tr("(no longer available)")))
	else:
		_sb_box.add_child(UI.button(tr("Open"), "external-link", func() -> void:
			# bestiary merge (December 2026): monsters and own enemies live in the compendium
			App.navigate("compendium", {"type": "monster", "ref": ref}), "Flat", tr("Show it in the compendium")))
	_sb_box.add_child(UI.button(tr("Change …"), "link", _pick_statblock, "Flat"))
	_sb_box.add_child(UI.icon_button("x", tr("Remove the link"), func() -> void:
		_put("statblock", {"ref": "", "name": ""})
		flush()
		_refresh_statblock(), 14))


func _pick_statblock() -> void:
	var owner_id := _id
	NpcPicker.pick_statblock(self, func(ref: String, name: String) -> void:
		if _id != owner_id:
			return
		_put("statblock", {"ref": ref, "name": name})
		flush()
		_refresh_statblock())


func _build_campaigns() -> Control:
	_campaign_box = UI.flow([], 6)
	_refresh_campaign_chips()
	return _card(tr("Campaigns"), _campaign_box)


func _refresh_campaign_chips() -> void:
	if _campaign_box == null or not is_instance_valid(_campaign_box) or _id.is_empty():
		return
	UI.clear(_campaign_box)
	var campaigns := Campaigns.list_campaigns()
	if campaigns.is_empty():
		_campaign_box.add_child(UI.muted(tr("No campaigns yet. You create campaigns under “Campaigns”.")))
		return
	for c in campaigns:
		var cid := str(c["id"])
		var chip := UI.chip(str(c["name"]), (_doc.get("campaign_ids", []) as Array).has(cid), func(on: bool) -> void:
			var ids: Array = _doc["campaign_ids"]
			if on and not ids.has(cid):
				ids.append(cid)
			elif not on:
				ids.erase(cid)
			_touch()
			flush())
		chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		PeopleUtil.style_chip(chip)
		chip.tooltip_text = tr("This NPC appears in this campaign")
		_campaign_box.add_child(chip)


func _build_links() -> Control:
	_links_box = UI.vbox([], 4)
	_refresh_links()
	var link := UI.button(tr("Link note …"), "link", func() -> void:
		var owner_id := _id
		NpcPicker.pick_note(self, func(note_id: String) -> void:
			if _id == owner_id:
				flush()
				NpcStore.link_note(_id, note_id, true)), "Flat")
	var create := UI.button(tr("New note"), "notebook-pen", func() -> void:
		flush()
		var n := NpcStore.create_note(_id)
		if not n.is_empty():
			App.toast(tr("Note “%s” created and linked.") % str(n.get("title", "")), "success"), "Flat", tr("Creates a note with this NPC's details and links it"))
	return _card(tr("Linked notes"), UI.vbox([_links_box, UI.hbox([link, create], 6)], 6))


func _refresh_links() -> void:
	if _links_box == null or not is_instance_valid(_links_box):
		return
	UI.clear(_links_box)
	var ids: Array = _doc.get("note_ids", [])
	var any := false
	for nid: Variant in ids:
		var n: Dictionary = Notes.get_note(str(nid)) if Notes.has_note(str(nid)) else {}
		if n.is_empty():
			continue
		any = true
		var note_id := str(nid)
		var open := UI.button(str(n.get("title", "?")), "file-text", func() -> void: App.navigate("notes", {"note_id": note_id}), "Flat", tr("Open the note"))
		open.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		open.alignment = HORIZONTAL_ALIGNMENT_LEFT
		open.clip_text = true
		open.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var un := UI.icon_button("x", tr("Unlink (the note stays)"), func() -> void:
			flush()
			NpcStore.link_note(_id, note_id, false), 14)
		_links_box.add_child(UI.hbox([open, un], 4))
	if not any:
		_links_box.add_child(UI.muted(tr("No linked notes.")))


func _build_notes() -> Control:
	_notes = MarkdownEditor.new()
	_notes.custom_minimum_size.y = UI.s(240)
	_notes.text = str(_doc.get("notes", ""))
	_notes.set_mode("edit" if str(_doc.get("notes", "")).is_empty() else "split")
	var owner_id := _id
	_notes.text_changed.connect(func(t: String) -> void:
		if _id == owner_id:
			_put("notes", t))
	return _card(tr("Notes"), _notes)


func _build_footer() -> Control:
	var info := UI.muted(tr("Last changed: %s") % PeopleUtil.datetime_text(str(_doc.get("updated", ""))))
	info.clip_text = true
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var copy := UI.button(tr("Copy"), "copy", func() -> void:
		flush()
		DisplayServer.clipboard_set(NpcStore.to_markdown(_doc))
		App.toast(tr("Copied to the clipboard."), "success"), "Flat", tr("Copy as Markdown"))
	var dup := UI.button(tr("Duplicate"), "copy", _duplicate, "Flat")
	var del := UI.button(tr("Delete NPC"), "trash-2", _delete, "Danger")
	var page := UI.button(tr("Wiki page"), "book-open", func() -> void:
		flush()
		var pid := str(NpcStore.get_npc(_id).get("page_id", ""))
		if not pid.is_empty():
			App.navigate("wiki", {"page_id": pid}), "Flat", tr("The NPC's page in the wiki of its world: connections, what the players know"))
	page.visible = not str(_doc.get("page_id", "")).is_empty()
	var pack := UI.button(tr("Export as package …"), "package", func() -> void:   # wiki stage 6
		flush()
		PkgBuildDialog.open(self, [["npcs", _id]]), "Flat")
	return UI.flow([info, page, copy, pack, dup, del], 6)


func _duplicate() -> void:
	flush()
	var c := NpcStore.duplicate_npc(_id)
	if not c.is_empty():
		App.toast(tr("NPC duplicated."), "success")
		npc_requested.emit(str(c["id"]))


func _delete() -> void:
	if _id.is_empty():
		return
	var id := _id
	UI.confirm(self, tr("Delete NPC"), tr("Delete “%s” with its wiki page? Linked notes stay.") % _doc.get("name", ""), func() -> void:
		if _id == id:
			clear()
		NpcStore.delete(id)
		App.toast(tr("NPC deleted."), "info"), tr("Delete"))


## Portrait well bound to `portrait_asset` (library image; right-click removes).
func _portrait_slot() -> Control:
	var btn := Button.new()
	btn.theme_type_variation = "Flat"
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = UI.sv(104, 132)
	btn.clip_contents = true
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.tooltip_text = tr("Choose a portrait from the library (right-click to remove)")
	LibHover.attach(btn, func(_at: Vector2) -> Variant: return str(_doc.get("portrait_asset", "")))
	var frame := AppTheme.frame(AppTheme.BG, 8, AppTheme.BORDER, 1, 0, 0)
	btn.add_theme_stylebox_override("normal", frame)
	btn.add_theme_stylebox_override("pressed", frame)
	btn.add_theme_stylebox_override("hover", AppTheme.frame(AppTheme.BG, 8, AppTheme.ACCENT_DIM, 1, 0, 0))
	var placeholder := UI.icon_rect("user", 30, AppTheme.FAINT)
	btn.add_child(UI.full_rect(placeholder))
	var tex := TextureRect.new()
	tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(UI.full_rect(tex))
	var k := UI.s(2)
	tex.offset_left = k
	tex.offset_top = k
	tex.offset_right = -k
	tex.offset_bottom = -k
	var remove := UI.icon_button("x", tr("Remove portrait"), Callable(), 13)
	var refresh := func() -> void:
		if not is_instance_valid(tex):
			return
		var asset := str(_doc.get("portrait_asset", ""))
		tex.texture = null
		placeholder.visible = true
		remove.visible = not asset.is_empty()
		if asset.is_empty():
			return
		var tex_ref: WeakRef = weakref(tex)
		var ph_ref: WeakRef = weakref(placeholder)
		Library.request_thumbnail(asset, func(t: Texture2D) -> void:
			var target := tex_ref.get_ref() as TextureRect
			if t != null and target != null and str(_doc.get("portrait_asset", "")) == asset:
				target.texture = t
				var ph := ph_ref.get_ref() as Control
				if ph != null:
					ph.visible = false, 256)
	var assign := func(asset: String) -> void:
		_put("portrait_asset", asset)
		flush()
		if _thumb_refresh.is_valid():
			_thumb_refresh.call()   # the token well shows the portrait's crop too
	var owner_id := _id
	var chosen := func(item: Dictionary) -> void:
		if _id == owner_id and item.has("id") and is_instance_valid(btn):
			assign.call(str(item["id"]))
	btn.pressed.connect(func() -> void: AssetPicker.pick(self, {"kind": "image", "category": "portrait"}, chosen, tr("Choose portrait")))
	AssetPicker.drop_on(btn, {"kind": "image", "category": "portrait"}, chosen)
	btn.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT and not str(_doc.get("portrait_asset", "")).is_empty():
			assign.call(""))
	remove.pressed.connect(func() -> void: assign.call(""))
	_thumb_refresh = refresh
	refresh.call()
	var caption := UI.hbox([UI.label(tr("Portrait"), "Small"), UI.spacer(), remove], 2)
	caption.custom_minimum_size.y = UI.s(24)
	return UI.vbox([btn, caption], 2)


## Token art (A3): the token well bound to `token_asset` — it shows the token the NPC gets on the map (TokenArt.of_npc:
## its token, else a round crop of its portrait, else its stat block type's art) in the attitude's ring colour.
## Click: choose a token picture; right-click / x: remove it; "Crop from portrait …" chooses the crop (token_crop).
func _token_slot() -> Control:
	var btn := Button.new()
	btn.name = "TokenWell"
	btn.theme_type_variation = "Flat"
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = UI.sv(72, 72)
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.tooltip_text = tr("Choose a token from the library (right-click to remove)")
	btn.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	btn.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	btn.add_theme_stylebox_override("hover", AppTheme.frame(Color(0, 0, 0, 0), 36, AppTheme.ACCENT_DIM, 1, 0, 0))
	LibHover.attach(btn, func(_at: Vector2) -> Variant: return str(TokenArt.of_npc(_doc).get("asset_id", "")))
	var view := CropDialog.round_view(72)
	view.name = "TokenView"
	btn.add_child(UI.full_rect(view))
	var remove := UI.icon_button("x", tr("Remove token"), Callable(), 13)
	var crop := UI.icon_button("scan", tr("Crop from portrait …"), Callable(), 13)
	crop.name = "CropToken"
	var paint := func() -> void:
		if not is_instance_valid(view):
			return
		var art := TokenArt.of_npc(_doc)
		view.show_art(str(art.get("asset_id", "")), art.get("art_crop", {}), _ring_color())
		remove.visible = not str(_doc.get("token_asset", "")).is_empty()
		crop.visible = str(_doc.get("token_asset", "")).is_empty() and not str(_doc.get("portrait_asset", "")).is_empty()
	var assign := func(key: String, value: Variant) -> void:
		_put(key, value)
		flush()
		paint.call()
	var owner_id := _id
	var chosen := func(item: Dictionary) -> void:
		if _id == owner_id and item.has("id") and is_instance_valid(btn):
			assign.call("token_asset", str(item["id"]))
	btn.pressed.connect(func() -> void: AssetPicker.pick(self, {"kind": "image", "category": ["token", "portrait"]}, chosen, tr("Choose token")))
	AssetPicker.drop_on(btn, {"kind": "image", "category": ["token", "portrait"]}, chosen)
	btn.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT and not str(_doc.get("token_asset", "")).is_empty():
			assign.call("token_asset", ""))
	remove.pressed.connect(func() -> void: assign.call("token_asset", ""))
	crop.pressed.connect(func() -> void: crop_token(func() -> void: paint.call()))
	var prev := _thumb_refresh
	_thumb_refresh = func() -> void:
		if prev.is_valid():
			prev.call()
		paint.call()
	paint.call()
	var caption := UI.hbox([UI.label(tr("Token"), "Small"), UI.spacer(), crop, BlendDialog.follow_button(self, func() -> String: return str(_doc.get("token_asset", "")), remove), remove], 2)   # B2: remove background
	caption.custom_minimum_size.y = UI.s(24)
	var box := UI.vbox([btn, caption], 2)
	box.name = "TokenSlot"
	return box


## "Crop from portrait …": the crop dialog for the NPC's portrait; saves token_crop (then = after saving).
func crop_token(then: Callable = Callable()) -> void:
	var portrait := str(_doc.get("portrait_asset", ""))
	if portrait.is_empty():
		return
	var owner_id := _id
	CropDialog.open(self, portrait, _doc.get("token_crop", {}) if _doc.get("token_crop") is Dictionary else {}, func(c: Dictionary) -> void:
		if _id != owner_id:
			return
		_put("token_crop", c)
		flush()
		if then.is_valid():
			then.call(), _ring_color())


## The ring colour of the NPC's tokens (its attitude; unknown = neutral).
func _ring_color() -> Color:
	return MapToken.DISPOSITION_COLORS.get(SceneFigures.disposition_of(str(_doc.get("attitude", ""))), MapToken.DISPOSITION_COLORS["neutral"])
