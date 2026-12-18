class_name EdAssets
extends RefCounted
## wave 10 (KEY assets): the map editor side of the asset / layer system.
##   * place(ids, p, frame, char_mode) — library pictures dropped on a CHOSEN fixed layer (layer wheel, import preview):
##     Map → map image (video maps too), Props → object on a prop sub-layer, Mounts / Attachments / Notes → object
##     with that frame, Characters → token ("Token") or object with frame character ("Picture"; the map editor always
##     makes the picture — tokens belong to scenes, MapEditorView.allows_tokens(), F1). The asset's defaults
##     are copied in (LibDefaults.apply_to). All pictures of one drop = one undo step.
##   * to_layer(entries, frame, char_mode) — change the layer of placed items afterwards, converting where needed
##     (map image ↔ object, object ↔ token). One undo step.
##   * copies / apply_defaults — "Edit defaults" → also update the copies on this map (every level). One undo step.

var ed: MapEditorView


func _init(p_ed: MapEditorView) -> void:
	ed = p_ed


static func is_picture(item: Dictionary) -> bool:
	return str(item.get("kind", "")) in ["image", "composite", "video"]

# ================================================================ placing

## Place library items at map position p on `frame` (one of LibDefaults.FRAMES; "" = the old routing by library
## category). Non-picture items (sounds, lights, creatures …) always use their own tool. Returns the placed entries.
func place(ids: Array, p: Vector2, frame: String, char_mode: String = "") -> Array:
	var pics: Array = []
	var others: Array = []
	for id: Variant in ids:
		var it := Library.get_item(str(id))
		if is_picture(it):
			pics.append(it)
		elif not it.is_empty():
			others.append(str(id))
	if not others.is_empty():
		ed.place_assets(others, p)
	if pics.is_empty() or not LibDefaults.FRAMES.has(frame):
		return []
	var cell := ed.view.get_cell_px()
	var biggest := 1.0
	for it: Dictionary in pics:
		var nc := LibDefaults.natural_cells(it)
		biggest = maxf(biggest, minf(6.0, ceilf(maxf(nc.x, nc.y))))
	var spots := PlayItems.grid_spots(pics.size(), p, cell * biggest)
	ed.hist.finish_held()   # wave 11 (fiteditor): never join a running alignment session's transaction
	var own := not ed.hist.is_open()   # assets-fix: inside a caller's transaction (import of several layers) = its step
	if own:
		ed.hist.begin(I18n.t("Place on “%s”") % MapLayers.label(frame))
	var list: Array = []
	for i in pics.size():
		var e := entry_for(pics[i], spots[i], frame, char_mode)
		if not e.is_empty():
			list.append(e)
	ed.add_items(I18n.t("Place on “%s”") % MapLayers.label(frame), list, false)
	# map images: a new picture belongs below everything else on its sub-layer (as the image tool does)
	var imgs := ed.arr("image")
	for e: Dictionary in list:
		if str(e["kind"]) == "image":
			imgs.erase(e["item"])
			imgs.append(e["item"])
	var placed: Array = list.map(func(e: Dictionary) -> Dictionary: return {"kind": str(e["kind"]), "id": str((e["item"] as Dictionary)["id"])})
	# wave 10 (linking, D15): a character put down on a mount rides it, an attachment on a character is attached
	if frame in ["character", "attachment"]:
		ed.view.flush_updates()
		ed.links.apply_drop(placed)
	if own:
		ed.hist.commit()
	ed.select(placed)
	return placed


## The new map item ({kind, item}) for one library picture on `frame` (not yet added).
func entry_for(item: Dictionary, p: Vector2, frame: String, char_mode: String = "") -> Dictionary:
	var k := str(item.get("kind", ""))
	if k == "video" or (frame == "map" and k == "image"):
		return {"kind": "image", "item": new_image(item, p)}
	if frame == "character" and k == "image" and char_mode != LibDrop.CHAR_PICTURE and ed.allows_tokens():
		return {"kind": "token", "item": new_token(item, p)}
	return {"kind": "object", "item": new_object(item, p, frame)}


func new_object(item: Dictionary, p: Vector2, frame: String) -> Dictionary:
	var o := Model.map_object(str(item.get("id", "")))
	LibDefaults.apply_to(o, item, "object")
	if not LibDefaults.raw(item).has("locked"):
		o["locked"] = frame == "map"
	o["frame"] = frame if MapLayers.OBJECT_FRAMES.has(frame) else ""
	o["layer"] = layer_for_frame(frame, "object")
	o["pos"] = Store.arr(ed.snap(p))
	return o


