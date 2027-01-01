class_name PlayInitiativePanel
extends PlayPanel
## Dock tab "Fight" (key "initiative"): everything of a fight on top of Play.initiative (PlayInitiative).
##   before    who takes part (CombatStart rows: party with a field for the rolled initiative, enemies in sight, the
##             rest of the map), how hard it is, "Start a fight"
##   fight     "Order" (the list, the current figure opened: its conditions, attacks or sheet) or "All figures" (in the
##             fight / only on the map), the scene's triggers, and the bar at the bottom: damage, healing, condition for
##             the target, the last change with "Undo"
##   ending    result, loot, clearing the map; the fight itself runs until "End the fight"
## Round and turn are in the strip over the map (PlayTurnStrip). The target of the bar is the figure selected on the
## map or clicked in the list. Without the tab (combat module off) CombatStartDialog is the way to start a fight.

const FACE := 34.0
const DURATIONS := [0, 1, 2, 3, 5, 10]
const HISTORY := 8

var _head: VBoxContainer
var _list: VBoxContainer
var _scroll: ScrollContainer
var _pop: PanelContainer                 # conditions / last changes, above the bar
var _foot: PanelContainer
var _bar: VBoxContainer                  # the bar of a running fight
var _foot_box: VBoxContainer             # the foot before / after a fight
var _amount: LineEdit
var _target_name: Label
var _target_hp: Label
var _undo_row: HBoxContainer

var _view := "order"                     # order | figures
var _ending := false
var _pop_kind := ""                      # "" | cond | history
var _dur := 0                            # rounds a condition set in the bar lasts (0 = no end)
var _struck := ""                        # who rolled the damage in the field: never hits itself by accident
var _target := ""                        # combatant id, or "tok:<token id>"
var _turn_key := ""                      # "<round>:<combatant>" the list was built for
var _attacks := {}                       # PlayFightAttacks.of() of the current enemy
var _last := {}                          # last attack roll of the current enemy
var _note := ""
var _click := ["", 0]                    # last clicked row and when (double click: the row is rebuilt in between)

var _rows := {}                          # CombatStart rows shown before a fight
var _touched := {}                       # row key -> {checked?, value?}: what the GM changed there
var _fields := {}                        # row key -> LineEdit
var _sig := ""
var _want_focus := false
var _bad: Array[int] = []
var _start: Button
var _seen_timer: Timer


func setup() -> void:
	Play.initiative_changed.connect(invalidate)
	Campaigns.changed.connect(func(kind: String, id: String) -> void:      # death saves come from the sheet, also by phone
		if kind == "character" and Play.initiative.in_combat() and not Play.initiative.find_by_character(id).is_empty():
			invalidate())
	Play.tokens_changed.connect(invalidate)
	Play.scene_changed.connect(_on_scene)
	Play.selection_changed.connect(_on_selection)
	# who is in sight changes while figures walk: the list before a fight follows, once they stand
	_seen_timer = Timer.new()
	_seen_timer.one_shot = true
	_seen_timer.wait_time = 0.4
	_seen_timer.timeout.connect(func() -> void:
		if not Play.initiative.in_combat():
			invalidate())
	add_child(_seen_timer)
	_head = UI.vbox([], 8)
	_list = UI.vbox([], 6)
	_scroll = UI.scroll(_list)
	var triggers := PlayFlowSection.new()     # scene editor P7: the scene's triggers
	triggers.foldable = true
	_pop = PanelContainer.new()
	_pop.visible = false
	_foot = PanelContainer.new()
	_foot_box = UI.vbox([], 8)
	_bar = _build_bar()
	_foot.add_child(UI.vbox([_foot_box, _bar], 0))
	for c: Control in [_head, _scroll, triggers, _pop, _foot]:
		add_child(c)
	DropVeil.over(_scroll, {"takes": func(data: Variant) -> bool: return PlayDrop.takes_figure(data) or PlayDrop.takes_fight(data),
		"plan": _drop_plan, "scroll": _scroll})
	set_process(false)


func _on_scene() -> void:
	_touched.clear()
	_sig = ""
	_ending = false
	_target = ""
	_pop_kind = ""
	_turn_key = ""
	if Play.view != null and not Play.view.token_moved.is_connected(_on_moved):
		Play.view.token_moved.connect(_on_moved)
	invalidate()


func _on_moved(_id: String, _a: Vector2, _b: Vector2) -> void:
	if not Play.initiative.in_combat() and is_visible_in_tree():
		_seen_timer.start()


func _on_selection(token_id: String) -> void:
	if not token_id.is_empty() and str(Play.find_token(token_id).get("kind", "")) != "marker":
		var c := Play.initiative.find_by_token(token_id)
		_target = str(c["id"]) if not c.is_empty() else "tok:" + token_id
	invalidate()


# ================================================================ build

func rebuild() -> void:
	if _held():                          # a row under the pressed mouse button stays: it may be dragged
		get_tree().create_timer(0.05).timeout.connect(invalidate)
		return
	var ini: PlayInitiative = Play.initiative
	add_theme_constant_override("separation", UI.s(8))
	_foot.add_theme_stylebox_override("panel", _bar_style())
	if not ini.in_combat():
		_ending = false
		_view = "order"
		_turn_key = ""
		_pop_kind = ""
	var fight := Play.is_running() and ini.in_combat()
	_bar.visible = fight and not _ending
	_foot_box.visible = Play.is_running() and not _bar.visible
	_foot.visible = Play.is_running()
	if not Play.is_running():
		_clear_all()
		_sync_pop()
		_list.add_child(UI.muted(tr("No scene running."), true))
		return
	if not fight:
		_sync_pop()
		_build_before()
		return
	_sig = ""
	_fields.clear()
	var key := "%d:%s" % [ini.round_no, ini.current_id()]
	if key != _turn_key:
		if not _turn_key.is_empty():
			_amount.text = ""
		_struck = ""
		_turn_key = key
		_last = {}
		_note = ""
		_attacks = PlayFightAttacks.of(ini.current()) if str(ini.current().get("character_id", "")).is_empty() else {}
	var keep := _scroll.scroll_vertical
	_clear_all()
	if _ending:
		_build_ending()
	else:
		_build_fight_head()
		if _view == "figures":
			_build_figures()
		else:
			_build_order()
	_sync_bar()
	_sync_pop()
	_scroll.set_deferred("scroll_vertical", keep)


func _held() -> bool:
	if not is_inside_tree() or not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or get_viewport().gui_is_dragging():
		return false
	var over := get_viewport().gui_get_hovered_control()
	return over != null and _scroll.is_ancestor_of(over) and _list.get_child_count() > 0


# ---------------------------------------------------------------- dragging: the order, conditions and things, joining

## A row of the fight is dragged: up and down in the order, or onto the map (its figure goes there).
func _drag_row(_at: Vector2, row: Control) -> Variant:
	var who: Dictionary = row.get_meta("who")
	var name := str(who["name"])
	DragCard.put(row, name, "user" if not str(who.get("character_id", "")).is_empty() else "skull")
	var data := DragData.tokens([str(who["token_id"])] if not str(who["token_id"]).is_empty() else [], name)
	data["fighter"] = str(who.get("combatant_id", ""))
	return data


func _drop_plan(at: Vector2, data: Variant) -> Dictionary:
	var fighter := str(data.get("fighter", "")) if data is Dictionary else ""
	if not fighter.is_empty() and Play.initiative.in_combat():
		return _order_plan(at, fighter) if _view == "order" and not _ending else {}
	if PlayDrop.takes_figure(data):
		for row: Node in _list.get_children():
			if row.has_meta("who"):
				var r := Rect2((row as Control).global_position - _scroll.global_position, (row as Control).size)
				if r.has_point(at):
					var p := PlayDrop.on_figure(data, row.get_meta("who"))
					if not p.is_empty():
						p["rect"] = r
					return p
	var join := tab_drop(data)
	if not join.is_empty():
		join["rect"] = Rect2(Vector2.ZERO, _scroll.size).grow(-UI.s(2))
	return join


