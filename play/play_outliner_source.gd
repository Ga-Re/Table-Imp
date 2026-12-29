class_name PlayOutlinerSource
extends MapOutlinerSource
## wave 9 (KEY layersplay): Play's data for the MapOutliner (map/map_outliner.gd) — the fixed layers of the level the
## GM looks at, top -> bottom (Pointers … Maps):
##   * scene items placed during play (Play.items) on their layer — rename, eye (shown to the players / GM only), lock,
##     drag to reorder / to another layer / onto a token (attach) or a mount (ride);
##   * tokens on Characters / Mounts / Attachments (incl. enemies) — rename, eye (= hidden), lock, ride / attach;
##   * the map's own content: its sub-layers (eye = hidden from the players for THIS scene only) with their items, map
##     notes, labels; wave 10 (interact, D2): map objects and map images are editable FOR THIS SCENE — eye, lock, layer
##     (menu or drag onto a fixed layer), replace the picture, "Align map …" (PlayItems.map_over; the map file
##     is never written);
##   * fog (eye = fog of war on / off), rulers and pointers (what they show).
## Clicking a fixed layer that takes pictures makes it the drop layer (highlighted). Nothing here writes the map file.

const TOKEN_ICONS := {"pc": "user", "npc": "users", "monster": "skull", "marker": "flag"}
const MAP_KINDS: Array[String] = ["label", "drawing", "roof", "object", "path", "shape", "water", "image"]
const MAP_KIND_LABELS := {"image": "Map image", "object": "Object", "drawing": "Drawing", "note": "Note"}
const MAP_KIND_ICONS := {"image": "image", "object": "box", "drawing": "pencil", "note": "map-pin"}

## Stands for an item behind MapOutliner.CAP: it is counted, never shown.
const REST := {"type": "item", "key": "", "kind": "", "id": ""}

## Bound methods only (no lambdas): a freed source is disconnected from the Play autoload automatically.
func _init() -> void:
	Play.items.changed.connect(_emit_changed)
	Play.items.selection_changed.connect(_emit_sel)
	Play.tokens_changed.connect(_emit_changed)
	Play.scene_changed.connect(_emit_changed)
	Play.map_reloaded.connect(_emit_changed)
	Play.selection_changed.connect(_on_token_selected)
	Play.selection_set_changed.connect(_emit_sel)   # wave 12 (multiselect): several tokens selected on the map
	Play.item_state_changed.connect(_on_item_state)
	Play.state_changed.connect(_emit_changed)


## Both signals leave once per frame, `changed` winning over `selection_changed` (the rebuild re-syncs the selection
## itself). Reason: MapOutliner._sync_selection defers a scroll_to_item(TreeItem); a rebuild queued before it would free
## that TreeItem first, and the deferred call on the freed item crashes the engine (seen when a token was placed and
## selected in the same frame). See the report's requests for map/.
var _pending_changed := false
var _pending_sel := false
var _queued := false


func _emit_changed() -> void:
	_pending_changed = true
	_queue_flush()


func _emit_sel() -> void:
	_pending_sel = true
	_queue_flush()


func _queue_flush() -> void:
	if not _queued:
		_queued = true
		_flush.call_deferred()


func _flush() -> void:
	_queued = false
	if _pending_changed:
		_pending_changed = false
		_pending_sel = false
		changed.emit()
	elif _pending_sel:
		_pending_sel = false
		selection_changed.emit()


## Pending signals right now (tests: count what a frame would emit).
func pending() -> bool:
	return _queued


func _on_token_selected(_t: String) -> void:
	_emit_sel()


func _on_item_state(kind: String, _id: String) -> void:
	if kind in ["object", "token", "runtime"]:
		_emit_changed()


func _items() -> PlayItems:
	return Play.items


## Display name of a map item (labels: first text line; assets: their library name).
static func map_item_title(kind: String, it: Dictionary) -> String:
	var nm := str(it.get("name", ""))
	if kind == "note":
		nm = str(it.get("title", ""))
	if kind == "label" or (kind == "drawing" and str(it.get("kind", "")) == "text" and nm.is_empty()):
		nm = str(it.get("text", "")).split("\n")[0]
	if nm.is_empty() and not str(it.get("asset_id", "")).is_empty():
		nm = MapAssets.item_name(str(it.get("asset_id", "")))
	if nm.is_empty() and kind == "water":
		nm = I18n.t(str((Model.WATER_PRESETS.get(str(it.get("preset", "")), {}) as Dictionary).get("label", "")))
	return nm if not nm.is_empty() else kind_label(kind)


static func kind_label(kind: String) -> String:
	if MapItems.LABELS.has(kind):
		return I18n.t(str(MapItems.LABELS[kind]))
	return I18n.t(str(MAP_KIND_LABELS.get(kind, "Element")))


static func kind_icon(kind: String) -> String:
	if MapItems.ICONS.has(kind):
		return str(MapItems.ICONS[kind])
	return str(MAP_KIND_ICONS.get(kind, "circle"))

# ================================================================ tree

## While true tree() is built once and kept (PlayOutliner.rebuild: nothing changes in between).
var hold := false: set = _set_hold
var _held: Array = []


func _set_hold(on: bool) -> void:
	hold = on
	_held = []


func tree() -> Array:
	if hold and not _held.is_empty():
		return _held
	var out := _build_tree()
	if hold:
		_held = out
	return out


