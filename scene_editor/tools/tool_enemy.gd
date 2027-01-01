class_name SeEnemyTool
extends SeFigureTool
## Enemies (G). The panel has three tabs – bestiary (EnemyFinder), saved groups (EnemyGroups), who is in the scene – and
## below them, always in sight, the card that says what is placed (EnemyPickCard): one type in some number or a mixed
## group, the scene group they join, names, hit points, hidden or not, the challenge before → after.
## On the map the figures stand under the pointer in their real size: a click places all of them, ⇧ click one, Esc = done.
## A click on a figure of a group makes that group the target. Dragging from the list does the same (SeFigureCanvas.plan).

const TABS := [["bestiary", "Bestiary", "swords"], ["groups", "Groups##enemies", "users"], ["scene", "In the scene", "map-pin"]]

## idle | type | group (a mixed one) | unknown ("?" figures) | entry (one of the encounter that is not placed yet)
var mode := "idle"
var pick := EnemyPick.new()
## Figures still to place in this round of clicks — derived from the document (the figures placed since arming that
## still stand), so undo / redo keep it right; "entry": what the encounter entry still misses.
var remaining: int:
	get:
		return _remaining_now()
var target := ""                 # group id | SeFigureOps.NEW_GROUP | "" (none)
var entry_id := ""
var tab := "bestiary"
var _armed_n := 0                # how many this round of clicks places
var _armed_ids: Array[String] = []   # figures placed since arming (undo removes them from the document)
var _finder: EnemyFinder         # in the panel (null while the wide panel has the list)
var _tabs: AppTabs
var _page: VBoxContainer
var _built := ""                 # the tab the panel shows


## What the card asks this tool.
class CardHost extends EnemyPickCard.Host:
	var t: SeEnemyTool

	func _init(tool: SeEnemyTool) -> void:
		t = tool

	func groups() -> Array:
		return t._group_items()

	func target() -> Variant:
		return t.target

	func set_target(v: Variant) -> void:
		t.set_target(str(v))

	func names() -> String:
		return t._names_line()

	func challenge() -> Dictionary:
		return t._challenge()

	func hidden_note() -> String:
		return t._hidden_note()

	func armed() -> bool:
		return t.mode in ["type", "group"]

	func place() -> void:
		t.arm("group" if t.pick.collecting else "type")

	func stop() -> void:
		t.disarm()

	func more(box: VBoxContainer) -> void:
		if t.pick.hidden:
			box.add_child(UI.hbox([UI.expand(UI.muted(t._hidden_note(), true), true, false), UI.button(I18n.t("In the flow"), "zap", func() -> void: t.ed.set_tool("flow"), "Flat")], 6))

	func empty(box: VBoxContainer) -> void:
		box.add_child(t._unknown_button())


func _init_tool() -> void:
	super._init_tool()
	pick.changed.connect(_on_pick)


func panel_info() -> String:
	return ""


func type_name() -> String:
	return EnemyPick.name_of(pick.ref) if not pick.ref.is_empty() else ""


func _target_name() -> String:
	if target == SeFigureOps.NEW_GROUP:
		return I18n.tf("new group “%s”", [_new_group_name()])
	var g := SceneFigures.group(rec(), target)
	return str(g.get("name", "")) if not g.is_empty() else I18n.t("no group")


func _new_group_name() -> String:
	return I18n.t("New group") if mode == "unknown" or type_name().is_empty() else type_name()


## "Bandits at the bank" for the card at the pointer while `ref` is dragged ("" = they join no group).
func target_text(ref: String) -> String:
	_check_target()
	if target.is_empty():
		return ""
	return I18n.tf("new group “%s”", [EnemyPick.name_of(ref)]) if target == SeFigureOps.NEW_GROUP else _target_name()


func hint() -> String:
	return I18n.t("Enemies – choose a type or collect a group, then click on the map · drag from the list onto the map · Esc: done")


