class_name PlayActionMenu
extends PanelContainer
## Small in-window action popover of the play view (ARCHITECTURE §6f "object interactions"): opens
## next to a clicked token / object / door / light / sound / note or map point. Built from
## MapView.get_actions() (via Play.item_actions) plus play actions (HP ± , conditions, ping, TV view,
## initiative, remove). Not modal: Esc or a click elsewhere closes it, the map stays usable; the
## content follows state changes and the camera. Keyboard: Tab / arrow keys move, Enter runs.

signal closed

const WIDTH := 248.0
const QUICK_CONDITIONS: Array[String] = ["Prone", "Poisoned", "Frightened", "Restrained", "Stunned", "Unconscious"]

var view: MapView
var kind := ""          # token | object | light | sound | wall | region | note | map | runtime | multi (wave 12)
var item_id := ""
var anchor := Vector2.ZERO   # map position the menu belongs to

var _box: VBoxContainer
var _scroll: ScrollContainer
var _cond_open := false
var _link_open := false
var _layer_open := false   # multiselect: the group menu's "To layer" fold
var _rebuild_queued := false
var _tween: Tween
var _ask: Dictionary = {}   # kind "ask": {title, sub, icon, actions}
## Optional hook of the play view: func(map_pos: Vector2) -> void ("Random encounter here").
var encounter_here := Callable()
## linking: paste at a map position (the play view: system-clipboard picture → layer wheel, else the copied items)
var paste_here := Callable()
## Optional hook: func(kind: String, id: String, action_id: String) -> void for `ui` actions (notes).
var on_ui_action := Callable()


func _init() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	z_index = 20
	add_theme_stylebox_override("panel", AppTheme.frame(Color(AppTheme.SURFACE2, 0.98), 10.0, AppTheme.BORDER, 1.0, 8.0, 8.0))
	_box = UI.vbox([], 2)
	_box.custom_minimum_size.x = UI.s(WIDTH)
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# small windows: the menu never grows past the map area, it scrolls instead
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.add_child(_box)
	add_child(_scroll)


func _ready() -> void:
	Play.item_state_changed.connect(func(_k: String, _i: String) -> void: _refresh())
	Play.tokens_changed.connect(_refresh)
	Play.initiative_changed.connect(_refresh)
	Play.scene_changed.connect(close)
	Play.selection_set_changed.connect(_on_selection)   # multiselect: the group menu follows the selection
	Play.items.selection_changed.connect(_on_selection)


func _on_selection() -> void:
	if kind == "multi":
		_refresh()


func setup(p_view: MapView) -> void:
	view = p_view
	view.view_changed.connect(_follow)


func is_open() -> bool:
	return visible


## Open for a map item. screen_pos: MapView-local pixel position of the click.
func open_item(p_kind: String, p_id: String, map_pos: Vector2, screen_pos: Vector2) -> void:
	kind = "wall" if p_kind == "door" else p_kind
	item_id = p_id
	anchor = map_pos
	_cond_open = false
	_open(screen_pos)


## Open for an empty map point (region actions, ping, TV view, party marker, reveal, encounter).
func open_map(map_pos: Vector2, screen_pos: Vector2) -> void:
	kind = "map"
	item_id = ""
	anchor = map_pos
	_open(screen_pos)


## A short question at a map point (walk tool: "Go up to …?"): title, sub line and actions [[text, icon, fn, tooltip]]; every
## action closes the menu first.
func open_ask(map_pos: Vector2, screen_pos: Vector2, title: String, sub: String, icon: String, actions: Array) -> void:
	kind = "ask"
	item_id = ""
	anchor = map_pos
	_ask = {"title": title, "sub": sub, "icon": icon, "actions": actions}
	_open(screen_pos)


func close() -> void:
	if not visible:
		return
	visible = false
	kind = ""
	item_id = ""
	closed.emit()


func _open(screen_pos: Vector2) -> void:
	_build()
	if _box.get_child_count() == 0:
		close()
		return
	visible = true
	_place(screen_pos)
	if not App.is_headless():
		modulate.a = 0.0
		scale = Vector2(0.96, 0.96)
		pivot_offset = Vector2.ZERO
		if _tween != null and _tween.is_valid():
			_tween.kill()
		_tween = create_tween().set_parallel(true)
		_tween.tween_property(self, "modulate:a", 1.0, 0.09)
		_tween.tween_property(self, "scale", Vector2.ONE, 0.11).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	# no automatic focus: Space stays "next turn" for mouse users; Tab / arrow keys enter the menu


func _focus_inside() -> bool:
	var f := get_viewport().gui_get_focus_owner() if get_viewport() != null else null
	return f != null and is_ancestor_of(f)


func _focus_first() -> void:
	if not visible:
		return
	for b in _buttons():
		if not b.disabled:
			b.grab_focus()
			return


func _buttons() -> Array[Button]:
	var out: Array[Button] = []
	_collect(_box, out)
	return out


func _collect(n: Node, out: Array[Button]) -> void:
	for c in n.get_children():
		if c is Button and (c as Button).is_visible_in_tree() and (c as Button).focus_mode != Control.FOCUS_NONE:
			out.append(c)
		_collect(c, out)


## Next to the click: right of it, left if there is no room, clamped into the parent.
func _place(screen_pos: Vector2) -> void:
	var host := get_parent() as Control
	var area := host.size if host != null else Vector2(1e6, 1e6)
	var content := _box.get_combined_minimum_size()
	var max_h := maxf(UI.s(120), area.y - UI.s(12) - UI.s(16))
	_scroll.custom_minimum_size = Vector2(content.x + (UI.s(10) if content.y > max_h else 0.0), minf(content.y, max_h))
	size = Vector2.ZERO
	var sz := get_combined_minimum_size()
	size = sz
	var gap := UI.s(18)
	var p := screen_pos + Vector2(gap, -UI.s(24))
	if p.x + sz.x > area.x - UI.s(6):
		p.x = screen_pos.x - gap - sz.x
	p.x = clampf(p.x, UI.s(6), maxf(UI.s(6), area.x - sz.x - UI.s(6)))
	p.y = clampf(p.y, UI.s(6), maxf(UI.s(6), area.y - sz.y - UI.s(6)))
	position = p


