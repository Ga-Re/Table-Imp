class_name EnemyHits
extends VBoxContainer
## A list of enemy types as lines, as a table or as tiles of any size (EnemyFinder, the Compendium). Only what is in
## sight is drawn and gets its picture, so thousands of types cost nothing.
##
##   hits.view = "list" | "table" | "tiles"; hits.tile = 96.0; hits.group = "" | "cr" | "type"; hits.sort_by = "cr"
##   hits.show_records(recs)          records of EnemyDB in the order they are to be seen
##   hits.current / hits.counts       the marked type; ref -> how many of it are in the group (a pill on the entry)
## The "+" on an entry (can_add) shows up under the pointer only. Entries can be dragged (drag_of).

signal chosen(ref: String)
signal activated(ref: String)                # double click, Enter
signal added(ref: String)
signal looked(ref: String, at: Rect2)        # the picture was clicked; at = its place in the window
signal sort_asked(key: String)
signal menu_asked(ref: String)

const VIEWS := [["list", "list", "List##view"], ["table", "table", "Table##view"], ["tiles", "layout-grid", "Tiles##view"]]
const TILE_MIN := 68.0
const TILE_MAX := 260.0
const TILE_RATIO := 1.22                     # height : width
const VALUES_FROM := 136.0                   # a tile this wide says AC and HP too
const MORE_FROM := 190.0                     # … and size and type
const ROW := 46.0
const TABLE_ROW := 34.0
const HEAD := 30.0
const GAP := 6.0
const FACE := 34.0
const PLUS := 11.0                           # radius of the "+"
const KEEP := 320                            # pictures held
## key, English head, width, from this rank on it is left out first (a narrow panel shows name, CR, AC and HP)
const COLUMNS := [["name", "Name", 132.0, 0], ["cr", "CR", 46.0, 1], ["type", "Type##creature", 104.0, 4], ["size", "Size", 84.0, 5],
	["ac", "AC", 42.0, 2], ["hp", "HP", 46.0, 3], ["xp", "XP", 62.0, 6], ["source", "Source", 150.0, 7]]

var view := "list"
var tile := 96.0
var group := ""
var sort_by := "cr"
var current := "":
	set(v):
		current = v
		_sheet.queue_redraw()
var counts := {}:
	set(v):
		counts = v
		_sheet.queue_redraw()
var can_add := false
var drag_of := Callable()                    # (ref, from: Control) -> Variant; empty = one figure of the type
var scroll: ScrollContainer
var _recs: Array[Dictionary] = []
var _blocks: Array = []                      # [Rect2, rec | {"head": …}] from top to bottom
var _folded := {}
var _sheet: Sheet
var _heads: Heads
var _cols: Array = []                        # [key, label, x, w] of the table
var _w := -1.0
var _hover := -1
var _part := ""                              # what of the entry is under the pointer: "add" | "look" | ""
var _pressed := -1
var _pics := {}                              # "id|px" -> Texture2D
var _asked := {}
var _lines := {}                             # shaped texts


class Sheet extends Control:
	var hits: EnemyHits

	func _draw() -> void:
		hits._paint()

	func _gui_input(event: InputEvent) -> void:
		hits._on_input(event)

	func _get_tooltip(at: Vector2) -> String:
		return hits._tip(at)

	func _get_drag_data(at: Vector2) -> Variant:
		return hits._drag(at)

	func _notification(what: int) -> void:
		match what:
			NOTIFICATION_MOUSE_EXIT:
				hits._point(-1, "")
			NOTIFICATION_DRAG_BEGIN:
				hits._pressed = -1
			NOTIFICATION_FOCUS_ENTER, NOTIFICATION_FOCUS_EXIT:
				queue_redraw()


