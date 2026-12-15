extends Node
## Wave 12 (KEY multiselect, N8): several tokens AND pictures selected in Play — headless, through the REAL input path
## (PlayTools._on_map_input of a real play view, its keys and its action menu):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/playmulti_test.gd
## (A) ⇧click toggles tokens (no menu); the selection model (selected_tokens + primary selected_token, signals)
## (B) door precedence: ⇧click on a token in a doorway selects the token, an EMPTY door keeps ⇧click = lock
## (C) mixed selection: ⇧click on a picture adds it (tokens stay) and opens NO menu (bug fix); handles only for one item
## (D) a click on a member keeps the selection and opens the group menu (kind "multi", header "N selected")
## (E) box select on empty map space: replace, ⇧ adds, locked only with ⌘, Esc cancels a running box
## (F) dragging a member moves the whole selection = ONE undo step (tokens + pictures; undo / redo)
## (G) walls are checked per token (a blocked follower stays, the others move)
## (H) arrow keys move the set one cell in ONE step — square, hex (the lead's neighbour) and iso
## (I) ⌥drag duplicates the whole set (one undo step; the copies are the new selection)
## (J) group menu: form a squad from the map, join / leave; hide, lock, initiative (present ones skipped), HP, conditions,
##     to layer, duplicate, remove (one confirmation) — each map change one undo step
## (K) keys: H hides the set (one step), ⌫ asks once, Esc clears everything
## (L) outliner sync both ways; select_squad selects every member; a picture-led drag carries the selected tokens
## (M) review fixes (multiselect-fix): ⇧click removing one of ≥ 2 pictures keeps the tokens (#1); ⇧click on an EMPTY door
##     under a scene picture locks the door (#2); removing map-file tokens leaves no empty undo step and keeps redo (#3);
##     group "To layer" keeps refused map tokens selected + toast (#4); ⌥drag on a PC member keeps the selection (#5)