## Figures dropped on the list or on the tab "Fight" join. Before a fight they are ticked.
func tab_drop(data: Variant) -> Dictionary:
	if not PlayDrop.takes_fight(data):
		return {}
	var ids := DragData.token_ids(data)
	if Play.initiative.in_combat() or ids.is_empty():
		return PlayDrop.into_fight(data)
	var keys := PackedStringArray()
	for id in ids:
		var t := Play.find_token(id)
		if not t.is_empty() and str(t.get("kind", "")) != "marker":
			keys.append("pc:" + str(t["character_id"]) if str(t.get("kind", "")) == "pc" else "tok:" + id)
	var out := {}
	for k: String in ["party", "enemies", "more"]:
		for r: Dictionary in _rows.get(k, []):
			if not bool(r["checked"]):
				out[row_key(r)] = true
	var new := Array(keys).filter(func(k: String) -> bool: return out.has(k) or (_rows.is_empty() and not bool(_touched.get(k, {}).get("checked", false))))
	if new.is_empty():
		return {"ok": false, "text": I18n.t("Takes part already"), "run": Callable()}
	var name := str(Play.find_token(ids[0]).get("name", "")) if new.size() == 1 else I18n.t("%d figures") % new.size()
	return {"ok": true, "text": I18n.t("%s: takes part in the fight") % name, "run": func() -> void:
		for k: String in new:
			_touch(k)["checked"] = true
		_sig = ""
		invalidate()}


## Between which two lines the dragged one lands.
func _order_plan(at: Vector2, id: String) -> Dictionary:
	var rows: Array = _list.get_children().filter(func(n: Node) -> bool: return n.has_meta("who"))
	var top := _scroll.global_position
	var index := 0
	var y := 0.0
	var mine := -1
	var rest := 0
	for i in rows.size():
		var row: Control = rows[i]
		var own := str(row.get_meta("who")["combatant_id"]) == id
		var mid := row.global_position.y - top.y + row.size.y * 0.5
		if own:
			mine = rest
		if at.y > mid:
			y = row.global_position.y - top.y + row.size.y + UI.s(3)
			if not own:
				index = rest + 1
		elif i == 0:
			y = row.global_position.y - top.y - UI.s(3)
		if not own:
			rest += 1
	var c := Play.initiative.find(id)
	if c.is_empty() or rows.size() < 2:
		return {}
	if index == mine:
		return {"ok": false, "text": I18n.t("Stays where it is"), "run": Callable()}
	var before := ""
	var n := 0
	for row: Control in rows:
		if str(row.get_meta("who")["combatant_id"]) == id:
			continue
		if n == index:
			before = str(row.get_meta("who")["name"])
		n += 1
	return {"ok": true, "text": I18n.t("Before %s") % before if not before.is_empty() else I18n.t("At the end of the round"),
		"line": [Vector2(UI.s(4), y), Vector2(_scroll.size.x - UI.s(4), y)], "run": func() -> void: Play.initiative.place_at(id, index)}


func _clear_all() -> void:
	UI.clear(_head)
	UI.clear(_list)
	UI.clear(_foot_box)


static func _bar_style() -> StyleBox:
	return AppTheme.frame(AppTheme.SURFACE2, 8.0, AppTheme.BORDER, 1.0, 10.0, 8.0)


static func _plain(l: Label) -> Label:
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED     # names, texts put together here
	return l


func _caption(text: String) -> Label:
	return _plain(UI.muted(text))


# ================================================================ before a fight

## "Start a fight" was asked for (key I, a trigger): the figures `ids` are ticked, else the selected enemies.
func prepare(ids: PackedStringArray = PackedStringArray()) -> void:
	if Play.initiative.in_combat():
		return
	for id in ids:
		_touch("tok:" + id)["checked"] = true
	if ids.is_empty() and Play.has_map():
		var chosen := {}
		for id: Variant in Play.selected_tokens:
			if CombatStart.is_enemy(Play.find_token(str(id))):
				chosen[str(id)] = true
		if not chosen.is_empty():
			for t: Dictionary in Play.tokens():
				if CombatStart.is_enemy(t):
					_touch("tok:" + str(t["id"]))["checked"] = chosen.has(str(t["id"]))
	_want_focus = true
	_sig = ""
	invalidate()


func _touch(key: String) -> Dictionary:
	if not _touched.has(key):
		_touched[key] = {}
	return _touched[key]


static func row_key(r: Dictionary) -> String:
	match str(r["type"]):
		"pc": return "pc:" + str(r["character_id"])
		"token": return "tok:" + str(r["token_id"])
		"entry": return "entry:" + str((r["entry"] as Dictionary).get("id", ""))
	return "cmb:" + str(r["combatant_id"])


func _build_before() -> void:
	var rows := CombatStart.candidates(false)
	var sig := PackedStringArray()
	for k: String in ["party", "enemies", "more"]:
		for r: Dictionary in rows[k]:
			var own: Dictionary = _touched.get(row_key(r), {})
			r["checked"] = own.get("checked", r["checked"])
			r["value"] = own.get("value", r["value"])
			sig.append("%s|%s|%s|%s|%d" % [row_key(r), r["name"], r["checked"], r["hidden"], r["bonus"]])
	var s := "\n".join(sig)
	if s == _sig:
		_sync_faces_selected()
		return                      # nothing changed: a field that is being typed in stays as it is
	_sig = s
	_rows = rows
	var focus := ""
	var caret := 0
	for k: String in _fields:
		if is_instance_valid(_fields[k]) and (_fields[k] as LineEdit).has_focus():
			focus = k
			caret = (_fields[k] as LineEdit).caret_column
	_fields.clear()
	_clear_all()
	var title := UI.label(tr("Who takes part?"), "H3")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var head := UI.hbox([title, _add_button()], 6)
	if not Play.initiative.is_empty():
		head.add_child(UI.icon_button("ellipsis-vertical", tr("More actions"), _show_menu))
	_head.add_child(head)
	var inn: Array = []
	var out: Array = []
	for k: String in ["party", "enemies", "more"]:
		for r: Dictionary in rows[k]:
			(inn if bool(r["checked"]) else out).append(r)
	_list.add_child(_caption(tr("Takes part · %d") % inn.size()))
	if inn.is_empty():
		_list.add_child(UI.muted(tr("Nobody yet. Take figures from the list below or add some."), true))
	if inn.any(func(r: Dictionary) -> bool: return str(r["type"]) == "pc"):
		_list.add_child(UI.muted(tr("Type the initiative the players rolled. An empty field: the app rolls."), true))
	for r: Dictionary in inn:
		_list.add_child(_before_row(r, true))
	if not out.is_empty():
		_list.add_child(_caption(tr("Not in it · %d") % out.size()))
		for r: Dictionary in out:
			_list.add_child(_before_row(r, false))
	_build_before_foot(inn)
	if _want_focus or not focus.is_empty():
		_want_focus = false
		var f: LineEdit = _fields.get(focus) if not focus.is_empty() else (_fields.values()[0] if not _fields.is_empty() else null)
		if f != null:
			f.grab_focus()
			if not focus.is_empty():
				f.deselect()
				f.caret_column = caret


func _sync_faces_selected() -> void:
	for p: Node in _list.get_children():
		if p.has_meta("token"):
			_style_figure(p as PanelContainer)


