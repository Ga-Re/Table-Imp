extends Node
## Big libraries: the virtual grid (LibGrid) and the query shortcuts (sorted order, facet counts, result cache) —
##   tools/godot.sh -s res://tools/test.gd -- res://tests/library_big_test.gd
## (A) query_ids() / count() / tag_counts() give exactly what a plain scan gives, before and after random changes
## (B) a returned result stays untouched by later changes and cannot damage the cache
## (C) the sorted order is the same after a restart (built on the loader's worker)
## (D) LibGrid: geometry, only visible rows are asked for, clicks, ⌘ / ⇧, keys, type-ahead, drag keeps the selection
## (E) AssetBrowser with 60,000 rows fills quickly and keeps selection and scroll position on a refill
## How fast it feels: tests/library_perf_bench.gd (windowed).

const N := 3000
const WORDS := ["Oak", "Table", "Torch", "Öllampe", "Barrel", "Stone", "Wall", "Crate 7", "Crate 12", "Tent"]
const CATS := ["object", "token", "texture", "terrain", "map_image", "portal", ""]

var failures := 0
var _rng := RandomNumberGenerator.new()


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	_rng.seed = 11
	await Library.wait_idle()
	_add_items("big_a", N)
	_add_items("big_b", N / 3)
	_compare("start")
	_mutate()
	await _restart()
	await _grid()
	await _browser()
	print("library_big_test: ", "ok" if failures == 0 else "%d failure(s)" % failures)

# ================================================================ data

func _item(i: int, col: String) -> Dictionary:
	var it := Model.library_item("image" if i % 11 else "sound", "%s %s %d" % [WORDS[_rng.randi() % WORDS.size()], WORDS[_rng.randi() % WORDS.size()], i % 40])
	it["id"] = "%s-%05d" % [col, i]
	it["collection"] = col
	it["category"] = CATS[_rng.randi() % CATS.size()]
	it["tags"] = ["wood"] if i % 3 == 0 else (["wood", "rare"] if i % 50 == 1 else ["stone"])
	it["favorite"] = i % 17 == 0
	it["updated"] = "2026-01-%02dT00:00:%02d" % [1 + i % 28, i % 60]
	if i % 97 == 0:
		it["defaults"] = {"frame": "map"}       # a map picture without the category
	return it


func _add_items(col: String, n: int) -> void:
	var items: Array = []
	for i in n:
		items.append(_item(i, col))
	Library.call("_job_batch", Library.get("_gen"), items, [{"id": col, "name": col, "source": {}}])

# ================================================================ (A) (B) (C)

const FILTERS := [
	{}, {"kind": "image"}, {"kind": ["image", "video"]}, {"kind": "map"}, {"map_picture": true}, {"map_picture": false},
	{"kind": "image", "category": ["object", "portal", ""]}, {"kind": "image", "category": "token"}, {"collection": "big_b"},
	{"collection": "big_a", "kind": "image", "category": ["texture", "terrain"]}, {"tags": ["wood"]}, {"tags": ["wood", "rare"]},
	{"text": "oak"}, {"text": "crate 1", "kind": "image"}, {"favorite": true}, {"favorite": false, "collection": "big_a"},
	{"untagged": true}, {"sort": "updated", "kind": "image"}, {"sort": "kind"}, {"limit": 7}, {"collection": "nope"},
	{"any": [{"kind": "sound"}, {"tags": ["rare"]}], "collection": "big_a"},
]


## The plain answer: every item tested on its own, sorted by its key.
func _plain(filter: Dictionary) -> PackedStringArray:
	var sort := str(filter.get("sort", "name"))
	var keys: Array = []
	for it: Dictionary in Library.all_items():
		if not Library.matches(str(it["id"]), filter):
			continue
		var key: String = Library.call("_make_sortkey", it)
		if sort == "updated":
			key = str(it["updated"]) + "\t" + str(it["id"])
		elif sort == "kind":
			key = str(it["kind"]) + " " + str(it["category"]) + " " + key
		keys.append(key)
	var sorted := PackedStringArray(keys)
	sorted.sort()
	if sort == "updated":
		sorted.reverse()
	if filter.has("limit"):
		sorted = sorted.slice(0, int(filter["limit"]))
	var out := PackedStringArray()
	for k in sorted:
		out.append(k.get_slice("\t", 1))
	return out


func _compare(when: String) -> void:
	for f: Dictionary in FILTERS:
		var want := _plain(f)
		check(Library.query_ids(f) == want, "(A) %s: query %s (%d, want %d)" % [when, f, Library.query_ids(f).size(), want.size()])
		check(Library.query_ids(f) == want, "(A) %s: query %s from the cache" % [when, f])
		check(Library.count(f) == want.size(), "(A) %s: count %s = %d, want %d" % [when, f, Library.count(f), want.size()])
		var tags := {}
		for id in want if not f.has("limit") else _plain({}):
			for t: String in Library.get_item(id)["tags"]:
				tags[t] = int(tags.get(t, 0)) + 1
		check(Library.tag_counts(f) == tags, "(A) %s: tag counts %s" % [when, f])