func _follow() -> void:
	if not visible or view == null:
		return
	var sp := view.map_to_screen(anchor)
	var host := get_parent() as Control
	if host != null and not Rect2(Vector2.ZERO, host.size).has_point(sp):
		close()
		return
	_place(sp)


func _refresh() -> void:
	if not visible or _rebuild_queued:
		return
	_rebuild_queued = true
	_do_refresh.call_deferred()


func _do_refresh() -> void:
	_rebuild_queued = false
	if not visible:
		return
	var focus_idx := -1
	var f := get_viewport().gui_get_focus_owner() if get_viewport() != null else null
	var list := _buttons()
	for i in list.size():
		if list[i] == f:
			focus_idx = i
	_build()
	if _box.get_child_count() == 0:
		close()
		return
	_place(view.map_to_screen(anchor) if view != null else position)
	if focus_idx >= 0:
		var nb := _buttons()
		if not nb.is_empty():
			nb[mini(focus_idx, nb.size() - 1)].grab_focus()


func _input(e: InputEvent) -> void:
	if not visible:
		return
	var k := e as InputEventKey
	if k != null and k.pressed:
		var inside := _focus_inside()
		match k.keycode:
			KEY_ESCAPE:
				close()
				get_viewport().set_input_as_handled()
			KEY_TAB, KEY_DOWN, KEY_UP:
				if not inside:
					_focus_first()
					get_viewport().set_input_as_handled()
			KEY_SPACE:
				# Space is the play view's "next turn": never re-press a menu button by accident
				if inside:
					get_viewport().gui_release_focus()
		return
	if e is InputEventMouseButton and (e as InputEventMouseButton).pressed:
		if not get_global_rect().has_point((e as InputEventMouseButton).global_position):
			close()   # not consumed: the click still reaches the map / the UI below

# ================================================================ content

func _build() -> void:
	UI.clear(_box)
	if not Play.has_map() or view == null:
		return
	match kind:
		"token":
			_build_token()
		"map":
			_build_map()
		"runtime":
			_build_runtime()   # layersplay (wave 9): a picture placed during play
		"multi":
			_build_multi()     # wave 12 (multiselect, N8): the selection as a group
		"ask":
			_header(str(_ask["icon"]), str(_ask["title"]), str(_ask["sub"]))
			for a: Array in _ask["actions"]:
				_action(str(a[0]), str(a[1]), func() -> void:
					close()
					(a[2] as Callable).call(), str(a[3]))
		_:
			_build_item()


func _header(icon: String, title: String, sub: String = "") -> void:
	var t := UI.label(title, "H3")
	t.clip_text = true
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var col := UI.vbox([t], 0)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not sub.is_empty():
		var s := UI.label(sub, "Small")
		s.clip_text = true
		s.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		col.add_child(s)
	var x := UI.icon_button("x", tr("Close (Esc)"), close, 14)
	x.focus_mode = Control.FOCUS_NONE
	var row := UI.hbox([UI.icon_rect(icon, 16, AppTheme.ACCENT), col, x], 6)
	row.get_child(0).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_box.add_child(UI.margin(row, 0, 4, 2))


## Full-width action row. danger: red text; checked: toggle look.
func _action(text: String, icon: String, fn: Callable, tip: String = "", danger: bool = false, checked: Variant = null) -> Button:
	var b := UI.button(text, icon, func() -> void: fn.call(), "Flat", tip)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.focus_mode = Control.FOCUS_ALL
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if checked != null:
		b.toggle_mode = true
		b.set_pressed_no_signal(bool(checked))
	if danger:
		b.add_theme_color_override("font_color", AppTheme.DANGER)
		b.add_theme_color_override("icon_normal_color", AppTheme.DANGER)
	_box.add_child(b)
	return b


func _icon_btn(icon: String, tip: String, fn: Callable) -> Button:
	var b := UI.icon_button(icon, tip, fn, 16)
	b.focus_mode = Control.FOCUS_ALL
	return b


func _sep() -> void:
	var s := UI.sep()
	s.add_theme_constant_override("separation", UI.s(6))
	_box.add_child(s)


## Engine actions of a group (MapView.get_actions entries) as rows.
func _engine_actions(list: Array[Dictionary], groups: Array) -> void:
	for a in list:
		if not (str(a.get("group", "")) in groups):
			continue
		var aid := str(a["id"])
		var k := kind
		var id := item_id
		var checked: Variant = a.get("checked") if a.has("checked") else null
		_action(str(a.get("text", a.get("label", aid))), str(a.get("icon", "circle")), func() -> void:
			if bool(a.get("ui", false)):
				if on_ui_action.is_valid():
					on_ui_action.call(k, id, aid)
				close()
				return
			Play.run_item_action(k, id, aid), "", bool(a.get("danger", false)), checked)


func _supply(ch: Dictionary, key: String, delta: int) -> void:
	ch[key] = maxi(0, Store.i(ch.get(key, 0)) + delta)
	Campaigns.save_character(ch)
	_refresh()


func _custom_actions() -> void:
	var entries := Play.items.actions.entries(kind, item_id)
	for entry: Array in entries:
		var cb: Callable = entry[2]
		_action(entry[0], entry[1], func() -> void:
			close()
			cb.call(), entry[0])
	if not entries.is_empty():
		_sep()