## A sub-layer id of `frame` that can hold `kind` (the current one when it fits; mount … note objects keep a prop
## sub-layer for their `layer` field, their `frame` decides where they render).
func layer_for_frame(frame: String, kind: String) -> String:
	var layers: Array = ed.doc.get("layers", [])
	var f := frame if frame in ["map", "prop"] else "prop"
	var subs := MapLayers.sublayers(layers, f)
	var cur := MapLayers.find_layer(layers, ed.current_layer)
	if not cur.is_empty() and MapLayers.layer_frame(cur) == f and MapLayers.can_hold(cur, kind):
		return ed.current_layer
	for l: Dictionary in subs:
		if MapLayers.can_hold(l, kind) and MapLayers.is_plain(l):
			return str(l["id"])
	for l: Dictionary in subs:
		if MapLayers.can_hold(l, kind):
			return str(l["id"])
	return ed.layer_for(kind)


func new_image(item: Dictionary, p: Vector2) -> Dictionary:
	var aid := str(item.get("id", ""))
	var img := Model.map_image(aid)
	LibDefaults.apply_to(img, item, "image")
	if not LibDefaults.raw(item).has("locked"):
		img["locked"] = true
	img["layer"] = layer_for_frame("map", "image")
	if str(item.get("kind", "")) == "video":
		img["video_audio"] = false
	var size := LibDefaults.pixel_size(item)
	# wave 12 (overlay, N3): a scene never takes its size from a picture
	var first := ed.arr("image").is_empty() and ed.arr("wall").is_empty() and ed.arr("object").is_empty() and not ed.scene.active()
	if first:
		# the first picture of an empty map gives the map its size (and the grid, when the picture's size is known: D6 —
		# "WxH" on the Map layer is the map grid; assets-fix: an explicit size mode of the asset counts too)
		img["pos"] = [0.0, 0.0]
		var gp := LibDefaults.ppc_for(item) if LibDefaults.size_known(item) else MapProps.item_ppc(item)
		if size.x > 0.0 and size.y > 0.0:
			ed.hist.touch_section("size")
			ed.doc["size"] = [size.x, size.y]
			ed.notify_section("size")
			if gp >= 8.0:
				ed.hist.touch_section("grid")
				ed.doc["grid"]["px"] = gp
				ed.notify_section("grid")
		return img
	# assets-fix (D3, one resolver): the asset's cells match the map's cells — LibDefaults.ppc_for, as in Play — and the
	# size stays LIVE (asset_ppc: MapView re-sizes the picture when the asset's size changes, LibDefaults.follow_image)
	size_from_asset(img, item)
	var shown := (size if size.x > 0.0 else Vector2(1000, 700)) * MapProps.factor(img)   # fitcore: + per-axis stretch
	img["pos"] = Store.arr((p - shown * 0.5).round())
	return img


## assets-fix: size a map image from its library asset (scale = map grid ÷ LibDefaults.ppc_for) and let it follow the
## asset's size from now on (asset_ppc).
func size_from_asset(img: Dictionary, item: Dictionary) -> void:
	if item.is_empty() or not Library.has_item(str(item.get("id", ""))):
		return   # no library asset (a registered texture): natural size, nothing to follow
	img["scale"] = LibDefaults.image_scale(item, MapGeo.grid_px(ed.doc.get("grid", {})))
	img["asset_ppc"] = LibDefaults.ppc_for(item)
	# fitcore (wave 11): an aligned map picture's y cells (its record's aspect) — follows per axis (asset_ppc_y)
	var asp := LibDefaults.aspect_for(item)
	if not is_equal_approx(asp, 1.0):
		img["stretch"] = [1.0, 1.0 / asp]
		img["asset_ppc_y"] = float(img["asset_ppc"]) * asp
	LibDefaults.stamp_align(img, item)   # fitcore-fix: offset-only record changes are followed too