## The heads of the table: a click sorts, a second one the other way round.
class Heads extends Control:
	var hits: EnemyHits

	func _draw() -> void:
		var font := get_theme_font("font", "Label")
		var px := get_theme_font_size("font_size", "Small")
		for c: Array in hits._cols:
			var on := hits.sort_by.trim_suffix("_desc") == str(c[0])
			var col := AppTheme.TEXT if on else AppTheme.MUTED
			var text := str(c[1])
			var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
			var left := EnemyHits._is_text(str(c[0]))
			var x := float(c[2]) + (0.0 if left else float(c[3]) - w)
			draw_string(font, Vector2(x, (size.y + font.get_ascent(px) - font.get_descent(px)) * 0.5), text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, col)
			if on:
				var arrow := UI.icon("chevron-down" if hits.sort_by.ends_with("_desc") else "chevron-up", 12, AppTheme.ACCENT)
				draw_texture(arrow, Vector2(x + w + UI.s(2) if left else x - arrow.get_width() - UI.s(1), (size.y - arrow.get_height()) * 0.5).round())
		draw_line(Vector2(0, size.y - 0.5), Vector2(size.x, size.y - 0.5), AppTheme.BORDER)

	func _gui_input(event: InputEvent) -> void:
		var mb := event as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			for c: Array in hits._cols:
				if mb.position.x < float(c[2]) + float(c[3]) + UI.s(4):
					hits.sort_asked.emit(str(c[0]))
					return


func _init() -> void:
	add_theme_constant_override("separation", 0)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_heads = Heads.new()
	_heads.hits = self
	_heads.name = "Heads"
	_heads.custom_minimum_size.y = UI.s(28)
	_heads.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_heads.visible = false
	add_child(_heads)
	_sheet = Sheet.new()
	_sheet.hits = self
	_sheet.name = "Sheet"
	_sheet.focus_mode = Control.FOCUS_CLICK
	_sheet.mouse_filter = Control.MOUSE_FILTER_PASS
	_sheet.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_sheet.resized.connect(func() -> void:
		if _sheet.size.x != _w:
			_place())
	scroll = UI.scroll(_sheet)
	scroll.name = "Scroll"
	scroll.get_v_scroll_bar().value_changed.connect(func(_v: float) -> void:
		_hover = -1
		_sheet.queue_redraw())
	add_child(scroll)


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and _sheet != null:
		_lines.clear()
		_place.call_deferred()


func show_records(recs: Array[Dictionary]) -> void:
	_recs = recs
	_place()


## Refs in the order they are shown (tests, keyboard).
func shown() -> PackedStringArray:
	var out := PackedStringArray()
	for b: Array in _blocks:
		if not (b[1] as Dictionary).has("head"):
			out.append(str(b[1]["ref"]))
	return out


## Where an entry stands, in the coordinates of the window (Rect2() = it is not listed).
func place_of(ref: String) -> Rect2:
	for b: Array in _blocks:
		if str((b[1] as Dictionary).get("ref", "")) == ref:
			return Rect2(_sheet.global_position + (b[0] as Rect2).position, (b[0] as Rect2).size)
	return Rect2()


## Scrolls to an entry that is out of sight; middle: not just to the edge.
func reveal(ref: String, middle := false) -> void:
	for b: Array in _blocks:
		if str((b[1] as Dictionary).get("ref", "")) == ref:
			var r: Rect2 = b[0]
			if middle and (r.position.y < scroll.scroll_vertical or r.end.y > scroll.scroll_vertical + scroll.size.y):
				await get_tree().process_frame           # the sheet has its new height then
				scroll.scroll_vertical = int(r.get_center().y - scroll.size.y * 0.5)
			elif r.position.y < scroll.scroll_vertical:
				scroll.scroll_vertical = int(r.position.y)
			elif r.end.y > scroll.scroll_vertical + scroll.size.y:
				scroll.scroll_vertical = int(r.end.y - scroll.size.y)
			return

# ================================================================ where everything stands

static func _is_text(key: String) -> bool:
	return key in ["name", "type", "size", "source"]