func _build_token() -> void:
	var t := Play.find_token(item_id)
	if t.is_empty():
		return
	var id := item_id
	var kind_label := {"pc": tr("Character"), "npc": tr("NPC"), "monster": tr("Enemy"), "marker": tr("Party marker")}
	var sub := str(kind_label.get(str(t.get("kind", "")), ""))
	if bool(t.get("hidden", false)):
		sub = tr("%s · hidden from the players") % sub
	_header("user" if str(t.get("kind", "")) != "monster" else "skull", str(t.get("name", "Token")), sub)
	_custom_actions()
	var actions := Play.item_actions("token", id)
	# hit points
	if str(t.get("kind", "")) != "marker":
		var hp := UI.label(tr("HP %d/%d") % [Store.i(t.get("hp", 0)), Store.i(t.get("hp_max", 0))] if Store.i(t.get("hp_max", 0)) > 0 else tr("HP %d") % Store.i(t.get("hp", 0)))
		hp.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var m5 := UI.button("−5", "", func() -> void: Play.token_add_hp(id, -5), "Flat", tr("5 damage"))
		var m1 := _icon_btn("minus", tr("1 damage"), func() -> void: Play.token_add_hp(id, -1))
		var p1 := _icon_btn("plus", tr("Heal 1"), func() -> void: Play.token_add_hp(id, 1))
		var p5 := UI.button("+5", "", func() -> void: Play.token_add_hp(id, 5), "Flat", tr("Heal 5"))
		for b: Button in [m5, p5]:
			b.focus_mode = Control.FOCUS_ALL
		var life := UI.vbox([hp], 2)
		life.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		life.alignment = BoxContainer.ALIGNMENT_CENTER
		if Store.i(t.get("hp_max", 0)) > 0:
			var bar := FigureFace.Hp.new(t, 60.0, 5.0)
			bar.name = "HpBar"
			life.add_child(bar)
		_box.add_child(UI.hbox([UI.icon_rect("heart-pulse", 16, AppTheme.DANGER), m5, m1, life, p1, p5], 2))
	# counters of the house rules (ammunition, rations)
	var ch := Campaigns.get_character(str(t.get("character_id", "")))
	if not ch.is_empty():
		for f: Array in CampaignRules.supplies(str(Play.active_scene().get("campaign_id", ""))):
			var key := str(f[0])
			var count := UI.label("%s: %d" % [f[1], Store.i(ch.get(key, 0))])
			count.name = "Supply_" + key
			count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			if Store.i(ch.get(key, 0)) <= 0:
				count.add_theme_color_override("font_color", AppTheme.WARNING)
			_box.add_child(UI.hbox([UI.icon_rect("package", 16, AppTheme.MUTED), _icon_btn("minus", tr("Use one"), _supply.bind(ch, key, -1)), count, _icon_btn("plus", tr("Add one"), _supply.bind(ch, key, 1))], 2))
	# rotation
	var rot := Store.f(t.get("rotation", 0.0))
	var rot_label := UI.label("%d°" % int(round(rot)), "Small")
	rot_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rot_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rot_label.tooltip_text = tr("Facing (Shift+mouse wheel or the handle above the token)")
	rot_label.mouse_filter = Control.MOUSE_FILTER_STOP
	var rrow := UI.hbox([UI.icon_rect("compass", 16, AppTheme.MUTED),
		_icon_btn("rotate-ccw", tr("Rotate 90° left"), func() -> void: Play.run_item_action("token", id, "rotate_ccw")),
		_icon_btn("undo-2" if UI.has_icon("undo-2") else "rotate-ccw", tr("Rotate 15° left"), func() -> void: Play.run_item_action("token", id, "rotate", {"deg": -15.0})),
		rot_label,
		_icon_btn("redo-2" if UI.has_icon("redo-2") else "rotate-cw", tr("Rotate 15° right"), func() -> void: Play.run_item_action("token", id, "rotate", {"deg": 15.0})),
		_icon_btn("rotate-cw", tr("Rotate 90° right"), func() -> void: Play.run_item_action("token", id, "rotate_cw")),
	], 2)
	if absf(rot) > 0.01:
		rrow.add_child(_icon_btn("compass", tr("Reset rotation"), func() -> void: Play.run_item_action("token", id, "rotate_reset")))
	_box.add_child(rrow)
	_sep()
	_engine_actions(actions, ["state", "visibility"])
	# conditions (folds open, animated)
	if str(t.get("kind", "")) != "marker":
		var conds := Play.token_conditions(id)
		var head := _action(tr("Conditions (%d)") % conds.size() if not conds.is_empty() else tr("Conditions"), "chevron-down" if _cond_open else "chevron-right", func() -> void: pass)
		var chips := UI.flow([], 4)
		for c: String in condition_order(conds):
			var cond := c
			var text := PlayPanel.condition_label(cond, conds)
			var chip := UI.chip(Conditions.chip_text(text), PlayPanel.condition_on(conds, cond), func(_on: bool) -> void: Play.token_toggle_condition(id, cond))
			chip.tooltip_text = text   # gate: a long own name is cut on the chip
			chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED   # review fix C: already translated; own names stay as typed
			chip.focus_mode = Control.FOCUS_ALL
			chips.add_child(chip)
		chips.add_child(ConditionsPanel.manage_button(self, close))   # token art (B2)
		var fold := UI.collapsible(UI.margin(chips, 0, 6, 2), _cond_open)
		_box.add_child(fold)
		head.pressed.connect(func() -> void:
			_cond_open = not _cond_open
			fold.expanded = _cond_open
			head.icon = UI.icon("chevron-down" if _cond_open else "chevron-right", 16)
			_relayout.call_deferred())
	var npc := NpcActions.npc_of_token(t) if str(t.get("kind", "")) in ["npc", "monster"] else {}
	if not NpcActions.of(npc).is_empty():
		_sep()
		_header("message-square", tr("In conversation"), "")
		for a: Dictionary in NpcActions.of(npc):
			var aid := str(a["id"])
			var nid := str(npc["id"])
			_action(NpcActions.label(a), NpcActions.icon(str(a["kind"])), func() -> void:
				close()
				NpcActions.run(self, nid, aid))
		_action(tr("Everything about %s …") % npc["name"], "user", func() -> void:
			close()
			AppLinks.show(self, AppLinks.href("npc", str(npc["id"]))))
	var page_id := str(npc.get("page_id", ""))
	if not page_id.is_empty() and Notes.has_note(page_id):
		if NpcActions.of(npc).is_empty():
			_sep()
		_action(tr("Wiki card"), "book", func() -> void:      # wiki stage 4: the NPC's page as a floating card
			close()
			WikiCard.show_page(self, page_id))
	_sep()
	var pos := Store.v2(t.get("pos"))
	if Play.initiative.find_by_token(id).is_empty() and str(t.get("kind", "")) != "marker":
		_action(tr("Add to initiative"), "swords", func() -> void: PlayTools.token_to_initiative(t))
	# loot (December 2026): a defeated monster can be looted — the GM clicks, nothing rolls by itself
	if PlayLoot.can_loot(t) and PlayLoot.is_defeated(t):
		_action(tr("Loot again …") if bool(t.get("looted", false)) else tr("Loot##action"), "package", func() -> void:
			close()
			PlayLoot.loot_tokens(self, [id]), tr("Rolls this creature's loot table"))
	_action(tr("Ping"), "target", func() -> void: Play.ping(pos))
	_action(tr("Center TV view on this token"), "tv", func() -> void: Play.send_tv_view(pos))
	_token_attach_rows(t)   # layersplay (wave 9): ride a mount / get off / detach
	_link_rows("token", id)  # linking (wave 10): constraints (D13), squad (D14), duplicate / copy
	# interact (wave 10, D10 / D16): lock / unlock (a locked token was selected with double-click / ⌘click), replace
	var tlk := bool(t.get("locked", false))
	_action(tr("Unlock") if tlk else tr("Lock"), "lock-open" if tlk else "lock", func() -> void:
		Play.items.set_token_locked(id, not tlk)
		_refresh())
	if not (str(t.get("kind", "")) in ["pc", "marker"]):
		var variants := []
		PlayOutlinerSource.add_variant(variants, "token", id, t)
		for entry: Array in variants:
			_action(entry[0], entry[1], func() -> void:
				close()
				entry[2].call())
		var rep_cb: Callable = PlayOutlinerSource.replace_entry("token", id)[2]
		_action(tr("Replace image …"), "image", func() -> void:
			close()
			rep_cb.call())
	_token_asset_rows(t)    # wave 10 (assets): to picture, GM note, flip, edit defaults
	# tokens of an encounter without a library creature carry the compendium monster (compendium_id)
	var chid := str(t.get("character_id", ""))
	var md := "" if not ch.is_empty() else PlayPanel.stat_block_md(str(t.get("creature_id", "")), str(t.get("compendium_id", "")), chid)
	if not ch.is_empty():
		# sheet v1 (design 5.9): a character token opens its character sheet window (non-modal, reused per character)
		_action(tr("Character sheet"), "scroll", func() -> void:
			close()
			if SheetWindow.open(self, chid, "play") == null:
				PlayPanel.show_stat_block(self, str(t.get("name", "")), PlayPanel.stat_block_md("", "", chid)))
	elif not md.is_empty():
		_action(tr("Stat block"), "book-open", func() -> void:
			close()
			var c := Play.initiative.find_by_token(id)
			PlayPanel.show_creature(self, str(t.get("name", "")), str(t.get("creature_id", "")), str(t.get("compendium_id", "")),
				str(t.get("character_id", "")), str(c.get("id", ""))))
	_action(tr("Remove token"), "trash-2", func() -> void:
		var name := str(t.get("name", "Token"))
		close()
		UI.confirm(self, tr("Remove token?"), tr("“%s” will be removed from the map.") % name, func() -> void: Play.remove_token(id), tr("Remove")), "", true)