func new_token(item: Dictionary, p: Vector2) -> Dictionary:
	var t := Model.token(str(item.get("name", I18n.t("Token"))))
	t["color"] = "#9aa1b0"            # the token tool's blank NPC
	t["kind"] = "npc"
	t["disposition"] = "neutral"
	(t["vision"] as Dictionary)["enabled"] = false
	t["asset_id"] = str(item.get("id", ""))
	LibDefaults.apply_to(t, item, "token")
	if LibDefaults.size_known(item):
		var nc := LibDefaults.natural_cells(item)
		t["size"] = clampf(snappedf(maxf(nc.x, nc.y), 0.5), 0.5, 12.0)
	t["pos"] = Store.arr(ed.view.snap_center(p, Store.f(t["size"], 1.0)) if ed.snap_on else p)
	return t

# ================================================================ layer afterwards (g)

## The fixed layer an item shows on (map | prop | mount | character | attachment | note | …).
func frame_of(kind: String, it: Dictionary) -> String:
	return MapLayers.item_frame(kind, it, ed.doc.get("layers", []))


## Picture layers an item may go to (LibDefaults.FRAMES minus its own; images / objects / tokens only).
func targets(kind: String, it: Dictionary) -> Array:
	if not kind in ["image", "object", "token"]:
		return []
	var cur := frame_of(kind, it)
	var out: Array = []
	for f: String in LibDefaults.FRAMES:
		if f != cur:
			out.append(f)
	return out


## Move items to a picture layer, converting where needed. char_mode on Characters: "token" (default for map images
## and objects with an image) / "picture". One undo step. Returns the resulting entries.
func to_layer(entries: Array, frame: String, char_mode: String = "") -> Array:
	var out: Array = []
	if not LibDefaults.FRAMES.has(frame) or entries.is_empty():
		return out
	ed.hist.begin(I18n.t("Move to layer “%s”") % MapLayers.label(frame))
	var remove: Array = []
	var add: Array = []
	for e: Dictionary in entries:
		var kind := str(e.get("kind", ""))
		var id := str(e.get("id", ""))
		var it := ed.find(kind, id)
		if it.is_empty():
			continue
		var aid := str(it.get("asset_id", ""))
		var is_img := MapAssets.kind(aid) == "image"
		match kind:
			"image":
				if frame in ["map", "prop"]:
					ed.hist.touch(kind, id)
					it["layer"] = layer_for_frame(frame, "image")
					out.append(e)
				elif frame == "character" and char_mode != LibDrop.CHAR_PICTURE and is_img and ed.allows_tokens():
					var t := token_from(it, image_center(it), image_cells(it))
					remove.append(e)
					add.append({"kind": "token", "item": t})
				else:
					var o := object_from_image(it, frame)
					remove.append(e)
					add.append({"kind": "object", "item": o})
			"object":
				if frame == "character" and char_mode == LibDrop.CHAR_TOKEN and is_img and ed.allows_tokens():
					var nc := LibDefaults.natural_cells(Library.get_item(aid)) * Store.f(it.get("scale", 1.0), 1.0)
					var t2 := token_from(it, Store.v2(it.get("pos")), maxf(nc.x, nc.y) if nc.x > 0.0 else 1.0)
					copy_links(it, t2)   # linking: parent, kind, offset, constraints, squad
					remove.append(e)
					add.append({"kind": "token", "item": t2})
				else:
					ed.hist.touch(kind, id)
					it["frame"] = frame if MapLayers.OBJECT_FRAMES.has(frame) else ""
					var l := ed.layer(str(it.get("layer", "")))
					if frame in ["map", "prop"] and (l.is_empty() or MapLayers.layer_frame(l) != frame):
						it["layer"] = layer_for_frame(frame, "object")
					out.append(e)
			"token":
				if MapLayers.TOKEN_FRAMES.has(frame) and not (frame == "character" and char_mode == LibDrop.CHAR_PICTURE):
					ed.hist.touch(kind, id)
					it["frame"] = frame
					out.append(e)
				elif is_img or aid.is_empty() == false:
					var o2 := object_from_token(it, frame)
					remove.append(e)
					add.append({"kind": "object", "item": o2})
	if not remove.is_empty():
		_repoint(remove, add)
		ed.remove_items("", remove)
	if not add.is_empty():
		ed.add_items("", add, false)
		for a: Dictionary in add:
			out.append({"kind": str(a["kind"]), "id": str((a["item"] as Dictionary)["id"])})
	ed.notify_items(out)
	ed.view.update_layers()
	ed.hist.commit()
	ed.select(out)
	return out


