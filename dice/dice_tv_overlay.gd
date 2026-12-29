class_name DiceTvOverlay
extends Control
## Player-display overlay for public rolls: a short, cheap 2D dice animation (dice tumble in and settle,
## ~0.9 s), then the result card (label, dice, total) for a few seconds, then a fade.
## Self-contained: add it full-rect on top of the player window's stage — it listens to
## DiceHub.tv_requested by itself. Sizes are relative to a 1080p reference (like PlayWindow.k()).
##
##   var dice_fx := DiceTvOverlay.new()
##   stage.add_child(dice_fx)            # the host sizes it (PlayWindow._layer / UI.full_rect); mouse IGNORE
##   dice_fx.show_result(result)         # optional manual call (tests / previews)
##
## Only animates while rolling / fading (App.set_continuous), static while the result is held.
##
## Covered stage (dicegap, wave 8): while the host shows something opaque above the overlay (Play: blackout,
## "Ready" screen, calibration, a blind level peek) a roll is NOT animated (no continuous redraw behind an
## opaque layer) and DiceHub reports it as not shown, so the GM can reveal it later. Two ways to know:
##   * the host calls set_blocked(true / false) (play/ may do this in set_blackout / set_ready_screen /
##     set_calibration — optional), and
##   * the overlay asks the Play autoload itself when it sits inside Play.window (tv.blackout, tv.ready,
##     is_calibration_screen(), PlayLevels.is_blind()) — works without any change in play/.
## is_covered() combines both; DiceHub.tv_visible() is true when at least one uncovered overlay listens.
## Save groups (DiceTray.roll_saves, kind "saves") are drawn as one d20 per target with name, total and verdict.

const ROLL_T := 0.9
const HOLD_T := 4.5
const FADE_T := 0.45
const MAX_SHOWN := 10
## Height of the card when the dice themselves lie above it (1080p px).
const THROWN_H := 216.0

const _LEVELS := "res://play/play_levels.gd"

var auto_connect := true
## Set by the host while an opaque layer covers the stage (see the header). set_blocked() also clears a roll.
var blocked := false
## Room kept free at the lower edge (the players' codes lie there while they are shown).
var bottom_inset := 0.0

var _res: Dictionary = {}
var _dice: Array[Dictionary] = []       # {sides, value, kept, crit, fumble, from, to, rot0, flick}
var _more := 0
var _t := 0.0
var _phase := ""                        # "" | "throw" | "roll" | "hold" | "alone" | "fade"
var _alpha := 1.0
var _hold_id := 0
var _rng := RandomNumberGenerator.new()
var _on_map := false                     # they lie over the GM's map
var _going := false                      # the dice go now
var _alone := false                      # the card has gone, the dice stay until the GM's picture says so
var _pic := TextureRect.new()            # dice an extension throws (DiceThrow): the GM's picture, seen here too


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)
	_rng.randomize()
	_pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_pic.material = DiceStage.premult()
	_pic.visible = false
	add_child(_pic)


func _ready() -> void:
	set_process(is_showing())      # Godot switches a node with _process on here, whatever _init said
	if auto_connect:
		var h := DiceHub.get_hub()
		if not h.tv_requested.is_connected(show_result):
			h.tv_requested.connect(show_result)
		DiceThrow.bus().started.connect(show_throw)
		DiceThrow.bus().finished.connect(_after_throw)
		DiceThrow.bus().leaving.connect(_on_leaving)


## A public roll whose dice are thrown now: they roll here at the same time, the card with the result follows.
func show_throw(job: Dictionary) -> void:
	if not bool(job.get("public", false)) or is_covered() or str(job.get("place", "")) == "off":
		if not _res.is_empty() and _pic.visible:
			clear()                       # the picture now shows a roll the players do not see
		return
	var src := DiceThrow.source()
	if src == null:
		return
	clear()
	_res = {}
	_phase = "throw"
	_alpha = 1.0
	_pic.texture = src.call("texture")
	_on_map = str(job["place"]) == "map"
	_pic.material = _soft_edges(_pic.texture) if str(job["place"]) == "tray" and DiceThrow.has_panel() else DiceStage.premult()
	_pic.modulate.a = 1.0
	_pic.visible = true
	_place_pic()
	set_process(true)
	App.set_continuous(_key(), true)


