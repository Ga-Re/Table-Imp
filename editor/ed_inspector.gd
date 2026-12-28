class_name EdInspector
extends ScrollContainer
## Inspector tab: properties of the selection. One item → full form of its kind (undoable,
## rapid edits merge into one undo step); several → common actions; nothing → map summary.

var ed: MapEditorView
var _box: VBoxContainer
var _form: EdForm
var _sig := "-"
var _stale := true
var _origin := ""   # wave 12 (overlay): origin of the single selection when the form was built (scene mode)

## Tool that edits the geometry of a wave 3 kind.
const DECOR_TOOLS := {"path": "path", "shape": "floor", "water": "water", "roof": "roof", "label": "text", "trace": "trace"}


func setup(p_ed: MapEditorView) -> void:
	ed = p_ed
	ed.selection_changed.connect(_queue)
	ed.doc_changed.connect(_on_doc_changed)
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree() and _stale:
			rebuild())


func _ready() -> void:
	SoftEdge.on(self)
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_box = UI.vbox([], 10)
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var m := UI.margin(_box, 12)
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(m)


func _signature() -> String:
	if ed.doc.is_empty():
		return ""
	if ed.sel.size() == 1:
		return str(ed.sel[0]["kind"]) + ":" + str(ed.sel[0]["id"])
	if ed.sel.is_empty():
		return "none"
	return "multi:%d" % ed.sel.size()


func _queue() -> void:
	_stale = true
	if is_visible_in_tree():
		_rebuild_if_changed.call_deferred()


func _rebuild_if_changed() -> void:
	if _stale and _signature() != _sig:
		rebuild()
	elif _form != null and is_instance_valid(_form):
		_form.refresh()
	_stale = false


func _on_doc_changed() -> void:
	if not is_visible_in_tree():
		_stale = true
		return
	if _signature() != _sig or ed.sel.is_empty() or (ed.sel.size() == 1 and ed.scene.active() and ed.scene.origin(str(ed.sel[0]["kind"]), str(ed.sel[0]["id"])) != _origin):
		rebuild.call_deferred()
	elif _form != null and is_instance_valid(_form) and not _has_text_focus():
		_form.refresh()


func _has_text_focus() -> bool:
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	return f != null and (f is LineEdit or f is TextEdit) and is_ancestor_of(f)


func rebuild() -> void:
	if _box == null or ed == null:
		return
	_stale = false
	_sig = _signature()
	UI.clear(_box)
	_form = null
	if ed.doc.is_empty():
		return
	if ed.sel.is_empty():
		_build_map()
	elif ed.sel.size() == 1:
		_build_single(str(ed.sel[0]["kind"]), str(ed.sel[0]["id"]))
	else:
		_build_multi()


func _head(icon: String, title: String, sub: String = "") -> void:
	var t := UI.h3(title)
	t.clip_text = true
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var v := UI.vbox([t], 0)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not sub.is_empty():
		v.add_child(UI.label(sub, "Small"))
	_box.add_child(UI.hbox([UI.icon_rect(icon, 22, AppTheme.ACCENT), v], 10))
	_box.add_child(UI.sep())

# ---------------------------------------------------------------- nothing selected

