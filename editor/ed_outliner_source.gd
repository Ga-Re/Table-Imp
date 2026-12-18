class_name EdOutlinerSource
extends MapOutlinerSource
## Map editor data of the outliner (wave 9, KEY layersedit): the fixed layers of the shown level, their sub-layers,
## groups and items, read from MapEditorView.doc; every change goes through the undoable operations of EdLayers.

## Order of the kinds inside one sub-layer, top -> bottom (MapView: labels, drawings, roofs, objects, flat, images).
const ORDER: Array[String] = ["label", "drawing", "roof", "object", "path", "shape", "water", "image"]
const TOKEN_ICONS := {"pc": "user", "npc": "users", "monster": "skull", "marker": "flag"}

var ed: MapEditorView
var ops: EdLayers
## layersedit-fix: frame of the last live opacity tick (slider drag) — the document change of that frame does not rebuild
## the tree (rows do not show opacity; a rebuild would also replace the slider being dragged). The drag end rebuilds.
var quiet_frame := -1


func _init(p_ed: MapEditorView, p_ops: EdLayers) -> void:
	ed = p_ed
	ops = p_ops
	ed.doc_changed.connect(_on_doc_changed)
	ed.selection_changed.connect(func() -> void: selection_changed.emit())


func _on_doc_changed() -> void:
	if quiet_frame >= 0 and Engine.get_process_frames() == quiet_frame:
		return
	changed.emit()


## Display name of an item (labels: first line of the text; assets: the library name; built-ins: their label).
static func item_title(kind: String, it: Dictionary) -> String:
	var nm := str(it.get("name", ""))
	if kind == "note":
		nm = str(it.get("title", ""))
	if kind == "label" or (kind == "drawing" and str(it.get("kind", "")) == "text" and nm.is_empty()):
		nm = str(it.get("text", "")).split("\n")[0]
	if nm.is_empty() and not str(it.get("asset_id", "")).is_empty():
		nm = MapAssets.item_name(str(it.get("asset_id", "")))
	if nm.is_empty() and it.has("builtin") and MapTextures.has_builtin(str(it.get("builtin", ""))):
		nm = I18n.t(MapTextures.label(str(it["builtin"])))
	if nm.is_empty() and kind == "water":
		nm = I18n.t(str((Model.WATER_PRESETS.get(str(it.get("preset", "")), {}) as Dictionary).get("label", "")))
	return nm if not nm.is_empty() else EdOps.kind_label(kind)

# ================================================================ tree

func tree() -> Array:
	var out: Array = []
	if ed == null or ed.doc.is_empty():
		return out
	var layers: Array = ed.doc.get("layers", [])
	# items per sub-layer
	var by_layer := {}
	for kind: String in ORDER:
		for it: Variant in ed.arr(kind):
			if it is Dictionary:
				if kind == "object" and MapLayers.OBJECT_FRAMES.has(str((it as Dictionary).get("frame", ""))):
					continue
				(by_layer.get_or_add(str((it as Dictionary).get("layer", "")), {}) as Dictionary).get_or_add(kind, []).append(it)
	var frames: Array[String] = Model.MAP_FRAMES.duplicate()
	frames.reverse()
	for f in frames:
		out.append(_frame_node(f, layers, by_layer))
	var traces := ed.arr("trace")
	if not traces.is_empty():
		var kids: Array = []
		for t: Variant in traces:
			if t is Dictionary:
				kids.append(_item_node("trace", t))
		out.append({"type": "frame", "key": "frame:traces", "label": EdOps.kind_plural("trace"), "icon": "image", "count": kids.size(), "children": kids,
			"tooltip": I18n.t("Reference pictures to draw over – the GM sees them, the players never do")})
	# wave 12 (overlay): scene mode — the map items this scene removed (restorable: double click, the row's button or
	# its menu = "Back to the map's version")
	if ed.scene.active():
		var gone := ed.scene.removed_items(MapLevels.active_id(ed.doc))
		if not gone.is_empty():
			var rows: Array = []
			for r: Dictionary in gone:
				var kind := str(r["kind"])
				var nm := item_title(kind, r["item"]) if MapView.ALL_ARRAYS.has(kind) else str((r["item"] as Dictionary).get("name", r["id"]))
				rows.append({"type": "removed", "key": "removed:%s:%s" % [kind, r["id"]], "label": nm, "rkind": kind, "rid": str(r["id"]),
					"icon": EdOps.kind_icon(kind) if MapView.ALL_ARRAYS.has(kind) else "layers", "color": AppTheme.WARNING,
					"tooltip": I18n.t("Removed in this scene – double click brings the map's version back")})
			out.append({"type": "frame", "key": "frame:scene_removed", "label": I18n.t("Removed in this scene"), "icon": "trash-2",
				"count": rows.size(), "children": rows, "collapsed": true,
				"tooltip": I18n.t("Map items this scene does not show. The map file still has them.")})
	return out