## Children attached to a converted item hang on its replacement (remove_items would detach them otherwise).
func _repoint(removed: Array, added: Array) -> void:
	var pool: Array = ed.arr("token") + ed.arr("object")
	for i in removed.size():
		var old_id := str(removed[i]["id"])
		var new_id := str((added[i]["item"] as Dictionary)["id"]) if i < added.size() else ""
		for c in MapAttach.children_of(pool, old_id):
			var ck := "object" if ed.find("token", str(c.get("id", ""))).is_empty() else "token"
			ed.hist.touch(ck, str(c.get("id", "")))
			c["attached_to"] = new_id


func image_center(img: Dictionary) -> Vector2:
	var n := ed.view.get_item_node("image", str(img.get("id", ""))) as MapImage
	if n != null:
		return n.get_bounds().get_center()
	var size := LibDefaults.pixel_size(Library.get_item(str(img.get("asset_id", "")))) * MapProps.factor(img)   # fitcore: + stretch
	return Store.v2(img.get("pos")) + (size * 0.5).rotated(deg_to_rad(Store.f(img.get("rotation", 0.0))))


## Size of a placed map image in cells of its longer side.
func image_cells(img: Dictionary) -> float:
	var n := ed.view.get_item_node("image", str(img.get("id", ""))) as MapImage
	var px := n.get_size() if n != null else LibDefaults.pixel_size(Library.get_item(str(img.get("asset_id", ""))))
	var st := Store.v2(img.get("stretch", [1, 1]), Vector2.ONE)
	var shown := px * Store.f(img.get("scale", 1.0), 1.0) * st
	return maxf(shown.x, shown.y) / maxf(1.0, ed.view.get_cell_px())


## A map image → an object on `frame` with the same place, look and size (scale through the asset's px per cell).
func object_from_image(img: Dictionary, frame: String) -> Dictionary:
	var aid := str(img.get("asset_id", ""))
	var o := Model.map_object(aid)
	o["frame"] = frame if MapLayers.OBJECT_FRAMES.has(frame) else ""
	o["layer"] = layer_for_frame(frame, "object")
	o["pos"] = Store.arr(image_center(img))
	o["rotation"] = Store.f(img.get("rotation", 0.0))
	var st := Store.v2(img.get("stretch", [1, 1]), Vector2.ONE)
	o["scale"] = maxf(0.01, Store.f(img.get("scale", 1.0), 1.0) * (st.x + st.y) * 0.5 * MapAssets.ppc(aid) / maxf(1.0, ed.view.get_cell_px()))
	for k: String in ["opacity", "locked", "gm_only", "flip_h", "flip_v", "label", "gm_note", "name"]:
		if img.has(k):
			o[k] = img[k]
	o["size_v"] = LibDefaults.SIZE_V
	return o


## A token (asset image) → an object (picture) on `frame`.
func object_from_token(t: Dictionary, frame: String) -> Dictionary:
	var aid := str(t.get("asset_id", ""))
	var o := Model.map_object(aid)
	o["frame"] = frame if MapLayers.OBJECT_FRAMES.has(frame) else ""
	o["layer"] = layer_for_frame(frame, "object")
	o["pos"] = Store.arr(Store.v2(t.get("pos")))
	o["rotation"] = wrapf(Store.f(t.get("rotation", 0.0)), -180.0, 180.0)
	o["gm_only"] = bool(t.get("hidden", false))
	o["locked"] = bool(t.get("locked", false))
	o["name"] = str(t.get("name", ""))
	for k: String in ["gm_note", "flip_h", "flip_v"]:
		if t.has(k):
			o[k] = t[k]
	copy_links(t, o)   # linking: parent, kind, offset, constraints, squad
	var nc := LibDefaults.natural_cells(Library.get_item(aid))
	if nc.x > 0.0:
		o["scale"] = maxf(0.05, Store.f(t.get("size", 1.0), 1.0) / maxf(nc.x, nc.y))
	o["size_v"] = LibDefaults.SIZE_V
	return o


## wave 10 (linking): the link fields (MapAttach.LINK_KEYS) and the squad of `from` onto `to` (conversions).
static func copy_links(from: Dictionary, to: Dictionary) -> void:
	for k: String in MapAttach.LINK_KEYS:
		if from.has(k):
			var v: Variant = from[k]
			to[k] = (v as Array).duplicate() if v is Array else ((v as Dictionary).duplicate(true) if v is Dictionary else v)
		else:
			to.erase(k)
	to["squad"] = str(from.get("squad", ""))