func _build_tree() -> Array:
	var out: Array = []
	if not Play.has_map():
		return out
	var d := Play.active_map()
	var layers: Array = d.get("layers", [])
	var by_layer := {}
	for kind: String in MAP_KINDS:
		for it: Variant in d.get(MapView.ALL_ARRAYS[kind], []):
			if not (it is Dictionary):
				continue
			if kind == "object" and MapLayers.OBJECT_FRAMES.has(str((it as Dictionary).get("frame", ""))):
				continue
			(by_layer.get_or_add(str((it as Dictionary).get("layer", "")), {}) as Dictionary).get_or_add(kind, []).append(it)
	var frames: Array[String] = Model.MAP_FRAMES.duplicate()
	frames.reverse()
	for f in frames:
		out.append(_frame_node(f, d, layers, by_layer))
	return out


func _frame_node(f: String, d: Dictionary, layers: Array, by_layer: Dictionary) -> Dictionary:
	var n := {"type": "frame", "key": "frame:" + f, "frame": f, "label": MapLayers.label(f), "raw_name": MapLayers.label(f), "icon": MapLayers.icon(f), "children": []}
	var tip := PackedStringArray()
	if MapLayers.FRAME_TOGGLES.has(f):
		n["toggles"] = ["visible", "locked"]
		n["visible"] = not _items().is_frame_gm(f)
		n["locked"] = _items().frame_locked(f)
		tip.append(I18n.t("Eye: the players see this layer or not (this scene only) · lock: nothing on it can be moved"))
	elif f == "fog":
		n["toggles"] = ["visible"]
		n["visible"] = bool((d.get("fog", {}) as Dictionary).get("enabled", true))
		tip.append(I18n.t("Eye: fog of war on / off"))
	if PlayItems.FRAMES.has(f):
		n["active"] = f == _items().active_frame()
		tip.append(I18n.t("Click: preselected on the drop wheel · hold ⇧ while dropping to place pictures on this layer directly"))
	if _items().is_frame_gm(f) and MapLayers.FRAME_TOGGLES.has(f):
		n["color"] = AppTheme.ACCENT
	n["tooltip"] = "\n".join(tip)
	var kids: Array = n["children"]
	# scene items placed during play: on top of their layer, in draw order (front first)
	if PlayItems.FRAMES.has(f):
		var mine := _items().items_here(f)
		mine.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Store.i(a.get("z", 0)) > Store.i(b.get("z", 0)))
		for it in mine:
			kids.append(_scene_item_node(it))
	if f in MapLayers.TOKEN_FRAMES:
		var toks: Array = Play.tokens().filter(func(t: Variant) -> bool: return t is Dictionary and MapLayers.item_frame("token", t, []) == f)
		for i in range(toks.size() - 1, -1, -1):
			kids.append(_token_node(toks[i]))
	if f in MapLayers.OBJECT_FRAMES:
		for o: Variant in d.get("objects", []):
			if o is Dictionary and str((o as Dictionary).get("frame", "")) == f:
				kids.append(_map_item_node("object", o))
	if f == "note":
		for nt: Variant in d.get("notes", []):
			if nt is Dictionary:
				kids.append(_map_item_node("note", nt))
	var count := kids.size()
	if MapLayers.SUB_FRAMES.has(f):
		var subs := MapLayers.sublayers(layers, f)
		var ordered: Array[Dictionary] = []
		for l in subs:
			if bool(l.get("overhead", false)) and f == "prop":
				ordered.push_front(l)
		var plain: Array[Dictionary] = []
		for l in subs:
			if not (bool(l.get("overhead", false)) and f == "prop"):
				plain.push_front(l)
		ordered.append_array(plain)
		for l in ordered:
			var sn := _sublayer_node(l, by_layer.get(str(l.get("id", "")), {}))
			count += int(sn["count"])
			kids.append(sn)
	elif f == "fog":
		var fg: Dictionary = d.get("fog", {})
		var on := bool(fg.get("enabled", true))
		kids.append({"type": "info", "key": "info:fog", "icon": "cloud-fog", "color": AppTheme.FAINT,
			"label": I18n.t("Fog of war: on") if on else I18n.t("Fog of war: off")})
	elif f == "ruler":
		kids.append({"type": "info", "key": "info:ruler", "icon": "ruler", "color": AppTheme.FAINT,
			"label": I18n.t("Measuring (M) – only you see it")})
	elif f == "pointer":
		kids.append({"type": "info", "key": "info:pointer", "icon": "target", "color": AppTheme.FAINT,
			"label": I18n.t("Pings (ping tool P or a long press) – everyone sees them")})
	n["count"] = count
	n["collapsed"] = count == 0
	return n


func _sublayer_node(l: Dictionary, kinds: Dictionary) -> Dictionary:
	var id := str(l.get("id", ""))
	var gm := bool(l.get("gm_only", false))
	var n := {
		"type": "sublayer", "key": "layer:" + id, "layer": id, "frame": MapLayers.layer_frame(l),
		"label": str(l.get("name", id)), "raw_name": str(l.get("name", id)), "editable": false,
		"icon": "house" if bool(l.get("overhead", false)) else "layers", "toggles": ["visible"],
		"visible": not gm, "color": AppTheme.ACCENT if gm else AppTheme.MUTED,
		"tooltip": I18n.t("From the map (read-only here) · eye: the players see it or not, this scene only"),
		"children": [],
	}
	if not bool(l.get("visible", true)):
		n["tooltip"] = str(n["tooltip"]) + "\n" + I18n.t("Hidden in the map editor")
	var kids: Array = n["children"]
	var count := 0
	for kind: String in MAP_KINDS:
		var list: Array = (kinds.get(kind, []) as Array).duplicate()
		list.reverse()
		for it: Dictionary in list:
			count += 1
			kids.append(_map_item_node(kind, it) if count <= MapOutliner.CAP else REST)
	n["count"] = count
	n["collapsed"] = count > 12
	return n