func _frame_node(f: String, layers: Array, by_layer: Dictionary) -> Dictionary:
	var fs := MapLayers.frame_settings(ed.doc, f)
	var n := {"type": "frame", "key": "frame:" + f, "frame": f, "label": MapLayers.label(f), "raw_name": MapLayers.label(f), "icon": MapLayers.icon(f), "children": []}
	if MapLayers.FRAME_TOGGLES.has(f):
		n["toggles"] = ["visible", "locked"]
		n["visible"] = bool(fs["visible"])
		n["locked"] = bool(fs["locked"])
	if MapLayers.FRAME_OPACITY.has(f):
		n["opacity"] = MapLayers.frame_opacity(ed.doc, f)
	var kids: Array = n["children"]
	var count := 0
	if MapLayers.SUB_FRAMES.has(f):
		var subs := MapLayers.sublayers(layers, f)
		# top -> bottom: overhead sub-layers render above the others
		var ordered: Array[Dictionary] = []
		for l in subs:
			if bool(l.get("overhead", false)) and f == "prop":
				ordered.push_front(l)
		var plain: Array[Dictionary] = []
		for l in subs:
			if not (bool(l.get("overhead", false)) and f == "prop"):
				plain.push_front(l)
		ordered.append_array(plain)
		var first_map := ""
		for l in subs:
			first_map = str(l.get("id", ""))
			break
		for l in ordered:
			var sn := _sublayer_node(l, by_layer.get(str(l.get("id", "")), {}), f == "map" and str(l.get("id", "")) == first_map)
			count += int(sn["count"])
			kids.append(sn)
	elif f in MapLayers.TOKEN_FRAMES:
		var toks: Array = ed.arr("token").filter(func(t: Variant) -> bool: return t is Dictionary and MapLayers.item_frame("token", t, []) == f)
		for i in range(toks.size() - 1, -1, -1):
			kids.append(_item_node("token", toks[i]))
		for o: Variant in ed.arr("object"):
			if o is Dictionary and str((o as Dictionary).get("frame", "")) == f:
				kids.append(_item_node("object", o))
		count = kids.size()
	elif f == "note":
		for nt: Variant in ed.arr("note"):
			if nt is Dictionary:
				kids.append(_item_node("note", nt))
		for o: Variant in ed.arr("object"):
			if o is Dictionary and str((o as Dictionary).get("frame", "")) == "note":
				kids.append(_item_node("object", o))
		count = kids.size()
	elif f == "fog":
		var on := bool((ed.doc.get("fog", {}) as Dictionary).get("enabled", true))
		kids.append({"type": "info", "key": "info:fog", "label": I18n.t("Fog of war: on") if on else I18n.t("Fog of war: off"), "icon": "cloud-fog", "color": AppTheme.FAINT})
		count = 0
	else:
		kids.append({"type": "info", "key": "info:" + f, "label": I18n.t("Appears while you play"), "icon": "info", "color": AppTheme.FAINT})
	n["count"] = count
	n["collapsed"] = count == 0
	return n