func _build_map() -> void:
	var d := ed.doc
	var gp := maxf(1.0, Store.f(d["grid"].get("px", 100.0), 100.0))
	var size := Store.v2(d.get("size", [0, 0]))
	_head("map", str(d.get("name", tr("Map"))), tr("%s × %s cells · %d × %d px") % [EdOps.num(size.x / gp, 0.1), EdOps.num(size.y / gp, 0.1), int(size.x), int(size.y)])
	if ed.scene.active():   # wave 12 (overlay): the scene, its changes, the removed map items (restorable)
		_box.add_child(ed.scene.summary_card())
	if MapLevels.is_multi(d):
		var lvl := UI.button(I18n.t("Level: %s##floor") % MapLevels.level_label(d, MapLevels.active_id(d)), "layers", func() -> void: ed.levels.show_manager(), "Flat", tr("Levels of this map – manage them in the Layers tab"))
		lvl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		lvl.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_box.add_child(lvl)
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", UI.s(16))
	g.add_theme_constant_override("v_separation", UI.s(4))
	for kind: String in MapView.ALL_KINDS:
		var n := ed.arr(kind).size()
		if n == 0 and MapItems.is_kind(kind):
			continue
		var row := UI.hbox([UI.icon_rect(EdOps.kind_icon(kind), 14, AppTheme.MUTED), UI.label(EdOps.kind_plural(kind), "Muted")], 6)
		row.custom_minimum_size.x = UI.s(130)
		g.add_child(row)
		g.add_child(UI.label(str(n)))
	_box.add_child(g)
	_box.add_child(UI.flow([
		UI.button(tr("Map settings …"), "sliders-horizontal", func() -> void: ed.show_map_properties()),
		UI.button(tr("Grid"), "grid-3x3", func() -> void: ed.show_map_properties("grid")),
		UI.button(tr("Light & environment"), "lightbulb", func() -> void: ed.set_tool("light")),
	], 6))
	var note := UI.muted(tr("Nothing selected. Click an item with the select tool (V) – its properties appear here."), true)
	note.theme_type_variation = "Small"
	_box.add_child(note)

# ---------------------------------------------------------------- one item

func _item_title(kind: String, it: Dictionary) -> String:
	return title_of(kind, it)


## Display title of a map item (name, asset name, door type, text …; else the kind label).
static func title_of(kind: String, it: Dictionary) -> String:
	var nm := str(it.get("name", it.get("title", "")))
	if nm.is_empty() and it.has("asset_id"):
		nm = MapAssets.item_name(str(it.get("asset_id", "")))
	if kind == "wall" and int(it.get("door", 0)) != Model.DOOR_NONE:
		return I18n.t("Secret door") if int(it.get("door", 0)) == Model.DOOR_SECRET else I18n.t("Door")
	if kind == "wall" and str(it.get("preset", "")) == "window" and str(it.get("name", "")).is_empty():
		return I18n.t("Window")
	if kind == "drawing" and str(it.get("kind", "")) == "text":
		nm = str(it.get("text", ""))
	if kind == "label":
		nm = str(it.get("text", "")).split("\n")[0]
	return nm if not nm.is_empty() else EdOps.kind_label(kind)


