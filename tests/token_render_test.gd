extends Node
## Token rendering of the token art package (map/map_token.gd, map/map_view.gd): node structure, condition pictures
## per placement (under / over / badge), visibility layers, badge overflow "+n", pill fallback labels (translated,
## exhaustion levels, own names), round portrait crop + ring colour per disposition, animated art and condition pictures
## on a fake clock and with animations off, late frames, hidden tokens, light refresh on catalogue / library changes
## without a vision recompute, the second (TV level) view, a real animated library picture.
##   DMC_WORKSPACE=$(mktemp -d) tools/godot.sh -s res://tools/test.gd -- res://tests/token_render_test.gd

var failures := 0
var view: MapView
var doc: Dictionary
var _dir := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s (got %s, expected %s)" % [msg, str(a), str(b)])


func frames(n: int = 1) -> void:
	for i in n:
		await get_tree().process_frame


func _wait(cond: Callable, max_frames: int = 600) -> bool:
	for i in max_frames:
		if cond.call():
			return true
		await get_tree().process_frame
	return bool(cond.call())


static func solid(w: int, h: int, c: Color) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(c)
	return img


static func tex(w: int, h: int, c: Color) -> Texture2D:
	return ImageTexture.create_from_image(solid(w, h, c))


static func fake_anim(n: int, delays: Array) -> AnimFrames:
	var t: Array[Texture2D] = []
	for i in n:
		t.append(tex(32, 32, Color(float(i) / float(n), 0.5, 0.2)))
	var f := AnimFrames.new()
	f.setup(t, PackedFloat32Array(delays))
	return f


## Would `n` be drawn for a viewport with this cull mask (the item and all its ancestors)?
static func seen_by(n: Node, mask: int) -> bool:
	var c: Node = n
	while c != null and c is CanvasItem:
		var ci := c as CanvasItem
		if not ci.visible or (ci.visibility_layer & mask) == 0:
			return false
		c = c.get_parent()
	return true


func _token(name: String, conds: Array, extra: Dictionary = {}) -> Dictionary:
	var t := Model.token(name)
	t["kind"] = "monster"
	t["pos"] = [300.0, 300.0]
	t["conditions"] = conds
	t.merge(extra, true)
	return t


func _node(t: Dictionary) -> MapToken:
	return view.get_token_node(str(t["id"]))


func _cond(n: MapToken, key: String) -> Dictionary:
	for e in n.condition_nodes():
		if str(e["key"]) == key:
			return e
	return {}


