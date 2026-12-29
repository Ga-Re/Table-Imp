extends SeTool
## Flow (A) — preview SeAblauf: the timeline of the scene. "Start of the scene" (line-up, states, fog, mood), then the
## triggers as "when → then" cards (SeFlowCard: mode chips Automatic / With confirmation / By hand, "Only once"; the
## selected card opens its inline editor), "+ Trigger" quick chips (Area entered · Round reached · By hand · Combat
## ends · Time of day), the areas (with their triggers, "Draw an area (R)") and the mood. Triggers live in
## scene.triggers (SceneFlow); every change is one undo step (SeFlowEdit, `ops`).
##
## On the map (GM overlay only): areas with triggers carry blue lightning badges; the selected trigger's areas are
## highlighted, the lights / doors / sound sources / figures it switches get rings. A click on a badge opens its
## trigger, a click into an area selects the area (its triggers are marked in the list), Esc clears.
##
## Public (tests / other tools): `ops` (SeFlowEdit), `sel_trigger`, `open_trigger`, `sel_area`, `pick_trigger(id, open)`,
## `pick_area(id)`, `quick_add(when_type) -> id`, `delete_trigger(id)`, pickers `area_items() / light_items() /
## door_items() / map_sound_items() / group_items() / sound_items(music, current)` ([[label, id]]).

var ops: SeFlowEdit
var sel_trigger := ""
var open_trigger := ""
var sel_area := ""
var _names: Dictionary = {}


func _init_tool() -> void:
	ops = SeFlowEdit.new(se())


func panel_info() -> String:
	return I18n.t("What applies at the start – and what happens afterwards, as “when → then”.")


func panel_head() -> Dictionary:
	return {"badge": I18n.tf("Start · %d triggers", [ops.triggers().size()])}


func hint() -> String:
	return I18n.t("Flow – click a trigger: show it on the map · click an area: find its triggers · R: draw an area · Esc: clear the selection")


func chip() -> Dictionary:
	var t := ops.trigger(sel_trigger)
	if not t.is_empty():
		var nm := cached_names()
		var where := ""
		for c: Variant in t.get("when", []):
			if c is Dictionary and str((c as Dictionary).get("type", "")) == "enter_area":
				where = I18n.tf("Area “%s”", [str((nm.get("areas", {}) as Dictionary).get(str((c as Dictionary).get("area_id", "")), I18n.t("Area")))]) + " · "
				break
		return {"title": I18n.tf("Trigger %d “%s”", [ops.index_of(sel_trigger) + 1, str(t.get("name", ""))]),
			"text": where + SceneFlow.mode_label(str(t.get("mode", "auto"))) + " · " + I18n.t("click a badge: open its trigger"), "color": COL_TRIGGER}
	var r := ed.find("region", sel_area) if not sel_area.is_empty() else {}
	if not r.is_empty():
		var n := SceneFlow.triggers_of_area(ops.triggers(), sel_area).size()
		return {"title": I18n.tf("Area “%s”", [str(r.get("name", ""))]),
			"text": I18n.t("No trigger yet · “+ Trigger” in the panel") if n == 0 else (I18n.tf("Used by %d triggers", [n]) if n != 1 else I18n.t("Used by 1 trigger")),
			"color": SeFlowCanvas.area_color(r)}
	return {"title": I18n.t("Start of the scene"), "text": I18n.t("Triggers and areas are never shown to the players"), "color": COL_TRIGGER}


## Names of areas, groups, lights … for the descriptions (computed once per panel build).
func cached_names() -> Dictionary:
	if _names.is_empty():
		_names = ops.names()
	return _names


## Kept for older callers (package P3 tests): the names for the descriptions.
func names() -> Dictionary:
	return ops.names()

# ================================================================ selection

## Select a trigger (its card opens its editor when `open`); "" clears. The panel and the map follow.
func pick_trigger(id: String, open: bool = true) -> void:
	sel_trigger = id
	open_trigger = id if open else ""
	if not id.is_empty():
		sel_area = ""
	se().rebuild_options()
	redraw()
	if not id.is_empty() and se().panel != null:
		var card := se().panel.body.find_child("Trigger_" + id, true, false) as Control
		se().panel.scroll_to(card)


