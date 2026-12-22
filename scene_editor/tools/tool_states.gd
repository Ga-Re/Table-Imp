extends SeTool
## Doors & lights (T) — the START states of the map's items in this scene (user decision 2: a scene changes the map's
## items only as states): a click on a door cycles closed → open → locked, a click on a light / sound source switches it
## on / off, a click on a switchable object (torch, campfire …) flips its switch (several switches: a menu). Only items
## of the MAP are toggled here (the scene's own assets are edited completely with Select). The panel lists what this
## scene changed ("Like in the map" each / all), every stateful item of the map with its state, and the time of day /
## darkness at the start (the scene's environment).
##
## Public (tests): toggle(kind, id) -> bool, set_state(kind, id, field, value) -> bool, reset(kind, id), reset_all(),
## set_env_preset(id), set_darkness(v), set_global_light(on), env_like_map(), changed() -> [{kind, id, item}],
## stateful() -> {doors, lights, sounds, objects, roofs: [item]}.

const PICK_KINDS: Array[String] = ["door", "light", "sound", "object"]

var hover: Dictionary = {}
var _env_drag := false
var _rebuild_queued := false
var _stateful: Dictionary = {}   # stateful() of …
var _stateful_rev := -1          # … this MapEditorView.doc_rev


func panel_info() -> String:
	return I18n.t("Click doors, lights and sound sources on the map: their state at the start of this scene.")


func hint() -> String:
	return I18n.t("Doors & lights – click: door closed → open → locked · light / sound on ↔ off · object switch · the map itself stays unchanged · Esc: done")


func chip() -> Dictionary:
	if not hover.is_empty():
		var k := str(hover["kind"])
		var it := ed.find(k, str(hover["id"]))
		return {"title": EdInspector.title_of(k, it), "text": I18n.tf("At the start: %s · click: change", [state_text(k, it)]), "color": COL_STATE}
	return {"title": I18n.t("Doors & lights"), "text": I18n.t("The map stays unchanged – only the state at the start"), "color": COL_STATE}


## Doc edits: rebuild the panel (deferred, once) — not while the darkness slider is dragged.
func refresh_panel() -> void:
	if _env_drag or _rebuild_queued:
		return
	_rebuild_queued = true
	(func() -> void:
		_rebuild_queued = false
		if ed.tool == self:
			se().rebuild_options()).call_deferred()

# ================================================================ model

## Map items whose state this scene changed ([{kind, id, item}], shown level).
func changed() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Dictionary in (se().scene as SeSceneState).changed_states():
		var k := str(e["kind"])
		out.append({"kind": k, "id": str(e["id"]), "item": ed.find(k, str(e["id"]))})
	return out


func activate() -> void:
	_stateful_rev = -1


## The map's items that have a state (shown level): doors, lights, sound sources, switchable objects, roofs. Collected once
## per document change (the overlay asks on every redraw): read only.
func stateful() -> Dictionary:
	if ed.hist.is_open():
		return _find_stateful()
	if _stateful_rev != ed.doc_rev:
		_stateful = _find_stateful()
		_stateful_rev = ed.doc_rev
	return _stateful


func _find_stateful() -> Dictionary:
	var out := {"doors": [], "lights": [], "sounds": [], "objects": [], "roofs": []}
	for w: Variant in ed.arr("wall"):
		if w is Dictionary and int((w as Dictionary).get("door", 0)) != Model.DOOR_NONE and _is_map("wall", w):
			(out["doors"] as Array).append(w)
	for l: Variant in ed.arr("light"):
		if l is Dictionary and _is_map("light", l):
			(out["lights"] as Array).append(l)
	for s: Variant in ed.arr("sound"):
		if s is Dictionary and _is_map("sound", s):
			(out["sounds"] as Array).append(s)
	for o: Variant in ed.arr("object"):
		if o is Dictionary and _is_map("object", o) and _has_switch(str((o as Dictionary).get("id", ""))):
			(out["objects"] as Array).append(o)
	for r: Variant in ed.arr("roof"):
		if r is Dictionary and _is_map("roof", r):
			(out["roofs"] as Array).append(r)
	return out


func _is_map(kind: String, it: Dictionary) -> bool:
	return se().is_map_item(kind, str(it.get("id", "")))


## Has _switch_actions() entries? (Asks the object itself: no search and no texts.)
func _has_switch(oid: String) -> bool:
	var o := view.get_item_node("object", oid) as MapObject
	return o != null and not o.switch_defs().is_empty()


