class_name MapToken
extends Node2D
## A token (Model.token()): image from the library or a colored disc with initials, sized in
## cells, disposition ring, name label, optional carried light, GM-only HP bar / conditions.
##
## Visibility: `hidden` tokens and tokens outside the players' current vision live on the GM
## layer (ghosted for the GM); everything else is on the shared layer.

const DISPOSITION_COLORS := {
	"friendly": Color("#4cc38a"), "neutral": Color("#f5c542"), "hostile": Color("#e5484d"),
}

var data: Dictionary = {}
var cell_px := 100.0
var light: MapLight
## Neutral shadow-casting light of a vision source in darkness (darkvision / own small radius),
## created by MapView.set_darkvision_light(); never counts as a light for the vision system.
var dv_light: MapLight
## Set by the vision system: can the players currently see this token?
var player_visible := true: set = set_player_visible
## Display options (set by MapView before setup).
var show_name := true
var show_hp := true
var show_conditions := true
## wave 10 (interact, D12): the token's fixed layer is hidden from the players (Play) — drawn semi-transparent for the
## GM like a hidden token (MapView sets it; the token is GM-only then, the TV does not draw it).
var layer_dim := false: set = set_layer_dim

var _asset := ""
var _sprite: Sprite2D
var _label: MapDrawNode
var _gm: MapDrawNode
var _shown_rot := 0.0


func _init() -> void:
	_sprite = Sprite2D.new()
	_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_sprite.use_parent_material = true
	_sprite.visible = false
	add_child(_sprite)
	_label = MapDrawNode.new()
	_label.material = MapView.unshaded_material()
	_label.draw_fn = _draw_label
	add_child(_label)
	_gm = MapDrawNode.new()
	_gm.material = MapView.unshaded_material()
	_gm.visibility_layer = 2
	_gm.draw_fn = _draw_gm
	add_child(_gm)


func setup(d: Dictionary, p_cell_px: float) -> void:
	data = d
	cell_px = p_cell_px
	position = Store.v2(d.get("pos", [0, 0]))
	var id := str(d.get("asset_id", ""))
	if id != _asset:
		_asset = id
		_sprite.texture = null
		_sprite.visible = false
		if not id.is_empty():
			MapAssets.request_texture(id, self, &"_on_texture")
	_fit_sprite()
	_sprite.rotation = deg_to_rad(get_rotation_deg())
	# the party's own tokens are always readable (never black in darkness); others are lit normally
	var k := str(d.get("kind", "pc"))
	material = MapView.unshaded_material() if (k == "pc" or k == "marker") else null
	# carried light
	var ld: Variant = d.get("light", {})
	var has_light := ld is Dictionary and not (ld as Dictionary).is_empty() and maxf(Store.f(ld.get("bright", 0.0)), Store.f(ld.get("dim", 0.0))) > 0.0
	if has_light:
		if light == null:
			light = MapLight.new()
			add_child(light)
			move_child(light, 0)
		var full: Dictionary = (ld as Dictionary).duplicate(true)
		full["id"] = "token:" + str(d.get("id", ""))
		var defaults := Model.light()
		defaults["bright"] = 0.0
		defaults["dim"] = 0.0
		light.setup(Model.fill(full, defaults), cell_px)
		light.rotation = deg_to_rad(get_rotation_deg())   # a carried cone (lantern) follows the facing
	elif light != null:
		light.queue_free()
		light = null
	_shown_rot = get_rotation_deg()
	_apply_visibility()
	queue_redraw()
	_label.queue_redraw()
	_gm.queue_redraw()


## Re-request the token image (the library asset changed).
func reload_asset() -> void:
	_asset = ""
	setup(data, cell_px)


## Facing in degrees (0 = up / north, clockwise), as stored in data.rotation.
func get_rotation_deg() -> float:
	return Store.f(data.get("rotation", 0.0))


## Visual rotation only (tweens, drags): art + facing notch, name / bars stay upright.
func show_rotation(deg: float) -> void:
	_sprite.rotation = deg_to_rad(deg)
	_shown_rot = deg
	if light != null:
		light.rotation = deg_to_rad(deg)
	queue_redraw()


## interact-fix (wave 10): live preview of a token corner-handle drag (editor + Play): the token scales by k, only the
## art mirrors (flip -1 per axis) — the name, initials and bars stay readable. show_pose(1.0, Vector2i.ONE) ends it.
func show_pose(k: float, flip: Vector2i = Vector2i.ONE) -> void:
	scale = Vector2(k, k)
	_fit_sprite()
	if flip.x < 0:
		_sprite.scale.x = -_sprite.scale.x
	if flip.y < 0:
		_sprite.scale.y = -_sprite.scale.y
	queue_redraw()


