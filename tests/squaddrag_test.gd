extends Node
## squaddrag-fix (wave 12): dragging a squad / a multi-selection through the REAL PlayTools input path
## (press / motion / release on a real play view):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/squaddrag_test.gd
## Bug: on release the followers were put back at their drag-start positions and then committed with an ANIMATED
## move_token — they slid from the start a second time, and the selection rings (drawn at the token nodes) were drawn
## while they still stood at the start ("ghost" rings one drag distance behind, never redrawn after the slide).
## Headless runs never tween (App.is_headless), so the snap-back is caught where it happens: at every token_moved
## emitted during the release (= the moment a committed move would start its slide), every follower node must stand at
## its DROP position. tests/squaddrag_shot.gd checks the real tweens + rings in a window.
## (A) squad of 6 (3 of them selected), lead token dragged: no snap-back, node == document right after the release and
##     after the slide time, rings == drop positions during the drag and after it, ONE undo step restores all
## (B) a scaled follower's attachment is previewed where the drop puts it (full parent pose, no jump on the drop)
## (C) a wall-blocked follower stays (node == document = its start), the others move, toast, one undo step
## (D) mixed multi-selection (tokens + a picture), token-led and picture-led drags; ⌥drag duplicate of the selection
## (E) an animated move (slide) keeps the gizmo redrawing until the token arrived (rings follow the token)

var failures := 0
var _n := 0
var _torch := ""
var _crate := ""
## release watch: {id: expected node position} checked at every view.token_moved while armed
var _watch: Dictionary = {}
var _watch_bad: Array = []
var _draws: Array = []
var _toasts: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	_register_art()
	var pv: Control = await _start_view("Squaddrag")
	var tools: PlayTools = pv.get("tools")
	tools.set_tool("select")
	var v := Play.get_view()
	v.token_moved.connect(_on_token_moved)
	var giz: Node2D = tools.get("_gizmo")
	giz.draw.connect(func() -> void: _draws.append(tools.selection_rings()))
	var on_toast := func(text: String, _k: String) -> void: _toasts.append(text)
	App.toast_requested.connect(on_toast)
	await _test_squad(tools, v)
	await _test_walls(tools, v)
	await _test_mixed(tools, v)
	await _test_slide(tools, v)
	App.toast_requested.disconnect(on_toast)
	Play.claim_view(null)
	pv.queue_free()
	await frames(2)
	Play.stop()
	print("squaddrag_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ fixture

func _register_art() -> void:
	for spec: Array in [["sd-crate", 256, 256, Color.BURLYWOOD], ["sd-torch", 64, 64, Color.YELLOW]]:
		var img := Image.create(int(spec[1]) / 8, int(spec[2]) / 8, false, Image.FORMAT_RGBA8)
		img.fill(spec[3])
		img.resize(int(spec[1]), int(spec[2]))
		MapAssets.register_texture(str(spec[0]), ImageTexture.create_from_image(img))


func _token(name: String, pos: Vector2, id: String) -> Dictionary:
	var t := Model.token(name)
	t["kind"] = "npc"
	t["pos"] = Store.arr(pos)
	t["id"] = id
	t["hp_max"] = 10
	t["hp"] = 10
	return t


## 2400 × 1600, 100 px cells. A 3 × 2 block of NPCs s1..s6 (the squad); w1 / w2 and a short wall at x = 1500
## (y 400 … 500) that blocks w2 moving right; m1 / m2 for the mixed selection.
func _doc() -> Dictionary:
	var doc := Model.map("Squaddrag", 2400, 1600)
	for i in 6:
		doc["tokens"].append(_token("NSC %d" % (i + 1), Vector2(650 + 100 * (i % 3), 650 + 100 * (i / 3)), "s%d" % (i + 1)))
	doc["tokens"].append(_token("W1", Vector2(1450, 250), "w1"))
	doc["tokens"].append(_token("W2", Vector2(1450, 450), "w2"))
	doc["tokens"].append(_token("M1", Vector2(1650, 1050), "m1"))
	doc["tokens"].append(_token("M2", Vector2(1850, 1050), "m2"))
	var w := Model.wall("solid")
	w["points"] = [Store.arr(Vector2(1500, 400)), Store.arr(Vector2(1500, 500))]
	doc["walls"].append(w)
	return doc


func _start_view(title: String) -> Control:
	_n += 1
	var c := Campaigns.create_campaign("SD %s %d" % [title, _n])
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "%s %d" % [title, _n], {"doc": _doc()})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(3)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1400, 800)
	add_child(pv)
	await frames(3)
	return pv


