class_name ConditionPreview
extends BoxContainer
## Live preview of one condition on a sample token: a map square with a token and everything the condition puts on it,
## as the map draws it – the effect ("under": an aura behind the token, "over": on top of it) and the symbol at the
## token's lower-right edge, each at its own size and opacity. A condition with neither shows the short-label pill the
## GM sees. Two switches below the square: a light or a dark ground, and the GM's or the players' view (players see no
## pill, and nothing at all of a condition that is for the GM only).
##
##   var p := ConditionPreview.new()
##   p.show_def(Conditions.def(key, world))        # or any def-shaped dictionary (the panel passes unsaved edits)
##   p.dark = true / p.as_players = true           # the switches
##   p.compact = true                              # a smaller square with the switches right of it (little height)

const SQUARE_PX := 200.0
const COMPACT_PX := 132.0
## Token diameter / square side.
const TOKEN := 0.5
## Badge side / token diameter at size 100 % – the map's value (MapToken.BADGE_FRAC), so the preview matches the map.
const BADGE := MapToken.BADGE_FRAC
const LIGHT := Color("#d9d2c0")
const DARK := Color("#24262c")

## The square (an array: callers and tests read squares[0]).
var squares: Array[Square] = []
var _hint: Label
var def: Dictionary = {}
var dark := false:
	set(v):
		dark = v
		if not squares.is_empty():
			squares[0].bg = DARK if v else LIGHT
			squares[0].queue_redraw()
		_sync_switches()
var as_players := false:
	set(v):
		as_players = v
		_sync_switches()
		if not def.is_empty():
			show_def(def)
var compact := false:
	set(v):
		compact = v
		vertical = not v
		var px := COMPACT_PX if v else SQUARE_PX
		if not squares.is_empty():
			squares[0].custom_minimum_size = UI.sv(px, px)
var _ground: Control
var _view: Control


## One square: background, aura (under), token, effect (over), badge, pill.
class Square extends Control:
	var bg := Color.BLACK
	var under: AnimThumb
	var over: AnimThumb
	var badge: AnimThumb
	var token: Control
	var pill: Label
	var _scale := 1.0
	var _badge_scale := 1.0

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

	## effect / symbol: {asset_id, placement ("over" | "under", effect only), scale, opacity}; asset_id "" = none.
	func set_layers(effect: Dictionary, symbol: Dictionary, short: String, with_pill: bool) -> void:
		var eid := str(effect.get("asset_id", ""))
		var bid := str(symbol.get("asset_id", ""))
		var place := str(effect.get("placement", "over"))
		_scale = float(effect.get("scale", 1.0))
		_badge_scale = float(symbol.get("scale", 1.0))
		for t: AnimThumb in [under, over]:
			var mine := not eid.is_empty() and (place == "under") == (t == under)
			t.visible = mine
			t.tint = Color(1, 1, 1, clampf(float(effect.get("opacity", 1.0)), 0.0, 1.0))
			t.show_asset(eid if mine else "")
		badge.visible = not bid.is_empty()
		badge.tint = Color(1, 1, 1, clampf(float(symbol.get("opacity", 1.0)), 0.0, 1.0))
		badge.show_asset(bid)
		pill.visible = with_pill and eid.is_empty() and bid.is_empty()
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
		var br := MapToken.badge_rect(tok, _badge_scale)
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
	vertical = true
	add_theme_constant_override("separation", UI.s(10))
	var sq := Square.new(LIGHT)
	sq.name = "Square"
	sq.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	sq.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	squares.append(sq)
	add_child(sq)
	_ground = ConditionsPanel._segmented([["Light##ground", false], ["Dark##ground", true]], dark, func(v: Variant) -> void: dark = bool(v))
	_ground.name = "Ground"
	_ground.tooltip_text = I18n.t("The ground under the token: a light or a dark map")
	_view = ConditionsPanel._segmented([["GM##view", false], ["Players##view", true]], as_players, func(v: Variant) -> void: as_players = bool(v))
	_view.name = "View"
	_view.tooltip_text = I18n.t("What the GM sees, or what the players see on the TV")
	_hint = UI.muted("", true)
	_hint.name = "Hint"
	var side := UI.vbox([_ground, _view, _hint], 6)
	side.custom_minimum_size.x = UI.s(SQUARE_PX)
	side.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_child(side)


func _sync_switches() -> void:
	for pair: Array in [[_ground, dark], [_view, as_players]]:
		if pair[0] == null:
			continue
		var buttons: Dictionary = (pair[0] as Control).get_meta("buttons", {})
		for v: Variant in buttons:
			(buttons[v] as Button).set_pressed_no_signal(bool(v) == bool(pair[1]))


static func _layer(set_: Variant, asset_id: String) -> Dictionary:
	var l: Dictionary = set_ if set_ is Dictionary else {}
	return {"asset_id": asset_id if not asset_id.is_empty() and Library.has_item(asset_id) else "",
		"placement": "under" if str(l.get("placement", "over")) == "under" else "over",
		"scale": clampf(float(l.get("scale", 1.0)), Conditions.SCALE_MIN, Conditions.SCALE_MAX),
		"opacity": clampf(float(l.get("opacity", 1.0)), 0.0, 1.0)}


## Show the condition `d` (a Conditions.def()-shaped dictionary).
func show_def(d: Dictionary) -> void:
	def = d.duplicate(true)
	var effect := _layer(d.get("art"), Conditions.effect_asset(d))
	var symbol := _layer(d.get("badge"), Conditions.badge_asset(d))
	var key := str(d.get("key", ""))
	var short := Conditions.short(key) if not key.is_empty() else "?"
	if not bool(d.get("builtin", true)):
		var n := str(d.get("name", "")).strip_edges()
		short = n.left(3).to_upper() if not n.is_empty() else short
	var players := bool(d.get("players", true))
	var none := str(effect["asset_id"]).is_empty() and str(symbol["asset_id"]).is_empty()
	if as_players and not players:
		effect["asset_id"] = ""
		symbol["asset_id"] = ""
	squares[0].set_layers(effect, symbol, short, not as_players)
	if none:
		_hint.text = I18n.t("Players see nothing of this condition on the token.") if as_players else I18n.t("Without a picture the token shows this short label, for the GM only.")
	elif players:
		_hint.text = I18n.t("Players see the picture on the TV.")
	else:
		_hint.text = I18n.t("Only the GM sees the picture.")


## The first picture shown (asset id; "" = none: the pill, or nothing).
func shown_asset() -> String:
	var all := shown_assets()
	return str(all[0]) if not all.is_empty() else ""


## Every picture shown: the effect, then the symbol.
func shown_assets() -> Array:
	var out: Array = []
	for t: AnimThumb in [squares[0].under, squares[0].over, squares[0].badge]:
		if t.visible and not t.asset.is_empty():
			out.append(t.asset)
	return out
