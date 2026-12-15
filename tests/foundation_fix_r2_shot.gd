extends Node
## Screenshot driver (foundation-fix wave 8, round 2 / G1): minimum window + a theme-only bold/italic sample.
## FF_NO_SAMPLE=1 → minimum window only.
## tools/shot.sh dashboard /tmp/dmc-shots-w8-foundation-fix/en_r2_bold.png 40 '{}' res://tests/foundation_fix_r2_shot.gd


func run() -> void:
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	await get_tree().process_frame
	win.size = Vector2i(UI.s(1100), UI.s(680))
	for i in 6:
		await get_tree().process_frame
	if OS.get_environment("FF_NO_SAMPLE") == "1":   # only the minimum window (header check of any view)
		for i in 10:
			await get_tree().process_frame
		return
	var layer := CanvasLayer.new()
	layer.layer = 100
	add_child(layer)
	var p := PanelContainer.new()
	p.theme = get_tree().root.theme   # a CanvasLayer breaks theme inheritance from the window
	p.theme_type_variation = "Card"
	p.position = UI.sv(300, 330)
	p.custom_minimum_size = UI.sv(720, 0)
	layer.add_child(p)
	var vb := VBoxContainer.new()
	p.add_child(vb)
	for v: String in ["H1", "H2", "H3", "Accent"]:
		vb.add_child(UI.label("%s %s" % [v, tr("Settings")], v))
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.text = "%s [b]%s[/b] [i]%s[/i] [b][i]%s[/i][/b]" % [tr("Settings"), tr("Settings"), tr("Settings"), tr("Settings")]
	vb.add_child(r)
	var row := HBoxContainer.new()
	var prim := Button.new()
	prim.text = tr("Settings")
	prim.theme_type_variation = "Primary"
	row.add_child(prim)
	row.add_child(UI.label(tr("Settings"), "Muted"))
	vb.add_child(row)
	for i in 10:
		await get_tree().process_frame
