class_name HpMotion
extends RefCounted
## How hit point bars move: a bar does not jump to its new value, it glides there; the part that was lost stays bright
## for a moment. The state of a bar is a small record {from, to, at} and everything else follows from the clock, so a
## list that is rebuilt in the middle of a movement simply goes on, and every place that shows the same figure (turn
## strip, fight list, sheet) moves in step (ledger by id).
##
## Users: MapToken (one record per token), FigureFace.Hp and glide() (the ledger).

const GLIDE := 0.45                          # s until the bar has arrived
const TRAIL_WAIT := 0.3                      # s the lost part stays as it is
const TRAIL := 0.55                          # s until it is gone
const LEDGER_MAX := 400

## Settings -> Play -> Hits and conditions. Everything the GM sees and everything the players' display shows is a switch
## of its own: key -> standard.
const GM_BAR := "fx_gm_bar"
const GM_TRAIL := "fx_gm_trail"
const GM_NUMBER := "fx_gm_number"
const GM_FLASH := "fx_gm_flash"
const GM_CONDITIONS := "fx_gm_conditions"
const TV_CONDITIONS := "fx_tv_conditions"
const TV_FLASH := "fx_tv_flash"
const TV_NUMBER := "fx_tv_number"
const TV_BARS := "fx_tv_bars"
const STANDARD := {
	GM_BAR: true, GM_TRAIL: true, GM_NUMBER: true, GM_FLASH: true, GM_CONDITIONS: true,
	TV_CONDITIONS: true, TV_FLASH: true, TV_NUMBER: false, TV_BARS: false,
}

## Tests: the clock in seconds (< 0 = the real one) and movement without a window.
static var clock := -1.0
static var headless := false

static var _ledger := {}                     # id -> record


static func on(key: String) -> bool:
	return bool(App.get_setting(key, STANDARD[key]))


static func now() -> float:
	return clock if clock >= 0.0 else Time.get_ticks_msec() / 1000.0


## Things may move at all (never without a window, except in tests).
static func alive() -> bool:
	return headless or not App.is_headless()


static func part_of(hp: int, hp_max: int) -> float:
	return clampf(float(hp) / float(hp_max), 0.0, 1.0) if hp_max > 0 else 0.0


## A record that rests at `part`.
static func rest(part: float) -> Dictionary:
	return {"from": part, "to": part, "at": -100.0}


## The record after the value became `part`: it starts where the bar is right now.
static func moved(rec: Dictionary, part: float, smooth: bool = true) -> Dictionary:
	if rec.is_empty() or not smooth:
		return rest(part)
	if is_equal_approx(float(rec["to"]), part):
		return rec
	return {"from": shown(rec), "to": part, "at": now()}


## Where the bar stands now.
static func shown(rec: Dictionary) -> float:
	var t := clampf((now() - float(rec["at"])) / GLIDE, 0.0, 1.0)
	return lerpf(float(rec["from"]), float(rec["to"]), 1.0 - pow(1.0 - t, 3.0))


## The end of the bright part behind the bar: what was lost, or (healing) what is about to be filled.
static func trail(rec: Dictionary) -> float:
	var a := float(rec["from"])
	var b := float(rec["to"])
	if b >= a:
		return b
	var t := clampf((now() - float(rec["at"]) - TRAIL_WAIT) / TRAIL, 0.0, 1.0)
	return maxf(shown(rec), lerpf(a, b, t * t * (3.0 - 2.0 * t)))


## Still moving (or its bright part is).
static func busy(rec: Dictionary) -> bool:
	return not rec.is_empty() and now() - float(rec["at"]) < TRAIL_WAIT + TRAIL and not is_equal_approx(float(rec["from"]), float(rec["to"]))


## The record of the ledger for a figure that has `part` of its hit points now; "" = a bar without a memory.
static func follow(id: String, part: float) -> Dictionary:
	if id.is_empty() or not alive() or not on(GM_BAR):
		_ledger.erase(id)
		return rest(part)
	if _ledger.size() > LEDGER_MAX and not _ledger.has(id):
		_ledger.clear()
	var rec := moved(_ledger.get(id, {}), part)
	_ledger[id] = rec
	if busy(rec):
		App.keep_smooth(TRAIL_WAIT + TRAIL)
	return rec


static func forget() -> void:
	_ledger.clear()
	_texts.clear()


static var _texts := {}                      # id -> {text, at}

## A text of a list that is rebuilt all the time (the conditions of a figure): it fades in when it is another one than
## before, and only then.
static func appear(c: Control, id: String, text: String) -> void:
	var was: Dictionary = _texts.get(id, {})
	if _texts.size() > LEDGER_MAX:
		_texts.clear()
	if str(was.get("text", "")) != text:
		was = {"text": text, "at": now()}
		_texts[id] = was
	var t := (now() - float(was["at"])) / GLIDE
	if t >= 1.0 or not alive() or not on(GM_CONDITIONS):
		return
	var a := c.modulate.a
	c.modulate.a = a * t
	c.ready.connect(func() -> void: c.create_tween().tween_property(c, "modulate:a", a, GLIDE * (1.0 - t)).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT))
	App.keep_smooth(GLIDE)


## Draw a bar of the height of `box` with its bright part; `color` = the filled part. radius < 0 = half the height.
static func draw(ci: CanvasItem, box: Rect2, rec: Dictionary, color: Color, back: Color, with_trail: bool, radius: float = -1.0) -> void:
	var r := box.size.y * 0.5 if radius < 0.0 else radius
	ci.draw_style_box(_box(back, r), box)
	var a := shown(rec)
	if with_trail and busy(rec):
		var t := trail(rec)
		if t > a + 0.002:
			var losing := float(rec["to"]) < float(rec["from"])
			_fill(ci, box, t, Color(1.0, 0.93, 0.78, 0.9) if losing else Color(color.lightened(0.45), 0.5), r)
	_fill(ci, box, a, color, r)


static func _fill(ci: CanvasItem, box: Rect2, part: float, color: Color, r: float) -> void:
	if part > 0.0:
		ci.draw_style_box(_box(color, r), Rect2(box.position, Vector2(maxf(minf(r * 2.0, box.size.x), box.size.x * part), box.size.y)))


static var _boxes := {}

static func _box(color: Color, r: float) -> StyleBoxFlat:
	var key := "%s|%d" % [color.to_html(), int(r)]
	if _boxes.has(key):
		return _boxes[key]
	if _boxes.size() > 60:
		_boxes.clear()
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(int(r))
	sb.anti_aliasing = true
	_boxes[key] = sb
	return sb


## A ProgressBar (0 … 1) glides to `part` in step with the other bars of `id`.
static func glide(bar: Range, id: String, part: float) -> void:
	var rec := follow(id, part)
	bar.value = shown(rec)
	if not busy(rec):
		return
	var tw := bar.create_tween()
	tw.tween_method(func(_t: float) -> void: bar.value = shown(rec), 0.0, 1.0, GLIDE)
	tw.tween_callback(func() -> void: bar.value = part)
