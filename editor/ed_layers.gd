class_name EdLayers
extends VBoxContainer
## "Layers" tab of the map editor (wave 9, KEY layersedit): the levels of the map above the OUTLINER of the fixed layer
## frame (MapOutliner fed by EdOutlinerSource) — replaces the old layer list + outline. This class also owns every
## undoable layer operation: sub-layers (add / rename / reorder / delete / eye / lock / GM only / opacity / overhead),
## fixed-layer switches (doc.frames), named groups (doc.groups), item moves between sub-layers / groups / fixed
## layers, z order by drag and drop, attachments and mounts.

var ed: MapEditorView
var outline: MapOutliner
var source: EdOutlinerSource
var _levels_fold: VBoxContainer
var _multi := -1


func setup(p_ed: MapEditorView) -> void:
	ed = p_ed
	ed.doc_changed.connect(_check_current)


func _ready() -> void:
	add_theme_constant_override("separation", UI.s(8))
	source = EdOutlinerSource.new(ed, self)
	outline = MapOutliner.new()
	outline.set_source(source)
	var note := UI.muted(tr("Top of the list = top of the map. Walls, lights, sounds and regions are GM aids above all layers."), true)
	note.theme_type_variation = "Small"
	# wave 7 (levels): the map's floors above its layers; wave 9: the outliner fills the rest (the Tree scrolls itself)
	# the levels section is open for multi-level maps and folded for single-level ones (room for the outliner at
	# the minimum window); it follows when the map gains / loses levels, a manual fold stays until then
	_levels_fold = UI.fold(tr("Levels (floors)"), ed.levels.build_section(), MapLevels.is_multi(ed.doc))
	_multi = 1 if MapLevels.is_multi(ed.doc) else 0
	var levels_fold := _levels_fold
	var m := UI.margin(UI.vbox([levels_fold, UI.sep(), UI.label(tr("Layers").to_upper(), "Small"), outline, note], 8), 10)
	m.size_flags_vertical = Control.SIZE_EXPAND_FILL
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	(m.get_child(0) as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(m)


## Rebuild the outliner now (tests; normally coalesced on doc changes).
func rebuild() -> void:
	if outline != null:
		outline.rebuild()


func _check_current() -> void:
	if ed == null or ed.doc.is_empty():
		return
	var m := 1 if MapLevels.is_multi(ed.doc) else 0
	if _levels_fold != null and m != _multi:
		_multi = m
		var c: Collapsible = _levels_fold.get_meta("collapsible")
		if c.is_expanded() != (m == 1):
			(_levels_fold.get_meta("header") as Button).pressed.emit()
	if ed.layer(ed.current_layer).is_empty():
		ed.current_layer = ed.layer_for("object")


## Items per sub-layer id (active level).
func _counts() -> Dictionary:
	var out := {}
	for kind: String in EdOps.LAYER_KINDS:
		for it: Variant in ed.arr(kind):
			if it is Dictionary:
				var l := str(it.get("layer", ""))
				out[l] = int(out.get(l, 0)) + 1
	return out

# ================================================================ sub-layers (undoable)

func set_current(id: String) -> void:
	if ed.layer(id).is_empty():
		return
	ed.current_layer = id
	source.changed.emit()


func toggle(id: String, key: String) -> void:
	var l := ed.layer(id)
	if l.is_empty():
		return
	ed.edit_section(tr("Change layer"), "layers", func() -> void: l[key] = not bool(l.get(key, key == "visible")))


func set_layer_flag(id: String, key: String, value: Variant) -> void:
	var l := ed.layer(id)
	if l.is_empty() or l.get(key) == value:
		return
	ed.edit_section(tr("Change layer"), "layers", func() -> void: l[key] = value)


## Opacity of a sub-layer (0..1); rapid changes (slider drag) merge into one undo step.
func set_layer_opacity(id: String, value: float) -> void:
	var l := ed.layer(id)
	if l.is_empty():
		return
	var v := snappedf(clampf(value, 0.0, 1.0), 0.01)
	if is_equal_approx(Store.f(l.get("opacity", 1.0), 1.0), v):
		return
	ed.edit_section(tr("Layer opacity"), "layers", func() -> void: l["opacity"] = v, "layer-opacity:" + id)


## New sub-layer directly above the active one (or on top of `frame`). Returns its id.
func add_layer(layer_name: String = "", frame: String = "") -> String:
	var layers: Array = ed.doc["layers"]
	var cur := ed.layer(ed.current_layer)
	var f := frame if MapLayers.SUB_FRAMES.has(frame) else (MapLayers.layer_frame(cur) if not cur.is_empty() else "prop")
	var after := ed.current_layer if not cur.is_empty() and MapLayers.layer_frame(cur) == f else ""
	var nm := layer_name if not layer_name.is_empty() else EdOps.next_name(layers, I18n.t("Layer##map"))
	var made := {}
	ed.edit_section(tr("Create layer"), "layers", func() -> void:
		made["l"] = MapLayers.add_sublayer(layers, f, nm, after)
		if not after.is_empty():
			(made["l"] as Dictionary)["overhead"] = bool(cur.get("overhead", false)))
	var id := str((made["l"] as Dictionary)["id"])
	ed.current_layer = id
	source.changed.emit()
	return id


func rename_layer(id: String, new_name: String) -> void:
	var l := ed.layer(id)
	if l.is_empty() or new_name.strip_edges().is_empty():
		return
	ed.edit_section(tr("Rename layer"), "layers", func() -> void: l["name"] = new_name.strip_edges())


func rename_dialog(id: String) -> void:
	if App.is_headless():
		return
	UI.prompt(ed, tr("Rename layer"), tr("Name"), str(ed.layer(id).get("name", "")), func(t: String) -> void: rename_layer(id, t))


## Move a sub-layer up (+1) or down (-1) among the sub-layers of its fixed layer (band).
func move_layer(id: String, dir: int) -> void:
	var layers: Array = ed.doc["layers"]
	var probe: Array = layers.duplicate()
	if not MapLayers.move_sublayer(probe, id, dir):
		return
	ed.edit_section(tr("Reorder layers"), "layers", func() -> void: MapLayers.move_sublayer(layers, id, dir))


## Remove a sub-layer; its content moves to the neighbouring sub-layer of the same fixed layer. The last sub-layer of
## a fixed layer stays (every fixed layer that holds sub-layers keeps one).
func remove_layer(id: String) -> bool:
	var layers: Array = ed.doc["layers"]
	var l := ed.layer(id)
	if l.is_empty():
		return false
	var same := MapLayers.sublayers(layers, MapLayers.layer_frame(l))
	var others: Array[Dictionary] = []
	for s in layers:
		if s is Dictionary and s != l and (MapLayers.layer_frame(s) == MapLayers.layer_frame(l) or (MapLayers.layer_frame(s) in ["map", "prop"] and MapLayers.layer_frame(l) in ["map", "prop"])):
			others.append(s)
	if same.size() <= 1 and others.is_empty():
		App.toast(tr("The last layer cannot be deleted."), "warning")
		return false
	# neighbour: the sub-layer below in the same fixed layer, else above, else a compatible one
	var target := ""
	var idx := same.find(l)
	if idx > 0:
		target = str(same[idx - 1]["id"])
	elif same.size() > 1:
		target = str(same[1]["id"])
	else:
		target = str(others[0]["id"])
	ed.hist.begin(tr("Delete layer"))
	ed.hist.touch_section("layers")
	var moved: Array = []
	for kind: String in EdOps.LAYER_KINDS:
		for it: Variant in ed.arr(kind):
			if it is Dictionary and str(it.get("layer", "")) == id:
				ed.hist.touch(kind, str(it.get("id", "")))
				it["layer"] = target
				moved.append([kind, str(it.get("id", ""))])
	layers.erase(l)
	ed.view.update_layers()
	if moved.size() > EdHistory.BULK:
		ed.view.rebuild()
	else:
		for mv: Array in moved:
			ed.view.update_item(mv[0], mv[1])
	ed.hist.commit()
	if ed.current_layer == id:
		ed.current_layer = target
	source.changed.emit()
	return true


func remove_dialog(id: String) -> void:
	var l := ed.layer(id)
	if l.is_empty():
		return
	var n := int(_counts().get(id, 0))
	if n == 0 or App.is_headless():
		remove_layer(id)
		return
	UI.confirm(ed, tr("Delete layer"), tr("Delete layer “%s”? Its %d items move to the neighbouring layer.") % [str(l.get("name", "")), n], func() -> void: remove_layer(id), tr("Delete"))

# ================================================================ fixed layers (doc.frames)

func frame_toggle(frame: String, key: String) -> void:
	if not MapLayers.FRAME_TOGGLES.has(frame) or not key in ["visible", "locked"]:
		return
	var cur := bool(MapLayers.frame_settings(ed.doc, frame)[key])
	ed.edit_section(tr("Change layer"), "frames", func() -> void: MapLayers.set_frame_setting(ed.doc, frame, key, not cur))


func set_frame_opacity(frame: String, value: float) -> void:
	if not MapLayers.FRAME_OPACITY.has(frame):
		return
	var v := snappedf(clampf(value, 0.0, 1.0), 0.01)
	if is_equal_approx(MapLayers.frame_opacity(ed.doc, frame), v):
		return
	ed.edit_section(tr("Layer opacity"), "frames", func() -> void: MapLayers.set_frame_setting(ed.doc, frame, "opacity", v), "frame-opacity:" + frame)

# ================================================================ groups (doc.groups)

## Members of a group on the shown level: [{kind, id}].
func group_entries(gid: String) -> Array:
	return Array(MapLayers.group_members(ed.doc, gid))


func rename_group(gid: String, new_name: String) -> void:
	if gid.is_empty() or new_name.strip_edges().is_empty():
		return
	ed.edit_section(tr("Rename group"), "groups", func() -> void: MapLayers.ensure_group(ed.doc, gid)["name"] = new_name.strip_edges())


## Group eye / lock (key "visible" | "locked"): hides / locks all of its items at once.
func toggle_group(gid: String, key: String) -> void:
	if gid.is_empty() or not key in ["visible", "locked"]:
		return
	var cur := bool(MapLayers.find_group(ed.doc, gid).get(key, key == "visible"))
	ed.edit_section(tr("Change group"), "groups", func() -> void: MapLayers.ensure_group(ed.doc, gid)[key] = not cur)
	if ed._sanitize_selection():
		ed._selection_updated()


## Copy of a group (items with fresh ids, offset by two snap steps; a named group keeps its name + " (copy)").
func duplicate_group(gid: String) -> Array:
	var members := group_entries(gid)
	if members.is_empty():
		return []
	var ng := Store.new_id()
	var step := EdOps.nudge_step(ed.doc["grid"], true) * 2.0
	var list: Array = []
	var id_map := {}
	for e: Dictionary in members:
		var it := ed.find(str(e["kind"]), str(e["id"]))
		if it.is_empty():
			continue
		var c := EdOps.duplicate_item(str(e["kind"]), it, Vector2(step, step))
		c["group"] = ng
		id_map[str(it.get("id", ""))] = str(c["id"])
		list.append({"kind": e["kind"], "item": c})
	# layersedit-fix: attachments stay inside the copy, never on the original; linking-fix (D13 / D14): through the shared
	# MapAttach.remap_links — a copied squad becomes a NEW squad (the copies never join the original's squad)
	ed._remap_copies(list, id_map)
	ed.hist.begin(tr("Duplicate group"))
	var g := MapLayers.find_group(ed.doc, gid)
	if not g.is_empty():
		ed.hist.touch_section("groups")
		var cg: Dictionary = g.duplicate(true)
		cg["id"] = ng
		cg["name"] = tr("%s (copy)") % str(g.get("name", ""))
		MapLayers.groups_of(ed.doc).append(cg)
	ed.add_items(tr("Duplicate group"), list, false)
	ed.hist.commit()
	var out: Array = list.map(func(x: Dictionary) -> Dictionary: return {"kind": x["kind"], "id": str((x["item"] as Dictionary)["id"])})
	ed.select(out)
	source.changed.emit()
	return out


## Dissolve a group (the items stay, without group).
func ungroup(gid: String) -> void:
	var members := group_entries(gid)
	ed.hist.begin(tr("Ungroup"))
	ed.hist.touch_section("groups")
	var gs := MapLayers.groups_of(ed.doc)
	var g := MapLayers.find_group(ed.doc, gid)
	if not g.is_empty():
		gs.erase(g)
	for e: Dictionary in members:
		var it := ed.find(str(e["kind"]), str(e["id"]))
		if not it.is_empty():
			ed.hist.touch(str(e["kind"]), str(e["id"]))
			it["group"] = ""
	ed.notify_items(members)
	ed.view.update_layers()
	ed.hist.commit()
	source.changed.emit()


## Delete a group with all of its items (one undo step).
func delete_group(gid: String) -> void:
	var members := group_entries(gid)
	ed.hist.begin(tr("Delete group"))
	ed.hist.touch_section("groups")
	var g := MapLayers.find_group(ed.doc, gid)
	if not g.is_empty():
		MapLayers.groups_of(ed.doc).erase(g)
	ed.remove_items(tr("Delete group"), members)
	ed.view.update_layers()
	ed.hist.commit()
	source.changed.emit()


## Put entries into a (new or existing) group; name = "" keeps / gives the default name. Returns the group id.
func group_items(entries: Array, group_name: String = "", gid: String = "") -> String:
	if entries.is_empty():
		return ""
	var g := gid if not gid.is_empty() else Store.new_id()
	ed.hist.begin(tr("Group"))
	ed.hist.touch_section("groups")
	MapLayers.ensure_group(ed.doc, g, group_name)
	for e: Dictionary in entries:
		var it := ed.find(str(e["kind"]), str(e["id"]))
		if not it.is_empty():
			ed.hist.touch(str(e["kind"]), str(e["id"]))
			it["group"] = g
	ed.notify_items(entries)
	ed.hist.commit()
	source.changed.emit()
	return g

# ================================================================ items

## Rename an item: labels / text drawings change their text, notes their title, everything else its name.
func rename_item(kind: String, id: String, new_name: String) -> bool:
	var it := ed.find(kind, id)
	var t := new_name.strip_edges()
	if it.is_empty() or t.is_empty():
		return false
	var key := "name"
	if kind == "note":
		key = "title"
	elif kind == "label" or (kind == "drawing" and str(it.get("kind", "")) == "text"):
		key = "text"
	ed.edit(tr("Rename"), [{"kind": kind, "id": id}], func(d: Dictionary) -> void: d[key] = t)
	return true


## Fixed layer of tokens (character | mount | attachment) / objects (mount | character | attachment | note | "" = its
## sub-layer). Returns the number of items changed.
func set_item_frame(entries: Array, frame: String) -> int:
	var list: Array = []
	for e: Dictionary in entries:
		var kind := str(e["kind"])
		if (kind == "token" and MapLayers.TOKEN_FRAMES.has(frame)) or (kind == "object" and (frame.is_empty() or MapLayers.OBJECT_FRAMES.has(frame))):
			list.append(e)
	ed.edit(tr("Move to layer"), list, func(d: Dictionary) -> void: d["frame"] = frame)
	return list.size()


## Attach tokens / objects to a parent (kind MapAttach.ATTACH | RIDE). One undo step. Returns how many were attached.
func attach_items(entries: Array, parent_kind: String, parent_id: String, kind: String = MapAttach.ATTACH) -> int:
	var parent := ed.find(parent_kind, parent_id)
	if parent.is_empty():
		return 0
	var pool: Array = ed.arr("token") + ed.arr("object")
	var n := 0
	ed.hist.begin(tr("Mount rider") if kind == MapAttach.RIDE else tr("Attach"))
	ed.hist.touch(parent_kind, parent_id)
	var touched: Array = [{"kind": parent_kind, "id": parent_id}]
	for e: Dictionary in entries:
		var it := ed.find(str(e["kind"]), str(e["id"]))
		if it.is_empty() or not str(e["kind"]) in ["token", "object"]:
			continue
		ed.hist.touch(str(e["kind"]), str(e["id"]))
		var ok := MapAttach.mount(pool, it, parent) if kind == MapAttach.RIDE else MapAttach.attach(pool, it, parent, kind)
		if ok:
			n += 1
			touched.append(e)
	ed.notify_items(touched)
	ed.hist.commit()
	if n == 0:
		App.toast(tr("Nothing attached: an item cannot be attached to itself or to one of its own attachments."), "warning")
	source.changed.emit()
	return n


func detach_items(entries: Array) -> int:
	var list: Array = entries.filter(func(e: Dictionary) -> bool: return MapAttach.is_attached(ed.find(str(e["kind"]), str(e["id"]))))
	ed.edit(tr("Detach"), list, func(d: Dictionary) -> void: MapAttach.detach(d))
	source.changed.emit()
	return list.size()

# ================================================================ drag and drop (outliner)

## z pool of a kind inside a sub-layer (items of different pools cannot pass each other).
static func _pool(kind: String) -> String:
	return {"image": "img", "path": "flat", "shape": "flat", "water": "flat", "object": "obj", "roof": "roof", "drawing": "drw", "label": "lbl"}.get(kind, "")


static func _compatible(a: String, b: String) -> bool:
	return a == b or (a in ["map", "prop"] and b in ["map", "prop"])


## What dropping `dragged` on `target` (where -1 above / 0 on / 1 below) would do: {ok, op, …}.
func plan_drop(dragged: Array, target: Dictionary, where: int) -> Dictionary:
	if dragged.is_empty() or target.is_empty():
		return {"ok": false}
	var first: Dictionary = dragged[0]
	var ttype := str(target.get("type", ""))
	var dtype := str(first.get("type", ""))
	if dtype == "sublayer":
		var sl := ed.layer(str(first.get("layer", "")))
		if sl.is_empty():
			return {"ok": false}
		if ttype == "sublayer" and str(target.get("layer", "")) != str(first.get("layer", "")):
			var tl := ed.layer(str(target.get("layer", "")))
			if not tl.is_empty() and _compatible(MapLayers.layer_frame(sl), MapLayers.layer_frame(tl)) and _layer_kinds_fit(str(first["layer"]), MapLayers.layer_frame(tl)):
				return {"ok": true, "op": "layer", "layer": str(first["layer"]), "target": str(target["layer"]), "above": where <= 0}
		if ttype == "frame" and where == 0:
			var f := str(target.get("frame", ""))
			if MapLayers.SUB_FRAMES.has(f) and _compatible(MapLayers.layer_frame(sl), f) and _layer_kinds_fit(str(first["layer"]), f):
				return {"ok": true, "op": "layer_frame", "layer": str(first["layer"]), "frame": f}
		return {"ok": false}
	if dtype == "group":
		if ttype == "sublayer" and where == 0:
			var entries := _group_entries_in_layer(str(first.get("group", "")), str(first.get("layer", "")))
			var tl2 := ed.layer(str(target.get("layer", "")))
			if not tl2.is_empty() and entries.all(func(e: Dictionary) -> bool: return MapLayers.can_hold(tl2, str(e["kind"]))):
				return {"ok": true, "op": "items", "entries": entries, "set": {"layer": str(target["layer"])}}
		return {"ok": false}
	# items
	var entries2: Array = []
	for d: Variant in dragged:
		if d is Dictionary and str((d as Dictionary).get("type", "")) == "item":
			entries2.append({"kind": str(d["kind"]), "id": str(d["id"])})
	if entries2.is_empty():
		return {"ok": false}
	match ttype:
		"sublayer":
			var tl3 := ed.layer(str(target.get("layer", "")))
			if where == 0 and not tl3.is_empty() and entries2.all(func(e: Dictionary) -> bool: return MapLayers.can_hold(tl3, str(e["kind"]))):
				return {"ok": true, "op": "items", "entries": entries2, "set": {"layer": str(target["layer"]), "group": "", "frame": ""}}
		"group":
			var tl4 := ed.layer(str(target.get("layer", "")))
			if where == 0 and not tl4.is_empty() and entries2.all(func(e: Dictionary) -> bool: return MapLayers.can_hold(tl4, str(e["kind"]))):
				return {"ok": true, "op": "items", "entries": entries2, "set": {"layer": str(target["layer"]), "group": str(target["group"]), "frame": ""}}
		"frame":
			var f2 := str(target.get("frame", ""))
			if where != 0:
				return {"ok": false}
			if MapLayers.TOKEN_FRAMES.has(f2) or f2 == "note":
				if entries2.all(func(e: Dictionary) -> bool: return str(e["kind"]) == "object" or (str(e["kind"]) == "token" and f2 != "note")):
					return {"ok": true, "op": "frame", "entries": entries2, "frame": f2}
			elif MapLayers.SUB_FRAMES.has(f2):
				var layers: Array = ed.doc.get("layers", [])
				var ok := true
				for e: Dictionary in entries2:
					var lid := MapLayers.layer_for_kind(MapLayers.sublayers(layers, f2), str(e["kind"]), ed.current_layer)
					if lid.is_empty():
						ok = false
				if ok:
					return {"ok": true, "op": "to_frame", "entries": entries2, "frame": f2}
		"item":
			var tk := str(target.get("kind", ""))
			var tid := str(target.get("id", ""))
			if entries2.any(func(e: Dictionary) -> bool: return str(e["kind"]) == tk and str(e["id"]) == tid):
				return {"ok": false}
			var titem := ed.find(tk, tid)
			if titem.is_empty():
				return {"ok": false}
			if tk == "token" or (tk == "object" and MapLayers.OBJECT_FRAMES.has(str(titem.get("frame", "")))):
				var tf := MapLayers.item_frame(tk, titem, [])
				if entries2.all(func(e: Dictionary) -> bool: return str(e["kind"]) == "object" or (str(e["kind"]) == "token" and tf != "note")):
					return {"ok": true, "op": "frame", "entries": entries2, "frame": tf}
				return {"ok": false}
			if not tk in EdOps.LAYER_KINDS:
				return {"ok": false}
			var tl5 := ed.layer(str(titem.get("layer", "")))
			if tl5.is_empty() or not entries2.all(func(e: Dictionary) -> bool: return MapLayers.can_hold(tl5, str(e["kind"]))):
				return {"ok": false}
			return {"ok": true, "op": "order", "entries": entries2, "target_kind": tk, "target_id": tid, "above": where <= 0,
				"set": {"layer": str(titem.get("layer", "")), "group": str(titem.get("group", "")), "frame": ""}}
	return {"ok": false}


func _layer_kinds_fit(layer_id: String, frame: String) -> bool:
	for kind: String in EdOps.LAYER_KINDS:
		for it: Variant in ed.arr(kind):
			if it is Dictionary and str((it as Dictionary).get("layer", "")) == layer_id and not (MapLayers.KIND_FRAMES.get(kind, []) as Array).has(frame):
				return false
	return true


func _group_entries_in_layer(gid: String, layer_id: String) -> Array:
	var out: Array = []
	for e: Dictionary in MapLayers.group_members(ed.doc, gid):
		if str(ed.find(str(e["kind"]), str(e["id"])).get("layer", "")) == layer_id:
			out.append(e)
	return out


## Carry out a plan_drop() result (one undo step).
func apply_drop(plan: Dictionary) -> bool:
	if not bool(plan.get("ok", false)):
		return false
	var layers: Array = ed.doc["layers"]
	match str(plan["op"]):
		"layer":
			ed.edit_section(tr("Reorder layers"), "layers", func() -> void: MapLayers.place_sublayer(layers, str(plan["layer"]), str(plan["target"]), bool(plan["above"])))
		"layer_frame":
			ed.edit_section(tr("Reorder layers"), "layers", func() -> void:
				var l := MapLayers.find_layer(layers, str(plan["layer"]))
				var top := MapLayers.sublayers(layers, str(plan["frame"]))
				if not top.is_empty():
					MapLayers.place_sublayer(layers, str(plan["layer"]), str(top[top.size() - 1]["id"]), true)
				else:
					l["frame"] = str(plan["frame"])
					l["overhead"] = false)
		"items":
			var setv: Dictionary = plan["set"]
			ed.edit(tr("Move to layer"), plan["entries"], func(d: Dictionary) -> void:
				for k: String in setv:
					if k != "frame" or d.has("frame"):
						d[k] = setv[k])
		"frame":
			set_item_frame(plan["entries"], str(plan["frame"]))
		"to_frame":
			var subs := MapLayers.sublayers(layers, str(plan["frame"]))
			var kinds := {}
			for e: Dictionary in plan["entries"]:
				kinds[str(e["id"])] = str(e["kind"])
			ed.edit(tr("Move to layer"), plan["entries"], func(d: Dictionary) -> void:
				d["layer"] = MapLayers.layer_for_kind(subs, str(kinds.get(str(d.get("id", "")), "")), ed.current_layer)
				if d.has("frame"):
					d["frame"] = ""
				if d.has("group"):
					d["group"] = "")
		"order":
			_apply_order(plan)
	source.changed.emit()
	return true


## Move entries next to a target item in its sub-layer + group, and into the z position right above / below it.
func _apply_order(plan: Dictionary) -> void:
	var setv: Dictionary = plan["set"]
	var tk := str(plan["target_kind"])
	var tid := str(plan["target_id"])
	var above := bool(plan["above"])
	var lid := str(setv["layer"])
	ed.hist.begin(tr("Change order"))
	var changed: Array = []
	for e: Dictionary in plan["entries"]:
		var it := ed.find(str(e["kind"]), str(e["id"]))
		if it.is_empty():
			continue
		ed.hist.touch(str(e["kind"]), str(e["id"]))
		it["layer"] = lid
		if it.has("group") or not str(setv.get("group", "")).is_empty():
			it["group"] = setv.get("group", "")
		if it.has("frame"):
			it["frame"] = ""
		changed.append(e)
	var pool := _pool(tk)
	var moving: Array = (plan["entries"] as Array).filter(func(e: Dictionary) -> bool: return _pool(str(e["kind"])) == pool)
	if not moving.is_empty():
		if tk in EdOps.Z_KINDS:
			# renumber the z stack of this pool in the sub-layer: target ± the moved items
			var stack: Array = []
			for kind: String in ["path", "shape", "water"] if pool == "flat" else [tk]:
				for it2: Variant in ed.arr(kind):
					if it2 is Dictionary and str((it2 as Dictionary).get("layer", "")) == lid:
						stack.append({"kind": kind, "item": it2})
			var mk := {}
			for e: Dictionary in moving:
				mk[str(e["kind"]) + ":" + str(e["id"])] = true
			stack.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Store.i((a["item"] as Dictionary).get("z", 0)) < Store.i((b["item"] as Dictionary).get("z", 0)))
			var rest: Array = stack.filter(func(x: Dictionary) -> bool: return not mk.has(str(x["kind"]) + ":" + str((x["item"] as Dictionary)["id"])))
			var mv: Array = stack.filter(func(x: Dictionary) -> bool: return mk.has(str(x["kind"]) + ":" + str((x["item"] as Dictionary)["id"])))
			var ti := -1
			for i in rest.size():
				if str(rest[i]["kind"]) == tk and str((rest[i]["item"] as Dictionary)["id"]) == tid:
					ti = i
			if ti >= 0:
				var at := ti + 1 if above else ti
				for i in mv.size():
					rest.insert(at + i, mv[i])
				for i in rest.size():
					var x: Dictionary = rest[i]
					if Store.i((x["item"] as Dictionary).get("z", 0)) != i:
						ed.hist.touch(str(x["kind"]), str((x["item"] as Dictionary)["id"]))
						(x["item"] as Dictionary)["z"] = i
						changed.append({"kind": x["kind"], "id": str((x["item"] as Dictionary)["id"])})
		else:
			# images / drawings: order of the document array (bottom -> top), "above" = after the target
			var arr := ed.arr(tk)
			var taken: Array = []
			for e: Dictionary in moving:
				var it3 := ed.find(str(e["kind"]), str(e["id"]))
				if not it3.is_empty():
					taken.append(it3)
			for t: Variant in taken:
				arr.erase(t)
			var tpos := -1
			for i in arr.size():
				if arr[i] is Dictionary and str((arr[i] as Dictionary).get("id", "")) == tid:
					tpos = i
			var ins := (tpos + 1 if above else tpos) if tpos >= 0 else arr.size()
			for t: Variant in taken:
				arr.insert(ins, t)
				ins += 1
	ed.notify_items(changed)
	if tk in ["image", "drawing"]:
		ed.view.update_layers()
	ed.hist.commit()