## Select an area (map click, area chips, the area list): its triggers are marked; "" clears.
func pick_area(id: String) -> void:
	sel_area = id
	if not id.is_empty():
		sel_trigger = ""
		open_trigger = ""
	se().rebuild_options()
	redraw()


## A new trigger from the quick chips ("+ Trigger"): with the selected area for "Area entered". Opens it.
func quick_add(when_type: String) -> String:
	var opts := {}
	if when_type == "enter_area":
		var a := sel_area
		if a.is_empty():
			var items := area_items()
			if items.size() == 1:
				a = str((items[0] as Array)[1])
		if not a.is_empty():
			opts["area_id"] = a
	elif when_type == "round":
		opts["round"] = 3
	var id := ops.add_trigger(when_type, opts)
	pick_trigger(id, true)
	return id


## A new trigger for an area ("+ Trigger" of the area rows, the area tool's question).
func add_for_area(area_id: String) -> String:
	var id := ops.add_trigger("enter_area", {"area_id": area_id})
	pick_trigger(id, true)
	return id


func delete_trigger(id: String) -> void:
	var t := ops.trigger(id)
	if t.is_empty():
		return
	ops.remove_trigger(id)
	if sel_trigger == id:
		sel_trigger = ""
		open_trigger = ""
	App.toast(I18n.tf("Trigger “%s” deleted – ⌘Z brings it back.", [str(t.get("name", ""))]), "info")


## The line-up with a group open (the "→ Group appears" link chips).
func open_group(gid: String) -> void:
	ed.set_tool("lineup")
	var lu := ed.get_tool("lineup")
	if lu != null and lu.has_method("select_group"):
		lu.call("select_group", gid)


## The test run (package P6) offers `test_trigger(id)` on the editor.
func can_test() -> bool:
	return ed.has_method("test_trigger") and se().test_run_button != null and not se().test_run_button.disabled


func test_trigger(id: String) -> void:
	if can_test():
		ed.call("test_trigger", id)


## The text of a text handout in a dialog (markdown editor; saved as you type, like the scene page).
func edit_handout_text(handout_id: String) -> void:
	var note := ops.handout_note(handout_id)
	if note.is_empty():
		App.toast(I18n.t("The note for this handout could not be found."), "error")
		return
	var mde := MarkdownEditor.new()
	mde.text = str(note.get("body", ""))
	mde.custom_minimum_size = UI.sv(760, 440)
	mde.text_changed.connect(func(t: String) -> void:
		note["body"] = t
		Notes.save_note(note))
	var content := UI.vbox([UI.muted(I18n.t("This text is shown to the players as a handout. It is stored as a note of the campaign and is synced along."), true), mde], 8)
	var dlg := UI.dialog(ed, I18n.tf("Text handout: %s", [str(note.get("title", ""))]), content, Callable(), I18n.t("Done##button"), 800, 540)
	dlg.confirmed.connect(mde.flush)
	dlg.canceled.connect(mde.flush)
	dlg.close_requested.connect(mde.flush)
	mde.focus_editor.call_deferred()


## After a quiet edit (typed text): the card's title and WHEN / THEN lines in place (the field keeps its focus).
func refresh_card(id: String) -> void:
	if se().panel == null:
		return
	var card := se().panel.body.find_child("Trigger_" + id, true, false)
	var t := ops.trigger(id)
	if card == null or t.is_empty():
		return
	_names = {}
	var title := card.find_child("TriggerTitle", true, false) as Label
	if title != null:
		title.text = "%d.  %s" % [ops.index_of(id) + 1, str(t.get("name", ""))]
	var sum := card.find_child("Summary", true, false) as VBoxContainer
	if sum != null:
		SeFlowCard.new(self).fill_summary(sum, t)
	ed.refresh_hint()
	redraw()