## Dice in the room of an extension: a dark patch behind them that fades out over the map instead of ending in a hard edge.
static func _soft_edges(t: Texture2D) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = Shader.new()
	m.shader.code = """shader_type canvas_item;
render_mode blend_premul_alpha, unshaded;
uniform vec4 part = vec4(0.0, 0.0, 1.0, 1.0);
void fragment() {
	vec2 p = (UV - part.xy) / part.zw;
	vec2 e = min(p, 1.0 - p) / vec2(0.08, 0.08);
	vec4 c = texture(TEXTURE, UV);
	c.a += (1.0 - c.a) * 0.72 * smoothstep(1.0, 0.25, length((p - 0.5) * 2.0));      // a dark patch, so that they stand out from the map
	COLOR = c * COLOR.a * smoothstep(0.0, 1.0, clamp(e.x, 0.0, 1.0) * clamp(e.y, 0.0, 1.0));
}"""
	if t is AtlasTexture and (t as AtlasTexture).atlas != null:      # there UV counts over the whole picture
		var all := (t as AtlasTexture).atlas.get_size()
		var r := (t as AtlasTexture).region
		m.set_shader_parameter("part", Vector4(r.position.x / all.x, r.position.y / all.y, r.size.x / all.x, r.size.y / all.y))
	return m


## The roll was not shown after all (no result for the players).
func _after_throw(_job: Dictionary, _r: Dictionary) -> void:
	if _phase == "throw":
		clear()


## Above the card, so that it never covers a die.
func _place_pic() -> void:
	_pic.position = Vector2.ZERO
	_pic.size = Vector2(size.x, maxf(64.0, size.y - bottom_inset - (THROWN_H + 48.0 + 70.0) * k()))



## Make sure a player window shows dice: reuses an overlay that is already inside it (e.g. one play/ adds
## itself), else adds one full-rect on the window's rotating stage (PlayWindow._stage; any other Window:
## the window itself). Returns the overlay.
static func host_in(win: Window) -> DiceTvOverlay:
	# dicegap (wave 8): PlayWindow hosts its own overlay in the public var `dice` (below Ready / blackout /
	# calibration) — use it first, never reach into private members when the public one exists
	var own: Variant = win.get("dice")
	if own is DiceTvOverlay and is_instance_valid(own):
		return own
	for c in win.find_children("*", "Control", true, false):
		if c is DiceTvOverlay:
			return c
	var ov := DiceTvOverlay.new()
	ov.name = "DiceTvOverlay"
	var stage: Variant = win.get("_stage")
	var parent: Node = stage if stage is Control else win
	parent.add_child(ov)
	ov.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return ov


func _exit_tree() -> void:
	var h := DiceHub.get_hub()
	if h.tv_requested.is_connected(show_result):
		h.tv_requested.disconnect(show_result)
	var play := _play()
	if play != null and play.is_connected("tv_changed", _on_play_tv_changed):
		play.disconnect("tv_changed", _on_play_tv_changed)
	App.set_continuous(_key(), false)
	if DiceThrow.bus().started.is_connected(show_throw):
		DiceThrow.bus().started.disconnect(show_throw)
		DiceThrow.bus().finished.disconnect(_after_throw)
		DiceThrow.bus().leaving.disconnect(_on_leaving)


func _enter_tree() -> void:
	var play := _play()
	if play != null and play.has_signal("tv_changed") and not play.is_connected("tv_changed", _on_play_tv_changed):
		play.connect("tv_changed", _on_play_tv_changed)


## The host covers the stage (true) or uncovers it (false). Covering clears a running roll at once.
func set_blocked(on: bool) -> void:
	blocked = on
	if on:
		clear()


## True while the roll would be invisible: blocked by the host, or (inside Play.window) blackout,
## "Ready" screen, calibration screen or a blind level peek.
func is_covered() -> bool:
	return blocked or _play_covers()


func _play() -> Node:
	return get_node_or_null("/root/Play") if is_inside_tree() else null


func _play_covers() -> bool:
	var play := _play()
	if play == null:
		return false
	var win: Variant = play.get("window")
	if not (win is Window) or not is_instance_valid(win) or not (win as Window).is_ancestor_of(self):
		return false
	var tv: Variant = play.get("tv")
	if tv is Dictionary and (bool((tv as Dictionary).get("blackout", false)) or bool((tv as Dictionary).get("ready", false))):
		return true
	if play.has_method("is_calibration_screen") and bool(play.call("is_calibration_screen")):
		return true
	var lv: Variant = load(_LEVELS) if ResourceLoader.exists(_LEVELS) else null
	if lv is GDScript:
		for m: Dictionary in (lv as GDScript).get_script_method_list():
			if str(m.get("name", "")) == "is_blind":
				return bool((lv as GDScript).call("is_blind"))
	return false