func chip() -> Dictionary:
	var one := " · " + I18n.t("⇧ only one") if remaining > 1 else ""
	match mode:
		"type":
			return {"title": "%s → %s" % [type_name(), _target_name()], "color": COL_ENEMY,
				"text": I18n.tf("Click: place %d", [remaining]) + one + " · " + I18n.t("Esc: done")}
		"group":
			return {"title": I18n.tf("Group: %s (%d figures)", [pick.group_name(), pick.total()]),
				"text": I18n.t("Click: place it as a whole · Esc: cancel"), "color": COL_ENEMY}
		"unknown":
			return {"title": "%s → %s" % [I18n.t("Enemy without type"), _target_name()], "color": Color(SceneFigures.UNKNOWN_COLOR),
				"text": I18n.t("Click: place a ? figure · set the type later with Select · Esc: done")}
		"entry":
			var e := SceneFigures.find_entry(rec(), entry_id)
			return {"title": I18n.tf("Not placed yet: %s", [str(e.get("name", ""))]), "color": COL_ENEMY,
				"text": I18n.tf("Click: place %d", [remaining]) + one + " · " + I18n.t("Esc: done")}
	return {"title": I18n.t("Enemies##tool"), "text": I18n.t("Choose a type in the bestiary, then click on the map."), "color": COL_ENEMY}


## Enemy tokens of the scene (monsters and "?" figures).
func enemies() -> Array[Dictionary]:
	return scene_items_of("tokens").filter(func(e: Dictionary) -> bool: return SceneFigures.is_enemy(e["item"]))

# ================================================================ state

## Choose a type and arm placing.
func choose_type(r: String) -> void:
	if EnemyDB.record(r).is_empty():
		return
	mode = "idle"
	pick.choose(r)
	arm("type")


## mode type | group | unknown | entry: clicks on the map place from now on.
func arm(m: String) -> void:
	mode = m
	_armed_ids.clear()
	_armed_n = 1 if m == "unknown" else pick.total()
	_check_target()
	_changed()


func disarm() -> void:
	if mode == "idle":
		return
	mode = "idle"
	_armed_ids.clear()
	_armed_n = 0
	_changed()


func _check_target() -> void:
	if target.is_empty() and not _no_group or target != SeFigureOps.NEW_GROUP and not target.is_empty() and SceneFigures.group(rec(), target).is_empty():
		target = _default_target()


var _no_group := false                    # "no group" was chosen on purpose


## The card changed something: another number, a group instead of a type …
func _on_pick() -> void:
	if mode in ["type", "group"]:
		if pick.members().is_empty():
			mode = "idle"
		elif pick.collecting and mode == "type":
			mode = "idle"                 # a group is being collected: the button of the card places it
		else:
			mode = "group" if pick.collecting else "type"
			_armed_ids.clear()
			_armed_n = pick.total()
	_changed()


func _remaining_now() -> int:
	match mode:
		"idle":
			return 0
		"entry":
			var miss := SceneFigures.not_placed(rec(), ops().tokens()).filter(func(x: Dictionary) -> bool: return str((x["entry"] as Dictionary)["id"]) == entry_id)
			return int(miss[0]["missing"]) if not miss.is_empty() else 0
	if _armed_ids.is_empty():
		return _armed_n
	var have := {}
	for t: Variant in ops().tokens():
		have[str((t as Dictionary).get("id", ""))] = true
	return maxi(0, _armed_n - _armed_ids.filter(func(id: String) -> bool: return have.has(id)).size())


## Arm one encounter entry that is not on the map yet ("Not placed yet" of the line-up).
func arm_entry(eid: String) -> void:
	var miss := SceneFigures.not_placed(rec(), ops().tokens()).filter(func(x: Dictionary) -> bool: return str((x["entry"] as Dictionary)["id"]) == eid)
	if miss.is_empty():
		return
	entry_id = eid
	mode = "entry"
	_armed_ids.clear()
	_changed()


## A saved group: onto the card and placed with the next click.
func arm_pack(gid: String) -> void:
	mode = "idle"
	if pick.load_group(gid):
		arm("group")