# ================================================================ pickers ([[label, id]])

func area_items() -> Array:
	var out: Array = []
	for e in items_of("regions"):
		var r: Dictionary = e["item"]
		var rid := str(r.get("id", ""))
		var nm := str(r.get("name", "")).strip_edges()
		if nm.is_empty():
			nm = I18n.t("Area")
		var lvl := _level_suffix(str(e["level"]))
		if se().is_map_item("region", rid, str(e["level"])):
			out.append([I18n.tf("%s (room of the map)", [nm]) + lvl, rid])
		else:
			out.append([nm + lvl, rid])
	return out


func light_items() -> Array:
	return _named_items("lights", "light", I18n.t("Light##noun"))


func map_sound_items() -> Array:
	return _named_items("sounds", "sound", I18n.t("Sound source"))


func door_items() -> Array:
	var out: Array = []
	var n := 0
	for e in items_of("walls"):
		var w: Dictionary = e["item"]
		if int(w.get("door", 0)) == Model.DOOR_NONE:
			continue
		n += 1
		var nm := str(w.get("name", "")).strip_edges()
		if nm.is_empty():
			nm = I18n.tf("Door %d", [n])
		out.append([nm + _level_suffix(str(e["level"])), str(w.get("id", ""))])
	return out


func group_items() -> Array:
	var out: Array = []
	for g: Variant in rec().get("groups", []):
		if g is Dictionary:
			var gd: Dictionary = g
			out.append([str(gd.get("name", "")) + ("" if bool(gd.get("visible", true)) else " · " + I18n.t("hidden at the start")), str(gd.get("id", ""))])
	return out


## Library sounds (music first when `music`), plus `current` when the list does not have it.
func sound_items(music: bool = false, current: String = "") -> Array:
	var out: Array = []
	var seen := {}
	var lists: Array = []
	if music:
		lists.append(Library.query({"kind": "sound", "category": "music", "limit": 200}))
	lists.append(Library.query({"kind": "sound", "limit": 300}))
	for list: Variant in lists:
		for it: Variant in list:
			var d: Dictionary = it
			var sid := str(d.get("id", ""))
			if seen.has(sid):
				continue
			seen[sid] = true
			out.append([str(d.get("name", sid)), sid])
	if not current.is_empty() and not seen.has(current):
		out.append([str(Library.get_item(current).get("name", current)), current])
	return out


func _named_items(key: String, kind: String, fallback: String) -> Array:
	var out: Array = []
	var n := 0
	for e in items_of(key):
		var it: Dictionary = e["item"]
		n += 1
		var iid := str(it.get("id", ""))
		var nm := str(it.get("name", "")).strip_edges()
		if nm.is_empty():
			nm = "%s %d" % [fallback, n]
		var own := not se().is_map_item(kind, iid, str(e["level"]))
		out.append([nm + (" · " + I18n.t("scene asset") if own else "") + _level_suffix(str(e["level"])), iid])
	return out


func _level_suffix(lid: String) -> String:
	var d := doc()
	if MapLevels.ids(d).size() <= 1:
		return ""
	return " · " + MapLevels.level_name(d, lid)

# ================================================================ panel