func _on_play_tv_changed() -> void:
	if is_showing() and is_covered():
		clear()


func _key() -> String:
	return "dice_tv_%d" % get_instance_id()


func k() -> float:
	return maxf(0.25, minf(size.x / 1920.0, size.y / 1080.0))


func is_showing() -> bool:
	return not _phase.is_empty()


## Show a roll (restarts the animation if one is running). Invalid results are ignored.
func show_result(res: Dictionary) -> void:
	if not bool(res.get("ok", false)):
		return
	if is_covered():
		return            # nobody could see it: no animation behind an opaque layer (DiceHub marks it unshown)
	_res = res
	_dice.clear()
	_more = 0
	if _pic.visible and DiceThrow.on_table(res):
		_place_pic()
		_alpha = 1.0
		_hold_id += 1
		_enter_hold()
		return
	_pic.visible = false
	if str(res.get("kind", "")) == "saves":
		for sv: Variant in res.get("saves", []):
			if not (sv is Dictionary):
				continue
			if _dice.size() >= MAX_SHOWN:
				_more += 1
				continue
			_dice.append({"sides": 20, "value": int(sv.get("roll", 0)), "kept": true, "crit": false, "fumble": false,
				"name": str(sv.get("name", "")), "stotal": int(sv.get("total", 0)), "ok": bool(sv.get("success", false)),
				"auto": bool(sv.get("auto_fail", false)),
				"from": Vector2(_rng.randf_range(-0.9, -0.4), _rng.randf_range(0.6, 1.4)),
				"rot0": _rng.randf_range(-7.0, 7.0), "flick": _rng.randi()})
	for t: Dictionary in res.get("terms", []):
		if t["kind"] != "dice":
			continue
		for d: Dictionary in t["dice"]:
			if bool(d.get("rerolled", false)):
				continue
			if _dice.size() >= MAX_SHOWN:
				_more += 1
				continue
			var sides := int(t["sides"])
			_dice.append({"sides": sides, "value": int(d["value"]), "kept": bool(d["kept"]),
				"crit": bool(d.get("crit", false)), "fumble": bool(d.get("fumble", false)),   # engine flags (cs / cf ranges)
				"pick": DiceThrow.mark_of(t, d) == "kept",
				"from": Vector2(_rng.randf_range(-0.9, -0.4), _rng.randf_range(0.6, 1.4)),
				"rot0": _rng.randf_range(-7.0, 7.0), "flick": _rng.randi()})
	_t = 0.0
	_alpha = 1.0
	_hold_id += 1
	_phase = "roll" if not _dice.is_empty() else "hold"
	visible = true
	if _phase == "roll" and not App.is_headless():
		set_process(true)
		App.set_continuous(_key(), true)
	else:
		_phase = "roll"
		_t = ROLL_T
		_enter_hold()
	queue_redraw()


func _process(delta: float) -> void:
	_t += delta
	match _phase:
		"roll":
			if _t >= ROLL_T:
				_t = ROLL_T
				_enter_hold()
		"fade":
			_alpha = clampf(1.0 - (_t / FADE_T), 0.0, 1.0)
			if not _alone or _going:
				_pic.modulate.a = _alpha
			if _alpha <= 0.0 and _alone and not _going:
				_phase = "alone"
				set_process(false)
				App.set_continuous(_key(), false)
			elif _alpha <= 0.0:
				_phase = ""
				_pic.visible = false
				_pic.texture = null
				set_process(false)
				App.set_continuous(_key(), false)
	queue_redraw()


func _enter_hold() -> void:
	_phase = "hold"
	_alone = false
	_going = false
	set_process(false)
	App.set_continuous(_key(), false)
	queue_redraw()
	if not is_inside_tree():
		return
	# dice over the map: the GM's picture says when they go (_on_leaving). When that takes longer than the card stays, it goes alone;
	# else the longer time here is only for the case that nothing is said
	var stay := DiceStage.stay()
	_alone = _pic.visible and _on_map and (stay < 0.0 or stay > HOLD_T + 1.0)
	_fade_after(HOLD_T if _alone or not (_pic.visible and _on_map) else stay + 1.0)


func _fade_after(sec: float) -> void:
	var id := _hold_id
	get_tree().create_timer(sec).timeout.connect(func() -> void:
		if id != _hold_id or not _phase in ["hold", "alone"] or not is_inside_tree():
			return
		_phase = "fade"
		_t = 0.0
		set_process(true)
		App.set_continuous(_key(), true))


