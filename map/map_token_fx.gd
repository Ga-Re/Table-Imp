class_name MapTokenFx
extends Node2D
## What a token shows for a moment when something happened to it: a short flash, the number that rises, condition
## symbols that pop up, vanish or make room. Built by MapToken at the first such moment (most tokens never need one);
## the movement of the hit point bar itself is a record of HpMotion the token keeps.
##
## GM and players' display each have their own switches (HpMotion.GM_* / TV_*), so what differs is drawn by two nodes on
## two visibility layers. Everything follows from the time something began: step() only redraws until the last one ends.

const HIT := Color("#ff4d4f")
const HEAL := Color("#53d88f")
const TEMP := Color("#7cb8ff")
const FLASH := 0.6
const RISE := 1.25
const POP := 0.42
const GONE := 0.3
const SLIDE := 0.25
const NUMBER_Z := 60                        # above the figures beside it

var token: MapToken

var _until := 0.0
var _flash_at := -100.0
var _flash_color := HIT
var _numbers: Array[Dictionary] = []         # {text, color, at, x}
var _marks: Array[Dictionary] = []           # condition pictures in motion {node, twin, kind, at, pos, from, scale, alpha}
var _pills := {}                             # condition key -> {at, gone}
var _flash := {}                             # layer -> MapDrawNode
var _number := {}


func _init(t: MapToken) -> void:
	token = t
	name = "Fx"
	set_process(false)


# ================================================================ hit points

## The figure lost (change < 0) or got back hit points; temp = temporary ones were given.
func struck(change: int, temp: bool = false) -> void:
	var color := HIT if change < 0 else (TEMP if temp else HEAL)
	var own := is_own(token.data)
	var flash_gm := HpMotion.on(HpMotion.GM_FLASH)
	var flash_tv := HpMotion.on(HpMotion.TV_FLASH)
	if flash_gm or flash_tv:
		_flash_at = HpMotion.now()
		_flash_color = color
		_layers(_flash, flash_gm, flash_tv, _draw_flash, 0)
		_run(FLASH)
	var num_gm := HpMotion.on(HpMotion.GM_NUMBER)
	var num_tv := HpMotion.on(HpMotion.TV_NUMBER) and own
	if num_gm or num_tv:
		var at := HpMotion.now()
		_numbers = _numbers.filter(func(n: Dictionary) -> bool: return at - float(n["at"]) < RISE)
		var side := 0
		for n in _numbers:
			if at - float(n["at"]) < 0.35:
				side += 1
		_numbers.append({"text": ("+%d" if change > 0 else "−%d") % absi(change), "color": color.lightened(0.15), "at": at, "x": side})
		_layers(_number, num_gm, num_tv, _draw_numbers, NUMBER_Z)
		_run(RISE)


## Figures of the players: only their hit points are ever shown on the display.
static func is_own(d: Dictionary) -> bool:
	return str(d.get("kind", "pc")) == "pc" or not str(d.get("character_id", "")).is_empty()


## The nodes that draw something for the GM and / or the players: one for everybody when both see it.
func _layers(nodes: Dictionary, gm: bool, tv: bool, fn: Callable, z: int) -> void:
	var want: Array = [MapView.LAYER_ALL] if gm and tv else ([MapView.LAYER_GM] if gm else [MapView.LAYER_PLAYER])
	for layer: int in [MapView.LAYER_ALL, MapView.LAYER_GM, MapView.LAYER_PLAYER]:
		if nodes.has(layer):
			(nodes[layer] as MapDrawNode).visible = want.has(layer)
		elif want.has(layer):
			var n := MapDrawNode.new()
			n.visibility_layer = layer
			n.material = MapView.unshaded_material()
			n.z_index = z
			n.draw_fn = fn
			nodes[layer] = n
			add_child(n)