## A picture (object / map image) → an NPC token of `cells` size at `pos`.
func token_from(it: Dictionary, pos: Vector2, cells: float) -> Dictionary:
	var item := Library.get_item(str(it.get("asset_id", "")))
	var t := new_token(item if not item.is_empty() else {"id": str(it.get("asset_id", "")), "name": str(it.get("name", ""))}, pos)
	t["pos"] = Store.arr(pos)
	t["size"] = clampf(snappedf(cells, 0.25), 0.25, 12.0)
	t["rotation"] = fposmod(Store.f(it.get("rotation", 0.0)), 360.0)
	t["hidden"] = bool(it.get("gm_only", false))
	t["locked"] = bool(it.get("locked", false))
	var nm := str(it.get("name", ""))
	if not nm.is_empty():
		t["name"] = nm
	for k: String in ["gm_note", "flip_h", "flip_v"]:
		if it.has(k):
			t[k] = it[k]
	return t

# ================================================================ asset defaults (D3)

## Images, objects and tokens of the open map (every level) whose asset is one of `asset_ids`: [{kind, item}].
func copies(asset_ids: Array) -> Array:
	var want := {}
	for a: Variant in asset_ids:
		want[str(a)] = true
	var out: Array = []
	for kind: String in ["image", "object", "token"]:
		for it: Variant in ed.arr(kind):
			if it is Dictionary and want.has(str((it as Dictionary).get("asset_id", ""))):
				out.append({"kind": kind, "item": it, "level": ""})
	for lid in MapLevels.ids(ed.doc):
		if lid == MapLevels.active_id(ed.doc):
			continue
		var data := MapLevels.data_of(ed.doc, lid)
		for kind: String in ["image", "object", "token"]:
			for it: Variant in data.get(MapView.ALL_ARRAYS.get(kind, ""), []):
				if it is Dictionary and want.has(str((it as Dictionary).get("asset_id", ""))):
					out.append({"kind": kind, "item": it, "level": lid})
	return out


## Push changed COPIED defaults onto the copies on this map (every level). A changed default layer moves objects /
## images between the picture layers where no conversion is needed. One undo step (the whole document is snapshotted
## for copies on other levels). Returns how many copies changed.
func apply_defaults(asset_ids: Array, keys: PackedStringArray) -> int:
	var list := copies(asset_ids)
	if list.is_empty():
		return 0
	var other_levels := list.any(func(c: Dictionary) -> bool: return not str(c["level"]).is_empty())
	ed.hist.begin(I18n.t("Update copies"))
	if other_levels:
		ed.hist.touch_section("levels")
	var n := 0
	var touched: Array = []
	for c: Dictionary in list:
		var it: Dictionary = c["item"]
		var kind := str(c["kind"])
		var item := Library.get_item(str(it.get("asset_id", "")))
		if str(c["level"]).is_empty():
			ed.hist.touch(kind, str(it.get("id", "")))
		var ch := LibDefaults.push_to(it, item, kind, keys)
		if keys.has("frame") and kind == "object":
			var f := str(LibDefaults.of(item)["frame"])
			if LibDefaults.FRAMES.has(f) and frame_of(kind, it) != f:
				it["frame"] = f if MapLayers.OBJECT_FRAMES.has(f) else ""
				if f in ["map", "prop"]:
					it["layer"] = layer_for_frame(f, "object")
				ch = true
		if ch:
			n += 1
			if str(c["level"]).is_empty():
				touched.append({"kind": kind, "id": str(it.get("id", ""))})
	ed.notify_items(touched)
	ed.view.update_layers()
	ed.hist.commit()
	return n


## "Edit defaults" of library pictures from the editor; asks whether to update the copies on this map.
func edit_defaults(asset_ids: Array) -> void:
	LibDefaultsPanel.open_dialog(ed, asset_ids, {"scope": "map",
		"count": func(ids: Array) -> int: return copies(ids).size(),
		"apply": func(ids: Array, keys: PackedStringArray) -> void:
			var n := apply_defaults(ids, keys)
			if n > 0:
				App.toast(I18n.t("%d copies updated – ⌘Z undoes.") % n, "success")})