func _mb(pos: Vector2, pressed: bool, mods: String = "") -> InputEventMouseButton:
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = pressed
	mb.position = pos
	mb.shift_pressed = mods.contains("shift")
	mb.alt_pressed = mods.contains("alt")
	return mb


func _move(t: PlayTools, pos: Vector2, mods: String = "") -> void:
	var mm := InputEventMouseMotion.new()
	mm.position = pos
	mm.button_mask = MOUSE_BUTTON_MASK_LEFT
	mm.alt_pressed = mods.contains("alt")
	t._on_map_input(mm, pos)


func _click(t: PlayTools, pos: Vector2, mods: String = "") -> void:
	t._on_map_input(_mb(pos, true, mods), pos)
	t._on_map_input(_mb(pos, false, mods), pos)


## Press + motions (the drag preview stands at b), NO release.
func _drag_to(t: PlayTools, a: Vector2, b: Vector2, mods: String = "") -> void:
	t._on_map_input(_mb(a, true, mods), a)
	_move(t, a.lerp(b, 0.3), mods)
	_move(t, a.lerp(b, 0.7), mods)
	_move(t, b, mods)


## Release with the snap-back watch armed: `expect` = {id: node position every follower must keep while the release
## commits (its drop position)}.
func _release_watched(t: PlayTools, b: Vector2, expect: Dictionary) -> void:
	_watch = expect
	_watch_bad.clear()
	t._on_map_input(_mb(b, false), b)
	_watch = {}


func _on_token_moved(id: String, _from: Vector2, _to: Vector2) -> void:
	for fid: String in _watch:
		var n := _node(fid)
		if n != null and n.position.distance_to(_watch[fid]) > 0.6:
			_watch_bad.append("%s at %s (expected %s) when %s moved" % [fid, str(n.position), str(_watch[fid]), id])


func _node(id: String) -> Node2D:
	var v := Play.get_view()
	var n: Node2D = v.get_token_node(id)
	return n if n != null else v.get_item_node("runtime", id)


func _doc_pos(id: String) -> Vector2:
	var t := Play.find_token(id)
	return Store.v2(t.get("pos")) if not t.is_empty() else Store.v2(Play.items.find(id).get("pos"))


func _near(a: Vector2, b: Vector2, eps: float = 0.6) -> bool:
	return a.distance_to(b) <= eps


## Every id: its node stands where its document says.
func _nodes_at_docs(ids: Array) -> String:
	var bad: Array = []
	for id: String in ids:
		var n := _node(id)
		if n == null or not _near(n.position, _doc_pos(id)):
			bad.append("%s node %s doc %s" % [id, str(n.position) if n != null else "-", str(_doc_pos(id))])
	return ", ".join(bad)


func _rings_at(t: PlayTools, want: Dictionary) -> String:
	var rings := t.selection_rings()
	var bad: Array = []
	if rings.size() != want.size():
		bad.append("%d rings, want %d" % [rings.size(), want.size()])
	for id: String in want:
		if not rings.has(id) or not _near(rings[id], want[id]):
			bad.append("%s ring %s want %s" % [id, str(rings.get(id, "-")), str(want[id])])
	return ", ".join(bad)


func _undo_n() -> int:
	return Play.items._undo.size()

# ================================================================ (A) + (B) squad drag

