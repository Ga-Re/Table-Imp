extends Node
## Visual driver (wave 11, KEY fitsession): the 3-step "Align map …" session on the test host (tests/fitsession_host.gd)
## over the real app window — every step with the loupe at 2× and 4× on a dark and a light picture, plus iso / hex.
##   FS_LANG=en|de FS_SIZE=max|min FS_OUT=/tmp/dmc-shots-w11-fitsession/ \
##   tools/shot.sh dashboard /tmp/dmc-shots-w11-fitsession/last.png 3 '{}' res://tests/fitsession_shot.gd
## Shots: <OUT><lang>_<size>_<n>_<what>.png

var OUT := "/tmp/dmc-shots-w11-fitsession/"
var tag := ""


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(name: String) -> void:
	await _frames(10)
	# App.set_continuous(…, false) elsewhere switches low-processor mode back on: force a drawn frame for the grab
	OS.low_processor_usage_mode = false
	get_tree().root.get_viewport().get_texture()   # (keeps the root viewport referenced)
	for n in get_tree().root.get_children():
		if n is CanvasItem:
			(n as CanvasItem).queue_redraw()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(OUT + tag + "_" + name + ".png")
		print("SHOT ", OUT + tag + "_" + name + ".png")


func _host(type: String, dark: bool, opts: Dictionary = {}) -> Control:
	var h: Control = load("res://tests/fitsession_host.gd").new()
	get_tree().root.add_child(h)
	var o := {"ppc": Vector2(80, 92) if type == "square" else Vector2(80, 80), "anchor": Vector2(23, 31), "dark": dark}
	if type == "iso":
		o["ppc"] = Vector2(120, 138.564)
	o.merge(opts, true)
	h.setup_map(type, o)
	await _frames(4)
	h.view.camera.set_view(Vector2(1200, 900), 0.75 if get_window().size.x > UI.s(1400) else 0.5)
	await _frames(2)
	return h


func _start(h: Control, k: int) -> MapFitSession:
	MapLoupe.remember_zoom(k)
	var s: MapFitSession = h.start({"options": [{"id": "lib", "label": "Also save on the picture", "value": false,
		"tooltip": "Writes the alignment to the library picture (no undo)."}]})
	await _frames(3)
	var l: MapLoupe = h.host.loupe
	# print("LOUPE dbg shown=%s vis=%s a=%.2f pos=%s size=%s focus=%s view=%s" % [l.shown, l.visible, l.modulate.a, l.position, l.size, l.focus, h.view.size])
	return s


func _free(h: Control) -> void:
	if h.session != null and h.session.active():
		h.session.cancel()
	await _frames(2)
	h.queue_free()
	await _frames(2)


## OFFSET done right: the picture node nearest the crosshair goes under it (a real session drag).
func _align_offset(h: Control, s: MapFitSession) -> void:
	var l := MapFit.record_node(h.true_record(), s.xform().affine_inverse() * s.crosshair)
	var m := s.xform() * l
	var p0 := s.crosshair + Vector2(60, 40)
	s.press(p0)
	s.motion(p0 + (s.crosshair - m))
	s.release(p0 + (s.crosshair - m))


func run() -> void:
	if not OS.get_environment("FS_OUT").is_empty():
		OUT = OS.get_environment("FS_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var lang := OS.get_environment("FS_LANG") if not OS.get_environment("FS_LANG").is_empty() else "en"
	var size := OS.get_environment("FS_SIZE") if not OS.get_environment("FS_SIZE").is_empty() else "max"
	tag = lang + "_" + size
	App.set_language(lang)
	var win := get_window()
	if size == "min":
		win.mode = Window.MODE_WINDOWED
		await _frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await _frames(10)
	OS.low_processor_usage_mode = false
	var part := OS.get_environment("FS_PART")
	# 1 OFFSET — light 4×, dark 2×
	for v: Array in ([[false, 4, "1_offset_light_4x"], [true, 2, "2_offset_dark_2x"]] if part in ["", "1"] else []):
		var h := await _host("square", v[0])
		await _start(h, v[1])
		await _shot(v[2])
		await _free(h)
	# 2 SIZE — light 2× (hovering the far corner), dark 4× (dragging)
	for v: Array in ([[false, 2, "3_size_light_2x"], [true, 4, "4_size_dark_4x"]] if part in ["", "1"] else []):
		var h := await _host("square", v[0])
		var s := await _start(h, v[1])
		await _align_offset(h, s)
		s.next()
		var poly := s.highlight_polygon()
		var far := poly[2] + Vector2(14, 10)
		if v[0]:
			s.press(s.crosshair + Vector2(200, 120))
			s.motion(s.crosshair + Vector2(212, 127))
		else:
			s.motion(far)
		await _frames(2)
		await _shot(v[2])
		await _free(h)
	# 3 REFINE — light 4× (handle hovered), dark 2× (pulling)
	for v: Array in ([[false, 4, "5_refine_light_4x"], [true, 2, "6_refine_dark_2x"]] if part in ["", "2"] else []):
		var h := await _host("square", v[0])
		var s := await _start(h, v[1])
		await _align_offset(h, s)
		s.next()
		var want := MapFit.factor_for(h.true_record(), 100.0, 0).x
		var cur := MapProps.factor(s.pose).x
		s.press(s.crosshair + Vector2(200, 0))
		s.motion(s.crosshair + Vector2(200.0 * want / cur, 0))
		s.release(s.crosshair + Vector2(200.0 * want / cur, 0))
		s.next()
		s.motion(s.crosshair + Vector2(310, 290))
		if v[0]:
			s.press(s.handle_map())
			s.motion(s.handle_map() + Vector2(0, -9))
		await _frames(2)
		await _shot(v[2])
		await _free(h)
	# 4 iso SIZE with Two crossings open (3×), hex rows REFINE (3×), uniform-only (Refine disabled)
	if not part in ["", "3", "4"]:
		print("FITSESSION SHOTS DONE")
		return
	if part == "4":
		await _part4()
		return
	var hi := await _host("iso", true)
	var si := await _start(hi, 3)
	await _align_offset(hi, si)
	si.next()
	si.set_two_mode(true)
	si.motion(si.crosshair + Vector2(80, 60))
	await _frames(6)
	await _shot("7_iso_two_3x")
	await _free(hi)
	if part == "3":
		print("FITSESSION SHOTS DONE")
		return
	await _part4()
	print("FITSESSION SHOTS DONE")


func _part4() -> void:
	var hh := await _host("hex_h", false)
	var sh := await _start(hh, 3)
	await _align_offset(hh, sh)
	sh.next()
	sh.next()
	sh.motion(sh.crosshair + Vector2(-260, 180))
	await _frames(2)
	await _shot("8_hex_refine_3x")
	await _free(hh)
	var hu := await _host("square", false)
	MapLoupe.remember_zoom(3)
	var su: MapFitSession = hu.start({"uniform_only": true})
	await _frames(2)
	su.next()
	await _frames(4)
	await _shot("9_uniform_size")
	await _free(hu)
	MapLoupe.remember_zoom(3)
	print("FITSESSION SHOTS DONE")