func _place() -> void:
	_w = _sheet.size.x
	_blocks.clear()
	_hover = -1
	_heads.visible = view == "table"
	if view == "table":
		_place_columns()
	var y := 0.0
	for part: Array in _parts():
		if not group.is_empty():
			var key := str(part[0])
			_blocks.append([Rect2(0, y, _w, UI.s(HEAD)), {"head": key, "text": str(part[1]), "n": (part[2] as Array).size()}])
			y += UI.s(HEAD)
			if _folded.has(group + ":" + key):
				continue
		y = _place_part(part[2], y)
	_sheet.custom_minimum_size.y = y
	_sheet.queue_redraw()


## [[key, heading, records], …]
func _parts() -> Array:
	if group.is_empty():
		return [["", "", _recs]]
	var by := {}
	for r: Dictionary in _recs:
		(by.get_or_add(float(r["cr_num"]) if group == "cr" else str(r["type"]), []) as Array).append(r)
	var keys := by.keys()
	if group == "cr":
		keys.sort()
		return keys.map(func(k: float) -> Array: return [str(k), I18n.t("CR %s") % str(by[k][0]["cr"]) if k >= 0.0 else I18n.t("Without CR"), by[k]])
	keys.sort_custom(func(a: String, b: String) -> bool:
		if a.is_empty() or b.is_empty():
			return b.is_empty() and not a.is_empty()
		return EnemyDB.type_label(a).naturalnocasecmp_to(EnemyDB.type_label(b)) < 0)
	return keys.map(func(k: String) -> Array: return [k, EnemyDB.type_label(k) if not k.is_empty() else I18n.t("Without type"), by[k]])


func _place_part(recs: Array, y: float) -> float:
	if view != "tiles":
		var h := float(UI.s(ROW if view == "list" else TABLE_ROW))
		for r: Dictionary in recs:
			_blocks.append([Rect2(0, y, _w, h), r])
			y += h
		return y
	var gap := float(UI.s(GAP))
	var n := columns()
	var w := floorf((_w - gap * (n - 1)) / n)
	var th := floorf(w * TILE_RATIO)
	for i in recs.size():
		_blocks.append([Rect2((i % n) * (w + gap), y + floorf(float(i) / n) * (th + gap), w, th), recs[i]])
	return y + ceilf(float(recs.size()) / n) * (th + gap)


## Tiles next to each other: as many as fit, then they share the whole width.
func columns() -> int:
	return maxi(1, int((_w + UI.s(GAP)) / (UI.s(clampf(tile, TILE_MIN, TILE_MAX)) + UI.s(GAP))))


func _place_columns() -> void:
	var gap := float(UI.s(10))
	var room := _w - UI.s(8)
	var take := {}
	var by_rank := COLUMNS.duplicate()
	by_rank.sort_custom(func(a: Array, b: Array) -> bool: return a[3] < b[3])
	for c: Array in by_rank:
		var w := UI.s(float(c[2])) + gap
		if room < w and int(c[3]) > 1:
			break
		room -= w
		take[c[0]] = true
	_cols.clear()
	var x := float(UI.s(4))
	for c: Array in COLUMNS:
		if take.has(c[0]):
			var w := float(UI.s(float(c[2]))) + (maxf(0.0, room) if c[0] == "name" else 0.0)
			_cols.append([c[0], I18n.t(str(c[1])), x, w])
			x += w + gap
	_heads.queue_redraw()

# ================================================================ drawing

func _paint() -> void:
	if _blocks.is_empty():
		return
	var top := float(scroll.scroll_vertical)
	var end := top + scroll.size.y
	if _lines.size() > 900:
		_lines.clear()
	if _pics.size() > KEEP:
		_pics.clear()
	for i in range(_first(top), _blocks.size()):
		var r: Rect2 = _blocks[i][0]
		if r.position.y > end:
			break
		if r.end.y < top:
			continue
		var d: Dictionary = _blocks[i][1]
		if d.has("head"):
			_paint_head(r, d, i == _hover)
		elif view == "tiles":
			_paint_tile(r, d, i == _hover)
		else:
			_paint_row(r, d, i == _hover)