func _switch_actions(oid: String) -> Array[Dictionary]:
	return se().map_actions("object", oid).filter(func(a: Dictionary) -> bool: return str(a["id"]).begins_with("switch_"))


## "open", "off", "revealed at the start" … of an item's state.
static func state_text(kind: String, it: Dictionary) -> String:
	match kind:
		"wall", "door":
			return SceneFlow.door_state_label(int(it.get("door_state", 0)))
		"light":
			var s := I18n.t("on") if bool(it.get("enabled", true)) else I18n.t("off")
			return s + (" · " + I18n.t("no flicker") if bool(it.get("anim_off", false)) else "")
		"sound":
			return I18n.t("on") if bool(it.get("enabled", true)) else I18n.t("off")
		"region":
			return I18n.t("revealed at the start") if bool(it.get("revealed", false)) else I18n.t("hidden at the start")
		"roof":
			return I18n.t("hidden") if bool(it.get("hidden", false)) else I18n.t("shown")
		"object":
			return I18n.t("switches changed") if (it.get("switches", {}) is Dictionary and not (it.get("switches", {}) as Dictionary).is_empty()) else I18n.t("as in the map")
	return ""

# ================================================================ operations

## A click on a map item: door closed → open → locked → closed, light / sound on ↔ off, object: its (first) switch.
## Returns true when the start state changed. The scene's own items are not toggled here.
func toggle(kind: String, iid: String) -> bool:
	kind = MapEditorView.norm_kind(kind)
	var it := ed.find(kind, iid)
	if it.is_empty():
		return false
	if not se().is_map_item(kind, iid):
		App.toast(I18n.t("This belongs to the scene – change it completely with Select (V)."), "info")
		return false
	match kind:
		"wall":
			if int(it.get("door", 0)) == Model.DOOR_NONE:
				return false
			return set_state(kind, iid, "door_state", (int(it.get("door_state", 0)) + 1) % 3)
		"light", "sound":
			return set_state(kind, iid, "enabled", not bool(it.get("enabled", true)))
		"roof":
			return set_state(kind, iid, "hidden", not bool(it.get("hidden", false)))
		"object":
			var acts := _switch_actions(iid)
			if acts.is_empty():
				return false
			if acts.size() == 1:
				return se().run_map_action("object", iid, str(acts[0]["id"]))
			var rows: Array = []
			for a: Dictionary in acts:
				var aid := str(a["id"])
				rows.append([str(a["text"]), str(a.get("icon", "")), func() -> void: se().run_map_action("object", iid, aid)])
			UI.context_menu(ed, rows)
			return false
	return false


func set_state(kind: String, iid: String, field: String, value: Variant) -> bool:
	return se().set_item_state(kind, iid, field, value)


func reset(kind: String, iid: String) -> bool:
	return se().reset_item_state(kind, iid)


## Every changed map item of the shown level back to the map's state (one undo step).
func reset_all() -> void:
	var list := changed()
	if list.is_empty():
		return
	var kinds := {}
	var entries: Array = []
	for e: Dictionary in list:
		kinds[str(e["id"])] = str(e["kind"])
		entries.append({"kind": str(e["kind"]), "id": str(e["id"])})
	ed.edit(I18n.t("All like in the map"), entries, func(d: Dictionary) -> void:
		var k := str(kinds.get(str(d.get("id", "")), ""))
		var b := se().scene.base_item(k, str(d.get("id", "")))
		for f: Variant in SceneRules.state_fields(k):
			if b.has(str(f)):
				var v: Variant = b[str(f)]
				d[str(f)] = v.duplicate(true) if (v is Array or v is Dictionary) else v
			else:
				d.erase(str(f)))

# ---------------------------------------------------------------- environment (time of day at the start)

func set_env_preset(preset_id: String) -> void:
	for pr: Dictionary in EdOps.env_presets():
		if str(pr["id"]) == preset_id:
			ed.edit_section(I18n.tf("Environment: %s", [str(pr["label"])]), "environment", func() -> void:
				for k: String in ["darkness", "ambient", "global_light"]:
					doc()["environment"][k] = pr[k])
			return


func set_darkness(v: float) -> void:
	ed.edit_section(I18n.t("Change environment"), "environment", func() -> void: doc()["environment"]["darkness"] = clampf(v, 0.0, 1.0), "env:darkness")


func set_global_light(on: bool) -> void:
	ed.edit_section(I18n.t("Change environment"), "environment", func() -> void: doc()["environment"]["global_light"] = on)


## The time of day / darkness of the map again (the scene's own environment change is dropped).
func env_like_map() -> bool:
	return se().scene.restore_section("environment")