func _sublayer_node(l: Dictionary, kinds: Dictionary, first_map: bool) -> Dictionary:
	var id := str(l.get("id", ""))
	var overhead := bool(l.get("overhead", false)) and MapLayers.layer_frame(l) == "prop"
	var n := {
		"type": "sublayer", "key": "layer:" + id, "layer": id, "frame": MapLayers.layer_frame(l),
		"label": str(l.get("name", id)), "raw_name": str(l.get("name", id)), "editable": true,
		"icon": "house" if overhead else "layers", "toggles": ["visible", "locked", "gm_only"],
		"visible": bool(l.get("visible", true)), "locked": bool(l.get("locked", false)), "gm_only": bool(l.get("gm_only", false)),
		"opacity": clampf(Store.f(l.get("opacity", 1.0), 1.0), 0.0, 1.0), "active": id == ed.current_layer,
		"tooltip": (I18n.t("Above characters (overhead)") + "  ·  " if overhead else "") + I18n.t("Click: new items go here · double click: rename"),
		"children": [],
	}
	var kids: Array = n["children"]
	var groups := {}           # group id -> node
	var group_order: Array[String] = []
	var count := 0
	for kind: String in ORDER:
		var list: Array = kinds.get(kind, [])
		if kind in EdOps.Z_KINDS:
			list = list.duplicate()
			list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Store.i(a.get("z", 0)) > Store.i(b.get("z", 0)))
		else:
			list = list.duplicate()
			list.reverse()
		for it: Dictionary in list:
			count += 1
			var row := _item_node(kind, it)
			var gid := str(it.get("group", ""))
			if gid.is_empty():
				kids.append(row)
				continue
			if not groups.has(gid):
				var g := MapLayers.find_group(ed.doc, gid)
				groups[gid] = {
					"type": "group", "key": "group:%s:%s" % [id, gid], "group": gid, "layer": id,
					"label": MapLayers.group_name(ed.doc, gid), "raw_name": MapLayers.group_name(ed.doc, gid), "editable": true,
					"icon": "folder", "toggles": ["visible", "locked"],
					"visible": bool(g.get("visible", true)), "locked": bool(g.get("locked", false)),
					"collapsed": bool(g.get("collapsed", true)), "children": [],
					"tooltip": I18n.t("Group: click selects all of it · double click: rename"),
				}
				group_order.append(gid)
			((groups[gid] as Dictionary)["children"] as Array).append(row)
	var gnodes: Array = []
	for gid in group_order:
		var gn: Dictionary = groups[gid]
		gn["count"] = (gn["children"] as Array).size()
		gnodes.append(gn)
	kids.assign(gnodes + kids)
	if first_map:
		for key: String in ["terrain", "cave"]:
			var st: Dictionary = ed.doc.get(key, {})
			var on := bool(st.get("enabled", false))
			kids.append({"type": "tool", "key": "tool:" + key, "tool": key, "icon": "paintbrush" if key == "terrain" else "mountain",
				"label": "%s  ·  %s" % [I18n.t("Terrain") if key == "terrain" else I18n.t("Cave"), I18n.t("in use") if on else I18n.t("not used")],
				"color": AppTheme.TEXT if on else AppTheme.FAINT, "tooltip": I18n.t("Double click opens the brush")})
	n["count"] = count
	n["collapsed"] = not (id == ed.current_layer or count <= 12)
	return n


func _item_node(kind: String, it: Dictionary) -> Dictionary:
	var id := str(it.get("id", ""))
	var gm := bool(it.get("gm_only", false)) or (kind == "token" and bool(it.get("hidden", false)))
	var icon := EdOps.kind_icon(kind)
	if kind == "token":
		icon = str(TOKEN_ICONS.get(str(it.get("kind", "pc")), "user"))
	var title := item_title(kind, it)
	var n := {
		"type": "item", "key": kind + ":" + id, "kind": kind, "id": id, "label": title, "raw_name": title,
		"editable": kind != "trace", "icon": icon, "color": AppTheme.ACCENT if gm or kind == "trace" else AppTheme.TEXT,
		"search": EdOps.kind_label(kind), "tooltip": "%s%s" % [EdOps.kind_label(kind), ("  ·  " + I18n.t("GM only")) if gm else ""],
	}
	# wave 12 (overlay): origin badge in scene mode — new in the scene / a changed map item (untouched map items: none)
	if ed.scene.active():
		var o := MapOverlay.origin(ed.scene.idx, MapLevels.active_id(ed.doc), MapOverlay.key_of(kind), it)
		if o != "map":
			n["origin"] = o
			n["label"] = "%s   ◆ %s" % [title, I18n.t(EdScene.ORIGIN_SHORT[o])]
			n["color"] = EdScene.origin_color(o)
			n["tooltip"] = str(n["tooltip"]) + "\n" + I18n.t(EdScene.ORIGIN_LABELS[o])
	if kind in ["token", "object"]:   # wave 10 (linking, D14): the squad shows in the row (flag button selects it)
		n["squad"] = MapAttach.squad_of(it)
		if not str(n["squad"]).is_empty():
			n["tooltip"] = str(n["tooltip"]) + "\n" + I18n.t("Squad “%s” – moving one moves all") % str(n["squad"])
	if MapAttach.is_attached(it):
		var p := _attach_parent(it)
		if not p.is_empty():
			n["label"] = "%s  ↳ %s" % [title, item_title(str(p["kind"]), p["item"])]
			n["tooltip"] = str(n["tooltip"]) + "  ·  " + (I18n.t("rides on %s") if str(it.get("attach_kind", "")) == MapAttach.RIDE else I18n.t("attached to %s")) % item_title(str(p["kind"]), p["item"])
	var toggles: Array = []
	if kind == "trace":
		toggles.append("visible")
		n["visible"] = bool(it.get("visible", true))
	if kind in EdOps.LOCK_KINDS:
		toggles.append("locked")
		n["locked"] = bool(it.get("locked", false))
	n["toggles"] = toggles
	return n


