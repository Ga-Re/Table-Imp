class_name PlayPointer
extends Node2D
## Laser pointer in map space, visible on the GM view AND the player display (layer "Pointers", like PlayPing):
## a glowing dot that follows the GM's pointer while the mouse button is held, with a trail that thins out and
## fades within TRAIL seconds. Frees itself once released and the trail is gone.

const TRAIL := 1.5               # seconds until a trail point is gone
const MAX_POINTS := 400

var cell_px := 100.0             # map px of one cell (sizes follow it)
var color := Color("#ff2d2d")
var _pts: PackedVector2Array = PackedVector2Array()
var _times: PackedFloat32Array = PackedFloat32Array()
var _now := 0.0
var _held := true
var _out := 0.0                  # seconds since release (the dot fades out)


func _init() -> void:
	z_index = 100
	visibility_layer = MapView.LAYER_ALL
	material = MapView.unshaded_material()


func _enter_tree() -> void:
	App.set_continuous("playpointer_%d" % get_instance_id(), true)


func _exit_tree() -> void:
	App.set_continuous("playpointer_%d" % get_instance_id(), false)


## The pointer is at this map position now (held).
func move_to(map_pos: Vector2) -> void:
	_held = true
	_out = 0.0
	if not _pts.is_empty() and _pts[_pts.size() - 1].distance_to(map_pos) < cell_px * 0.02:
		return
	_pts.append(map_pos)
	_times.append(_now)
	if _pts.size() > MAX_POINTS:
		_pts.remove_at(0)
		_times.remove_at(0)
	queue_redraw()


## Mouse button released: the dot fades, the trail runs out, then the node frees itself.
func release() -> void:
	_held = false


func is_held() -> bool:
	return _held


## Trail points still alive (tests).
func point_count() -> int:
	return _pts.size()


func _process(delta: float) -> void:
	_now += delta
	if not _held:
		_out += delta
	# the last point stays while held (the dot sits on it); older ones run out
	var keep_last := 1 if _held else 0
	while _pts.size() > keep_last and _now - _times[0] > TRAIL:
		_pts.remove_at(0)
		_times.remove_at(0)
	if not _held and _pts.is_empty():
		queue_free()
		return
	queue_redraw()


func _draw() -> void:
	var n := _pts.size()
	if n == 0:
		return
	var w := maxf(3.0, cell_px * 0.09)
	for i in range(1, n):
		var a := _life(i - 1)
		var b := _life(i)
		var k := (a + b) * 0.5
		if k <= 0.0:
			continue
		draw_line(_pts[i - 1], _pts[i], Color(color, 0.25 * k), w * (0.6 + 1.6 * k), true)
		draw_line(_pts[i - 1], _pts[i], Color(color, 0.9 * k), w * (0.25 + 0.75 * k), true)
		draw_circle(_pts[i], w * (0.25 + 0.75 * b) * 0.5, Color(color, 0.9 * b))
	var dot := 1.0 if _held else clampf(1.0 - _out / 0.35, 0.0, 1.0)
	if dot > 0.0:
		var p := _pts[n - 1]
		draw_circle(p, w * 2.2, Color(color, 0.18 * dot))
		draw_circle(p, w * 1.3, Color(color, 0.45 * dot))
		draw_circle(p, w * 0.8, Color(color, dot))
		draw_circle(p, w * 0.35, Color(1, 1, 1, 0.85 * dot))


## 1 = fresh … 0 = gone.
func _life(i: int) -> float:
	return clampf(1.0 - (_now - _times[i]) / TRAIL, 0.0, 1.0)