## linking (wave 10): an attached token's constraints as chips (fold), its squad, duplicate / copy.
func _link_rows(k: String, id: String) -> void:
	var d := view.find_item(k, id)
	if d.is_empty():
		return
	if MapAttach.is_attached(d):
		constraint_fold(k, id)
	for e: Variant in PlayOutlinerSource.squad_entries(k, id, []):
		var cb: Callable = e[2]
		_action(str(e[0]), str(e[1]), func() -> void:
			cb.call()
			_refresh())
	if k == "token":
		var de: Array = PlayOutlinerSource.dup_token_entry(d)
		var dcb: Callable = de[2]
		_action(str(de[0]), str(de[1]), func() -> void:
			close()
			dcb.call())
		if PlayItems.can_duplicate_token(d):
			_action(tr("Copy") + "  ⌘C", "clipboard", func() -> void: Play.items.copy_entries([{"kind": "token", "id": id}]))


## linking (D13): "Takes from “parent”" — one chip per constraint (position, rotation, size, mirroring, visibility,
## lock, deleting, copying); folds open animated. Public for the screenshot driver.
func constraint_fold(k: String, id: String) -> Control:
	var d := view.find_item(k, id)
	var p := Play.items.parent_of(d)
	var pn := Play.items._name_of(str(p.get("kind", "")), str((p.get("item", {}) as Dictionary).get("id", ""))) if not p.is_empty() else ""
	var head := _action(tr("Takes from “%s”") % pn, "chevron-down" if _link_open else "chevron-right", func() -> void: pass)
	var chips := UI.flow([], 4)
	var cur := MapAttach.inherit_of(d)
	for key in MapAttach.INHERIT:
		if key == "delete" and MapAttach.is_token(d):
			continue
		var kk := key
		var chip := UI.chip(tr(str(MapAttach.INHERIT_LABELS[key])), cur.has(key), func(on: bool) -> void:
			var keys: Array = MapAttach.inherit_of(view.find_item(k, id))
			if on and not keys.has(kk):
				keys.append(kk)
			elif not on:
				keys.erase(kk)
			Play.items.set_inherit(k, id, keys))
		chip.focus_mode = Control.FOCUS_ALL
		chips.add_child(chip)
	var reset := UI.button(tr("Defaults of “%s”") % (tr("Ride") if str(d.get("attach_kind", "")) == MapAttach.RIDE else tr("Attach")), "", func() -> void:
		Play.items.set_inherit(k, id, MapAttach.defaults_for(str(d.get("attach_kind", MapAttach.ATTACH))))
		_refresh(), "Flat")
	var fold := UI.collapsible(UI.margin(UI.vbox([chips, reset], 4), 0, 6, 2), _link_open)
	_box.add_child(fold)
	head.pressed.connect(func() -> void:
		_link_open = not _link_open
		fold.expanded = _link_open
		head.icon = UI.icon("chevron-down" if _link_open else "chevron-right", 16)
		_relayout.call_deferred())
	return fold


