extends Node
## Wave 9 (KEY layersedit): fixed layer frame, sub-layers, per-level layers, opacity, groups, outliner, attachments:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/layersedit_test.gd
##  1  migration of maps in the OLD formats (fixtures below: 4-layer map with labels / drawings on old layers, a
##     custom layer above "Overhead", a 2-layer map, a map without any layer list, a wave-7/8 multi-level map with
##     one shared list) — lossless, idempotent, JSON round trip
##  2  render order per kind (headless node order in the map world), GM-top token root, note band, grid on the map
##  3  layers per level (switch, add level, transfer copies the sub-layer)
##  4  opacity of sub-layers and fixed layers (modulate on the layer node), GM-only sub-layer culled for players
##  5  groups: hidden / locked groups in MapView; editor group operations with undo
##  6  outliner: sections, search filter, rename, toggles, opacity slider, drag-and-drop plans (sub-layer, group,
##     z order, fixed layer of tokens / objects)
##  7  attachments + mounts: MapAttach math, MapView follow (move / rotate / drag / delete), editor ops with undo
##  8  runtime scene items (Play): rendered on their fixed layer, picked, attached to tokens

var failures := 0
var ed: MapEditorView

## A map as saved before wave 9: layers without `frame`, a custom layer above "Overhead", a label on the GM layer,
## a drawing on a hidden custom layer, a label + drawing on "objects".
const OLD_MAP := """{
 "version": 1, "name": "Old crypt", "size": [2000, 1500],
 "layers": [
  {"id": "ground", "name": "Boden", "visible": true, "locked": false, "gm_only": false},
  {"id": "objects", "name": "Objekte", "visible": true, "locked": false, "gm_only": false},
  {"id": "deko", "name": "Deko", "visible": false, "locked": false, "gm_only": false},
  {"id": "above", "name": "Überkopf", "visible": true, "locked": false, "gm_only": false},
  {"id": "canopy", "name": "Baumkronen", "visible": true, "locked": true, "gm_only": false},
  {"id": "gm", "name": "Nur SL", "visible": true, "locked": false, "gm_only": true}
 ],
 "images": [{"id": "img1", "asset_id": "", "layer": "ground", "pos": [0, 0], "scale": 1.0, "rotation": 0.0, "opacity": 1.0, "locked": true}],
 "objects": [
  {"id": "crate", "asset_id": "", "name": "Crate", "layer": "objects", "pos": [500, 500], "rotation": 0.0, "scale": 1.0, "z": 0},
  {"id": "tree", "asset_id": "", "name": "Oak", "layer": "canopy", "pos": [900, 500], "rotation": 0.0, "scale": 1.0, "z": 0}
 ],
 "roofs": [{"id": "roof1", "kind": "rect", "points": [[100, 100], [400, 300]], "layer": "above"}],
 "labels": [
  {"id": "lab1", "text": "Crypt", "pos": [300, 300], "layer": "objects"},
  {"id": "lab2", "text": "Secret", "pos": [600, 300], "layer": "gm"}
 ],
 "drawings": [
  {"id": "dr1", "kind": "line", "points": [[0, 0], [100, 100]], "layer": "objects"},
  {"id": "dr2", "kind": "line", "points": [[0, 0], [50, 50]], "layer": "deko"}
 ],
 "tokens": [{"id": "pc1", "name": "Ayla", "kind": "pc", "pos": [450, 450]}],
 "notes": [{"id": "n1", "title": "Trap", "pos": [700, 700]}],
 "walls": [], "lights": [], "sounds": [], "regions": []
}"""

## Two layers only (very early maps).
const OLD_2 := """{"name": "Two", "size": [1000, 800],
 "layers": [{"id": "base", "name": "Base", "visible": true, "locked": false, "gm_only": false},
            {"id": "top", "name": "Top", "visible": true, "locked": false, "gm_only": false}],
 "objects": [{"id": "o1", "asset_id": "", "layer": "top", "pos": [100, 100]}],
 "labels": [{"id": "l1", "text": "Hi", "pos": [10, 10], "layer": "top"}]}"""

## A wave-7/8 multi-level map: one shared layer list, the upper level's content in levels[1].data.
const OLD_LEVELS := """{"name": "Tower", "size": [1200, 1200], "active_level": "main",
 "layers": [{"id": "ground", "name": "Ground", "visible": true, "locked": false, "gm_only": false},
            {"id": "objects", "name": "Objects", "visible": true, "locked": false, "gm_only": false},
            {"id": "above", "name": "Overhead", "visible": true, "locked": false, "gm_only": false},
            {"id": "gm", "name": "GM only", "visible": true, "locked": false, "gm_only": true}],
 "labels": [{"id": "lm", "text": "Hall", "pos": [10, 10], "layer": "objects"}],
 "levels": [
  {"id": "main", "name": "Ground floor", "elevation": 0, "outdoor": true, "data": {}},
  {"id": "up", "name": "Tower top", "elevation": 10, "outdoor": true, "data": {
     "labels": [{"id": "lu", "text": "Lookout", "pos": [20, 20], "layer": "gm"}],
     "objects": [{"id": "ou", "asset_id": "", "layer": "objects", "pos": [50, 50]}],
     "stairs": [{"id": "s2", "kind": "stairs", "pos": [100, 100], "target_level": "main", "link": "s1"}]}}
 ],
 "stairs": [{"id": "s1", "kind": "stairs", "pos": [100, 100], "target_level": "up", "link": "s2"}]}"""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _parse(s: String) -> Dictionary:
	var v: Variant = JSON.parse_string(s)
	return v if v is Dictionary else {}