func _map_item_node(kind: String, it: Dictionary) -> Dictionary:
	var id := str(it.get("id", ""))
	var gm := bool(it.get("gm_only", false))
	var title := map_item_title(kind, it)
	var n := {
		"type": "item", "key": kind + ":" + id, "kind": kind, "id": id, "label": title, "raw_name": title, "editable": false,
		"icon": kind_icon(kind), "color": AppTheme.ACCENT if gm or kind == "note" else AppTheme.TEXT, "search": kind_label(kind),
		"tooltip": "%s  ·  %s" % [kind_label(kind), I18n.t("from the map")], "readonly": true,
	}
	if kind in ["object", "image"]:
		# interact (D2): eye / lock / layer / picture / align for this scene only
		n["toggles"] = ["visible", "locked"]
		n["visible"] = not gm
		n["locked"] = bool(it.get("locked", false))
		n["readonly"] = false
		n["tooltip"] = "%s  ·  %s\n%s" % [kind_label(kind), I18n.t("from the map"), I18n.t("Changes here apply to this scene only – the map file stays as it is.")]
		if not _items().map_override(id).is_empty():
			n["tooltip"] = str(n["tooltip"]) + "\n" + I18n.t("Changed in this scene")
	return n


func _scene_item_node(it: Dictionary) -> Dictionary:
	var id := str(it.get("id", ""))
	var gm := bool(it.get("gm_only", false))
	var title := PlayItems.title(it)
	var n := {
		"type": "item", "key": "runtime:" + id, "kind": "runtime", "id": id, "label": title, "raw_name": title, "editable": true,
		"icon": "image" if MapAssets.kind(str(it.get("asset_id", ""))) != "composite" else "box",
		"color": AppTheme.ACCENT if gm else AppTheme.TEXT, "search": MapLayers.label(str(it.get("frame", ""))),
		"toggles": ["visible", "locked"], "visible": not gm, "locked": bool(it.get("locked", false)),
		"tooltip": I18n.t("Placed during play") + ("  ·  " + I18n.t("GM only") if gm else "") + _note_tip(it),
	}
	_attach_label(n, it, title)
	return n


## wave 10 (assets): the GM note in a row tooltip (the outliner is GM-only).
static func _note_tip(it: Dictionary) -> String:
	var note := str(it.get("gm_note", "")).strip_edges()
	return "" if note.is_empty() else "\n" + I18n.t("GM note: %s") % note


func _token_node(t: Dictionary) -> Dictionary:
	var id := str(t.get("id", ""))
	var hidden := bool(t.get("hidden", false))
	var title := str(t.get("name", ""))
	var n := {
		"type": "item", "key": "token:" + id, "kind": "token", "id": id, "label": title, "raw_name": title, "editable": true,
		"icon": str(TOKEN_ICONS.get(str(t.get("kind", "pc")), "user")), "color": AppTheme.ACCENT if hidden else AppTheme.TEXT,
		"search": I18n.t("Token"), "toggles": ["visible", "locked"], "visible": not hidden, "locked": bool(t.get("locked", false)),
		"tooltip": I18n.t("Token") + ("  ·  " + I18n.t("hidden from the players") if hidden else "") + _note_tip(t),
	}
	_attach_label(n, t, title)
	return n


func _attach_label(n: Dictionary, it: Dictionary, title: String) -> void:
	n["squad"] = MapAttach.squad_of(it)   # linking (D14): the outliner shows the squad (flag button selects it)
	if not str(n["squad"]).is_empty():
		n["tooltip"] = str(n["tooltip"]) + "\n" + I18n.t("Squad “%s” – moving one moves all") % str(n["squad"])
	if not MapAttach.is_attached(it):
		return
	var p := _items().parent_of(it)
	if p.is_empty():
		return
	var pn := _parent_title(p)
	n["label"] = "%s  ↳ %s" % [title, pn]
	n["tooltip"] = str(n["tooltip"]) + "  ·  " + (I18n.t("rides on %s") if str(it.get("attach_kind", "")) == MapAttach.RIDE else I18n.t("attached to %s")) % pn


func _parent_title(p: Dictionary) -> String:
	var item: Dictionary = p["item"]
	match str(p["kind"]):
		"token":
			return str(item.get("name", ""))
		"runtime":
			return PlayItems.title(item)
	return map_item_title(str(p["kind"]), item)

# ================================================================ selection

## wave 12 (multiselect): every selected token (Play.selected_tokens) and scene picture — map → outliner.
func selected_keys() -> Dictionary:
	var out := {}
	for tid in Play.selected_tokens:
		out["token:" + tid] = true
	if not Play.selected_token.is_empty():
		out["token:" + Play.selected_token] = true
	for id in _items().selected:
		out["runtime:" + id] = true
	return out


## wave 12 (multiselect): the outliner's whole multi-selection reaches the map — tokens AND pictures (outliner → map).
## Rows of map-file items / layers select nothing on the map.
func select_items(entries: Array, additive: bool) -> void:
	var ents: Array = []
	for e: Variant in entries:
		var k := str((e as Dictionary).get("kind", ""))
		if k in ["runtime", "token"]:
			ents.append({"kind": k, "id": str(e["id"])})
	Play.set_selection(ents, additive)