## layersplay (wave 9): a token can ride a mount near it, get off, or be detached from what it hangs on.
func _token_attach_rows(t: Dictionary) -> void:
	var id := str(t.get("id", ""))
	var pos := Store.v2(t.get("pos"))
	if MapAttach.is_attached(t):
		var ride := str(t.get("attach_kind", "")) == MapAttach.RIDE
		_action(tr("Get off") if ride else tr("Detach"), "x", func() -> void: Play.items.detach("token", id))
		return
	for e in Play.items.near(pos, 1.5, id):
		var frame := MapLayers.item_frame("token", Play.find_token(str(e["id"])), []) if str(e["kind"]) == "token" else str(Play.items.find(str(e["id"])).get("frame", ""))
		if frame != "mount":
			continue
		var ek := str(e["kind"])
		var eid := str(e["id"])
		_action(tr("Ride “%s”") % str(e["name"]), "footprints", func() -> void: Play.items.attach("token", id, ek, eid, true))


## wave 10 (assets): a token placed as a picture can become a picture again; GM note, flip, edit defaults.
func _token_asset_rows(t: Dictionary) -> void:
	var id := str(t.get("id", ""))
	if bool(t.get("scene_item", false)) and MapAssets.kind(str(t.get("asset_id", ""))) == "image":
		_action(tr("To picture"), "image", func() -> void:
			close()
			Play.items.to_item(id, "character"))
	for e: Variant in PlayOutlinerSource.asset_entries("token", id):
		var cb: Callable = e[2]
		_action(str(e[0]), str(e[1]), func() -> void:
			close()
			cb.call())


## layersplay (wave 9): a picture placed during play — rotate, size, then the same entries as its outliner menu
## (show / hide for the players, lock, order, attach / detach, layer, make a token, duplicate, delete).
func _build_runtime() -> void:
	var d := Play.items.find(item_id)
	if d.is_empty():
		return
	var id := item_id
	var sub := MapLayers.label(str(d.get("frame", "")))
	if bool(d.get("gm_only", false)):
		sub = tr("%s · hidden from the players") % sub
	_header("image", PlayItems.title(d), sub)
	_custom_actions()
	var rot_label := UI.label("%d°" % int(round(Store.f(d.get("rotation", 0.0)))), "Small")
	rot_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rot_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_box.add_child(UI.hbox([UI.icon_rect("compass", 16, AppTheme.MUTED),
		_icon_btn("rotate-ccw", tr("Rotate 90° left"), func() -> void: Play.items.rotate_item(id, -90.0)),
		_icon_btn("undo-2", tr("Rotate 15° left"), func() -> void: Play.items.rotate_item(id, -15.0)),
		rot_label,
		_icon_btn("redo-2", tr("Rotate 15° right"), func() -> void: Play.items.rotate_item(id, 15.0)),
		_icon_btn("rotate-cw", tr("Rotate 90° right"), func() -> void: Play.items.rotate_item(id, 90.0)),
	], 2))
	var size_label := UI.label("×%s" % PlayCalibration.fmt(Store.f(d.get("scale", 1.0), 1.0), 2), "Small")
	size_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	size_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_box.add_child(UI.hbox([UI.icon_rect("maximize", 16, AppTheme.MUTED),
		_icon_btn("minus", tr("Smaller"), func() -> void: Play.items.scale_by(id, 1.0 / 1.25)),
		size_label,
		_icon_btn("plus", tr("Larger"), func() -> void: Play.items.scale_by(id, 1.25)),
	], 2))
	_sep()
	if MapAttach.is_attached(d):
		constraint_fold("runtime", id)   # linking (D13): chips instead of the outliner's check rows
	for e: Variant in PlayOutlinerSource.item_menu(id, false):
		if e == null:
			_sep()
			continue
		if (e as Array).size() > 3 or str(e[1]) in ["check", "square"]:   # checkbox-fix: check rows (D13) = the chips above
			continue
		var cb: Callable = e[2]
		var danger := str(e[1]) == "trash-2"
		var closes := danger or str(e[1]) in ["tag", "notebook-pen", "sliders-horizontal", "user-plus", "user", "replace", "image", "crosshair"]   # wave 10: dialogs / conversions / align (wave 11: "Align map …")
		_action(str(e[0]), str(e[1]), func() -> void:
			if closes:
				close()
			cb.call(), "", danger)


# ================================================================ wave 12 (multiselect, N8): the group menu