func _first(top: float) -> int:
	var high := UI.s(TILE_MAX * TILE_RATIO) * 2.0
	var a := 0
	var b := _blocks.size()
	while a < b:
		var m := (a + b) >> 1
		if (_blocks[m][0] as Rect2).position.y < top - high:
			a = m + 1
		else:
			b = m
	return a


func _paint_head(r: Rect2, d: Dictionary, hot: bool) -> void:
	var shut := _folded.has(group + ":" + str(d["head"]))
	var icon := UI.icon("chevron-right" if shut else "chevron-down", 14, AppTheme.TEXT if hot else AppTheme.MUTED)
	_sheet.draw_texture(icon, Vector2(r.position.x, r.position.y + (r.size.y - icon.get_height()) * 0.5).round())
	var used := _text(str(d["text"]), Vector2(r.position.x + UI.s(20), r.get_center().y), r.size.x * 0.7, AppTheme.TEXT if hot else AppTheme.MUTED, "Small", true)
	_text(str(d["n"]), Vector2(r.position.x + UI.s(28) + used, r.get_center().y), UI.s(60), AppTheme.FAINT, "Small")


func _paint_row(r: Rect2, d: Dictionary, hot: bool) -> void:
	var ref := str(d["ref"])
	var on := ref == current
	if on or hot:
		_sheet.draw_style_box(get_theme_stylebox(("hovered_selected" if hot else "selected") if on else "hovered", "ItemList"), r.grow_individual(0, -1, 0, -1))
	if on and _sheet.has_focus():
		_sheet.draw_style_box(AppTheme.outline(AppTheme.ACCENT, 5.0, 1.0), r.grow_individual(0, -1, 0, -1))
	var right := r.end.x - UI.s(6)
	if hot and can_add:
		_plus(_plus_at(r))
		right -= UI.s(PLUS * 2 + 6)
	var n := int(counts.get(ref, 0))
	if view == "table":
		var mid := r.get_center().y
		for c: Array in _cols:
			var x := float(c[2])
			var w := float(c[3])
			if c[0] == "name":
				_paint_face(_face_at(r), d)
				var skip := _face_at(r).size.x + UI.s(8)
				if n > 0:
					skip += _pill("%d×" % n, Vector2(x + skip, mid), false) + UI.s(6)
				_text(str(d["name"]), Vector2(x + skip, mid), w - skip, AppTheme.TEXT)
				continue
			if x + w > right + UI.s(4) and hot and can_add:
				continue
			var text := _cell(str(c[0]), d)
			if _is_text(str(c[0])):
				_text(text, Vector2(x, mid), w, AppTheme.MUTED)
			else:
				_text(text, Vector2(x, mid), w, AppTheme.TEXT if c[0] == "cr" else AppTheme.MUTED, "", false, true)
		return
	_paint_face(_face_at(r), d)
	var x := _face_at(r).end.x + UI.s(10)
	if n > 0:
		var w := _pill_width("%d×" % n)
		_pill("%d×" % n, Vector2(right - w, r.get_center().y), false)
		right -= w + UI.s(8)
	var name := str(d["name"])
	var used := _text(name, Vector2(x, r.position.y + r.size.y * 0.32), right - x, AppTheme.TEXT)
	if str(d["src"]) == "mine":
		_text(I18n.t("own##enemy"), Vector2(x + used + UI.s(8), r.position.y + r.size.y * 0.34), right - x - used - UI.s(8), AppTheme.ACCENT, "Small")
	_text(line_of(d), Vector2(x, r.position.y + r.size.y * 0.7), right - x, AppTheme.MUTED, "Small")


## "CR 1/4 · Fey · AC 15 · HP 10"
static func line_of(d: Dictionary) -> String:
	var parts := PackedStringArray()
	if not str(d["cr"]).is_empty():
		parts.append(I18n.t("CR %s") % str(d["cr"]))
	var type := EnemyDB.type_label(str(d["type"])) if not str(d["type"]).is_empty() else str(d["type_text"])
	if not type.is_empty():
		parts.append(type)
	if int(d["ac"]) > 0:
		parts.append(I18n.t("AC %d") % int(d["ac"]))
	if int(d["hp"]) > 0:
		parts.append(I18n.t("HP %d") % int(d["hp"]))
	return " · ".join(parts)


