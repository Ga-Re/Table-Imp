extends Control
## Shared workspace of the views with a canvas: map and scene editor, Play, asset editor. The view owns the panels and
## the canvas. Only their frames are rebuilt on a structural change, never the panels themselves.
##
## Special panels (options of register):
##   extra       not part of an arrangement until somebody shows it (Layout menu)
##   strip       the edges where it is a slim strip without a header (["top", "bottom"]); elsewhere it is a normal panel
##   home        Callable(place): the panel has a place of its own over the canvas; called whenever it is not docked
##   places      [[place, label], …] of that home; the first one is the usual one
##   form        Callable(form): told before it is placed: "strip:<edge>", "panel" or "" (not docked)
##   join        the panel it stands next to as a tab when it is shown for the first time
##   tip         tooltip of its tab

signal layout_changed
signal page_changed(key: String)
signal editing_changed(on: bool)
## A drawer slides over the canvas and covers this part of the window (empty: none).
signal covered(rect: Rect2)

const Layout = preload("res://editor/ed_dock_layout.gd")
const DockDrag = preload("res://editor/ed_dock_drag.gd")
const PRESET_NAMES := ["Studio", "Adaptive docks", "Asset workspace", "Free workspace"]
const ARROWS := {"left": "chevron-left", "right": "chevron-right", "top": "chevron-up", "bottom": "chevron-down"}
const EDGE_NAMES := ["Dock left", "Dock right", "Dock above", "Dock below"]
const QUICK_POSITIONS := ["Vertical · Left", "Vertical · Right", "Horizontal · Top", "Horizontal · Bottom"]
const RAIL := 40.0
const GAP := 6.0
const OWN_ID := 40                      # menu ids: arrangements of one's own, panels, places of a panel with a home
const PANEL_ID := 100
const PLACE_ID := 200
const MOST_OWN := 25
const UNDO_DEPTH := 20
const DWELL := 0.5                      # seconds something is held over a tab or an icon until its panel opens
const MANY := 9                         # more panels than this: the menu lists them in a submenu

var layout: Layout
var mode := "studio"
var editing := false
var focus_mode_on := false
var _maximized := ""
var _setting: String
var _default_width: float
var _profiles := {}
var _center: Control
var _quick: QuickBar
var _levels: EdLevels
var _status: StatusBar
var _panels := {}
var _pages := {}
var _hosts := {}
var _rails := {}
var _handles := {}
var _splits := {}
var _right_grip: DockResizer
var _right_pages: AppTabPages
var _shelf := Control.new()
var _chrome := Control.new()
var _menu: MenuButton
var _edit_button: Button
var _edit_controls: Array[Control] = []
var _context := PopupMenu.new()
var _context_key := ""
var _drawer := ""
var _slide := 0.0
var _tween: Tween
var _delay := Timer.new()
var _drag := {}
var _preview: DockDrag
var _drop := {}
var _own: Array = []                    # arrangements of one's own: {id, name, base, first}
var _past: Array = []                   # what to go back to: {mode, data, text}
var _hold := {}                         # something is dragged over the panels: {key, time, fronts, drawer}
var _bands := {}                        # edge -> the strips there
var _frames := {}                       # strip -> its frame in the band
var _hidden := {}                       # pages the view switched off for now
var _front := {}                        # …those that were in front
var _badges := {}
var _rail_buttons := {}
var _plans := {}
var _order := ["top", "bottom", "right", "left"]
var _min_center := 0.0
var _squeezed := []                     # edges that lie folded because the canvas would get too small
var _last_side := "right"
var _z := 0
var _occasion := ""                     # menu text of the switch "another arrangement while …"
var _by_occasion := false
var _busy_mode := "adaptive"
var _calm_mode := "studio"
var _busy := false
var _cover := Rect2()
var _menus: Array[PopupMenu] = []
var _quiet := false                     # tabs change because a page is switched off, not because of a click


func bind_toolbars(quick: QuickBar, levels: EdLevels) -> void:
	_quick = quick
	_levels = levels
	if _quick != null:
		_quick.enable_docking(_begin_drag.bind({"quick": true}))
		_quick.menu_asked.connect(_quick_menu)
	if layout != null:
		_sync_toolbars()


## The view's status bar: the menu shows, hides and sets it up.
func bind_status(bar: StatusBar) -> void:
	_status = bar


func _sync_toolbars() -> void:
	if _levels != null:
		_levels.set_bar_vertical(layout.levels_vertical)
	if _quick != null:
		_quick.place_on(layout.quick_edge, editing)


func register(key: String, title: String, icon: String, content: Control, opts := {}) -> void:
	if content != null:
		_panels[key] = {"title": title, "icon": icon, "content": content}
		_panels[key].merge(opts)


## opts: plans {mode: {name, roots, strips, folded, sizes, windows}} (see Layout), first (mode of a fresh workspace),
## order (what is laid out first gets the whole length of its edge: "left" …, "strip:left" … for the strips), min_center
## (a side folds itself before the canvas gets narrower), over (z index of what lies over the canvas), occasion (text of
## the switch "another arrangement while …"), busy (that arrangement).
func setup(center: Control, setting: String, default_width: float, opts := {}) -> void:
	name = "EditorWorkspace"
	size_flags_vertical = SIZE_EXPAND_FILL
	clip_contents = true
	_setting = setting
	_default_width = default_width
	_center = center
	add_child(center)
	_shelf.hide()
	add_child(_shelf)
	_chrome.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(UI.full_rect(_chrome))
	_preview = DockDrag.new(self)
	add_child(UI.full_rect(_preview))
	set_process(false)
	_delay.one_shot = true
	_delay.wait_time = 0.28
	_delay.timeout.connect(_check_leave)
	add_child(_delay)
	_context.id_pressed.connect(_context_action)
	add_child(_context)
	resized.connect(_arrange)
	resized.connect(_squeeze)
	visibility_changed.connect(_cancel_transient)
	visibility_changed.connect(_arrange)
	_plans = opts.get("plans", {})
	_order = opts.get("order", _order)
	_min_center = opts.get("min_center", 0.0)
	_z = opts.get("over", 0)
	_occasion = opts.get("occasion", "")
	_busy_mode = opts.get("busy", "adaptive")
	_preview.z_index = _z + 1 if _z > 0 else 0
	layout = Layout.new(_panels.keys())
	layout.plans = _plans
	for key: String in _panels:
		var info: Dictionary = _panels[key]
		if info.get("extra", false):
			layout.extras.append(key)
		if info.has("strip"):
			layout.strip_edges[key] = info.strip
		if info.has("places"):
			layout.first_homes[key] = info.places[0][0]
	mode = opts.get("first", "studio")
	var saved: Variant = App.get_setting(_setting + "_layout_v1", {})
	if saved is Dictionary:
		if saved.get("profiles") is Dictionary:
			_profiles = saved.profiles.duplicate(true)
			for old: String in opts.get("merged", {}):
				for id: String in _profiles:
					_profiles[id] = layout.absorb(_profiles[id], old, opts.merged[old])
		# Keep the preference of workspaces saved with the previous lock switch.
		editing = saved.get("locked", true) == false
		if saved.get("own") is Array:
			_own = saved.own.filter(func(o: Variant) -> bool: return o is Dictionary and o.has("id") and o.has("name")).duplicate(true)
		if _knows(saved.get("mode")):
			mode = saved.mode
		if _knows(saved.get("busy_mode")):
			_busy_mode = saved.busy_mode
		_by_occasion = saved.get("by_occasion") == true
	_calm_mode = mode
	_load_mode()


func menu_button(with_text := true) -> MenuButton:
	_menu = MenuButton.new()
	_menu.name = "DockLayout"
	_menu.icon = UI.icon("layout-dashboard", 18)
	_menu.tooltip_text = tr("Workspace layout")
	_menu.theme_type_variation = "Flat"
	_menu.about_to_popup.connect(_fill_menu)
	_menu.get_popup().id_pressed.connect(_menu_action)
	if with_text:
		resized.connect(func() -> void: _menu.text = tr("Layout") if size.x >= UI.s(1100) else "")
	return _menu


func edit_button() -> Button:
	_edit_button = UI.tool_button("pencil", "", null, set_editing)
	_edit_button.name = "EditLayout"
	_sync_edit_button()
	return _edit_button


