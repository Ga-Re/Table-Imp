class_name PlayPing
extends Node2D
## Animated ping ring in map space, visible on the GM view AND the player display (layer 1).
## Frees itself when done; requests continuous redraw while alive.

const DURATION := 1.8

var radius := 120.0              # map px (≈ 1.2 cells)
var color := Color("#ffd166")
var _t := 0.0


func _init() -> void:
	z_index = 100
	visibility_layer = MapView.LAYER_ALL
	material = MapView.unshaded_material()


func _enter_tree() -> void:
	App.set_continuous("playping_%d" % get_instance_id(), true)


func _exit_tree() -> void:
	App.set_continuous("playping_%d" % get_instance_id(), false)


func _process(delta: float) -> void:
	_t += delta
	if _t >= DURATION:
		queue_free()
		return
	queue_redraw()


func _draw() -> void:
	var w := maxf(2.0, radius * 0.07)
	for i in 3:
		var p := fposmod(_t / 0.9 - i * 0.22, 1.0) if _t < DURATION - 0.2 else 1.0
		var fade := (1.0 - p) * clampf((DURATION - _t) / 0.4, 0.0, 1.0)
		if _t / 0.9 - i * 0.22 < 0.0:
			continue
		draw_arc(Vector2.ZERO, radius * (0.15 + 0.85 * p), 0.0, TAU, 48, Color(0, 0, 0, 0.5 * fade), w * 1.8, true)
		draw_arc(Vector2.ZERO, radius * (0.15 + 0.85 * p), 0.0, TAU, 48, Color(color, fade), w, true)
	var dot := clampf((DURATION - _t) / 0.4, 0.0, 1.0)
	draw_circle(Vector2.ZERO, radius * 0.1, Color(0, 0, 0, 0.5 * dot))
	draw_circle(Vector2.ZERO, radius * 0.07, Color(color, dot))