## {kind, item} of the parent of an attached token / object ({} if gone).
func _attach_parent(it: Dictionary) -> Dictionary:
	var pid := MapAttach.parent_id(it)
	for kind: String in ["token", "object"]:
		var p := ed.find(kind, pid)
		if not p.is_empty():
			return {"kind": kind, "item": p}
	return {}

# ================================================================ selection

func selected_keys() -> Dictionary:
	var out := {}
	for s: Dictionary in ed.sel:
		out[str(s["kind"]) + ":" + str(s["id"])] = true
	return out


func select_items(entries: Array, additive: bool) -> void:
	ed.select(entries, additive)


func focus_item(entry: Dictionary) -> void:
	var b := ed.view.item_bounds(str(entry.get("kind", "")), str(entry.get("id", "")))
	if b.size.length() > 0.5 or b.position != Vector2.ZERO:
		ed.view.center_on(b.get_center())


func click(node: Dictionary, mods: Dictionary) -> void:
	match str(node.get("type", "")):
		"sublayer":
			ops.set_current(str(node.get("layer", "")))
		"group":
			ed.select(ops.group_entries(str(node.get("group", ""))), bool(mods.get("shift", false)) or bool(mods.get("cmd", false)))
		"tool":
			pass


func activate(node: Dictionary) -> void:
	if str(node.get("type", "")) == "removed":   # wave 12 (overlay)
		ed.scene.restore(str(node["rkind"]), str(node["rid"]))
		return
	if str(node.get("type", "")) == "tool":
		ed.set_tool(str(node.get("tool", "")))
		ed.show_dock_tab("tool")
	elif str(node.get("type", "")) == "item":
		var b := ed.view.item_bounds(str(node["kind"]), str(node["id"]))
		if b.size.length() > 4.0:
			ed.view.fit_rect(b.grow(ed.view.get_cell_px() * 2.0))

# ================================================================ edits

func rename(node: Dictionary, new_name: String) -> bool:
	match str(node.get("type", "")):
		"sublayer":
			ops.rename_layer(str(node["layer"]), new_name)
			return true
		"group":
			ops.rename_group(str(node["group"]), new_name)
			return true
		"item":
			return ops.rename_item(str(node["kind"]), str(node["id"]), new_name)
	return false


func toggle(node: Dictionary, key: String) -> void:
	match str(node.get("type", "")):
		"frame":
			ops.frame_toggle(str(node.get("frame", "")), key)
		"sublayer":
			ops.toggle(str(node["layer"]), key)
		"group":
			ops.toggle_group(str(node["group"]), key)
		"item":
			if key == "squad":   # wave 10 (linking, D14)
				ed.links.select_squad(str(node.get("squad", "")))
				return
			var entry := {"kind": node["kind"], "id": node["id"]}
			ed.edit(I18n.t("Lock / unlock") if key == "locked" else I18n.t("Show / hide"), [entry], func(d: Dictionary) -> void: d[key] = not bool(d.get(key, key == "visible")))


func set_opacity(node: Dictionary, value: float, final: bool) -> void:
	if not final:
		quiet_frame = Engine.get_process_frames()
	match str(node.get("type", "")):
		"frame":
			ops.set_frame_opacity(str(node.get("frame", "")), value)
		"sublayer":
			ops.set_layer_opacity(str(node["layer"]), value)
	if final:
		quiet_frame = -1
		changed.emit()


func options(node: Dictionary) -> Array:
	if str(node.get("type", "")) == "sublayer" and str(node.get("frame", "")) == "prop":
		var l := ed.layer(str(node["layer"]))
		return [{"key": "overhead", "label": I18n.t("Above characters (overhead)"), "value": bool(l.get("overhead", false)),
			"tooltip": I18n.t("Roofs, tree tops, bridges: drawn above tokens. Tokens the players cannot see stay visible to you.")}]
	return []