func _sync_edit_button() -> void:
	if _edit_button == null:
		return
	_edit_button.set_pressed_no_signal(editing)
	_edit_button.icon = UI.icon("check" if editing else "pencil", 18)
	_edit_button.tooltip_text = tr("Finish editing the layout") if editing else tr("Edit layout: show the grips of the bars and groups")


func set_editing(enabled: bool) -> void:
	if editing == enabled:
		return
	editing = enabled
	# Keep open drawers, active tabs and scroll positions intact.
	if _drag.has("key") or _drag.has("quick"):
		_drag.clear()
		_drop.clear()
		_end_look()
		_arrange()
	_context.hide()
	_sync_edit_button()
	_sync_toolbars()
	_sync_headers()
	_save()
	editing_changed.emit(editing)


func _sync_headers() -> void:
	for control in _edit_controls:
		control.visible = editing
	var tip := tr("Drag to dock · Double-click to maximize · Right-click for options")
	for key: String in _pages:
		pages_for(key).tabs.set_tooltip(key, _panels[key].title + (" – " + _panels[key].tip if _panels[key].has("tip") else "") + " · " + tip)


func _submenu(p: PopupMenu, title: String) -> PopupMenu:
	var sub := PopupMenu.new()
	sub.id_pressed.connect(_menu_action)
	_menus.append(sub)
	p.add_submenu_node_item(title, sub)
	return sub


## A panel in the list has a check mark while it is part of the arrangement; a click shows or hides it.
func _fill_menu() -> void:
	var p := _menu.get_popup()
	p.clear()
	for sub in _menus:
		sub.queue_free()
	_menus.clear()
	for i in Layout.PRESETS.size():
		p.add_radio_check_item(mode_name(Layout.PRESETS[i]), i)
		p.set_item_checked(-1, Layout.PRESETS[i] == mode)
	for i in _own.size():
		p.add_radio_check_item(_own[i].name, OWN_ID + i)
		p.set_item_auto_translate_mode(-1, AUTO_TRANSLATE_MODE_DISABLED)
		p.set_item_checked(-1, _own[i].id == mode)
	p.add_icon_item(UI.icon("plus", 16), tr("Save as an arrangement of your own …"), 26)
	p.set_item_disabled(-1, _own.size() >= MOST_OWN)
	if not _own_of(mode).is_empty():
		p.add_icon_item(UI.icon("pencil", 16), tr("Rename “%s” …") % mode_name(mode), 27)
		p.add_icon_item(UI.icon("trash-2", 16), tr("Delete “%s”") % mode_name(mode), 28)
	p.add_separator()
	var many := _panels.size() > MANY
	var list := _submenu(p, tr("Panels")) if many else p
	for key: String in _panels:
		if _hidden.has(key) or _panels[key].has("places"):
			continue                                  # switched off (module, extension) / has a submenu of its own
		var info: Dictionary = _panels[key]
		list.add_icon_check_item(UI.icon(info.icon, 16), info.title, PANEL_ID + _panels.keys().find(key))
		list.set_item_checked(-1, has_panel(key))
	if _quick != null:
		var quick := _submenu(p, tr("Quick bar")) if many else p
		if not many:
			p.add_separator(tr("Quick bar"))
		for i in Layout.EDGES.size():
			quick.add_radio_check_item(tr(QUICK_POSITIONS[i]), 30 + i)
			quick.set_item_checked(-1, Layout.EDGES[i] == layout.quick_edge)
	for key: String in _panels:
		if _panels[key].has("places"):
			var sub := _submenu(p, _panels[key].title)
			var at := place_of(key)
			for i in _places(key).size():
				var place: Array = _places(key)[i]
				sub.add_radio_check_item(place[1], PLACE_ID + _panels.keys().find(key) * 10 + i)
				sub.set_item_checked(-1, place[0] == at)
	p.add_separator()
	if not _occasion.is_empty():
		p.add_check_item(_occasion, 23)
		p.set_item_checked(-1, _by_occasion)
	if _levels != null:
		p.add_check_item(tr("Vertical level bar"), 34)
		p.set_item_checked(-1, layout.levels_vertical)
	if _status != null:
		p.add_check_item(tr("Status bar"), 24)
		p.set_item_checked(-1, not _status.is_hidden())
		p.add_item(tr("Set up the status bar …"), 25)
		p.set_item_disabled(-1, _status.is_hidden())
		p.add_separator()
	p.add_icon_item(UI.icon("undo-2", 16), tr("Undo: %s") % _past.back().text if not _past.is_empty() else tr("Undo a move"), 29)
	p.set_item_disabled(-1, _past.is_empty())
	p.add_check_item(tr("Edit layout"), 20)
	p.set_item_checked(-1, editing)
	p.add_check_item(tr("Hide docks") + "    F2", 21)
	p.set_item_checked(-1, focus_mode_on)
	p.add_icon_item(UI.icon("rotate-ccw", 16), tr("Reset this layout"), 22)


func _menu_action(id: int) -> void:
	if id < Layout.PRESETS.size():
		set_mode(Layout.PRESETS[id])
	elif id >= OWN_ID and id < OWN_ID + _own.size():
		set_mode(_own[id - OWN_ID].id)
	elif id == 26:
		UI.prompt(self, tr("Save as an arrangement of your own"), tr("Name"), "", save_as)
		return
	elif id == 27:
		UI.prompt(self, tr("Rename the arrangement"), tr("Name"), mode_name(mode), rename_own)
		return
	elif id == 28:
		delete_own()
		return
	elif id == 29:
		undo_move()
		return
	elif id >= PLACE_ID:
		var place_key: String = _panels.keys()[(id - PLACE_ID) / 10]
		put(place_key, _places(place_key)[(id - PLACE_ID) % 10][0])
		return
	elif id >= PANEL_ID:
		var key: String = _panels.keys()[id - PANEL_ID]
		if has_panel(key):
			hide_panel(key)
		else:
			reveal(key)
		return
	elif id == 23:
		_by_occasion = not _by_occasion
		_follow_occasion()
	elif id == 24:
		_status.set_hidden(not _status.is_hidden())
		return
	elif id == 25:
		_status.choose()
		return
	elif id == 20:
		set_editing(not editing)
		return
	elif id == 21:
		_toggle_focus()
		return
	elif id == 22:
		var before := _state()
		var own := _own_of(mode)
		_profiles.erase(mode)
		if own.has("first"):
			_profiles[mode] = own.first.duplicate(true)
		App.set_setting(_width_key(), _default_width)
		_load_mode()
		_save()
		_offer_undo(before, tr("Layout reset"))
		return
	elif id == 34:
		layout.levels_vertical = not layout.levels_vertical
		_sync_toolbars()
	elif id >= 30 and id < 34:
		place_quick(Layout.EDGES[id - 30])
		return
	_save()


func _quick_menu() -> void:
	var items: Array = [tr("Quick bar")]
	for i in Layout.EDGES.size():
		items.append([tr(QUICK_POSITIONS[i]), "", place_quick.bind(Layout.EDGES[i]), {"radio": true, "checked": Layout.EDGES[i] == layout.quick_edge}])
	UI.context_menu(self, items)


## The quick bar at another edge of the canvas.
func place_quick(edge: String) -> void:
	layout.quick_edge = edge
	_sync_toolbars()
	_save()

# ================================================================ arrangements of one's own

func _own_of(id: Variant) -> Dictionary:
	for o: Dictionary in _own:
		if o.id == id:
			return o
	return {}


func _knows(id: Variant) -> bool:
	return id in Layout.PRESETS or not _own_of(id).is_empty()


func mode_name(id: String) -> String:
	var own := _own_of(id)
	if not own.is_empty():
		return own.name
	return tr(_plans.get(id, {}).get("name", PRESET_NAMES[Layout.PRESETS.find(id)]))


## The arrangement as it is now under a name. "Reset this layout" brings it back to this state.
func save_as(title: String) -> void:
	title = title.strip_edges()
	if title.is_empty():
		return
	var n := 1
	while _knows("own_%d" % n):
		n += 1
	var id := "own_%d" % n
	var now := layout.snapshot()
	_own.append({"id": id, "name": title, "base": _own_of(mode).get("base", mode), "first": now})
	_profiles[id] = now.duplicate(true)
	App.set_setting(_setting + "_" + id, App.get_setting(_width_key(), _default_width))
	set_mode(id)
	_save()
	App.toast(tr("Saved as “%s”. Changes go into this arrangement from now on.") % title, "success")