func run() -> void:
	I18n.setup("en")
	await Library.wait_idle()
	_dir = App.cache_dir("token_render_test")
	DirAccess.make_dir_recursive_absolute(_dir)
	MapAssets.register_texture("tr_under", tex(64, 64, Color.RED))
	MapAssets.register_texture("tr_over", tex(32, 16, Color.BLUE))
	MapAssets.register_texture("tr_badge", tex(16, 16, Color.GREEN))
	MapAssets.register_texture("tr_portrait", tex(80, 120, Color.WHITE))
	MapAssets.register_texture("tr_late", tex(32, 32, Color.YELLOW))
	MapAssets.register_anim("tr_anim", fake_anim(3, [0.1, 0.2, 0.1]))
	ConditionStore.set_def("", "Prone", {"art": {"asset_id": "tr_under", "placement": "under", "scale": 1.5, "opacity": 0.5}})
	ConditionStore.set_def("", "Poisoned", {"art": {"asset_id": "tr_over", "placement": "over"}})
	ConditionStore.set_def("", "Invisible", {"art": {"asset_id": "tr_over", "placement": "over"}})   # GM-only by default
	for k in ["Blinded", "Deafened", "Grappled", "Paralyzed", "Petrified", "Charmed"]:
		ConditionStore.set_def("", k, {"art": {"asset_id": "tr_badge", "placement": "badge"}})
	ConditionStore.set_def("", "Restrained", {"art": {"asset_id": "tr_anim", "placement": "over"}})
	ConditionStore.set_def("", "Stunned", {"art": {"asset_id": "missing-asset", "placement": "over"}})

	doc = Model.map("Render", 1200, 1000)
	doc["fog"]["enabled"] = false    # every token is visible to the players (layer 1) unless hidden
	view = MapView.new()
	view.size = Vector2(1000, 800)
	add_child(view)
	view.set_map(doc)
	await frames(3)

	_test_structure()
	_test_placements()
	_test_badges()
	_test_effect_and_symbol()
	_test_pills()
	_test_crop()
	await _test_animation()
	_test_hidden()
	await _test_refresh()
	await _test_second_view()
	await _test_library_anim()
	await _test_gate()
	await _test_review_fix_c()

	view.queue_free()
	for id in ["tr_under", "tr_over", "tr_badge", "tr_portrait", "tr_late", "tr_anim", "tr_gate"]:
		MapAssets.unregister(id)
	print("token_render_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))


func _test_structure() -> void:
	var t := _token("Plain", [])
	view.add_token(t)
	view.flush_updates()
	var n := _node(t)
	check(n != null, "token node exists")
	var names: Array = []
	for c in n.get_children():
		names.append(str(c.name))
	var order := ["CondUnder", "Crop", "Ring", "CondOver", "CondBadges"]
	var last := -1
	for k in order:
		var i := names.find(k)
		check(i > last, "child %s in order bottom -> top: %s" % [k, str(names)])
		last = i
	check(n.get_child(names.find("CondUnder")).show_behind_parent, "aura container is drawn behind the token")
	check(names.find("Crop") > n.get_children().find(n._sprite) and names.find("CondBadges") < n.get_children().find(n._label), "art below crop, badges below name / GM pills")
	check(not n._crop.visible and not n._ring.visible, "no crop / ring without art_crop")
	check(n.condition_nodes().is_empty() and n.pill_keys().is_empty() and not n.has_animation(), "a token without conditions has no condition nodes")
	view.remove_token(str(t["id"]))


## The Compendium picture of a condition shows on a token only as its symbol and only when the condition says so; the
## symbol has a picture of its own next to the effect.
func _test_effect_and_symbol() -> void:
	ConditionStore.set_def("", "Frightened", {"art": {"asset_id": "tr_over", "placement": "over"}, "picture": {"asset_id": "tr_portrait"}})
	var t := _token("Both", ["Frightened"])
	view.add_token(t)
	view.flush_updates()
	var n := _node(t)
	var assets: Array = []
	for e in n.condition_nodes():
		assets.append(str(e["asset"]))
	eq(assets, ["tr_over"], "only the token picture is drawn, not the Compendium picture")
	ConditionStore.reset_def("", "Frightened")
	ConditionStore.set_def("", "Frightened", {"badge": {"asset_id": "tr_badge", "opacity": 0.6}})
	view.update_token(str(t["id"]))
	var nodes := n.condition_nodes()
	check(nodes.size() == 1 and (nodes[0]["node"] as Node).get_parent() == n._badges and absf((nodes[0]["node"] as Sprite2D).self_modulate.a - 0.6) < 0.001,
		"a stored separate symbol shows at the edge with its opacity")
	# an aura and a symbol of its own on the same token, each with its own picture, size and opacity
	ConditionStore.set_def("", "Frightened", {"art": {"asset_id": "tr_under", "placement": "under", "scale": 2.0}})
	view.update_token(str(t["id"]))
	nodes = n.condition_nodes()
	var where := {}
	for e in nodes:
		where[str(e["asset"])] = [(e["node"] as Node).get_parent(), float(e["scale"]), (e["node"] as Sprite2D).self_modulate.a]
	check(nodes.size() == 2 and where.has("tr_under") and where.has("tr_badge") and where["tr_under"][0] == n._under and where["tr_badge"][0] == n._badges,
		"aura and symbol together: %s" % str(where.keys()))
	check(is_equal_approx(float(where["tr_under"][1]), 2.0) and is_equal_approx(float(where["tr_badge"][1]), 1.0) and absf(float(where["tr_badge"][2]) - 0.6) < 0.001,
		"each keeps its own size and opacity")
	# without a symbol picture of its own: the Compendium picture, when the condition says so
	ConditionStore.set_def("", "Frightened", {"badge": {"asset_id": ""}, "picture": {"asset_id": "tr_portrait"}})
	view.update_token(str(t["id"]))
	eq(n.condition_nodes().size(), 1, "no symbol: the Compendium picture stays off the token")
	ConditionStore.set_def("", "Frightened", {"badge": {"use_picture": true}})
	view.update_token(str(t["id"]))
	var sym: Array = []
	for e in n.condition_nodes():
		if (e["node"] as Node).get_parent() == n._badges:
			sym.append(str(e["asset"]))
	eq(sym, ["tr_portrait"], "use_picture: the Compendium picture is the symbol at the edge")
	view.remove_token(str(t["id"]))
	ConditionStore.reset_def("", "Frightened")


func _test_placements() -> void:
	var t := _token("Placed", ["Prone", "Poisoned", "Invisible"], {"size": 2.0})
	view.add_token(t)
	view.flush_updates()
	var n := _node(t)
	var dia := n.get_diameter_px()
	var prone := _cond(n, "Prone")
	var pois := _cond(n, "Poisoned")
	var inv := _cond(n, "Invisible")
	check(not prone.is_empty() and not pois.is_empty() and not inv.is_empty(), "one picture per condition with a picture")
	if prone.is_empty() or pois.is_empty() or inv.is_empty():
		return
	var ps: Sprite2D = prone["node"]
	check(ps.get_parent() == n._under and ps.visible, "under -> aura container")
	check(absf(ps.scale.x * 64.0 - dia * 1.5) < 0.01 and ps.position == Vector2.ZERO, "aura size = 1.5 x diameter, centred (scale %s)" % str(ps.scale))
	check(absf(ps.self_modulate.a - 0.5) < 0.001, "opacity from the definition")
	eq(ps.visibility_layer, MapView.LAYER_ALL, "players see Prone's picture (layer 1)")
	var os: Sprite2D = pois["node"]
	check(os.get_parent() == n._over and absf(os.scale.x * 32.0 - dia) < 0.01, "over -> effect container, longest side = diameter")
	eq((inv["node"] as Sprite2D).visibility_layer, MapView.LAYER_GM, "Invisible's picture is GM only by default (layer 2)")
	check(seen_by(ps, MapView.PLAYER_MASK) and not seen_by(inv["node"], MapView.PLAYER_MASK) and seen_by(inv["node"], MapView.GM_MASK), "TV mask sees the player picture, not the GM one")
	check(n.pill_keys().is_empty(), "conditions with a picture get no pill")
	# a picture whose library item does not exist falls back to the pill
	t["conditions"] = ["Stunned"]
	view.update_token(str(t["id"]))
	check(n.condition_nodes().is_empty() and n.pill_keys() == (["Stunned"] as Array[String]), "missing picture -> pill")
	view.remove_token(str(t["id"]))


func _test_badges() -> void:
	var t := _token("Badges", ["Charmed", "Blinded", "Deafened", "Grappled", "Paralyzed", "Petrified"])
	view.add_token(t)
	view.flush_updates()
	var n := _node(t)
	var shown: Array = []
	var over: Array = []
	for e in n.condition_nodes():
		check(e["placement"] == "badge" and (e["node"] as Node).get_parent() == n._badges, "badge -> badge row")
		if bool(e["overflow"]):
			over.append(e["key"])
			check(not (e["node"] as Sprite2D).visible, "overflow badge hidden")
		else:
			shown.append(e["key"])
	eq(shown, ["Blinded", "Deafened", "Grappled", "Paralyzed"], "at most 4 badges, the ones players see first")
	eq(over, ["Petrified", "Charmed"], "the rest is counted")
	var more := n.badge_more_nodes()
	eq(more.size(), 2, "a GM and a players' +n")
	if more.size() == 2:
		eq([int(more[0].get_meta("count")), more[0].visibility_layer], [2, MapView.LAYER_GM], "GM: +2 (all hidden badges)")
		eq([int(more[1].get_meta("count")), more[1].visibility_layer], [1, MapView.LAYER_PLAYER], "players: +1 (Charmed is GM only)")
		check(seen_by(more[1], MapView.PLAYER_MASK) and not seen_by(more[1], MapView.GM_VIEW_MASK), "players' +n only on the TV")
	# badges sit at the lower right, in a row
	var p0: Vector2 = (n.condition_nodes()[0]["node"] as Sprite2D).position
	var p1: Vector2 = (n.condition_nodes()[1]["node"] as Sprite2D).position
	check(p0.x > 0.0 and p0.y > 0.0 and p1.x > p0.x and is_equal_approx(p1.y, p0.y), "badge row at the lower right edge: %s %s" % [p0, p1])
	# only players' badges over the limit: one +n for everyone
	t["conditions"] = ["Blinded", "Deafened", "Grappled", "Paralyzed", "Petrified"]
	view.update_token(str(t["id"]))
	more = n.badge_more_nodes()
	check(more.size() == 1 and int(more[0].get_meta("count")) == 1 and more[0].visibility_layer == MapView.LAYER_ALL, "one shared +1")
	t["conditions"] = ["Blinded", "Charmed"]
	view.update_token(str(t["id"]))
	check(n.badge_more_nodes().is_empty() and n.condition_nodes().size() == 2, "no +n up to 4 badges")
	view.remove_token(str(t["id"]))


func _test_pills() -> void:
	var own := ConditionStore.add_custom("", "Burning")
	var t := _token("Pills", ["Frightened", "Exhaustion 3", own, "Prone", "custom:nonexistent0000"])
	view.add_token(t)
	view.flush_updates()
	var n := _node(t)
	eq(n.pill_keys(), ["Frightened", "Exhaustion 3", own, "custom:nonexistent0000"] as Array[String], "pills only for conditions without a picture")
	eq(n.pill_labels(), ["FRI", "EX3", "BUR", "UNK"] as Array[String], "pill labels from the catalogue (own name, unknown)")
	I18n.setup("de")
	var de := n.pill_labels()
	var de_fri := Conditions.short("Frightened")
	I18n.setup("en")
	check(de[0] == de_fri and de_fri != "FRI", "pill labels translated: %s" % str(de))
	check(de[2] == "BUR", "own names are never translated: %s" % str(de))
	# rename the own condition: the pill follows (ConditionStore.changed)
	ConditionStore.set_def("", own, {"name": "Aflame"})
	eq(n.pill_labels()[2], "AFL", "rename reaches the pill")
	view.remove_token(str(t["id"]))


func _test_crop() -> void:
	var t := _token("Crop", [], {"asset_id": "tr_portrait", "art_crop": {"x": 0.5, "y": 0.3, "zoom": 1.5}, "disposition": "hostile"})
	view.add_token(t)
	view.flush_updates()
	var n := _node(t)
	check(n.is_cropped() and n._crop.visible and n._ring.visible and not n._sprite.visible, "art_crop -> round crop node + ring, no sprite")
	check(n.art_texture() != null, "portrait texture held for the crop")
	check(n.get_children().find(n._ring) > n.get_children().find(n._crop), "ring child above the crop")
	eq(n.frame_color(), MapToken.DISPOSITION_COLORS["hostile"], "ring hostile red")
	for disp in ["friendly", "neutral"]:
		t["disposition"] = disp
		view.update_token(str(t["id"]))
		eq(n.frame_color(), MapToken.DISPOSITION_COLORS[disp], "ring colour " + disp)
	t.erase("disposition")
	view.update_token(str(t["id"]))
	eq(n.frame_color(), MapToken.DISPOSITION_COLORS["neutral"], "no disposition -> neutral ring")
	check(n._ring.use_parent_material and n._crop.use_parent_material, "crop and ring follow the token's lighting")
	# flip mirrors the crop, not the ring
	t["flip_h"] = true
	view.update_token(str(t["id"]))
	check(n._crop.scale.x < 0.0 and n._ring.scale.x > 0.0, "flip_h mirrors the portrait")
	t["flip_h"] = false
	# crop removed -> the whole picture on the sprite again (picture kept)
	t.erase("art_crop")
	view.update_token(str(t["id"]))
	check(not n.is_cropped() and not n._crop.visible and n._sprite.visible and n._sprite.texture != null, "without art_crop the sprite shows the picture")
	t["art_crop"] = {"x": 0.5, "y": 0.5, "zoom": 1.0}
	view.update_token(str(t["id"]))
	check(n.is_cropped() and n._crop.visible and not n._sprite.visible, "crop back on")
	# animated portrait in a crop: the crop shows the current frame
	t["asset_id"] = "tr_anim"
	view.update_token(str(t["id"]))
	n.advance(0.15)
	check(n.is_cropped() and n.art_frame() == 1 and n.art_texture() == n._anim.textures[1] and not n._sprite.visible, "animated crop shows frame 1")
	view.remove_token(str(t["id"]))


func _test_animation() -> void:
	var t := _token("Anim", ["Restrained"], {"asset_id": "tr_anim"})
	view.add_token(t)
	view.flush_updates()
	var n := _node(t)
	check(n.has_art_animation() and n.is_animated(), "animated art")
	check(view._anim_tokens.has(n) and view._token_anim, "MapView animates it")
	check(view.is_processing() and not (App.get("_continuous") as Dictionary).has("mapview_%d" % view.get_instance_id()), "its clock runs without continuous redraw")
	var cn: Dictionary = _cond(n, "Restrained")
	check(not cn.is_empty() and cn["anim"] != null, "animated condition picture")
	var frames_of: AnimFrames = n._anim
	eq(n.art_frame(), 0, "starts on frame 0")
	var s0 := n._swaps
	n.advance(0.05)
	eq(n._swaps, s0, "same frame index: no texture swap")
	n.advance(0.15)
	eq(n.art_frame(), 1, "frame 1 at 0.15 s")
	check(n._sprite.texture == frames_of.textures[1], "sprite shows frame 1")
	check((cn["node"] as Sprite2D).texture == frames_of.textures[1], "condition picture shows frame 1")
	var s1 := n._swaps
	n.advance(0.2)
	eq(n._swaps, s1, "still frame 1 at 0.2 s: no swap")
	n.advance(0.35)
	eq(n.art_frame(), 2, "frame 2 at 0.35 s")
	n.advance(0.45)
	eq(n.art_frame(), 0, "loops")
	# MapView's clock
	view._time = 0.0
	view._process(0.15)
	eq(n.art_frame(), 1, "MapView._process advances the token")
	# animations off: frame 0, clock stopped
	view.set_animations_enabled(false)
	view.flush_updates()
	check(n.art_frame() == 0 and int(cn["frame"]) == 0 and not view._token_anim, "animations off -> frame 0")
	view._process(0.15)
	eq(n.art_frame(), 0, "stays on frame 0 while off")
	view.set_animations_enabled(true)
	view.flush_updates()
	check(view._token_anim, "animations on again")
	# late frames re-trigger the animated set
	var lt := _token("Late", [], {"asset_id": "tr_late"})
	view.add_token(lt)
	view.flush_updates()
	var ln := _node(lt)
	check(not ln.has_animation() and not view._anim_tokens.has(ln), "a still is not animated")
	var got: Array = []
	ln.anim_changed.connect(func() -> void: got.append(true))
	ln._on_anim(fake_anim(2, [0.1, 0.1]), "tr_late")
	check(got.size() == 1 and ln.has_art_animation(), "late frames -> anim_changed")
	view.flush_updates()
	check(view._anim_tokens.has(ln), "late frames join the animated set")
	ln._on_anim(fake_anim(2, [0.1, 0.1]), "other-id")
	eq(got.size(), 1, "frames of another picture are ignored")
	# the art goes: out of the set
	lt["asset_id"] = ""
	view.update_token(str(lt["id"]))
	view.flush_updates()
	check(not view._anim_tokens.has(ln) and ln.art_texture() == null, "art removed -> not animated, disc again")
	view.remove_token(str(lt["id"]))
	# off-screen: no continuous redraw for it alone
	var keep_c := view.camera.get_center()
	var keep_z := view.camera.get_zoom_factor()
	view.camera.set_view(Vector2(-50000, -50000), keep_z)
	view.refresh_culling()
	view.flush_updates()
	check(not view._token_anim, "an off-screen animated token does not keep the view continuous")
	view.camera.set_view(keep_c, keep_z)
	view.refresh_culling()
	view.flush_updates()
	check(view._token_anim, "back on screen -> animated again")
	view.remove_token(str(t["id"]))
	view.flush_updates()
	check(not view._token_anim, "nothing animated after the token left")
	await frames(1)


func _test_hidden() -> void:
	var t := _token("Hidden", ["Prone", "Blinded"])
	view.add_token(t)
	view.flush_updates()
	var n := _node(t)
	var aura: Sprite2D = _cond(n, "Prone")["node"]
	var badge: Sprite2D = _cond(n, "Blinded")["node"]
	check(seen_by(aura, MapView.PLAYER_MASK) and seen_by(badge, MapView.PLAYER_MASK), "visible token: players see its condition pictures")
	t["hidden"] = true
	view.update_token(str(t["id"]))
	view.flush_updates()
	check(n.visibility_layer == MapView.LAYER_GM, "hidden token on the GM layer")
	check(not seen_by(aura, MapView.PLAYER_MASK) and not seen_by(badge, MapView.PLAYER_MASK), "hidden token: its pictures never reach the TV")
	check(seen_by(aura, MapView.GM_MASK), "the GM still sees them")
	view.remove_token(str(t["id"]))


func _test_refresh() -> void:
	var t := _token("Refresh", ["Prone"])
	view.add_token(t)
	view.flush_updates()
	await frames(2)
	var n := _node(t)
	var v0 := view.vision_updates
	# condition toggled on the token -> light path
	t["conditions"] = ["Prone", "Poisoned"]
	view.update_token(str(t["id"]))
	view.flush_updates()
	check(not _cond(n, "Poisoned").is_empty(), "toggled condition shows")
	t["hp"] = 3
	t["hp_max"] = 10
	view.refresh_token_visuals(str(t["id"]))
	view.flush_updates()
	eq(view.vision_updates, v0, "condition / HP changes do not recompute vision")
	# catalogue change: placement moves the picture
	var old: Sprite2D = _cond(n, "Prone")["node"]
	ConditionStore.set_def("", "Prone", {"art": {"placement": "over"}})
	view.flush_updates()
	var now: Sprite2D = _cond(n, "Prone")["node"]
	check(now != old and now.get_parent() == n._over, "ConditionStore.changed rebuilds the picture (now over)")
	ConditionStore.set_def("", "Prone", {"players": false})
	eq((_cond(n, "Prone")["node"] as Sprite2D).visibility_layer, MapView.LAYER_GM, "players switch -> GM layer")
	ConditionStore.set_def("", "Prone", {"art": {"placement": "under"}, "players": true})
	# library change of a condition picture -> rebuilt
	var before: Sprite2D = _cond(n, "Prone")["node"]
	Library.item_changed.emit("tr_under")
	view.flush_updates()
	check(_cond(n, "Prone")["node"] != before, "Library.item_changed rebuilds pictures that use the item")
	eq(view.vision_updates, v0, "catalogue / library refreshes do not recompute vision")
	# a real move still recomputes vision
	t["pos"] = [500.0, 500.0]
	view.update_token(str(t["id"]))
	view.flush_updates()
	check(view.vision_updates > v0, "a move still recomputes vision")
	# art change on the light path keeps the node
	t["asset_id"] = "tr_portrait"
	view.update_token(str(t["id"]))
	check(_node(t) == n and n.art_texture() != null, "art change on the light path")
	view.remove_token(str(t["id"]))
	view.flush_updates()


func _test_second_view() -> void:
	var t := _token("Shared", ["Prone", "Frightened"])
	view.add_token(t)
	view.flush_updates()
	# like PlayTvLevel: a second MapView whose document holds the same token dictionaries by reference
	var doc2 := Model.map("TV", 1200, 1000)
	doc2["tokens"] = doc["tokens"]
	var v2 := MapView.new()
	v2.visible = false
	v2.size = Vector2(800, 600)
	add_child(v2)
	v2.set_map(doc2, false)
	await frames(2)
	var n2 := v2.get_token_node(str(t["id"]))
	check(n2 != null and not _cond(n2, "Prone").is_empty() and n2.pill_keys() == (["Frightened"] as Array[String]), "second view shows pictures and pills from the static catalogue")
	ConditionStore.set_def("", "Frightened", {"art": {"asset_id": "tr_over", "placement": "over"}})
	check(not _cond(n2, "Frightened").is_empty() and not _cond(_node(t), "Frightened").is_empty(), "both views follow the catalogue")
	ConditionStore.reset_def("", "Frightened")
	check(_cond(n2, "Frightened").is_empty() and n2.pill_keys() == (["Frightened"] as Array[String]), "reset back to the pill in the second view")
	t["conditions"] = ["Prone", "Restrained"]
	v2.update_token(str(t["id"]))
	v2.flush_updates()
	check(n2.has_animation() and v2._anim_tokens.has(n2), "second view animates too")
	check(n2.is_animated(), "the parked (invisible) TV level view still counts its tokens as shown")
	v2.queue_free()
	view.remove_token(str(t["id"]))
	await frames(1)


func _test_library_anim() -> void:
	var a := solid(48, 48, Color.RED)
	var b := solid(48, 48, Color.GREEN)
	var c := solid(48, 48, Color.BLUE)
	var path := _dir.path_join("spark.webp")
	Store.write_bytes(path, AnimWebP.encode([a, b, c], PackedFloat32Array([0.1, 0.1, 0.1]), 0))
	var it := Library.import_file(path, {"category": "token"})
	var id := str(it.get("id", ""))
	check(not id.is_empty() and Library.is_animated(id), "animated WebP imported: %s" % str(it))
	if id.is_empty():
		return
	var t := _token("LibAnim", [], {"asset_id": id})
	view.add_token(t)
	view.flush_updates()
	var n := _node(t)
	check(await _wait(func() -> bool: return n.has_art_animation()), "frames arrive from Library.request_anim")
	view.flush_updates()
	check(view._anim_tokens.has(n) and view._token_anim, "late library frames re-trigger the animation set")
	check(n._anim != null and n._anim.frame_count() == 3, "three frames")
	var first: AnimFrames = n._anim
	# blend change -> item_changed -> the token reloads (new frames with the blend baked)
	Library.set_blend(id, {"mode": "screen"})
	check(await _wait(func() -> bool: return n._anim != null and n._anim != first), "blend change reloads the frames")
	view.remove_token(str(t["id"]))
	view.flush_updates()


## Gate checks: odd token input never crashes and is never written back; old records stay byte-identical; a condition
## picture added to / deleted from the library (Library.changed) switches between picture and pill.
func _test_gate() -> void:
	# odd input: conditions not an array / junk entries, art_crop not a dictionary, crop without art, size 0
	var odd := [
		_token("Odd1", [], {"conditions": "Prone"}),
		_token("Odd2", [null, 5, "", "  ", "Prone", "Prone"]),
		_token("Odd3", [], {"asset_id": "tr_portrait", "art_crop": "bad"}),
		_token("Odd4", [], {"art_crop": {"x": "a", "zoom": -3}}),
		_token("Odd5", ["Prone"], {"size": 0, "asset_id": "tr_portrait", "art_crop": {"x": 9, "y": -1, "zoom": 99}}),
	]
	for t: Dictionary in odd:
		view.add_token(t)
	view.flush_updates()
	await frames(1)
	var n1 := _node(odd[0])
	check(n1 != null and n1.condition_nodes().is_empty() and n1.pill_keys().is_empty(), "conditions as a string: ignored, no crash")
	var n2 := _node(odd[1])
	eq(n2.condition_nodes().size(), 1, "junk entries skipped, one Prone picture")
	eq(n2.pill_keys(), ["5"] as Array[String], "a number in the list shows as a pill")
	var n3 := _node(odd[2])
	check(not n3.is_cropped() and n3._sprite.visible, "art_crop that is not a dictionary -> whole picture")
	var n4 := _node(odd[3])
	check(not n4.is_cropped() and n4.art_texture() == null, "a crop without a picture -> initials disc")
	var n5 := _node(odd[4])
	check(n5.is_cropped() and n5.get_diameter_px() > 0.0, "size 0 and out-of-range crop are clamped")
	for t: Dictionary in odd:
		view.remove_token(str(t["id"]))
	view.flush_updates()
	# an old record (no art_crop / art_own) keeps exactly its keys and values through setup, light path and reloads
	var old := _token("Old", ["Prone", "Frightened"], {"asset_id": "tr_portrait"})
	var snap := old.duplicate(true)
	view.add_token(old)
	view.flush_updates()
	old["hp"] = 4
	snap["hp"] = 4
	view.update_token(str(old["id"]))
	view.reload_asset("tr_portrait")
	view.reload_asset("tr_under")
	ConditionStore.set_def("", "Frightened", {"players": false})
	ConditionStore.reset_def("", "Frightened")
	view.flush_updates()
	check(old == snap, "rendering never writes into the token: %s" % str(old))
	view.remove_token(str(old["id"]))
	view.flush_updates()
	# Library.changed: a condition picture that is imported later / deleted switches picture <-> pill
	ConditionStore.set_def("", "Frightened", {"art": {"asset_id": "tr_gate", "placement": "over"}})
	var t := _token("LibChanged", ["Frightened"])
	view.add_token(t)
	view.flush_updates()
	var n := _node(t)
	eq(n.pill_keys(), ["Frightened"] as Array[String], "picture not in the library yet -> pill")
	MapAssets.register_texture("tr_gate", tex(16, 16, Color.ORANGE))
	var v0 := view.vision_updates
	Library.changed.emit()
	check(not _cond(n, "Frightened").is_empty() and n.pill_keys().is_empty(), "Library.changed: the new picture replaces the pill")
	MapAssets.unregister("tr_gate")
	Library.changed.emit()
	check(_cond(n, "Frightened").is_empty() and n.pill_keys() == (["Frightened"] as Array[String]), "Library.changed: a deleted picture falls back to the pill")
	view.flush_updates()
	eq(view.vision_updates, v0, "library add / delete does not recompute vision")
	ConditionStore.reset_def("", "Frightened")
	view.remove_token(str(t["id"]))
	view.flush_updates()


## Review fix C: no duplicate pills; own conditions hidden / deleted show no picture; a picture whose file does not load
## falls back to the pill; badges lit like the token (GM-only ones unshaded); MapToken.badge_rect is the badge layout;
## an undo that writes pos / rotation back in place re-places the node (no stale light path).
func _test_review_fix_c() -> void:
	# 1 pills de-duplicated
	var t := _token("Dupes", ["Frightened", "Frightened", "Prone", "Prone"])
	view.add_token(t)
	view.flush_updates()
	var n := _node(t)
	eq(n.pill_keys(), ["Frightened"] as Array[String], "C: one pill per condition key")
	eq(n.condition_nodes().size(), 1, "C: one picture per condition key")
	view.remove_token(str(t["id"]))
	# 2 an own condition that is hidden / deleted shows no picture, only the pill; a hidden rule condition keeps it
	var own := ConditionStore.add_custom("", "Glowing")
	ConditionStore.set_def("", own, {"art": {"asset_id": "tr_over", "placement": "over"}})
	t = _token("Own", [own, "Poisoned"])
	view.add_token(t)
	view.flush_updates()
	n = _node(t)
	check(not _cond(n, own).is_empty() and n.pill_keys().is_empty(), "C: own condition with a picture shows it")
	ConditionStore.set_def("", own, {"hidden": true})
	check(_cond(n, own).is_empty() and n.pill_keys() == ([own] as Array[String]), "C: hidden own condition -> pill only")
	ConditionStore.set_def("", own, {"hidden": false})
	check(not _cond(n, own).is_empty(), "C: shown again -> picture")
	ConditionStore.set_def("", "Poisoned", {"hidden": true})
	check(not _cond(n, "Poisoned").is_empty(), "C: a hidden rule condition keeps its picture")
	ConditionStore.set_def("", "Poisoned", {"hidden": false})
	ConditionStore.remove_custom("", own)
	check(_cond(n, own).is_empty() and n.pill_keys() == ([own] as Array[String]), "C: deleted own condition -> pill only")
	view.remove_token(str(t["id"]))
	view.flush_updates()
	# 3 a library picture whose file is gone -> pill (also after Library.changed); back to the picture when it loads
	var img := solid(24, 24, Color(0.1, 0.9, 0.3))
	img.set_pixel(0, 0, Color(0.33, 0.21, 0.77))   # unique content (library de-duplicates by hash)
	var path := _dir.path_join("fixc_stun.png")
	img.save_png(path)
	var it := Library.import_file(path, {"category": "effect"})
	await Library.wait_idle()
	var sid := str(it.get("id", ""))
	check(not sid.is_empty(), "C: test picture imported")
	var file := Library.file_path(sid)
	var keep := FileAccess.get_file_as_bytes(file)
	DirAccess.remove_absolute(file)
	Library._tex_drop(sid)
	ConditionStore.set_def("", "Deafened", {"art": {"asset_id": sid, "placement": "badge"}})
	t = _token("Missing", ["Deafened", "Frightened"])
	view.add_token(t)
	view.flush_updates()
	n = _node(t)
	check(await _wait(func() -> bool: return n.pill_keys().has("Deafened"), 300), "C: a picture that does not load -> the GM pill (%s)" % str(n.pill_keys()))
	check(_cond(n, "Deafened").is_empty(), "C: no invisible picture entry left")
	Library.changed.emit()
	await frames(2)
	check(n.pill_keys().has("Deafened"), "C: Library.changed keeps the pill")
	var fw := FileAccess.open(file, FileAccess.WRITE)
	fw.store_buffer(keep)
	fw.close()
	Library._tex_drop(sid)
	view.reload_asset(sid)
	check(await _wait(func() -> bool: return not _cond(n, "Deafened").is_empty() and (_cond(n, "Deafened")["node"] as Sprite2D).visible, 300), "C: the file is back -> picture again")
	check(not n.pill_keys().has("Deafened"), "C: … and the pill is gone")
	ConditionStore.reset_def("", "Deafened")
	view.remove_token(str(t["id"]))
	view.flush_updates()
	# 4 badge lighting: a monster's players' badges are lit like its art, GM-only ones unshaded; the party's unshaded
	t = _token("Dark", ["Blinded", "Charmed"])   # both badges (run()); Charmed is GM-only by default
	view.add_token(t)
	view.flush_updates()
	n = _node(t)
	var bl: Sprite2D = _cond(n, "Blinded")["node"]
	var ch: Sprite2D = _cond(n, "Charmed")["node"]
	check(n.material == null and n._badges.material == null and bl.use_parent_material, "C: a monster's players' badge is lit like the token (no glow in the dark)")
	check(not ch.use_parent_material and ch.material == MapView.unshaded_material() and ch.visibility_layer == MapView.LAYER_GM, "C: a GM-only badge stays unshaded on the GM layer")
	t["kind"] = "pc"
	view.update_token(str(t["id"]))
	view.flush_updates()
	check(n._badges.material == MapView.unshaded_material(), "C: the party's badges are unshaded like the token")
	# 5 badge layout comes from MapToken.badge_rect (the single source for the preview too)
	var dia := n.get_diameter_px()
	var r0 := MapToken.badge_rect(dia, 1.0)
	check(bl.position.is_equal_approx(r0.get_center()), "C: first badge = badge_rect centre (%s vs %s)" % [bl.position, r0.get_center()])
	check(is_equal_approx(r0.size.x, dia * MapToken.BADGE_FRAC) and is_equal_approx(MapToken.badge_rect(dia, 2.0).size.x, dia * MapToken.BADGE_FRAC * 2.0), "C: badge size = diameter x BADGE_FRAC x size")
	view.remove_token(str(t["id"]))
	view.flush_updates()
	# 6 move / rotate, then an undo that writes the old pos / rotation back in place -> the full path re-places the node
	t = _token("Undo", [])
	view.add_token(t)
	view.flush_updates()
	await frames(1)
	n = _node(t)
	var id := str(t["id"])
	view.move_token(id, Vector2(700, 500))
	view.flush_updates()
	var v0 := view.vision_updates
	t["pos"] = [300.0, 300.0]
	view.update_token(id)
	view.flush_updates()
	check(n.position.is_equal_approx(Vector2(300, 300)), "C: undo of a move re-places the node (%s)" % n.position)
	check(view.vision_updates > v0, "C: … and recomputes vision")
	view.set_token_rotation(id, 90.0)
	t["rotation"] = 0.0
	view.update_token(id)
	check(is_zero_approx(n._sprite.rotation) and is_zero_approx(n._shown_rot), "C: undo of a rotation re-applies the facing")
	view.flush_updates()
	var v1 := view.vision_updates
	t["conditions"] = ["Prone"]
	view.update_token(id)
	view.flush_updates()
	eq(view.vision_updates, v1, "C: a condition change still takes the light path")
	view.remove_token(id)
	view.flush_updates()