func _before_row(r: Dictionary, inn: bool) -> Control:
	var key := row_key(r)
	var tid := str(r["token_id"])
	var src: Dictionary = {}
	match str(r["type"]):
		"entry": src = r["entry"]
		"pc": src = {"name": r["name"], "kind": "pc", "character_id": r["character_id"], "token_id": Play.token_of_character(str(r["character_id"]))}
		_: src = Play.find_token(tid) if not tid.is_empty() else Play.initiative.find(str(r["combatant_id"]))
	var sub := tr("Character")
	if not inn and CampaignOps.absent_of(PlayAttendance.session_now()).has(str(r["character_id"])):
		sub = tr("away today")
	if str(r["type"]) != "pc":
		sub = _kind_text(src, bool(r["hidden"]))
		if inn:
			sub += " · " + (tr("Initiative %s") % r["value"] if not str(r["value"]).is_empty() else tr("rolls %+d") % int(r["bonus"]))
	var tail: Array = []
	if inn and str(r["type"]) == "pc":
		var le := UI.line_edit("–", str(r["value"]))
		le.name = "Init"
		le.tooltip_text = tr("Initiative (empty = the app rolls)")
		le.alignment = HORIZONTAL_ALIGNMENT_CENTER
		le.size_flags_horizontal = Control.SIZE_SHRINK_END
		le.custom_minimum_size.x = UI.s(54)
		le.select_all_on_focus = true
		le.text_changed.connect(func(t: String) -> void:
			r["value"] = t
			_touch(key)["value"] = t
			le.remove_theme_color_override("font_color"))
		le.text_submitted.connect(func(_t: String) -> void: begin())
		_fields[key] = le
		tail.append(le)
	if not tid.is_empty() and str(r["type"]) != "pc":
		tail.append(_eye(tid, bool(r["hidden"])))
	var move := func() -> void:
		_touch(key)["checked"] = not inn
		_sig = ""
		invalidate()
	tail.append(UI.icon_button("x", tr("Leave out of the fight"), move, 16) if inn else _join_button(move))
	return _figure_row(src, str(r["name"]), sub, tail, tid if not tid.is_empty() else str(src.get("token_id", "")))


func _build_before_foot(inn: Array) -> void:
	var ch := CombatStart.challenge(_rows)
	if bool(ch.get("rateable", false)):
		var what := UI.muted(tr("Difficulty"))
		what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var how := _plain(UI.label(str(ch["label_text"])))
		how.add_theme_color_override("font_color", SceneFigures.tone_color(int(ch["tone"])))
		how.tooltip_text = str(ch["xp_text"])
		how.mouse_filter = Control.MOUSE_FILTER_PASS
		_foot_box.add_child(UI.hbox([what, how], 8))
	_start = UI.button(I18n.t("Start a fight"), "swords", begin, "Primary", tr("Round 1 begins with these figures (Enter in a field)"))
	_start.name = "Start"
	_start.disabled = inn.is_empty()
	_start.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_foot_box.add_child(_start)


## Round 1 with the rows shown. False (nothing changed) while a field is not a number.
func begin() -> bool:
	if not Play.is_running() or Play.initiative.in_combat() or _rows.is_empty():
		return false
	_bad = CombatStart.invalid_rows(_rows)
	if not _bad.is_empty():
		var first: LineEdit = null
		for i in _bad:
			var f: LineEdit = _fields.get(row_key((_rows["party"] as Array)[i]))
			if f != null:
				f.add_theme_color_override("font_color", AppTheme.DANGER)
				first = f if first == null else first
		App.toast(I18n.t("Only numbers, e.g. 15 or 12,5."), "warning")
		if first != null:
			first.grab_focus()
			first.select_all()
		return false
	if not CombatStart.begin(_rows):
		return false
	_touched.clear()
	_sig = ""
	_view = "order"
	release_typing()
	return true


# ================================================================ a running fight: head and lists

func _build_fight_head() -> void:
	var group := ButtonGroup.new()
	var seg := UI.hbox([], 0)
	seg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for v: Array in [["order", I18n.t("Order##fight")], ["figures", tr("All figures")]]:
		var b := UI.button(str(v[1]))
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = _view == str(v[0])
		b.clip_text = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.name = "View_" + str(v[0])
		b.pressed.connect(func() -> void:
			_view = str(v[0])
			invalidate())
		seg.add_child(b)
	_head.add_child(UI.hbox([seg, _add_button(), UI.icon_button("ellipsis-vertical", tr("More actions"), _show_menu)], 6))


func _foes() -> Array:
	return Play.initiative.combatants.filter(func(c: Dictionary) -> bool: return is_foe(c))


## An enemy of the party: a monster, or a figure whose token is hostile.
static func is_foe(c: Dictionary) -> bool:
	if str(c["kind"]) == "pc":
		return false
	var t := Play.find_token_any(str(c["token_id"])) if not str(c["token_id"]).is_empty() else {}
	return CombatStart.is_enemy(t) if not t.is_empty() else str(c["kind"]) == "monster"


func _build_order() -> void:
	var ini: PlayInitiative = Play.initiative
	var foes := _foes()
	if not foes.is_empty() and foes.all(func(c: Dictionary) -> bool: return bool(c["dead"])):
		var done := UI.label(tr("All enemies are defeated"))
		done.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		done.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var end := UI.button(tr("End the fight …"), "flag", _open_ending, "Primary")
		end.name = "AllDown"
		_list.add_child(UI.hbox([done, end], 8))
	for i in ini.combatants.size():
		_list.add_child(_row(ini.combatants[i], i == ini.turn))


func _row(c: Dictionary, current: bool) -> Control:
	var id := str(c["id"])
	var dead := bool(c["dead"])
	var init_tip := tr("Change initiative")
	if not str(c.get("init_roll", "")).is_empty():
		init_tip = "%s\n%s" % [str(c["init_roll"]), init_tip]   # playint: the DiceEngine roll behind it
	var init_btn := UI.button(CombatStart.init_text(Store.f(c["init"])) if bool(c["rolled"]) else "–", "", func() -> void: _edit_init(c), "Flat", init_tip)
	init_btn.custom_minimum_size.x = UI.s(36)
	var face := FigureFace.of(c, FACE)
	var name := _plain(PlayPanel.title_label(str(c["name"])))
	name.tooltip_text = str(c["name"])
	if current:
		name.theme_type_variation = "H3"
	var title := UI.hbox([name], 4)
	if bool(c["hidden"]):
		title.add_child(_mark("eye-off", tr("Hidden from players"), AppTheme.MUTED))
	var other_level := token_level(c)
	if not other_level.is_empty():
		# levels (playint): the token stands on another level of the map — clicking the row goes there
		title.add_child(_mark("layers", tr("On level “%s”") % MapLevels.level_name(Play.active_map(), other_level), AppTheme.INFO))
	var text := UI.vbox([title], 0)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.alignment = BoxContainer.ALIGNMENT_CENTER
	var subs := UI.hbox([], 4)
	if Store.i(c["ac"]) > 0:
		subs.add_child(UI.label(tr("AC %d") % Store.i(c["ac"]), "Small"))
	var conds := cond_texts(c)
	var dying := PlayDeathRow.dying(c)
	if dying and not current:
		subs.add_child(PlayDeathRow.new().setup(c, true))
	if not conds.is_empty():
		var cl := _plain(UI.label(", ".join(conds), "Small"))      # review fix C: own names stay as typed
		cl.add_theme_color_override("font_color", AppTheme.WARNING)
		cl.clip_text = true
		cl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		cl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cl.tooltip_text = "\n".join(conds)
		cl.mouse_filter = Control.MOUSE_FILTER_PASS
		subs.add_child(cl)
		HpMotion.appear(cl, "cond:" + id, ", ".join(conds))
	elif dead:
		subs.add_child(UI.label(tr("defeated"), "Small"))
	if subs.get_child_count() > 0:
		text.add_child(subs)
	else:
		subs.free()
	var hp := _plain(UI.label(FigureFace.hp_text(c)))
	hp.add_theme_color_override("font_color", FigureFace.hp_color(c))
	hp.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var bar := FigureFace.Hp.new(c, 52.0)
	bar.size_flags_horizontal = Control.SIZE_SHRINK_END
	var nums := UI.vbox([hp, bar], 3)
	nums.alignment = BoxContainer.ALIGNMENT_CENTER
	var head := UI.hbox([init_btn, face, text, nums, Control.new()], 7)      # the last one: air to the frame
	if dead:
		for part: Control in [face, text]:
			part.modulate.a = 0.5
	var body := UI.vbox([head], 6)
	if current:
		_add_current(body, c)
	var panel := PanelContainer.new()
	panel.name = "Row_" + id
	panel.add_theme_stylebox_override("panel", current_row_style() if current
		else AppTheme.frame(AppTheme.SURFACE2, 8.0, AppTheme.TEXT if id == _target else AppTheme.BORDER, 1.0, 6.0, 4.0))
	panel.add_child(body)
	panel.set_meta("who", {"name": str(c["name"]), "token_id": str(c["token_id"]), "combatant_id": id, "character_id": str(c.get("character_id", ""))})
	panel.set_drag_forwarding(_drag_row.bind(panel), Callable(), Callable())
	_clickable(panel, id, c)
	return panel