func rename_own(title: String) -> void:
	var own := _own_of(mode)
	if own.is_empty() or title.strip_edges().is_empty():
		return
	own.name = title.strip_edges()
	_save()


func delete_own() -> void:
	var own := _own_of(mode)
	if own.is_empty():
		return
	var id := mode
	var kept: Variant = _profiles.get(id)
	var at := _own.find(own)
	_own.erase(own)
	_profiles.erase(id)
	for m: String in ["_calm_mode", "_busy_mode"]:
		if get(m) == id:
			set(m, own.base if own.base in Layout.PRESETS else "studio")
	mode = _busy_mode if _by_occasion and _busy else _calm_mode
	_past = _past.filter(func(step: Dictionary) -> bool: return step.mode != id)
	_load_mode()
	_save()
	App.offer(tr("“%s” deleted") % own.name, tr("Undo"), func() -> void:
		_own.insert(mini(at, _own.size()), own)
		_profiles[id] = kept if kept is Dictionary else own.first.duplicate(true)
		set_mode(id)
		_save())

# ================================================================ undo

func _state() -> Dictionary:
	return {"mode": mode, "data": layout.snapshot()}


## Keeps the state before a change and offers the way back. Nothing changed: no step.
func _offer_undo(before: Dictionary, text: String) -> void:
	if before.mode == mode and before.data == layout.snapshot():
		return
	before.text = text
	_past.append(before)
	if _past.size() > UNDO_DEPTH:
		_past.pop_front()
	App.offer(text, tr("Undo"), undo_move)


func undo_move() -> void:
	if _past.is_empty():
		return
	var step: Dictionary = _past.pop_back()
	if step.mode != mode:
		set_mode(step.mode)
	if layout.restore(step.data):
		_commit()


## Another arrangement. Chosen while the occasion lasts (a fight), it is the one for such times.
func set_mode(to: String) -> void:
	mode = to
	if _by_occasion and _busy:
		_busy_mode = to
	else:
		_calm_mode = to
	_load_mode()


## The occasion of the switch began or ended (Play: a fight).
func set_busy(on: bool) -> void:
	if _busy == on:
		return
	_busy = on
	if _by_occasion:
		_follow_occasion()
		_save()


func _follow_occasion() -> void:
	var to := _busy_mode if _by_occasion and _busy else _calm_mode
	if to != mode:
		mode = to
		_load_mode()


## All places a panel with a home can have: over the canvas, as a strip, at the side.
func _places(key: String) -> Array:
	var out: Array = _panels[key].places.duplicate()
	for edge: String in _panels[key].get("strip", []):
		out.append(["strip:" + edge, tr("Bar above the map") if edge == "top" else tr("Bar below the map")])
	out.append(["side", tr("Panel at the side")])
	return out


## Where it is: one of its places, "side" for any docked or floating panel.
func place_of(key: String) -> String:
	var at := layout.locate(key)
	if at.is_empty():
		return layout.homes.get(key, "")
	return "strip:" + layout.strip_edge(key) if at == "strip" else "side"


func put(key: String, place: String) -> void:
	if place == place_of(key) and not layout.off.has(key):
		return
	if place.begins_with("strip:"):
		layout.dock(key, place.trim_prefix("strip:"))
	elif place == "side":
		layout.dock(key, "right")
	else:
		layout.remove(key)
		layout.homes[key] = place
	_commit()


## The arrangement that is behind an own one (after an update with other panels it is built from that).
func _base_mode() -> String:
	var base: String = _own_of(mode).get("base", mode)
	return base if base in Layout.PRESETS else "studio"


func _width_key() -> String:
	return _setting if mode == "studio" else _setting + "_" + mode


func _load_mode() -> void:
	focus_mode_on = false
	if not layout.restore(_profiles.get(mode)):
		layout.preset(_base_mode())
	_rebuild()


func _save() -> void:
	_profiles[mode] = layout.snapshot()
	var out := {"mode": _calm_mode, "locked": not editing, "profiles": _profiles}
	if not _own.is_empty():
		out.own = _own
	if not _occasion.is_empty():
		out.merge({"busy_mode": _busy_mode, "by_occasion": _by_occasion})
	App.set_setting(_setting + "_layout_v1", out)


func _context_menu(key: String) -> void:
	_context_key = key
	_context.clear()
	for i in Layout.EDGES.size():
		_context.add_icon_item(UI.icon(ARROWS[Layout.EDGES[i]], 16), tr(EDGE_NAMES[i]), i)
	_context.add_item(tr("Float panel"), 4)
	_context.add_item(tr("Hide panel"), 5)
	if _pages.has(key):
		_context.add_separator()
		_context.add_item(tr("Maximize or restore"), 6)
	_context.reset_size()
	_context.position = DisplayServer.mouse_get_position()
	_context.popup()


func _context_action(id: int) -> void:
	var key := _context_key
	if id == 6:
		_maximize(key)
		return
	var before := _state()
	if id < 4:
		layout.dock(key, Layout.EDGES[id])
	elif id == 4 and _panels[key].has("places"):
		put(key, _panels[key].places[0][0])
	elif id == 4:
		layout.detach(key, [80, 48, 360, 440])
	else:
		hide_panel(key)
		_offer_undo(before, tr("“%s” hidden") % _panels[key].title)
		return
	_commit()
	_offer_undo(before, tr("“%s” moved") % _panels[key].title)


func pages_for(key: String) -> AppTabPages:
	return _pages.get(key)


## What the view put into the panel.
func page(key: String) -> Control:
	return _panels[key].content if _panels.has(key) else null


## Shows a panel, wherever it is: brings it into the arrangement if need be, opens the drawer of a folded side (pin:
## unfolds that side for good). `beside`: a panel that gets a column of its own next to that edge the first time.
func reveal(key: String, pin := false, edge := "", beside := false) -> void:
	if not _panels.has(key) or _hidden.has(key) and not _panels[key].has("home"):
		return
	focus_mode_on = false
	_maximized = ""
	var mate: String = _panels[key].get("join", "") if edge.is_empty() else ""
	if layout.locate(key).is_empty() and not layout.leaf_for(mate).is_empty():
		layout.move(key, mate, "center")
		_commit()
	elif layout.locate(key).is_empty():
		if edge.is_empty():
			edge = "left" if key == "tools" else "right"
		if layout.strip_edges.has(key) and not _panels[key].has("home"):
			edge = layout.strip_edges[key][0]
		if beside and layout.roots.has(edge):
			# the outermost column: what stands there keeps its width
			var old := _extent(edge) / UI.scale
			var wide: float = _panels[key].get("wide", 340.0)
			var node: Dictionary = layout.roots[edge]
			layout._split(node, layout.group([key]), edge)
			node.ratio = wide / (old + wide) if edge == "left" else old / (old + wide)
			layout.sizes[edge] = old + wide + GAP
			layout.folded.erase(edge)
		elif beside:
			layout.dock(key, edge)
			if edge == "left":
				layout.sizes[edge] = _panels[key].get("wide", 340.0)
		else:
			layout.dock(key, edge)
		if edge in ["left", "right"]:
			_last_side = edge
		_commit()
	elif layout.off.has(key):
		layout.off.erase(key)
		_switch_page(key, false)
		_after_hide(key)
	var root := layout.locate(key)
	if root == "strip":
		_arrange()
		return
	if _is_folded(root):
		if not pin:
			_open_drawer(root, key)
			return
		_unfold(root)
	pages_for(key).select(key)
	_raise(root)
	_arrange()


## Takes a panel out into a window of its own over the canvas (size in logical px, the first time only: a window that was
## moved keeps its place).
func detach(key: String, wide: float, high: float) -> void:
	if has_panel(key) and layout.locate(key).begins_with("float_"):
		reveal(key)
		return
	focus_mode_on = false
	_maximized = ""
	var room := size / UI.scale
	var w := minf(wide, room.x - 80.0)
	var h := minf(high, room.y - 80.0)
	layout.off.erase(key)
	layout.detach(key, [maxf(20.0, (room.x - w) * 0.4), maxf(20.0, (room.y - h) * 0.4), w, h])
	_commit()
	_switch_page(key, false)
	reveal(key)


