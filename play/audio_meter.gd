class_name AudioMeter
extends Control
## Small horizontal level meter of a mixer bus (0..1). Redraws only when its bar changes by a pixel or its colour does;
## the sound panel feeds it ~10× per second while something plays (no continuous redraw needed).

var level := 0.0:
	set(v):
		v = clampf(v, 0.0, 1.0)
		# fast attack, slow release
		var nv := v if v > level else lerpf(level, v, 0.35)
		if v == 0.0 and nv < 0.03:
			nv = 0.0                     # silence: the last pixel goes too
		if absf(nv - level) > 0.008 or (nv == 0.0 and level != 0.0):
			level = nv if nv > 0.01 else 0.0
			var look := [roundi(level * size.x), _color(level)]
			if look != _look:
				_look = look
				queue_redraw()
var _look: Array = []                     # [bar width in px, colour] as drawn last


func _init() -> void:
	custom_minimum_size = UI.sv(36, 6)
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	draw_rect(r, AppTheme.SURFACE2)
	_look = [roundi(level * size.x), _color(level)]
	if level <= 0.0:
		return
	draw_rect(Rect2(r.position, Vector2(roundf(r.size.x * level), r.size.y)), _color(level))


static func _color(v: float) -> Color:
	return Color("#e0564a") if v > 0.9 else (Color("#e0a84a") if v > 0.7 else Color("#5fbf7a"))