func _cell(key: String, d: Dictionary) -> String:
	match key:
		"cr":
			return str(d["cr"]) if not str(d["cr"]).is_empty() else "–"
		"type":
			return EnemyDB.type_label(str(d["type"])) if not str(d["type"]).is_empty() else str(d["type_text"])
		"size":
			return EnemyDB.size_label(str(d["size"]))
		"source":
			return str(d["source_name"])
	return str(int(d[key])) if int(d[key]) > 0 else "–"


func _face_at(r: Rect2) -> Rect2:
	var side := float(UI.s(FACE if view == "list" else 24.0))
	return Rect2(r.position + Vector2(UI.s(4), floorf((r.size.y - side) * 0.5)), Vector2(side, side))


func _paint_face(at: Rect2, d: Dictionary) -> void:
	var c := at.get_center()
	var rad := at.size.x * 0.5
	var line := maxf(1.0, UI.s(1.5))
	var f := EnemyArt.face(d)
	var id := str(f["asset_id"])
	var tex := _picture(id, at.size.x) if not id.is_empty() else null
	var col := EnemyArt.color(str(d["type"]))
	if tex == null:
		_sheet.draw_circle(c, rad - line, Color(col, 0.32), true, -1.0, true)
		if id.is_empty():
			var text := EnemyArt.letters(str(d["name"]))
			var px := int(rad * 0.86)
			var font := get_theme_font("font", "Label")
			var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
			_sheet.draw_string(font, c + Vector2(-w * 0.5, (font.get_ascent(px) - font.get_descent(px)) * 0.5), text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, AppTheme.ink(col, 0.3))
	elif f.get("art_crop") is Dictionary:
		CropDialog.draw_round(_sheet, tex, f["art_crop"], c, rad - line * 0.5, 40)
	else:
		_sheet.draw_texture_rect(tex, LibGrid.fit_in(tex, at), false)
	_sheet.draw_arc(c, rad - line * 0.5, 0.0, TAU, 40, Color(col, 0.9), line, true)