func _mark(icon: String, tip: String, col: Color) -> TextureRect:
	var r := UI.icon_rect(icon, 14, col)
	r.tooltip_text = tip
	r.mouse_filter = Control.MOUSE_FILTER_PASS
	return r


func _clickable(panel: PanelContainer, id: String, c: Dictionary) -> void:
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	panel.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb == null or not mb.pressed:
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			var twice := str(_click[0]) == id and Time.get_ticks_msec() - int(_click[1]) < 400
			_click = [id, Time.get_ticks_msec()]
			_target = id
			focus_token(c, twice)
			invalidate()
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_target = id
			invalidate()
			_target_menu())


## "Poisoned 3 R", "Concentration", "Prone": the conditions of a row with the rounds they still last.
static func cond_texts(c: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	if bool(c["concentration"]):
		out.append(PlayPanel.condition_label("Concentration") + _rounds_text(c, "Concentration"))
	for k: Variant in c["conditions"]:
		out.append(PlayPanel.condition_label(str(k), c["conditions"]) + _rounds_text(c, str(k)))   # playgap: "Exhaustion 3" → its level
	return out


static func _rounds_text(c: Dictionary, cond: String) -> String:
	var n := PlayInitiative.rounds_left(c, cond)
	return "" if n < 0 else (" " + (I18n.t("ends") if n == 0 else I18n.t("%d R##rounds") % n))


## What the open row of the current figure shows under its head.
func _add_current(body: VBoxContainer, c: Dictionary) -> void:
	var id := str(c["id"])
	var ini: PlayInitiative = Play.initiative
	var keys: Array = (c["conditions"] as Array).duplicate()
	if bool(c["concentration"]):
		keys.push_front("Concentration")
	for k: Variant in keys:
		var cond := str(k)
		var n := PlayInitiative.rounds_left(c, cond)
		var text := PlayPanel.condition_label(cond, c["conditions"])
		if n == 0:
			text = tr("%s ends now") % text
		elif n > 0:
			text = tr("%s · 1 more round") % text if n == 1 else tr("%s · %d more rounds") % [text, n]
		var l := _plain(PlayPanel.title_label(text))
		l.tooltip_text = text
		if n == 0:
			l.add_theme_color_override("font_color", AppTheme.WARNING)
		var line := UI.hbox([l], 4)
		if n >= 0:
			line.add_child(UI.button(tr("+1 round"), "", func() -> void: ini.set_rounds(id, cond, n + 1), "Flat"))
		line.add_child(UI.icon_button("x", tr("Remove the condition"), func() -> void: ini.toggle_condition(id, "Exhaustion" if cond.begins_with("Exhaustion") else cond), 14))
		var p := PanelContainer.new()
		p.add_theme_stylebox_override("panel", AppTheme.cell(Color(AppTheme.SURFACE, 0.6), 5.0, AppTheme.WARNING if n == 0 else AppTheme.BORDER, 1.0, 8.0, 1.0))
		p.add_child(line)
		body.add_child(p)
	if PlayDeathRow.dying(c):
		var box := PanelContainer.new()
		box.add_theme_stylebox_override("panel", AppTheme.cell(Color(AppTheme.SURFACE, 0.6), 5.0, AppTheme.WARNING, 1.0, 8.0, 5.0))
		box.add_child(PlayDeathRow.new().setup(c))
		body.add_child(box)
	if bool(c["dead"]):
		return
	var list: Array = _attacks.get("attacks", [])
	if not list.is_empty():
		var info := _plain(PlayPanel.title_label(_attack_note()))
		info.name = "AttackNote"
		info.tooltip_text = info.text
		body.add_child(info)
	for a: Dictionary in list:
		var nm := _plain(PlayPanel.title_label(str(a["name"])))
		nm.tooltip_text = str(a["name"])
		var line := UI.hbox([nm, UI.button(tr("Attack %+d") % int(a["bonus"]), "", func() -> void: _attack(c, a), "",
			tr("Roll the attack (⇧ advantage, ⌥ disadvantage)"))], 5)
		body.add_child(line)
		var dmg: Array = a["damage"]
		for i in dmg.size():
			var f := str(dmg[i])
			var b := UI.button(PlayFightAttacks.formula_text(f), "", func() -> void: _strike(c, a, f), "Danger",
				tr("Roll the damage and put it into the field below"))
			b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			if i == 0:
				line.add_child(b)
				continue
			if i == 1:
				var more := UI.flow([], 5)
				more.alignment = FlowContainer.ALIGNMENT_END
				body.add_child(more)
			(body.get_child(-1) as Control).add_child(b)
	var last := UI.hbox([], 6)
	var bonus: Array = _attacks.get("bonus", [])
	var extra := _plain(PlayPanel.title_label(tr("Bonus action: %s") % ", ".join(PackedStringArray(bonus)) if not bonus.is_empty() else ""))
	extra.theme_type_variation = "Small"
	extra.tooltip_text = extra.text
	last.add_child(extra)
	if _has_block(c):
		var sheet := not str(c["character_id"]).is_empty()
		last.add_child(UI.button(tr("Character sheet") if sheet else tr("Stat block"), "scroll" if sheet else "book-open", func() -> void: _open_block(c)))
	if bonus.is_empty() and not _has_block(c):
		last.free()              # nothing to show: no empty line
	else:
		body.add_child(last)


static func _has_block(c: Dictionary) -> bool:
	return not str(c.get("creature_id", "")).is_empty() or not str(c.get("compendium_id", "")).is_empty() or not str(c.get("character_id", "")).is_empty()


func _open_block(c: Dictionary) -> void:
	PlayPanel.show_creature(self, str(c["name"]), str(c.get("creature_id", "")), str(c.get("compendium_id", "")), str(c.get("character_id", "")), str(c["id"]))


# ---- attacks of the current enemy

func _attack(c: Dictionary, a: Dictionary) -> void:
	var res := PlayFightAttacks.roll_attack(c, a, _attacked)
	if not bool(res.get("ok", false)):
		App.toast(str(res.get("error", "")), "warning")
	elif not res.has("pending"):
		_attacked(res)


func _attacked(res: Dictionary) -> void:
	_last = res
	_note = ""
	invalidate()


func _strike(c: Dictionary, a: Dictionary, formula: String) -> void:
	var res := PlayFightAttacks.roll_damage(c, a, formula, _last, _hit.bind(c))
	if not bool(res.get("ok", false)):
		App.toast(str(res.get("error", "")), "warning")
	elif not res.has("pending"):
		_hit(res, c)


func _hit(res: Dictionary, c: Dictionary) -> void:
	var total := maxi(0, int(res["total"]))
	_amount.text = str(total)
	_struck = str(c["id"])
	_note = tr("Critical damage %d is in the field below") % total if bool(res.get("critical_damage", false)) else tr("Damage %d is in the field below") % total
	invalidate()


## The line above the attacks: the last roll against the target, else who the target is.
func _attack_note() -> String:
	if not _note.is_empty():
		return _note
	var t := _target_data()
	var own := t.is_empty() or str(t.get("id", "")) == Play.initiative.current_id()
	if _last.is_empty():
		return tr("Click on a figure: it is the target") if own else tr("Target: %s") % t["name"]
	var roll := tr("Attack %d") % int(_last["total"])
	if bool(_last.get("crit", false)):
		roll += " " + tr("(critical)")
	elif bool(_last.get("fumble", false)):
		roll += " " + tr("(natural 1)")
	if own:
		return "%s · %s" % [roll, tr("click on the target")]
	return tr("%s against AC %d (%s)") % [roll, Store.i(t.get("ac", 0)), t["name"]] if Store.i(t.get("ac", 0)) > 0 else tr("%s against %s") % [roll, t["name"]]


# ================================================================ "All figures"

func _build_figures() -> void:
	var ini: PlayInitiative = Play.initiative
	_list.add_child(_caption(tr("In the fight · %d") % ini.combatants.size()))
	for c: Dictionary in ini.combatants:
		var id := str(c["id"])
		var tail: Array = []
		if str(c["kind"]) != "pc":
			tail.append(_eye(str(c["token_id"]), bool(c["hidden"]), c))
		tail.append(UI.icon_button("x", tr("Take out of the fight"), func() -> void: ini.remove(id), 16))
		var row := _figure_row(c, str(c["name"]), tr("Character") if str(c["kind"]) == "pc" else _kind_text(c, bool(c["hidden"])), tail, str(c["token_id"]), id)
		_list.add_child(row)
	var out: Array = Play.tokens().filter(func(t: Dictionary) -> bool:
		return str(t.get("kind", "")) != "marker" and ini.find_by_token(str(t["id"])).is_empty()) if Play.has_map() else []
	if out.is_empty():
		return
	_list.add_child(_caption(tr("Only on the map · %d") % out.size()))
	for t: Dictionary in out:
		var tid := str(t["id"])
		var pc := str(t.get("kind", "")) == "pc"
		var hidden := bool(t.get("hidden", false))
		var tail: Array = [] if pc else [_eye(tid, hidden)]
		tail.append(_join_button(func() -> void: PlayTools.token_to_initiative(t)))
		_list.add_child(_figure_row(t, str(t.get("name", "Token")), tr("Character") if pc else _kind_text(t, hidden), tail, tid, "tok:" + tid))


func _join_button(fn: Callable) -> Button:
	return UI.button(tr("Into the fight"), "", fn)


## Shown to / hidden from the players: the figure on the map, else (no token) the line in the players' turn order.
func _eye(token_id: String, hidden: bool, c: Dictionary = {}) -> Button:
	return UI.icon_button("eye-off" if hidden else "eye", tr("Reveal to players") if hidden else tr("Hide from players"), func() -> void:
		if not token_id.is_empty() and not Play.find_token(token_id).is_empty():
			Play.set_token_hidden(token_id, not hidden)
		elif not c.is_empty():
			c["hidden"] = not hidden
		if not c.is_empty():
			Play.initiative.changed.emit(), 16)


static func _kind_text(src: Dictionary, hidden: bool) -> String:
	var enemy := CombatStart.is_enemy(src) if src.has("disposition") else str(src.get("kind", "monster")) == "monster"
	var out := I18n.t("Enemy") if enemy else I18n.t("NPC")
	if bool(src.get("dead", false)) or Store.i(src.get("hp_max", 0)) > 0 and Store.i(src.get("hp", 0)) <= 0:
		out += " · " + I18n.t("defeated")
	return out + (" · " + I18n.t("hidden") if hidden else "")


func _figure_row(src: Dictionary, name: String, sub: String, tail: Array, token_id: String, target: String = "") -> PanelContainer:
	var face := FigureFace.of(src, FACE)
	if sub.ends_with(I18n.t("hidden")):
		face.modulate.a = 0.6
	var nl := _plain(PlayPanel.title_label(name))
	nl.tooltip_text = name
	var sl := _plain(PlayPanel.title_label(sub))
	sl.theme_type_variation = "Small"
	sl.tooltip_text = sub
	var text := UI.vbox([nl, sl], 0)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.alignment = BoxContainer.ALIGNMENT_CENTER
	var row := UI.hbox([face, text], 7)
	for t: Control in tail:
		t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(t)
	var p := PanelContainer.new()
	p.add_child(row)
	p.set_meta("token", token_id)
	p.set_meta("target", target)
	p.set_meta("who", {"name": name, "token_id": token_id, "combatant_id": "" if target.begins_with("tok:") else target,
		"character_id": str(src.get("character_id", ""))})
	p.set_drag_forwarding(_drag_row.bind(p), Callable(), Callable())
	_style_figure(p)
	p.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	p.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb == null or not mb.pressed or not mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			return
		if not target.is_empty():
			_target = target
		var key := target if not target.is_empty() else token_id
		var twice := str(_click[0]) == key and Time.get_ticks_msec() - int(_click[1]) < 400
		_click = [key, Time.get_ticks_msec()]
		focus_token({"token_id": token_id}, twice)
		invalidate()
		if mb.button_index == MOUSE_BUTTON_RIGHT and not target.is_empty():
			_target_menu())
	return p


