class_name EdExport
extends RefCounted
## Export of the map editor: Universal VTT (.dd2vtt, format 0.3), flat images (PNG / JPG / WebP)
## and Foundry VTT wall data. The builders are pure (tests); rendering needs a real renderer.

const MAX_SIDE := 16000

# ================================================================ pure builders

static func _xy(p: Vector2) -> Dictionary:
	return {"x": snappedf(p.x, 0.0001), "y": snappedf(p.y, 0.0001)}


## Universal VTT colour: 8 hex digits AARRGGBB.
static func uvtt_color(c: Color) -> String:
	return "%02x%02x%02x%02x" % [roundi(c.a * 255.0), roundi(c.r * 255.0), roundi(c.g * 255.0), roundi(c.b * 255.0)]


## Universal VTT 0.3 document. All positions are grid squares. `image_png` is embedded base64
## (PNG bytes); `ppg` = pixels per grid square OF THAT IMAGE; `baked` = lighting is painted into
## the image; `object_polys` = outlines (map px) of objects that block light.
static func build_uvtt(doc: Dictionary, image_png: PackedByteArray = PackedByteArray(), ppg: float = 0.0, baked: bool = false, object_polys: Array = []) -> Dictionary:
	var grid: Dictionary = doc.get("grid", {})
	var cell := maxf(1.0, Store.f(grid.get("px", 100.0), 100.0))
	var size := Store.v2(doc.get("size", [3000, 2000])) / cell
	if ppg <= 0.0:
		ppg = cell
	var los: Array = []
	var portals: Array = []
	var walls: Array = doc.get("walls", [])
	for w: Variant in walls:
		if not (w is Dictionary):
			continue
		var p := Store.points(w.get("points", []))
		if p.size() < 2:
			continue
		if int(w.get("door", 0)) != Model.DOOR_NONE:
			var a := p[0] / cell
			var b := p[p.size() - 1] / cell
			portals.append({
				"position": _xy((a + b) * 0.5), "bounds": [_xy(a), _xy(b)],
				"rotation": snappedf((b - a).angle(), 0.000001),
				"closed": int(w.get("door_state", 0)) != Model.DOOR_OPEN,
				"freestanding": EdOps.door_is_freestanding(w, walls),
			})
			continue
		if int(w.get("sight", 20)) < Model.SENSE_LIMITED and int(w.get("light", 20)) < Model.SENSE_LIMITED:
			continue      # invisible walls / windows do not block line of sight
		var line: Array = []
		for q in p:
			line.append(_xy(q / cell))
		if bool(w.get("closed", false)) and p.size() > 2:
			line.append(_xy(p[0] / cell))
		los.append(line)
	var obj_los: Array = []
	for poly: Variant in object_polys:
		if poly is PackedVector2Array and (poly as PackedVector2Array).size() >= 3:
			var line2: Array = []
			for q: Vector2 in poly:
				line2.append(_xy(q / cell))
			line2.append(line2[0])
			obj_los.append(line2)
	var lights: Array = []
	for l: Variant in doc.get("lights", []):
		if not (l is Dictionary) or not bool(l.get("enabled", true)) or bool(l.get("gm_only", false)):
			continue
		lights.append({
			"position": _xy(Store.v2(l.get("pos", [0, 0])) / cell),
			"range": snappedf(maxf(Store.f(l.get("dim", 8.0)), Store.f(l.get("bright", 4.0))), 0.01),
			"intensity": snappedf(Store.f(l.get("intensity", 1.0), 1.0), 0.01),
			"color": uvtt_color(Store.color(l.get("color", "#ffffff"))),
			"shadows": bool(l.get("shadows", true)),
		})
	var env: Dictionary = doc.get("environment", {})
	var amb := Store.color(env.get("ambient", "#ffffff"))
	var k := 1.0 - clampf(Store.f(env.get("darkness", 0.0)), 0.0, 1.0)
	return {
		"format": 0.3,
		"resolution": {"map_origin": {"x": 0, "y": 0}, "map_size": _xy(size), "pixels_per_grid": roundi(ppg)},
		"line_of_sight": los,
		"objects_line_of_sight": obj_los,
		"portals": portals,
		"environment": {"baked_lighting": baked, "ambient_light": uvtt_color(Color(amb.r * k, amb.g * k, amb.b * k, 1.0))},
		"lights": lights,
		"image": Marshalls.raw_to_base64(image_png) if not image_png.is_empty() else "",
		"software": "Table Imp", "creator": "Table Imp %s" % App.VERSION,
	}