var failures := 0
var _n := 0
var _menus: Array = []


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
	var pv: Control = await _start_view("Multi")
	var tools: PlayTools = pv.get("tools")
	tools.set_tool("select")
	tools.item_menu_requested.connect(func(k: String, i: String, _p: Vector2, _s: Vector2) -> void: _menus.append([k, i]))
	await _test_shift_click(tools)
	await _test_doors(tools)
	await _test_mixed(tools, pv)
	await _test_box(tools)
	await _test_drag(tools)
	await _test_walls(tools)
	await _test_arrows(tools, pv)
	await _test_alt_drag(tools)
	await _test_group_menu(tools, pv)
	await _test_keys(tools, pv)
	await _test_outliner(tools)
	await _test_review_fixes(tools, pv)
	_test_i18n()
	Play.claim_view(null)
	pv.queue_free()
	await frames(2)
	Play.stop()
	print("playmulti_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ helpers

func _register_art() -> void:
	for spec: Array in [["pm-crate", 256, 256, Color.BURLYWOOD], ["pm-barrel", 256, 256, Color.SADDLE_BROWN], ["pm-torch", 128, 128, Color.YELLOW]]:
		var img := Image.create(int(spec[1]) / 8, int(spec[2]) / 8, false, Image.FORMAT_RGBA8)
		img.fill(spec[3])
		img.resize(int(spec[1]), int(spec[2]))
		MapAssets.register_texture(str(spec[0]), ImageTexture.create_from_image(img))


func _token(name: String, pos: Vector2, kind: String, id: String) -> Dictionary:
	var t := Model.token(name)
	t["kind"] = kind
	t["pos"] = Store.arr(pos)
	t["id"] = id
	t["hp_max"] = 20
	t["hp"] = 20
	return t


func _wall(a: Vector2, b: Vector2, preset: String = "solid") -> Dictionary:
	var w := Model.wall(preset)
	w["points"] = [Store.arr(a), Store.arr(b)]
	return w


## A 2400 × 1600 map, 100 px cells: a PC, goblins, a wolf; a door with a token in it (450, 650) and an empty door
## (1450, 1150); a short wall at x = 1000 (y 400 … 600) for the per-token wall check.
func _doc() -> Dictionary:
	var doc := Model.map("Multi", 2400, 1600)
	doc["tokens"].append(_token("Aria", Vector2(250, 250), "pc", "pc1"))
	doc["tokens"].append(_token("Goblin", Vector2(650, 650), "monster", "gob1"))
	doc["tokens"].append(_token("Wolf", Vector2(850, 650), "npc", "wolf1"))
	doc["tokens"].append(_token("Guard", Vector2(450, 650), "npc", "door_tok"))
	doc["tokens"].append(_token("Orc A", Vector2(850, 450), "monster", "orcA"))
	doc["tokens"].append(_token("Orc B", Vector2(850, 850), "monster", "orcB"))
	doc["walls"].append(_wall(Vector2(450, 600), Vector2(450, 700), "door"))
	var d2 := _wall(Vector2(1450, 1100), Vector2(1450, 1200), "door")
	d2["id"] = "door_empty"
	doc["walls"].append(d2)
	doc["walls"].append(_wall(Vector2(1000, 400), Vector2(1000, 500)))
	return doc


func _start_view(title: String) -> Control:
	_n += 1
	var c := Campaigns.create_campaign("PM %s %d" % [title, _n])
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
	mb.position = pos   # (screen px only feed the click / drag thresholds)
	mb.shift_pressed = mods.contains("shift")
	mb.alt_pressed = mods.contains("alt")
	mb.meta_pressed = mods.contains("cmd")
	return mb


func _press(t: PlayTools, pos: Vector2, mods: String = "") -> void:
	t._on_map_input(_mb(pos, true, mods), pos)


func _release(t: PlayTools, pos: Vector2, mods: String = "") -> void:
	t._on_map_input(_mb(pos, false, mods), pos)


func _move(t: PlayTools, pos: Vector2, mods: String = "") -> void:
	var mm := InputEventMouseMotion.new()
	mm.position = pos
	mm.button_mask = MOUSE_BUTTON_MASK_LEFT
	mm.shift_pressed = mods.contains("shift")
	mm.alt_pressed = mods.contains("alt")
	mm.meta_pressed = mods.contains("cmd")
	t._on_map_input(mm, pos)


func _click(t: PlayTools, pos: Vector2, mods: String = "") -> void:
	_press(t, pos, mods)
	_release(t, pos, mods)


func _drag(t: PlayTools, a: Vector2, b: Vector2, mods: String = "") -> void:
	_press(t, a, mods)
	_move(t, a.lerp(b, 0.3), mods)
	_move(t, a.lerp(b, 0.7), mods)
	_move(t, b, mods)
	_release(t, b, mods)


func _key(pv: Control, code: Key, mods: String = "") -> void:
	var k := InputEventKey.new()
	k.keycode = code
	k.pressed = true
	k.shift_pressed = mods.contains("shift")
	k.meta_pressed = mods.contains("cmd")
	pv.call("_unhandled_key_input", k)


func _tpos(id: String) -> Vector2:
	return Store.v2(Play.find_token(id).get("pos"))


func _ipos(id: String) -> Vector2:
	return Store.v2(Play.items.find(id).get("pos"))


func _sel_ids() -> Array:
	return Play.selection_entries().map(func(e: Dictionary) -> String: return str(e["id"]))


func _reset() -> void:
	Play.clear_selection()
	_menus.clear()


func _undo_n() -> int:
	return Play.items._undo.size()


func _near(a: Vector2, b: Vector2, eps: float = 0.6) -> bool:
	return a.distance_to(b) <= eps


func _confirm_dialogs(title_part: String) -> int:
	var n := 0
	for d in get_tree().root.find_children("*", "ConfirmationDialog", true, false):
		var cd := d as ConfirmationDialog
		if cd.title.contains(title_part) and not cd.is_queued_for_deletion():
			n += 1
			cd.confirmed.emit()
			cd.queue_free()
	return n

# ================================================================ (A) ⇧click on tokens

func _test_shift_click(t: PlayTools) -> void:
	_reset()
	var set_signals := {"n": 0}
	var cb := func() -> void: set_signals["n"] += 1
	Play.selection_set_changed.connect(cb)
	_click(t, _tpos("gob1"))
	check(Play.selected_token == "gob1" and Play.selected_tokens == PackedStringArray(["gob1"]), "(A) a plain click selects one token")
	check(_menus.size() == 1 and str(_menus[0][0]) == "token", "(A) …and opens its single menu (%s)" % str(_menus))
	_menus.clear()
	_click(t, _tpos("wolf1"), "shift")
	check(Play.selected_tokens.size() == 2 and Play.is_token_selected("gob1") and Play.is_token_selected("wolf1"), "(A) ⇧click adds a token (%s)" % str(Play.selected_tokens))
	check(Play.selected_token == "wolf1", "(A) the last clicked token is the primary (single-token readers)")
	check(_menus.is_empty(), "(A) ⇧click opens no menu (%s)" % str(_menus))
	_click(t, _tpos("orcA"), "shift")
	check(Play.selected_tokens.size() == 3, "(A) a third token")
	_click(t, _tpos("wolf1"), "shift")
	check(Play.selected_tokens.size() == 2 and not Play.is_token_selected("wolf1"), "(A) ⇧click on a selected token removes it")
	check(Play.selected_token == "orcA", "(A) the primary moves on to a remaining token (%s)" % Play.selected_token)
	check(int(set_signals["n"]) >= 4, "(A) selection_set_changed fires per change (%d)" % int(set_signals["n"]))
	check(t.item_tools.token_handles().is_empty() and t._rotate_handle_hit(t.rotate_handle_pos("orcA")).is_empty(), "(A) no size / rotate handles on a multi-selection")
	Play.selection_set_changed.disconnect(cb)
	# a click on a NON-member = a fresh single selection; it keeps its handles
	_click(t, _tpos("wolf1"))
	check(Play.selected_tokens.size() == 1 and not t.item_tools.token_handles().is_empty(), "(A) one token again: its handles are back")
	_menus.clear()

# ================================================================ (B) doors

func _test_doors(t: PlayTools) -> void:
	_reset()
	var v := Play.get_view()
	var door := v.door_at(_tpos("door_tok"))
	check(not door.is_empty(), "(B) fixture: the token stands in a doorway")
	var st0 := v.get_door_state(door)
	_click(t, _tpos("gob1"))
	_click(t, _tpos("door_tok"), "shift")
	check(Play.is_token_selected("door_tok") and Play.is_token_selected("gob1"), "(B) ⇧click on a token in a doorway selects the token")
	check(v.get_door_state(door) == st0, "(B) …and leaves the door alone")
	_click(t, Vector2(1450, 1150), "shift")
	check(v.get_door_state("door_empty") == Model.DOOR_LOCKED, "(B) ⇧click on an empty door still locks it")
	check(Play.selected_tokens.size() == 2, "(B) …and keeps the selection")
	_click(t, Vector2(1450, 1150), "shift")
	check(v.get_door_state("door_empty") == Model.DOOR_CLOSED, "(B) …and unlocks it again")
	_menus.clear()

# ================================================================ (C) mixed selection

var _crate := ""
var _barrel := ""


func _test_mixed(t: PlayTools, _pv: Control) -> void:
	_reset()
	_crate = str(Play.items.place("pm-crate", Vector2(1250, 250), "prop")["id"])
	_barrel = str(Play.items.place("pm-barrel", Vector2(1650, 250), "prop")["id"])
	await frames(1)
	_click(t, _tpos("gob1"))
	_menus.clear()
	_click(t, _ipos(_crate), "shift")
	check(Play.items.is_selected(_crate) and Play.is_token_selected("gob1"), "(C) ⇧click on a picture adds it, the token stays (mixed)")
	check(_menus.is_empty(), "(C) ⇧click on a picture opens NO single-item menu (fix) (%s)" % str(_menus))
	check(Play.selection_size() == 2 and Play.in_multi_selection("runtime", _crate) and Play.in_multi_selection("token", "gob1"), "(C) mixed selection of two")
	check(t.item_tools.handles().is_empty(), "(C) no picture handles in a mixed selection")
	_click(t, _ipos(_crate), "shift")
	check(not Play.items.is_selected(_crate) and Play.is_token_selected("gob1"), "(C) ⇧click again removes the picture")
	check(_menus.is_empty(), "(C) …still no menu")
	# pictures only: the wave-10 frame handles stay for a picture selection
	_reset()
	_click(t, _ipos(_crate))
	_menus.clear()
	_click(t, _ipos(_barrel), "shift")
	check(Play.items.selected.size() == 2 and _menus.is_empty(), "(C) two pictures by ⇧click, no menu")
	check(not t.item_tools.handles().is_empty(), "(C) a picture-only selection keeps its frame handles (D4)")
	# a fresh plain click on a non-member replaces the mixed selection
	_click(t, _tpos("gob1"), "shift")
	_click(t, _tpos("wolf1"))
	check(Play.selected_tokens == PackedStringArray(["wolf1"]) and Play.items.selected.is_empty(), "(C) a plain click on a non-member = a fresh single selection")
	_menus.clear()

# ================================================================ (E) box select

func _test_box(t: PlayTools) -> void:
	_reset()
	# a box around gob1, wolf1, orcA, orcB (x 600 … 900, y 400 … 900)
	_drag(t, Vector2(560, 380), Vector2(920, 920))
	var got := _sel_ids()
	check(got.has("gob1") and got.has("wolf1") and got.has("orcA") and got.has("orcB") and got.size() == 4, "(E) the box selects the four tokens inside (%s)" % str(got))
	check(not got.has("door_tok") and not got.has("pc1"), "(E) …nothing outside")
	check(_menus.is_empty(), "(E) a box opens no menu")
	check(t.box_rect() == Rect2(), "(E) the box is gone after the release")
	# ⇧ adds (the crate + barrel picture box)
	_drag(t, Vector2(1100, 100), Vector2(1800, 400), "shift")
	got = _sel_ids()
	check(got.size() == 6 and got.has(_crate) and got.has(_barrel) and got.has("gob1"), "(E) ⇧box adds pictures to the token selection (%s)" % str(got))
	# a plain box replaces
	_drag(t, Vector2(1100, 100), Vector2(1800, 400))
	check(_sel_ids().size() == 2 and Play.selected_tokens.is_empty(), "(E) a plain box replaces the selection")
	# locked: only with ⌘
	Play.items.set_token_locked("wolf1", true)
	_drag(t, Vector2(560, 380), Vector2(920, 920))
	check(not _sel_ids().has("wolf1") and _sel_ids().size() == 3, "(E) a locked token is not boxed (%s)" % str(_sel_ids()))
	_drag(t, Vector2(560, 380), Vector2(920, 920), "cmd")
	check(_sel_ids().has("wolf1") and _sel_ids().size() == 4, "(E) ⌘box includes the locked token (%s)" % str(_sel_ids()))
	Play.items.set_token_locked("wolf1", false)
	Play.items.undo()   # (the two lock steps are not part of this test's undo counts)
	Play.items.undo()
	# Esc cancels a running box: the selection stays as it was
	var before := _sel_ids()
	_press(t, Vector2(1150, 1000))
	_move(t, Vector2(1300, 1060))
	check(t.box_rect().has_area(), "(E) the box is drawn while dragging")
	check(t.cancel(), "(E) Esc cancels the box")
	_release(t, Vector2(1300, 1060))
	check(t.box_rect() == Rect2(), "(E) …and it is gone")
	# a plain click on empty space clears everything
	_click(t, Vector2(1200, 1000))
	check(Play.selection_size() == 0, "(E) a click on empty map space clears the selection (%s)" % str(before))
	_menus.clear()

# ================================================================ (F) dragging the selection

func _test_drag(t: PlayTools) -> void:
	_reset()
	Play.check_walls = false
	_click(t, _tpos("gob1"))
	_click(t, _tpos("wolf1"), "shift")
	_click(t, _ipos(_crate), "shift")
	_menus.clear()
	# D: a click without drag on a member keeps the selection and opens the GROUP menu
	_click(t, _tpos("gob1"))
	check(Play.selection_size() == 3, "(D) a plain click on a member keeps the selection (%d)" % Play.selection_size())
	check(_menus.size() == 1 and str(_menus[0][0]) == "multi", "(D) …and opens the group menu (%s)" % str(_menus))
	_menus.clear()
	_click(t, _ipos(_crate))
	check(Play.selection_size() == 3 and _menus.size() == 1 and str(_menus[0][0]) == "multi", "(D) the same for a picture member (%s)" % str(_menus))
	_menus.clear()
	var g0 := _tpos("gob1")
	var w0 := _tpos("wolf1")
	var c0 := _ipos(_crate)
	var u0 := _undo_n()
	_drag(t, g0, g0 + Vector2(0, 300))
	check(_near(_tpos("gob1"), g0 + Vector2(0, 300)), "(F) the dragged token moved (%s)" % str(_tpos("gob1")))
	check(_near(_tpos("wolf1"), w0 + Vector2(0, 300)), "(F) the other selected token moved along (%s)" % str(_tpos("wolf1")))
	check(_near(_ipos(_crate), c0 + Vector2(0, 300)), "(F) the selected picture moved along (%s)" % str(_ipos(_crate)))
	check(_undo_n() == u0 + 1, "(F) the whole drag = ONE undo step (%d)" % (_undo_n() - u0))
	check(Play.selection_size() == 3 and _menus.is_empty(), "(F) the selection stays, no menu after a drag")
	Play.items.undo()
	check(_near(_tpos("gob1"), g0) and _near(_tpos("wolf1"), w0) and _near(_ipos(_crate), c0), "(F) one undo puts all three back")
	Play.items.redo()
	check(_near(_tpos("wolf1"), w0 + Vector2(0, 300)) and _near(_ipos(_crate), c0 + Vector2(0, 300)), "(F) redo moves all three again")
	Play.items.undo()
	# a locked member stays
	Play.items.set_token_locked("wolf1", true)
	Play.select_tokens(["gob1", "wolf1"])
	Play.items.select([_crate], true)
	_drag(t, g0, g0 + Vector2(100, 0))
	check(_near(_tpos("wolf1"), w0) and _near(_tpos("gob1"), g0 + Vector2(100, 0)), "(F) a locked member stays, the others move")
	Play.items.undo()
	Play.items.set_token_locked("wolf1", false)
	Play.items.undo()
	Play.items.undo()
	check(_near(_tpos("gob1"), g0) and _near(_ipos(_crate), c0), "(F) fixture back")

# ================================================================ (G) walls per token

func _test_walls(t: PlayTools) -> void:
	_reset()
	Play.check_walls = true
	var a0 := _tpos("orcA")
	var b0 := _tpos("orcB")
	var u0 := _undo_n()
	# both orcs right by two cells: orc A crosses the short wall at x = 1000, orc B passes below it
	_click(t, b0)
	_click(t, a0, "shift")
	_menus.clear()
	_drag(t, b0, b0 + Vector2(200, 0))
	check(_near(_tpos("orcB"), b0 + Vector2(200, 0)), "(G) the lead moved (%s)" % str(_tpos("orcB")))
	check(_near(_tpos("orcA"), a0), "(G) the follower behind the wall stayed (%s)" % str(_tpos("orcA")))
	check(_undo_n() == u0 + 1, "(G) still one undo step")
	Play.items.undo()
	check(_near(_tpos("orcB"), b0), "(G) undo")
	# arrows: per token too (orc A blocked, orc B moves)
	_reset()
	Play.select_tokens(["orcA", "orcB"])
	Play.items.nudge(Vector2i(1, 0))
	Play.items.nudge(Vector2i(1, 0))
	check(_near(_tpos("orcA"), a0 + Vector2(100, 0)), "(G) arrows: orc A stops at the wall (%s)" % str(_tpos("orcA")))
	check(_near(_tpos("orcB"), b0 + Vector2(200, 0)), "(G) arrows: orc B moves on (%s)" % str(_tpos("orcB")))
	Play.items.undo()
	Play.items.undo()
	check(_near(_tpos("orcA"), a0) and _near(_tpos("orcB"), b0), "(G) two arrow steps undone")
	Play.check_walls = false

# ================================================================ (H) arrow keys

func _test_arrows(t: PlayTools, pv: Control) -> void:
	_reset()
	var g0 := _tpos("gob1")
	var w0 := _tpos("wolf1")
	var c0 := _ipos(_crate)
	_click(t, g0)
	_click(t, w0, "shift")
	_click(t, c0, "shift")
	var u0 := _undo_n()
	_key(pv, KEY_RIGHT)
	check(_near(_tpos("gob1"), g0 + Vector2(100, 0)) and _near(_tpos("wolf1"), w0 + Vector2(100, 0)) and _near(_ipos(_crate), c0 + Vector2(100, 0)),
		"(H) → moves every selected token and the picture one cell")
	check(_undo_n() == u0 + 1, "(H) one arrow press = one undo step (%d)" % (_undo_n() - u0))
	_key(pv, KEY_DOWN)
	check(_near(_tpos("gob1"), g0 + Vector2(100, 100)), "(H) ↓ too")
	Play.items.undo()
	Play.items.undo()
	check(_near(_tpos("gob1"), g0) and _near(_ipos(_crate), c0), "(H) undone")
	# hex: every member moves by the LEAD's neighbour step (formation kept), each on a hex centre
	var v := Play.get_view()
	var g: Dictionary = Play.active_map()["grid"]
	g["type"] = "hex_h"
	v.update_grid()
	var h1 := MapGeo.cell_center(MapGeo.cell_of(g0, g), g)
	var h2 := MapGeo.cell_center(MapGeo.cell_of(w0, g), g)
	v.move_token("gob1", h1)
	v.move_token("wolf1", h2)
	Play.select_tokens(["gob1", "wolf1"], false, "gob1")
	Play.items.clear_selection()
	_key(pv, KEY_UP)
	var n1 := _tpos("gob1")
	var n2 := _tpos("wolf1")
	check(absf(n1.distance_to(h1) - 100.0) < 1.0, "(H) hex: the lead moved to its neighbouring hex (%s)" % n1.distance_to(h1))
	check(_near(n2 - h2, n1 - h1, 0.05), "(H) hex: the other token moved by the same step (formation kept)")
	Play.items.undo()
	# iso: a neighbouring diamond, same step for all
	g["type"] = "iso"
	v.update_grid()
	var i1 := MapGeo.cell_center(MapGeo.cell_of(g0, g), g)
	var i2 := MapGeo.cell_center(MapGeo.cell_of(w0, g), g)
	v.move_token("gob1", i1)
	v.move_token("wolf1", i2)
	_key(pv, KEY_RIGHT)
	check(_near(_tpos("gob1"), MapGeo.step_cell(i1, Vector2i(1, 0), g), 0.05), "(H) iso: the lead moved to the next diamond")
	check(_near(_tpos("wolf1") - i2, _tpos("gob1") - i1, 0.05), "(H) iso: same step for the other token")
	Play.items.undo()
	g["type"] = "square"
	v.update_grid()
	v.move_token("gob1", g0)
	v.move_token("wolf1", w0)
	_reset()

# ================================================================ (I) ⌥drag duplicates the set

func _test_alt_drag(t: PlayTools) -> void:
	_reset()
	var g0 := _tpos("gob1")
	var w0 := _tpos("wolf1")
	var c0 := _ipos(_crate)
	_click(t, g0)
	_click(t, w0, "shift")
	_click(t, c0, "shift")
	_menus.clear()
	var nt := Play.tokens().size()
	var ni := Play.items.list.size()
	var u0 := _undo_n()
	_drag(t, g0, g0 + Vector2(0, 400), "alt")
	check(Play.tokens().size() == nt + 2 and Play.items.list.size() == ni + 1, "(I) ⌥drag copies the two tokens and the picture (%d, %d)" % [Play.tokens().size() - nt, Play.items.list.size() - ni])
	check(_near(_tpos("gob1"), g0) and _near(_tpos("wolf1"), w0) and _near(_ipos(_crate), c0), "(I) the originals stay")
	var ents := Play.selection_entries()
	var moved := ents.size() == 3
	for e: Dictionary in ents:
		var id := str(e["id"])
		moved = moved and not (id in ["gob1", "wolf1", _crate])
	check(moved, "(I) the three copies are the new selection (%s)" % str(_sel_ids()))
	var cp_w := ""
	for e: Dictionary in ents:
		if str(e["kind"]) == "token" and str(Play.find_token(str(e["id"])).get("name", "")) == "Wolf":
			cp_w = str(e["id"])
	check(not cp_w.is_empty() and _near(_tpos(cp_w), w0 + Vector2(0, 400)), "(I) the copies were dragged as a group")
	check(_undo_n() == u0 + 1, "(I) copy + move = ONE undo step (%d)" % (_undo_n() - u0))
	Play.items.undo()
	check(Play.tokens().size() == nt and Play.items.list.size() == ni, "(I) one undo removes every copy")
	check(Play.selection_entries().all(func(e: Dictionary) -> bool: return str(e["id"]) in ["gob1", "wolf1", _crate]), "(I) removed copies leave the selection (%s)" % str(_sel_ids()))
	_menus.clear()

# ================================================================ (J) group menu

func _menu_row(menu: PlayActionMenu, text_part: String) -> Button:
	for b in menu.find_children("*", "Button", true, false):
		if (b as Button).text.contains(text_part) and (b as Button).is_visible_in_tree():
			return b
	for b in menu.find_children("*", "Button", true, false):
		if (b as Button).text.contains(text_part):
			return b
	return null


func _test_group_menu(t: PlayTools, pv: Control) -> void:
	_reset()
	var menu: PlayActionMenu = pv.call("action_menu")
	_click(t, _tpos("gob1"))
	_click(t, _tpos("wolf1"), "shift")
	_click(t, _tpos("orcA"), "shift")
	_click(t, _ipos(_crate), "shift")
	_menus.clear()
	_click(t, _tpos("wolf1"))
	await frames(1)
	check(menu.is_open() and menu.kind == "multi", "(J) the group menu is open (%s)" % menu.kind)
	var head := false
	for l in menu.find_children("*", "Label", true, false):
		if (l as Label).text == I18n.t("%d selected") % 4:
			head = true
	check(head, "(J) header \"4 selected\"")
	# squad from the map with the REAL selection
	var u0 := _undo_n()
	var form := _menu_row(menu, I18n.t("Form a squad (%d)") % 4)
	check(form != null, "(J) \"Form a squad (4)\" row")
	if form != null:
		form.pressed.emit()
	var sq := MapAttach.squad_of(Play.find_token("gob1"))
	check(not sq.is_empty() and MapAttach.squad_of(Play.find_token("wolf1")) == sq and MapAttach.squad_of(Play.find_token("orcA")) == sq
		and MapAttach.squad_of(Play.items.find(_crate)) == sq, "(J) all four are one squad (%s)" % sq)
	check(_undo_n() == u0 + 1, "(J) forming the squad = one undo step")
	await frames(1)
	var leave := _menu_row(menu, I18n.t("Leave squad “%s”") % sq)
	check(leave != null, "(J) the menu now offers \"Leave squad\"")
	if leave != null:
		leave.pressed.emit()
	check(MapAttach.squad_of(Play.find_token("gob1")).is_empty() and MapAttach.squad_of(Play.items.find(_crate)).is_empty(), "(J) leave: nobody is in the squad any more")
	Play.items.undo()
	check(MapAttach.squad_of(Play.find_token("orcA")) == sq, "(J) undo of leave")
	await frames(1)
	# hide / show: one undo step
	u0 = _undo_n()
	var hide := _menu_row(menu, I18n.t("Hide from the players"))
	check(hide != null, "(J) hide row")
	if hide != null:
		hide.pressed.emit()
	check(bool(Play.find_token("gob1").get("hidden")) and bool(Play.find_token("orcA").get("hidden")) and bool(Play.items.find(_crate).get("gm_only")), "(J) every member hidden")
	check(_undo_n() == u0 + 1, "(J) hide = one undo step (%d)" % (_undo_n() - u0))
	Play.items.undo()
	check(not bool(Play.find_token("gob1").get("hidden")) and not bool(Play.items.find(_crate).get("gm_only")), "(J) one undo shows them again")
	await frames(1)
	# lock / unlock
	u0 = _undo_n()
	var lock := _menu_row(menu, I18n.t("Lock"))
	if lock != null:
		lock.pressed.emit()
	check(bool(Play.find_token("wolf1").get("locked")) and bool(Play.items.find(_crate).get("locked")), "(J) lock all")
	check(_undo_n() == u0 + 1, "(J) lock = one undo step")
	Play.items.undo()
	check(not bool(Play.find_token("wolf1").get("locked")), "(J) undo of lock")
	await frames(1)
	# initiative: tokens already in it are skipped
	PlayTools.token_to_initiative(Play.find_token("gob1"))
	await frames(1)
	var ini := _menu_row(menu, I18n.t("Add to initiative (%d)") % 2)
	check(ini != null, "(J) \"Add to initiative (2)\" (the goblin is already in it)")
	var c0 := Play.initiative.combatants.size()
	if ini != null:
		ini.pressed.emit()
	check(not Play.initiative.find_by_token("wolf1").is_empty() and not Play.initiative.find_by_token("orcA").is_empty(), "(J) wolf + orc added")
	check(Play.initiative.combatants.size() == c0 + 2, "(J) exactly two added (goblin skipped)")
	check(PlayActionMenu.group_to_initiative(["gob1", "wolf1"]) == 0, "(J) nobody twice")
	# HP: −5 on each
	var hp_w := Store.i(Play.find_token("wolf1").get("hp"))
	var hp_o := Store.i(Play.find_token("orcA").get("hp"))
	await frames(1)
	var m5 := _menu_row(menu, "−5")
	check(m5 != null, "(J) HP −5 button")
	if m5 != null:
		m5.pressed.emit()
	await frames(1)
	check(Store.i(Play.find_token("wolf1").get("hp")) == hp_w - 5 and Store.i(Play.find_token("orcA").get("hp")) == hp_o - 5, "(J) −5 reached every token")
	# conditions: on all, then off for all
	PlayActionMenu.group_condition(["gob1", "wolf1", "orcA"], "Prone")
	check(["gob1", "wolf1", "orcA"].all(func(id: String) -> bool: return PlayPanel.condition_on(Play.token_conditions(id), "Prone")), "(J) a condition on every token")
	PlayActionMenu.group_condition(["gob1", "wolf1", "orcA"], "Prone")
	check(not ["gob1", "wolf1", "orcA"].any(func(id: String) -> bool: return PlayPanel.condition_on(Play.token_conditions(id), "Prone")), "(J) …and off for all")
	Play.token_toggle_condition("wolf1", "Poisoned")
	PlayActionMenu.group_condition(["gob1", "wolf1"], "Poisoned")
	check(PlayPanel.condition_on(Play.token_conditions("gob1"), "Poisoned") and PlayPanel.condition_on(Play.token_conditions("wolf1"), "Poisoned"), "(J) mixed state: set on all (not toggled off)")
	# centre the TV on the group
	var ctr := PlayActionMenu.group_center(Play.selection_entries())
	check(ctr.x > 600.0 and ctr.x < 1400.0, "(J) the group centre lies among the members (%s)" % str(ctr))
	# to layer: tokens + picture to Mounts (one step), the result stays selected
	u0 = _undo_n()
	var out := Play.items.to_layer(Play.selection_entries(), "mount")
	Play.set_selection(out)
	check(str(Play.find_token("gob1").get("frame")) == "mount" and str(Play.items.find(_crate).get("frame")) == "mount", "(J) to layer Mounts")
	check(_undo_n() == u0 + 1 and Play.selection_size() == 4, "(J) one undo step, the selection stays")
	Play.items.undo()
	# duplicate from the menu
	await frames(1)
	var nt := Play.tokens().size()
	var dup := _menu_row(menu, I18n.t("Duplicate"))
	u0 = _undo_n()
	if dup != null:
		dup.pressed.emit()
	check(Play.tokens().size() == nt + 3 and _undo_n() == u0 + 1, "(J) duplicate copies the three tokens in one step")
	check(Play.selection_size() == 4, "(J) the four copies are selected (%d)" % Play.selection_size())
	# remove (one confirmation) — the copies
	var ni := Play.items.list.size()
	PlayActionMenu.confirm_remove(pv, Play.selection_entries())
	await frames(1)
	check(_confirm_dialogs(I18n.t("Remove %d selected?") % 4) == 1, "(J) ONE confirmation for the whole selection")
	await frames(1)
	check(Play.tokens().size() == nt and Play.items.list.size() == ni - 1, "(J) remove took every copy away")
	check(Play.selection_size() == 0, "(J) the removed things left the selection")
	Play.items.undo()
	check(Play.tokens().size() == nt + 3, "(J) one undo brings the play-added copies back")
	Play.items.undo()
	check(Play.tokens().size() == nt, "(J) fixture back")
	menu.close()
	_reset()

# ================================================================ (K) keys

func _test_keys(t: PlayTools, pv: Control) -> void:
	_reset()
	_click(t, _tpos("gob1"))
	_click(t, _tpos("wolf1"), "shift")
	_click(t, _ipos(_barrel), "shift")
	var u0 := _undo_n()
	_key(pv, KEY_H)
	check(bool(Play.find_token("gob1").get("hidden")) and bool(Play.find_token("wolf1").get("hidden")) and bool(Play.items.find(_barrel).get("gm_only")), "(K) H hides the whole selection")
	check(_undo_n() == u0 + 1, "(K) H = one undo step")
	_key(pv, KEY_H)
	check(not bool(Play.find_token("gob1").get("hidden")) and not bool(Play.items.find(_barrel).get("gm_only")), "(K) H again shows them")
	# ⌫ asks ONCE
	_key(pv, KEY_BACKSPACE)
	await frames(1)
	var n := 0
	for d in get_tree().root.find_children("*", "ConfirmationDialog", true, false):
		if (d as ConfirmationDialog).title == I18n.t("Remove %d selected?") % 3:
			n += 1
			d.queue_free()
	check(n == 1, "(K) ⌫ on a multi-selection asks once (%d)" % n)
	check(not Play.find_token("gob1").is_empty(), "(K) nothing removed before the answer")
	# Esc clears everything at once
	_key(pv, KEY_ESCAPE)
	check(Play.selection_size() == 0 and Play.selected_token.is_empty(), "(K) Esc clears tokens and pictures")

# ================================================================ (L) outliner + picture-led drag

func _test_outliner(t: PlayTools) -> void:
	_reset()
	var src := PlayOutlinerSource.new()
	src.select_items([{"kind": "token", "id": "gob1"}, {"kind": "token", "id": "wolf1"}, {"kind": "runtime", "id": _crate}, {"kind": "object", "id": "x"}], false)
	check(Play.selected_tokens.size() == 2 and Play.items.is_selected(_crate), "(L) outliner → map: the whole multi-selection arrives (%s)" % str(_sel_ids()))
	var keys := src.selected_keys()
	check(keys.has("token:gob1") and keys.has("token:wolf1") and keys.has("runtime:" + _crate), "(L) map → outliner: every selected row (%s)" % str(keys.keys()))
	Play.items.make_squad([{"kind": "token", "id": "orcA"}, {"kind": "token", "id": "orcB"}, {"kind": "runtime", "id": _barrel}])
	var sq := MapAttach.squad_of(Play.find_token("orcA"))
	PlayOutlinerSource.select_squad(sq)
	check(Play.selected_tokens.size() == 2 and Play.is_token_selected("orcA") and Play.is_token_selected("orcB") and Play.items.is_selected(_barrel) and Play.selection_size() == 3,
		"(L) select_squad selects every member (%s)" % str(_sel_ids()))
	Play.items.undo()
	# a picture-led drag carries the selected tokens (one step)
	_reset()
	var g0 := _tpos("gob1")
	var c0 := _ipos(_crate)
	_click(t, c0)
	_click(t, g0, "shift")
	var u0 := _undo_n()
	_drag(t, c0, c0 + Vector2(0, 200))
	check(_near(_ipos(_crate), c0 + Vector2(0, 200)) and _near(_tpos("gob1"), g0 + Vector2(0, 200)), "(L) dragging the picture moves the selected token too (%s)" % str(_tpos("gob1")))
	check(_undo_n() == u0 + 1, "(L) one undo step")
	Play.items.undo()
	check(_near(_tpos("gob1"), g0), "(L) undo")
	_reset()


# ================================================================ (M) review fixes (multiselect-fix)

func _test_review_fixes(t: PlayTools, pv: Control) -> void:
	var toasts: Array = []
	var on_toast := func(text: String, _k: String) -> void: toasts.append(text)
	App.toast_requested.connect(on_toast)
	# #1: ⇧click on ONE of two selected pictures takes only that picture out — the tokens and the other picture stay
	_reset()
	_click(t, _tpos("gob1"))
	_click(t, _tpos("wolf1"), "shift")
	_click(t, _ipos(_crate), "shift")
	_click(t, _ipos(_barrel), "shift")
	check(Play.selected_tokens.size() == 2 and Play.items.selected.size() == 2, "(M1) fixture: two tokens + two pictures (%s)" % str(_sel_ids()))
	_menus.clear()
	_click(t, _ipos(_crate), "shift")
	check(Play.is_token_selected("gob1") and Play.is_token_selected("wolf1") and Play.selected_tokens.size() == 2,
		"(M1) ⇧click removing one of two pictures keeps both tokens (%s)" % str(_sel_ids()))
	check(Play.items.selected == PackedStringArray([_barrel]), "(M1) …only the crate left the selection (%s)" % str(Play.items.selected))
	check(_menus.is_empty(), "(M1) …and no menu")
	# #2: an EMPTY door with an unlocked scene picture on it — ⇧click locks the door (door first, like a plain click)
	_reset()
	var v := Play.get_view()
	var rug := str(Play.items.place("pm-crate", Vector2(1450, 1150), "prop")["id"])
	await frames(1)
	_reset()   # (placing selects the new picture)
	check(Play.items.pick(Vector2(1450, 1150)) == rug and v.token_at(Vector2(1450, 1150)).is_empty(), "(M2) fixture: a prop picture lies on the empty door")
	_click(t, Vector2(1450, 1150), "shift")
	check(v.get_door_state("door_empty") == Model.DOOR_LOCKED, "(M2) ⇧click on the empty door under a picture locks it (%s)" % str(v.get_door_state("door_empty")))
	check(not Play.items.is_selected(rug) and _menus.is_empty(), "(M2) …and does not select the picture")
	_click(t, Vector2(1450, 1150), "shift")
	check(v.get_door_state("door_empty") == Model.DOOR_CLOSED, "(M2) ⇧click again unlocks it")
	# ⇧click on the picture AWAY from the door still adds it
	var off := _ipos(rug) + Vector2(-35, 35)
	if v.door_at(off).is_empty() and Play.items.pick(off) == rug:
		_click(t, off, "shift")
		check(Play.items.is_selected(rug), "(M2) ⇧click on the picture beside the door selects it")
	Play.items.delete([rug])
	# #5: ⌥drag on a PLAYER CHARACTER member — nothing is copied or moved and the selection stays as it was
	_reset()
	var p0 := _tpos("pc1")
	_click(t, p0)
	_click(t, _tpos("gob1"), "shift")
	_menus.clear()
	toasts.clear()
	var nt := Play.tokens().size()
	var u0 := _undo_n()
	_drag(t, p0, p0 + Vector2(300, 0), "alt")
	check(Play.tokens().size() == nt and _undo_n() == u0, "(M5) ⌥drag on a PC copies nothing and adds no undo step (%d, %d)" % [Play.tokens().size() - nt, _undo_n() - u0])
	check(_near(_tpos("pc1"), p0), "(M5) the PC stays where it is")
	check(Play.is_token_selected("pc1") and Play.is_token_selected("gob1") and Play.selection_size() == 2, "(M5) the selection is kept (%s)" % str(_sel_ids()))
	check(toasts.has(I18n.t("Player characters are not duplicated – each character has exactly one token.")), "(M5) the reason is shown (%s)" % str(toasts))
	# a single PC alone: same refusal (unchanged behaviour)
	_reset()
	_drag(t, p0, p0 + Vector2(300, 0), "alt")
	check(Play.tokens().size() == nt and _near(_tpos("pc1"), p0), "(M5) a single PC is not copied either")
	# #4: group "To layer" Props with map tokens + a picture — the picture moves (one step), the tokens stay selected
	_reset()
	var menu: PlayActionMenu = pv.call("action_menu")
	_click(t, _tpos("gob1"))
	_click(t, _tpos("wolf1"), "shift")
	_click(t, _ipos(_crate), "shift")
	_menus.clear()
	_click(t, _tpos("wolf1"))
	await frames(1)
	check(menu.is_open() and menu.kind == "multi", "(M4) group menu open")
	var chip: Button = null
	for b in menu.find_children("*", "Button", true, false):
		if (b as Button).toggle_mode and (b as Button).text == MapLayers.label("prop"):
			chip = b
	check(chip != null, "(M4) the \"Props\" chip of \"To layer …\"")
	toasts.clear()
	u0 = _undo_n()
	var fr0 := str(Play.find_token("gob1").get("frame", ""))
	if chip != null:
		chip.toggled.emit(true)
	await frames(1)
	check(str(Play.items.find(_crate).get("frame")) == "prop" and _undo_n() == u0 + 1, "(M4) the picture went to Props in one undo step")
	check(Play.is_token_selected("gob1") and Play.is_token_selected("wolf1") and Play.items.is_selected(_crate) and Play.selection_size() == 3,
		"(M4) the refused map tokens stay in the selection (%s)" % str(_sel_ids()))
	check(str(Play.find_token("gob1").get("frame", "")) == fr0, "(M4) …and on their layer")
	var why := I18n.t("%d token(s) stay on their layer – only tokens placed as pictures can become pictures.") % 2
	check(toasts.has(why), "(M4) a toast says why (%s)" % str(toasts))
	Play.items.undo()
	menu.close()
	# only refused tokens: no undo step at all
	u0 = _undo_n()
	check(PlayActionMenu.group_to_layer([{"kind": "token", "id": "gob1"}], "note") == 1 and _undo_n() == u0, "(M4) nothing movable: no undo step")
	check(Play.selected_tokens == PackedStringArray(["gob1"]), "(M4) …the token stays selected")
	# #3: removing ONLY map-file tokens pushes no empty undo step and keeps the redo stack
	_reset()
	Play.items.set_entries_hidden([{"kind": "runtime", "id": _barrel}], true)
	Play.items.undo()
	check(Play.items.can_redo(), "(M3) fixture: a redo step exists")
	u0 = _undo_n()
	var r0 := Play.items._redo.size()
	check(Play.items.remove_entries([{"kind": "token", "id": "orcA"}, {"kind": "token", "id": "orcB"}]) == 2, "(M3) two map tokens removed")
	check(Play.find_token("orcA").is_empty() and Play.find_token("orcB").is_empty(), "(M3) …they are gone")
	check(_undo_n() == u0, "(M3) no empty undo step (%d)" % (_undo_n() - u0))
	check(Play.items._redo.size() == r0, "(M3) the redo stack is kept")
	# a placed (undoable) token in the set still makes ONE step
	var made := Play.items.duplicate_entries([{"kind": "token", "id": "gob1"}])
	check(made.size() == 1, "(M3) fixture: a play-added token")
	u0 = _undo_n()
	Play.items.remove_entries([made[0], {"kind": "token", "id": "wolf1"}])
	check(_undo_n() == u0 + 1, "(M3) a play-added token in the set = one undo step")
	Play.items.undo()
	check(not Play.find_token(str(made[0]["id"])).is_empty(), "(M3) undo brings the play-added token back")
	App.toast_requested.disconnect(on_toast)
	_reset()


func _test_i18n() -> void:
	var de: Dictionary = (load("res://play/i18n_de.gd") as GDScript).get("DATA")
	for k: String in ["%d selected", "Form a squad (%d)", "Remove %d selected?", "Add to initiative (%d)", "Center the TV on the selection", "To layer …",
			"%d token(s) stay on their layer – only tokens placed as pictures can become pictures."]:
		check(de.has(k), "(i18n) German for \"%s\"" % k)
	check(str(PlayTools.TOOLS["select"][4]).contains("⇧click") and str(PlayTools.TOOLS["select"][4]).contains("box"), "(hint) the select tool's hint names ⇧click and the box")
