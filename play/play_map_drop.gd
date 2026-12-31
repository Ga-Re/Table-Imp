class_name PlayMapDrop
extends Control
## Things dragged onto the running map (31 Dec 2026): while they are over the map this layer shows where they land and in
## which size – figures as they will stand, the area of a spell, the reach of a sound, the figure that gets a condition –
## and the card at the pointer says it in words. The drop does exactly that.
##
## Figures come hidden like everywhere in Play; ⌥ places them visible, ⇧ only one of a group. Pictures ask for their
## layer as before (LibDrop).

const REACH := 6.0                       # cells a dropped sound is heard (Model.sound)

var pv: Control                          # PlayView
var plan: Dictionary = {}                # {ok, text, run, spots?, cells?, face?, ring?, area?, sound?, pin?}
var _data: Variant
var _at := Vector2.ZERO                  # pointer in the map view
var _keys := [false, false]              # ⌥, ⇧ the plan was made for
var _faces: Array[FigureFace] = []


func setup(view: Control) -> PlayMapDrop:
	pv = view
	name = "MapDrop"
	mouse_filter = MOUSE_FILTER_IGNORE
	z_index = 15
	set_process(false)
	return self

# ================================================================ the map asks

func can_drop(pos: Vector2, data: Variant) -> bool:
	if not Play.has_map():
		return false
	_data = data
	_at = pos
	_keys = [Input.is_key_pressed(KEY_ALT), Input.is_key_pressed(KEY_SHIFT)]
	plan = make_plan(data, _map().screen_to_map(pos), _keys[0], _keys[1])
	if plan.is_empty():
		_leave()
		return false
	DragCard.say(str(plan["text"]), bool(plan["ok"]))
	_show_faces()
	if not _faces.is_empty():            # the card stands beside the figures, not on them
		var all := _faces[0].get_global_rect()
		for f in _faces:
			all = all.merge(f.get_global_rect())
		DragCard.keep_clear(all.grow(UI.s(4)))
	set_process(true)
	queue_redraw()
	return bool(plan["ok"])


func drop(pos: Vector2, data: Variant) -> void:
	var p := make_plan(data, _map().screen_to_map(pos), Input.is_key_pressed(KEY_ALT), Input.is_key_pressed(KEY_SHIFT))
	_leave()
	if bool(p.get("ok", false)):
		(p["run"] as Callable).call()
	if Play.has_map():
		pv.tools.redraw()
		_map().grab_focus()


func _leave() -> void:
	plan = {}
	for f in _faces:
		f.queue_free()
	_faces.clear()
	set_process(false)
	queue_redraw()


func _process(_delta: float) -> void:
	var over := is_inside_tree() and get_viewport().gui_is_dragging() and _map().get_global_rect().has_point(DragCard.pointer(self))
	if not over or plan.is_empty():
		_leave()
	elif _keys != [Input.is_key_pressed(KEY_ALT), Input.is_key_pressed(KEY_SHIFT)]:
		can_drop(_at, _data)             # ⌥ / ⇧ were pressed while the pointer rests
	else:
		queue_redraw()


func _map() -> MapView:
	return Play.get_view()

# ================================================================ what would happen

func _yes(text: String, run: Callable, more: Dictionary = {}) -> Dictionary:
	more.merge({"ok": true, "text": text, "run": run})
	return more


func _no(text: String, more: Dictionary = {}) -> Dictionary:
	more.merge({"ok": false, "text": text, "run": Callable()})
	return more


## The plan for `data` at `p` (map px). open_ = ⌥ (visible at once), one = ⇧ (a single figure).
func make_plan(data: Variant, p: Vector2, open_: bool = false, one: bool = false) -> Dictionary:
	if not (data is Dictionary) or not Play.has_map():
		return {}
	var on := _map().token_at(p)
	if PlayDrop.takes_figure(data, false):
		if not on.is_empty() and str(Play.find_token(on).get("kind", "")) != "marker":
			var t := Play.find_token(on)
			var f := PlayDrop.on_figure(data, {"name": str(t.get("name", "")), "token_id": on, "character_id": str(t.get("character_id", ""))}, false)
			if not f.is_empty():
				f["ring"] = PlayDrop.group_of(on) if not DragData.condition_of(data).is_empty() else PackedStringArray([on])
				return f
		if not DragData.condition_of(data).is_empty():
			return _no(I18n.t("Drop it on a figure"))
	var ids := DragData.token_ids(data)
	if not ids.is_empty():
		return _move(ids, p)
	var spell := DragData.spell_of(data)
	if not spell.is_empty():
		return _spell(spell, p)
	match DragData.type_of(data):
		"dmc_entry", "dmc_enemy", "dmc_npc", "dmc_pc":
			return _figures(data, p, open_, one)
		"dmc_gen":
			return _result(data["result"], p, open_)
		"dmc_handout":
			var h: Dictionary = data["handout"]
			return _marker(p, str(h.get("title", I18n.t("Handout"))), "scroll", {"handout": h.duplicate(true)})
		"dmc_wiki", "dmc_cmp":
			var link := DragData.href(data)
			if link.is_empty():
				return _no(I18n.t("One entry at a time")) if DragData.type_of(data) == "dmc_wiki" else {}
			return _marker(p, str(data.get("name", "")), _link_icon(data), {"note_id": DragData.wiki_id(data), "link": link})
		"dmc_goods":
			return _no(I18n.t("Drop it on a character"))
		"library_item", "audio_pad":
			return _library(data, p, one)
	return {}