func build_options(box: VBoxContainer) -> void:
	_names = {}
	var nm := cached_names()
	var trig := ops.triggers()
	if not sel_trigger.is_empty() and ops.trigger(sel_trigger).is_empty():
		sel_trigger = ""
		open_trigger = ""
	if not sel_area.is_empty() and ed.find("region", sel_area).is_empty():
		sel_area = ""
	_start_card(box)
	# ---- triggers
	var tr_box := section(box, I18n.t("Triggers"), str(trig.size()))
	tr_box.name = "Triggers"
	if trig.is_empty():
		note(tr_box, I18n.t("No triggers yet. A trigger says what happens when: a figure enters an area, a round is reached, by hand, when combat ends or at a time of day."))
	var builder := SeFlowCard.new(self)
	for i in trig.size():
		if trig[i] is Dictionary:
			builder.build(tr_box, SceneFlow.normalize((trig[i] as Dictionary).duplicate(true)), i)
	# ---- + trigger: quick chips
	var add := UI.flow([], 4)
	add.name = "AddTrigger"
	var lbl := UI.label(I18n.t("+ Trigger"), "")
	lbl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add.add_child(lbl)
	for wt: String in SceneFlow.QUICK_WHEN:
		var b := UI.button(I18n.t(str(SceneFlow.WHEN_LABELS[wt])), str(SceneFlow.WHEN_ICONS.get(wt, "")), func() -> void: quick_add(wt), "Chip")
		b.name = "Quick_" + wt
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		add.add_child(b)
	tr_box.add_child(add)
	# ---- areas
	_areas(box, trig, nm)
	# ---- mood
	_mood(box)
	note(box, I18n.t("Automatic = happens at once · With confirmation = you are asked in play · By hand = a button in play. Players never see areas and triggers."))


## "Start of the scene": line-up, states, fog, mood at a glance (+ jumps into their tools).
func _start_card(box: VBoxContainer) -> void:
	var start := section(box, I18n.t("Start of the scene"))
	start.name = "StartCard"
	var c := card(start)
	# line-up: "Bandits at the bank visible · Reinforcements hidden · 2 NPCs · ★1–★4"
	var parts: Array[String] = []
	for g: Variant in rec().get("groups", []):
		if g is Dictionary:
			var gd: Dictionary = g
			parts.append(I18n.tf("%s visible", [str(gd.get("name", ""))]) if bool(gd.get("visible", true)) else I18n.tf("%s hidden", [str(gd.get("name", ""))]))
	var npcs := se().placed_npc_ids().size()
	if npcs > 0:
		parts.append(I18n.tf("%d NPCs", [npcs]) if npcs != 1 else I18n.t("1 NPC"))
	var stars := (rec().get("start_points", []) as Array).size()
	if stars > 0:
		parts.append("★1–★%d" % stars if stars > 1 else "★1")
	var lu := row(c, "users", I18n.t("Line-up"), " · ".join(parts) if not parts.is_empty() else I18n.t("Nothing placed yet"),
		[UI.button(I18n.t("Open ›"), "", func() -> void: ed.set_tool("lineup"), "Flat")])
	lu.name = "StartLineup"
	# states: "Mill gate locked · Bridge lantern off"
	var st: Array[String] = []
	var changed := (se().scene as SeSceneState).changed_states()
	for e: Dictionary in changed:
		var k := str(e["kind"])
		var it := ed.find(k, str(e["id"]))
		st.append("%s %s" % [EdInspector.title_of(k, it), _state_word(k, it)])
	var sr := row(c, "door-open", I18n.t("States"), " · ".join(st.slice(0, 3)) + (" …" if st.size() > 3 else "") if not st.is_empty() else I18n.t("Everything as in the map"),
		[UI.button(I18n.t("Doors & lights ›"), "", func() -> void: ed.set_tool("states"), "Flat")], COL_STATE)
	sr.name = "StartStates"
	# fog: revealed areas
	var rev: Array[String] = []
	for e in items_of("regions"):
		if bool((e["item"] as Dictionary).get("revealed", false)):
			rev.append(str((e["item"] as Dictionary).get("name", "")))
	var fr := row(c, "cloud-fog", I18n.t("Fog"), (I18n.tf("%s revealed", [", ".join(rev)]) if not rev.is_empty() else I18n.t("No area revealed")),
		[UI.button(I18n.t("Edit"), "", func() -> void: ed.set_tool("fog"), "Flat")])
	fr.name = "StartFog"
	# mood: "River bank (day) + ambience River"
	var mood := ""
	var pl: Array = rec().get("playlist", [])
	if not pl.is_empty():
		mood = _sound_name(str(pl[0]))
	var amb: Array = rec().get("ambience", [])
	if not amb.is_empty() and amb[0] is Dictionary:
		var a := I18n.tf("ambience %s", [_sound_name(str((amb[0] as Dictionary).get("asset_id", "")))])
		mood = (mood + " + " + a) if not mood.is_empty() else a
	var mr := row(c, "music", I18n.t("Mood"), mood if not mood.is_empty() else I18n.t("No music yet"),
		[UI.button(I18n.t("Edit"), "", func() -> void: ed.set_tool("music"), "Flat")])
	mr.name = "StartMood"
	var wr := row(c, "cloud-rain", I18n.t("Weather"), WeatherStart.text(rec().get("weather")),
		[UI.button(I18n.t("Edit"), "", func() -> void: ed.set_tool("weather"), "Flat")])
	wr.name = "StartWeather"
	var chosen := str(rec().get("room_light", ""))
	if ExtDocks.at("room.light") != null:
		var items: Array = [[I18n.t("Automatic##room light"), ""]]
		items.append_array(SceneFlow.room_lights("moods").map(func(x: Array) -> Array: return [x[1], x[0]]))
		if not chosen.is_empty() and not items.any(func(x: Array) -> bool: return x[1] == chosen):
			items.append([I18n.t("unknown##light"), chosen])
		var o := UI.option(items, chosen, func(m: Variant) -> void:
			se().edit_record(I18n.t("Light in the room"), func(r: Dictionary) -> void: r["room_light"] = str(m)))
		o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		o.fit_to_longest_item = false
		o.clip_text = true
		o.custom_minimum_size.x = UI.s(130)
		row(c, "lamp", I18n.t("Light in the room"), "", [o]).name = "StartRoomLight"