func focus_item(entry: Dictionary) -> void:
	if not Play.has_map():
		return
	var v := Play.get_view()
	var b := v.item_bounds(str(entry.get("kind", "")), str(entry.get("id", "")))
	if b.size.length() > 0.5 or b.position != Vector2.ZERO:
		v.center_on(b.get_center())


func click(node: Dictionary, _mods: Dictionary) -> void:
	if str(node.get("type", "")) == "frame" and PlayItems.FRAMES.has(str(node.get("frame", ""))):
		_items().set_active_frame(str(node["frame"]))


func activate(node: Dictionary) -> void:
	if str(node.get("type", "")) == "item" and Play.has_map():
		var v := Play.get_view()
		var b := v.item_bounds(str(node["kind"]), str(node["id"]))
		if b.size.length() > 4.0:
			v.fit_rect(b.grow(v.get_cell_px() * 2.0))

# ================================================================ edits

func rename(node: Dictionary, new_name: String) -> bool:
	if str(node.get("type", "")) != "item" or new_name.strip_edges().is_empty():
		return false
	match str(node.get("kind", "")):
		"runtime":
			return _items().rename(str(node["id"]), new_name)
		"token":
			var t := Play.find_token(str(node["id"]))
			if t.is_empty():
				return false
			t["name"] = new_name.strip_edges()
			Play.token_updated(str(node["id"]))
			return true
	return false


func toggle(node: Dictionary, key: String) -> void:
	match str(node.get("type", "")):
		"frame":
			var f := str(node.get("frame", ""))
			if f == "fog" and key == "visible":
				Play.set_fog_enabled(not bool(node.get("visible", true)))
			elif key == "visible":
				_items().set_frame_players(f, not bool(node.get("visible", true)))
			elif key == "locked":
				_items().set_frame_locked(f, not bool(node.get("locked", false)))
		"sublayer":
			if key == "visible":
				_items().set_layer_players(str(node["layer"]), not bool(node.get("visible", true)))
		"item":
			var id := str(node["id"])
			if key == "squad":   # linking (D14): the flag of a squad member selects the squad
				select_squad(str(node.get("squad", "")))
				return
			match str(node.get("kind", "")):
				"runtime":
					if key == "visible":
						_items().set_gm(id, bool(node.get("visible", true)))
					elif key == "locked":
						_items().set_locked(id, not bool(node.get("locked", false)))
				"token":
					if key == "visible":
						Play.set_token_hidden(id, bool(node.get("visible", true)))
					elif key == "locked":
						_items().set_token_locked(id, not bool(node.get("locked", false)))
				"object":
					if key == "visible":
						Play.set_object_hidden(id, bool(node.get("visible", true)))
					elif key == "locked":
						_items().set_map_override("object", id, {"locked": not bool(node.get("locked", false))})
				"image":   # interact (D2)
					if key == "visible":
						_items().set_map_override("image", id, {"gm_only": bool(node.get("visible", true))})
					elif key == "locked":
						_items().set_map_override("image", id, {"locked": not bool(node.get("locked", false))})


func strip_actions(node: Dictionary) -> Array:
	var out: Array = []
	if str(node.get("type", "")) == "frame" and PlayItems.FRAMES.has(str(node.get("frame", ""))):
		var f := str(node["frame"])
		out.append({"icon": "check", "tooltip": I18n.t("Pictures you drop land here"), "call": func() -> void: _items().set_active_frame(f)})
	return out


func context_menu(node: Dictionary, selected: Array) -> Array:
	var out: Array = []
	match str(node.get("type", "")):
		"frame":
			var f := str(node.get("frame", ""))
			if PlayItems.FRAMES.has(f):
				out.append([I18n.t("Pictures you drop land here"), "check", func() -> void: _items().set_active_frame(f)])
			if MapLayers.FRAME_TOGGLES.has(f):
				var vis := not _items().is_frame_gm(f)
				out.append([I18n.t("Hide from the players") if vis else I18n.t("Show to the players"), "eye-off" if vis else "eye", func() -> void: _items().set_frame_players(f, not vis)])
		"item":
			var kind := str(node.get("kind", ""))
			var id := str(node["id"])
			if kind == "runtime":
				out.append_array(item_menu(id))
			elif kind == "token":
				out.append_array(token_menu(id, selected))
			elif kind in ["object", "image"]:
				out.append_array(map_item_menu(kind, id))
	return out