func _build_single(kind: String, id: String) -> void:
	var it := ed.find(kind, id)
	if it.is_empty():
		return
	var sub := EdOps.kind_label(kind)
	match kind:
		"path":
			var cl := MapPathMesh.length(MapItems.curve(kind, it), bool(it.get("closed", false))) / maxf(1.0, ed.view.get_cell_px())
			sub = tr("Path · %d points · %s cells long") % [MapItems.points(it).size(), EdOps.num(cl, 0.1)]
		"shape", "water", "roof":
			var b := MapItems.bounds(kind, it, ed.view.get_cell_px()).size / maxf(1.0, ed.view.get_cell_px())
			sub = "%s · %s × %s" % [EdOps.kind_label(kind), EdOps.num(b.x, 0.1), EdOps.num(b.y, 0.1)]
		"wall":
			var p := EdOps.pts(it)
			var cells := EdOps.polyline_length(p, bool(it.get("closed", false))) / maxf(1.0, ed.view.get_cell_px())
			sub = tr("%d points · %s cells long") % [p.size(), EdOps.num(cells, 0.1)]
		"region":
			sub = tr("Region · %d corners") % EdOps.pts(it).size()
		"image":
			sub = tr("Video map") if MapAssets.kind(str(it.get("asset_id", ""))) == "video" else tr("Map image")
		"stair":
			var tgt := MapLevels.stair_target(ed.doc, it)
			sub = (tr("%s to “%s”") % [MapLevels.stair_kind_label(str(it.get("kind", "stairs"))), MapLevels.level_name(ed.doc, str(tgt["level"]))]) if not tgt.is_empty() else tr("No target level")
	_head(EdOps.kind_icon(kind), _item_title(kind, it), sub)
	# wave 12 (overlay): scene mode — where the item comes from (+ "Back to the map's version")
	_origin = ""
	if ed.scene.active():
		_origin = ed.scene.origin(kind, id)
		_box.add_child(ed.scene.origin_row(kind, id))
	_form = EdForm.new()
	_form.getter = func(path: String) -> Variant:
		if kind == "wall" and path == "preset":
			return EdOps.matching_preset(ed.find(kind, id))
		return EdForm.get_value(ed.find(kind, id), path)
	_form.setter = func(path: String, value: Variant) -> void:
		ed.edit(tr("Change %s") % EdOps.kind_inline(kind), [{"kind": kind, "id": id}], func(d: Dictionary) -> void:
			if kind == "wall" and path == "preset":
				EdOps.apply_preset(d, str(value))
			elif kind == "token" and path == "asset_id":
				TokenArt.set_own(d, str(value))   # token art (A3): a picture chosen by hand stays when its source's art changes
			else:
				EdForm.set_value(d, path, value.duplicate(true) if (value is Array or value is Dictionary) else value)
				if kind == "wall":
					var mp := EdOps.matching_preset(d)
					if not mp.is_empty():
						d["preset"] = mp, kind + ":" + id + ":" + path)
		if path == "layer" and kind in ["image", "drawing"]:
			ed.view.update_layers()
		if kind == "wall":
			_form.refresh.call_deferred()
	var actions: Array = []
	match kind:
		"object":
			EdForms.object(_form, ed.layer_items(["object"]))
			_asset_rows("object", id)
			if MapAssets.kind(str(it.get("asset_id", ""))) == "composite":
				actions.append(UI.button(tr("Open in the asset editor"), "component", func() -> void: App.navigate("asset_editor", {"asset_id": str(ed.find(kind, id).get("asset_id", ""))})))
			actions.append(_align_button(kind, id))   # wave 11 (fiteditor)
		"image":
			EdForms.image(_form, ed.layer_items(["image"]))
			if MapAssets.kind(str(it.get("asset_id", ""))) == "video":
				_form.check(tr("Play the sound of the video map"), "video_audio")
			_asset_rows("image", id)
			actions.append(ed.scene.fit_button(func() -> void: (ed.get_tool("image") as EdTool).call("fit_map_to_image", id)))
			actions.append(_align_button(kind, id))   # wave 11 (fiteditor)
		"wall":
			EdForms.wall(_form)
			if int(it.get("door", 0)) != Model.DOOR_NONE or str(it.get("preset", "")) == "window":
				var door_btn := UI.button(tr("Align to grid"), "grid-3x3", func() -> void:
					if not ed.align_door_to_grid(id):
						App.toast(tr("The door already sits on the grid.")), "", tr("Move the door ends onto the grid (the wall next to it follows)"))
				if not ed.doors_snap_to_grid():   # wave 11 (KEY iso): disabled with the reason
					door_btn.disabled = true
					door_btn.tooltip_text = I18n.t(MapGeo.WHY_ISO_DOORS)
				actions.append(door_btn)
			actions.append(UI.button(tr("Edit points"), "pen-tool", func() -> void:
				ed.set_tool("wall")
				(ed.get_tool("wall") as EdTool).call("set_mode", "edit")
				ed.select([{"kind": "wall", "id": id}])))
		"light":
			EdForms.light(_form)
		"sound":
			EdForms.sound(_form)
		"token":
			EdForms.token(_form)
			EdForms.token_light(_form)
			_asset_rows("token", id)
			actions.append(UI.button(tr("Rotate 90° left"), "rotate-ccw", func() -> void: ed.rotate_tokens([{"kind": "token", "id": id}], -90.0), "", "⇧R"))
			actions.append(UI.button(tr("Rotate 90° right"), "rotate-cw", func() -> void: ed.rotate_tokens([{"kind": "token", "id": id}], 90.0), "", "R"))
			var cid := str(it.get("character_id", ""))
			if not cid.is_empty():
				actions.append(UI.button(tr("Open character"), "user", func() -> void: App.navigate("wiki", {"character_id": cid})))
		"region":
			EdForms.region(_form)
		"drawing":
			EdForms.drawing(_form, ed.layer_items(["drawing"]), true)
			_form.multiline(tr("Text"), "text", 60.0, tr("text drawings only"))
		"path":
			EdForms.path(_form, ed.layer_items(["path"]))
		"shape":
			EdForms.shape(_form, ed.layer_items(["shape"]))
		"water":
			EdForms.water(_form, ed.layer_items(["water"]))
		"roof":
			EdForms.roof(_form, ed.layer_items(["roof"]))
		"label":
			EdForms.label(_form, ed.layer_items(["label"]))
		"trace":
			EdForms.trace(_form)
		"stair":
			_form.text(tr("Name"), "name", tr("e.g. Spiral stairs"))
			var kinds: Array = []
			for k: String in MapLevels.STAIR_KINDS:
				kinds.append([MapLevels.stair_kind_label(k), k])
			_form.option(tr("Kind"), "kind", kinds)
			_form.spin(tr("Size"), "size", 0.5, 6.0, 0.5, tr(" cells"))
			var lv: Array = []
			for lid in MapLevels.ids(ed.doc):
				if lid != MapLevels.active_id(ed.doc):
					lv.append([MapLevels.level_name(ed.doc, lid), lid])
			_form.option(tr("Leads to"), "target_level", lv)
			_form.note(tr("Moving this end does not move the other one. A token arrives at the other end (or at the stored point if it was deleted)."))
			actions.append(UI.button(tr("Go to the other end"), "layers", func() -> void: ed.go_to_stair_target(id)))
		"note":
			EdForms.note(_form)
			actions.append(UI.button(tr("Open linked note"), "notebook-pen", func() -> void: (ed.get_tool("note") as EdTool).call("open_linked_note", id)))
			actions.append(UI.button(tr("Create as note"), "file-plus", func() -> void: (ed.get_tool("note") as EdTool).call("create_linked_note", id)))
	if DECOR_TOOLS.has(kind):
		var tid := str(DECOR_TOOLS[kind])
		actions.append(UI.button(tr("Edit with the tool"), "pen-tool", func() -> void:
			ed.set_tool(tid)
			ed.select([{"kind": kind, "id": id}]), "", tr("Switch to the matching tool to move, insert and delete points")))
	if not str(it.get("group", "")).is_empty():
		actions.append(UI.button(tr("Select group"), "group", func() -> void: ed.select(ed.group_members(kind, id))))
	if kind in ["object", "image", "token"] and Library.has_item(str(it.get("asset_id", ""))):
		var aid := str(it.get("asset_id", ""))
		actions.append(UI.button(tr("Edit defaults …"), "sliders-horizontal", func() -> void: ed.assets.edit_defaults([aid]), "", tr("Defaults of the library picture for new copies (layer, visibility, lock, rotation, size, label)")))
	_box.add_child(_form)
	if kind in ["object", "token"]:
		_box.add_child(ed.links.inspector_section(kind, id))   # wave 10 (linking): constraints (D13) + squad (D14)
	actions.append(UI.button(tr("Centre view"), "scan", func() -> void: _focus(kind, id), "", tr("Centre the view on this item")))
	actions.append(UI.button(tr("Duplicate"), "copy", ed.duplicate_selection, "", "⌘D"))
	actions.append(UI.button(tr("Delete"), "trash-2", ed.delete_selection, "", tr("Del")))
	_box.add_child(UI.sep())
	_box.add_child(UI.flow(actions, 6))
	if MapLevels.is_multi(ed.doc):
		_box.add_child(ed.levels.transfer_row())