func run() -> void:
	await Library.wait_idle()
	_test_migration()
	_test_migration_levels()
	await _test_render_order()
	await _test_opacity_groups_view()
	_test_attach_math()
	await _test_attach_view()
	await _test_runtime_items()
	await _open_editor()
	await _test_per_level_editor()
	await _test_editor_groups()
	await _test_outliner()
	await _test_editor_attach()
	ed.queue_free()
	await get_tree().process_frame
	print("layersedit_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ 1 migration

func _test_migration() -> void:
	var doc := _parse(OLD_MAP)
	Model.fill(doc, Model.map())
	MapLevels.migrate(doc)
	var L: Array = doc["layers"]
	var f := func(id: String) -> Dictionary: return MapLayers.find_layer(L, id)
	check(str(f.call("ground")["frame"]) == "map", "ground -> map")
	check(str(f.call("objects")["frame"]) == "prop" and not bool(f.call("objects")["overhead"]), "objects -> prop")
	check(str(f.call("deko")["frame"]) == "prop" and not bool(f.call("deko")["visible"]), "custom layer -> prop, keeps hidden")
	check(str(f.call("above")["frame"]) == "prop" and bool(f.call("above")["overhead"]), "above -> prop overhead band")
	check(bool(f.call("canopy")["overhead"]) and bool(f.call("canopy")["locked"]), "custom layer above Overhead stays above (overhead), keeps lock")
	check(str(f.call("gm")["frame"]) == "prop" and bool(f.call("gm")["gm_only"]) and not bool(f.call("gm")["overhead"]), "gm -> prop sub-layer, GM only")
	check(L.all(func(l: Dictionary) -> bool: return is_equal_approx(Store.f(l.get("opacity", -1.0)), 1.0)), "every sub-layer gets opacity 1")
	var labs: Array = doc["labels"]
	var l1: Dictionary = labs[0]
	var l2: Dictionary = labs[1]
	check(str(l1["layer"]) == "text" and str(f.call("text")["frame"]) == "text", "plain label -> text sub-layer")
	var l2l: Dictionary = f.call(str(l2["layer"]))
	check(str(l2l.get("frame", "")) == "text" and bool(l2l.get("gm_only", false)) and str(l2["layer"]) != "text", "label of the GM layer -> own GM-only text sub-layer (%s)" % str(l2["layer"]))
	var dr: Array = doc["drawings"]
	check(str((dr[0] as Dictionary)["layer"]) == "drawings", "plain drawing -> drawings sub-layer")
	var d2l: Dictionary = f.call(str((dr[1] as Dictionary)["layer"]))
	check(str(d2l.get("frame", "")) == "drawing" and not bool(d2l.get("visible", true)), "drawing of a hidden layer stays hidden (%s)" % str((dr[1] as Dictionary)["layer"]))
	check(str((doc["objects"] as Array)[0]["layer"]) == "objects" and str((doc["objects"] as Array)[1]["layer"]) == "canopy" and str((doc["roofs"] as Array)[0]["layer"]) == "above" and str((doc["images"] as Array)[0]["layer"]) == "ground", "other items keep their layer ids")
	check(str(f.call("ground")["name"]) == "Boden" and str(f.call("canopy")["name"]) == "Baumkronen", "names kept")
	var once := JSON.stringify(doc)
	check(not MapLayers.migrate(doc) and JSON.stringify(doc) == once, "migration is idempotent")
	var back := _parse(JSON.stringify(doc))
	Model.fill(back, Model.map())
	MapLevels.migrate(back)
	check(JSON.stringify(back, "", true) == JSON.stringify(JSON.parse_string(JSON.stringify(doc)), "", true), "JSON round trip unchanged (saved + loaded + migrated again)")
	check(MapLayers.item_frame("label", l2, L) == "text" and MapLayers.item_frame("object", (doc["objects"] as Array)[0], L) == "prop" and MapLayers.item_frame("image", (doc["images"] as Array)[0], L) == "map" and MapLayers.item_frame("token", (doc["tokens"] as Array)[0], L) == "character" and MapLayers.item_frame("note", {}, L) == "note", "item_frame per kind")
	# two layers: the first becomes the map, the second props
	var two := _parse(OLD_2)
	Model.fill(two, Model.map())
	MapLevels.migrate(two)
	check(str(MapLayers.find_layer(two["layers"], "base")["frame"]) == "map" and str(MapLayers.find_layer(two["layers"], "top")["frame"]) == "prop", "2-layer map: base -> map, top -> prop")
	check(str((two["labels"] as Array)[0]["layer"]) == "text" and str((two["objects"] as Array)[0]["layer"]) == "top", "2-layer map: label rehomed, object kept")
	check(not MapLayers.sublayers(two["layers"], "drawing").is_empty(), "2-layer map gets a drawing sub-layer")
	# no layer list at all
	var bare := {"name": "Bare", "size": [500, 500], "labels": [{"id": "x", "text": "a", "pos": [0, 0]}]}
	Model.fill(bare, Model.map())
	MapLevels.migrate(bare)
	check(MapLayers.sublayers(bare["layers"], "map").size() == 1 and str((bare["labels"] as Array)[0].get("layer", "")) == "text", "map without layers: default frame, label on text")
	# fresh maps need nothing
	var fresh := Model.map()
	MapLevels.migrate(fresh)
	check(MapLayers.sublayers(fresh["layers"], "text").size() == 1 and MapLayers.sublayers(fresh["layers"], "drawing").size() == 1 and (fresh["layers"] as Array).size() == 6, "new map: 6 sub-layers incl. drawings + text")


func _test_migration_levels() -> void:
	var doc := _parse(OLD_LEVELS)
	Model.fill(doc, Model.map())
	MapLevels.migrate(doc)
	var up := MapLevels.data_of(doc, "up")
	check(up.get("layers") is Array and (up["layers"] as Array) != (doc["layers"] as Array) or not is_same(up["layers"], doc["layers"]), "every level owns a copy of the old shared list")
	check(not MapLayers.find_layer(up["layers"], "gm").is_empty() and str(MapLayers.find_layer(up["layers"], "above")["frame"]) == "prop", "upper level's copy is migrated")
	var lu: Dictionary = (up["labels"] as Array)[0]
	check(bool(MapLayers.find_layer(up["layers"], str(lu["layer"])).get("gm_only", false)) and str(MapLayers.find_layer(up["layers"], str(lu["layer"])).get("frame", "")) == "text", "inactive level's GM label -> its own GM text sub-layer")
	check(str((doc["labels"] as Array)[0]["layer"]) == "text", "active level's label -> text")
	check(str((up["objects"] as Array)[0]["layer"]) == "objects", "inactive level's object keeps its layer")
	# per level: edit one, the other keeps its own
	(doc["layers"] as Array).append(Model.sublayer("only-main", "Main only", "prop"))
	check(MapLayers.find_layer(MapLevels.data_of(doc, "up")["layers"], "only-main").is_empty(), "sub-layer added on one level only")
	check(MapLevels.switch(doc, "up") and MapLayers.find_layer(doc["layers"], "only-main").is_empty() and not MapLayers.find_layer(MapLevels.data_of(doc, "main")["layers"], "only-main").is_empty(), "switch swaps the sub-layer lists")
	MapLevels.switch(doc, "main")
	check(MapLevels.stair_target(doc, (doc["stairs"] as Array)[0]).get("level", "") == "up", "stairs keep working")
	# a new level starts with the structure of its source level, a transfer brings the sub-layer along
	var nl := MapLevels.add(doc, "Roof")
	check(not MapLayers.find_layer(MapLevels.data_of(doc, str(nl["id"]))["layers"], "only-main").is_empty(), "new level copies the sub-layer structure")
	var o := Model.map_object("")
	o["layer"] = "special"
	(doc["layers"] as Array).append(Model.sublayer("special", "Special", "prop", {"opacity": 0.5}))
	(doc["objects"] as Array).append(o)
	MapLevels.transfer(doc, [{"kind": "object", "id": str(o["id"])}], "up", false)
	var ul := MapLayers.find_layer(MapLevels.data_of(doc, "up")["layers"], "special")
	check(not ul.is_empty() and is_equal_approx(Store.f(ul["opacity"]), 0.5), "transfer creates the sub-layer on the target level")
	# snapshot / restore covers the per-level lists
	var snap := MapLevels.snapshot(doc)
	(doc["layers"] as Array).clear()
	MapLevels.restore(doc, snap)
	check(not MapLayers.find_layer(doc["layers"], "special").is_empty(), "snapshot / restore keeps the sub-layers")

# ================================================================ 2 render order

func _view_with(doc: Dictionary) -> MapView:
	var v := MapView.new()
	v.size = Vector2(800, 600)
	add_child(v)
	v.set_map(doc)
	return v


func _after(a: Node, b: Node) -> bool:
	return a != null and b != null and a.is_greater_than(b)


func _test_render_order() -> void:
	var doc := Model.map("Order", 2000, 1500)
	var img := Model.map_image("")
	var obj := Model.map_object("")
	obj["pos"] = [500, 500]
	var roof := Model.roof()
	roof["points"] = [[100, 100], [400, 300]]
	var lab := Model.text_label("A")
	var dr := Model.drawing("line")
	dr["points"] = [[0, 0], [50, 50]]
	var shp := Model.pattern_shape("", "rect")
	shp["points"] = [[0, 0], [200, 200]]
	var tok := Model.token("Ayla")
	tok["pos"] = [600, 600]
	var horse := Model.token("Horse")
	horse["kind"] = "npc"
	horse["frame"] = "mount"
	horse["pos"] = [700, 700]
	var torch := Model.map_object("")
	torch["frame"] = "attachment"
	(doc["images"] as Array).append(img)
	(doc["objects"] as Array).append_array([obj, torch])
	(doc["roofs"] as Array).append(roof)
	(doc["labels"] as Array).append(lab)
	(doc["drawings"] as Array).append(dr)
	(doc["shapes"] as Array).append(shp)
	(doc["tokens"] as Array).append_array([tok, horse])
	(doc["notes"] as Array).append(Model.map_note())
	doc["fog"]["enabled"] = false
	var v := _view_with(doc)
	await get_tree().process_frame
	v.flush_updates()
	var n := func(kind: String, d: Dictionary) -> Node: return v.get_item_node(kind, str(d["id"]))
	var bands: Array = MapLayers.BANDS
	for i in range(1, bands.size()):
		check(_after(v.band_node(bands[i]), v.band_node(bands[i - 1])), "band %s above %s" % [bands[i], bands[i - 1]])
	check(v.band_node("map").is_ancestor_of(n.call("image", img)) and v.band_node("map").is_ancestor_of(n.call("shape", shp)), "image + floor shape on the map band")
	check(v.band_node("prop").is_ancestor_of(n.call("object", obj)), "object on the prop band")
	check(v.band_node("overhead").is_ancestor_of(n.call("roof", roof)), "roof in the overhead band")
	check(v.band_node("text").is_ancestor_of(n.call("label", lab)), "label on the text band")
	check(v.band_node("drawing").is_ancestor_of(n.call("drawing", dr)), "drawing on the drawing band")
	check(v.band_node("character").is_ancestor_of(n.call("token", tok)), "token on the character band")
	check(v.band_node("mount").is_ancestor_of(n.call("token", horse)), "mount token on the mount band")
	check(v.band_node("attachment").is_ancestor_of(n.call("object", torch)), "object with frame attachment on the attachment band")
	check(v.band_node("fog").is_ancestor_of(v.fog), "fog on the fog band")
	check(_after(n.call("roof", roof), n.call("token", tok)), "overhead roof renders above characters")
	check(_after(n.call("token", tok), n.call("object", obj)) and _after(n.call("object", obj), n.call("drawing", dr)) and _after(n.call("drawing", dr), n.call("image", img)), "map < drawing < prop < character")
	var grid: Node = v.band_node("map").get_child(v.band_node("map").get_child_count() - 1)
	check(grid is MapGrid, "grid tops the map band")
	check(v.band_node("note").get_children().any(func(c: Node) -> bool: return c is MapDrawNode and c.visibility_layer == MapView.LAYER_GM), "map notes drawn on the note band (GM only)")
	# a hidden monster goes to the GM-only root above the overhead band; revealed it returns to its band
	var mon := Model.token("Ghoul")
	mon["kind"] = "monster"
	mon["hidden"] = true
	mon["pos"] = [200, 200]
	v.add_token(mon)
	v.flush_updates()
	var mn: Node = n.call("token", mon)
	check(_after(mn, v.band_node("overhead")) and not v.band_node("character").is_ancestor_of(mn), "hidden monster drawn above the overhead band (GM)")
	mon["hidden"] = false
	v.update_token(str(mon["id"]))
	v.flush_updates()
	check(not v.band_node("character").is_ancestor_of(mn), "monster under a visible roof stays in the GM root (players cannot see it)")
	mon["pos"] = [1500, 1200]
	v.update_token(str(mon["id"]))
	v.flush_updates()
	check(v.band_node("character").is_ancestor_of(mn), "monster in the open: back on the character band")
	# moving a sub-layer to the overhead band moves its objects
	MapLayers.find_layer(doc["layers"], "objects")["overhead"] = true
	v.update_layers()
	check(v.band_node("overhead").is_ancestor_of(n.call("object", obj)), "sub-layer flagged overhead -> its objects above characters")
	MapLayers.find_layer(doc["layers"], "objects")["overhead"] = false
	v.update_layers()
	check(v.band_node("prop").is_ancestor_of(n.call("object", obj)), "and back")
	# token frame change through update_item
	tok["frame"] = "attachment"
	v.update_token(str(tok["id"]))
	check(v.band_node("attachment").is_ancestor_of(n.call("token", tok)), "token frame -> attachment band")
	check(v.frame_node("ruler") != null and v.band_node("ruler").is_ancestor_of(v.frame_node("ruler")) and v.frame_node("pointer") != null, "frame_node hosts for rulers / pointers")
	# picking order follows the frame: the overhead roof before the object below it
	obj["pos"] = [250, 200]
	v.update_item("object", str(obj["id"]))
	var hits := v.pick(Vector2(250, 200), ["roof", "object"], {"include_locked": true})
	check(hits.size() >= 2 and str(hits[0]["kind"]) == "roof", "pick: the topmost fixed layer first")
	v.queue_free()

# ================================================================ 4 / 5 opacity, groups (MapView)

func _test_opacity_groups_view() -> void:
	var doc := Model.map("Opacity", 2000, 1500)
	var obj := Model.map_object("")
	obj["pos"] = [500, 500]
	obj["group"] = "g1"
	var obj2 := Model.map_object("")
	obj2["pos"] = [900, 500]
	(doc["objects"] as Array).append_array([obj, obj2])
	var v := _view_with(doc)
	await get_tree().process_frame
	MapLayers.find_layer(doc["layers"], "objects")["opacity"] = 0.4
	MapLayers.set_frame_setting(doc, "map", "opacity", 0.7)
	MapLayers.find_layer(doc["layers"], "ground")["gm_only"] = true
	v.update_layers()
	var on: Node2D = v.get_item_node("object", str(obj["id"]))
	var layer_node: Node2D = on.get_parent().get_parent()
	check(is_equal_approx(layer_node.modulate.a, 0.4), "sub-layer opacity -> modulate of its node (%f)" % layer_node.modulate.a)
	check(is_equal_approx(v.band_node("map").modulate.a, 0.7), "fixed-layer opacity -> band modulate")
	var ground_node: Node2D = v.band_node("map").get_node("Layer_ground")
	check(ground_node.visibility_layer == MapView.LAYER_GM, "GM-only sub-layer culled for players")
	MapLayers.set_frame_setting(doc, "prop", "visible", false)
	v.update_layers()
	check(not v.band_node("prop").visible and not v.band_node("overhead").visible, "eye of Props hides the prop + overhead bands")
	check(v.pick(Vector2(500, 500), ["object"]).is_empty(), "hidden fixed layer: nothing picked")
	MapLayers.set_frame_setting(doc, "prop", "visible", true)
	# groups
	(doc["groups"] as Array).append({"id": "g1", "name": "Camp", "visible": false, "locked": false, "collapsed": false})
	v.update_layers()
	check(not on.visible and (v.get_item_node("object", str(obj2["id"])) as Node2D).visible, "hidden group hides its members only")
	check(v.pick(Vector2(500, 500), ["object"]).is_empty(), "hidden group member not picked")
	(doc["groups"][0] as Dictionary)["visible"] = true
	(doc["groups"][0] as Dictionary)["locked"] = true
	v.update_layers()
	check(on.visible and v.pick(Vector2(500, 500), ["object"]).is_empty() and not v.pick(Vector2(500, 500), ["object"], {"include_locked": true}).is_empty(), "locked group: visible, picked only with include_locked")
	MapLayers.set_frame_setting(doc, "prop", "locked", true)
	v.update_layers()
	check(v.pick(Vector2(900, 500), ["object"]).is_empty(), "locked fixed layer: not picked")
	v.queue_free()

# ================================================================ 7 attachments

func _test_attach_math() -> void:
	var horse := Model.token("Horse")
	horse["pos"] = [100.0, 100.0]
	var rider := Model.token("Rider")
	rider["pos"] = [130.0, 100.0]
	var torch := Model.map_object("")
	torch["pos"] = [130.0, 80.0]
	var items: Array = [horse, rider, torch]
	check(MapAttach.mount(items, rider, horse) and str(horse["frame"]) == "mount" and str(rider["attach_kind"]) == "ride", "mount: rider rides, horse on the mount layer")
	check(MapAttach.attach(items, torch, rider), "torch attached to the rider")
	check(not MapAttach.attach(items, horse, torch), "cycle refused")
	check(not MapAttach.attach(items, horse, horse), "self refused")
	horse["pos"] = [200.0, 200.0]
	horse["rotation"] = 90.0
	var moved := MapAttach.follow(items, str(horse["id"]))
	check(moved.size() == 2, "follow moves rider + torch (%d)" % moved.size())
	check(Store.v2(rider["pos"]).distance_to(Vector2(200, 230)) < 0.01, "rider rotated with the horse: %s" % str(rider["pos"]))
	check(Store.v2(torch["pos"]).distance_to(Vector2(220, 230)) < 0.01, "torch follows the rider (two levels): %s" % str(torch["pos"]))
	check(is_equal_approx(Store.f(torch["rotation"]), 90.0), "torch turns with the chain")
	check(MapAttach.riders(items, str(horse["id"])).size() == 1 and MapAttach.mount_of(items, rider) == horse, "riders / mount_of")
	check(MapAttach.descendants(items, str(horse["id"])).size() == 2, "descendants")
	var gone := MapAttach.on_deleted(items, str(rider["id"]))
	check(gone.size() == 1 and not MapAttach.is_attached(torch) and Store.v2(torch["pos"]).distance_to(Vector2(220, 230)) < 0.01, "deleting a parent detaches its children in place")


func _test_attach_view() -> void:
	var doc := Model.map("Attach", 2000, 1500)
	doc["fog"]["enabled"] = false
	var horse := Model.token("Horse")
	horse["kind"] = "npc"
	horse["pos"] = [500.0, 500.0]
	var rider := Model.token("Rider")
	rider["pos"] = [500.0, 450.0]
	var banner := Model.map_object("")
	banner["pos"] = [520.0, 430.0]
	(doc["tokens"] as Array).append_array([horse, rider])
	(doc["objects"] as Array).append(banner)
	var v := _view_with(doc)
	await get_tree().process_frame
	check(v.attach_item("token", str(rider["id"]), "token", str(horse["id"]), MapAttach.RIDE), "MapView.attach_item ride")
	check(v.band_node("mount").is_ancestor_of(v.get_item_node("token", str(horse["id"]))), "the mount moved to the mount band")
	check(v.attach_item("object", str(banner["id"]), "token", str(rider["id"])), "banner attached to the rider")
	v.move_token(str(horse["id"]), Vector2(800, 500))
	check(Store.v2(rider["pos"]).distance_to(Vector2(800, 450)) < 0.01 and (v.get_item_node("token", str(rider["id"])) as Node2D).position.distance_to(Vector2(800, 450)) < 0.01, "move_token carries the rider (doc + node)")
	check(Store.v2(banner["pos"]).distance_to(Vector2(820, 430)) < 0.01, "and the rider's banner")
	v.set_token_rotation(str(horse["id"]), 180.0)
	check(Store.v2(rider["pos"]).distance_to(Vector2(800, 550)) < 0.01, "rotating the mount turns the rider around it")
	# a drag moves the children visually, the drop commits
	v.begin_token_drag(str(horse["id"]))
	v.drag_token(str(horse["id"]), Vector2(1000, 500), false)
	check((v.get_item_node("token", str(rider["id"])) as Node2D).position.distance_to(Vector2(1000, 550)) < 0.01 and Store.v2(rider["pos"]).distance_to(Vector2(800, 550)) < 0.01, "drag: rider follows visually, doc unchanged")
	v.end_token_drag(str(horse["id"]), false)
	check((v.get_item_node("token", str(rider["id"])) as Node2D).position.distance_to(Vector2(800, 550)) < 0.01, "cancelled drag: rider back")
	# moving the child alone keeps it attached with a new offset
	rider["pos"] = [760.0, 550.0]
	v.update_token(str(rider["id"]))
	v.move_token(str(horse["id"]), Vector2(700, 500))
	check(Store.v2(rider["pos"]).distance_to(Vector2(660, 550)) < 0.01, "child moved alone keeps its new offset: %s" % str(rider["pos"]))
	v.remove_token(str(horse["id"]))
	check(not MapAttach.is_attached(rider), "deleting the mount detaches the rider")
	v.queue_free()


func _test_runtime_items() -> void:
	var doc := Model.map("Runtime", 2000, 1500)
	doc["fog"]["enabled"] = false
	var pc := Model.token("Ayla")
	pc["pos"] = [400.0, 400.0]
	(doc["tokens"] as Array).append(pc)
	var v := _view_with(doc)
	await get_tree().process_frame
	var cond := Model.map_object("")
	cond["frame"] = "attachment"
	cond["pos"] = [420.0, 380.0]
	var prop := Model.map_object("")
	prop["frame"] = "prop"
	prop["pos"] = [900.0, 900.0]
	var items: Array = [cond, prop]
	v.set_runtime_items(items)
	check(v.band_node("attachment").is_ancestor_of(v.get_item_node("runtime", str(cond["id"]))), "runtime item on the attachment band")
	check(v.band_node("prop").is_ancestor_of(v.get_item_node("runtime", str(prop["id"]))), "runtime prop on the prop band")
	check(v.find_item("runtime", str(cond["id"])) == cond, "find_item(runtime)")
	check(v.attach_item("runtime", str(cond["id"]), "token", str(pc["id"])), "runtime marker attached to a token")
	v.move_token(str(pc["id"]), Vector2(600, 400))
	check(Store.v2(cond["pos"]).distance_to(Vector2(620, 380)) < 0.01, "runtime attachment follows its token")
	var b := v.item_bounds("runtime", str(prop["id"]))
	check(b.get_center().distance_to(Vector2(900, 900)) < 1.0, "item_bounds(runtime)")
	var hit := v.pick(Vector2(900, 900), ["runtime"], {"tolerance": 30})
	check(not hit.is_empty() and str(hit[0]["kind"]) == "runtime", "pick(runtime)")
	v.remove_runtime_item(str(prop["id"]))
	check(v.get_item_node("runtime", str(prop["id"])) == null and v.get_runtime_items().size() == 1, "remove_runtime_item")
	v.queue_free()

# ================================================================ editor

func _open_editor() -> void:
	ed = MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	var doc := _parse(OLD_MAP)
	ed.load_doc(doc)
	await get_tree().process_frame


func _test_per_level_editor() -> void:
	ed.show_dock_tab("layers")
	var lt: EdLayers = ed._layers
	var main := MapLevels.active_id(ed.doc)
	var up := ed.levels.add_level("Upper", true)
	await get_tree().process_frame
	check(MapLevels.has(ed.doc, up), "level added")
	if MapLevels.active_id(ed.doc) != up:
		ed.levels.switch_level(up)
	var id := lt.add_layer("Upstairs only", "prop")
	check(not ed.layer(id).is_empty(), "sub-layer on the upper level")
	ed.levels.switch_level(main)
	check(ed.layer(id).is_empty(), "the ground floor does not have it")
	check(not ed.layer(ed.current_layer).is_empty(), "active sub-layer valid after the level switch")
	ed.levels.switch_level(up)
	ed.hist.undo()
	check(ed.layer(id).is_empty(), "undo of the sub-layer (on its own level)")
	ed.levels.switch_level(main)


func _test_editor_groups() -> void:
	var lt: EdLayers = ed._layers
	var a := ed.find("object", "crate")
	check(not a.is_empty(), "crate exists")
	var entries := [{"kind": "object", "id": "crate"}, {"kind": "label", "id": "lab1"}]
	var before := JSON.stringify(ed.doc)
	var gid := lt.group_items(entries, "Camp")
	check(MapLayers.group_members(ed.doc, gid).size() == 2 and MapLayers.group_name(ed.doc, gid) == "Camp", "named group created")
	lt.rename_group(gid, "Camp site")
	check(MapLayers.group_name(ed.doc, gid) == "Camp site", "group renamed")
	ed.hist.undo()
	check(MapLayers.group_name(ed.doc, gid) == "Camp", "undo rename")
	lt.toggle_group(gid, "visible")
	check(not (ed.view.get_item_node("object", "crate") as Node2D).visible, "group hidden in the view")
	ed.hist.undo()
	check((ed.view.get_item_node("object", "crate") as Node2D).visible, "undo shows it again")
	lt.toggle_group(gid, "locked")
	check(ed.is_locked("object", ed.find("object", "crate")), "locked group locks its items in the editor")
	ed.hist.undo()
	var copies := lt.duplicate_group(gid)
	check(copies.size() == 2 and str(ed.find(str(copies[0]["kind"]), str(copies[0]["id"])).get("group", "")) != gid, "duplicate: new group with copies")
	check(ed.sel.size() == 2, "copies selected")
	ed.hist.undo()
	check(ed.find(str(copies[0]["kind"]), str(copies[0]["id"])).is_empty(), "undo duplicate")
	lt.delete_group(gid)
	check(ed.find("object", "crate").is_empty() and ed.find("label", "lab1").is_empty() and MapLayers.find_group(ed.doc, gid).is_empty(), "delete group removes items + entry")
	ed.hist.undo()
	check(not ed.find("object", "crate").is_empty() and not MapLayers.find_group(ed.doc, gid).is_empty(), "undo delete group")
	lt.ungroup(gid)
	check(str(ed.find("object", "crate").get("group", "")) == "" and MapLayers.find_group(ed.doc, gid).is_empty(), "ungroup")
	ed.hist.undo()
	ed.hist.undo()
	check(JSON.stringify(ed.doc) == before, "undo back to the start (one step per group operation)")
	# group selection in the canvas: one click selects the whole group
	gid = lt.group_items(entries, "Camp")
	ed.clear_selection()
	ed.select(lt.group_entries(gid))
	check(ed.sel.size() == 2, "group selection")
	ed.clear_selection()


func _test_outliner() -> void:
	ed.show_dock_tab("layers")
	await get_tree().process_frame
	var o: MapOutliner = ed._layers.outline
	o.rebuild()
	var root := o.tree.get_root()
	var tops: Array = root.get_children().map(func(t: TreeItem) -> String: return str((t.get_metadata(0) as Dictionary).get("key", "")))
	check(tops.slice(0, 11) == ["frame:pointer", "frame:fog", "frame:ruler", "frame:text", "frame:note", "frame:attachment", "frame:character", "frame:mount", "frame:prop", "frame:drawing", "frame:map"], "11 fixed sections, fixed order: %s" % str(tops))
	check(o.row("layer:objects") != null and o.row("object:crate") != null and o.row("label:lab2") != null and o.row("token:pc1") != null and o.row("note:n1") != null, "sub-layer, object, label, token and note rows")
	check(o.row("layer:above").get_parent() == o.row("frame:prop") and o.row("layer:above").get_index() < o.row("layer:objects").get_index(), "overhead sub-layers listed on top of Props")
	check(str(o.row("frame:prop").get_text(0)).contains("("), "section shows its item count")
	# search
	o.set_filter("oak")
	check(o.row("object:tree").visible and not o.row("object:crate").visible and not o.row("frame:prop").collapsed and not o.row("layer:canopy").collapsed, "search shows matches, unfolds their sections")
	check(not o.row("frame:note").visible, "sections without matches hidden")
	o.set_filter(EdOps.kind_label("label").to_lower())
	check(o.row("label:lab1") != null and o.row("label:lab1").visible, "search by kind name")
	o.set_filter("")
	check(o.row("object:crate").visible and o.row("frame:note").visible, "empty search restores everything")
	# rename via the outliner, toggles, opacity strip
	check(o.rename_key("object:crate", "Supply crate") and str(ed.find("object", "crate")["name"]) == "Supply crate", "rename item through the outliner")
	ed.hist.undo()
	check(o.rename_key("layer:deko", "Decoration") and str(ed.layer("deko")["name"]) == "Decoration", "rename sub-layer")
	ed.hist.undo()
	o.press_toggle("layer:objects", "visible")
	check(not bool(ed.layer("objects")["visible"]), "eye of a sub-layer")
	ed.hist.undo()
	o.press_toggle("frame:character", "locked")
	check(MapLayers.frame_locked(ed.doc, "character") and ed.is_locked("token", ed.find("token", "pc1")), "lock of a fixed layer locks its tokens")
	ed.hist.undo()
	o.focus_key("layer:objects")
	check(o.opacity_slider() != null, "focused sub-layer shows an opacity slider")
	if o.opacity_slider() != null:
		o.opacity_slider().value = 35.0
		o.opacity_slider().value = 30.0
		check(is_equal_approx(Store.f(ed.layer("objects")["opacity"]), 0.3), "slider sets the sub-layer opacity")
		ed.hist.undo()
		check(is_equal_approx(Store.f(ed.layer("objects")["opacity"]), 1.0), "a slider drag is one undo step")
	o.focus_key("frame:map")
	check(o.opacity_slider() != null, "fixed layer Maps has an opacity slider")
	o.focus_key("frame:fog")
	check(o.opacity_slider() == null, "fog has none (the TV veil must stay opaque)")
	# click on a sub-layer = active for new items
	ed._layers.source.click({"type": "sublayer", "layer": "deko"}, {})
	check(ed.current_layer == "deko", "click makes a sub-layer active")
	check(ed.layer_for("label") == "text" and ed.layer_for("object") == "deko" and ed.layer_for("drawing") == "drawings", "new items: active sub-layer when it fits the kind")
	ed.current_layer = "objects"
	# drag and drop
	var lt: EdLayers = ed._layers
	var crate_node := {"type": "item", "kind": "object", "id": "crate"}
	var p1 := lt.plan_drop([crate_node], {"type": "sublayer", "layer": "deko"}, 0)
	check(bool(p1.get("ok", false)) and lt.apply_drop(p1) and str(ed.find("object", "crate")["layer"]) == "deko", "drop item on a sub-layer row moves it there")
	ed.hist.undo()
	check(not bool(lt.plan_drop([{"type": "item", "kind": "label", "id": "lab1"}], {"type": "sublayer", "layer": "objects"}, 0).get("ok", false)), "a label cannot be dropped on a Props sub-layer")
	var p2 := lt.plan_drop([{"type": "item", "kind": "token", "id": "pc1"}], {"type": "frame", "frame": "mount"}, 0)
	check(lt.apply_drop(p2) and str(ed.find("token", "pc1")["frame"]) == "mount" and ed.view.band_node("mount").is_ancestor_of(ed.view.get_item_node("token", "pc1")), "drop a token on Mounts")
	ed.hist.undo()
	var p3 := lt.plan_drop([crate_node], {"type": "frame", "frame": "attachment"}, 0)
	check(lt.apply_drop(p3) and str(ed.find("object", "crate")["frame"]) == "attachment", "drop an object on Attachments")
	ed.hist.undo()
	# z order: two objects on one sub-layer, drop the lower one above the other
	var o2 := Model.map_object("")
	o2["layer"] = "objects"
	o2["z"] = 5
	ed.add_items("o2", [{"kind": "object", "item": o2}], false)
	ed.find("object", "crate")["z"] = 0
	var p4 := lt.plan_drop([crate_node], {"type": "item", "kind": "object", "id": str(o2["id"])}, -1)
	check(lt.apply_drop(p4) and Store.i(ed.find("object", "crate")["z"]) > Store.i(ed.find("object", str(o2["id"]))["z"]), "drop above another item raises the z order")
	ed.hist.undo()
	check(Store.i(ed.find("object", "crate")["z"]) < Store.i(ed.find("object", str(o2["id"]))["z"]), "undo of the reorder")
	# sub-layer drag: deko above canopy (into the overhead band)
	var p5 := lt.plan_drop([{"type": "sublayer", "layer": "deko"}], {"type": "sublayer", "layer": "canopy"}, -1)
	check(lt.apply_drop(p5) and bool(ed.layer("deko")["overhead"]), "drag a sub-layer next to an overhead one")
	ed.hist.undo()
	check(not bool(lt.plan_drop([{"type": "sublayer", "layer": "text"}], {"type": "sublayer", "layer": "objects"}, -1).get("ok", false)), "a text sub-layer cannot go into Props")
	# drop into a group
	var gid := lt.group_items([{"kind": "label", "id": "lab1"}], "Signs")
	var p6 := lt.plan_drop([{"type": "item", "kind": "label", "id": "lab2"}], {"type": "group", "group": gid, "layer": "text"}, 0)
	check(lt.apply_drop(p6) and str(ed.find("label", "lab2")["group"]) == gid and str(ed.find("label", "lab2")["layer"]) == "text", "drop into a group (and its sub-layer)")
	o.rebuild()
	check(o.row("group:text:" + gid) != null and o.row("group:text:" + gid).get_child_count() == 2, "group row with its members")
	# fold animation on a section
	await get_tree().process_frame       # the coalesced rebuild of the last edit
	var sec := o.row("frame:map")
	o.set_collapsed("frame:map", false)
	await get_tree().create_timer(0.35).timeout
	sec = o.row("frame:map")
	o.set_collapsed("frame:map", true)
	check(o.is_folding() and not sec.collapsed, "folding animates (rows still there)")
	await get_tree().create_timer(0.35).timeout
	check(o.row("frame:map").collapsed, "folded")


func _test_editor_attach() -> void:
	var lt: EdLayers = ed._layers
	var horse := Model.token("Horse")
	horse["kind"] = "npc"
	horse["pos"] = [1000.0, 1000.0]
	ed.add_items("t", [{"kind": "token", "item": horse}], false)
	var before := JSON.stringify(ed.doc)
	check(lt.attach_items([{"kind": "token", "id": "pc1"}], "token", str(horse["id"]), MapAttach.RIDE) == 1, "editor: mount the PC on the horse")
	check(str(ed.find("token", str(horse["id"]))["frame"]) == "mount", "horse on the mount layer")
	ed.edit("move", [{"kind": "token", "id": str(horse["id"])}], func(d: Dictionary) -> void: d["pos"] = [1100.0, 1000.0])
	check(Store.v2(ed.find("token", "pc1")["pos"]).distance_to(Vector2(550, 450)) < 0.01, "editor move of the mount carries the rider: %s" % str(ed.find("token", "pc1")["pos"]))
	ed.hist.undo()
	check(Store.v2(ed.find("token", "pc1")["pos"]).distance_to(Vector2(450, 450)) < 0.01, "undo puts the rider back")
	ed.remove_items("del", [{"kind": "token", "id": str(horse["id"])}])
	check(not MapAttach.is_attached(ed.find("token", "pc1")), "deleting the mount detaches the rider")
	ed.hist.undo()
	check(MapAttach.is_attached(ed.find("token", "pc1")), "undo restores mount + attachment")
	ed.hist.undo()
	check(JSON.stringify(ed.doc) == before, "undo of the mount")