func _style_figure(p: PanelContainer) -> void:
	var tid := str(p.get_meta("token"))
	var to := str(p.get_meta("target"))
	var on := (not to.is_empty() and to == _target) or (to.is_empty() and not tid.is_empty() and tid == Play.selected_token)
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8.0, AppTheme.TEXT if on else AppTheme.BORDER, 1.0, 6.0, 4.0))


# ================================================================ the bar at the bottom

func _build_bar() -> VBoxContainer:
	_undo_row = UI.hbox([], 6)
	_target_name = _plain(PlayPanel.title_label(""))
	_target_name.name = "TargetName"
	_target_hp = _plain(UI.label("", "Small"))
	_target_hp.name = "TargetHp"
	var more := UI.icon_button("ellipsis-vertical", tr("More for this figure"), _target_menu, 16)
	_amount = UI.line_edit(tr("Number##amount"))
	_amount.name = "Amount"
	_amount.tooltip_text = tr("Amount: Enter = damage, +8 and Enter = healing")
	_amount.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_amount.max_length = 5
	_amount.select_all_on_focus = true
	_amount.size_flags_horizontal = Control.SIZE_FILL
	_amount.custom_minimum_size.x = UI.s(66)
	_amount.text_changed.connect(func(_t: String) -> void:
		_struck = ""
		_sync_target())
	_amount.text_submitted.connect(func(t: String) -> void:
		if t.strip_edges().begins_with("+"):
			heal()
		else:
			damage())
	var row := UI.hbox([_amount], 6)
	for b: Array in [[tr("Damage"), "Danger", damage, "Damage"], [tr("Heal"), "", heal, "Heal"], [tr("Condition"), "", func() -> void: _toggle_pop("cond"), "Cond"]]:
		var btn := UI.button(str(b[0]), "", b[2], str(b[1]))
		btn.name = str(b[3])
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(btn)
	return UI.vbox([_undo_row, UI.hbox([UI.muted(tr("Target##fight")), _target_name, _target_hp, more], 7), row], 6)