func set_count(n: int) -> void:
	pick.set_count(n)


func set_target(gid: String) -> void:
	target = gid
	_no_group = gid.is_empty()
	# an existing group: its figures are shown / hidden at the start as the group is
	if gid != SeFigureOps.NEW_GROUP and not SceneFigures.group(rec(), gid).is_empty():
		pick.hidden = ops().group_hidden(gid)
	pick.changed.emit()


## The first enemy group of the scene, else a new group.
func _default_target() -> String:
	for g: Variant in SceneFigures.groups(rec()):
		if g is Dictionary and str((g as Dictionary).get("kind", "")) != "npcs":
			return str((g as Dictionary)["id"])
	return SeFigureOps.NEW_GROUP


func _changed() -> void:
	if ed.tool == self:
		ed.rebuild_options()
	for f: Variant in [_finder, _wide_finder()]:
		if is_instance_valid(f):
			(f as EnemyFinder).mark(pick.ref if not pick.collecting else "", pick.counts())
	ed.refresh_hint()
	redraw()


func _opts() -> Dictionary:
	return {"group_id": target, "new_group": _new_group_name(), "base_name": pick.base_name, "hidden": pick.hidden, "hp_roll": pick.hp_roll}

# ================================================================ map

func on_press(p: Vector2, m: Dictionary) -> void:
	if mode == "idle":
		press_figure(p, m)
		return
	# a click on a figure of a group makes that group the target
	var hit := view.token_at(p)
	if not hit.is_empty() and mode in ["type", "unknown"]:
		var t := ed.find("token", hit)
		var gid := str(t.get("group_id", ""))
		if not gid.is_empty() and not SceneFigures.group(rec(), gid).is_empty() and str(SceneFigures.group(rec(), gid).get("kind", "")) != "npcs":
			set_target(gid)
			return
	place(p, mod(m, "shift"), m)


## What the next click places: [{ref, cells, face, pos}]. one: a single figure (⇧).
func next_figures(p: Vector2, one := false, m: Dictionary = {}) -> Array[Dictionary]:
	var list: Array[Dictionary] = []
	match mode:
		"type":
			list = EnemyPick.figures([{"ref": pick.ref, "count": maxi(1, remaining)}], one)
		"group":
			list = EnemyPick.figures(pick.mix)
		"unknown":
			list.append({"cells": 1.0, "face": {"name": "?", "kind": "monster"}})
		"entry":
			var e := SceneFigures.find_entry(rec(), entry_id)
			var r := SceneFigures.entry_ref(e)
			list = EnemyPick.figures([{"ref": r, "count": maxi(1, remaining)}], one) if not r.is_empty() else list
			if list.is_empty():
				for i in 1 if one else maxi(1, remaining):
					list.append({"cells": 1.0, "face": {"name": str(e.get("name", "?")), "disposition": "hostile"}})
	var spots := SeFigureCanvas.spots_at(ed, p, list, mod(m, "alt"))
	for i in spots.size():
		list[i]["pos"] = spots[i]
	if spots.is_empty():
		list.clear()
	return list


## Place at a map position: everything that is left, or (one = ⇧) a single figure.
func place(p: Vector2, one: bool = false, m: Dictionary = {}) -> Array[String]:
	var ids: Array[String] = []
	var list := next_figures(p, one, m)
	if list.is_empty():
		App.toast(I18n.t("No room here"), "info")
		return ids
	var spots := list.map(func(f: Dictionary) -> Vector2: return f["pos"])
	match mode:
		"type":
			ids = ops().place_enemies(pick.ref, spots, _opts())
			PlayRecentFigures.note_entry(EnemyDB.encounter_entry(pick.ref))
		"unknown":
			ids = ops().place_unknown(spots, _opts())
		"group":
			ids = ops().place_group(pick.group_name(), list, _opts())
		"entry":
			for q: Vector2 in spots:
				var id := ops().place_entry(entry_id, q)
				if not id.is_empty():
					ids.append(id)
	if ids.is_empty():
		return ids
	# a new group was made by the first click: the next clicks go into it
	if target == SeFigureOps.NEW_GROUP and mode in ["type", "unknown"]:
		target = str(ed.find("token", ids[0]).get("group_id", ""))
	_armed_ids.append_array(ids)
	if mode == "unknown":
		_armed_ids.clear()                # one after the other until Esc
	elif mode == "group" or remaining <= 0:
		mode = "idle"
		_armed_ids.clear()
		_armed_n = 0
	_changed()
	return ids