static func _state_word(kind: String, it: Dictionary) -> String:
	match kind:
		"wall":
			return SceneFlow.door_state_label(int(it.get("door_state", 0))).to_lower()
		"light", "sound":
			return I18n.t("on") if bool(it.get("enabled", true)) else I18n.t("off")
		"region":
			return I18n.t("revealed") if bool(it.get("revealed", false)) else I18n.t("hidden")
		"roof":
			return I18n.t("hidden") if bool(it.get("hidden", false)) else I18n.t("shown")
	return I18n.t("changed")


static func _sound_name(id: String) -> String:
	return str(Library.get_item(id).get("name", id)) if not id.is_empty() else ""


func _areas(box: VBoxContainer, trig: Array, _nm: Dictionary) -> void:
	var areas := items_of("regions")
	var draw_b := UI.button(I18n.t("Draw an area (R)"), "pentagon", func() -> void: ed.set_tool("area"), "Flat", I18n.t("Key R"))
	draw_b.name = "DrawArea"
	var ab := section(box, I18n.t("Areas"), str(areas.size()))
	ab.name = "Areas"
	if areas.is_empty():
		note(ab, I18n.t("No areas yet. Draw one (R) – triggers react when figures enter it."))
	for e in areas:
		var r: Dictionary = e["item"]
		var rid := str(r.get("id", ""))
		var used := SceneFlow.triggers_of_area(trig, rid)
		var go: Button
		if used.is_empty():
			go = UI.button(I18n.t("+ Trigger"), "zap", func() -> void: add_for_area(rid), "Chip", I18n.t("New trigger for this area"))
		else:
			var first := str((used[0] as Dictionary).get("id", ""))
			var label := I18n.tf("Trigger %d", [ops.index_of(first) + 1]) if used.size() == 1 else I18n.tf("%d triggers", [used.size()])
			go = UI.button(label, "zap", func() -> void: pick_trigger(first, true), "Chip", I18n.t("Open the trigger in the flow"))
		go.name = "AreaGo_" + rid
		go.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var pick := UI.icon_button("crosshair", I18n.t("Show##map"), func() -> void:
			pick_area(rid)
			show_item("region", rid), 15)
		var rr := row(ab, "pentagon", str(r.get("name", "")), _area_sub(r, str(e["level"])), [go, pick], SeFlowCanvas.area_color(r))
		rr.name = "Area_" + rid
		if rid == sel_area:
			rr.modulate = Color(1.15, 1.15, 1.15)
	ab.add_child(draw_b)
	note(ab, I18n.t("Afterwards Table Imp asks whether the area gets a trigger. Players never see it."))