## The group menu of a multi-selection (tokens + pictures): header "N selected", HP ±, conditions (on = every token has
## it), form / join / leave a squad, hide / show, lock / unlock, add to the initiative (tokens already in it are
## skipped), centre the TV on the group, to layer, duplicate / copy, remove (one confirmation). Every map change of a row
## is ONE undo step (HP and conditions go through the initiative / character sheets like the single token's rows).
func _build_multi() -> void:
	var ents := Play.selection_entries()
	if ents.size() < 2:
		return   # (the menu closes: nothing to group any more)
	var tids: Array = []
	var nrt := 0
	for e: Dictionary in ents:
		if str(e["kind"]) == "token":
			tids.append(str(e["id"]))
		else:
			nrt += 1
	var bits := PackedStringArray()
	if not tids.is_empty():
		bits.append(tr("%d tokens") % tids.size() if tids.size() != 1 else tr("1 token"))
	if nrt > 0:
		bits.append(tr("%d pictures") % nrt if nrt != 1 else tr("1 picture"))
	_header("group" if UI.has_icon("group") else "users", tr("%d selected") % ents.size(), " · ".join(bits))
	var fighters: Array = tids.filter(func(t: String) -> bool: return str(Play.find_token(t).get("kind", "")) != "marker")
	var lootable: Array = tids.filter(func(t: String) -> bool:
		var d := Play.find_token(t)
		return PlayLoot.can_loot(d) and PlayLoot.is_defeated(d))
	# hit points of every token at once
	if not fighters.is_empty():
		var hp := UI.label(tr("HP"), "Small")
		hp.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var m5 := UI.button("−5", "", func() -> void: _group_hp(fighters, -5), "Flat", tr("5 damage to each"))
		var m1 := _icon_btn("minus", tr("1 damage to each"), func() -> void: _group_hp(fighters, -1))
		var p1 := _icon_btn("plus", tr("Heal each by 1"), func() -> void: _group_hp(fighters, 1))
		var p5 := UI.button("+5", "", func() -> void: _group_hp(fighters, 5), "Flat", tr("Heal each by 5"))
		for b: Button in [m5, p5]:
			b.focus_mode = Control.FOCUS_ALL
		_box.add_child(UI.hbox([UI.icon_rect("heart-pulse", 16, AppTheme.DANGER), m5, m1, hp, p1, p5], 2))
		# conditions: a chip is on when EVERY token has it; a click sets it on all (or, all have it, removes it)
		var head := _action(tr("Conditions"), "chevron-down" if _cond_open else "chevron-right", func() -> void: pass)
		var chips := UI.flow([], 4)
		var present: Array = []
		for t: Variant in fighters:
			present.append_array(Play.token_conditions(str(t)))
		for c: String in condition_order(present):
			var cond := c
			var all_on := fighters.all(func(t: String) -> bool: return PlayPanel.condition_on(Play.token_conditions(t), cond))
			var text := PlayPanel.condition_label(cond)
			var chip := UI.chip(Conditions.chip_text(text), all_on, func(_on: bool) -> void: group_condition(fighters, cond))
			chip.tooltip_text = text   # gate: a long own name is cut on the chip
			chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED   # review fix C: already translated; own names stay as typed
			chip.focus_mode = Control.FOCUS_ALL
			chips.add_child(chip)
		chips.add_child(ConditionsPanel.manage_button(self, close))   # token art (B2)
		var fold := UI.collapsible(UI.margin(chips, 0, 6, 2), _cond_open)
		_box.add_child(fold)
		head.pressed.connect(func() -> void:
			_cond_open = not _cond_open
			fold.expanded = _cond_open
			head.icon = UI.icon("chevron-down" if _cond_open else "chevron-right", 16)
			_relayout.call_deferred())
	_sep()
	if not lootable.is_empty():
		_action(tr("Loot the defeated (%d)") % lootable.size(), "package", func() -> void:
			close()
			PlayLoot.loot_tokens(self, lootable), tr("Rolls the loot tables of the defeated creatures in this selection"))
	# squads (D14) with the REAL selection
	for e: Variant in group_squad_entries(ents):
		var cb: Callable = e[2]
		_action(str(e[0]), str(e[1]), func() -> void:
			cb.call()
			_refresh())
	_sep()
	var hidden := all_hidden(ents)
	_action(tr("Show to the players") if hidden else tr("Hide from the players"), "eye" if hidden else "eye-off", func() -> void:
		Play.items.set_entries_hidden(Play.selection_entries(), not hidden)
		_refresh(), tr("All selected – one undo step (⌘Z)."))
	var all_locked := ents.all(func(e: Dictionary) -> bool: return bool((Play.items.find(str(e["id"])) if str(e["kind"]) == "runtime" else Play.find_token(str(e["id"]))).get("locked", false)))
	_action(tr("Unlock") if all_locked else tr("Lock"), "lock-open" if all_locked else "lock", func() -> void:
		Play.items.set_entries_locked(Play.selection_entries(), not all_locked)
		_refresh())
	var missing: Array = fighters.filter(func(t: String) -> bool: return Play.initiative.find_by_token(t).is_empty())
	if not missing.is_empty():
		_action(tr("Add to initiative (%d)") % missing.size(), "swords", func() -> void: group_to_initiative(missing),
			tr("Tokens that are already in the initiative are skipped."))
	_action(tr("Center the TV on the selection"), "tv", func() -> void: Play.send_tv_view(group_center(ents)))
	_layer_fold(ents, tids.size() == ents.size())
	_sep()
	_action(tr("Duplicate") + "  ⌘D", "copy", func() -> void:
		close()
		Play.items.duplicate_entries(Play.selection_entries()))
	_action(tr("Copy") + "  ⌘C", "clipboard", func() -> void: Play.items.copy_entries(Play.selection_entries()))
	_action(tr("Remove %d …") % ents.size(), "trash-2", func() -> void:
		close()
		confirm_remove(self, Play.selection_entries()), "", true)


## "To layer": one chip per fixed layer (tokens only: Characters / Mounts / Attachments). One undo step; the result stays
## selected.
func _layer_fold(ents: Array, tokens_only: bool) -> void:
	var head := _action(tr("To layer …"), "chevron-down" if _layer_open else "chevron-right", func() -> void: pass)
	var chips := UI.flow([], 4)
	var frames: Array = MapLayers.TOKEN_FRAMES.duplicate() if tokens_only else PlayItems.FRAMES.duplicate()
	for f: String in frames:
		var fr := f
		var chip := UI.chip(MapLayers.label(fr), false, func(_on: bool) -> void:
			group_to_layer(Play.selection_entries(), fr)
			_refresh())
		chip.icon = UI.icon(MapLayers.icon(fr), 14)
		chip.focus_mode = Control.FOCUS_ALL
		chips.add_child(chip)
	var fold := UI.collapsible(UI.margin(chips, 0, 6, 2), _layer_open)
	_box.add_child(fold)
	head.pressed.connect(func() -> void:
		_layer_open = not _layer_open
		fold.expanded = _layer_open
		head.icon = UI.icon("chevron-down" if _layer_open else "chevron-right", 16)
		_relayout.call_deferred())


## wave 12 (multiselect-fix #4): the group menu's "To layer" — moves what can go to `frame` in ONE undo step and keeps
## the WHOLE selection (converted entries under their new ids, refused tokens as they were). Tokens that are not
## pictures placed during play cannot become pictures (Maps / Props / Notes): they stay on their layer, a toast says why.
## Returns the number of refused tokens.
static func group_to_layer(ents: Array, frame: String) -> int:
	var ok: Array = []
	var refused: Array = []
	for e: Dictionary in ents:
		(refused if PlayItems.layer_refuses(e, frame) else ok).append(e)
	var sel: Array = []
	if not ok.is_empty():
		sel.append_array(Play.items.to_layer(ok, frame))
	sel.append_array(refused)
	Play.set_selection(sel)
	if not refused.is_empty():
		App.toast(I18n.t("%d token(s) stay on their layer – only tokens placed as pictures can become pictures.") % refused.size(), "info")
	return refused.size()