func _paint_tile(r: Rect2, d: Dictionary, hot: bool) -> void:
	var ref := str(d["ref"])
	var on := ref == current
	var rad := float(UI.s(7))
	var col := EnemyArt.color(str(d["type"]))
	var pts := round_points(r, rad)
	_sheet.draw_colored_polygon(pts, AppTheme.SURFACE2.lerp(col, 0.22))
	var art := EnemyArt.portrait(d)
	var id := str(art["asset_id"])
	var tex := _picture(id, r.size.y) if not id.is_empty() else null
	if tex != null and bool(art["round"]):
		var side := minf(r.size.x * 0.88, r.size.y * 0.7)
		var c := Vector2(r.get_center().x, r.position.y + r.size.y * 0.41)
		if EnemyArt.face(d).get("art_crop") is Dictionary:
			CropDialog.draw_round(_sheet, tex, EnemyArt.face(d)["art_crop"], c, side * 0.5)
		else:
			_sheet.draw_texture_rect(tex, LibGrid.fit_in(tex, Rect2(c - Vector2(side, side) * 0.5, Vector2(side, side))), false)
	elif tex != null:
		var uvs := PackedVector2Array()
		var part := cover(tex.get_size(), r.size)
		for p in pts:
			uvs.append(part.position + (p - r.position) / r.size * part.size)
		_sheet.draw_colored_polygon(pts, Color.WHITE, uvs, tex)
	elif id.is_empty():
		var text := EnemyArt.letters(str(d["name"]))
		var px := int(r.size.x * 0.34)
		var font := get_theme_font("font", "Bold")
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
		_sheet.draw_string(font, Vector2(r.get_center().x - w * 0.5, r.position.y + r.size.y * 0.36 + (font.get_ascent(px) - font.get_descent(px)) * 0.5), text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, AppTheme.ink(col, 0.25))
	# name and values stand on a shade
	var wide := r.size.x / UI.scale
	var small := "Small"
	var lines: Array[String] = [I18n.t("CR %s") % str(d["cr"]) if not str(d["cr"]).is_empty() else ""]
	if wide >= VALUES_FROM and int(d["ac"]) > 0 and int(d["hp"]) > 0:
		lines.append("%s · %s" % [I18n.t("AC %d") % int(d["ac"]), I18n.t("HP %d") % int(d["hp"])])
	if wide >= MORE_FROM:
		lines.append("%s %s" % [EnemyDB.size_label(str(d["size"])), _cell("type", d)])
	var small_h := get_theme_font("font", "Label").get_height(get_theme_font_size("font_size", small))
	var foot := small_h * (lines.size() + 1.3) + UI.s(9)
	_shade(r, rad, minf(r.size.y, foot * 1.75))
	var x := r.position.x + UI.s(7)
	var y := r.end.y - UI.s(6) - small_h * (lines.size() - 0.5)
	for l in lines:
		_text(l, Vector2(x, y), r.size.x - UI.s(14), Color(1, 1, 1, 0.72), small)
		y += small_h
	_text(str(d["name"]), Vector2(x, r.end.y - UI.s(6) - small_h * (lines.size() + 0.55)), r.size.x - UI.s(14), Color.WHITE, small if wide < 92.0 else "", wide >= VALUES_FROM)
	if on or hot:
		_sheet.draw_polyline(_closed(round_points(r.grow(-UI.s(0.75)), rad)), AppTheme.ACCENT if on else Color(AppTheme.TEXT, 0.55), UI.s(2.5 if on else 1.5), true)
	var n := int(counts.get(ref, 0))
	if n > 0:
		_pill("%d×" % n, r.position + Vector2(UI.s(6), UI.s(15)), true)
	if hot:
		if can_add:
			_plus(_plus_at(r))
		_round_icon(_look_at(r), "maximize", _part == "look")


## The part of a picture that fills a tile: whole width or height, the head of a standing figure stays in it.
static func cover(pic: Vector2, box: Vector2) -> Rect2:
	var k := maxf(box.x / maxf(1.0, pic.x), box.y / maxf(1.0, pic.y))
	var vis := box / k / pic
	return Rect2(Vector2((1.0 - vis.x) * 0.5, (1.0 - vis.y) * 0.2), vis)


static func round_points(r: Rect2, rad: float) -> PackedVector2Array:
	rad = minf(rad, minf(r.size.x, r.size.y) * 0.5)
	var out := PackedVector2Array()
	for c: Array in [[Vector2(r.end.x - rad, r.position.y + rad), -0.25], [Vector2(r.end.x - rad, r.end.y - rad), 0.0],
			[Vector2(r.position.x + rad, r.end.y - rad), 0.25], [Vector2(r.position.x + rad, r.position.y + rad), 0.5]]:
		for i in 7:
			out.append(c[0] + Vector2.from_angle(TAU * (float(c[1]) + i / 24.0)) * rad)
	return out


static func _closed(p: PackedVector2Array) -> PackedVector2Array:
	p.append(p[0])
	return p


func _shade(r: Rect2, rad: float, high: float) -> void:
	var a := Rect2(r.position.x, r.end.y - high, r.size.x, high)
	var pts := PackedVector2Array([a.position + Vector2(a.size.x, 0)])
	var cols := PackedColorArray([Color(0, 0, 0, 0)])
	for c: Array in [[Vector2(a.end.x - rad, a.end.y - rad), 0.0], [Vector2(a.position.x + rad, a.end.y - rad), 0.25]]:
		for i in 7:
			var p: Vector2 = c[0] + Vector2.from_angle(TAU * (float(c[1]) + i / 24.0)) * rad
			pts.append(p)
			cols.append(Color(0, 0, 0, 0.84 * clampf((p.y - a.position.y) / high, 0.0, 1.0)))
	pts.append(a.position)
	cols.append(Color(0, 0, 0, 0))
	_sheet.draw_polygon(pts, cols)