## Foundry VTT wall documents (v10+ field names): one entry per wall segment, coordinates in px
## scaled by `scale` (target scene grid px / map grid px).
static func build_foundry_walls(doc: Dictionary, scale: float = 1.0) -> Array:
	var out: Array = []
	for w: Variant in doc.get("walls", []):
		if not (w is Dictionary):
			continue
		var p := Store.points(w.get("points", []))
		var n := p.size()
		for i in EdOps.seg_count(n, bool(w.get("closed", false))):
			var a := p[i] * scale
			var b := p[(i + 1) % n] * scale
			out.append({
				"c": [roundi(a.x), roundi(a.y), roundi(b.x), roundi(b.y)],
				"move": int(w.get("move", 20)), "sight": int(w.get("sight", 20)),
				"light": int(w.get("light", 20)), "sound": int(w.get("sound", 20)),
				"dir": int(w.get("dir", 0)), "door": int(w.get("door", 0)), "ds": int(w.get("door_state", 0)),
				"threshold": {"sight": _thr(w, scale, doc), "light": _thr(w, scale, doc), "sound": null, "attenuation": false},
			})
	return out


static func _thr(w: Dictionary, scale: float, doc: Dictionary) -> Variant:
	var t := Store.f(w.get("threshold", 0.0))
	if t <= 0.0:
		return null
	return snappedf(t * Store.f((doc.get("grid", {}) as Dictionary).get("units_per_cell", 5.0), 5.0), 0.01)


## Output pixel size for an export at `ppc` px per cell: {size: Vector2i, ppc: float (possibly
## reduced so that no side exceeds MAX_SIDE)}.
static func export_size(doc: Dictionary, ppc: float) -> Dictionary:
	var cell := maxf(1.0, Store.f((doc.get("grid", {}) as Dictionary).get("px", 100.0), 100.0))
	var cells := Store.v2(doc.get("size", [3000, 2000])) / cell
	ppc = clampf(ppc, 8.0, 512.0)
	var longest := maxf(cells.x, cells.y) * ppc
	if longest > MAX_SIDE:
		ppc = floorf(MAX_SIDE / maxf(cells.x, cells.y))
	return {"size": Vector2i(maxi(1, roundi(cells.x * ppc)), maxi(1, roundi(cells.y * ppc))), "ppc": ppc}

# ================================================================ rendering

## Render the map as the players' base picture: no GM overlays, no fog, no tokens.
## opts: {ppc, grid: bool, lighting: bool}. Returns null without a renderer (headless).
## The document with the runtime walls added (cave contour, blocking paths): exports must contain
## them, although they are not stored in doc.walls. Shallow copy — do not modify the items.
static func doc_with_derived(ed: MapEditorView) -> Dictionary:
	var d: Dictionary = ed.doc.duplicate(false)
	var walls: Array = (ed.doc.get("walls", []) as Array).duplicate(false)
	ed.view.flush_updates()
	for w in ed.view.derived_walls():
		walls.append(w)
	d["walls"] = walls
	return d