func _test_squad(t: PlayTools, v: MapView) -> void:
	Play.check_walls = false
	var ids: Array = ["s1", "s2", "s3", "s4", "s5", "s6"]
	# (B) fixture: a torch attached to s6, then s6 grows to 1.5 cells (the attachment offset scales with it)
	_torch = str(Play.items.place("sd-torch", _doc_pos("s6"), "prop")["id"])
	Play.items.set_poses({_torch: {"pos": _doc_pos("s6") + Vector2(30, 0)}})   # off the cell centre: a real offset
	check(Play.items.attach("runtime", _torch, "token", "s6"), "(B) torch attached to s6")
	Play.items.set_token_pose("s6", {"size": 1.5})
	var sq := Play.items.make_squad(ids.map(func(id: String) -> Dictionary: return {"kind": "token", "id": id}))
	check(not sq.is_empty(), "(A) squad formed")
	await frames(2)
	# the user's case: the top row selected (click + ⇧clicks), the squad's bottom row follows as squad members
	Play.clear_selection()
	_click(t, _doc_pos("s1"))
	_click(t, _doc_pos("s2"), "shift")
	_click(t, _doc_pos("s3"), "shift")
	check(Play.selected_tokens.size() == 3, "(A) top row selected (%s)" % str(Play.selected_tokens))
	var start := {}
	for id: String in ids:
		start[id] = _doc_pos(id)
	var torch0 := _doc_pos(_torch)
	var delta := Vector2(100, 100)
	var u0 := _undo_n()
	_drag_to(t, start["s1"], start["s1"] + delta)
	await frames(1)
	var drop := {}
	for id: String in ids:
		drop[id] = (start[id] as Vector2) + delta
	var bad: Array = []
	for id: String in ids:
		if not _near(_node(id).position, drop[id]):
			bad.append(id)
	check(bad.is_empty(), "(A) during the drag every squad member moves with the pointer (off: %s)" % str(bad))
	var r := _rings_at(t, {"s1": drop["s1"], "s2": drop["s2"], "s3": drop["s3"]})
	check(r.is_empty(), "(A) during the drag the selection rings are at the dragged tokens: " + r)
	var torch_preview := _node(_torch).position
	# release: no follower may be put back at its start while the commit runs
	var expect := drop.duplicate()
	expect.erase("s1")
	_release_watched(t, start["s1"] + delta, expect)
	check(_watch_bad.is_empty(), "(A) no follower snaps back to its start on release: %s" % str(_watch_bad))
	for id: String in ids:
		check(_near(_doc_pos(id), drop[id]), "(A) %s committed to its drop position (%s)" % [id, str(_doc_pos(id))])
	var nd := _nodes_at_docs(ids)
	check(nd.is_empty(), "(A) right after the release every node stands at its document position: " + nd)
	r = _rings_at(t, {"s1": drop["s1"], "s2": drop["s2"], "s3": drop["s3"]})
	check(r.is_empty(), "(A) after the drop the rings are at the tokens: " + r)
	# (B) the attachment: previewed where the drop put it
	check(_near(torch_preview, _doc_pos(_torch)), "(B) the scaled follower's attachment was previewed at its drop place (preview %s, drop %s)" % [str(torch_preview), str(_doc_pos(_torch))])
	check(_near(_node(_torch).position, _doc_pos(_torch)), "(B) attachment node == document after the drop")
	check(not _near(_doc_pos(_torch), torch0), "(B) the attachment moved with its parent")
	_draws.clear()
	await get_tree().create_timer(0.25).timeout   # longer than the 0.14 s slide
	await frames(2)
	nd = _nodes_at_docs(ids + [_torch])
	check(nd.is_empty(), "(A) after the slide time every node still stands at its document position: " + nd)
	if not _draws.is_empty():   # the gizmo's last real draw (headless draws are best-effort)
		var last: Dictionary = _draws.back()
		for id: String in last:
			check(_near(last[id], _doc_pos(id)), "(A) the last gizmo draw put %s's ring at %s (token at %s)" % [id, str(last[id]), str(_doc_pos(id))])
	check(_undo_n() == u0 + 1, "(A) the squad drag = ONE undo step (%d)" % (_undo_n() - u0))
	Play.items.undo()
	await frames(1)
	for id: String in ids:
		check(_near(_doc_pos(id), start[id]), "(A) undo puts %s back (%s)" % [id, str(_doc_pos(id))])
	check(_near(_doc_pos(_torch), torch0), "(A) undo puts the attachment back")
	nd = _nodes_at_docs(ids + [_torch])
	check(nd.is_empty(), "(A) after undo the nodes stand at their documents: " + nd)
	# a cancelled drag (Esc): everything back where it was, nothing committed
	var u1 := _undo_n()
	_drag_to(t, start["s1"], start["s1"] + delta)
	t.cancel()
	nd = _nodes_at_docs(ids + [_torch])
	check(nd.is_empty() and _near(_doc_pos("s2"), start["s2"]) and _undo_n() == u1, "(A) Esc puts the squad back, no step: " + nd)
	# a drag shorter than the move threshold stays a no-op
	_drag_to(t, start["s1"], start["s1"] + Vector2(0.5, 0))
	t._on_map_input(_mb(start["s1"], false), start["s1"])
	nd = _nodes_at_docs(ids)
	check(nd.is_empty() and _undo_n() == u1, "(A) a too-short drag changes nothing: " + nd)
	Play.items.dissolve_squad(sq)
	Play.clear_selection()