func _plus_at(r: Rect2) -> Vector2:
	if view == "tiles":
		return Vector2(r.end.x - UI.s(PLUS + 6), r.position.y + UI.s(PLUS + 6))
	return Vector2(r.end.x - UI.s(PLUS + 6), r.get_center().y)


## The symbol for the large view on a tile: beside the "+", on a small tile below it.
func _look_at(r: Rect2) -> Vector2:
	var p := _plus_at(r)
	if not can_add:
		return p
	return p + (Vector2(-UI.s(PLUS * 2 + 5), 0) if r.size.x >= UI.s(112) else Vector2(0, UI.s(PLUS * 2 + 5)))


func _plus(at: Vector2) -> void:
	_sheet.draw_circle(at, UI.s(PLUS), AppTheme.ACCENT.lightened(0.18) if _part == "add" else AppTheme.ACCENT, true, -1.0, true)
	var tex := UI.icon("plus", 14, AppTheme.ON_ACCENT)
	_sheet.draw_texture(tex, (at - tex.get_size() * 0.5).round())


func _round_icon(at: Vector2, icon: String, hot: bool) -> void:
	_sheet.draw_circle(at, UI.s(PLUS), Color(0, 0, 0, 0.85 if hot else 0.6), true, -1.0, true)
	var tex := UI.icon(icon, 12, Color.WHITE)
	_sheet.draw_texture(tex, (at - tex.get_size() * 0.5).round())


func _pill_width(text: String) -> float:
	return get_theme_font("font", "Label").get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, get_theme_font_size("font_size", "Small")).x + UI.s(12)


## at = left edge and middle. -> its width
func _pill(text: String, at: Vector2, _over: bool) -> float:
	var w := _pill_width(text)
	var h := float(UI.s(18))
	_sheet.draw_style_box(AppTheme.sb(AppTheme.ACCENT, 9.0), Rect2(at.x, at.y - h * 0.5, w, h))
	_text(text, Vector2(at.x + UI.s(6), at.y), w, AppTheme.ON_ACCENT, "Small")
	return w


## One line of text, cut with "…"; at = left edge and middle. -> its width
func _text(text: String, at: Vector2, width: float, color: Color, variation := "", bold := false, right := false) -> float:
	if text.is_empty() or width < UI.s(8):
		return 0.0
	var key := "%s|%d|%s|%s" % [text, int(width), variation, bold]
	var l: TextLine = _lines.get(key)
	if l == null:
		l = TextLine.new()
		l.add_string(text, get_theme_font("font", "Bold" if bold else "Label"), get_theme_font_size("font_size", variation if not variation.is_empty() else "Label"))
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.width = width
		_lines[key] = l
	var used := minf(width, l.get_line_width())
	l.draw(_sheet.get_canvas_item(), Vector2(at.x + (width - used if right else 0.0), at.y - l.get_size().y * 0.5).round(), color)
	return used


## The picture in the size it is shown (null = on its way; the list is drawn again when it is there).
func _picture(id: String, side: float) -> Texture2D:
	var px := 128 if side <= 128.0 else (256 if side <= 300.0 else 512)
	var key := "%s|%d" % [id, px]
	if _pics.has(key):
		return _pics[key]
	if not _asked.has(key):
		_asked[key] = true
		var me: WeakRef = weakref(self)
		Library.request_thumbnail(id, func(t: Variant) -> void:
			var h := me.get_ref() as EnemyHits
			if h == null:
				return
			h._asked.erase(key)
			if t is Texture2D:
				h._pics[key] = t
			h._sheet.queue_redraw(), px)
	return _pics.get(key)

# ================================================================ pointer and keys

func _at(p: Vector2) -> int:
	for i in range(_first(p.y), _blocks.size()):
		var r: Rect2 = _blocks[i][0]
		if r.has_point(p):
			return i
		if r.position.y > p.y:
			break
	return -1