static func render_image(ed: MapEditorView, opts: Dictionary) -> Image:
	if App.is_headless() or ed.doc.is_empty():
		return null
	var view := ed.view
	# built-in textures are generated on worker threads: wait until they are there
	var guard := 0
	while MapTextures.is_pending() and guard < 600:
		guard += 1
		await ed.get_tree().process_frame
	var doc := ed.doc
	var es := export_size(doc, Store.f(opts.get("ppc", 100.0), 100.0))
	var size: Vector2i = es["size"]
	var with_grid := bool(opts.get("grid", false))
	var lighting := bool(opts.get("lighting", true))
	# temporary state: grid visibility, lighting, tokens
	var grid: Dictionary = doc["grid"]
	var env: Dictionary = doc["environment"]
	var old_grid := bool(grid.get("visible", true))
	var old_dark := Store.f(env.get("darkness", 0.0))
	var old_amb := str(env.get("ambient", "#ffffff"))
	grid["visible"] = with_grid
	view.update_grid()
	var hidden: Array = []
	for nm in ["_tokens_root"] + ([] if lighting else ["_lights_root"]):
		var n: Variant = view.get(nm)
		if n is CanvasItem and (n as CanvasItem).visible:
			(n as CanvasItem).visible = false
			hidden.append(n)
	if not lighting:
		env["darkness"] = 0.0
		env["ambient"] = "#ffffff"
		view.update_environment()
	view.flush_updates()
	var vp := SubViewport.new()
	vp.size = size
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	ed.add_child(vp)
	var cam := view.attach_player_viewport(vp)
	vp.canvas_cull_mask = MapView.LAYER_ALL
	cam.set_view(view.get_map_rect().get_center(), float(size.x) / maxf(1.0, view.get_map_size().x))
	App.set_continuous("editor_export", true)
	for i in 3:
		await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	App.set_continuous("editor_export", false)
	view.detach_player_viewport(vp)
	vp.queue_free()
	for n: CanvasItem in hidden:
		if is_instance_valid(n):
			n.visible = true
	grid["visible"] = old_grid
	view.update_grid()
	if not lighting:
		env["darkness"] = old_dark
		env["ambient"] = old_amb
		view.update_environment()
	return img


static func _light_blockers(ed: MapEditorView) -> Array:
	var out: Array = []
	for o: Variant in ed.arr("object"):
		if o is Dictionary and bool(o.get("blocks_light", false)) and not bool(o.get("gm_only", false)):
			var poly := ed.view.item_outline("object", str(o.get("id", "")))
			if poly.size() >= 3:
				out.append(poly)
	return out


## Proposed file name: "<map>.<ext>", for multi-level maps "<map> - <shown level>.<ext>" so exporting the
## floors one after another does not overwrite the previous one (levels-fix).
static func _default_name(ed: MapEditorView, ext: String) -> String:
	return default_name(ed.doc, ext)


static func default_name(doc: Dictionary, ext: String) -> String:
	var base := str(doc.get("name", I18n.t("Map")))
	if MapLevels.is_multi(doc):
		base += " - " + MapLevels.level_name(doc, MapLevels.active_id(doc))
	return Store.safe_filename(base) + "." + ext


## Multi-level maps: a note naming the exported (shown) level (null for single-level maps).
static func level_note(doc: Dictionary) -> Control:
	if not MapLevels.is_multi(doc):
		return null
	var l := UI.muted(I18n.t("Exports only the shown level “%s”. Switch the level to export the other floors.") % MapLevels.level_name(doc, MapLevels.active_id(doc)), true)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l


static func _add_level_note(box: Control, doc: Dictionary) -> void:
	var n := level_note(doc)
	if n != null:
		n.name = "LevelNote"
		box.add_child(n)
		box.move_child(n, 0)


static func _ppc_row(ed: MapEditorView, value: float) -> Dictionary:
	var sp := UI.spin(16, 512, 1, value, Callable(), " px")
	var info := UI.muted("")
	var upd := func(_v: float = 0.0) -> void:
		var es := export_size(ed.doc, sp.value)
		var s: Vector2i = es["size"]
		info.text = "= %d × %d px" % [s.x, s.y] + ((I18n.t("  (limited to %d px/cell)") % int(es["ppc"])) if float(es["ppc"]) < sp.value else "")
	sp.value_changed.connect(upd)
	upd.call()
	return {"spin": sp, "row": UI.form_row(I18n.t("Pixels per cell"), UI.hbox([sp, info], 8), 130)}

# ================================================================ dialogs