func _link_icon(data: Dictionary) -> String:
	if DragData.wiki_id(data).is_empty():
		return "book-open"
	var n := Notes.get_note(DragData.wiki_id(data))
	return str(Wiki.kind(str(data.get("world_id", WorldContext.world_id())), Wiki.kind_of(n))[2])


## Figures that stand on the map already: they are put here, in the order of the list.
func _move(ids: PackedStringArray, p: Vector2) -> Dictionary:
	var v := _map()
	var list := Array(ids).filter(func(id: String) -> bool: return not Play.find_token(id).is_empty())
	if list.is_empty():
		return _no(I18n.t("It stands on another level"))
	if list.any(func(id: String) -> bool: return bool(Play.find_token(id).get("locked", false))):
		return _no(I18n.t("This figure is locked"))
	var taken: Array = []
	var size := 1.0
	for t: Dictionary in Play.tokens():
		if not list.has(str(t["id"])):
			taken.append(Store.v2(t.get("pos")))
	for id: String in list:
		size = maxf(size, Store.f(Play.find_token(id).get("size", 1.0), 1.0))
	var spots := Play.placement_positions(p, list.size(), v.get_grid(), taken, Callable(), v.get_map_rect(), size)
	if spots.size() < list.size():
		return _no(I18n.t("No room here"))
	var name := str(Play.find_token(str(list[0])).get("name", "")) if list.size() == 1 else I18n.t("%d figures") % list.size()
	return _yes(I18n.t("%s goes here") % name if list.size() == 1 else I18n.t("%s go here") % name, func() -> void:
		for i in list.size():
			v.move_token(str(list[i]), spots[i], true), {"spots": spots, "cells": size, "face": Play.find_token(str(list[0]))})


func _figures(data: Dictionary, p: Vector2, open_: bool, one: bool) -> Dictionary:
	var v := _map()
	var type := DragData.type_of(data)
	var name := str(data.get("name", ""))
	var count := 1
	var size := 1.0
	var face := {}
	var hidden := not open_
	var run: Callable
	match type:
		"dmc_pc":
			var ch := Campaigns.get_character(str(data.get("character_id", "")))
			if ch.is_empty():
				return {}
			var there := Play.token_of_character(str(ch["id"]))
			if not there.is_empty():
				return _move(PackedStringArray([there]), p)
			name = str(ch["name"])
			face = Play.token_from_character(ch)
			hidden = false               # characters always stand there openly
			run = func(spot: Vector2) -> void:
				var t := Play.token_from_character(ch)
				t["pos"] = Store.arr(spot)
				Play.add_token(t)
				Play.set_selected(str(t["id"]))
		"dmc_npc":
			var npc := NpcStore.get_npc(str(data.get("id", "")))
			face = WikiDrop.npc_token(npc)
			if face.is_empty():
				return {}
			name = str(npc["name"])
			run = func(spot: Vector2) -> void:
				var t := WikiDrop.npc_token(npc)
				t["pos"] = Store.arr(spot)
				t["hidden"] = hidden
				Play.add_token(t)
				PlayRecentFigures.note_npc(npc)
				Play.set_selected(str(t["id"]))
		_:
			var e := PlayDrop.entry_of(data)
			count = 1 if one else maxi(1, Store.i(e.get("count", 1), 1))
			var ref := CombatStart.creature_ref(e)
			var doc := EnemyDB.creature_doc(ref) if not ref.is_empty() else {}
			size = maxf(0.5, Store.f(doc.get("token_size", 1.0), 1.0))
			face = {"name": name, "disposition": "hostile"}
			TokenArt.apply(face, TokenArt.of_ref(ref))
			var fight := not Play.initiative.is_empty() and type == "dmc_entry"
			var part := e.duplicate()
			part["count"] = count
			run = func(spot: Vector2) -> void: Play.spawn_entry(part, true, fight, spot, hidden)
	var taken: Array = Play.tokens().map(func(t: Dictionary) -> Vector2: return Store.v2(t.get("pos")))
	var spots := Play.placement_positions(p, count, v.get_grid(), taken, Callable(), v.get_map_rect(), size)
	if spots.size() < count:
		return _no(I18n.t("No room here"))
	var text := I18n.t("Placed here")
	if type != "dmc_pc":
		text = I18n.t("Placed here, hidden") if hidden else I18n.t("Placed here, visible to the players")
	return _yes(text, func() -> void: run.call(p if count > 1 else spots[0]),
		{"spots": spots, "cells": size, "face": face, "ghost": hidden, "hint": _figure_hint(count, type)})