func env_changed() -> bool:
	return se().scene.changed_sections().any(func(s: Dictionary) -> bool: return str(s["key"]) == "environment")


## The preset the environment matches ("" = none).
func env_preset() -> String:
	var env: Dictionary = doc().get("environment", {})
	for pr: Dictionary in EdOps.env_presets():
		if is_equal_approx(Store.f(env.get("darkness", 0.0)), float(pr["darkness"])) and bool(env.get("global_light", true)) == bool(pr["global_light"]):
			return str(pr["id"])
	return ""

# ================================================================ map

func _pick(p: Vector2) -> Dictionary:
	for h: Dictionary in view.pick(p, PICK_KINDS, {}):
		var k := MapEditorView.norm_kind(str(h["kind"]))
		var iid := str(h["id"])
		if not se().is_map_item(k, iid):
			continue
		if k == "object" and _switch_actions(iid).is_empty():
			continue
		return {"kind": k, "id": iid}
	return {}


func on_move(p: Vector2, _m: Dictionary) -> void:
	var h := _pick(p)
	if not MapOverlay.same(h, hover):
		hover = h
		ed.refresh_hint()
		redraw()


func on_press(p: Vector2, _m: Dictionary) -> void:
	var h := _pick(p)
	if h.is_empty():
		# a scene item under the cursor: say where it is edited
		for hit: Dictionary in view.pick(p, PICK_KINDS, {}):
			if not se().is_map_item(MapEditorView.norm_kind(str(hit["kind"])), str(hit["id"])):
				App.toast(I18n.t("This belongs to the scene – change it completely with Select (V)."), "info")
				return
		return
	toggle(str(h["kind"]), str(h["id"]))
	ed.refresh_hint()


func on_right_click(p: Vector2, _m: Dictionary) -> bool:
	var h := _pick(p)
	if h.is_empty():
		return false
	var k := str(h["kind"])
	var iid := str(h["id"])
	var rows: Array = []
	for a: Dictionary in se().map_actions(k, iid):
		var aid := str(a["id"])
		rows.append([str(a["text"]), str(a.get("icon", "")), func() -> void: se().run_map_action(k, iid, aid)])
	if se().origin_of(k, iid) == "changed":
		rows.append([I18n.t("Like in the map"), "undo-2", func() -> void: reset(k, iid)])
	if not rows.is_empty():
		UI.context_menu(ed, rows)
	return true


func cancel() -> bool:
	if not hover.is_empty():
		hover = {}
		redraw()
	return false


func draw(ci: MapDrawNode) -> void:
	# rings: every stateful map item faint, changed ones in the state colour, the hovered one in the accent colour
	var st := stateful()
	var changed_ids := {}
	for e: Dictionary in changed():
		changed_ids[str(e["id"])] = true
	for key: String in ["doors", "lights", "sounds", "objects"]:
		var kind: String = {"doors": "wall", "lights": "light", "sounds": "sound", "objects": "object"}[key]
		for it: Variant in st[key]:
			var iid := str((it as Dictionary).get("id", ""))
			SeFlowCanvas.draw_ring(self, ci, kind, iid, Color(COL_STATE, 0.95) if changed_ids.has(iid) else Color(COL_STATE, 0.3))
	if not hover.is_empty():
		SeFlowCanvas.draw_ring(self, ci, str(hover["kind"]), str(hover["id"]), AppTheme.ACCENT)

# ================================================================ panel