static func uvtt_content(ed: MapEditorView) -> Dictionary:
	var gp := Store.f(ed.doc["grid"].get("px", 100.0), 100.0)
	var ppc := _ppc_row(ed, clampf(roundf(gp), 16.0, 256.0))
	var lighting := UI.check(I18n.t("Bake the lighting into the image"), false)
	lighting.tooltip_text = I18n.t("Off: the image is fully lit, the light sources are exported as data and rendered by the target VTT.")
	var grid := UI.check(I18n.t("Draw the grid into the image"), false)
	var note := UI.muted(I18n.t("Exports the image, walls (line_of_sight), doors (portals), lights and ambient light in the Universal VTT format 0.3 – readable by Foundry, Roll20 importers, Fantasy Grounds, Arkenforge and Owlbear extensions, among others. GM layers, tokens and fog are not exported."), true)
	var box := UI.vbox([ppc["row"], lighting, grid, note], 10)
	_add_level_note(box, ed.doc)   # levels-fix
	var save := func(path: String) -> void:
		export_uvtt(ed, path, {"ppc": (ppc["spin"] as SpinBox).value, "lighting": lighting.button_pressed, "grid": grid.button_pressed})
	var run := func() -> void:
		UI.pick_file(ed, save, "save", ["*.dd2vtt;Universal VTT", "*.uvtt;Universal VTT (Arkenforge)"], I18n.t("Export Universal VTT"), _default_name(ed, "dd2vtt"))
	return {"content": box, "run": run}


static func dialog_uvtt(ed: MapEditorView) -> void:
	if App.is_headless():
		return
	var c := uvtt_content(ed)
	UI.dialog(ed, I18n.t("Export Universal VTT"), UI.margin(c["content"], 8), c["run"], I18n.t("Export …"), 560)


static func export_uvtt(ed: MapEditorView, path: String, opts: Dictionary) -> bool:
	if not path.get_extension().to_lower() in ["dd2vtt", "uvtt", "df2vtt"]:
		path += ".dd2vtt"
	ed.set_job_text(I18n.t("Exporting …"))
	var img := await render_image(ed, opts)
	var png := PackedByteArray()
	var ppg := Store.f(opts.get("ppc", 100.0), 100.0)
	var has_img := img != null and not img.is_empty()
	if has_img:
		ppg = float(export_size(ed.doc, ppg)["ppc"])
	# built here without the picture; encoding, base64 and writing run on a worker (the window and the TV keep going)
	var data := build_uvtt(doc_with_derived(ed), png, ppg, bool(opts.get("lighting", false)), _light_blockers(ed))
	var res := {"ok": false, "bytes": 0}
	await Store.run_async(_write_uvtt.bind(path, data, img if has_img else null, res), "UVTT export")
	var ok := bool(res["ok"])
	if is_instance_valid(ed):
		ed.set_job_text("")
	if not ok:
		App.toast(I18n.t("The file could not be written."), "error")
	elif not has_img:
		App.toast(I18n.t("Universal VTT exported without an image (no renderer available)."), "warning")
	else:
		App.toast(I18n.t("Universal VTT exported: %s (%s)") % [path.get_file(), Store.human_size(int(res["bytes"]))], "success")
	return ok


static func _write_uvtt(path: String, data: Dictionary, img: Image, res: Dictionary) -> void:
	if img != null:
		data["image"] = Marshalls.raw_to_base64(img.save_png_to_buffer())
	var bytes := JSON.stringify(data).to_utf8_buffer()
	res["bytes"] = bytes.size()
	res["ok"] = Store.write_bytes(path, bytes, true)


static func image_content(ed: MapEditorView) -> Dictionary:
	var gp := Store.f(ed.doc["grid"].get("px", 100.0), 100.0)
	var ppc := _ppc_row(ed, clampf(roundf(gp), 16.0, 256.0))
	var fmt := UI.option([[I18n.t("PNG (lossless)"), "png"], ["JPG", "jpg"], ["WebP", "webp"]], "png")
	var quality := UI.slider(0.3, 1.0, 0.05, 0.9)
	var grid := UI.check(I18n.t("Draw the grid"), bool(ed.doc["grid"].get("visible", true)))
	var lighting := UI.check(I18n.t("With lighting and darkness"), true)
	var presets := UI.flow([], 4)
	for v: int in [70, 100, 140, 256]:
		presets.add_child(UI.button("%d px" % v, "", func() -> void: (ppc["spin"] as SpinBox).value = v, "Chip"))
	var note := UI.muted(I18n.t("The image shows the map without GM overlays, tokens and fog – e.g. for printing or for another VTT. 70 px/cell is the Roll20 default, 100 Foundry’s and 256 Dungeondraft’s."), true)
	var box := UI.vbox([UI.form_row(I18n.t("Format"), fmt, 130), ppc["row"], UI.form_row("", presets, 130), UI.form_row(I18n.t("Quality (JPG/WebP)"), quality, 130), grid, lighting, note], 10)
	_add_level_note(box, ed.doc)   # levels-fix
	var save := func(path: String) -> void:
		export_image(ed, path, {"ppc": (ppc["spin"] as SpinBox).value, "grid": grid.button_pressed, "lighting": lighting.button_pressed, "format": str(UI.option_value(fmt)), "quality": quality.value})
	var run := func() -> void:
		var ext := str(UI.option_value(fmt))
		UI.pick_file(ed, save, "save", ["*.%s;%s" % [ext, I18n.t("Image")]], I18n.t("Export image"), _default_name(ed, ext))
	return {"content": box, "run": run}