## The dice over the map go away: the players see it to the end, then the card fades.
func _on_leaving(sec: float) -> void:
	if (_phase in ["hold", "alone"] or (_phase == "fade" and _alone)) and _pic.visible and _on_map and not _going:
		_hold_id += 1
		_going = true
		if _phase == "fade":
			_phase = "alone"
			set_process(false)
			App.set_continuous(_key(), false)
		_alone = _phase == "alone"
		queue_redraw()
		_fade_after(maxf(0.0, sec - FADE_T))


## Hide immediately (e.g. when the scene changes).
func clear() -> void:
	_hold_id += 1
	_phase = ""
	_pic.visible = false
	_pic.texture = null
	set_process(false)
	App.set_continuous(_key(), false)
	queue_redraw()

# ================================================================ drawing

func _font() -> Font:
	var f := get_theme_default_font()
	return f if f != null else ThemeDB.fallback_font


func _draw() -> void:
	if _phase.is_empty() or _phase in ["throw", "alone"] or _res.is_empty() or (_alone and _going):
		return
	var kk := k()
	var f := _font()
	var a := _alpha
	var settle := clampf(_t / ROLL_T, 0.0, 1.0) if _phase == "roll" else 1.0
	var eased := 1.0 - pow(1.0 - settle, 3.0)
	var die_px := 104.0 * kk
	var saves_kind := str(_res.get("kind", "")) == "saves"
	var gap := (46.0 if saves_kind else 22.0) * kk      # save groups: room for the names under the dice
	var n := _dice.size()
	var row_w := n * die_px + maxf(0.0, n - 1) * gap
	var title_pre := _title_text()
	var title_w := f.get_string_size(title_pre, HORIZONTAL_ALIGNMENT_LEFT, -1, int(34 * kk)).x + 90.0 * kk
	var card_w := clampf(maxf(maxf(row_w + 120.0 * kk, 760.0 * kk), title_w), 0.0, size.x - 80.0 * kk)
	var has_sub := bool(_res.get("crit", false)) or bool(_res.get("fumble", false)) or int(_res.get("target", -1)) >= 0 \
		or int(_res.get("versus", -1)) >= 0
	var saves := str(_res.get("kind", "")) == "saves"
	# dicegap (wave 8): more room under the sub-line (it sat close to the card's bottom border on small windows)
	var card_h := (384.0 if has_sub else 330.0) * kk
	if saves:
		has_sub = false
		card_h = 340.0 * kk
	var thrown := _pic.visible
	if thrown:
		card_h = (THROWN_H + (48.0 if has_sub else 0.0)) * kk
		card_w = clampf(maxf(560.0 * kk, title_w), 0.0, size.x - 80.0 * kk)
	var card := Rect2(Vector2((size.x - card_w) * 0.5, maxf(20.0 * kk, size.y - bottom_inset - card_h - 70.0 * kk)), Vector2(card_w, card_h))
	var crit := bool(_res.get("crit", false))
	var fumble := bool(_res.get("fumble", false))
	var edge := Color("#46a758") if crit else (Color("#e5484d") if fumble else AppTheme.ACCENT)
	# card (fades in with the roll)
	var ca := a * clampf(settle * 2.0, 0.0, 1.0) if _phase == "roll" else a
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.075, 0.09, 0.9 * ca)
	sb.set_corner_radius_all(int(22 * kk))
	sb.border_color = Color(edge, 0.9 * ca)
	sb.set_border_width_all(maxi(1, int(3 * kk)))
	sb.shadow_color = Color(0, 0, 0, 0.5 * ca)
	sb.shadow_size = int(24 * kk)
	if AppDesign.has("popup"):
		var drawn := AppDesign.box("popup", "", null, {"line": "#" + edge.to_html(false)} if crit or fumble else {}, maxf(0.5, snappedf(kk * 1.8, 0.1)))
		drawn.modulate_color.a = 0.95 * ca
		draw_style_box(drawn, card)
	else:
		draw_style_box(sb, card)
	# title
	var title := title_pre
	var tfs := int(34 * kk)
	_text_center(f, title, Vector2(card.get_center().x, card.position.y + 56 * kk), tfs, Color(edge, ca), card_w - 60 * kk)
	# dice
	var row_y := card.position.y + 92 * kk
	var x0 := card.get_center().x - row_w * 0.5
	for i in n:
		var d: Dictionary = _dice[i]
		var to := Vector2(x0 + i * (die_px + gap) + die_px * 0.5, row_y + die_px * 0.5)
		var from := to + Vector2(d["from"]) * Vector2(size.x * 0.5, size.y * 0.35)
		# each die lands a little later than the previous one
		var local := clampf(eased * (1.0 + 0.06 * (n - 1)) - i * 0.06, 0.0, 1.0)
		var pos := from.lerp(to, local)
		pos.y -= sin(local * PI) * 60.0 * kk * (1.0 - local)
		var rot := float(d["rot0"]) * (1.0 - local)
		var rolling := _phase == "roll" and local < 0.98
		var face := int(d["value"])
		if rolling:
			face = _flicker(d, int(_t * 18.0))
		_draw_die(f, pos, die_px, rot, int(d["sides"]), face, d, a, rolling)
	if _more > 0:
		_text_center(f, "+%d" % _more, Vector2(x0 + row_w + 50 * kk, row_y + die_px * 0.6), int(34 * kk), Color(1, 1, 1, 0.7 * a), 120 * kk)
	if saves:
		_draw_save_rows(f, x0, row_y + die_px, die_px, gap, settle, a)
		return
	# total
	if _phase != "roll" or settle > 0.92:
		var total_a := a if _phase != "roll" else clampf((settle - 0.92) / 0.08, 0.0, 1.0) * a
		var total := str(int(_res.get("total", 0)))
		var big := int(110 * kk)
		_text_center(f, total, Vector2(card.get_center().x, card.end.y - (104.0 if has_sub else 62.0) * kk), big, Color(Color("#f1efe9"), total_a), card_w)
		var sub := sub_text()
		if not sub.is_empty():
			_text_center(f, sub, Vector2(card.get_center().x, card.end.y - 32 * kk), int(28 * kk), Color(edge, total_a), card_w)