func _draw_flash(ci: MapDrawNode) -> void:
	var t := (HpMotion.now() - _flash_at) / FLASH
	if t < 0.0 or t >= 1.0:
		return
	var r := token.get_radius_px()
	var a := pow(1.0 - t, 1.6)
	var s := token.whole_sprite()
	if s != null:
		var tex := s.texture
		ci.draw_set_transform(Vector2.ZERO, s.rotation, s.scale)
		ci.draw_texture(tex, -tex.get_size() * 0.5, Color(_flash_color, a * 0.9))
		ci.draw_set_transform(Vector2.ZERO)
	else:
		ci.draw_circle(Vector2.ZERO, r * 0.96, Color(_flash_color, a * 0.75))
	var out := 1.0 - pow(1.0 - t, 3.0)
	ci.draw_arc(Vector2.ZERO, r * (1.0 + 0.34 * out), 0.0, TAU, 56, Color(_flash_color, (1.0 - t) * 0.8), maxf(1.5, r * 0.1 * (1.0 - t)), true)


func _draw_numbers(ci: MapDrawNode) -> void:
	var cell := token.cell_px
	var font := number_font()
	var fs := cell * (0.36 + 0.06 * clampf(token.get_diameter_px() / cell - 1.0, 0.0, 3.0))
	if ci.visibility_layer != MapView.LAYER_PLAYER and ci.is_inside_tree():
		var zoom := ci.get_global_transform_with_canvas().get_scale().x   # far away the number still can be read
		if zoom > 0.0 and fs * zoom < UI.s(17):
			fs = minf(UI.s(17) / zoom, cell * 2.0)
	for n in _numbers:
		var t := (HpMotion.now() - float(n["at"])) / RISE
		if t < 0.0 or t >= 1.0:
			continue
		var pop := lerpf(0.55, 1.0, back_out(minf(1.0, t / 0.22)))
		var size := maxi(8, int(fs * pop))
		var text := str(n["text"])
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		var y := -token.get_radius_px() - cell * 0.24 - fs * 1.5 * (1.0 - pow(1.0 - t, 2.4))
		var at := Vector2(-w * 0.5 + float(n["x"]) * fs * 0.9, y)
		var a := 1.0 - smoothstep(0.6, 1.0, t)
		ci.draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, maxi(3, int(size * 0.28)), Color(0.04, 0.04, 0.06, a * 0.92))
		ci.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(n["color"], a))


static var _bold: FontVariation

static func number_font() -> Font:
	if _bold == null:
		_bold = FontVariation.new()
		_bold.base_font = ThemeDB.fallback_font
		_bold.variation_embolden = 0.7
	return _bold


# ================================================================ conditions

## [layer the movement is seen on (0 = nobody), layer of the still twin (0 = none)] of a symbol.
static func mark_layers(for_players: bool) -> Array:
	var gm := HpMotion.on(HpMotion.GM_CONDITIONS)
	var tv := HpMotion.on(HpMotion.TV_CONDITIONS)
	if not for_players:
		return [MapView.LAYER_GM if gm else 0, 0]
	if gm and tv:
		return [MapView.LAYER_ALL, 0]
	if gm:
		return [MapView.LAYER_GM, MapView.LAYER_PLAYER]
	return [MapView.LAYER_PLAYER, MapView.LAYER_GM] if tv else [0, 0]


## The picture of a new condition (its texture is there): it pops up.
func pop(e: Dictionary) -> void:
	_mark(e, "pop", POP)


## A condition is gone: its picture (already out of the token's list) shrinks away and is freed.
func vanish(e: Dictionary) -> void:
	_mark(e, "gone", GONE)


## A symbol that moved in its row (one before it came or went).
func slide(e: Dictionary, from: Vector2) -> void:
	var s: Sprite2D = e["node"]
	if from.distance_to(s.position) > 0.5:
		_mark(e, "slide", SLIDE, from)


func _mark(e: Dictionary, kind: String, seconds: float, from: Vector2 = Vector2.ZERO) -> void:
	var s: Sprite2D = e["node"]
	var layers := mark_layers(bool(e["players"]))
	_drop_mark(s)
	if int(layers[0]) == 0:
		if kind == "gone":
			s.queue_free()
		return
	var twin: Sprite2D = null
	if int(layers[1]) != 0 and kind != "gone":
		twin = s.duplicate(0)
		twin.visibility_layer = int(layers[1])
		s.get_parent().add_child(twin)
		s.get_parent().move_child(twin, s.get_index())
	s.visibility_layer = int(layers[0])
	_marks.append({"node": s, "twin": twin, "kind": kind, "at": HpMotion.now(), "pos": s.position, "from": from, "scale": s.scale,
		"alpha": s.self_modulate.a, "len": seconds, "players": bool(e["players"])})
	_apply_marks()
	_run(seconds)