## What the keys do, under the figures.
func _figure_hint(count: int, type: String) -> String:
	if type == "dmc_pc":
		return ""
	return I18n.t("⌥ visible · ⇧ only one") if count > 1 else I18n.t("⌥ visible")


func _spell(id: String, p: Vector2) -> Dictionary:
	var entry := Compendium.get_entry(id)
	var name := str(entry.get("name", ""))
	var area := SpellArea.of(entry)
	if area.is_empty():
		return _yes(I18n.t("%s: choose shape and size") % name, func() -> void: _ask_shape(name, p), {"pin": {"pos": p, "icon": "wand-sparkles"}})
	var t := template(str(area["shape"]), float(area["feet"]), p, bool(area["own"]))
	var text := "%s · %s" % [_shape_name(str(area["shape"])), distance_text(float(area["feet"]))]
	if not str(t["from"]).is_empty():
		text += " · " + I18n.t("from %s##caster") % str(t["from"])
	return _yes(text, func() -> void: lay_template(str(area["shape"]), t["a"], t["b"], distance_text(float(area["feet"]))), {"area": {"shape": str(area["shape"]), "a": t["a"], "b": t["b"]}})


static func _shape_name(shape: String) -> String:
	for s: Array in PlayTools.MEASURE_SHAPES:
		if str(s[1]) == shape:
			return I18n.t(str(s[0]))
	return shape


## Feet of the rules in the units of this map's grid ("20 ft", "6 m").
func distance_text(feet: float) -> String:
	var unit := str(_map().get_grid().get("unit", "ft"))
	return MapGeo.format_distance(feet * 0.3 if unit.to_lower() in ["m", "meter", "metres", "meters"] else feet, unit)


## Map px on the ground for a length in feet: 5 ft are one cell of a battle map, other scales by their unit.
func ground_px(feet: float) -> float:
	var g := _map().get_grid()
	var unit := str(g.get("unit", "ft")).to_lower()
	var per := maxf(0.01, Store.f(g.get("units_per_cell", 5.0), 5.0))
	var n := feet
	if unit in ["m", "meter", "metres", "meters"]:
		n = feet * 0.3
	elif not unit in ["ft", "feet", "foot", "fuß"]:
		n = feet / 5.0 * per
	return n / per * MapGeo.grid_px(g)


## The measuring template of an area dropped at p: {a, b, from}. own: it starts at the selected figure (the one who
## casts) and points at p.
func template(shape: String, feet: float, p: Vector2, own: bool) -> Dictionary:
	var g := _map().get_grid()
	var length := ground_px(feet)
	var caster := Play.find_token(Play.selected_token) if own and not Play.selected_token.is_empty() else {}
	var a := Store.v2(caster.get("pos")) if not caster.is_empty() else (_map().snap(p, "half") if shape != "circle" or not own else p)
	var dir := MapGeo.to_ground(p, g) - MapGeo.to_ground(a, g)
	dir = dir.normalized() if not caster.is_empty() and dir.length() > 4.0 else Vector2.RIGHT
	return {"a": a, "b": MapGeo.from_ground(MapGeo.to_ground(a, g) + dir * length, g), "from": str(caster.get("name", ""))}


func lay_template(shape: String, a: Vector2, b: Vector2, size: String) -> void:
	pv.tools.set_tool("measure")
	pv.tools.set_template(shape, a, b, size)
	pv.show_shape(shape)
	var n: int = pv.tools.save_targets().size()
	if n == 0:
		App.toast(I18n.t("Nobody stands in it") + " · " + I18n.t("Esc removes the area"), "info")
	else:
		App.toast((I18n.t("1 figure stands in it") if n == 1 else I18n.t("%d figures stand in it") % n) + " · "
			+ I18n.t("saves of a stat block roll for them, Esc removes the area"), "info")