## {id?, name, hp, hp_max, hp_temp, ac, …} of the target: the combatant, or the token of a figure outside the fight.
func _target_data() -> Dictionary:
	if _target.begins_with("tok:"):
		var tid := _target.trim_prefix("tok:")
		var c := Play.initiative.find_by_token(tid)
		if not c.is_empty():
			_target = str(c["id"])       # joined meanwhile
			return c
		return Play.find_token(tid) if Play.has_map() else {}
	return Play.initiative.find(_target)


func _in_fight(t: Dictionary) -> bool:
	return not t.is_empty() and not Play.initiative.find(str(t["id"])).is_empty()


## The number in the field (0 = none).
func amount() -> int:
	var digits := ""
	for ch in _amount.text:
		if ch >= "0" and ch <= "9":
			digits += ch
	return mini(digits.to_int(), 9999)


func damage() -> void:
	_change(-1)


func heal() -> void:
	_change(1)


func _change(sign_: int) -> void:
	var n := amount()
	var t := _target_data()
	if t.is_empty() or (sign_ < 0 and _aims_at_itself(t)):
		App.toast(tr("Click on a figure first: it is the target."), "info")
		return
	if n <= 0:
		App.toast(tr("Type a number first."), "info")
		_amount.grab_focus()
		return
	var ini: PlayInitiative = Play.initiative
	var id := str(t["id"])
	_amount.text = ""
	_struck = ""
	_note = ""
	release_typing()
	if not _in_fight(t):
		Play.token_add_hp(id, sign_ * n)
	elif sign_ > 0:
		ini.heal(id, n)
	elif not PlayDeathRow.hit_while_down(str(t.get("character_id", "")), str(t["name"])):
		var res := ini.damage(id, n)
		if Store.i(res.get("concentration_dc", 0)) > 0:
			App.toast(tr("%s: concentration check DC %d.") % [t["name"], Store.i(res["concentration_dc"])], "warning")
		elif bool(res.get("down", false)):
			App.toast(tr("%s goes down.") % t["name"], "info")
	invalidate()


## The keyboard belongs to the map again (Space = next turn).
func release_typing() -> void:
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if f != null and is_ancestor_of(f):
		f.release_focus()


func _sync_bar() -> void:
	if not _bar.visible:
		return
	if _target_data().is_empty():
		_target = Play.initiative.current_id()
	_sync_target()
	UI.clear(_undo_row)
	var log: Array = Play.initiative.hp_log
	_undo_row.visible = not log.is_empty()
	if log.is_empty():
		if _pop_kind == "history":
			_pop_kind = ""
		return
	var last := UI.button(log_text(log[0]), "history", func() -> void: _toggle_pop("history"), "Flat", tr("Show the last changes"))
	last.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	last.clip_text = true
	last.alignment = HORIZONTAL_ALIGNMENT_LEFT
	last.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	last.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var undo := UI.button(tr("Undo"), "undo-2", func() -> void: Play.undo_hp(0), "", tr("Take back the last change of hit points"))
	undo.name = "Undo"
	_undo_row.add_child(last)
	_undo_row.add_child(undo)


## "Goblin 3: −7 HP"
static func log_text(e: Dictionary) -> String:
	var parts := PackedStringArray()
	if int(e["dhp"]) != 0:
		parts.append(I18n.t("%s HP") % _signed(int(e["dhp"])))
	if int(e["dtemp"]) != 0:
		parts.append(I18n.t("%s temporary") % _signed(int(e["dtemp"])))
	if parts.is_empty():
		parts.append(I18n.t("maximum %s") % _signed(int(e["dmax"])) if int(e["dmax"]) != 0 else I18n.t("state changed"))
	return "%s: %s" % [e["name"], ", ".join(parts)]


static func _signed(n: int) -> String:
	return "+%d" % n if n > 0 else "−%d" % absi(n)


## The damage in the field was rolled by the current figure, and nobody was clicked yet.
func _aims_at_itself(t: Dictionary) -> bool:
	return not _struck.is_empty() and str(t.get("id", "")) == _struck


func _sync_target() -> void:
	var t := _target_data()
	if _aims_at_itself(t):
		_target_name.text = tr("click on the target")
		_target_name.tooltip_text = _target_name.text
		_target_hp.text = ""
		return
	_target_name.text = str(t.get("name", "–"))
	_target_name.tooltip_text = _target_name.text
	if t.is_empty():
		_target_hp.text = ""
		return
	var n := amount()
	if n <= 0:
		_target_hp.text = tr("HP %s") % FigureFace.hp_text(t)
		return
	var hp := Store.i(t.get("hp", 0))
	if _amount.text.strip_edges().begins_with("+"):
		var top := Store.i(t.get("hp_max", 0))
		_target_hp.text = tr("%d → %d HP") % [hp, mini(hp + n, top) if top > 0 else hp + n]
		return
	var absorbed := mini(Store.i(t.get("hp_temp", 0)), n)
	_target_hp.text = tr("%d → %d HP") % [hp, maxi(0, hp - n + absorbed)] + ((" · " + tr("%d temporary") % absorbed) if absorbed > 0 else "")


# ---- conditions / last changes above the bar

func _toggle_pop(kind: String) -> void:
	if kind == "cond" and _target_data().is_empty():
		App.toast(tr("Click on a figure first: it is the target."), "info")
		return
	_pop_kind = "" if _pop_kind == kind else kind
	invalidate()


func _sync_pop() -> void:
	UI.clear(_pop)
	_pop.visible = _bar.visible and not _pop_kind.is_empty()
	if not _pop.visible:
		return
	_pop.add_theme_stylebox_override("panel", _bar_style())
	var t := _target_data()
	var title := _plain(PlayPanel.title_label(tr("Conditions: %s") % t.get("name", "") if _pop_kind == "cond" else tr("Last changes")))
	title.theme_type_variation = "H3"
	var close := UI.icon_button("x", tr("Close"), func() -> void: _toggle_pop(_pop_kind), 14)
	var body := _cond_body(t) if _pop_kind == "cond" else _history_body()
	var sc := UI.scroll(body)
	sc.size_flags_vertical = Control.SIZE_FILL
	_pop.add_child(UI.vbox([UI.hbox([title, close], 6), sc], 6))
	_fit_pop.call_deferred(sc, body)


## As tall as its content, at most a good part of the tab (the rest scrolls). Flowing chips know their height only
## after the layout has given them their width.
func _fit_pop(sc: ScrollContainer, body: Control) -> void:
	if is_instance_valid(sc) and is_instance_valid(body):
		sc.custom_minimum_size.y = minf(body.get_combined_minimum_size().y, maxf(UI.s(90), size.y * 0.42))
		body.minimum_size_changed.connect(func() -> void:
			sc.custom_minimum_size.y = minf(body.get_combined_minimum_size().y, maxf(UI.s(90), size.y * 0.42)))


func _cond_body(t: Dictionary) -> Control:
	var body := UI.vbox([], 8)
	var id := str(t.get("id", ""))
	var fighting := _in_fight(t)
	if fighting:
		var group := ButtonGroup.new()
		var row := UI.flow([], 4)
		for n: int in DURATIONS:
			var b := UI.chip(tr("No end##duration") if n == 0 else str(n), _dur == n)
			b.button_group = group
			b.tooltip_text = tr("Stays until you remove it") if n == 0 else tr("Rounds; counted at the start of the figure's own turns")
			b.pressed.connect(func() -> void: _dur = n)
			row.add_child(b)
		body.add_child(UI.vbox([UI.muted(tr("Lasts (rounds)")), row], 3))
	body.add_child(_cond_chips(t, id, fighting))
	return body