## Context menu entries of a scene item (outliner) — the map's action popover offers the same actions.
static func item_menu(id: String, include_custom := true) -> Array:
	var d := Play.items.find(id)
	if d.is_empty():
		return []
	var out: Array = Play.items.actions.entries("runtime", id) if include_custom else []
	var gm := bool(d.get("gm_only", false))
	out.append([I18n.t("Show to the players") if gm else I18n.t("Hide from the players"), "eye" if gm else "eye-off", func() -> void: Play.items.set_gm(id, not gm)])
	var lk := bool(d.get("locked", false))
	out.append([I18n.t("Unlock") if lk else I18n.t("Lock"), "lock-open" if lk else "lock", func() -> void: Play.items.set_locked(id, not lk)])
	out.append([I18n.t("Bring forward"), "arrow-up", func() -> void: Play.items.reorder(id, 1)])
	out.append([I18n.t("Send backward"), "arrow-down", func() -> void: Play.items.reorder(id, -1)])
	out.append(null)
	for e in Play.items.near(Store.v2(d.get("pos")), 2.0, id).slice(0, 3):
		if str(e["id"]) == MapAttach.parent_id(d):
			continue
		var ek := str(e["kind"])
		var eid := str(e["id"])
		out.append([I18n.t("Attach to “%s”") % str(e["name"]), "link", func() -> void: Play.items.attach("runtime", id, ek, eid)])
	if MapAttach.is_attached(d):
		out.append([I18n.t("Detach"), "unlink" if UI.has_icon("unlink") else "x", func() -> void: Play.items.detach("runtime", id)])
		out.append_array(constraint_entries("runtime", id))   # linking (D13)
	out.append_array(squad_entries("runtime", id, []))       # linking (D14)
	for f: String in PlayItems.FRAMES:
		if f != str(d.get("frame", "")):
			out.append([I18n.t("To layer “%s”") % MapLayers.label(f), MapLayers.icon(f), func() -> void: Play.items.set_frame([id], f)])
	if MapAssets.kind(str(d.get("asset_id", ""))) == "image":
		# wave 10 (assets, D1): any picture can become a token (and back: the token's "To picture")
		out.append([I18n.t("To token"), "user-plus" if UI.has_icon("user-plus") else "user", func() -> void: Play.items.to_token(id)])
	out.append(null)
	add_variant(out, "runtime", id, d)
	out.append(replace_entry("runtime", id))
	out.append(align_entry("runtime", id))
	out.append_array(asset_entries("runtime", id))
	out.append(null)
	out.append([I18n.t("Duplicate") + "  ⌘D", "copy", func() -> void: Play.items.duplicate_items([id])])
	out.append([I18n.t("Copy") + "  ⌘C", "clipboard", func() -> void: Play.items.copy_entries([{"kind": "runtime", "id": id}])])
	out.append([I18n.t("Delete"), "trash-2", func() -> void: Play.items.delete([id])])
	return out


## linking (D13): what an attached child takes from its parent — one toggle per constraint ([text, icon, callable]).
static func constraint_entries(kind: String, id: String) -> Array:
	var out: Array = []
	if not Play.has_map():
		return out
	var d := Play.get_view().find_item(kind, id)
	if d.is_empty() or not MapAttach.is_attached(d):
		return out
	var cur := MapAttach.inherit_of(d)
	for k in MapAttach.INHERIT:
		if k == "delete" and MapAttach.is_token(d):
			continue   # tokens are never deleted with a parent
		var on := cur.has(k)
		var keys: Array = cur.duplicate()
		if on:
			keys.erase(k)
		else:
			keys.append(k)
		# checkbox-fix (wave 12, N9): a real check row (theme box), like the editor's
		out.append([I18n.t("Takes from the parent: %s") % I18n.t(str(MapAttach.INHERIT_LABELS[k])), "link",
			func() -> void: Play.items.set_inherit(kind, id, keys), on])
	return out


## linking (D14): squad entries of a token / scene item — start / join / leave / dissolve / rename / select.
## selected: outliner rows selected together (a squad can be formed from them).
static func squad_entries(kind: String, id: String, selected: Array) -> Array:
	var out: Array = []
	if not Play.has_map():
		return out
	var d := Play.get_view().find_item(kind, id)
	if d.is_empty():
		return out
	var me := {"kind": kind, "id": id}
	var sq := MapAttach.squad_of(d)
	var group: Array = [me]
	for s: Variant in selected:
		if s is Dictionary and str((s as Dictionary).get("type", "item")) == "item" and str(s.get("kind", "")) in ["runtime", "token"] and str(s.get("id", "")) != id:
			group.append({"kind": str(s["kind"]), "id": str(s["id"])})
	if group.size() > 1:
		out.append([I18n.t("Form a squad of the %d selected") % group.size(), "flag", func() -> void: Play.items.make_squad(group)])
	if sq.is_empty():
		if group.size() == 1:
			out.append([I18n.t("Start a squad"), "flag", func() -> void: Play.items.set_squad([me], MapAttach.free_squad_name(Play.items._squad_pool(), I18n.t("Squad")))])
		for other in Play.items.squads().slice(0, 4):
			out.append([I18n.t("Join squad “%s”") % other, "flag", func() -> void: Play.items.set_squad([me], other)])
		return out
	out.append([I18n.t("Select squad “%s”") % sq, "flag", func() -> void: select_squad(sq)])
	out.append([I18n.t("Leave squad “%s”") % sq, "x", func() -> void: Play.items.set_squad([me], "")])
	out.append([I18n.t("Dissolve squad “%s”") % sq, "x", func() -> void: Play.items.dissolve_squad(sq)])
	out.append([I18n.t("Rename squad …"), "tag", func() -> void:
		text_dialog(Play.get_view(), I18n.t("Rename squad"), I18n.t("Squad name"), sq, false, func(t: String) -> void:
			if not Play.items.rename_squad(sq, t):
				App.toast(I18n.t("That name is empty or taken by another squad."), "info"))])
	return out


## Select EVERY member of a squad (tokens and pictures; wave 12) and say how many members it has.
static func select_squad(sq: String) -> void:
	var members := Play.items.squad_entries(sq)
	if members.is_empty():
		return
	Play.set_selection(members)
	App.toast(I18n.t("Squad “%s”: %d members – moving one moves all.") % [sq, members.size()], "info")