## "Rectangle 2 × 1 cells · from the map" …
func _area_sub(r: Dictionary, level: String) -> String:
	var poly := SceneFlow.polygon_of(r)
	var s := ""
	var c := maxf(1.0, cell())
	if poly.size() == 4 and _axis_rect(poly):
		var b := MapGeo.polygon_bounds(poly)
		s = I18n.tf("Rectangle %s × %s cells", [EdOps.num(b.size.x / c, 0.5), EdOps.num(b.size.y / c, 0.5)])
	else:
		s = I18n.tf("Polygon · %d corners", [poly.size()])
	if se().is_map_item("region", str(r.get("id", "")), level):
		s += " · " + I18n.t("room of the map")
	return s


static func _axis_rect(p: PackedVector2Array) -> bool:
	for i in 4:
		var a := p[i]
		var b := p[(i + 1) % 4]
		if absf(a.x - b.x) > 0.5 and absf(a.y - b.y) > 0.5:
			return false
	return true


func _mood(box: VBoxContainer) -> void:
	var mood := section(box, I18n.t("Mood"), "", [UI.button(I18n.t("Music & sound"), "music", func() -> void: ed.set_tool("music"), "Flat", I18n.t("Key M"))])
	mood.name = "Mood"
	var pl: Array = rec().get("playlist", [])
	var amb: Array = rec().get("ambience", [])
	var cm := str(rec().get("combat_music", ""))
	row(mood, "music", I18n.t("Scene music"), _sound_name(str(pl[0])) + (I18n.tf(" + %d more", [pl.size() - 1]) if pl.size() > 1 else "") if not pl.is_empty() else I18n.t("none"),
		_listen(str(pl[0]) if not pl.is_empty() else ""))
	var amb_txt := ""
	var amb_id := ""
	if not amb.is_empty() and amb[0] is Dictionary:
		amb_id = str((amb[0] as Dictionary).get("asset_id", ""))
		amb_txt = "%s · %d %%" % [_sound_name(amb_id), roundi(Store.f((amb[0] as Dictionary).get("volume", 0.8), 0.8) * 100.0)]
		if amb.size() > 1:
			amb_txt += I18n.tf(" + %d more", [amb.size() - 1])
	row(mood, "volume-2", I18n.t("Ambience"), amb_txt if not amb_txt.is_empty() else I18n.t("none"), _listen(amb_id))
	row(mood, "swords", I18n.t("When combat starts"), _sound_name(cm) if not cm.is_empty() else I18n.t("the music stays"), _listen(cm))
	# triggers that play music / sounds
	var by: Array[String] = []
	var trig := ops.triggers()
	for i in trig.size():
		if not (trig[i] is Dictionary):
			continue
		for fx: Variant in (trig[i] as Dictionary).get("then", []):
			if fx is Dictionary and str((fx as Dictionary).get("type", "")) in ["music", "sound"]:
				by.append("%s · %d" % [str(SceneFlow.describe_effect(fx, cached_names())["label"]), i + 1])
	if not by.is_empty():
		note(mood, I18n.t("After the combat back to the scene music. Through triggers:") + " " + " · ".join(by))

## A listen button (the music tool plays the preview) for a library sound ([] when there is none).
func _listen(sid: String) -> Array:
	var mt := ed.get_tool("music")
	if sid.is_empty() or mt == null or not mt.has_method("preview"):
		return []
	var on := str(mt.get("previewing")) == sid
	var b := UI.icon_button("square" if on else "play", I18n.t("Stop listening") if on else I18n.t("Listen"), func() -> void: mt.call("preview", sid), 14)
	b.name = "Listen_" + sid
	return [b]


func deselect_preview() -> void:
	var mt := ed.get_tool("music")
	if mt != null and mt.has_method("stop_preview"):
		mt.call("stop_preview")

# ================================================================ map