## Its place is kept: shown again it is where it was. A panel with a home goes there.
func hide_panel(key: String) -> void:
	if not has_panel(key):
		return
	if _panels[key].has("home"):
		layout.remove(key)
		_commit()
		return
	layout.off.append(key)
	_switch_page(key, true)
	_after_hide(key)


func _after_hide(key: String) -> void:
	if _panels[key].has("form"):
		_panels[key].form.call(_form(key))
	_squeeze()
	_save()
	layout_changed.emit()


## Part of the arrangement (docked, floating or a strip), whether or not its tab is in front.
func has_panel(key: String) -> bool:
	return not layout.locate(key).is_empty() and not _gone(key)


## Not to be seen although it has a place: hidden by the user or switched off by the view.
func _gone(key: String) -> bool:
	return _hidden.has(key) or (layout != null and layout.off.has(key))


## Its tab in front, without opening anything.
func select(key: String) -> void:
	if _pages.has(key):
		pages_for(key).select(key)


## Shown right now: its tab is in front, its side open.
func is_front(key: String) -> bool:
	return has_panel(key) and page(key).is_visible_in_tree()


## Switched off by the view for now (module, extension, nothing to show); its place stays.
func set_page_hidden(key: String, hidden: bool) -> void:
	if not _panels.has(key) or _hidden.has(key) == hidden:
		return
	var was := _gone(key)
	if hidden:
		_hidden[key] = true
	else:
		_hidden.erase(key)
	if _gone(key) != was:
		_switch_page(key, hidden)
		_squeeze()


func _switch_page(key: String, gone: bool) -> void:
	if _pages.has(key):
		var pages := pages_for(key)
		if gone and pages.current_key() == key and _hidden.has(key):
			_front[key] = true
		_quiet = true
		pages.set_page_hidden(key, gone)
		if not gone and (_front.has(key) or pages.is_page_hidden(pages.current_key())):
			pages.select(key)
		_quiet = false
	if not gone:
		_front.erase(key)
	if _rail_buttons.has(key):
		_rail_buttons[key].visible = not gone
	if _frames.has(key):
		_frames[key].visible = not gone
	_arrange()


func is_page_hidden(key: String) -> bool:
	return _hidden.has(key)


## Another content for a panel that is there; the old one is freed.
func replace_page(key: String, fresh: Control) -> void:
	var old := page(key)
	if old == null:
		return
	_panels[key].content = fresh
	if _pages.has(key):
		pages_for(key).replace_page(key, fresh)
		return
	var box := old.get_parent()
	if box != null:
		box.add_child(fresh)
		box.move_child(fresh, old.get_index())
		box.remove_child(old)
	old.queue_free()


## See AppTabs.set_badge; a folded side shows it as a dot at the panel's icon.
func set_badge(key: String, text := "", kind := "count") -> void:
	if kind == "count" and text.is_empty():
		_badges.erase(key)
	else:
		_badges[key] = {"text": text, "kind": kind}
	if _pages.has(key):
		pages_for(key).tabs.set_badge(key, text, kind)
	if _rail_buttons.has(key):
		_rail_buttons[key].get_node("Dot").visible = _badges.has(key)


func badge(key: String) -> Dictionary:
	return _badges.get(key, {})


func _empty(node: Dictionary) -> bool:
	if node.has("tabs"):
		return node.tabs.all(_gone)
	return _empty(node.a) and _empty(node.b)


func _is_folded(edge: String) -> bool:
	return layout.folded.has(edge) or _squeezed.has(edge)


func _commit() -> void:
	_rebuild()
	_save()


func _rebuild() -> void:
	_cancel_transient()
	_sync_toolbars()
	_maximized = ""
	for info: Dictionary in _panels.values():
		var c: Control = info.content
		if c.get_parent() != null:
			c.get_parent().remove_child(c)
	for c in _chrome.get_children():
		_chrome.remove_child(c)
		c.queue_free()
	_right_grip = null
	_right_pages = null
	_pages.clear()
	_edit_controls.clear()
	_hosts.clear()
	_rails.clear()
	_handles.clear()
	_splits.clear()
	_bands.clear()
	_frames.clear()
	_rail_buttons.clear()
	for key: String in _panels:
		if _panels[key].has("form"):
			_panels[key].form.call(_form(key))
	for edge: String in layout.strips:
		_build_band(edge)
	for root: String in layout.roots:
		var host := Panel.new()
		host.name = "Dock_" + root
		host.clip_contents = true
		var floating := not root in Layout.EDGES
		var style := AppTheme.sb(AppTheme.SURFACE, 0, AppTheme.BORDER, 1, 0, 0)
		if floating or _is_folded(root):
			style.shadow_size = UI.s(10)
			style.shadow_color = Color(0, 0, 0, 0.35)
			host.z_index = _z
		host.add_theme_stylebox_override("panel", style)
		_hosts[root] = host
		_chrome.add_child(host)
		var node: Dictionary = layout.roots[root]
		_build_node(root, node, host)
		if floating:
			_handles[root] = _window_grips(root, host)
		elif _is_folded(root):
			_build_rail(root, node)
		elif root == "right" and node.has("tabs") and node.tabs != ["tools"]:
			var pages := pages_for(node.active)
			_right_pages = pages
			_right_grip = DockResizer.new().setup(pages, _width_key(), _default_width)
			_handles[root] = _right_grip
			_chrome.add_child(_right_grip)
			pages.minimum_size_changed.connect(_arrange)
		else:
			_handles[root] = _handle(_chrome, CURSOR_HSIZE if root in ["left", "right"] else CURSOR_VSIZE, {"edge": root})
	for key: String in _panels:
		if _pages.has(key) or _frames.has(key):
			continue
		if _panels[key].has("home"):
			_panels[key].home.call(layout.homes.get(key, ""))
		else:
			_shelf.add_child(_panels[key].content)
	_sync_headers()
	_arrange()
	_squeeze()
	layout_changed.emit()


func _form(key: String) -> String:
	var at := layout.locate(key)
	if at == "strip":
		return "strip:" + layout.strip_edge(key)
	return "" if at.is_empty() or layout.off.has(key) else "panel"


## The strips of an edge: one below (beside) the other, a thin line towards the canvas. Their contents say how thick
## they are.
func _build_band(edge: String) -> void:
	var sideways := edge in ["left", "right"]
	var box: BoxContainer = UI.hbox([], 0) if sideways else UI.vbox([], 0)
	var before := edge in ["left", "top"]
	for key: String in layout.strips[edge]:
		var content: Control = _panels[key].content
		content.size_flags_horizontal = SIZE_FILL if sideways else SIZE_EXPAND_FILL
		content.size_flags_vertical = SIZE_EXPAND_FILL if sideways else SIZE_FILL
		var grip := UI.icon_button("grip-vertical", tr("Drag panel"), Callable(), 14)
		grip.name = "DockGrip"
		grip.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		grip.mouse_default_cursor_shape = CURSOR_MOVE
		grip.size_flags_vertical = SIZE_SHRINK_CENTER
		grip.gui_input.connect(_strip_input.bind(key))
		_edit_controls.append(grip)
		var line := ColorRect.new()
		line.color = AppTheme.BORDER
		line.mouse_filter = MOUSE_FILTER_IGNORE
		line.custom_minimum_size = Vector2.ONE * maxf(1.0, UI.scale * 0.5)
		var row: BoxContainer = UI.vbox([grip, content], 0) if sideways else UI.hbox([grip, content], 0)
		row.size_flags_horizontal = SIZE_FILL if sideways else SIZE_EXPAND_FILL
		row.size_flags_vertical = SIZE_EXPAND_FILL if sideways else SIZE_FILL
		var frame: BoxContainer = UI.hbox([], 0) if sideways else UI.vbox([], 0)
		for c: Control in [row, line] if before else [line, row]:
			frame.add_child(c)
		frame.name = "Strip_" + key
		frame.visible = not _gone(key)
		_frames[key] = frame
		box.add_child(frame)
		if not before:
			box.move_child(frame, 0)                  # the outermost first
	var band := PanelContainer.new()
	band.name = "Band_" + edge
	band.clip_contents = true
	band.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 0, Color.TRANSPARENT, 0, 0, 0))
	band.add_child(box)
	band.minimum_size_changed.connect(_arrange, CONNECT_DEFERRED)
	_bands[edge] = band
	_chrome.add_child(band)