func build_options(box: VBoxContainer) -> void:
	var list := changed()
	var s := section(box, I18n.t("Changed in this scene"), str(list.size()))
	s.name = "ChangedStates"
	if list.is_empty():
		note(s, I18n.t("Everything starts as in the map."))
	for e in list:
		var k := str(e["kind"])
		var iid := str(e["id"])
		var it: Dictionary = e["item"]
		var back := UI.button(I18n.t("Like in the map"), "undo-2", func() -> void: reset(k, iid), "Flat")
		back.name = "Reset_" + iid
		row(s, EdOps.kind_icon(k), EdInspector.title_of(k, it), state_text(k, it), [back], COL_STATE)
	if list.size() > 1:
		var all := UI.button(I18n.t("All like in the map"), "undo-2", reset_all, "Flat")
		all.name = "ResetAll"
		s.add_child(all)
	# ---- every stateful item of the map
	var st := stateful()
	var m := section(box, I18n.t("On the map"))
	m.name = "MapItems"
	var none := true
	for key: String in ["doors", "lights", "sounds", "objects", "roofs"]:
		var items: Array = st[key]
		if items.is_empty():
			continue
		none = false
		var title: String = {"doors": I18n.t("Doors"), "lights": I18n.t("Lights"), "sounds": I18n.t("Sound sources"), "objects": I18n.t("Switchable objects"), "roofs": I18n.t("Roofs")}[key]
		var h := UI.label("%s · %d" % [title, items.size()], "Small")
		h.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		h.add_theme_color_override("font_color", AppTheme.FAINT)
		m.add_child(h)
		for i in mini(items.size(), 40):
			_item_row(m, key, items[i] as Dictionary, i)
		if items.size() > 40:
			note(m, I18n.tf("… and %d more – click them on the map.", [items.size() - 40]))
	if none:
		note(m, I18n.t("The map has no doors, lights, sound sources or switchable objects."))
	# ---- time of day at the start
	var env := section(box, I18n.t("Time of day at the start"))
	env.name = "TimeOfDay"
	var presets: Array = []
	for pr: Dictionary in EdOps.env_presets():
		presets.append([str(pr["label"]), str(pr["id"])])
	env.add_child(segmented(presets, env_preset(), func(v: Variant) -> void: set_env_preset(str(v)), "EnvPresets"))
	var e: Dictionary = doc().get("environment", {})
	var pct := UI.label("%d %%" % roundi(Store.f(e.get("darkness", 0.0)) * 100.0), "Small")
	pct.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	pct.custom_minimum_size.x = UI.s(40)
	var sl := UI.slider(0.0, 1.0, 0.05, Store.f(e.get("darkness", 0.0)), func(v: float) -> void:
		pct.text = "%d %%" % roundi(v * 100.0)
		set_darkness(v))
	sl.name = "Darkness"
	sl.drag_started.connect(func() -> void: _env_drag = true)
	sl.drag_ended.connect(func(_c: bool) -> void:
		_env_drag = false
		refresh_panel())
	env.add_child(UI.form_row(I18n.t("Darkness"), UI.hbox([sl, pct], 6), 90.0))
	var gl := UI.check(I18n.t("Global light (vision without light sources)"), bool(e.get("global_light", true)), func(on: bool) -> void: set_global_light(on))
	gl.name = "GlobalLight"
	env.add_child(gl)
	var like := UI.button(I18n.t("Like in the map"), "undo-2", func() -> void: env_like_map(), "Flat", I18n.t("The time of day of the map again"))
	like.name = "EnvLikeMap"
	like.disabled = not env_changed()
	env.add_child(like)
	note(env, I18n.t("Darkness and time of day when the scene starts – the map's own stay as they are."))


func _item_row(box: VBoxContainer, key: String, it: Dictionary, i: int) -> void:
	var kind: String = {"doors": "wall", "lights": "light", "sounds": "sound", "objects": "object", "roofs": "roof"}[key]
	var iid := str(it.get("id", ""))
	var nm := str(it.get("name", "")).strip_edges()
	if nm.is_empty():
		nm = EdInspector.title_of(kind, it)
	var ctl: Control
	match kind:
		"wall":
			ctl = segmented([[I18n.t("Closed##door"), 0], [I18n.t("Open##door"), 1], [I18n.t("Locked##door"), 2]], int(it.get("door_state", 0)),
				func(v: Variant) -> void: set_state("wall", iid, "door_state", int(v)), "State_" + iid)
		"light", "sound":
			ctl = segmented([[I18n.t("On"), true], [I18n.t("Off"), false]], bool(it.get("enabled", true)),
				func(v: Variant) -> void: set_state(kind, iid, "enabled", bool(v)), "State_" + iid)
		"roof":
			ctl = segmented([[I18n.t("Shown"), false], [I18n.t("Hidden"), true]], bool(it.get("hidden", false)),
				func(v: Variant) -> void: set_state("roof", iid, "hidden", bool(v)), "State_" + iid)
		"object":
			var fl := UI.flow([], 4)
			fl.name = "State_" + iid
			for a: Dictionary in _switch_actions(iid):
				var aid := str(a["id"])
				fl.add_child(UI.button(str(a["text"]), str(a.get("icon", "")), func() -> void: se().run_map_action("object", iid, aid), "Chip"))
			ctl = fl
	ctl.custom_minimum_size.x = UI.s(150)
	ctl.size_flags_horizontal = Control.SIZE_SHRINK_END
	var changed_here := se().origin_of(kind, iid) == "changed"
	var r := row(box, EdOps.kind_icon(kind), nm, I18n.t("changed in this scene") if changed_here else "", [ctl], COL_STATE if changed_here else Color())
	r.name = "Item_" + iid
