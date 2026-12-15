extends Node
## Visual driver for the wave-3 drawing tools of the map editor:
##   DMC_ED_SHOT=<scenario> tools/shot.sh map_editor /tmp/dmc-shots-editortools/<scenario>.png 30 '{}' res://tests/editor_shot_tools.gd
## Scenarios: overview | terrain | path | floor | building | door | roof | water | cave | scatter |
##            prefab | text | trace | outline | inspector | group | drawing
##            tour  (i18n / layout review: demo map + village, then every tool's options dock, the
##                   inspector for every item kind, the status-bar hints and the dialogs are captured
##                   in ONE run and written as contact sheets to $DMC_ED_SHOT_DIR/<prefix>-*.png,
##                   prefix = active language)
## Every scenario first builds the same sample village with the real tools (no hand-written
## documents), then activates the tool / panel named by the scenario.

const M := {}

var ed: MapEditorView


func _find_editor(n: Node) -> MapEditorView:
	if n is MapEditorView:
		return n
	for c in n.get_children():
		var r := _find_editor(c)
		if r != null:
			return r
	return null


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func pv(a: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p: Array in a:
		out.append(Vector2(p[0], p[1]))
	return out


func click(p: Vector2, m: Dictionary = M) -> void:
	ed.tool.on_move(p, m)
	ed.tool.on_press(p, m)
	ed.tool.on_release(p, m)


func drag(a: Vector2, b: Vector2, m: Dictionary = M, steps: int = 6) -> void:
	ed.tool.on_move(a, m)
	ed.tool.on_press(a, m)
	for i in range(1, steps + 1):
		ed.tool.on_move(a.lerp(b, float(i) / float(steps)), m)
	ed.tool.on_release(b, m)


func _build_village() -> void:
	# terrain: grass base, dirt yard, sand at the river
	ed.set_tool("terrain")
	var t: EdTool = ed.tool
	t.call("ensure_enabled")
	t.call("set_slot_texture", 0, {"asset_id": "", "builtin": "grass"})
	while (t.call("slots") as Array).size() < 3:
		t.call("add_slot")
	t.call("set_slot_texture", 1, {"asset_id": "", "builtin": "dirt"})
	t.call("set_slot_texture", 2, {"asset_id": "", "builtin": "sand"})
	t.call("set_slot_texture", 3, {"asset_id": "", "builtin": "rock"})
	t.set("size", 5.0)
	t.call("paint_stroke", pv([[300, 500], [900, 700], [1500, 600], [1700, 1100], [1200, 1500]]), 1)
	t.set("size", 3.0)
	t.call("paint_stroke", pv([[150, 1750], [700, 1650], [1300, 1800], [1900, 1700]]), 2)
	t.call("fill_polygon", pv([[2100, 0], [3000, 0], [3000, 2000], [2100, 2000]]), 3)
	# river
	ed.set_tool("water")
	ed.tool.call("add_shape", "stroke", pv([[0, 1880], [500, 1800], [1000, 1900], [1600, 1850], [2050, 1950]]))
	ed.tool.call("add_shape", "ellipse", pv([[1300, 1050], [1650, 1300]]))
	# road + hedge
	ed.set_tool("path")
	ed.tool.set("template", (ed.tool.get("template") as Dictionary).merged({"builtin": "cobble_road", "width": 1.5}, true))
	ed.tool.call("add_shape", "path", pv([[0, 950], [500, 900], [900, 1000], [1250, 900], [2100, 950]]))
	ed.tool.set("template", (ed.tool.get("template") as Dictionary).merged({"builtin": "hedge", "width": 0.8, "wall_preset": "solid"}, true))
	ed.tool.call("add_shape", "path", pv([[250, 1150], [900, 1250], [1100, 1500], [800, 1620]]))
	# two houses
	ed.set_tool("building")
	drag(Vector2(300, 200), Vector2(900, 700))
	ed.tool.set("mode", "door")
	ed.tool.call("add_door", Vector2(600, 700))
	ed.tool.set("mode", "draw")
	drag(Vector2(1200, 150), Vector2(1800, 600))
	# roof over the second house
	ed.set_tool("roof")
	ed.tool.call("roof_selection", 0.25)
	# a paved yard
	ed.set_tool("floor")
	ed.tool.set("template", (ed.tool.get("template") as Dictionary).merged({"builtin": "stone_tiles"}, true))
	ed.tool.call("add_shape", "polygon", pv([[1000, 1050], [1200, 1000], [1250, 1300], [1050, 1400]]))
	# cave in the rock
	ed.set_tool("cave")
	ed.tool.set("size", 3.0)
	ed.tool.call("stroke", pv([[2300, 300], [2600, 500], [2500, 900], [2750, 1200], [2400, 1500]]), true)
	# barrels and crates
	ed.set_tool("scatter")
	ed.tool.call("add_asset", "starter-img-fass")
	ed.tool.call("add_asset", "starter-img-kiste")
	ed.tool.call("stroke", pv([[350, 1350], [700, 1400], [900, 1500]]), false, 7)
	# labels
	ed.set_tool("text")
	ed.tool.call("add_label", Vector2(600, 130), "The Gilded Goat")
	ed.tool.call("add_label", Vector2(2550, 150), "Old Mine")
	ed.clear_selection()
	ed.set_tool("select")


func run() -> void:
	var scenario := OS.get_environment("DMC_ED_SHOT")
	if scenario.is_empty():
		scenario = "overview"
	await Library.wait_idle()
	ed = _find_editor(get_tree().root)
	if ed == null:
		print("ERROR: editor view not found")
		return
	var doc := Model.map("Riverside", 3000, 2000)
	if scenario == "tour":
		doc = (load("res://map/demo/map_demo.gd") as GDScript).call("build_doc")
		doc["name"] = "Riverside"
	var item := Library.create_item("map", "Riverside", {"doc": doc})
	ed.open_map(str(item["id"]))
	await _frames(8)
	_build_village()
	await _frames(4)
	match scenario:
		"overview":
			ed.set_tool("select")
		"terrain":
			ed.set_tool("terrain")
			ed.tool.on_move(Vector2(1500, 700), M)
		"path":
			ed.set_tool("path")
			click(Vector2(200, 300))
			click(Vector2(250, 800))
			ed.tool.on_move(Vector2(150, 1100), M)
		"floor":
			ed.set_tool("floor")
			ed.select([{"kind": "shape", "id": str(ed.arr("shape").back()["id"])}])
		"building":
			ed.set_tool("building")
			ed.tool.on_move(Vector2(1900, 900), M)
			ed.tool.on_press(Vector2(1900, 900), M)
			ed.tool.on_move(Vector2(2050, 1300), M)
		"door":
			ed.set_tool("building")
			ed.tool.set("mode", "door")
			ed.rebuild_options()
			ed.tool.on_move(Vector2(1500, 600), M)
		"roof":
			ed.set_tool("roof")
			ed.select([{"kind": "roof", "id": str(ed.arr("roof")[0]["id"])}])
		"water":
			ed.set_tool("water")
			ed.select([{"kind": "water", "id": str(ed.arr("water")[1]["id"])}])
		"cave":
			ed.set_tool("cave")
			ed.tool.on_move(Vector2(2600, 800), M)
		"scatter":
			ed.set_tool("scatter")
			ed.tool.on_move(Vector2(600, 1450), M)
		"prefab":
			ed.set_tool("select")
			ed.select(ed.group_members("shape", str(ed.arr("shape")[0]["id"])))
			ed.set_tool("prefab")
			ed.tool.call("save_selection", "Tavern shell")
			ed.rebuild_options()
			ed.tool.on_move(Vector2(1700, 1400), M)
		"text":
			ed.set_tool("text")
			ed.select([{"kind": "label", "id": str(ed.arr("label")[0]["id"])}])
		"trace":
			ed.set_tool("trace")
			ed.tool.call("add_trace", "starter-tex-stein")
		"outline":
			ed.show_dock_tab("layers")
			ed.select(ed.group_members("shape", str(ed.arr("shape")[0]["id"])))
		"inspector":
			ed.select([{"kind": "path", "id": str(ed.arr("path")[0]["id"])}])
			ed.show_dock_tab("inspector")
		"group":
			ed.set_tool("select")
			click(Vector2(600, 450))
		"tour":
			await _tour()
		"drawing":
			ed.set_tool("floor")
			ed.tool.set("shape", "polygon")
			ed.rebuild_options()
			click(Vector2(1900, 1100))
			click(Vector2(2050, 1150))
			click(Vector2(2000, 1400))
			ed.tool.on_move(Vector2(1850, 1350), M)
	ed.redraw()
	await _frames(10)


# ---------------------------------------------------------------- tour (contact sheets)

const TOOL_KIND := {"wall": "wall", "light": "light", "sound": "sound", "object": "object", "image": "image", "region": "region",
	"token": "token", "draw": "drawing", "note": "note", "path": "path", "floor": "shape", "roof": "roof", "water": "water", "text": "label"}

var _shots: Array[Image] = []
var _strips: Array[Image] = []


func _grab(r: Rect2) -> Image:
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	var ri := Rect2i(r).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	return img.get_region(ri)


func _first(kind: String) -> Array:
	if kind == "token":
		var ids := ed.view.token_ids()
		return [{"kind": "token", "id": ids[0]}] if ids.size() > 0 else []
	var a := ed.arr(kind)
	return [{"kind": kind, "id": str(a[0]["id"])}] if a.size() > 0 else []


func _sheet(images: Array[Image], per_row: int, path: String) -> void:
	var i := 0
	var n := 1
	while i < images.size():
		var row := images.slice(i, i + per_row)
		var w := 0
		var h := 0
		for im: Image in row:
			w += im.get_width() + 8
			h = maxi(h, im.get_height())
		var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
		out.fill(Color(1, 0, 1))
		var x := 0
		for im: Image in row:
			im.convert(Image.FORMAT_RGBA8)
			out.blit_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(x, 0))
			x += im.get_width() + 8
		out.save_png("%s-%02d.png" % [path, n])
		i += per_row
		n += 1