func _strip_input(event: InputEvent, key: String) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	if event.button_index == MOUSE_BUTTON_RIGHT:
		_context_menu(key)
	elif event.button_index == MOUSE_BUTTON_LEFT:
		_begin_drag(event, {"key": key, "window": false})


func _build_node(root: String, node: Dictionary, host: Control) -> void:
	if not node.has("tabs"):
		_build_node(root, node.a, host)
		_build_node(root, node.b, host)
		var h := _handle(host, CURSOR_HSIZE if node.axis == "x" else CURSOR_VSIZE, {"split": node})
		_splits[_first(node.b)] = h
		return
	var pages := AppTabPages.new()
	pages.fixed_width = true
	pages.size_flags_vertical = SIZE_EXPAND_FILL
	for key: String in node.tabs:
		var info: Dictionary = _panels[key]
		pages.add_page(key, info.title, info.icon, info.content)
		_pages[key] = pages
		if _badges.has(key):
			pages.tabs.set_badge(key, _badges[key].text, _badges[key].kind)
	pages.select(node.active)
	for key: String in node.tabs:
		if _gone(key):
			if node.active == key and _hidden.has(key):
				_front[key] = true
			pages.set_page_hidden(key, true)
	pages.page_changed.connect(func(key: String) -> void:
		if _quiet:
			return
		for other: String in node.tabs:
			_front.erase(other)
		node.active = key
		_save()
		page_changed.emit(key))
	var sc := UI.scroll(pages, true)
	host.add_child(sc)
	var tabs := pages.tabs
	pages.remove_child(tabs)
	var handle := UI.icon_button("grip-vertical", tr("Drag panel"), Callable(), 14)
	handle.name = "DockGrip"
	handle.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if root in Layout.EDGES:                    # a window is moved by it at any time
		_edit_controls.append(handle)
	handle.mouse_default_cursor_shape = CURSOR_MOVE
	handle.gui_input.connect(_tab_input.bind(pages, false))
	tabs.bar.gui_input.connect(_tab_input.bind(pages, true))
	_drops_on(tabs.bar)
	# In an icon-only rail there is room for the collapse button alone.
	var grip_slot := UI.hbox([handle], 0) if node.tabs == ["tools"] else null
	var head := UI.hbox([grip_slot if grip_slot != null else handle, tabs], 0)
	head.mouse_filter = MOUSE_FILTER_STOP         # the empty part moves the whole group, like the grip
	head.gui_input.connect(_tab_input.bind(pages, false))
	pages.add_child(head)
	pages.move_child(head, 0)
	if root in Layout.EDGES:
		var fold := UI.icon_button("lock-open" if _is_folded(root) else ARROWS[root],
			tr("Pin dock") if _is_folded(root) else tr("Collapse dock"), _fold.bind(root), 15)
		fold.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		head.add_child(fold)
	else:
		var close := UI.icon_button("x", tr("Hide panel"), func() -> void:
			_context_key = pages.current_key()
			_context_action.call_deferred(5), 15)
		close.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		head.add_child(close)
	# A folded side has its icons at the edge: the drawer shows only the name of the page, the tabs come back with the pin.
	if node.tabs == ["tools"] or (root in Layout.EDGES and _is_folded(root)):
		tabs.hide()
		var title := UI.label(_panels[pages.current_key()].title)
		title.name = "DockTitle"
		title.auto_translate_mode = AUTO_TRANSLATE_MODE_DISABLED
		title.size_flags_horizontal = SIZE_EXPAND_FILL
		title.clip_text = true
		title.mouse_filter = MOUSE_FILTER_STOP
		title.gui_input.connect(_tab_input.bind(pages, false))
		title.add_theme_stylebox_override("normal", AppTheme.sb(Color.TRANSPARENT, 0, Color.TRANSPARENT, 0, 8, 0))
		pages.page_changed.connect(func(key: String) -> void: title.text = _panels[key].title)
		head.add_child(title)
		head.move_child(title, 1)
		head.alignment = BoxContainer.ALIGNMENT_CENTER
		if grip_slot != null:
			sc.resized.connect(func() -> void:
				title.visible = sc.size.x >= UI.s(150)
				grip_slot.visible = sc.size.x >= UI.s(80))
	pages.widest_changed.connect(_fit_page.bind(pages))
	_fit_page(pages)


func _fit_page(pages: AppTabPages) -> void:
	if pages != _right_pages:
		pages.custom_minimum_size.x = pages.widest_page()
	_arrange.call_deferred()


func _first(node: Dictionary) -> String:
	return node.tabs[0] if node.has("tabs") else _first(node.a)


func _handle(parent: Control, cursor: CursorShape, action: Dictionary) -> Control:
	var h := ColorRect.new()
	h.color = AppTheme.BORDER
	h.mouse_default_cursor_shape = cursor
	h.mouse_filter = MOUSE_FILTER_STOP
	h.mouse_entered.connect(func() -> void: h.color = AppTheme.ACCENT)
	h.mouse_exited.connect(func() -> void: h.color = AppTheme.BORDER)
	h.gui_input.connect(_begin_drag.bind(action))
	parent.add_child(h)
	return h


## A floating window is resized at every side and corner. The strips lie on its border and light up under the pointer.
func _window_grips(root: String, host: Control) -> Control:
	var box := Control.new()
	box.name = "Grips"
	box.mouse_filter = MOUSE_FILTER_IGNORE
	for y in [-1, 0, 1]:
		for x in [-1, 0, 1]:
			if x == 0 and y == 0:
				continue
			var cursor := CURSOR_VSIZE if x == 0 else CURSOR_HSIZE if y == 0 else CURSOR_FDIAGSIZE if x == y else CURSOR_BDIAGSIZE
			var h: ColorRect = _handle(box, cursor, {"resize": root, "side": Vector2i(x, y)})
			var rest := Color(AppTheme.BORDER, 0.0) if x != 1 or y != 1 else AppTheme.BORDER
			h.color = rest
			h.mouse_exited.connect(func() -> void: h.color = rest)
			h.set_meta("side", Vector2i(x, y))
	host.add_child(box)
	return box


func _place_grips(box: Control, extent: Vector2) -> void:
	_place(box, Rect2(Vector2.ZERO, extent))
	var thin := UI.s(4)
	var corner := UI.s(12)
	for h: Control in box.get_children():
		var side: Vector2i = h.get_meta("side")
		var r := Rect2()
		for axis in 2:
			var both := side.x != 0 and side.y != 0
			var deep := corner if both else thin
			r.position[axis] = corner if side[axis] == 0 else 0.0 if side[axis] < 0 else extent[axis] - deep
			r.size[axis] = extent[axis] - corner * 2.0 if side[axis] == 0 else deep
		_place(h, r)

# Geometry is always derived from the available area. Shrinking a window does
# not replace saved dimensions. A small panel scrolls inside its own frame.
func _place(c: Control, r: Rect2) -> void:
	c.position = r.position.round()
	c.size = (r.end.round() - c.position).max(Vector2.ZERO)


func _minimum(node: Dictionary) -> Vector2:
	if node.has("tabs"):
		var pages := pages_for(node.active)
		return Vector2(maxf(pages.custom_minimum_size.x, UI.s(EdRail.COMPACT_W if node.tabs == ["tools"] else 280)), UI.s(120))
	if _empty(node.a) or _empty(node.b):
		return _minimum(node.b if _empty(node.a) else node.a)
	var a := _minimum(node.a)
	var b := _minimum(node.b)
	var axis := 0 if node.axis == "x" else 1
	var total := a.max(b)
	total[axis] = a[axis] + b[axis] + UI.s(GAP)
	return total