## ⌫ / Del with a trigger selected (and nothing on the map): delete the trigger (⌘Z brings it back).
func on_key(e: InputEventKey, m: Dictionary) -> bool:
	if e.keycode in [KEY_DELETE, KEY_BACKSPACE] and not mod(m, "cmd") and not sel_trigger.is_empty() and ed.sel.is_empty():
		delete_trigger(sel_trigger)
		return true
	return false


func on_press(p: Vector2, m: Dictionary) -> void:
	var trig := ops.triggers()
	var hit := SeFlowCanvas.badge_at(self, p, trig)
	if not hit.is_empty():
		# a badge: its trigger (again = the next trigger of that area)
		var list := SceneFlow.triggers_of_area(trig, hit).filter(func(t: Variant) -> bool:
			for c: Variant in (t as Dictionary).get("when", []):
				if c is Dictionary and str((c as Dictionary).get("area_id", "")) == hit:
					return true
			return false)
		var ids: Array = list.map(func(t: Variant) -> String: return str((t as Dictionary).get("id", "")))
		var at := ids.find(sel_trigger)
		pick_trigger(str(ids[(at + 1) % ids.size()]) if not ids.is_empty() else "", true)
		return
	var area := SeFlowCanvas.area_at(ed, p)
	if mod(m, "double") and not area.is_empty() and SceneFlow.triggers_of_area(trig, area).is_empty():
		add_for_area(area)
		return
	if area != sel_area or not sel_trigger.is_empty():
		pick_area(area)


func cancel() -> bool:
	if not sel_trigger.is_empty() or not sel_area.is_empty():
		sel_trigger = ""
		open_trigger = ""
		sel_area = ""
		se().rebuild_options()
		redraw()
		return true
	return false


func deactivate() -> void:
	deselect_preview()   # the selection survives a tool switch (Esc clears it); a mood preview stops


## ⌘Z / redo: a selected trigger is no gesture in progress (the step is undone, the selection stays).
func cancel_gesture() -> bool:
	return false


## Areas of the selected trigger (conditions + "reveal area" effects).
func hot_areas() -> Dictionary:
	var out := {}
	var t := ops.trigger(sel_trigger)
	for part: String in ["when", "then"]:
		for e: Variant in t.get(part, []):
			if e is Dictionary and not str((e as Dictionary).get("area_id", "")).is_empty():
				out[str((e as Dictionary)["area_id"])] = true
	if not sel_area.is_empty():
		out[sel_area] = true
	return out


func draw(ci: MapDrawNode) -> void:
	var trig := ops.triggers()
	var hot := hot_areas()
	var with := SceneFlow.areas_with_triggers(trig)
	for r: Variant in ed.arr("region"):
		if r is Dictionary:
			var rid := str((r as Dictionary).get("id", ""))
			if hot.has(rid) or with.has(rid):
				SeFlowCanvas.draw_area(self, ci, r, hot.has(rid))
	# what the selected trigger switches
	var t := ops.trigger(sel_trigger)
	for fx: Variant in t.get("then", []):
		if not (fx is Dictionary):
			continue
		var f: Dictionary = fx
		match str(f.get("type", "")):
			"light":
				SeFlowCanvas.draw_ring(self, ci, "light", str(f.get("light_id", "")), COL_STATE)
			"door":
				SeFlowCanvas.draw_ring(self, ci, "wall", str(f.get("door_id", "")), COL_STATE)
			"sound":
				if not str(f.get("map_sound_id", "")).is_empty():
					SeFlowCanvas.draw_ring(self, ci, "sound", str(f["map_sound_id"]), COL_STATE)
			"group_appears":
				for tok: Variant in ed.arr("token"):
					if tok is Dictionary and str((tok as Dictionary).get("group_id", "")) == str(f.get("group_id", "")) and not str(f.get("group_id", "")).is_empty():
						SeFlowCanvas.draw_ring(self, ci, "token", str((tok as Dictionary).get("id", "")), COL_ENEMY)
	SeFlowCanvas.draw_badges(self, ci, trig, hot)