func set_option(node: Dictionary, key: String, value: bool) -> void:
	if str(node.get("type", "")) == "sublayer" and key == "overhead":
		ops.set_layer_flag(str(node["layer"]), "overhead", value)


func strip_actions(node: Dictionary) -> Array:
	var out: Array = []
	match str(node.get("type", "")):
		"removed":   # wave 12 (overlay)
			var rk := str(node["rkind"])
			var rid := str(node["rid"])
			out.append({"icon": "undo-2", "tooltip": I18n.t("Back to the map's version"), "call": func() -> void: ed.scene.restore(rk, rid)})
		"frame":
			var f := str(node.get("frame", ""))
			if MapLayers.SUB_FRAMES.has(f):
				out.append({"icon": "plus", "tooltip": I18n.t("New sub-layer"), "call": func() -> void: ops.add_layer("", f)})
		"sublayer":
			var id := str(node["layer"])
			out.append({"icon": "plus", "tooltip": I18n.t("New sub-layer above"), "call": func() -> void:
				ops.set_current(id)
				ops.add_layer("", str(node.get("frame", ""))) })
			out.append({"icon": "arrow-up", "tooltip": I18n.t("Move up"), "call": func() -> void: ops.move_layer(id, 1)})
			out.append({"icon": "arrow-down", "tooltip": I18n.t("Move down"), "call": func() -> void: ops.move_layer(id, -1)})
			out.append({"icon": "trash-2", "tooltip": I18n.t("Delete sub-layer"), "call": func() -> void: ops.remove_dialog(id), "danger": true})
		"group":
			var gid := str(node["group"])
			out.append({"icon": "mouse-pointer-2", "tooltip": I18n.t("Select the group"), "call": func() -> void: ed.select(ops.group_entries(gid))})
			out.append({"icon": "copy", "tooltip": I18n.t("Duplicate the group"), "call": func() -> void: ops.duplicate_group(gid)})
			out.append({"icon": "ungroup", "tooltip": I18n.t("Ungroup"), "call": func() -> void: ops.ungroup(gid)})
			out.append({"icon": "trash-2", "tooltip": I18n.t("Delete the group and its items"), "call": func() -> void: ops.delete_group(gid), "danger": true})
	return out


func context_menu(node: Dictionary, selected: Array) -> Array:
	var out: Array = []
	match str(node.get("type", "")):
		"removed":   # wave 12 (overlay)
			var rk := str(node["rkind"])
			var rid := str(node["rid"])
			out.append([I18n.t("Back to the map's version"), "undo-2", func() -> void: ed.scene.restore(rk, rid)])
		"sublayer":
			var id := str(node["layer"])
			out.append([I18n.t("New items go here"), "check", func() -> void: ops.set_current(id)])
			out.append([I18n.t("Move selection here"), "layers", func() -> void: ed.move_selection_to_layer(id)])
			out.append([I18n.t("New sub-layer above"), "plus", func() -> void:
				ops.set_current(id)
				ops.add_layer("", str(node.get("frame", "")))])
			out.append(null)
			out.append([I18n.t("Delete sub-layer"), "trash-2", func() -> void: ops.remove_dialog(id)])
		"group":
			var gid := str(node["group"])
			out.append([I18n.t("Select the group"), "mouse-pointer-2", func() -> void: ed.select(ops.group_entries(gid))])
			out.append([I18n.t("Duplicate the group"), "copy", func() -> void: ops.duplicate_group(gid)])
			out.append([I18n.t("Ungroup"), "ungroup", func() -> void: ops.ungroup(gid)])
			out.append(null)
			out.append([I18n.t("Delete the group and its items"), "trash-2", func() -> void: ops.delete_group(gid)])
		"frame":
			var f := str(node.get("frame", ""))
			if MapLayers.SUB_FRAMES.has(f):
				out.append([I18n.t("New sub-layer"), "plus", func() -> void: ops.add_layer("", f)])
		"item":
			var kind := str(node["kind"])
			var id2 := str(node["id"])
			if str(node.get("origin", "")) == "changed":   # wave 12 (overlay): scene mode
				out.append([I18n.t("Back to the map's version"), "undo-2", func() -> void: ed.scene.restore(kind, id2)])
			var others: Array = selected.filter(func(s: Dictionary) -> bool: return str(s.get("type", "")) == "item" and str(s.get("key", "")) != str(node.get("key", "")) and str(s.get("kind", "")) in ["token", "object"])
			if kind in ["token", "object"] and not others.is_empty():
				var entries: Array = others.map(func(s: Dictionary) -> Dictionary: return {"kind": s["kind"], "id": s["id"]})
				out.append([I18n.t("Attach selection to “%s”") % str(node.get("raw_name", "")), "link", func() -> void: ops.attach_items(entries, kind, id2, MapAttach.ATTACH)])
				if kind == "token" and others.all(func(s: Dictionary) -> bool: return str(s.get("kind", "")) == "token"):
					out.append([I18n.t("Mount selection on “%s”") % str(node.get("raw_name", "")), "footprints", func() -> void: ops.attach_items(entries, kind, id2, MapAttach.RIDE)])
			if kind in ["token", "object"] and MapAttach.is_attached(ed.find(kind, id2)):
				out.append([I18n.t("Detach"), "x", func() -> void: ops.detach_items([{"kind": kind, "id": id2}])])
			# wave 10 (linking): constraints (D13) and squads (D14) — the same entries as the map's right-click menu
			for le: Dictionary in ed.links.context_entries(kind, id2):
				# checkbox-fix (wave 12, N9): toggles are real check rows (theme box), like the map menu
				out.append([str(le["text"]), str(le["icon"]), le["call"], bool(le["checked"])] if le.has("checked") else [str(le["text"]), str(le["icon"]), le["call"]])
			if selected.size() >= 2:
				out.append([I18n.t("Group") + "  ⌘G", "group", func() -> void: ed.group_selection(true)])
			# wave 11 (fiteditor, M3): the 3-step alignment tool (one entry; its own lock is lifted inside the session)
			if kind in ["image", "object"] and ed.align_possible(kind, id2):
				out.append([I18n.t("Align map …"), "crosshair", func() -> void: ed.begin_align(kind, id2)])
			out.append_array(_layer_entries(kind, id2, selected))
			out.append([I18n.t("Delete"), "trash-2", func() -> void: ed.delete_selection()])
	return out