## The line under the total: crit / fumble worded from the rolled face ("Critical (natural 19)!" for a cs range,
## dicegap-fix), else the DC verdict, else "vs DC n" for a raw save roll. "" = no sub-line.
func sub_text() -> String:
	if bool(_res.get("crit", false)) or bool(_res.get("fumble", false)):
		return DiceEngine.crit_text(_res)
	if int(_res.get("target", -1)) >= 0:
		return (tr("DC %d: success") if _res["success"] else tr("DC %d: failure")) % int(_res["target"])
	if int(_res.get("versus", -1)) >= 0:
		return tr("vs DC %d") % int(_res["versus"])     # save link: no verdict without the saver's bonus
	return ""


## Save group: under each d20 the saver's name and "total ✓ / ✗" (green / red), shown once the dice settled.
func _draw_save_rows(f: Font, x0: float, y: float, die_px: float, gap: float, settle: float, a: float) -> void:
	if _phase == "roll" and settle <= 0.92:
		return
	var kk := k()
	var ta := a if _phase != "roll" else clampf((settle - 0.92) / 0.08, 0.0, 1.0) * a
	for i in _dice.size():
		var d: Dictionary = _dice[i]
		var cx := x0 + i * (die_px + gap) + die_px * 0.5
		_text_center(f, str(d.get("name", "")), Vector2(cx, y + 34 * kk), int(22 * kk), Color(0.86, 0.85, 0.82, ta), die_px + gap * 0.8)
		var good := bool(d.get("ok", false))
		var col := Color(Color("#46a758") if good else Color("#e5484d"), ta)
		var txt := tr("fails") if bool(d.get("auto", false)) else str(int(d.get("stotal", 0)))
		var fs := int(34 * kk)
		var tw := f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var mark := 22.0 * kk
		var left := cx - (tw + 10 * kk + mark) * 0.5
		var base_y := y + 76 * kk
		draw_string(f, Vector2(left, base_y + f.get_ascent(fs) * 0.35), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
		# drawn check / cross (no font glyph needed)
		var o := Vector2(left + tw + 10 * kk, base_y - mark * 0.5)
		var w := maxf(2.0, 4.0 * kk)
		if good:
			draw_polyline(PackedVector2Array([o + Vector2(0, mark * 0.55), o + Vector2(mark * 0.38, mark * 0.92), o + Vector2(mark, mark * 0.08)]), col, w, true)
		else:
			draw_line(o + Vector2(mark * 0.1, mark * 0.1), o + Vector2(mark * 0.9, mark * 0.9), col, w, true)
			draw_line(o + Vector2(mark * 0.9, mark * 0.1), o + Vector2(mark * 0.1, mark * 0.9), col, w, true)


func _title_text() -> String:
	var title := str(_res.get("label", ""))
	var who := str(_res.get("who", ""))
	if title.is_empty():
		title = str(_res.get("notation", ""))
	if not who.is_empty():
		title = "%s · %s" % [who, title]
	return title


## text shortened with "…" so it fits max_w (dicegap, wave 8: names / titles were cut mid-letter).
static func fit_text(f: Font, text: String, fs: int, max_w: float) -> String:
	if max_w <= 0.0 or f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= max_w:
		return text
	var t := text
	while t.length() > 1 and f.get_string_size(t + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > max_w:
		t = t.substr(0, t.length() - 1)
	return t.strip_edges() + "…"


func _flicker(d: Dictionary, step: int) -> int:
	var sides := int(d["sides"])
	var h := hash([int(d["flick"]), step])
	if sides == 0:
		return posmod(h, 3) - 1
	return posmod(h, maxi(1, sides)) + 1


func _text_center(f: Font, text: String, center: Vector2, fs: int, col: Color, max_w: float) -> void:
	text = fit_text(f, text, fs, max_w)
	var w := minf(f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x, max_w)
	draw_string(f, Vector2(center.x - w * 0.5, center.y + f.get_ascent(fs) * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, max_w, fs, col, TextServer.JUSTIFICATION_NONE)


## Die outline by number of sides (d4 triangle, d6 square, d8 diamond, d10/d100 kite, d12 pentagon,
## d20 hexagon with inner triangle, others / Fudge a rounded square).
static func die_shape(sides: int, r: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	match sides:
		4:
			for i in 3:
				pts.append(Vector2.from_angle(-PI / 2 + i * TAU / 3) * r * 1.15)
		8:
			pts = PackedVector2Array([Vector2(0, -r * 1.1), Vector2(r * 0.85, 0), Vector2(0, r * 1.1), Vector2(-r * 0.85, 0)])
		10, 100:
			pts = PackedVector2Array([Vector2(0, -r * 1.05), Vector2(r * 0.95, -r * 0.1), Vector2(0, r * 1.0), Vector2(-r * 0.95, -r * 0.1)])
		12:
			for i in 5:
				pts.append(Vector2.from_angle(-PI / 2 + i * TAU / 5) * r * 1.05)
		20:
			for i in 6:
				pts.append(Vector2.from_angle(-PI / 2 + i * TAU / 6) * r * 1.05)
		_:
			var q := r * 0.86
			pts = PackedVector2Array([Vector2(-q, -q), Vector2(q, -q), Vector2(q, q), Vector2(-q, q)])
	return pts


func _draw_die(f: Font, pos: Vector2, px: float, rot: float, sides: int, face: int, d: Dictionary, a: float, rolling: bool) -> void:
	var r := px * 0.5
	var kept := bool(d["kept"]) or rolling
	var aa := a * (1.0 if kept else 0.38)
	var fill := Color("#f1efe9")
	var ink := Color("#1c1407")
	var line := Color("#8a6a33")
	if not rolling and bool(d["crit"]):
		fill = Color("#46a758")
		ink = Color.WHITE
		line = Color("#2f7a3d")
	elif not rolling and bool(d["fumble"]):
		fill = Color("#e5484d")
		ink = Color.WHITE
		line = Color("#9c2b2f")
	var xf := Transform2D(rot, pos)
	draw_set_transform_matrix(xf)
	var shape := die_shape(sides, r)
	draw_colored_polygon(shape, Color(fill, aa))
	var closed := shape.duplicate()
	closed.append(shape[0])
	draw_polyline(closed, Color(line, aa), maxf(1.0, px * 0.04), true)
	if not rolling and bool(d.get("pick", false)):       # the die that counts (advantage, 4d6kh3)
		var ring := die_shape(sides, r * 1.16)
		ring.append(ring[0])
		draw_polyline(ring, Color(AppTheme.ACCENT, aa), maxf(2.0, px * 0.06), true)
	var txt := DiceEngine._face(face, sides)
	var fs := int(px * (0.36 if txt.length() >= 3 else 0.42))
	var w := f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var y := f.get_ascent(fs) * 0.36 + (r * 0.12 if sides == 4 else 0.0)
	draw_string(f, Vector2(-w * 0.5, y), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(ink, aa))
	if not kept:
		draw_line(Vector2(-r * 0.7, r * 0.7), Vector2(r * 0.7, -r * 0.7), Color(Color("#e5484d"), aa * 1.6), maxf(1.0, px * 0.05), true)
	draw_set_transform_matrix(Transform2D.IDENTITY)
