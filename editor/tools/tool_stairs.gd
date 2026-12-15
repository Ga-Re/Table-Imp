extends EdTool
## Stairs (wave 7, levels): transitions between levels — stairs, ladders, trapdoors, portals. A click places a
## linked PAIR: one end here, the other on the target level. "Same spot" puts the other end at the same
## position (levels are aligned); otherwise the editor switches to the target level and the second click
## sets the arrival point (Esc goes back). Click an existing stair to select it; drag it to move it.

var kind := "stairs"
var size := 1.0
var target := ""             # level id ("" = the level above, else below)
var same_spot := true
var _pending: Dictionary = {}   # {pos, level} while waiting for the arrival click
var _moving := ""
var _move_from := Vector2.ZERO
var _move_grab := Vector2.ZERO
var _hover := Vector2.INF


func hint() -> String:
	if not MapLevels.is_multi(doc()):
		return I18n.t("This map has one level — add a level first (level bar at the top right or Layers tab)")
	if not _pending.is_empty():
		return I18n.t("Click the arrival point on “%s” · Esc cancels") % MapLevels.level_name(doc(), MapLevels.active_id(doc()))
	return I18n.t("Click to place stairs to “%s” · click a stair to select it, drag to move · Del deletes") % MapLevels.level_name(doc(), target_level())


## The level the next stairs lead to (the chosen one, else the level above, else below).
func target_level() -> String:
	var d := doc()
	var cur := MapLevels.active_id(d)
	if not target.is_empty() and target != cur and MapLevels.has(d, target):
		return target
	var up := MapLevels.above(d, cur)
	return up if not up.is_empty() else MapLevels.below(d, cur)


func activate() -> void:
	_hover = Vector2.INF


func cancel() -> bool:
	var had := not _pending.is_empty() or not _moving.is_empty()
	if not _moving.is_empty():
		var s := ed.find("stair", _moving)
		if not s.is_empty():
			ed.hist.rollback()
			view.update_item("stair", _moving)
		_moving = ""
	if not _pending.is_empty():
		var back := str(_pending.get("level", ""))
		_pending = {}
		if MapLevels.has(doc(), back):
			ed.levels.switch_level(back)
	ed.refresh_hint()
	redraw()
	return had


## Place a pair at p (public for tests). With same_spot the partner goes to the same position on the target
## level; otherwise the first call remembers p and switches to the target level, the second call there
## finishes the pair. Returns the id of the stair on the level where the gesture started ("" while waiting).
func place_at(p: Vector2) -> String:
	var d := doc()
	if not MapLevels.is_multi(d):
		App.toast(I18n.t("Add a second level first – stairs connect two levels."), "info")
		return ""
	if not _pending.is_empty():
		var from := str(_pending["level"])
		var start: Vector2 = _pending["pos"]
		_pending = {}
		var here := MapLevels.active_id(d)
		if from == here or not MapLevels.has(d, from):
			return ""
		var pair: Array = ed.levels.add_stairs(p, from, start, kind, size)
		ed.levels.switch_level(from)
		if pair.size() == 2:
			ed.select([{"kind": "stair", "id": str(pair[1]["id"])}])
			return str(pair[1]["id"])
		return ""
	var to := target_level()
	if to.is_empty():
		return ""
	if same_spot:
		var pair2: Array = ed.levels.add_stairs(p, to, p, kind, size)
		return str(pair2[0]["id"]) if pair2.size() == 2 else ""
	var start_level := MapLevels.active_id(d)
	ed.levels.switch_level(to)      # cancels the tool first: remember the start only afterwards
	_pending = {"pos": p, "level": start_level}
	ed.refresh_hint()
	redraw()
	return ""


func on_press(p: Vector2, m: Dictionary) -> void:
	var hit := view.pick_first(p, ["stair"])
	if not hit.is_empty() and _pending.is_empty():
		ed.select([hit])
		if mod(m, "double"):
			ed.focus_inspector()
			return
		_moving = str(hit["id"])
		var s := ed.find("stair", _moving)
		_move_from = Store.v2(s.get("pos"))
		_move_grab = p - _move_from
		ed.hist.begin(I18n.t("Move stairs"))
		ed.hist.touch("stair", _moving)
		return
	place_at(ed.snap(p, m) if size >= 1.0 else p)


func on_move(p: Vector2, m: Dictionary) -> void:
	_hover = p
	if not _moving.is_empty():
		var s := ed.find("stair", _moving)
		if not s.is_empty():
			s["pos"] = Store.arr(ed.snap(p - _move_grab, m))
			view.update_item("stair", _moving)
	redraw()


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if not _moving.is_empty():
		_moving = ""
		ed.hist.commit()


func draw(ci: MapDrawNode) -> void:
	if not _pending.is_empty():
		var start: Vector2 = _pending["pos"]
		draw_dashed(ci, start, _hover if _hover != Vector2.INF else start, AppTheme.ACCENT, 1.5)
		ci.draw_arc(start, size * cell() * 0.5, 0.0, TAU, 40, Color(AppTheme.ACCENT, 0.8), 1.5 * px(), true)
		draw_label(ci, start, I18n.t("Start on “%s”") % MapLevels.level_name(doc(), str(_pending["level"])), AppTheme.ACCENT)
	if _hover != Vector2.INF and _moving.is_empty() and MapLevels.is_multi(doc()):
		ci.draw_arc(ed.snap(_hover, {}) if size >= 1.0 else _hover, size * cell() * 0.5, 0.0, TAU, 40, Color(1, 1, 1, 0.5), 1.2 * px(), true)


func build_options(box: VBoxContainer) -> void:
	var d := doc()
	if not MapLevels.is_multi(d):
		opt_note(box, I18n.t("Stairs, ladders and trapdoors connect two levels of this map. The map has one level so far."))
		box.add_child(UI.flow([
			UI.button(I18n.t("Add level above"), "plus", func() -> void: ed.levels.add_level("", true)),
			UI.button(I18n.t("Add level below"), "plus", func() -> void: ed.levels.add_level("", false)),
		], 6))
		return
	opt_title(box, I18n.t("Kind"))
	var kinds: Array = []
	for k: String in MapLevels.STAIR_KINDS:
		kinds.append([MapLevels.stair_kind_label(k), k])
	opt_chips(box, "kind", kinds)
	opt_title(box, I18n.t("Leads to"))
	var items: Array = []
	var levels := MapLevels.list(d)
	for i in range(levels.size() - 1, -1, -1):
		var lid := str((levels[i] as Dictionary).get("id", ""))
		if lid != MapLevels.active_id(d):
			items.append([MapLevels.level_label(d, lid), lid])
	var opt := UI.option(items, target_level(), func(v: Variant) -> void:
		target = str(v)
		ed.refresh_hint())
	opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(opt)
	box.add_child(UI.check(I18n.t("Arrive at the same spot"), same_spot, func(on: bool) -> void:
		same_spot = on
		ed.refresh_hint()))
	opt_note(box, I18n.t("Off: after the first click the target level opens and the second click sets the arrival point."))
	opt_title(box, I18n.t("Size"))
	var sp := UI.spin(0.5, 6.0, 0.5, size, func(v: float) -> void:
		size = v
		redraw(), I18n.t(" cells"))
	sp.tooltip_text = I18n.t("Tokens whose centre stands inside this circle can use the stairs")
	box.add_child(sp)
	opt_note(box, I18n.t("In Play, a token put down on stairs offers “Go up / down”; the token arrives at the other end."))