## wave 10 (assets): fixed layer (with conversions), label, GM note, flip, hidden — for objects, map images, tokens.
func _asset_rows(kind: String, id: String) -> void:
	var it := ed.find(kind, id)
	var cur := ed.assets.frame_of(kind, it)
	var items: Array = []
	for f: String in LibDefaults.FRAMES:
		items.append([MapLayers.label(f), f])
	var opt := UI.option(items, cur if LibDefaults.FRAMES.has(cur) else null, func(v: Variant) -> void: _to_layer(kind, id, str(v)))
	for i in LibDefaults.FRAMES.size():
		opt.set_item_icon(i, UI.icon(MapLayers.icon(LibDefaults.FRAMES[i]), 14))
	opt.tooltip_text = tr("The fixed layer this item shows on. Pictures and tokens convert when needed (a picture on Characters can become a token).")
	_form.add(UI.form_row(tr("Fixed layer"), opt, _form.label_width))
	if kind == "image":
		_form.text(tr("Name"), "name", tr("optional"))
		var flips := UI.hbox([], 12)
		_form.add(flips)
		var c1 := _form.check(tr("Flip horizontally"), "flip_h")
		var c2 := _form.check(tr("Vertically"), "flip_v")
		_form.remove_child(c1)
		_form.remove_child(c2)
		flips.add_child(c1)
		flips.add_child(c2)
		_form.check(tr("Hidden from the players (GM only)"), "gm_only")
	elif kind == "token":
		var tflips := UI.hbox([], 12)
		_form.add(tflips)
		var t1 := _form.check(tr("Flip horizontally"), "flip_h")
		var t2 := _form.check(tr("Vertically"), "flip_v")
		_form.remove_child(t1)
		_form.remove_child(t2)
		tflips.add_child(t1)
		tflips.add_child(t2)
	if kind != "token":
		_form.text(tr("Label on the map"), "label", tr("none – shown under the picture"))
	_form.multiline(tr("GM note"), "gm_note", 60.0, tr("only you see it – never the TV"))