## Enemies of one type dropped on the map (figures with their places), with the settings of the card.
func drop_enemies(r: String, figures: Array) -> Array[String]:
	_check_target()
	var opts := _opts()
	if r != pick.ref:
		opts["base_name"] = ""
		opts["new_group"] = EnemyPick.name_of(r)
	var ids := ops().place_enemies(r, figures.map(func(f: Dictionary) -> Vector2: return f["pos"]), opts)
	if not ids.is_empty():
		PlayRecentFigures.note_entry(EnemyDB.encounter_entry(r))
		if target == SeFigureOps.NEW_GROUP:
			target = str(ed.find("token", ids[0]).get("group_id", ""))
	_changed()
	return ids


func drop_group(figures: Array, name: String) -> Array[String]:
	return ops().place_group(name, figures, {"hidden": pick.hidden, "hp_roll": pick.hp_roll})


func cancel() -> bool:
	if cancel_drag():
		return true
	if mode != "idle":
		disarm()
		return true
	return false


func deactivate() -> void:
	super.deactivate()
	se().figure_layer.next_click([])


func on_move(p: Vector2, m: Dictionary) -> void:
	_one = mod(m, "shift")
	super.on_move(p, m)


var _one := false


func draw(ci: MapDrawNode) -> void:
	# the target group's figures get rings
	if mode in ["type", "unknown"] and not target.is_empty() and target != SeFigureOps.NEW_GROUP:
		draw_rings(ci, ops().members(target).map(func(t: Dictionary) -> String: return str(t["id"])))
	var show := mode != "idle" and has_cursor() and not dragging() and view.get_global_rect().has_point(view.get_global_mouse_position())
	se().figure_layer.next_click(next_figures(_cur, _one) if show else [], I18n.t("⇧ only one") if remaining > 1 and mode in ["type", "entry"] and not _one else "")

# ================================================================ panel

func build_options(box: VBoxContainer) -> void:
	if not pick.ref.is_empty() and EnemyDB.record(pick.ref).is_empty():
		pick.clear()
	_check_target()
	_tabs = AppTabs.new()
	_tabs.name = "EnemyTabs"
	for t: Array in TABS:
		_tabs.add_tab(str(t[0]), I18n.t(str(t[1])), str(t[2]))
	_tabs.select(tab)
	_tabs.tab_selected.connect(show_tab)
	var out := UI.icon_button("maximize", I18n.t("The bestiary as a wide panel of its own, with the filters beside it"), func() -> void: widen(), 16)
	out.name = "WidenBestiary"
	out.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.add_child(UI.hbox([_tabs, out], 4))
	_page = UI.vbox([], 8)
	_page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(_page)
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_fill_page()
	se().panel.set_footer(EnemyPickCard.new().setup(pick, CardHost.new(self)))
	var ws: Control = se()._workspace
	if not ws.layout_changed.is_connected(_on_layout):
		ws.layout_changed.connect(_on_layout)


## The list keeps its place, its search and its pictures: only what changed is brought up to date.
func keep_panel() -> bool:
	if _page == null or not is_instance_valid(_page) or _page.is_queued_for_deletion() or not _page.is_inside_tree():
		return false
	refresh_panel()
	return true


func panel_follows_doc() -> bool:
	return false


func refresh_panel() -> void:
	if _page == null or not is_instance_valid(_page):
		return
	_check_target()
	_tabs.set_badge("scene", str(enemies().size()) if not enemies().is_empty() else "")
	if _built == "scene":
		_fill_page()
	var card := se().panel.footer().find_child("PickCard", true, false) as EnemyPickCard
	if card != null:
		card.refresh()