# ================================================================ (C) wall-blocked follower

func _test_walls(t: PlayTools, v: MapView) -> void:
	Play.check_walls = true
	var sq := Play.items.make_squad([{"kind": "token", "id": "w1"}, {"kind": "token", "id": "w2"}])
	Play.clear_selection()
	var a1 := _doc_pos("w1")
	var a2 := _doc_pos("w2")
	var u0 := _undo_n()
	_toasts.clear()
	_drag_to(t, a1, a1 + Vector2(100, 0))
	check(_near(_node("w2").position, a2 + Vector2(100, 0)), "(C) the blocked follower is previewed with the squad")
	_release_watched(t, a1 + Vector2(100, 0), {"w2": a2 + Vector2(100, 0)})
	check(_watch_bad.is_empty(), "(C) no snap-back before the commit: %s" % str(_watch_bad))
	check(_near(_doc_pos("w1"), a1 + Vector2(100, 0)), "(C) the lead moved")
	check(_near(_doc_pos("w2"), a2), "(C) the follower behind the wall stays (%s)" % str(_doc_pos("w2")))
	var nd := _nodes_at_docs(["w1", "w2"])
	check(nd.is_empty(), "(C) the blocked follower's node went back to its place: " + nd)
	check(_toasts.any(func(s: String) -> bool: return s.contains("1")), "(C) a toast says one member stayed (%s)" % str(_toasts))
	check(_undo_n() == u0 + 1, "(C) one undo step")
	Play.items.undo()
	check(_near(_doc_pos("w1"), a1) and _near(_doc_pos("w2"), a2), "(C) undo")
	# the LEAD blocked: the whole squad stays (nodes too)
	Play.items.dissolve_squad(sq)
	sq = Play.items.make_squad([{"kind": "token", "id": "w1"}, {"kind": "token", "id": "w2"}])
	_drag_to(t, a2, a2 + Vector2(100, 0))
	t._on_map_input(_mb(a2 + Vector2(100, 0), false), a2 + Vector2(100, 0))
	check(_near(_doc_pos("w1"), a1) and _near(_doc_pos("w2"), a2), "(C) a blocked lead keeps the whole squad")
	nd = _nodes_at_docs(["w1", "w2"])
	check(nd.is_empty(), "(C) …and its follower nodes are back: " + nd)
	Play.items.dissolve_squad(sq)
	Play.check_walls = false
	Play.clear_selection()

# ================================================================ (D) mixed multi-selection