func _tour() -> void:
	var dir := OS.get_environment("DMC_ED_SHOT_DIR")
	if dir.is_empty():
		dir = "/tmp/dmc-shots-i18n-editor"
	DirAccess.make_dir_recursive_absolute(dir)
	var prefix := dir.path_join(I18n.language)
	var dock: Control = ed.get("_dock")
	var win := Vector2(get_tree().root.size)
	# every tool: options dock + bottom status strip (hint)
	for def: Dictionary in MapEditorView.TOOLS:
		var tid := str(def["id"])
		ed.set_tool("select")
		ed.select([])
		ed.set_tool(tid)
		ed.show_dock_tab("tool")
		var sel := _first(str(TOOL_KIND.get(tid, "")))
		if not sel.is_empty():
			ed.select(sel)
			ed.set_tool(tid)
		ed.tool.on_move(Vector2(1500, 900), M)
		await _frames(16)
		_shots.append(await _grab(dock.get_global_rect()))
		_strips.append(await _grab(Rect2(0, win.y - UI.s(34), win.x, UI.s(34))))
	_sheet(_shots, 4, prefix + "-tools")
	_shots.clear()
	# the strips: stacked vertically
	var sh := 0
	for im in _strips:
		sh += im.get_height()
	var strip := Image.create(int(win.x), sh, false, Image.FORMAT_RGBA8)
	var y := 0
	for im in _strips:
		im.convert(Image.FORMAT_RGBA8)
		strip.blit_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(0, y))
		y += im.get_height()
	strip.save_png(prefix + "-hints.png")
	# inspector for every kind + a multi selection + layers tab
	ed.set_tool("select")
	for kind: String in ["object", "image", "wall", "light", "sound", "token", "region", "drawing", "note", "path", "shape", "water", "roof", "label", "trace"]:
		var sel := _first(kind)
		if sel.is_empty():
			continue
		ed.select(sel)
		ed.show_dock_tab("inspector")
		await _frames(12)
		_shots.append(await _grab(dock.get_global_rect()))
	var multi: Array = []
	for l: Dictionary in ed.arr("light").slice(0, 2):
		multi.append({"kind": "light", "id": str(l["id"])})
	multi.append_array(_first("object"))
	ed.select(multi)
	await _frames(12)
	_shots.append(await _grab(dock.get_global_rect()))
	ed.show_dock_tab("layers")
	await _frames(12)
	_shots.append(await _grab(dock.get_global_rect()))
	ed.show_dock_tab("assets")
	await _frames(12)
	_shots.append(await _grab(dock.get_global_rect()))
	_sheet(_shots, 4, prefix + "-inspector")
	_shots.clear()
	# dialogs (native windows in the app): show their content inside the view
	for d: Array in [[tr("Map properties"), EdDialogs.properties_content(ed)], [tr("Export as image"), EdExport.image_content(ed)]]:
		var p := UI.panel(UI.vbox([UI.h3(str(d[0])), UI.sep(), (d[1] as Dictionary)["content"]], 10), "Card")
		p.custom_minimum_size.x = UI.s(560)
		var c := CenterContainer.new()
		c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		c.add_child(p)
		ed.add_child(c)
		await _frames(10)
		_shots.append(await _grab(p.get_global_rect()))
		c.queue_free()
		await _frames(2)
	_sheet(_shots, 2, prefix + "-dialogs")
	ed.select([])
	ed.set_tool("select")
	ed.show_dock_tab("tool")