## wave 10 (assets): label, GM note, flip and "Edit defaults" of a scene item ("runtime") or token.
static func asset_entries(kind: String, id: String) -> Array:
	var d := Play.items.find(id) if kind == "runtime" else Play.find_token(id)
	if d.is_empty():
		return []
	var out: Array = []
	var owner: Node = Play.get_view()
	if kind == "runtime":
		var lbl := str(d.get("label", ""))
		out.append([I18n.t("Label …") if lbl.is_empty() else I18n.t("Label: %s") % lbl, "tag", func() -> void:
			text_dialog(owner, I18n.t("Label on the map"), I18n.t("Shown under the picture – on the TV only while the players see the picture. Empty = no label."), str(Play.items.find(id).get("label", "")), false,
				func(t: String) -> void: Play.items.set_label(id, t))])
	var note := str(d.get("gm_note", ""))
	out.append([I18n.t("GM note …") if note.is_empty() else I18n.t("GM note: %s") % note.split("\n")[0].left(28), "notebook-pen", func() -> void:
		var cur: Dictionary = Play.items.find(id) if kind == "runtime" else Play.find_token(id)
		text_dialog(owner, I18n.t("GM note"), I18n.t("Only you see this note – never the TV or the players' phones."), str(cur.get("gm_note", "")), true,
			func(t: String) -> void: Play.items.set_gm_note(kind, id, t))])
	out.append([I18n.t("Flip horizontally"), "flip-horizontal", func() -> void: Play.items.toggle_flip(kind, id)])
	var aid := str(d.get("asset_id", ""))
	if Library.has_item(aid):
		out.append([I18n.t("Edit defaults …"), "sliders-horizontal", func() -> void: edit_defaults(owner, [aid])])
	return out


## "Edit defaults" of library pictures from Play: saves them; for copied fields it asks whether to update the copies
## in this scene (scene items + scene-item tokens; PlayItems.apply_defaults, one undo step).
static func edit_defaults(owner: Node, asset_ids: Array) -> void:
	LibDefaultsPanel.open_dialog(owner, asset_ids, {"scope": "scene",
		"count": func(ids: Array) -> int: return Play.items.count_copies(ids),
		"apply": func(ids: Array, keys: PackedStringArray) -> void:
			var n := Play.items.apply_defaults(ids, keys)
			if n > 0:
				App.toast(I18n.t("%d copies updated – ⌘Z undoes.") % n, "success")})


## A small text dialog (single line or multi-line); an empty text is allowed (= clear). cb.call(text) on OK.
static func text_dialog(owner: Node, title: String, hint: String, value: String, multiline: bool, cb: Callable) -> void:
	var box := UI.vbox([], 6)
	var h := UI.label(hint, "Small")
	h.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	h.add_theme_color_override("font_color", AppTheme.MUTED)
	box.add_child(h)
	var edit: Control
	if multiline:
		var te := UI.text_edit(value, "", 120.0)
		te.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		edit = te
	else:
		edit = UI.line_edit("", value)
	box.add_child(edit)
	var d := UI.dialog(owner, title, box, func() -> void:
		cb.call((edit as TextEdit).text if edit is TextEdit else (edit as LineEdit).text), I18n.t("OK"), 420, 0)
	if edit is LineEdit:
		d.register_text_enter(edit as LineEdit)
	edit.grab_focus.call_deferred()


## Attachment entries of a token: attach / mount the other selected rows, get off / detach, move to another layer.
static func token_menu(id: String, selected: Array, include_custom := true) -> Array:
	var t := Play.find_token(id)
	if t.is_empty():
		return []
	var out: Array = Play.items.actions.entries("token", id) if include_custom else []
	var others: Array = selected.filter(func(s: Dictionary) -> bool: return str(s.get("type", "")) == "item" and str(s.get("kind", "")) in ["runtime", "token"] and str(s.get("id", "")) != id)
	if not others.is_empty():
		out.append([I18n.t("Attach selection to “%s”") % str(t.get("name", "")), "link", func() -> void:
			for s: Dictionary in others:
				Play.items.attach(str(s["kind"]), str(s["id"]), "token", id)])
		if others.all(func(s: Dictionary) -> bool: return str(s.get("kind", "")) == "token"):
			out.append([I18n.t("Mount selection on “%s”") % str(t.get("name", "")), "footprints", func() -> void:
				for s: Dictionary in others:
					Play.items.attach("token", str(s["id"]), "token", id, true)])
	if MapAttach.is_attached(t):
		var ride := str(t.get("attach_kind", "")) == MapAttach.RIDE
		out.append([I18n.t("Get off") if ride else I18n.t("Detach"), "x", func() -> void: Play.items.detach("token", id)])
		out.append_array(constraint_entries("token", id))   # linking (D13)
	out.append_array(squad_entries("token", id, selected))   # linking (D14)
	out.append(dup_token_entry(t))                             # linking (spec 5)
	if PlayItems.can_duplicate_token(t):
		out.append([I18n.t("Copy") + "  ⌘C", "clipboard", func() -> void: Play.items.copy_entries([{"kind": "token", "id": id}])])
	var cur := MapLayers.item_frame("token", t, [])
	for f: String in MapLayers.TOKEN_FRAMES:
		if f != cur:
			out.append([I18n.t("To layer “%s”") % MapLayers.label(f), MapLayers.icon(f), func() -> void: Play.items.set_token_frame([id], f)])
	var tlk := bool(t.get("locked", false))
	out.append([I18n.t("Unlock") if tlk else I18n.t("Lock"), "lock-open" if tlk else "lock", func() -> void: Play.items.set_token_locked(id, not tlk)])
	if not (str(t.get("kind", "")) in ["pc", "marker"]):
		add_variant(out, "token", id, t)
		out.append(replace_entry("token", id))   # interact (D16)
	if bool(t.get("scene_item", false)) and MapAssets.kind(str(t.get("asset_id", ""))) == "image":
		# wave 10 (assets, D1): a token placed as a picture can become a picture again (Characters or another layer)
		out.append([I18n.t("To picture"), "image", func() -> void: Play.items.to_item(id, "character")])
		for f2: String in ["map", "prop", "note"]:
			out.append([I18n.t("To layer “%s”") % MapLayers.label(f2), MapLayers.icon(f2), func() -> void: Play.items.to_item(id, f2)])
	out.append(null)
	out.append_array(asset_entries("token", id))
	return out