func show_tab(key: String) -> void:
	tab = key
	if _tabs != null and is_instance_valid(_tabs):
		_tabs.select(key)
		_fill_page()


func _fill_page() -> void:
	UI.clear(_page)
	_finder = null
	_built = tab
	_tabs.set_badge("scene", str(enemies().size()) if not enemies().is_empty() else "")
	match tab:
		"groups":
			var g := EnemyGroups.new().setup(ops().campaign_id(), pick.saved_id if pick.collecting else "")
			g.picked.connect(func(id: String) -> void: arm_pack(id))
			_page.add_child(g)
		"scene":
			_build_in_scene(_page)
		_:
			if _wide_finder() != null:
				_page.add_child(UI.muted(I18n.t("The bestiary is open as a panel of its own") + ". " + I18n.t("What you choose there is placed from here."), true))
				var back := UI.button(I18n.t("Bring it back"), "panel-right", func() -> void: se()._workspace.hide_panel("enemies"))
				back.name = "BestiaryBack"
				_page.add_child(back)
			else:
				_finder = make_finder("scene")
				_page.add_child(_finder)


## A list of enemy types that works for this tool.
func make_finder(place_name: String) -> EnemyFinder:
	var levels := EncounterMath.party_levels(ops().campaign_id())
	var avg := 0.0
	for l: Variant in levels:
		avg += float(l) / levels.size()
	var f := EnemyFinder.new()
	f.drag_of = func(r: String, from: Control) -> Variant:
		var data: Variant = pick.drag_data(r)
		if data != null:
			DragCard.put(from, str((data as Dictionary)["name"]), "skull", pick.count)
		return data
	f.setup({"place": place_name, "add": true, "recent": true, "party_cr": maxf(1.0, roundf(avg)) if not levels.is_empty() else -1.0})
	f.mark(pick.ref if not pick.collecting else "", pick.counts())
	f.picked.connect(func(r: String) -> void:
		_be_active()
		choose_type(r))
	f.accepted.connect(func(r: String) -> void: f.look(r, f.hits.place_of(r)))
	f.added.connect(func(r: String) -> void:
		_be_active()
		pick.add(r))
	return f


func _be_active() -> void:
	if ed.tool != self:
		ed.set_tool("enemy")


func _wide_finder() -> EnemyFinder:
	var ws: Control = se()._workspace
	if ws == null or ws.layout == null or not ws.has_panel("enemies"):
		return null
	var p := ws.page("enemies").get_child(0) as SeEnemyPanel
	return p.finder if p != null and p.finder != null else null


## Takes the list out of the panel into a wide one.
func widen() -> void:
	se()._workspace.detach("enemies", 760.0, 560.0)
	show_tab.call_deferred("bestiary")


func _on_layout() -> void:
	if ed.tool == self and tab == "bestiary" and _page != null and is_instance_valid(_page) and (_finder == null) != (_wide_finder() != null):
		_fill_page.call_deferred()


func _group_items() -> Array:
	var items: Array = []
	for g: Variant in SceneFigures.groups(rec()):
		if g is Dictionary and str((g as Dictionary).get("kind", "")) != "npcs":
			var gd: Dictionary = g
			items.append(["%s (%d)" % [str(gd.get("name", "")), ops().members(str(gd["id"])).size()] + ("" if bool(gd.get("visible", true)) else " · " + I18n.t("hidden")), str(gd["id"])])
	items.append([I18n.tf("+ New group “%s”", [_new_group_name()]), SeFigureOps.NEW_GROUP])
	items.append([I18n.t("— no group —"), ""])
	return items


func _names_line() -> String:
	var base := pick.base_name if not pick.base_name.is_empty() else type_name()
	return SceneFigures.names_text(SceneFigures.next_names(ops().tokens(), base, maxi(1, remaining if mode == "type" and remaining > 0 else pick.count)))