func _cond_chips(t: Dictionary, id: String, fighting: bool) -> HFlowContainer:
	var chips := UI.flow([], 4)
	var on_token: Array = [] if fighting else Play.token_conditions(id)
	for cond: String in _chip_keys(t) if fighting else Conditions.chip_keys(on_token):
		var on := PlayInitiative.has_cond(t, cond) if fighting else PlayPanel.condition_on(on_token, cond)
		var text := PlayPanel.condition_label(cond, t["conditions"] if fighting else on_token)
		var chip := UI.chip(Conditions.chip_text(text), on, func(now: bool) -> void:
			if not fighting:
				Play.token_toggle_condition(id, cond)
				return
			Play.initiative.toggle_condition(id, cond)
			if now and _dur > 0:
				Play.initiative.set_rounds(id, cond, _dur))
		chip.tooltip_text = text   # gate: a long own name is cut on the chip
		chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED   # review fix C: already translated; own names stay as typed
		chip.set_drag_forwarding(func(_at: Vector2) -> Variant:
			DragCard.put(chip, text, "heart-pulse")
			return DragData.condition(cond, _dur if fighting else 0), Callable(), Callable())
		chips.add_child(chip)
	chips.add_child(ConditionsPanel.manage_button(self))   # token art (B2)
	return chips


## Condition chips of a combatant: the catalogue's menu keys plus what it carries (a hidden / deleted condition stays
## switchable); a set concentration flag keeps its chip.
static func _chip_keys(c: Dictionary) -> Array:
	var keys := Conditions.chip_keys(c["conditions"])
	if bool(c["concentration"]) and not keys.has("Concentration"):
		keys.append("Concentration")
	return keys


func _history_body() -> Control:
	var body := UI.vbox([], 2)
	var log: Array = Play.initiative.hp_log
	for i in mini(HISTORY, log.size()):
		var l := _plain(PlayPanel.title_label(log_text(log[i])))
		body.add_child(UI.hbox([l, UI.button(tr("Undo"), "undo-2", func() -> void: Play.undo_hp(i), "Flat")], 6))
	return body


# ================================================================ the end of a fight

func _open_ending() -> void:
	_ending = true
	_pop_kind = ""
	invalidate()


func _build_ending() -> void:
	var ini: PlayInitiative = Play.initiative
	var foes := _foes()
	var dead := foes.filter(func(c: Dictionary) -> bool: return bool(c["dead"]))
	_head.add_child(UI.label(tr("End the fight"), "H2"))
	_head.add_child(_caption(tr("%d of %d enemies defeated") % [dead.size(), foes.size()]))
	_list.add_child(UI.card(tr("Evaluation"), PlayFightReport.new().setup(ini.record.summary(ini.round_no))))
	var loot := PlayLoot.defeated().size() if Play.has_map() else 0
	var take := UI.button(tr("Loot the defeated (%d)") % loot, "package", func() -> void: PlayLoot.loot_defeated(self), "", tr("Rolls the loot tables of the defeated creatures."))
	take.disabled = loot == 0
	take.name = "Loot"
	_list.add_child(UI.card(I18n.t("Loot"), UI.vbox([UI.muted(tr("Rolls the loot tables of the defeated creatures.") if loot > 0 else tr("Nobody left to loot."), true), take], 8)))
	var clean := UI.toggle(tr("Take defeated enemies off the map"), clean_dead(), func(on: bool) -> void: App.set_setting("play_clean_dead", on))
	clean.name = "Clean"
	clean.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var tidy := UI.vbox([clean], 6)
	if loot > 0:
		tidy.add_child(UI.muted(tr("Loot first: what is taken off the map can no longer be looted."), true))
	_list.add_child(UI.card(tr("Clear up"), tidy))
	var back := UI.button(tr("Back to the fight"), "", func() -> void:
		_ending = false
		invalidate())
	var done := UI.button(tr("End the fight"), "check", finish, "Primary")
	done.name = "Finish"
	for b: Button in [back, done]:
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_foot_box.add_child(UI.flow([back, done], 8))


static func clean_dead() -> bool:
	return bool(App.get_setting("play_clean_dead", true))


## The fight is over: round 0 (triggers "combat ends"), defeated enemies leave the list and, if wanted, the map.
func finish() -> void:
	var ini: PlayInitiative = Play.initiative
	var dead := _foes().filter(func(c: Dictionary) -> bool: return bool(c["dead"]))
	_ending = false
	ini.stop()
	if not clean_dead():
		return
	for c: Dictionary in dead:
		var tid := str(c["token_id"])
		if not tid.is_empty() and not Play.find_token(tid).is_empty():
			Play.remove_token(tid)
		elif not tid.is_empty():
			continue          # it stands on another level of the map: it stays there, and in the list
		ini.remove(str(c["id"]))


# ================================================================ menus, adding figures

func _add_button() -> Button:
	return UI.icon_button("plus", tr("Add figures"), func() -> void:
		var items: Array = [
			[tr("Encounter of the scene"), "swords", _add_encounter],
			[tr("Add by hand …"), "plus", _add_manual],
			[tr("Random encounter …"), "dices", open_random_encounter]]
		if Play.initiative.in_combat():
			items.push_front([tr("Party"), "users", func() -> void: Play.add_party_to_initiative(not Input.is_key_pressed(KEY_SHIFT))])
		UI.context_menu(self, items))


static func _switch(title: String, setting: String) -> Array:
	var on := bool(App.get_setting(setting, true))
	return [title, "", func() -> void: App.set_setting(setting, not on), on]


func _show_menu() -> void:
	var ini: PlayInitiative = Play.initiative
	var items: Array = []
	if ini.in_combat():
		items = [
			[tr("End the fight …"), "flag", _open_ending],
			null,
			_switch(tr("Map follows the turn"), PlayTurnFollow.FOLLOW),
			_switch(tr("Reminder at the start of a turn"), PlayTurnFollow.NOTES),
			null,
			[tr("Reroll all"), "dices", func() -> void: ini.roll_all()],
			[tr("Roll missing only"), "dice-5", func() -> void: ini.roll_all(true)],
			[tr("Sort by initiative"), "list-ordered", func() -> void: ini.sort()],
			null]
	elif not ini.record.blows.is_empty():
		items = [[tr("Evaluation of the last fight"), "chart-column", func() -> void: PlayFightReport.open(self, ini.record.summary(ini.record.rounds))], null]
	items.append_array([
		[tr("Remove enemies"), "skull", func() -> void:
			for c in ini.combatants.duplicate():
				if str(c["kind"]) != "pc":
					ini.remove(str(c["id"]))],
		[tr("Clear list"), "trash-2", func() -> void: UI.confirm(self, tr("Clear initiative"), tr("Remove all combatants from the initiative?"), func() -> void: ini.clear(), I18n.t("Clear##list"))],
	])
	UI.context_menu(self, items)