func _group_hp(tids: Array, delta: int) -> void:
	for t: Variant in tids:
		Play.token_add_hp(str(t), delta)


## Chip order of the condition menus: the quick conditions first, then the rest of the catalogue (rule conditions, then
## own ones of the running world); hidden ones only when a token carries them (`present`), so they can be switched off.
static func condition_order(present: Variant = null) -> Array:
	var keys := Conditions.chip_keys(present)
	var order: Array = []
	for c: String in QUICK_CONDITIONS:
		if keys.has(c):
			order.append(c)
	for c: String in keys:
		if not order.has(c):
			order.append(c)
	return order


## A condition on every token (or, when all of them have it, off for all).
static func group_condition(tids: Array, cond: String) -> void:
	var all_on := tids.all(func(t: String) -> bool: return PlayPanel.condition_on(Play.token_conditions(t), cond))
	for t: Variant in tids:
		if PlayPanel.condition_on(Play.token_conditions(str(t)), cond) == all_on:
			Play.token_toggle_condition(str(t), cond)


## Tokens into the initiative (each rolled like the single token's row); tokens already in it are skipped. Returns how
## many were added.
static func group_to_initiative(tids: Array) -> int:
	var n := 0
	for t: Variant in tids:
		var tok := Play.find_token(str(t))
		if tok.is_empty() or str(tok.get("kind", "")) == "marker" or not Play.initiative.find_by_token(str(t)).is_empty():
			continue
		PlayTools.token_to_initiative(tok)
		n += 1
	return n


## Every entry is hidden from the players (tokens: hidden, pictures: gm_only).
static func all_hidden(entries: Array) -> bool:
	for e: Variant in entries:
		var rt := str(e["kind"]) == "runtime"
		var d: Dictionary = Play.items.find(str(e["id"])) if rt else Play.find_token(str(e["id"]))
		if not bool(d.get("gm_only" if rt else "hidden", false)):
			return false
	return true


## The middle of the selection's bounds (map px).
static func group_center(ents: Array) -> Vector2:
	var v := Play.get_view()
	var r := Rect2()
	var first := true
	for e: Variant in ents:
		var b := v.item_bounds(str(e["kind"]), str(e["id"])) if v != null else Rect2()
		if b.size == Vector2.ZERO:
			var d: Dictionary = Play.items.find(str(e["id"])) if str(e["kind"]) == "runtime" else Play.find_token(str(e["id"]))
			b = Rect2(Store.v2(d.get("pos")), Vector2.ZERO)
		r = b if first else r.merge(b)
		first = false
	return r.get_center()


## Squad rows of a group [text, icon, callable]: form a squad of the selection, join an existing squad, leave.
static func group_squad_entries(ents: Array) -> Array:
	var out: Array = []
	var mine := {}
	var free := 0
	for e: Variant in ents:
		var d: Dictionary = Play.items.find(str(e["id"])) if str(e["kind"]) == "runtime" else Play.find_token(str(e["id"]))
		var sq := MapAttach.squad_of(d)
		if sq.is_empty():
			free += 1
		else:
			mine[sq] = true
	var group: Array = ents.duplicate(true)
	if mine.size() != 1 or free > 0:
		out.append([I18n.t("Form a squad (%d)") % group.size(), "flag", func() -> void: Play.items.make_squad(group)])
	for other in Play.items.squads().slice(0, 4):
		if mine.size() == 1 and free == 0 and mine.has(other):
			continue
		out.append([I18n.t("Join squad “%s”") % other, "flag", func() -> void: Play.items.set_squad(group, other)])
	if not mine.is_empty():
		var label := I18n.t("Leave squad “%s”") % mine.keys()[0] if mine.size() == 1 else I18n.t("Leave their squads")
		out.append([label, "x", func() -> void: Play.items.set_squad(group, "")])
	return out


## Remove entries after ONE confirmation (⌫ on a multi-selection, the group menu). The view / menu passes itself as owner.
static func confirm_remove(owner: Node, ents: Array, after: Callable = Callable()) -> void:
	if ents.is_empty():
		return
	var list := ents.duplicate(true)
	UI.confirm(owner, I18n.t("Remove %d selected?") % list.size(),
		I18n.t("The selected tokens and pictures are removed from the map. ⌘Z brings back pictures and tokens placed during play."),
		func() -> void:
			var n := Play.items.remove_entries(list)
			App.toast(I18n.t("%d removed.") % n, "info")
			if after.is_valid():
				after.call(), I18n.t("Remove"))


func _relayout() -> void:
	if visible:
		_place(view.map_to_screen(anchor) if view != null else position)


func _item_title() -> Array:
	var d := view.find_item(kind, item_id)
	match kind:
		"object":
			var it: Dictionary = Library.get_item(str(d.get("asset_id", "")))
			var nm := str(d.get("name", ""))
			return ["box", nm if not nm.is_empty() else str(it.get("name", tr("Object"))), tr("From the map – changes apply to this scene only")]
		"image":   # interact (wave 10)
			return ["image", PlayOutlinerSource.map_item_title("image", d), tr("From the map – changes apply to this scene only")]
		"light":
			return ["lightbulb", str(d.get("name", "")) if not str(d.get("name", "")).is_empty() else tr("Light")]
		"sound":
			var it2: Dictionary = Library.get_item(str(d.get("asset_id", "")))
			return ["volume-2", str(it2.get("name", tr("Sound"))), tr("Only in this scene") if PlayPins.is_added(d) else ""]
		"wall":
			var names := {Model.DOOR_SECRET: tr("Secret door")}
			var st := int(d.get("door_state", 0))
			var state_txt := tr("open") if st == Model.DOOR_OPEN else (tr("locked") if st == Model.DOOR_LOCKED else tr("closed"))
			return ["door-open" if st == Model.DOOR_OPEN else "door-closed", str(names.get(int(d.get("door", 0)), tr("Door"))), state_txt]
		"region":
			return ["scan", str(d.get("name", tr("Room")))]
		"note":
			return ["map-pin", str(d.get("title", tr("Note")))]
	return ["circle", kind]