## A spell without an area in its text: the GM picks one (or none).
func _ask_shape(name: String, p: Vector2) -> void:
	var items: Array = [name]
	for s: Array in PlayTools.MEASURE_SHAPES:
		var shape := str(s[1])
		var sizes: Array = []
		for ft: float in [5.0, 10.0, 15.0, 20.0, 30.0, 60.0, 100.0]:
			sizes.append([distance_text(ft), "", func() -> void:
				var t := template(shape, ft, p, shape in ["cone", "line"])
				lay_template(shape, t["a"], t["b"], distance_text(ft))])
		items.append([I18n.t(str(s[0])), {"line": "ruler", "circle": "circle", "cone": "triangle-alert", "cube": "square"}.get(shape, "ruler"), sizes])
	UI.context_menu(pv, items)


func _result(r: Dictionary, p: Vector2, open_: bool) -> Dictionary:
	var title := str(r.get("title", ""))
	if str(r.get("kind", "")) == "npc":
		var v := _map()
		var taken: Array = Play.tokens().map(func(t: Dictionary) -> Vector2: return Store.v2(t.get("pos")))
		var spots := Play.placement_positions(p, 1, v.get_grid(), taken, Callable(), v.get_map_rect(), 1.0)
		if spots.is_empty():
			return _no(I18n.t("No room here"))
		return _yes(I18n.t("Becomes an NPC here, visible to the players") if open_ else I18n.t("Becomes an NPC here, hidden"), func() -> void:
			var npc := GenActions.save_npc(r, str(Play.active_scene().get("campaign_id", "")))
			var t := WikiDrop.npc_token(npc)
			if t.is_empty():
				return
			t["pos"] = Store.arr(spots[0])
			t["hidden"] = not open_
			Play.add_token(t)
			Play.set_selected(str(t["id"])), {"spots": spots, "cells": 1.0, "face": {"name": title, "disposition": "neutral"}, "ghost": not open_,
			"hint": _figure_hint(1, "")})
	return _marker(p, title, "sparkles", {"text": GenEngine.to_markdown(r, false)})


func _marker(p: Vector2, title: String, icon: String, more: Dictionary) -> Dictionary:
	return _yes(I18n.t("Marker here, a click opens it"), func() -> void:
		Play.pins.add("note", PlayPins.marker_at(p, title, icon, more))
		if not _map().gizmos["notes"]:
			_map().set_gizmo_visible("notes", true)
		App.toast(I18n.t("Marker placed. Only you see it."), "success"), {"pin": {"pos": p, "icon": icon, "title": title}})


func _library(data: Dictionary, p: Vector2, one: bool) -> Dictionary:
	var sound := AudioPad.drop_id(data)
	if not sound.is_empty():
		var it := Library.get_item(sound)
		var d := PlayPins.sound_at(sound, p)
		var text := I18n.t("Sounds here, up to %s away") % distance_text(REACH * 5.0) if bool(d["loop"]) else I18n.t("Sounds here once")
		return _yes(text, func() -> void: _place_sound(d, str(it.get("name", ""))), {"sound": {"pos": p, "cells": REACH if bool(d["loop"]) else 0.0}})
	var ids: Array = data.get("ids", [])
	if ids.is_empty():
		ids = [data.get("id", "")]
	var pictures := ids.filter(func(id: Variant) -> bool: return MapAssets.kind(str(id)) in ["image", "composite"])
	if pictures.is_empty():
		return {}
	return _yes(I18n.t("On the map, last layer") if one else I18n.t("On the map · you choose the layer next"), func() -> void:
		# wave 10 (assets, D5): every drop asks for the layer on the wheel (⇧ = the remembered layer, no wheel)
		pv.ask_drop_layer(ids, p, _map().get_global_transform_with_canvas() * _map().map_to_screen(p), one))


func _place_sound(d: Dictionary, name: String) -> void:
	var id := Play.pins.add("sound", d)
	if not _map().gizmos["sounds"]:
		_map().set_gizmo_visible("sounds", true)
	if bool(d["loop"]):
		App.toast(I18n.t("“%s” sounds here. A click on the symbol: louder, wider, away.") % name, "success")
	else:
		Play.run_item_action("sound", id, "play_once")
		App.toast(I18n.t("“%s” lies here. A click on the symbol plays it again.") % name, "success")

# ================================================================ the picture