func _hidden_note() -> String:
	if not pick.hidden:
		return I18n.t("The players see the figures from the start of the scene.")
	var trs := SceneFigures.appear_triggers(rec(), target) if target != SeFigureOps.NEW_GROUP and not pick.collecting else []
	if not trs.is_empty():
		return I18n.tf("They appear with “%s” through the trigger “%s”.", [_target_name(), str(trs[0].get("name", ""))])
	return I18n.t("Appears through: choose a trigger in the flow (A) – “Group appears”.")


## The group they join before → with them; a mixed group is a new one.
func _challenge() -> Dictionary:
	var gid := target if target != SeFigureOps.NEW_GROUP and not pick.collecting else "__none__"
	var before := ops().group_challenge(gid)
	var extra: Array = pick.entries()
	if mode == "type" and remaining > 0:
		extra = [EnemyDB.encounter_entry(pick.ref, remaining)]
	return {"before": str(before.get("label_text", "")) if bool(before.get("rateable", false)) else "", "after": ops().group_challenge(gid, extra)}


func _unknown_button() -> Control:
	var on := mode == "unknown"
	var b := UI.button(I18n.t("Click on the map · Esc: done") if on else I18n.t("Place a ? figure, type later"), "circle-help", func() -> void:
		if mode == "unknown":
			disarm()
		else:
			arm("unknown"), "Primary" if on else "", I18n.t("Set the type later: click the figure with Select, then “Set type …”. Until then it does not count for the challenge."))
	b.name = "PlaceUnknown"
	return b


## Who is there already, by their groups. A click shows the figure on the map.
func _build_in_scene(box: VBoxContainer) -> void:
	var list := enemies()
	box.add_child(_unknown_button())
	if list.is_empty():
		box.add_child(UI.empty_state("swords", I18n.t("No enemies in this scene yet."), I18n.t("Choose a type in the bestiary, then click on the map.")))
		return
	var by := {}
	for e in list:
		(by.get_or_add(str((e["item"] as Dictionary).get("group_id", "")), []) as Array).append(e["item"])
	var rows := UI.vbox([], 2)
	rows.name = "InScene"
	for gid: String in by:
		var g := SceneFigures.group(rec(), gid)
		var head := EnemyPickCard._line(str(g.get("name", I18n.t("no group"))) if not g.is_empty() else I18n.t("no group"), "Small", AppTheme.MUTED)
		head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var r := ops().group_challenge(gid)
		var line := UI.hbox([head], 6)
		if bool(r.get("rateable", false)):
			line.add_child(EnemyPickCard._free(str(r["label_text"]), AppTheme.ink(SceneFigures.tone_color(int(r["tone"])), 0.1)))
		rows.add_child(UI.margin(line, 0, 4, 4))
		for t: Dictionary in by[gid]:
			rows.add_child(_scene_row(t))
	box.add_child(UI.scroll(rows))


func _scene_row(t: Dictionary) -> Control:
	var id := str(t["id"])
	var name := EnemyPickCard._line(str(t.get("name", "")))
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sub := PackedStringArray()
	if bool(t.get("unknown", false)):
		sub.append(I18n.t("type not set"))
	elif Store.i(t.get("hp_max", 0)) > 0:
		sub.append(I18n.t("HP %d") % Store.i(t["hp_max"]))
	if bool(t.get("hidden", false)):
		sub.append(I18n.t("hidden"))
	var row := UI.hbox([FigureFace.of(t, 28), name, EnemyPickCard._free(" · ".join(sub), AppTheme.MUTED)], 8)
	for c: Node in [row] + row.get_children():
		(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	var b := Button.new()
	b.name = "InScene_" + id
	b.theme_type_variation = "Nav"
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = I18n.t("Show on the map")
	b.custom_minimum_size.y = UI.s(38)
	b.pressed.connect(func() -> void: show_item("token", id))
	var in_it := UI.margin(row, 0, 6, 2)
	in_it.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(in_it))
	return b