## The token laid its symbols out again: their new places are where the movements lead.
func relayout() -> void:
	for m in _marks:
		var s: Sprite2D = m["node"]
		if m["kind"] != "gone" and is_instance_valid(s):
			m["pos"] = s.position
			m["scale"] = s.scale
			if m["twin"] != null and is_instance_valid(m["twin"]):
				m["twin"].position = s.position
				m["twin"].scale = s.scale
	_apply_marks()


func _apply_marks() -> void:
	var at := HpMotion.now()
	for m: Dictionary in _marks.duplicate():
		var v: Variant = m["node"]
		if not is_instance_valid(v):
			_marks.erase(m)
			continue
		var s: Sprite2D = v
		var t := clampf((at - float(m["at"])) / float(m["len"]), 0.0, 1.0)
		if t >= 1.0:
			_drop_mark(s)
			if m["kind"] == "gone":
				s.queue_free()
			continue
		match str(m["kind"]):
			"pop":
				s.scale = (m["scale"] as Vector2) * maxf(0.02, back_out(t))
				s.self_modulate.a = float(m["alpha"]) * minf(1.0, t * 3.0)
			"gone":
				s.scale = (m["scale"] as Vector2) * lerpf(1.0, 0.35, t * t)
				s.self_modulate.a = float(m["alpha"]) * (1.0 - t)
			"slide":
				s.position = (m["from"] as Vector2).lerp(m["pos"], 1.0 - pow(1.0 - t, 3.0))


## End the movement of a symbol at its final place.
func _drop_mark(s: Sprite2D) -> void:
	for m: Dictionary in _marks.duplicate():
		if m["node"] != s:
			continue
		_marks.erase(m)
		if m["twin"] != null and is_instance_valid(m["twin"]):
			(m["twin"] as Node).queue_free()
		if m["kind"] != "gone":
			s.position = m["pos"]
			s.scale = m["scale"]
			s.self_modulate.a = float(m["alpha"])
			s.visibility_layer = MapView.LAYER_ALL if m["players"] else MapView.LAYER_GM


## The GM's pills (conditions without a picture) that came and went.
func pills_changed(before: Array[String], after: Array[String]) -> void:
	if not HpMotion.on(HpMotion.GM_CONDITIONS):
		_pills.clear()
		return
	for k in after:
		if not before.has(k):
			_pills[k] = {"at": HpMotion.now(), "gone": false}
	for k in before:
		if not after.has(k):
			_pills[k] = {"at": HpMotion.now(), "gone": true}
	if not _pills.is_empty():
		_run(POP)


## [{key, size 0 … 1+}]: the pills to draw now, the ones that go away included.
func pills_shown(now_there: Array[String]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var at := HpMotion.now()
	for k: String in now_there:
		var p: Dictionary = _pills.get(k, {})
		out.append({"key": k, "size": back_out(clampf((at - float(p["at"])) / POP, 0.0, 1.0)) if not p.is_empty() else 1.0})
	for k: String in _pills:
		if bool(_pills[k]["gone"]) and not now_there.has(k):
			var t := clampf((at - float(_pills[k]["at"])) / GONE, 0.0, 1.0)
			if t < 1.0:
				out.append({"key": k, "size": 1.0 - t * t})
	return out


static func back_out(t: float) -> float:
	var u := t - 1.0
	return 1.0 + 2.7 * u * u * u + 1.7 * u * u

# ================================================================ the clock

func _run(seconds: float) -> void:
	_until = maxf(_until, HpMotion.now() + seconds)
	set_process(true)
	App.keep_smooth(seconds)


## The bar of the token moves (HpMotion): redraw it until it has arrived.
func run_bar() -> void:
	_run(HpMotion.TRAIL_WAIT + HpMotion.TRAIL)


func _process(_delta: float) -> void:
	step()


func step() -> void:
	_apply_marks()
	for nodes: Dictionary in [_flash, _number]:
		for n: MapDrawNode in nodes.values():
			if n.visible:
				n.queue_redraw()
	token.redraw_bars()
	if HpMotion.now() >= _until:
		_numbers.clear()
		_pills.clear()
		set_process(false)
