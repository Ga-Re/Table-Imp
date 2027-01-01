class_name CompMonsterViews
extends RefCounted
## The Monster area of the Compendium as a table or as tiles with pictures, beside its usual list: `head` (which view, how
## large the tiles are) stands above the list, `hits` in its place. The rows are the ones the list shows, with its search
## and filters; a click on a column of the table sorts them.
##   v.show_rows(rows, id)     what the list shows now ([] = not the Monster area), id = the entry shown
##   v.active() -> bool        the table or the tiles are shown instead of the list

signal picked(id: String)
signal menu_asked(id: String)
signal switched

const SETTING := "comp_monster_view"

var head: HBoxContainer
var hits: EnemyHits
var _owner: Control
var _buttons := {}
var _size_row: Control
var _slider: HSlider
var _rows: Array = []
var _view := "list"


func _init(owner: Control) -> void:
	_owner = owner
	hits = EnemyHits.new()
	hits.name = "MonsterHits"
	hits.visible = false
	hits.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hits.sort_by = ""
	hits.chosen.connect(func(ref: String) -> void:
		hits.current = ref
		picked.emit(CompEnemies.list_id(ref)))
	hits.menu_asked.connect(func(ref: String) -> void: menu_asked.emit(CompEnemies.list_id(ref)))
	hits.looked.connect(func(ref: String, at: Rect2) -> void: EnemyLook.open(_owner, ref, at))
	hits.sort_asked.connect(func(key: String) -> void:
		hits.sort_by = key + "_desc" if hits.sort_by == key else key
		_fill())
	var kept: Variant = App.get_setting(SETTING, {})
	var k: Dictionary = kept if kept is Dictionary else {}
	_view = str(k.get("view", "list"))
	hits.tile = clampf(Store.f(k.get("tile", 110.0), 110.0), EnemyHits.TILE_MIN, EnemyHits.TILE_MAX)
	var group := ButtonGroup.new()
	var seg := UI.hbox([], 2)
	for v: Array in EnemyHits.VIEWS:
		var key := str(v[0])
		var b := UI.tool_button(str(v[1]), I18n.t(str(v[2])), group)
		b.name = "View_" + key
		b.set_pressed_no_signal(key == _view)
		b.pressed.connect(func() -> void: set_view(key))
		_buttons[key] = b
		seg.add_child(b)
	_slider = UI.slider(EnemyHits.TILE_MIN, EnemyHits.TILE_MAX, 1.0, hits.tile, func(v: float) -> void:
		hits.tile = v
		hits._place())
	_slider.name = "TileSize"
	_slider.tooltip_text = I18n.t("Size of the tiles, up to cards with their values")
	_slider.custom_minimum_size.x = UI.s(110)
	_slider.drag_ended.connect(func(_c: bool) -> void: _keep())
	_size_row = UI.hbox([UI.icon_rect("layout-grid", 13, AppTheme.MUTED), _slider, UI.icon_rect("image", 16, AppTheme.MUTED)], 5)
	_size_row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head = UI.hbox([UI.panel(UI.margin(seg, 0, 2, 2), "Inset"), _size_row], 10)
	head.name = "MonsterViews"
	head.visible = false


func active() -> bool:
	return head.visible and _view != "list"


func set_view(v: String) -> void:
	_view = v
	for key: String in _buttons:
		(_buttons[key] as Button).set_pressed_no_signal(key == v)
	_keep()
	_fill()
	hits.reveal(hits.current, true)
	switched.emit()


func _keep() -> void:
	App.set_setting(SETTING, {"view": _view, "tile": hits.tile})


func show_rows(rows: Array, id: String) -> void:
	head.visible = not rows.is_empty()
	_rows = rows
	hits.current = CompEnemies.ref_of(id)
	_fill()


func mark(id: String) -> void:
	hits.current = CompEnemies.ref_of(id)


func _fill() -> void:
	hits.visible = active()
	_size_row.visible = _view == "tiles"
	if not active():
		return
	hits.view = _view
	var by := {}
	for r in EnemyDB.all():
		by[str(r["ref"])] = r
	var recs: Array[Dictionary] = []
	for row: Dictionary in _rows:
		var ref := CompEnemies.ref_of(str(row["id"]))
		var rec: Dictionary = by.get(ref, {})
		if rec.is_empty():
			rec = EnemyDB.record(ref)
		if not rec.is_empty():
			recs.append(rec)
	if not hits.sort_by.is_empty() and _view == "table":
		EnemyDB.sort(recs, hits.sort_by)
	hits.show_records(recs)