## Sounds and markers the GM dropped on the running map (PlayPins): how loud, how far, show, away.
func _pin_rows() -> void:
	var d := view.find_item(kind, item_id)
	if not kind in ["sound", "note"] or not PlayPins.is_added(d):
		return
	var id := item_id
	var k := kind
	if k == "sound":
		var line := func(text: String, sl: HSlider) -> void:
			var l := UI.label(text)
			l.custom_minimum_size.x = UI.s(82)
			_box.add_child(UI.margin(UI.hbox([l, sl], 8), 0, 10, 3))
		line.call(tr("Volume"), UI.slider(0.0, 1.0, 0.05, Store.f(d.get("volume", 1.0), 1.0), func(v: float) -> void:
			d["volume"] = v
			Play.pins.update("sound", id)))
		if bool(d.get("loop", true)):
			line.call(tr("Reach"), UI.slider(1.0, 30.0, 1.0, Store.f(d.get("radius", 6.0), 6.0), func(v: float) -> void:
				d["radius"] = v
				Play.pins.update("sound", id)))
	elif d.get("handout") is Dictionary:
		_action(tr("Show to the players"), "cast", func() -> void:
			close()
			Play.show_handout(d["handout"]))
	_action(tr("Remove"), "trash-2", func() -> void:
		close()
		var gone := Play.pins.remove(k, id)
		if not gone.is_empty():
			App.offer(tr("Removed from the map."), tr("Undo"), func() -> void: Play.pins.add(k, gone)), "", true)


func _build_item() -> void:
	if view.find_item(kind, item_id).is_empty():
		return
	var head := _item_title()
	_header(str(head[0]), str(head[1]), str(head[2]) if head.size() > 2 else "")
	_custom_actions()
	var actions := Play.item_actions(kind, item_id)
	if kind == "object":
		var kept: Array[Dictionary] = []
		for a in actions:
			if not (str(a.get("id", "")) in ["hide", "show"]):   # the rows below have it
				kept.append(a)
		actions = kept
	_engine_actions(actions, ["state", "secret", "note", "rotate", "", "visibility"])
	_pin_rows()
	if kind in ["object", "image"]:   # interact (wave 10, D2): this scene only — eye, lock, layer, replace, align
		_sep()
		for e: Variant in PlayOutlinerSource.map_item_menu(kind, item_id, false):
			if e == null:
				continue
			var cb: Callable = e[2]
			var closes := str(e[1]) in ["image", "replace", "crosshair"]
			_action(str(e[0]), str(e[1]), func() -> void:
				if closes:
					close()
				cb.call()
				if not closes:
					_refresh())
	_sep()
	var pos := anchor
	_action(tr("Ping"), "target", func() -> void: Play.ping(pos))
	_action(tr("Send TV view here"), "tv", func() -> void: Play.send_tv_view(pos))


func _build_map() -> void:
	var pos := anchor
	var region := view.pick_first(pos, ["region"])
	if not region.is_empty():
		var r := view.find_item("region", str(region["id"]))
		_header("scan", str(r.get("name", tr("Room"))), tr("Room"))
		kind = "region"
		item_id = str(region["id"])
		_engine_actions(Play.item_actions("region", item_id), ["visibility", "state"])
		kind = "map"
		item_id = ""
		_sep()
	else:
		_header("map-pin", tr("Map"), "")
	_action(tr("Ping"), "target", func() -> void: Play.ping(pos))
	_action(tr("Send TV view here"), "tv", func() -> void: Play.send_tv_view(pos))
	_action(tr("Party marker here"), "users-round", func() -> void: Play.place_party_marker(view.snap_center(pos)))
	if MapClipboard.has_items() or MapClipboard.os_image() != null:   # linking: paste at the click point
		_action(tr("Paste here") + "  ⌘V", "clipboard", func() -> void:
			close()
			if paste_here.is_valid():
				paste_here.call(pos)
			else:
				Play.items.paste_at(pos))
	_action(tr("Reveal here (3 cells)"), "eye", func() -> void:
		Play.reveal_cells(pos, 3.0))   # wave 11 (KEY iso): 3 cells on the floor (an ellipse on iso maps)
	if encounter_here.is_valid():
		var cb := encounter_here
		_action(tr("Random encounter here …"), "dices", func() -> void:
			close()
			cb.call(pos))
	# fitplay (wave 11, M10 + M5): the scene's grid switches (undoable, the map file and any alignment stay) and
	# "Align map …" for the picture under the pointer / the level's background (this scene only by default)
	_sep()
	var shown := Play.items.grid_shown()
	_action(tr("Show grid") + "  ⇧G", "grid-3x3", func() -> void:
		Play.items.toggle_grid()
		_refresh(), tr("This scene only – the map file stays as it is (⌘Z undoes)."), false, shown)
	_action(tr("Grid on TV"), "tv", func() -> void:
		Play.items.toggle_grid_tv()
		_refresh(), tr("Do the players see the grid? This scene only (⌘Z undoes)."), false, Play.items.grid_on_tv())
	var pic := PlayFit.target_at(pos)   # fitplay-fix: {kind, id} — also a locked scene map picture / map object
	if not pic.is_empty():
		_action(tr("Align map …"), "crosshair", func() -> void:
			close()
			Play.start_align(str(pic["kind"]), str(pic["id"])), tr("Fit the picture's own grid onto the map grid – this scene only."))
	# scene (wave 12, N4): the play changes become part of the scene (its overlay) — only when there is something to keep
	if int(PlaySceneKeep.summary().get("total", 0)) > 0:
		_sep()
		_action(tr("Keep in this scene …"), "bookmark", func() -> void:
			close()
			PlaySceneKeep.confirm(self), tr("Placed pictures and this scene's map changes survive “Reset scene” and copies of the scene."))