func _arrange() -> void:
	if _center == null or size.x < 1 or size.y < 1:
		return
	var area := Rect2(Vector2.ZERO, size)
	var normal := not focus_mode_on and _maximized.is_empty()
	for root: String in _handles:
		_handles[root].visible = normal and not _empty(layout.roots[root])
	for root: String in _rails:
		_rails[root].visible = normal and not _empty(layout.roots[root])
	for edge: String in _bands:
		_bands[edge].visible = normal and not layout.strips[edge].all(_gone)
	var full_root := layout.locate(_maximized) if not _maximized.is_empty() else ""
	for root: String in _hosts:
		_hosts[root].visible = root == full_root or (normal and (not _rails.has(root) or root == _drawer) and not _empty(layout.roots[root]))
	_center.visible = _maximized.is_empty()
	if not _maximized.is_empty():
		var host: Control = _hosts[full_root]
		_place(host, area)
		for c in host.get_children():
			c.visible = c == pages_for(_maximized).get_parent()
			if c.visible:
				_place(c, area)
		return
	if normal:
		for edge: String in _order:
			if edge.begins_with("strip:"):
				area = _layout_band(area, edge.trim_prefix("strip:"))
			elif _hosts.has(edge) and not _empty(layout.roots[edge]):
				area = _layout_edge(area, edge)
		for root: String in _hosts:
			if root in Layout.EDGES:
				continue
			var host: Control = _hosts[root]
			var r: Array = layout.windows[root]
			var extent := UI.sv(r[2], r[3]).max(UI.sv(188, 144)).min(size)
			var pos := UI.sv(r[0], r[1]).clamp(Vector2.ZERO, size - extent)
			_place(host, Rect2(pos, extent))
			_layout_node(layout.roots[root], Rect2(Vector2.ZERO, extent).grow(-1))
			_place_grips(_handles[root], extent)
	_place(_center, area)


## A floating window or an open drawer over the middle at this point (global)?
func covers(at: Vector2) -> bool:
	for root: String in _hosts:
		var host: Control = _hosts[root]
		if (not root in Layout.EDGES or root == _drawer) and host.is_visible_in_tree() and host.get_global_rect().has_point(at):
			return true
	return false


func _layout_band(area: Rect2, edge: String) -> Rect2:
	if not _bands.has(edge) or not _bands[edge].visible:
		return area
	var band: Control = _bands[edge]
	var axis := 0 if edge in ["left", "right"] else 1
	var r := area
	r.size[axis] = minf(band.get_combined_minimum_size()[axis], area.size[axis] * 0.6)
	if edge in ["right", "bottom"]:
		r.position[axis] = area.end[axis] - r.size[axis]
	else:
		area.position[axis] += r.size[axis]
	area.size[axis] -= r.size[axis]
	_place(band, r)
	return area


## How much a docked side wants.
func _extent(edge: String) -> float:
	var node: Dictionary = layout.roots[edge]
	var axis := 0 if edge in ["left", "right"] else 1
	var need := _minimum(node)[axis]
	if edge == "right" and node.has("tabs") and node.tabs != ["tools"]:
		if _right_grip != null:
			return need
		var least := maxf(DockResizer.MIN_W, pages_for(node.active).widest_page() / UI.scale)
		return UI.s(DockResizer.width_for(_width_key(), _default_width, get_viewport_rect().size.x / UI.scale, least))
	var fallback := _default_width if axis == 0 else 284.0
	if node.get("tabs") == ["tools"] and axis == 0:
		fallback = need / UI.scale
	return maxf(need, UI.s(layout.sizes.get(edge, fallback)) * _share(node, axis))


## How much of a side's size is in use: a column whose panels are all switched off gives its part back.
func _share(node: Dictionary, axis: int) -> float:
	if node.has("tabs"):
		return 1.0
	var a := 0.0 if _empty(node.a) else _share(node.a, axis)
	var b := 0.0 if _empty(node.b) else _share(node.b, axis)
	if (node.axis == "x") != (axis == 0):
		return maxf(a, b)
	return a * node.ratio + b * (1.0 - node.ratio)


## A canvas that would get too narrow: the side that was used last stays, the other one folds itself (its panels are
## in the drawer then). Nothing of this is saved.
func _squeeze() -> void:
	if _min_center <= 0.0 or size.x < 1.0 or not _drag.is_empty():
		return
	var room := size.x - UI.s(_min_center)
	for edge: String in ["left", "right"]:
		if _bands.has(edge) and _bands[edge].visible:
			room -= _bands[edge].size.x
	var sides := [_last_side, "left" if _last_side == "right" else "right"]
	var tight := []
	var first := true
	for edge: String in sides:
		if not _hosts.has(edge) or _empty(layout.roots[edge]):
			continue
		if layout.folded.has(edge):
			room -= UI.s(RAIL)
			continue
		var want := _extent(edge) + UI.s(GAP)
		if want > room and not first:
			tight.append(edge)
		first = false
		room -= want
	if tight != _squeezed:
		_squeezed = tight
		_rebuild.call_deferred()


func _layout_edge(area: Rect2, edge: String) -> Rect2:
	var host: Control = _hosts[edge]
	var node: Dictionary = layout.roots[edge]
	var axis := 0 if edge in ["left", "right"] else 1
	var before := edge in ["left", "top"]
	var collapsed := _rails.has(edge)          # as it is built: `_squeeze` may have decided something else for the next frame
	var want := _extent(edge)
	var reserve := UI.s(240 if axis == 0 else 160)
	var gap := UI.s(GAP)
	var extent := minf(want, maxf(UI.s(48), area.size[axis] - reserve - gap))
	var strip := area
	var taken: float = UI.s(RAIL) if collapsed else extent + gap
	strip.size[axis] = taken
	if not before:
		strip.position[axis] = area.end[axis] - taken
	area.size[axis] -= taken
	if before:
		area.position[axis] += taken
	var r := strip
	r.size[axis] = extent
	if collapsed:
		_place(_rails[edge], strip)
		if _drawer != edge:
			return area
		r.position[axis] = strip.end[axis] - extent * (1.0 - _slide) if before else strip.position[axis] - extent * _slide
	else:
		var divider := strip
		divider.size[axis] = gap
		if before:
			divider.position[axis] = r.end[axis]
		else:
			r.position[axis] += gap
		_place(_handles[edge], divider)
	_place(host, r)
	_layout_node(node, Rect2(Vector2.ZERO, host.size))
	return area


func _layout_node(node: Dictionary, area: Rect2) -> void:
	if node.has("tabs"):
		var sc := pages_for(node.active).get_parent() as Control
		sc.show()
		_place(sc, area)
		return
	var h: Control = _splits[_first(node.b)]
	if _empty(node.a) or _empty(node.b):
		h.hide()
		for leaf: Dictionary in layout.leaves(node.a if _empty(node.a) else node.b):
			pages_for(leaf.active).get_parent().hide()
		_layout_node(node.b if _empty(node.a) else node.a, area)
		return
	h.show()
	var axis := 0 if node.axis == "x" else 1
	var span := maxf(0, area.size[axis] - UI.s(GAP))
	var lower := minf(_minimum(node.a)[axis], span * 0.35)
	var upper := span - minf(_minimum(node.b)[axis], span * 0.35)
	var a := area
	a.size[axis] = clampf(span * float(node.ratio), lower, upper)
	var bar := area
	bar.position[axis] = a.end[axis]
	bar.size[axis] = UI.s(GAP)
	_place(h, bar)
	h.set_meta("span", span)
	var b := area
	b.position[axis] = bar.end[axis]
	b.size[axis] = span - a.size[axis]
	_layout_node(node.a, a)
	_layout_node(node.b, b)


func _build_rail(edge: String, node: Dictionary) -> void:
	var col: BoxContainer = UI.vbox([], 2) if edge in ["left", "right"] else UI.hbox([], 2)
	for leaf: Dictionary in layout.leaves(node):
		for key: String in leaf.tabs:
			var info: Dictionary = _panels[key]
			var button := UI.icon_button(info.icon, info.title, _open_drawer.bind(edge, key))
			button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
			button.custom_minimum_size = UI.sv(RAIL - 4, RAIL - 4)
			button.mouse_entered.connect(_hover_rail.bind(edge, key))
			button.gui_input.connect(_rail_input.bind(key))
			button.tooltip_text = info.title + " · " + tr("Drag to dock · Right-click for options")
			button.visible = not _gone(key)
			button.toggle_mode = true
			var dot := TextureRect.new()
			dot.name = "Dot"
			dot.texture = UI.disc_texture(UI.s(8), AppTheme.ACCENT)
			dot.mouse_filter = MOUSE_FILTER_IGNORE
			dot.visible = _badges.has(key)
			button.add_child(dot)
			dot.set_anchors_and_offsets_preset(PRESET_TOP_RIGHT, PRESET_MODE_MINSIZE, UI.s(3))
			_rail_buttons[key] = button
			_drops_on(button)
			col.add_child(button)
	var rail := UI.panel(col, "Sidebar")
	rail.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 0, AppTheme.BORDER, 1, 2, 2))
	_rails[edge] = rail
	_chrome.add_child(rail)
	rail.mouse_entered.connect(func() -> void: _hover_rail(edge, node.get("active", _first(node))))
	rail.mouse_exited.connect(_delay.start.bind(-1))
	_hosts[edge].mouse_entered.connect(func() -> void:
		if _drawer == edge and _slide < 1:
			_slide_to(1.0))
	_hosts[edge].mouse_exited.connect(_delay.start.bind(-1))