func _part_at(i: int, p: Vector2) -> String:
	if i < 0 or (_blocks[i][1] as Dictionary).has("head"):
		return ""
	var r: Rect2 = _blocks[i][0]
	if can_add and p.distance_to(_plus_at(r)) <= UI.s(PLUS + 3):
		return "add"
	if view == "tiles":
		return "look" if p.distance_to(_look_at(r)) <= UI.s(PLUS + 2) else ""
	return "look" if _face_at(r).has_point(p) else ""


func _point(i: int, part: String) -> void:
	if i != _hover or part != _part:
		_hover = i
		_part = part
		_sheet.queue_redraw()


func _on_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var i := _at(event.position)
		_point(i, _part_at(i, event.position))
	elif event is InputEventMouseButton:
		_on_button(event)
	elif event is InputEventKey and event.is_pressed():
		_on_key(event)


func _on_button(mb: InputEventMouseButton) -> void:
	var i := _at(mb.position)
	if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed and i >= 0 and (_blocks[i][1] as Dictionary).has("ref"):
		menu_asked.emit(str(_blocks[i][1]["ref"]))
		_sheet.accept_event()
		return
	if mb.button_index != MOUSE_BUTTON_LEFT:
		return
	_sheet.accept_event()
	if mb.pressed:
		_pressed = i
		if mb.double_click and i >= 0 and (_blocks[i][1] as Dictionary).has("ref") and _part_at(i, mb.position).is_empty():
			_pressed = -1
			activated.emit(str(_blocks[i][1]["ref"]))
		return
	if i < 0 or i != _pressed:
		return
	_pressed = -1
	var d: Dictionary = _blocks[i][1]
	if d.has("head"):
		var key := group + ":" + str(d["head"])
		if not _folded.erase(key):
			_folded[key] = true
		_place()
		return
	match _part_at(i, mb.position):
		"add":
			added.emit(str(d["ref"]))
		"look":
			look(i)
		_:
			chosen.emit(str(d["ref"]))


## Asks for the large view of an entry.
func look(i: int) -> void:
	var r: Rect2 = _blocks[i][0]
	looked.emit(str(_blocks[i][1]["ref"]), Rect2(_sheet.global_position + r.position, r.size))


func _on_key(e: InputEventKey) -> void:
	var step := 0
	match e.keycode:
		KEY_DOWN:
			step = columns() if view == "tiles" else 1
		KEY_UP:
			step = -columns() if view == "tiles" else -1
		KEY_RIGHT:
			step = 1
		KEY_LEFT:
			step = -1
	var all := shown()
	var at := all.find(current)
	if step != 0:
		if all.is_empty():
			return
		var to := all[clampi(at + step, 0, all.size() - 1) if at >= 0 else 0]
		chosen.emit(to)
		reveal(to)
	elif at < 0:
		return
	elif e.keycode in [KEY_ENTER, KEY_KP_ENTER]:
		activated.emit(current)
	elif can_add and (e.unicode == 43 or e.keycode == KEY_KP_ADD):
		added.emit(current)
	elif e.keycode == KEY_SPACE:
		looked.emit(current, place_of(current))
	else:
		return
	_sheet.accept_event()


func _tip(at: Vector2) -> String:
	var i := _at(at)
	if i < 0 or (_blocks[i][1] as Dictionary).has("head"):
		return ""
	match _part_at(i, at):
		"add":
			return I18n.t("One more for the group")
		"look":
			return I18n.t("Large view with the values")
	var d: Dictionary = _blocks[i][1]
	return "%s\n%s\n%s" % [d["name"], line_of(d), d["source_name"]]


func _drag(at: Vector2) -> Variant:
	var i := _at(at)
	if i < 0 or (_blocks[i][1] as Dictionary).has("head"):
		return null
	var d: Dictionary = _blocks[i][1]
	if drag_of.is_valid():
		return drag_of.call(str(d["ref"]), _sheet)
	put_card(_sheet, d)
	return EnemyDB.drag_data(d)


## The card at the pointer with the picture of the type.
static func put_card(from: Control, d: Dictionary, count := 1) -> void:
	DragCard.put(from, str(d["name"]), "skull", count)