## Darkvision / self light (MapView). radius_cells <= 0 removes it.
func set_darkvision_light(radius_cells: float) -> void:
	if radius_cells <= 0.0:
		if dv_light != null:
			dv_light.queue_free()
			dv_light = null
		return
	if dv_light == null:
		dv_light = MapLight.new()
		dv_light.counts_for_vision = false
		add_child(dv_light)
		move_child(dv_light, 0)
	var d := Model.light()
	d["id"] = "darkvision:" + str(data.get("id", ""))
	d["bright"] = radius_cells * 0.6
	d["dim"] = radius_cells
	d["color"] = "#b4bccb"
	d["intensity"] = 0.55
	d["anim"] = {"type": "none", "speed": 1.0, "intensity": 0.0}
	dv_light.setup(d, cell_px)
	dv_light.set_forced_off(is_hidden())


func _on_texture(tex: Texture2D, id: String) -> void:
	if id != _asset or tex == null:
		return
	_sprite.texture = tex
	_sprite.visible = true
	_fit_sprite()
	queue_redraw()


func _fit_sprite() -> void:
	if _sprite.texture == null:
		return
	var size := _sprite.texture.get_size()
	var k := get_diameter_px() / maxf(1.0, maxf(size.x, size.y))
	# wave 10 (assets): mirrored token art (name and bars are drawn separately and stay readable)
	_sprite.scale = Vector2(-k if bool(data.get("flip_h", false)) else k, -k if bool(data.get("flip_v", false)) else k)


func get_diameter_px() -> float:
	return maxf(0.1, Store.f(data.get("size", 1.0), 1.0)) * cell_px


func get_radius_px() -> float:
	return get_diameter_px() * 0.5


func is_hidden() -> bool:
	return bool(data.get("hidden", false))


## pc / marker tokens with vision enabled reveal fog.
func is_vision_source() -> bool:
	var k := str(data.get("kind", "pc"))
	if (k != "pc" and k != "marker") or is_hidden():
		return false
	var v: Variant = data.get("vision", {})
	return v is Dictionary and bool((v as Dictionary).get("enabled", true))


## pc / marker tokens are the listeners of positional sounds.
func is_listener() -> bool:
	var k := str(data.get("kind", "pc"))
	return (k == "pc" or k == "marker") and not is_hidden()


func contains(map_pos: Vector2) -> bool:
	return map_pos.distance_to(position) <= get_radius_px()


func set_layer_dim(on: bool) -> void:
	if layer_dim != on:
		layer_dim = on
		_apply_visibility()


func set_player_visible(on: bool) -> void:
	if player_visible != on:
		player_visible = on
		_apply_visibility()


func _apply_visibility() -> void:
	var hidden := is_hidden()
	var gm_only := hidden or not player_visible
	visibility_layer = 2 if gm_only else 1
	modulate = Color(1, 1, 1, MapView.GM_HIDDEN_ALPHA) if hidden or layer_dim else Color.WHITE
	if light != null:
		light.set_forced_off(hidden)
		# a light carried by a token the players cannot see must not glow on the TV (it would
		# show where an unseen monster is and how it moves); it still counts for vision, so a
		# torch-bearer stepping into the party's line of sight in the dark becomes visible
		light.set_render_off(not hidden and not player_visible)
	if dv_light != null:
		dv_light.set_forced_off(hidden)
	_gm.queue_redraw()


func initials() -> String:
	var out := ""
	for word in str(data.get("name", "")).split(" ", false):
		out += word.substr(0, 1).to_upper()
		if out.length() >= 2:
			break
	return out if not out.is_empty() else "?"


func _ring_color() -> Color:
	return DISPOSITION_COLORS.get(str(data.get("disposition", "friendly")), DISPOSITION_COLORS["neutral"])


func _draw() -> void:
	var r := get_radius_px()
	var ring_w := maxf(2.0, r * 0.09)
	var col := Store.color(data.get("color", "#e0a84a"), Color("#e0a84a"))
	if _sprite.texture == null:
		draw_circle(Vector2.ZERO, r - ring_w * 0.5, col.darkened(0.25))
		draw_circle(Vector2.ZERO, r * 0.78, col)
		var font := ThemeDB.fallback_font
		var fs := maxi(6, int(r * 0.8))
		var text := initials()
		var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var text_col := Color(0.08, 0.08, 0.1) if col.get_luminance() > 0.45 else Color(0.96, 0.96, 0.98)
		draw_string(font, Vector2(-ts.x * 0.5, font.get_ascent(fs) - (font.get_ascent(fs) + font.get_descent(fs)) * 0.5), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, text_col)
		if str(data.get("kind", "pc")) == "marker":
			draw_arc(Vector2.ZERO, r * 0.55, 0.0, TAU, 32, Color(text_col, 0.5), maxf(1.0, r * 0.05), true)
	draw_arc(Vector2.ZERO, r - ring_w * 0.5, 0.0, TAU, 48, _ring_color(), ring_w, true)
	# facing notch
	var rot := deg_to_rad(_shown_rot)
	if absf(rot) > 0.001:
		var dir := Vector2(cos(rot - PI * 0.5), sin(rot - PI * 0.5))
		draw_line(dir * (r - ring_w * 2.0), dir * r, Color.WHITE, ring_w, true)