func _to_layer(map_pos: Vector2) -> Vector2:
	return _map().map_to_screen(map_pos) + _map().global_position - global_position


func _show_faces() -> void:
	var spots: Array = plan.get("spots", [])
	while _faces.size() > spots.size():
		_faces.pop_back().queue_free()
	while _faces.size() < spots.size():
		var f := FigureFace.new()
		f.mouse_filter = MOUSE_FILTER_IGNORE
		add_child(f)
		f.show_figure(plan["face"])
		_faces.append(f)
	var side := _map().get_cell_px() * float(plan.get("cells", 1.0)) * _map().get_zoom() * 0.9
	for i in spots.size():
		_faces[i].size = Vector2(side, side)
		_faces[i].position = _to_layer(spots[i]) - Vector2(side, side) * 0.5
		_faces[i].modulate.a = 0.6 if bool(plan.get("ghost", false)) else 0.95
		_faces[i].queue_redraw()


func _draw() -> void:
	if plan.is_empty():
		return
	var v := _map()
	var zoom := v.get_zoom()
	var cell := v.get_cell_px() * zoom
	var col := AppTheme.ACCENT if bool(plan["ok"]) else AppTheme.DANGER
	for spot: Vector2 in plan.get("spots", []):
		var side := cell * float(plan["cells"])
		draw_style_box(AppTheme.sb(Color(col, 0.16), 4, col, 2, 0, 0), Rect2(_to_layer(spot) - Vector2(side, side) * 0.5, Vector2(side, side)))
	for id: String in plan.get("ring", []):
		var t := Play.find_token(id)
		if t.is_empty():
			continue
		var r := cell * Store.f(t.get("size", 1.0), 1.0) * 0.5
		draw_circle(_to_layer(Store.v2(t.get("pos"))), r + UI.s(3), Color(col, 0.22), true, -1.0, true)
		draw_arc(_to_layer(Store.v2(t.get("pos"))), r + UI.s(4), 0.0, TAU, 64, col, UI.s(3), true)
	if plan.has("sound"):
		var s: Dictionary = plan["sound"]
		var c := _to_layer(s["pos"])
		if float(s["cells"]) > 0.0:
			var edge := PackedVector2Array()
			for q in MapGeo.ground_circle(s["pos"], v.get_cell_px() * float(s["cells"]), v.get_grid(), 64):
				edge.append(_to_layer(q))
			_draw_area(edge, col)
		_badge(c, "volume-2", col)
	if plan.has("pin"):
		var pin: Dictionary = plan["pin"]
		_badge(_to_layer(pin["pos"]), str(pin["icon"]), Color("#f2d16b"))
	if plan.has("area"):
		var a: Dictionary = plan["area"]
		var poly := PackedVector2Array()
		for q in PlayTools.shape_polygon(str(a["shape"]), a["a"], a["b"], v.get_grid(), v.get_cell_px()):
			poly.append(_to_layer(q))
		_draw_area(poly, col)
	if not str(plan.get("hint", "")).is_empty() and not (plan.get("spots", []) as Array).is_empty():
		_hint(str(plan["hint"]))


func _draw_area(poly: PackedVector2Array, col: Color) -> void:
	if poly.size() < 3:
		return
	draw_colored_polygon(poly, Color(col, 0.2))
	poly.append(poly[0])
	draw_polyline(poly, col, UI.s(2), true)


func _badge(at: Vector2, icon: String, col: Color) -> void:
	draw_circle(at, UI.s(13), Color(0, 0, 0, 0.72), true, -1.0, true)
	draw_arc(at, UI.s(13), 0.0, TAU, 40, col, UI.s(2), true)
	var tex := UI.icon(icon, 16, col)
	draw_texture(tex, (at - tex.get_size() * 0.5).round())


## The keys, under the lowest figure.
func _hint(text: String) -> void:
	var low := Vector2(0, -INF)
	for f in _faces:
		if f.position.y + f.size.y > low.y:
			low = Vector2(f.position.x + f.size.x * 0.5, f.position.y + f.size.y)
	var font := get_theme_font("font", "Label")
	var px := get_theme_font_size("font_size", "Small")
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var r := Rect2(Vector2(low.x - w * 0.5 - UI.s(8), low.y + UI.s(10)), Vector2(w + UI.s(16), font.get_height(px) + UI.s(6)))
	draw_style_box(AppTheme.sb(Color(0, 0, 0, 0.72), 5), r)
	draw_string(font, r.position + Vector2(UI.s(8), UI.s(3) + font.get_ascent(px)), text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, Color(1, 1, 1, 0.9))
