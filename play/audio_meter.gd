class_name AudioMeter
extends Control
## Small horizontal level meter of a mixer bus (0..1). Redraws only when the value changes noticeably;
## the sound panel feeds it ~10× per second while something plays (no continuous redraw needed).

var level := 0.0:
	set(v):
		v = clampf(v, 0.0, 1.0)
		# fast attack, slow release
		var nv := v if v > level else lerpf(level, v, 0.35)
		if absf(nv - level) > 0.008 or (nv == 0.0 and level != 0.0):
			level = nv if nv > 0.01 else 0.0
			queue_redraw()


func _init() -> void:
	custom_minimum_size = UI.sv(36, 6)
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	draw_rect(r, AppTheme.SURFACE2)
	if level <= 0.0:
		return
	var col := Color("#5fbf7a")
	if level > 0.9:
		col = Color("#e0564a")
	elif level > 0.7:
		col = Color("#e0a84a")
	draw_rect(Rect2(r.position, Vector2(r.size.x * level, r.size.y)), col)
