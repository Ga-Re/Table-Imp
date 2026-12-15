extends Node
## Visual driver (KEY layersedit-fix): an OLD map (pre-wave-9: labels / drawings only on the GM layer, a sign on the
## Overhead layer, a roof) opened in the map editor:
##   LE_SIZE=max|min LE_OUT=/tmp/dmc-shots-w9-layersedit-fix/en/ \
##   tools/shot.sh map_editor /tmp/dmc-shots-w9-layersedit-fix/en/last.png 2 '{}' res://tests/layersedit_fix_shot.gd
## Shots: <size>_1_outliner (Text / Drawings sections after the migration: plain sub-layer + the GM-only one),
## <size>_2_label (inspector of the old roof sign: "Readable on top of roofs" checked).

var OUT := "/tmp/dmc-shots-w9-layersedit-fix/en/"
var SIZE := "max"

const OLD := """{"version": 1, "name": "Old crypt", "size": [2000, 1500],
 "layers": [
  {"id": "ground", "name": "Ground", "visible": true, "locked": false, "gm_only": false},
  {"id": "objects", "name": "Objects", "visible": true, "locked": false, "gm_only": false},
  {"id": "above", "name": "Overhead", "visible": true, "locked": false, "gm_only": false},
  {"id": "gm", "name": "GM only", "visible": true, "locked": false, "gm_only": true}],
 "labels": [{"id": "secret", "text": "Trap door", "pos": [600, 700], "layer": "gm", "font_size": 0.8, "font": "serif", "color": "#f4ecd8", "outline_color": "#000000", "outline": 0.12, "rotation": 0.0, "align": "center", "opacity": 1.0, "z": 0, "locked": false, "gm_only": false, "group": ""},
            {"id": "sign", "text": "Tower", "pos": [400, 400], "layer": "above", "font_size": 1.0, "font": "serif", "color": "#f4ecd8", "outline_color": "#000000", "outline": 0.12, "rotation": 0.0, "align": "center", "opacity": 1.0, "z": 0, "locked": false, "gm_only": false, "group": ""}],
 "drawings": [{"id": "gmline", "kind": "line", "points": [[900, 900], [1300, 1100]], "layer": "gm"}],
 "roofs": [{"id": "roof1", "kind": "rect", "points": [[200, 250], [700, 600]], "layer": "above"}],
 "objects": [], "tokens": [], "walls": [], "lights": [], "sounds": [], "regions": []}"""


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait_frames: int = 12) -> void:
	await frames(wait_frames)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + SIZE + "_" + name + ".png")
		print("LEFIX shot ", name, " ", img.get_size())


func _find_editor(n: Node) -> MapEditorView:
	if n is MapEditorView:
		return n
	for c in n.get_children():
		var r := _find_editor(c)
		if r != null:
			return r
	return null


func run() -> void:
	if not OS.get_environment("LE_OUT").is_empty():
		OUT = OS.get_environment("LE_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	if not OS.get_environment("LE_SIZE").is_empty():
		SIZE = OS.get_environment("LE_SIZE")
	var win := get_window()
	if SIZE == "min":
		win.mode = Window.MODE_WINDOWED
		await frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await frames(10)
	await Library.wait_idle()
	MapTextures.synchronous = true
	var ed := _find_editor(get_tree().root)
	if ed == null:
		print("ERROR: editor view not found")
		return
	var doc: Dictionary = JSON.parse_string(OLD)
	var item := Library.create_item("map", "Old crypt", {"doc": doc})
	ed.open_map(str(item["id"]))
	await frames(12)
	ed.show_dock_tab("layers")
	await frames(6)
	var o: MapOutliner = ed._layers.outline
	o.rebuild()
	for t in o.tree.get_root().get_children():
		var k := str((t.get_metadata(0) as Dictionary).get("key", ""))
		o.set_collapsed(k, not (k in ["frame:text", "frame:drawing"]))
	await frames(20)
	for k2 in ["layer:text", "layer:text-gm", "layer:drawings", "layer:drawings-gm"]:
		o.set_collapsed(k2, false)
	o.focus_key("layer:text")
	await frames(30)
	await snap("1_outliner")
	ed.select([{"kind": "label", "id": "sign"}])
	ed.show_dock_tab("inspector")
	await frames(20)
	await snap("2_label")