func _fold(edge: String) -> void:
	if _is_folded(edge):
		_unfold(edge, true)
		return
	layout.folded.append(edge)
	_commit.call_deferred()


func _unfold(edge: String, later := false) -> void:
	layout.folded.erase(edge)
	_squeezed.erase(edge)
	if edge in ["left", "right"]:
		_last_side = edge
	if later:
		_commit.call_deferred()
	else:
		_commit()


func _rail_input(event: InputEvent, key: String) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	if event.button_index == MOUSE_BUTTON_RIGHT:
		_context_menu(key)
	elif event.button_index == MOUSE_BUTTON_LEFT:
		_begin_drag(event, {"key": key, "window": false})


## Under the pointer a folded side opens at once. While something is dragged it waits a moment (_process), a panel on its
## way does not open it at all.
func _hover_rail(edge: String, key: String) -> void:
	if not _drag.has("keys") and not get_viewport().gui_is_dragging():
		_open_drawer(edge, key)


func _open_drawer(edge: String, key: String) -> void:
	_delay.stop()
	pages_for(key).select(key)
	if _drawer != edge:
		_slide = 0.0
		_drawer = edge
		_raise(edge)
		_chrome.move_child(_rails[edge], -1)
	_arrange()
	if _slide < 1.0:
		_slide_to(1.0)
	_mark_rail()
	_tell_cover(edge)


## The icons of the pages that the open drawer shows.
func _mark_rail() -> void:
	for key: String in _rail_buttons:
		_rail_buttons[key].set_pressed_no_signal(not _drawer.is_empty() and layout.locate(key) == _drawer and is_front(key))


## The canvas may keep clear of an open drawer.
func _tell_cover(edge: String) -> void:
	var r := Rect2()
	if not edge.is_empty():
		var rail: Rect2 = _rails[edge].get_global_rect()
		var axis := 0 if edge in ["left", "right"] else 1
		var deep: float = _hosts[edge].size[axis]
		r = rail
		r.size[axis] = deep
		r.position[axis] = rail.end[axis] if edge in ["left", "top"] else rail.position[axis] - deep
	if r != _cover:
		_cover = r
		covered.emit(r)


func _slide_to(value: float) -> void:
	if _tween != null:
		_tween.kill()
	_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_method(func(t: float) -> void:
		_slide = t
		if t == 0 and value == 0:
			_drawer = ""
			_mark_rail()
			_tell_cover("")
		_arrange(), _slide, value, 0.19)


func _check_leave() -> void:
	if _drawer.is_empty():
		return
	var p := get_local_mouse_position()
	if _hosts[_drawer].get_rect().has_point(p) or _rails[_drawer].get_rect().has_point(p):
		return
	if get_viewport().gui_is_dragging():
		pass                                          # what was dragged out of the drawer: off it goes, the canvas is needed
	elif not _drag.is_empty() or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or _context.visible:
		_delay.start()
		return
	_slide_to(0.0)


func _raise(root: String) -> void:
	if _hosts.has(root) and (not root in Layout.EDGES or _is_folded(root)):
		_chrome.move_child(_hosts[root], -1)


func _toggle_focus() -> void:
	_maximized = ""
	focus_mode_on = not focus_mode_on
	_cancel_transient()
	_arrange()


func _maximize(key: String) -> void:
	_cancel_transient()
	_maximized = "" if _maximized != "" else key
	_arrange()


func _cancel_transient() -> void:
	if _drag.has("quick"):
		_quick.place_on(layout.quick_edge, editing)
	_delay.stop()
	if _tween != null:
		_tween.kill()
	_drawer = ""
	_mark_rail()
	_slide = 0.0
	_tell_cover("")
	_drag.clear()
	_drop.clear()
	_end_look()

# Dragging starts on the tab or grip, never on a page's contents. Use the
# workspace coordinates throughout, including when a floating host moves.
func _tab_input(event: InputEvent, pages: AppTabPages, on_bar: bool) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	var key := pages.current_key()
	var whole := not on_bar and not _is_folded(layout.locate(key))         # a drawer shows one page: that one is meant
	if on_bar:
		var i := pages.tabs.bar.get_tab_idx_at_point(event.position)
		whole = i < 0                                     # beside the tabs
		if i >= 0:
			key = pages.keys()[i]
	if event.button_index == MOUSE_BUTTON_RIGHT:
		_context_menu(key)
	elif event.button_index == MOUSE_BUTTON_LEFT:
		if event.double_click:
			pages.select(key)
			_maximize(key)
		else:
			var root := layout.locate(key)
			_raise(root)
			_begin_drag(event, {"key": key, "keys": layout.leaf_for(key).tabs.duplicate() if whole else [key],
				"window": whole and not root in Layout.EDGES})


## action: {key, keys, window}: a panel (keys: its whole group), {quick}: the quick bar, {edge} | {split} |
## {resize, side}: sizes.
func _begin_drag(event: InputEvent, action: Dictionary) -> void:
	if action.has("quick") and not editing:
		return
	if not _maximized.is_empty() or not event is InputEventMouseButton \
			or event.button_index != MOUSE_BUTTON_LEFT or not event.pressed:
		return
	_drag = action.duplicate()
	_drag.start = get_global_transform_with_canvas().affine_inverse() * event.global_position
	_drag.moving = false
	if action.has("key"):
		var root := layout.locate(action.key)
		_drag.keys = action.get("keys", [action.key])
		_drag.root = root
		_drag.offset = _drag.start - _hosts[root].position if _hosts.has(root) else UI.sv(64, 18)
	elif action.has("resize"):
		_drag.rect = _hosts[action.resize].get_rect()
		_drag.side = action.get("side", Vector2i.ONE)
	elif action.has("edge"):
		_drag.extent = _hosts[action.edge].size
	elif action.has("split"):
		_drag.ratio = action.split.ratio


## Something is on its way: a content (Godot's own drag) opens the panels it is held over, a cancelled drag puts them back.
func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_BEGIN and is_visible_in_tree():
		var fronts := {}
		for key: String in _pages:
			fronts[pages_for(key).current_key()] = true
		_hold = {"key": "", "time": 0.0, "fronts": fronts.keys()}
		set_process(true)
	elif what == NOTIFICATION_DRAG_END and not _hold.is_empty():
		var back: Array = [] if get_viewport().gui_is_drag_successful() else _hold.fronts
		_hold = {}
		set_process(false)
		_preview.waiting = {}
		_preview.queue_redraw()
		for key: String in back:
			if _pages.has(key) and not _gone(key):
				pages_for(key).select(key)
		if not _drawer.is_empty():
			_delay.start()
	elif what == NOTIFICATION_WM_WINDOW_FOCUS_OUT and _drag.has("keys"):
		_cancel_transient()
		_arrange()


func _process(delta: float) -> void:
	if _hold.is_empty() or not is_visible_in_tree():
		return
	var p := DragCard.inside(self, get_local_mouse_position())
	var at := _tab_under(p)
	var key: String = at.get("key", "")
	if key != _hold.key:
		_hold.key = key
		_hold.time = 0.0
	elif not key.is_empty():
		_hold.time += delta
	_preview.waiting = {} if key.is_empty() else {"rect": at.rect, "part": minf(1.0, _hold.time / DWELL)}
	_preview.queue_redraw()
	if not key.is_empty() and _hold.time >= DWELL:
		_hold.key = ""
		_hold.time = 0.0
		_preview.waiting = {}
		if at.has("edge"):
			_open_drawer(at.edge, key)
		else:
			pages_for(key).select(key)
	if not _drawer.is_empty() and _delay.is_stopped() and not _hosts[_drawer].get_rect().has_point(p) and not _rails[_drawer].get_rect().has_point(p):
		_delay.start()