## linking: "Duplicate" of a token — player characters / the party marker say why they are never duplicated.
static func dup_token_entry(t: Dictionary) -> Array:
	var id := str(t.get("id", ""))
	if PlayItems.can_duplicate_token(t):
		return [I18n.t("Duplicate") + "  ⌘D", "copy", func() -> void: Play.items.duplicate_entries([{"kind": "token", "id": id}])]
	return [I18n.t("No duplicate – a character has exactly one token"), "info", func() -> void:
		App.toast(I18n.t("Player characters are not duplicated – each character has exactly one token."), "info")]


## interact (D2): menu of a map-file object / map image — for THIS scene only: show / hide, lock, layer, replace, align.
static func map_item_menu(kind: String, id: String, include_custom := true) -> Array:
	var m := Play.items.map_item(kind, id)
	if m.is_empty():
		return []
	var it: Dictionary = m["item"]
	var out: Array = Play.items.actions.entries(kind, id) if include_custom else []
	var gm := bool(it.get("gm_only", false))
	if kind == "object":
		out.append([I18n.t("Show to the players") if gm else I18n.t("Hide from the players"), "eye" if gm else "eye-off", func() -> void: Play.set_object_hidden(id, not gm)])
	else:
		out.append([I18n.t("Show to the players") if gm else I18n.t("Hide from the players"), "eye" if gm else "eye-off", func() -> void: Play.items.set_map_override("image", id, {"gm_only": not gm})])
	var lk := bool(it.get("locked", false))
	out.append([I18n.t("Unlock") if lk else I18n.t("Lock"), "lock-open" if lk else "lock", func() -> void: Play.items.set_map_override(kind, id, {"locked": not lk})])
	out.append(null)
	var cur := MapLayers.item_frame(kind, it, MapLevels.data_of(Play.active_map(), str(m["level"])).get("layers", []))
	for f: String in PlayItems.map_frames_for(kind):
		if f != cur:
			out.append([I18n.t("To layer “%s”") % MapLayers.label(f), MapLayers.icon(f), func() -> void: Play.items.map_to_layer(kind, id, f)])
	out.append(null)
	add_variant(out, kind, id, it)
	out.append(replace_entry(kind, id))
	out.append(align_entry(kind, id))
	if not Play.items.map_override(id).is_empty():
		out.append([I18n.t("Back to the map's version"), "rotate-ccw", func() -> void: Play.items.reset_map_override(kind, id)])
	# linking: a copy can be pasted as a scene picture (here or in the map editor)
	out.append([I18n.t("Copy") + "  ⌘C", "clipboard", func() -> void: Play.items.copy_entries([{"kind": kind, "id": id}])])
	# linking-fix (spec 5a): a duplicate = a scene picture one cell further (the map file stays as it is)
	out.append([I18n.t("Duplicate as a scene picture"), "copy", func() -> void: Play.items.duplicate_entries([{"kind": kind, "id": id}])])
	return out


## interact (D16): "Replace image …" of a scene item / token / map item — asks footprint or scale factor every time.
static func add_variant(out: Array, kind: String, id: String, data: Dictionary) -> void:
	var aid := str(data.get("asset_id", ""))
	if not Library.organizer.group(aid).is_empty():
		var scene_id: String = Play.active_scene().get("id", "")
		out.append([I18n.t("Change variant …"), "image", func() -> void:
			LibVariants.swap(Play.get_view(), aid, func(chosen: String) -> void:
				if scene_id == Play.active_scene().get("id"):
					Play.items.replace_asset(kind, id, chosen, LibReplace.FOOTPRINT))])


static func replace_entry(kind: String, id: String) -> Array:
	return [I18n.t("Replace image …"), "replace" if UI.has_icon("replace") else "image", func() -> void: open_replace(kind, id)]