## wave 10 (assets): "To layer …" entries (with conversions: picture ↔ token, map image → object) and "Edit defaults".
func _layer_entries(kind: String, id: String, selected: Array) -> Array:
	var it := ed.find(kind, id)
	var out: Array = []
	var targets := ed.assets.targets(kind, it)
	if targets.is_empty():
		return out
	var entries: Array = [{"kind": kind, "id": id}]
	for s: Dictionary in selected:
		if str(s.get("type", "")) == "item" and str(s.get("kind", "")) in ["object", "image", "token"] and str(s.get("id", "")) != id:
			entries.append({"kind": str(s["kind"]), "id": str(s["id"])})
	out.append(null)
	var picture := kind in ["object", "image"] and MapAssets.kind(str(it.get("asset_id", ""))) == "image"
	for f: String in targets:
		if f == "character" and picture and ed.allows_tokens():
			out.append([I18n.t("To token"), "user-plus", func() -> void: ed.assets.to_layer(entries, f, LibDrop.CHAR_TOKEN)])
			out.append([I18n.t("To layer “%s” (picture)") % MapLayers.label(f), MapLayers.icon(f), func() -> void: ed.assets.to_layer(entries, f, LibDrop.CHAR_PICTURE)])
		elif kind == "token" and f in ["map", "prop", "note"] and str(it.get("asset_id", "")).is_empty():
			continue   # a token without a picture cannot become one
		else:
			out.append([I18n.t("To layer “%s”") % MapLayers.label(f), MapLayers.icon(f), func() -> void: ed.assets.to_layer(entries, f)])
	if kind == "token" and not str(it.get("asset_id", "")).is_empty() and MapLayers.item_frame("token", it, []) == "character":
		out.append([I18n.t("To picture"), "image", func() -> void: ed.assets.to_layer(entries, "character", LibDrop.CHAR_PICTURE)])
	var aid := str(it.get("asset_id", ""))
	if Library.has_item(aid):
		out.append([I18n.t("Edit defaults …"), "sliders-horizontal", func() -> void: ed.assets.edit_defaults([aid])])
	out.append(null)
	return out

# ================================================================ drag and drop

## where: -1 above / 0 on / 1 below the target row.
func can_drop(dragged: Array, target: Dictionary, where: int) -> bool:
	return ops.plan_drop(dragged, target, where).get("ok", false)


func drop(dragged: Array, target: Dictionary, where: int) -> void:
	ops.apply_drop(ops.plan_drop(dragged, target, where))