func _to_layer(kind: String, id: String, frame: String) -> void:
	var it := ed.find(kind, id)
	if it.is_empty() or ed.assets.frame_of(kind, it) == frame:
		return
	var picture := kind in ["object", "image"] and MapAssets.kind(str(it.get("asset_id", ""))) == "image"
	if frame == "character" and picture and ed.allows_tokens():   # F1: the map editor makes a picture, never a token
		UI.context_menu(self, [
			[tr("Token (initiative, HP, vision)"), "swords", func() -> void: ed.assets.to_layer([{"kind": kind, "id": id}], frame, LibDrop.CHAR_TOKEN)],
			[tr("Picture"), "image", func() -> void: ed.assets.to_layer([{"kind": kind, "id": id}], frame, LibDrop.CHAR_PICTURE)],
		])
		return
	ed.assets.to_layer([{"kind": kind, "id": id}], frame)


## wave 11 (fiteditor, M3): "Align map …" — the 3-step alignment tool (its own lock is lifted inside the session).
func _align_button(kind: String, id: String) -> Button:
	var b := UI.button(tr("Align map …"), "crosshair", func() -> void: ed.begin_align(kind, id), "", tr("Fit the picture's own grid exactly onto the map grid: offset, size, refine (3 steps)"))
	b.disabled = not ed.align_possible(kind, id)
	return b


func _focus(kind: String, id: String) -> void:
	var b := ed.view.item_bounds(kind, id)
	if b.size.length() < 4.0:
		ed.view.center_on(Store.v2(ed.find(kind, id).get("pos", [0, 0])))
	else:
		ed.view.fit_rect(b.grow(ed.view.get_cell_px() * 2.0))

# ---------------------------------------------------------------- several items