static func open_replace(kind: String, id: String) -> void:
	if not Play.has_map():
		return
	var v := Play.get_view()
	var cell := maxf(1.0, v.get_cell_px())
	var info := {"name": "", "cells": Vector2.ZERO, "scale": 1.0}
	match kind:
		"runtime":
			var d := Play.items.find(id)
			info["name"] = PlayItems.title(d)
			info["scale"] = Store.f(d.get("scale", 1.0), 1.0)
		"token":
			var t := Play.find_token(id)
			info["name"] = str(t.get("name", ""))
			info["cells"] = Vector2.ONE * Store.f(t.get("size", 1.0), 1.0)
			info["filter"] = {"kind": "image"}
		_:
			var it: Dictionary = Play.items.map_item(kind, id).get("item", {})
			info["name"] = map_item_title(kind, it)
			info["scale"] = Store.f(it.get("scale", 1.0), 1.0)
			info["filter"] = {"kind": ["image", "composite"]} if kind == "object" else {"kind": ["image", "video"]}
	if kind != "token":
		var b := v.item_outline(kind, id)
		if b.size() == 4:
			info["cells"] = Vector2(b[0].distance_to(b[1]), b[1].distance_to(b[2])) / cell
	LibReplace.choose(v, info, func(aid: String, mode: String) -> void:
		if Play.items.replace_asset(kind, id, aid, mode):
			App.toast(I18n.t("Picture replaced – ⌘Z undoes."), "success")
		else:
			App.toast(I18n.t("This picture cannot be used here."), "warning"))


## interact → wave 11 (fitplay, M3): ONE "Align map …" entry (the 3-step tool, PlayFit — square, hex and iso grids;
## refusals come with their reason as a toast; a gridless map says so in the label).
static func align_entry(kind: String, id: String) -> Array:
	var ok := Play.has_map() and MapGeo.grid_type(Play.get_view().get_grid()) != "none"
	return [I18n.t("Align map …") if ok else I18n.t("Align map (the map has no grid)"), "crosshair", func() -> void: Play.start_align(kind, id)]


# ================================================================ drag and drop

## where: -1 above / 0 on / 1 below the target row.
func can_drop(dragged: Array, target: Dictionary, where: int) -> bool:
	return not plan_drop(dragged, target, where).is_empty()


func drop(dragged: Array, target: Dictionary, where: int) -> void:
	var p := plan_drop(dragged, target, where)
	match str(p.get("op", "")):
		"frame":
			_items().set_frame(p["ids"], str(p["frame"]))
		"token_frame":
			_items().set_token_frame(p["ids"], str(p["frame"]))
		"z":
			_items().place_z(str(p["id"]), str(p["target"]), bool(p["above"]))
		"attach":
			for e: Dictionary in p["entries"]:
				_items().attach(str(e["kind"]), str(e["id"]), str(p["parent_kind"]), str(p["parent_id"]), bool(p["ride"]))
		"map_frame":   # interact (D2): a map object / image onto another fixed layer, this scene only
			_items().map_to_layer(str(p["kind"]), str(p["id"]), str(p["frame"]))


## What a drop would do ({} = not allowed): {op: frame | token_frame | z | attach, …}.
func plan_drop(dragged: Array, target: Dictionary, where: int) -> Dictionary:
	var rids: Array = []
	var tids: Array = []
	# interact (D2): one map object / image dragged onto a fixed layer it may live on
	if dragged.size() == 1 and str((dragged[0] as Dictionary).get("kind", "")) in ["object", "image"]:
		var md: Dictionary = dragged[0]
		var tf := str(target.get("frame", ""))
		if str(target.get("type", "")) == "frame" and where == 0 and PlayItems.map_frames_for(str(md["kind"])).has(tf) \
				and not _items().map_item(str(md["kind"]), str(md.get("id", ""))).is_empty():
			return {"op": "map_frame", "kind": str(md["kind"]), "id": str(md["id"]), "frame": tf}
		return {}
	for n: Variant in dragged:
		var nd: Dictionary = n
		if str(nd.get("type", "")) != "item":
			return {}
		match str(nd.get("kind", "")):
			"runtime":
				rids.append(str(nd["id"]))
			"token":
				tids.append(str(nd["id"]))
			_:
				return {}   # the map's own content is read-only here
	if rids.is_empty() and tids.is_empty():
		return {}
	var tt := str(target.get("type", ""))
	if tt == "frame" and where == 0:
		var f := str(target.get("frame", ""))
		if tids.is_empty() and PlayItems.FRAMES.has(f):
			return {"op": "frame", "ids": rids, "frame": f}
		if rids.is_empty() and MapLayers.TOKEN_FRAMES.has(f):
			return {"op": "token_frame", "ids": tids, "frame": f}
		return {}
	if tt != "item":
		return {}
	var tk := str(target.get("kind", ""))
	var tid := str(target.get("id", ""))
	if where != 0:
		if tk == "runtime" and tids.is_empty() and rids.size() == 1 and str(rids[0]) != tid:
			return {"op": "z", "id": rids[0], "target": tid, "above": where < 0}
		return {}
	if not (tk in ["token", "runtime"]):
		return {}
	var parent := Play.get_view().find_item(tk, tid) if Play.has_map() else {}
	if parent.is_empty():
		return {}
	var entries: Array = []
	for r: String in rids:
		if r != tid or tk != "runtime":
			entries.append({"kind": "runtime", "id": r})
	for t: String in tids:
		if t != tid or tk != "token":
			entries.append({"kind": "token", "id": t})
	if entries.is_empty():
		return {}
	var pool: Array = Play.tokens().duplicate()
	pool.append_array(_items().items_here())
	for e: Dictionary in entries:
		if MapAttach.would_cycle(pool, str(e["id"]), tid):
			return {}
	# tokens dropped on something on the mount layer ride it; everything else is attached
	var ride := rids.is_empty() and (MapLayers.item_frame("token", parent, []) == "mount" if tk == "token" else str(parent.get("frame", "")) == "mount")
	return {"op": "attach", "entries": entries, "parent_kind": tk, "parent_id": tid, "ride": ride}