## A content dropped right on a tab or icon: the panel says what it makes of it (its method tab_drop(data) gives a plan
## like DropVeil: {ok, text, run}).
func _drops_on(c: Control) -> void:
	var ask := func(data: Variant) -> Dictionary:
		var key: String = _tab_under(DragCard.inside(self, get_local_mouse_position()), true).get("key", "")
		var content: Object = _panels[key].content if not key.is_empty() else null
		return content.call("tab_drop", data) if content != null and content.has_method("tab_drop") else {}
	c.set_drag_forwarding(Callable(),
		func(_at: Vector2, data: Variant) -> bool:
			var plan: Dictionary = ask.call(data)
			if not plan.is_empty():
				DragCard.say(str(plan["text"]), bool(plan["ok"]))
			return bool(plan.get("ok", false)),
		func(_at: Vector2, data: Variant) -> void:
			var plan: Dictionary = ask.call(data)
			if bool(plan.get("ok", false)):
				(plan["run"] as Callable).call())


## The tab or icon at this point whose panel is not open (open_too: also the open ones): {key, rect, edge (of a folded side)}.
func _tab_under(p: Vector2, open_too := false) -> Dictionary:
	for key: String in _rail_buttons:
		var b: Control = _rail_buttons[key]
		if b.is_visible_in_tree() and _local_rect(b).has_point(p) and (open_too or not (layout.locate(key) == _drawer and is_front(key))):
			return {"key": key, "rect": _local_rect(b), "edge": layout.locate(key)}
	for key: String in _pages:
		var bar := pages_for(key).tabs.bar
		if not bar.is_visible_in_tree() or not _local_rect(bar).has_point(p) or (is_front(key) and not open_too):
			continue
		var i := pages_for(key).keys().find(key)
		var r := bar.get_tab_rect(i)
		if not bar.is_tab_hidden(i) and r.has_point(p - _local_rect(bar).position):
			r.position += _local_rect(bar).position
			return {"key": key, "rect": r}
	return {}


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE and (not _drag.is_empty() or not _maximized.is_empty() or not _drawer.is_empty()):
			_maximized = ""
			_cancel_transient()
			_arrange()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_F2:
			var owner_control := get_viewport().gui_get_focus_owner()
			if not (owner_control is LineEdit or owner_control is TextEdit):
				_toggle_focus()
				get_viewport().set_input_as_handled()
		return
	if _drag.is_empty():
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			var under := get_viewport().gui_get_hovered_control()
			for root: String in layout.windows:
				if under != null and _hosts.has(root) and (_hosts[root] == under or _hosts[root].is_ancestor_of(under)):
					_raise(root)
					break
		return
	if event is InputEventMouseMotion:
		_drag_motion(get_global_transform_with_canvas().affine_inverse() * event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		_end_drag()


func _drag_motion(p: Vector2) -> void:
	var delta: Vector2 = p - _drag.start
	if not _drag.moving and delta.length() < UI.s(5 if editing or not _drag.has("keys") else 9):       # a click stays a click
		return
	if not _drag.moving and _drag.has("keys"):
		if not _drawer.is_empty():
			_slide_to(0.0)
		if _status != null:
			_status.lend_hint("%s  —  %s" % [_preview.names(_drag.keys), tr("Let go: put it there · Esc: cancel")]
				+ (" · " + tr("⇧: without snapping") if _preview.moves_window() else ""))
	_drag.moving = true
	if _drag.has("quick"):
		var area := _center.get_rect()
		var offset := (p - area.get_center()) / area.size.max(Vector2.ONE)
		var edge := "left" if offset.x < 0 else "right"
		if absf(offset.y) >= absf(offset.x):
			edge = "top" if offset.y < 0 else "bottom"
		if _drag.get("preview") != edge:
			_drag.preview = edge
			_quick.place_on(edge, editing)
		return
	if _drag.has("keys"):
		_drop = _preview.find(p)
		if _preview.moves_window():                    # the window itself goes along, faded over a place it would dock to
			var host: Control = _hosts[_drag.root]
			host.position = (_drop.rect.position if _drop.has("window") else p - _drag.offset).round()
			host.modulate.a = 1.0 if _drop.has("window") else 0.35
		_preview.queue_redraw()
		return
	if _drag.has("split"):
		var node: Dictionary = _drag.split
		var span := float(_splits[_first(node.b)].get_meta("span"))
		var d := delta.x if node.axis == "x" else delta.y
		node.ratio = clampf(_drag.ratio + d / maxf(1, span), 0.1, 0.9)
	elif _drag.has("edge"):
		var edge: String = _drag.edge
		var axis := 0 if edge in ["left", "right"] else 1
		var d := delta[axis] if edge in ["left", "top"] else -delta[axis]
		layout.sizes[edge] = clampf((_drag.extent[axis] + d) / UI.scale, 48, size[axis] / UI.scale) / maxf(0.05, _share(layout.roots[edge], axis))
	else:
		var least := UI.sv(188, 144)
		var rect: Rect2 = _drag.rect
		var side: Vector2i = _drag.side
		for axis in 2:
			if side[axis] > 0:
				rect.size[axis] += delta[axis]
			elif side[axis] < 0:
				rect.position[axis] += delta[axis]
				rect.size[axis] -= delta[axis]
		if not Input.is_key_pressed(KEY_SHIFT):
			rect = _preview.snap_rect(rect, side, _drag.resize)
		for axis in 2:
			var end := minf(rect.end[axis], size[axis])
			if side[axis] < 0:
				rect.position[axis] = clampf(rect.position[axis], 0.0, end - least[axis])
			rect.size[axis] = maxf(least[axis], end - rect.position[axis])
		layout.windows[_drag.resize] = _frame(rect)
		_preview.queue_redraw()
	_arrange()


func _frame(r: Rect2) -> Array:
	return [r.position.x / UI.scale, r.position.y / UI.scale, r.size.x / UI.scale, r.size.y / UI.scale]


## Nothing is on its way any more.
func _end_look() -> void:
	for host: Control in _hosts.values():
		host.modulate.a = 1.0
	_preview.guides.clear()
	_preview.queue_redraw()
	if _status != null:
		_status.lend_hint("")


func _end_drag() -> void:
	var action := _drag
	var target := _drop
	var moved_window: bool = action.has("keys") and action.moving and _preview.moves_window()
	_drag = {}
	_drop = {}
	_end_look()
	if action.has("quick"):
		if action.moving:
			layout.quick_edge = action.preview
			_sync_toolbars()
			_save()
		return
	if not action.moving:
		return
	if not action.has("keys"):
		_save()
		return
	if target.is_empty() or target.has("no") or target.has("stay"):
		_arrange()
		return
	var keys: Array = action.keys
	var before := _state()
	if target.has("home"):
		layout.remove(keys[0])
		layout.homes[keys[0]] = target.home
	elif target.has("column"):
		var edge: String = target.column
		var axis := 0 if edge in ["left", "right"] else 1
		var had: float = _hosts[edge].size[axis] / UI.scale if _hosts.has(edge) else 0.0
		layout.column(keys, edge, target.inner, had, _preview.column_size(edge, keys))
		if axis == 0:
			_last_side = edge
	elif target.has("edge"):
		layout.dock(keys[0], target.edge, target.get("index", -1))
		if target.edge in ["left", "right"]:
			_last_side = target.edge
	elif target.has("target"):
		layout.move_all(keys, target.target, target.zone, target.get("index", -1))
	elif moved_window:
		layout.windows[action.root] = _frame(target.rect)
		_arrange()
		_save()
		return
	else:
		layout.detach_all(keys, _frame(target.rect))
	_commit.call_deferred()
	var title: String = _panels[keys[0]].title
	_offer_undo.call_deferred(before, tr("“%s” moved") % title if keys.size() == 1 else tr("“%s” and %d more moved") % [title, keys.size() - 1])


func _local_rect(c: Control) -> Rect2:
	return Rect2(get_global_transform().affine_inverse() * c.global_position, c.size)