func _draw_label(ci: MapDrawNode) -> void:
	if not show_name:
		return
	var text := str(data.get("name", ""))
	if text.is_empty():
		return
	# players only read the names of their own characters; everything else is GM information
	var k := str(data.get("kind", "pc"))
	ci.visibility_layer = 1 if (k == "pc" or k == "marker") else 2
	var font := ThemeDB.fallback_font
	var fs := clampi(int(cell_px * 0.2), 9, 64)
	var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pos := Vector2(-ts.x * 0.5, get_radius_px() + fs * 0.25 + font.get_ascent(fs))
	var bg := Rect2(pos.x - fs * 0.35, pos.y - font.get_ascent(fs) - fs * 0.08, ts.x + fs * 0.7, ts.y + fs * 0.16)
	ci.draw_style_box(_pill(Color(0.05, 0.05, 0.07, 0.72), bg.size.y * 0.5), bg)
	ci.draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.96, 0.96, 0.98))


func _draw_gm(ci: MapDrawNode) -> void:
	var r := get_radius_px()
	var font := ThemeDB.fallback_font
	var hp_max := Store.i(data.get("hp_max", 0))
	var y := -r - cell_px * 0.1
	if show_hp and hp_max > 0:
		var hp := clampi(Store.i(data.get("hp", 0)), 0, hp_max)
		var w := maxf(cell_px * 0.7, r * 1.6)
		var h := maxf(4.0, cell_px * 0.09)
		var bar := Rect2(-w * 0.5, y - h, w, h)
		var frac := float(hp) / float(hp_max)
		var col := Color("#46a758") if frac > 0.5 else (Color("#f5a524") if frac > 0.25 else Color("#e5484d"))
		ci.draw_style_box(_pill(Color(0.05, 0.05, 0.07, 0.85), h * 0.5), bar.grow(h * 0.18))
		if frac > 0.0:
			ci.draw_style_box(_pill(col, h * 0.5), Rect2(bar.position, Vector2(maxf(h, w * frac), h)))
		y -= h + cell_px * 0.06
	var conds: Variant = data.get("conditions", [])
	if show_conditions and conds is Array and not (conds as Array).is_empty():
		var fs := clampi(int(cell_px * 0.15), 8, 48)
		var labels: Array[String] = []
		for c in conds:
			labels.append(str(c).substr(0, 3).to_upper())
			if labels.size() >= 4:
				break
		if (conds as Array).size() > 4:
			labels.append("+%d" % ((conds as Array).size() - 4))
		var widths: Array[float] = []
		var total := 0.0
		var gap := fs * 0.3
		for l in labels:
			var tw := font.get_string_size(l, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + fs * 0.7
			widths.append(tw)
			total += tw + gap
		total -= gap
		var x := -total * 0.5
		var ph := fs * 1.35
		for i in labels.size():
			var pill := Rect2(x, y - ph, widths[i], ph)
			ci.draw_style_box(_pill(Color("#7c3aed"), ph * 0.5), pill)
			ci.draw_string(font, Vector2(x + fs * 0.35, y - ph * 0.5 + font.get_ascent(fs) - (font.get_ascent(fs) + font.get_descent(fs)) * 0.5), labels[i], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
			x += widths[i] + gap
	if is_hidden():
		var icon := UI.icon("eye-off", 16.0)
		if icon != null:
			var s := maxf(12.0, cell_px * 0.3)
			ci.draw_texture_rect(icon, Rect2(Vector2(r * 0.55, -r * 0.95) - Vector2(s, s) * 0.5, Vector2(s, s)), false)
	elif not player_visible:
		ci.draw_arc(Vector2.ZERO, r + maxf(2.0, r * 0.08), 0.0, TAU, 40, Color(0.6, 0.75, 1.0, 0.55), maxf(1.5, r * 0.05), true)
	# carried light that is not rendered for the players: show its reach to the GM only
	if light != null and light.is_render_off():
		var lr := light.get_radius_px()
		var lc := Store.color(light.data.get("color", "#ffb561"), Color("#ffb561"))
		ci.draw_circle(Vector2.ZERO, lr, Color(lc, 0.06))
		ci.draw_arc(Vector2.ZERO, lr, 0.0, TAU, 64, Color(lc, 0.45), maxf(1.5, cell_px * 0.025), true)


static func _pill(col: Color, radius: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(int(radius))
	sb.anti_aliasing = true
	return sb