static func dialog_image(ed: MapEditorView) -> void:
	if App.is_headless():
		return
	var c := image_content(ed)
	UI.dialog(ed, I18n.t("Export as image"), UI.margin(c["content"], 8), c["run"], I18n.t("Export …"), 560)


static func export_image(ed: MapEditorView, path: String, opts: Dictionary) -> bool:
	var ext := str(opts.get("format", "png"))
	if path.get_extension().to_lower() != ext and not (ext == "jpg" and path.get_extension().to_lower() == "jpeg"):
		path += "." + ext
	ed.set_job_text(I18n.t("Exporting …"))
	var img := await render_image(ed, opts)
	if img == null or img.is_empty():
		ed.set_job_text("")
		App.toast(I18n.t("Image export is not possible without graphics output."), "warning")
		return false
	# encoded and written on a worker: the window and the TV keep going
	var err: Variant = await Store.run_async(_write_image.bind(img, path, ext, Store.f(opts.get("quality", 0.9), 0.9)), "image export")
	if is_instance_valid(ed):
		ed.set_job_text("")
	if err != OK:
		App.toast(I18n.t("The image could not be saved."), "error")
		return false
	App.toast(I18n.t("Image exported: %s (%d × %d px)") % [path.get_file(), img.get_width(), img.get_height()], "success")
	return true


static func _write_image(img: Image, path: String, ext: String, quality: float) -> int:
	match ext:
		"jpg":
			img.convert(Image.FORMAT_RGB8)
			return img.save_jpg(path, quality)
		"webp":
			return img.save_webp(path, quality < 0.995, quality)
	return img.save_png(path)


static func dialog_foundry(ed: MapEditorView) -> void:
	if App.is_headless():
		return
	var gp := Store.f(ed.doc["grid"].get("px", 100.0), 100.0)
	var target := UI.spin(16, 512, 1, clampf(roundf(gp), 16.0, 512.0), Callable(), " px")
	var note := UI.muted(I18n.t("Writes all walls, doors and windows as Foundry VTT wall data (JSON array with the fields c / move / sight / light / sound / dir / door / ds). Import it in Foundry, e.g. with a macro calling canvas.scene.createEmbeddedDocuments('Wall', data). The grid size must match the scene in Foundry."), true)
	var box := UI.vbox([UI.form_row(I18n.t("Grid size of the scene"), target, 170), note], 10)
	_add_level_note(box, ed.doc)   # levels-fix
	var save := func(path: String) -> void:
		if path.get_extension().to_lower() != "json":
			path += ".json"
		var walls := build_foundry_walls(doc_with_derived(ed), target.value / maxf(1.0, gp))
		if Store.write_text(path, JSON.stringify(walls, "  ")):
			App.toast(I18n.t("%d wall segments exported.") % walls.size(), "success")
		else:
			App.toast(I18n.t("The file could not be written."), "error")
	var run := func() -> void:
		UI.pick_file(ed, save, "save", ["*.json;" + I18n.t("Foundry walls")], I18n.t("Export Foundry walls"), _default_name(ed, "walls.json"))
	UI.dialog(ed, I18n.t("Export Foundry walls"), UI.margin(box, 8), run, I18n.t("Export …"), 560)