func _build_multi() -> void:
	var counts := {}
	for s in ed.sel:
		counts[s["kind"]] = int(counts.get(s["kind"], 0)) + 1
	var parts: PackedStringArray = []
	for k: String in counts:
		parts.append(EdOps.count_label(int(counts[k]), k))
	_head("mouse-pointer-2", tr("%d items selected") % ed.sel.size(), ", ".join(parts))
	_box.add_child(UI.flow([
		UI.button(tr("Duplicate"), "copy", ed.duplicate_selection, "", "⌘D"),
		UI.button(tr("Bring forward"), "arrow-up", func() -> void: ed.reorder_selection(true), "", "]"),
		UI.button(tr("Send backward"), "arrow-down", func() -> void: ed.reorder_selection(false), "", "["),
		UI.button(tr("Lock"), "lock", func() -> void: ed.set_locked_selection(true)),
		UI.button(tr("Unlock"), "lock-open", func() -> void: ed.set_locked_selection(false)),
		UI.button(tr("Delete"), "trash-2", ed.delete_selection, "", tr("Del")),
		UI.button(tr("Group"), "group", func() -> void: ed.group_selection(true), "", "⌘G"),
		UI.button(tr("Ungroup"), "ungroup", func() -> void: ed.group_selection(false), "", "⇧⌘G"),
		UI.button(tr("Save as prefab …"), "package", func() -> void: ed.set_tool("prefab")),
	], 6))
	# wave 10 (linking, D14): tokens / objects of the selection can form a squad (they move together)
	var linkable: Array = ed.sel.filter(func(s: Dictionary) -> bool: return str(s["kind"]) in ["token", "object"])
	if linkable.size() > 1:
		var sqs := {}
		for e: Dictionary in linkable:
			sqs[MapAttach.squad_of(ed.find(str(e["kind"]), str(e["id"])))] = true
		var one: String = sqs.keys()[0] if sqs.size() == 1 else ""
		if one.is_empty():
			_box.add_child(UI.button(tr("Form a squad of the %d selected") % linkable.size(), "flag", func() -> void: ed.links.make_squad(linkable), "",
				tr("Members of a squad move together (and their attachments with them).")))
		else:
			_box.add_child(UI.hbox([UI.label(tr("Squad “%s”") % one, "Small"),
				UI.button(tr("Dissolve"), "x", func() -> void: ed.links.dissolve(one), "Flat")], 6))
	# shared properties of homogeneous selections
	if counts.size() == 1:
		var kind := str(counts.keys()[0])
		var entries: Array = ed.sel.duplicate()
		var first := ed.find(kind, str(entries[0]["id"]))
		var f := EdForm.new()
		f.getter = func(path: String) -> Variant: return EdForm.get_value(ed.find(kind, str(entries[0]["id"])), path)
		f.setter = func(path: String, value: Variant) -> void:
			ed.edit(tr("Change %s") % EdOps.kind_inline(kind, true), entries, func(d: Dictionary) -> void:
				if kind == "wall" and path == "preset":
					EdOps.apply_preset(d, str(value))
				else:
					EdForm.set_value(d, path, value.duplicate(true) if (value is Array or value is Dictionary) else value), "multi:" + path)
		f.title(tr("Shared properties"))
		match kind:
			"object":
				EdForms.object(f, ed.layer_items(["object"]), false)
			"wall":
				var items: Array = []
				for p: String in Model.WALL_PRESETS:
					items.append([tr(str(Model.WALL_PRESETS[p]["label"])), p])
				f.chips("preset", items)
			"light":
				EdForms.light(f, false)
			"sound":
				EdForms.sound(f, false)
			"drawing":
				EdForms.drawing(f, ed.layer_items(["drawing"]))
			"token":
				f.spin(tr("Size"), "size", 0.25, 12.0, 0.25, tr(" cells"))
				f.option(tr("Disposition"), "disposition", EdOps.tr_items(EdForms.DISPOSITIONS))
				f.check(tr("Hidden (GM only)"), "hidden")
			"region":
				f.check(tr("Revealed at the start"), "revealed")
			"path":
				EdForms.path(f, ed.layer_items(["path"]), false)
			"shape":
				EdForms.shape(f, ed.layer_items(["shape"]), false)
			"water":
				EdForms.water(f, ed.layer_items(["water"]), false)
			"roof":
				EdForms.roof(f, ed.layer_items(["roof"]), false)
			"label":
				EdForms.label(f, ed.layer_items(["label"]), false, false)
		if not first.is_empty() and f.get_child_count() > 1:
			_box.add_child(f)
			_form = f
	if MapLevels.is_multi(ed.doc):
		_box.add_child(ed.levels.transfer_row())
	if ed.sel.any(func(s: Dictionary) -> bool: return s["kind"] in EdOps.LAYER_KINDS):
		var sel_kinds: Array = []
		for sk: Dictionary in ed.sel:
			if str(sk["kind"]) in EdOps.LAYER_KINDS and not sel_kinds.has(str(sk["kind"])):
				sel_kinds.append(str(sk["kind"]))
		var lay := UI.option(ed.layer_items(sel_kinds), ed.current_layer)
		lay.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_box.add_child(UI.label(tr("Move to layer").to_upper(), "Small"))
		_box.add_child(UI.hbox([lay, UI.button(tr("Move"), "layers", func() -> void: ed.move_selection_to_layer(str(UI.option_value(lay))))], 6))