## Everything else for the target (⋮ in the bar, right click on a row).
func _target_menu() -> void:
	var c := _target_data()
	if c.is_empty():
		return
	var id := str(c["id"])
	var ini: PlayInitiative = Play.initiative
	var items: Array = []
	if not _in_fight(c):
		items = [
			[I18n.t("Into the fight"), "swords", func() -> void: PlayTools.token_to_initiative(c)],
			[tr("Center the map on the token"), "crosshair", func() -> void: focus_token({"token_id": id}, true)]]
		if _has_block(c):
			items.append([tr("Stat block") if str(c.get("character_id", "")).is_empty() else tr("Character sheet"), "book-open", func() -> void: _open_block(c)])
		UI.context_menu(self, items)
		return
	items = [
		[tr("Temporary hit points …"), "shield-half", func() -> void:
			UI.prompt(self, tr("Temporary hit points"), "%s:" % c["name"], str(amount()) if amount() > 0 else str(Store.i(c["hp_temp"])), func(t: String) -> void:
				if t.strip_edges().is_valid_int():
					ini.set_temp_hp(id, t.strip_edges().to_int()))],
		[tr("Set hit points …"), "heart-pulse", func() -> void: UI.prompt(self, tr("Hit points"), tr("Current/maximum (e.g. 12/30):"), "%d/%d" % [Store.i(c["hp"]), Store.i(c["hp_max"])], func(t: String) -> void:
			var parts := t.split("/")
			if parts[0].strip_edges().is_valid_int():
				ini.set_hp(id, parts[0].strip_edges().to_int(), parts[1].strip_edges().to_int() if parts.size() > 1 and parts[1].strip_edges().is_valid_int() else -1))],
		[tr("Revive") if bool(c["dead"]) else tr("Kill"), "skull", func() -> void: ini.set_dead(id, not bool(c["dead"]))],
		[tr("Change initiative"), "list-ordered", func() -> void: _edit_init(c)],
		null]
	if _has_block(c):
		items.append([tr("Stat block") if str(c["character_id"]).is_empty() else tr("Character sheet"), "book-open", func() -> void: _open_block(c)])
	if Play.has_map():
		if str(c["token_id"]).is_empty():
			items.append([tr("Link to the token selected on the map"), "link", func() -> void: _link_token(c)])
		else:
			items.append([tr("Center the map on the token"), "crosshair", func() -> void: focus_token(c, true)])
	items.append_array([
		[tr("Hide on the player display") if not bool(c["hidden"]) else tr("Show on the player display"), "eye-off" if not bool(c["hidden"]) else "eye", func() -> void:
			c["hidden"] = not bool(c["hidden"])
			ini.changed.emit()],
		[tr("Rename …"), "pencil", func() -> void: UI.prompt(self, tr("Rename"), tr("Name:"), str(c["name"]), func(t: String) -> void:
			c["name"] = t
			ini.changed.emit())],
		null,
		[tr("Take out of the fight"), "trash-2", func() -> void: ini.remove(id)]])
	UI.context_menu(self, items)


# ================================================================ tokens

## Level of the combatant's token when it is NOT the shown level ("" = shown level / no token).
static func token_level(c: Dictionary) -> String:
	var tid := str(c["token_id"])
	if tid.is_empty() or not Play.has_map() or not MapLevels.is_multi(Play.active_map()):
		return ""
	if not Play.find_token(tid).is_empty():
		return ""
	for e in MapLevels.all_tokens(Play.active_map()):
		if str((e["token"] as Dictionary).get("id", "")) == tid:
			return str(e["level"])
	return ""


## Select the combatant's token on the map (on another level: go there); center: the map moves to it.
static func focus_token(c: Dictionary, center: bool = false) -> void:
	var tid := str(c["token_id"])
	if tid.is_empty() or not Play.has_map():
		return
	var t := Play.find_token(tid)
	if t.is_empty():
		# levels (playint): jump to the level the token stands on
		var lvl := token_level(c)
		if lvl.is_empty() or not PlayLevels.show(lvl):
			return
		t = Play.find_token(tid)
		center = true
	if t.is_empty():
		return
	Play.set_selected(tid)
	if center:
		Play.get_view().center_on(Store.v2(t.get("pos")))


func _link_token(c: Dictionary) -> void:
	if Play.selected_token.is_empty():
		App.toast(tr("Select a token on the map first."), "info")
		return
	var other := Play.initiative.find_by_token(Play.selected_token)
	if not other.is_empty():
		other["token_id"] = ""
	c["token_id"] = Play.selected_token
	Play.initiative.changed.emit()


func _edit_init(c: Dictionary) -> void:
	UI.prompt(self, tr("Initiative"), tr("Initiative of %s:") % c["name"], CombatStart.init_text(Store.f(c["init"])), func(text: String) -> void:
		if text.replace(",", ".").is_valid_float():
			Play.initiative.set_init(str(c["id"]), text.replace(",", ".").to_float()))


func _add_encounter() -> void:
	var entries: Array = Play.active_scene().get("encounter", [])
	if entries.is_empty():
		App.toast(tr("The scene has no encounter. Enemies are added in the campaign view."), "info")
		return
	var n := 0
	Play.journal.encounter(entries, false)   # playint: session log
	for e in entries:
		if e is Dictionary:
			n += Play.spawn_entry(e, false, true).size()
	App.toast(tr("1 enemy added.") if n == 1 else tr("%d enemies added.") % n, "success")


func _add_manual() -> void:
	var name := UI.line_edit(tr("Name"), "")
	var kind := UI.option([[tr("Enemy"), "monster"], [tr("NPC"), "npc"], [tr("Player character"), "pc"]], "monster")
	var init := UI.spin(-10, 60, 1, 10)
	var roll := UI.check(tr("roll (d20 + bonus)"), true)
	var bonus := UI.spin(-10, 20, 1, 0)
	var hp := UI.spin(0, 9999, 1, 10)
	var ac := UI.spin(0, 40, 1, 10)
	var count := UI.spin(1, 30, 1, 1)
	var form := UI.vbox([
		UI.form_row(tr("Name"), name), UI.form_row(tr("Kind"), kind), UI.form_row(tr("Count"), count),
		UI.form_row(tr("Initiative"), UI.hbox([init, roll])), UI.form_row(tr("Init bonus"), bonus),
		UI.form_row(tr("Hit points"), hp), UI.form_row(tr("Armor class"), ac),
	], 8)
	UI.dialog(self, tr("Add combatant"), form, func() -> void:
		var base := name.text.strip_edges()
		if base.is_empty():
			base = tr("Combatant")
		var n := int(count.value)
		for i in n:
			var c := PlayInitiative.combatant(Play.initiative.unique_name(base, n > 1), str(UI.option_value(kind)))
			c["init_bonus"] = int(bonus.value)
			if roll.button_pressed:
				var r: Dictionary = Play.initiative.roll_d20(int(bonus.value))   # playint: DiceEngine
				c["init"] = float(r["total"])
				c["init_roll"] = str(r["text"])
			else:
				c["init"] = init.value
			c["rolled"] = true
			c["hp"] = int(hp.value)
			c["hp_max"] = int(hp.value)
			c["ac"] = int(ac.value)
			Play.initiative.add(c), tr("Add"), 420)
	name.grab_focus.call_deferred()


## Background of the row whose turn it is: the surface tinted with the accent, as far as the text stays readable on it
## (a dark accent ground made the dark text of a light design unreadable).
## The row of whoever's turn it is: the accent-tinted ground, a frame and a bar on the left that also read with a very
## dark or very light accent.
static func current_row_style() -> StyleBox:
	var bg := current_row_bg()
	var mark := AppTheme.ACCENT if AppLooks.contrast(AppTheme.ACCENT, bg) >= 3.0 else AppTheme.readable_on(bg)
	var sb := AppTheme.sb(bg, 8.0, mark, 1.5, 8.0, 6.0)      # flat on purpose: the bar on the left is part of it
	sb.border_width_left = UI.s(4)
	sb.content_margin_left = UI.s(10)
	return sb


static func current_row_bg() -> Color:
	var t := 0.3
	while t > 0.0:
		var c := AppTheme.SURFACE2.lerp(AppTheme.ACCENT, t)
		if AppLooks.contrast(AppTheme.TEXT, c) >= 4.5:
			return c
		t -= 0.05
	return AppTheme.SURFACE2