func _mutate() -> void:
	var before := Library.query_ids()
	var copy := Array(before)
	var mine := Library.query_ids()
	mine.clear()                                        # (B) a caller may change its result
	check(Library.query_ids() == before, "(B) the cache survives a changed result")
	for round in 6:
		# few changes = worked into the sorted order one by one, many = sorted again
		for k in [3, 80, 1, 12, 30, 5][round]:
			var ids := Library.query_ids()
			var id := ids[_rng.randi() % ids.size()]
			var it := Library.get_item(id)
			match _rng.randi() % 6:
				0:
					it["name"] = "%s %d" % [WORDS[_rng.randi() % WORDS.size()], _rng.randi() % 99]
					Library.save_item(it)
				1:
					it["category"] = CATS[_rng.randi() % CATS.size()]
					Library.save_item(it)
				2: Library.add_tags([id], ["fresh"])
				3: Library.set_favorite(id, not bool(it["favorite"]))
				4: Library.duplicate_item(id) if str(it["collection"]) != "starter" else null
				5: Library.delete_item(id) if str(it["collection"]) != "starter" else null
		_compare("round %d" % round)
	check(Array(before) == copy, "(B) an old result is not changed by later edits")
	Library.delete_collection("big_b")
	_compare("collection deleted")


func _restart() -> void:
	var want := Library.query_ids()
	Library.flush()
	Library.call("_reload")
	check(Library.count() == 0 and Library.query_ids().is_empty(), "(C) empty while loading")
	await Library.wait_idle()
	check(bool(Library.get("_order_ok")), "(C) the loader brings the sorted order along")
	check(Library.query_ids() == want, "(C) same order after a restart (%d / %d)" % [Library.query_ids().size(), want.size()])
	_compare("restarted")

# ================================================================ (D)

var _asked: Dictionary = {}


func _click(g: LibGrid, idx: int, mods: String = "", button: MouseButton = MOUSE_BUTTON_LEFT, dbl: bool = false) -> void:
	var pos := g.get_item_rect(idx).get_center() - Vector2(0, g.get_v_scroll_bar().value)
	for down: bool in [true, false]:
		var mb := InputEventMouseButton.new()
		mb.button_index = button
		mb.pressed = down
		mb.position = pos
		mb.double_click = dbl and down
		mb.shift_pressed = mods.contains("shift")
		mb.meta_pressed = mods.contains("cmd")
		mb.ctrl_pressed = mods.contains("cmd") and OS.get_name() != "macOS"
		g._gui_input(mb)


func _key(g: LibGrid, code: Key, shift: bool = false, unicode: int = 0) -> void:
	var k := InputEventKey.new()
	k.keycode = code
	k.physical_keycode = code
	k.pressed = true
	k.shift_pressed = shift
	k.unicode = unicode
	g._gui_input(k)


