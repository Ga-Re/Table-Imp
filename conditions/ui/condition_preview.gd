class_name ConditionPreview
extends VBoxContainer
## Live preview of one condition on a sample token (token art B2): a light and a dark square, each with a token and the
## condition's picture as it is placed on the map – "under" (an aura behind the token), "over" (on top of it) or "badge"
## (a small symbol at the token's lower-right edge) – at its size and opacity. A condition without a picture shows the
## short-label pill the GM sees today.
##
##   var p := ConditionPreview.new()
##   p.show_def(Conditions.def(key, world))        # or any def-shaped dictionary (the panel passes unsaved edits)

const SQUARE_PX := 120.0
## Token diameter / square side.
const TOKEN := 0.5
## Badge side / token diameter at size 100 % – the map's value (MapToken.BADGE_FRAC), so the preview matches the map.
const BADGE := MapToken.BADGE_FRAC
const LIGHT := Color("#d9d2c0")
const DARK := Color("#24262c")

var squares: Array[Square] = []
var _hint: Label
var def: Dictionary = {}


## One square: background, aura (under), token, effect (over), badge, pill.
class Square extends Control:
	var bg := Color.BLACK
	var under: AnimThumb
	var over: AnimThumb
	var badge: AnimThumb
	var token: Control
	var pill: Label
	var _place := "over"
	var _scale := 1.0

	func _init(p_bg: Color) -> void:
		bg = p_bg
		clip_contents = true
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size = UI.sv(ConditionPreview.SQUARE_PX, ConditionPreview.SQUARE_PX)
		under = AnimThumb.new()
		under.name = "Under"
		add_child(under)
		token = Control.new()
		token.name = "Token"
		token.mouse_filter = Control.MOUSE_FILTER_IGNORE
		token.draw.connect(_draw_token)
		add_child(token)
		over = AnimThumb.new()
		over.name = "Over"
		add_child(over)
		badge = AnimThumb.new()
		badge.name = "Badge"
		add_child(badge)
		pill = UI.label("", "Small")
		pill.name = "Pill"
		pill.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		pill.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		pill.add_theme_color_override("font_color", Color.WHITE)
		pill.add_theme_stylebox_override("normal", AppTheme.frame(Color(0, 0, 0, 0.72), 6, Color.TRANSPARENT, 0, 5, 1))
		add_child(pill)
		resized.connect(_layout)

	func set_art(asset_id: String, place: String, scale_v: float, opacity: float, short: String) -> void:
		_place = place
		_scale = scale_v
		var tint := Color(1, 1, 1, clampf(opacity, 0.0, 1.0))
		for t: AnimThumb in [under, over, badge]:
			var mine := not asset_id.is_empty() and ((t == under and place == "under") or (t == over and place == "over") or (t == badge and place == "badge"))
			t.visible = mine
			t.tint = tint
			t.show_asset(asset_id if mine else "")
		pill.visible = asset_id.is_empty()
		pill.text = short
		_layout()

	func _layout() -> void:
		var s := minf(size.x, size.y)
		if s <= 0.0:
			s = float(UI.s(ConditionPreview.SQUARE_PX))
		var c := size * 0.5 if size.x > 0.0 else Vector2(s, s) * 0.5
		var tok := s * ConditionPreview.TOKEN
		token.position = c - Vector2(tok, tok) * 0.5
		token.size = Vector2(tok, tok)
		var art := tok * _scale
		for t: AnimThumb in [under, over]:
			t.position = c - Vector2(art, art) * 0.5
			t.size = Vector2(art, art)
		# the map's own badge rect (MapToken.badge_rect), so size and place cannot drift apart
		var br := MapToken.badge_rect(tok, _scale)
		badge.position = c + br.position
		badge.size = br.size
		var ps := pill.get_combined_minimum_size()
		pill.size = ps
		pill.position = Vector2(c.x - ps.x * 0.5, c.y - tok * 0.5 - ps.y - 2.0)
		token.queue_redraw()
		queue_redraw()

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), bg)
		# a faint map grid so the square reads as a map tile
		var cell := maxf(8.0, minf(size.x, size.y) / 4.0)
		var line := Color(0, 0, 0, 0.12) if bg.get_luminance() > 0.5 else Color(1, 1, 1, 0.08)
		var x := cell
		while x < size.x:
			draw_line(Vector2(x, 0), Vector2(x, size.y), line, 1.0)
			x += cell
		var y := cell
		while y < size.y:
			draw_line(Vector2(0, y), Vector2(size.x, y), line, 1.0)
			y += cell

	func _draw_token() -> void:
		var r := minf(token.size.x, token.size.y) * 0.5
		if r < 2.0:
			return
		var c := token.size * 0.5
		var ring_w := maxf(2.0, r * 0.1)
		token.draw_circle(c, r - ring_w * 0.5, Color("#5b6475"))
		var ic := UI.icon("user", r * 1.1 / maxf(0.01, float(UI.s(1))), Color(1, 1, 1, 0.85))
		if ic != null:
			var isz := ic.get_size()
			token.draw_texture_rect(ic, Rect2(c - isz * 0.5, isz), false)
		token.draw_arc(c, r - ring_w * 0.5, 0.0, TAU, 48, CropDialog.NEUTRAL_RING, ring_w, true)


func _init() -> void:
	add_theme_constant_override("separation", UI.s(6))
	var row := UI.hbox([], 10)
	for bg: Color in [LIGHT, DARK]:
		var sq := Square.new(bg)
		sq.name = "Light" if bg == LIGHT else "Dark"
		squares.append(sq)
		row.add_child(sq)
	add_child(row)
	_hint = UI.muted("", true)
	_hint.name = "Hint"
	_hint.custom_minimum_size.x = UI.s(SQUARE_PX * 2.0)
	add_child(_hint)


## Show the condition `d` (a Conditions.def()-shaped dictionary).
func show_def(d: Dictionary) -> void:
	def = d.duplicate(true)
	var art: Dictionary = d.get("art", {}) if d.get("art") is Dictionary else {}
	var aid := str(art.get("asset_id", ""))
	if not aid.is_empty() and not Library.has_item(aid):
		aid = ""
	var place := str(art.get("placement", "over"))
	if not Conditions.PLACEMENTS.has(place):
		place = "over"
	var sc := clampf(float(art.get("scale", 1.0)), Conditions.SCALE_MIN, Conditions.SCALE_MAX)
	var op := clampf(float(art.get("opacity", 1.0)), 0.0, 1.0)
	var key := str(d.get("key", ""))
	var short := Conditions.short(key) if not key.is_empty() else "?"
	if not bool(d.get("builtin", true)):
		var n := str(d.get("name", "")).strip_edges()
		short = n.left(3).to_upper() if not n.is_empty() else short
	for sq: Square in squares:
		sq.set_art(aid, place, sc, op, short)
	if aid.is_empty():
		_hint.text = I18n.t("Without a picture the token shows this short label, for the GM only.")
	elif bool(d.get("players", true)):
		_hint.text = I18n.t("Players see the picture on the TV.")
	else:
		_hint.text = I18n.t("Only the GM sees the picture.")


## The picture shown (asset id; "" = the pill).
func shown_asset() -> String:
	for sq: Square in squares:
		for t: AnimThumb in [sq.under, sq.over, sq.badge]:
			if t.visible and not t.asset.is_empty():
				return t.asset
	return ""