func _test_mixed(t: PlayTools, v: MapView) -> void:
	Play.check_walls = false
	_crate = str(Play.items.place("sd-crate", Vector2(1750, 1250), "prop")["id"])
	await frames(1)
	Play.clear_selection()
	_click(t, _doc_pos("m1"))
	_click(t, _doc_pos("m2"), "shift")
	_click(t, _doc_pos(_crate), "shift")
	check(Play.selection_size() == 3, "(D) mixed selection of 3 (%d)" % Play.selection_size())
	var ids: Array = ["m1", "m2", _crate]
	var start := {}
	for id: String in ids:
		start[id] = _doc_pos(id)
	var delta := Vector2(-100, 100)
	var u0 := _undo_n()
	# token-led
	_drag_to(t, start["m1"], start["m1"] + delta)
	check(_near(_node(_crate).position, start[_crate] + delta) and _near(_node("m2").position, start["m2"] + delta), "(D) the picture and the other token follow the drag")
	var r := _rings_at(t, {"m1": start["m1"] + delta, "m2": start["m2"] + delta})
	check(r.is_empty(), "(D) rings follow during the drag: " + r)
	_release_watched(t, start["m1"] + delta, {"m2": start["m2"] + delta, _crate: start[_crate] + delta})
	check(_watch_bad.is_empty(), "(D) token-led: no snap-back: %s" % str(_watch_bad))
	for id: String in ids:
		check(_near(_doc_pos(id), start[id] + delta), "(D) %s dropped (%s)" % [id, str(_doc_pos(id))])
	var nd := _nodes_at_docs(ids)
	check(nd.is_empty(), "(D) token-led: nodes == documents after the drop: " + nd)
	r = _rings_at(t, {"m1": start["m1"] + delta, "m2": start["m2"] + delta})
	check(r.is_empty(), "(D) rings at the tokens after the drop: " + r)
	check(_undo_n() == u0 + 1, "(D) one undo step")
	Play.items.undo()
	for id: String in ids:
		check(_near(_doc_pos(id), start[id]), "(D) undo puts %s back" % id)
	check(_nodes_at_docs(ids).is_empty(), "(D) after undo nodes == documents")
	# picture-led (PlayItemTools): the tokens follow, no snap-back + second slide either
	_drag_to(t, start[_crate], start[_crate] + delta)
	check(_near(_node("m1").position, start["m1"] + delta), "(D) picture-led: the tokens follow the drag")
	_release_watched(t, start[_crate] + delta, {"m1": start["m1"] + delta, "m2": start["m2"] + delta})
	check(_watch_bad.is_empty(), "(D) picture-led: no snap-back: %s" % str(_watch_bad))
	nd = _nodes_at_docs(ids)
	check(nd.is_empty() and _near(_doc_pos("m2"), start["m2"] + delta), "(D) picture-led: dropped, nodes == documents: " + nd)
	check(_undo_n() == u0 + 1, "(D) picture-led: one undo step")
	Play.items.undo()
	check(_nodes_at_docs(ids).is_empty() and _near(_doc_pos("m1"), start["m1"]), "(D) picture-led undo")
	# ⌥drag: the selection is duplicated, the copies are dropped (originals stay; one step)
	var n_tok := Play.tokens().size()
	_drag_to(t, start["m1"], start["m1"] + delta, "alt")
	t._on_map_input(_mb(start["m1"] + delta, false), start["m1"] + delta)
	check(Play.tokens().size() == n_tok + 2, "(D) ⌥drag copied both tokens (%d)" % (Play.tokens().size() - n_tok))
	for id: String in ids:
		check(_near(_doc_pos(id), start[id]), "(D) ⌥drag: original %s stays" % id)
	var copies: Array = Play.selection_entries().map(func(e: Dictionary) -> String: return str(e["id"]))
	check(copies.size() == 3 and not copies.has("m1"), "(D) ⌥drag: the copies are the selection (%s)" % str(copies))
	nd = _nodes_at_docs(ids + copies)
	check(nd.is_empty(), "(D) ⌥drag: nodes == documents (originals and copies): " + nd)
	check(_undo_n() == u0 + 1, "(D) ⌥drag = one undo step")
	Play.items.undo()
	check(Play.tokens().size() == n_tok, "(D) ⌥drag undone")
	Play.clear_selection()

# ================================================================ (E) rings follow a sliding token

func _test_slide(t: PlayTools, v: MapView) -> void:
	Play.clear_selection()
	Play.select_tokens(["s1", "s2"])
	await frames(2)
	var to := _doc_pos("s2")
	var n := _node("s2")
	# an animated move_token (windowed: arrow keys) emits token_moved while the node still stands at the old cell
	n.position = to - Vector2(100, 0)
	v.token_moved.emit("s2", to - Vector2(100, 0), to)
	check(t.is_processing(), "(E) a sliding token keeps the gizmo redrawing")
	_draws.clear()
	await frames(3)
	check(_draws.size() >= 2 or DisplayServer.get_name() == "headless", "(E) redrawn every frame while it slides (%d)" % _draws.size())
	n.position = to
	await get_tree().create_timer(0.4).timeout
	await frames(2)
	check(not t.is_processing(), "(E) the per-frame redraw stops after the slide")
	var r := _rings_at(t, {"s1": _doc_pos("s1"), "s2": to})
	check(r.is_empty(), "(E) rings at the tokens: " + r)
	# a plain (non-animated) token_moved does not start the per-frame redraw
	v.token_moved.emit("s2", to, to)
	check(not t.is_processing(), "(E) no per-frame redraw when the node already stands at its target")
	Play.clear_selection()