func _grid() -> void:
	var g := LibGrid.new()
	g.size = Vector2(700, 500)
	g.fixed_icon_size = Vector2i(96, 96)
	g.fixed_column_width = 120
	g.select_mode = ItemList.SELECT_MULTI
	g.text_provider = func(i: int) -> String:
		_asked[i] = true
		return ("Zebra %d" if i == 90000 else "Item %d") % i
	var log: Array = []
	g.multi_selected.connect(func(i: int, on: bool) -> void: log.append([i, on]))
	g.item_activated.connect(func(i: int) -> void: log.append(["go", i]))
	g.empty_clicked.connect(func(_p: Vector2, _b: int) -> void: log.append("empty"))
	add_child(g)
	g.set_count(150000)
	await frames(2)
	var cols := 0
	while g.get_item_rect(cols).position.y == g.get_item_rect(0).position.y:
		cols += 1
	check(cols == 5, "(D) columns that fit: %d" % cols)
	var bar := g.get_v_scroll_bar()
	check(is_equal_approx(bar.page, 500.0) and bar.max_value > 149999 / cols * 100.0, "(D) scroll range")
	for idx: int in [0, 4, 5, 77777, 149999]:
		bar.value = g.get_item_rect(idx).position.y - 40.0
		var at := g.get_item_rect(idx).get_center() - Vector2(0, bar.value)
		check(g.get_item_at_position(at, true) == idx, "(D) row %d is found at its place (%d)" % [idx, g.get_item_at_position(at, true)])
		var r := g.visible_rows()
		check(r.x <= idx and idx <= r.y and r.y - r.x < 8 * cols, "(D) visible rows around %d: %s" % [idx, r])
	bar.value = 0.0
	check(g.get_item_at_position(Vector2(-5, 5), true) == -1 and g.get_item_at_position(Vector2(690, 20), true) == -1, "(D) outside the cells")
	_asked.clear()
	g.call("_caption", 1000)                # (not drawn yet)
	check(_asked.size() == 1, "(D) captions are asked for one by one")

	_click(g, 2)
	check(g.get_selected_items() == PackedInt32Array([2]) and log == [[2, true]], "(D) click selects %s" % [log])
	_click(g, 4, "cmd")
	_click(g, 2, "cmd")
	check(g.get_selected_items() == PackedInt32Array([4]) and log[-1] == [2, false], "(D) ⌘click adds and removes")
	_click(g, 5)
	_click(g, 9, "shift")
	check(g.get_selected_items() == PackedInt32Array([5, 6, 7, 8, 9]), "(D) ⇧click selects the range")
	_click(g, 7, "shift")
	check(g.get_selected_items() == PackedInt32Array([5, 6, 7]), "(D) the range keeps its start")
	_click(g, 6, "", MOUSE_BUTTON_RIGHT)
	check(g.get_selected_items().size() == 3, "(D) right click on a member keeps the selection")
	g._notification(NOTIFICATION_DRAG_BEGIN)
	_click(g, 6)
	check(g.get_selected_items() == PackedInt32Array([6]), "(D) a plain click on a member collapses to it")
	_click(g, 11, "", MOUSE_BUTTON_LEFT, true)
	check(log[-1] == ["go", 11], "(D) double click activates")
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = true
	mb.position = Vector2(690, 20)
	g._gui_input(mb)
	check(log[-1] == "empty", "(D) click beside the cells")

	_click(g, 0)
	_key(g, KEY_RIGHT)
	_key(g, KEY_DOWN)
	check(g.get_selected_items() == PackedInt32Array([6]), "(D) arrow keys")
	_key(g, KEY_DOWN, true)
	check(g.get_selected_items().size() == 6, "(D) ⇧arrow extends (%d)" % g.get_selected_items().size())
	_key(g, KEY_END)
	check(g.is_selected(149999) and g.visible_rows().y == 149999, "(D) End scrolls to the last row")
	_key(g, KEY_HOME)
	check(g.is_selected(0) and bar.value == 0.0, "(D) Home scrolls back up")
	_key(g, KEY_Z, false, 122)
	check(g.get_selected_items() == PackedInt32Array([90000]), "(D) type-ahead finds the caption")
	_key(g, KEY_ENTER)
	check(log[-1] == ["go", 90000], "(D) Enter activates")
	g.select_all()
	check(g.get_selected_items().size() == 150000, "(D) select all")
	g.max_columns = 1
	g.icon_mode = ItemList.ICON_MODE_LEFT
	check(g.get_item_rect(1).position.y > 0.0 and g.get_item_rect(0).size.x > 600.0, "(D) list mode: one full-width row each")
	g.set_count(3)
	check(g.get_selected_items().is_empty() and bar.value == 0.0 and not bar.visible, "(D) a short list starts over")
	g.queue_free()
	await frames(1)

# ================================================================ (E)

func _browser() -> void:
	_add_items("big_c", 60000)
	await frames(2)
	var b := AssetBrowser.new()
	b.multi_select = true
	get_window().size = Vector2i(1000, 800)
	b.size = Vector2(900, 700)
	add_child(b)
	await frames(6)
	check(b.listed_ids().size() == Library.item_count() and b.list.item_count == Library.item_count(), "(E) everything is listed")
	var id := b.listed_ids()[40000]
	check(b.select_id(id), "(E) select_id far down")
	await frames(2)
	var at := b.list.get_v_scroll_bar().value
	check(at > 0.0 and b.selected_ids() == PackedStringArray([id]), "(E) scrolled to it")
	var t := Time.get_ticks_msec()
	b.call("_fill_now")
	check(Time.get_ticks_msec() - t < 400, "(E) refill took %d ms" % (Time.get_ticks_msec() - t))
	await frames(2)
	check(b.selected_ids() == PackedStringArray([id]) and is_equal_approx(b.list.get_v_scroll_bar().value, at), "(E) selection and scroll position survive a refill")
	# real events through the window: click, wheel
	var row := 40000 - 1 if b.list.get_item_rect(39999).position.y >= at else 40001
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.position = b.list.get_global_transform() * (b.list.get_item_rect(row).get_center() - Vector2(0, at))
	for down: bool in [true, false]:
		ev = ev.duplicate()
		ev.pressed = down
		get_viewport().push_input(ev)
	await frames(2)
	check(b.selected_ids() == PackedStringArray([b.listed_ids()[row]]) and b.list.has_focus(), "(E) a real click selects row %d (%s)" % [row, b.list.get_selected_items()])
	ev = ev.duplicate()
	ev.button_index = MOUSE_BUTTON_WHEEL_DOWN
	ev.pressed = true
	get_viewport().push_input(ev)
	check(b.list.get_v_scroll_bar().value > at, "(E) the wheel scrolls")
	var it := Library.get_item(id)
	it["name"] = "Renamed"
	Library.save_item(it)
	check(b.list.get_item_text(40000) == "Renamed", "(E) a new name shows at once")
	b.set_text("renamed")
	await get_tree().create_timer(0.3).timeout
	check(b.listed_ids() == PackedStringArray([id]), "(E) search")
	b.queue_free()
	await frames(1)
