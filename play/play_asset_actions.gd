class_name PlayAssetActions
extends RefCounted
## Owned by PlayItems. Bindings and rewards are instance data outside the
## artwork undo stack. Neither switching art nor undo gives out more treasure.

var state := {}


func load_state(raw: Variant) -> void:
	state = {}
	if raw is Dictionary:
		for id: String in raw:
			var v: Variant = raw[id]
			if v is Dictionary and v.get("links", []) is Array and v.get("used", {}) is Dictionary and v.get("loot", {}) is Dictionary:
				state[id] = v.duplicate(true)


func _object(kind: String, id: String) -> Dictionary:
	if not Play.has_map():
		return {}
	match kind:
		"runtime": return Play.items.find(id)
		"token": return Play.find_token(id)
		"image", "object": return Play.get_view().find_item(kind, id)
	return {}


func _available(a: Dictionary, aid: String, data: Dictionary) -> bool:
	return a.enabled and (a.from == "" or a.from == aid) and not (a.once and data.get("used", {}).has(a.id))


func entries(kind: String, id: String) -> Array:
	var aid := str(_object(kind, id).get("asset_id", ""))
	if aid.is_empty() or (kind == "token" and _object(kind, id).get("kind") in ["pc", "marker"]):
		return []
	var data: Dictionary = state.get(id, {})
	var out := []
	var linked := false
	var keys := false
	var scene := str(Play.active_scene().id)
	for a: Dictionary in AssetActions.definition(aid).get("actions", []):
		if not _available(a, aid, data):
			continue
		var icon := "zap"
		if a.require != "" or a.grant != "":
			icon = "key"
			keys = true
		if a.link != "":
			linked = true
			icon = "link"
		out.append([a.name, icon, _trigger.bind(scene, kind, id, aid, a.id)])
	if linked:
		out.append([I18n.t("Connect targets …"), "settings", _connect_targets.bind(scene, kind, id)])
	if keys:
		var c := Play.active_campaign()
		var label := I18n.t("Shared keyring")
		if PlayKeys.personal(c):
			label = PlayKeys.actor(c).get("name", I18n.t("Choose character …"))
		out.append([label, "key", PlayKeys.edit.bind(Play.get_view(), c.id)])
	for receipt: Variant in data.get("loot", {}).values():
		if receipt is Dictionary and receipt.has("result"):
			out.append([I18n.t("Loot · %s") % receipt.get("name", ""), "package", _show_loot.bind(scene, receipt)])
	return out


func _show_loot(scene: String, receipt: Dictionary) -> void:
	if scene != Play.active_scene().get("id"):
		return
	var win := PlayLoot.open(Play.get_view(), receipt.result.duplicate(true), {"receipt": receipt})
	Play.scene_changed.connect(win.queue_free, CONNECT_ONE_SHOT)


func _trigger(scene: String, kind: String, id: String, aid: String, action: String) -> void:
	if scene != Play.active_scene().get("id") or _object(kind, id).get("asset_id") != aid:
		return
	var outcome := execute(kind, id, action)
	if outcome.is_empty():
		return
	App.toast(outcome.text, "success" if outcome.ok else "warning")
	if outcome.has("loot"):
		_show_loot(scene, outcome.loot)


func execute(kind: String, id: String, action: String) -> Dictionary:
	var aid := str(_object(kind, id).get("asset_id", ""))
	if aid.is_empty():
		return {}
	var g := AssetActions.definition(aid)
	var data: Dictionary = state.get(id, {})
	for a: Dictionary in g.get("actions", []):
		if a.id == action and _available(a, aid, data):
			return _apply(kind, id, aid, g, a, data)
	return {}


func _blocked(text: String) -> Dictionary:
	return {"ok": false, "text": text}


func _apply(kind: String, id: String, aid: String, g: Dictionary, a: Dictionary, data: Dictionary) -> Dictionary:
	var c := Play.active_campaign()
	if a.require != "" or a.grant != "":
		if PlayKeys.personal(c) and PlayKeys.actor(c).is_empty():
			return _blocked(I18n.t("Choose the acting character first."))
		if not PlayKeys.matches(c, a.require):
			return _blocked(I18n.t("Key required: %s") % a.require)
	var loot: Dictionary = data.get("loot", {})
	var cached := loot.has(a.loot)
	var validation := AssetActions.validate(g, [a], cached)
	if not validation.is_empty():
		return _blocked(validation)
	var links: Array = data.get("links", [])
	if a.link != "" and (links.is_empty() or not links.all(func(t: Variant) -> bool: return t is Dictionary and _valid(t))):
		return _blocked(I18n.t("Connect valid targets on this level first."))
	var roll := AssetActions.check_roll(a)
	var target: String = a.to if roll.ok else a.fail
	if not target.is_empty() and target != aid:
		if not Play.items.replace_asset(kind, id, target, LibReplace.FOOTPRINT):
			return _blocked(I18n.t("Could not change the variant."))
	roll.text = "%s · %s" % [a.name, roll.text]
	if not roll.ok:
		return roll
	if not PlayKeys.give(c, a.grant):
		if target != "" and target != aid:
			Play.items.replace_asset(kind, id, aid, LibReplace.FOOTPRINT)
		return _blocked(I18n.t("Could not add the key."))
	if a.get("switch_id", "") != "":
		var item := _object(kind, id)
		var enabled: bool = a.switch_op == "on"
		if a.switch_op == "toggle":
			for sw: Dictionary in AssetActions.switches(item.asset_id):
				if sw.id == a.switch_id:
					enabled = not item.get("switches", {}).get(sw.id, sw.default_on)
		if kind == "runtime":
			Play.items.set_runtime_switch(id, a.switch_id, enabled)
		else:
			Play.run_item_action("object", id, ("switch_on:" if enabled else "switch_off:") + a.switch_id)
	if a.link != "":
		for t: Dictionary in links:
			_switch(t, a.link)
	if a.once:
		var used: Dictionary = data.get("used", {})
		used[a.id] = true
		data.used = used
	if a.loot != "":
		if not cached:
			var table := LootTables.get_table(a.loot)
			loot[a.loot] = {"name": table.name, "result": LootTables.roll(table), "given": {}, "paid": false}
			data.loot = loot
		roll.loot = loot[a.loot]
	if a.note != "":
		roll.text += "\n" + a.note
	if not data.is_empty():
		state[id] = data
	Play.mark_dirty()
	Play.save_now()
	if a.sound != "" or target != "":
		Play.presentation.action_sound(id, a.sound)
	return roll


func _valid(t: Dictionary) -> bool:
	var d := Play.get_view().find_item(str(t.get("kind", "")), str(t.get("id", "")))
	if d.is_empty() or (t.kind == "runtime" and d.get("level", "") not in ["", Play.items.level()]):
		return false
	match t.kind:
		"wall": return int(d.get("door", 0)) != Model.DOOR_NONE
		"light": return true
		"object", "image", "runtime":
			var g := Library.organizer.group(str(d.get("asset_id", "")))
			return g.get("id") == t.get("group") and g.get("items", []).size() >= 2 and Library.has_item(t.get("on", "")) and Library.has_item(t.get("off", "")) and [t.on, t.off].all(func(aid: String) -> bool: return Library.organizer.group(aid).get("id") == g.id)
	return false


func _switch(t: Dictionary, op: String) -> void:
	var d := Play.get_view().find_item(t.kind, t.id)
	var on := op == "on"
	match t.kind:
		"wall":
			if op == "toggle":
				on = int(d.get("door_state", 0)) != Model.DOOR_OPEN
			Play.run_item_action(t.kind, t.id, "open" if on else "close")
		"light":
			if op == "toggle":
				on = not bool(d.get("enabled", true))
			Play.run_item_action(t.kind, t.id, "on" if on else "off")
		_:
			if op == "toggle":
				on = d.asset_id != t.on
			var target: String = t.on if on else t.off
			if target != d.asset_id:
				Play.items.replace_asset(t.kind, t.id, target, LibReplace.FOOTPRINT)


func _connect_targets(scene: String, kind: String, id: String) -> void:
	if scene != Play.active_scene().get("id") or _object(kind, id).is_empty():
		return
	var box := UI.vbox()
	var selected := {}
	for t: Variant in state.get(id, {}).get("links", []):
		if t is Dictionary and _valid(t):
			selected[t.id] = t.duplicate()
	var map := Play.active_map()
	for k: String in ["wall", "light", "object", "image", "runtime"]:
		var items: Array = Play.items.items_here() if k == "runtime" else map.get(MapView.ALL_ARRAYS[k], [])
		for d: Dictionary in items:
			if d.id == id:
				continue
			var t := {"kind": k, "id": d.id}
			var pos := Store.v2(d.get("pos", [0, 0]))
			if k == "wall" and not d.get("points", []).is_empty():
				pos = Store.v2(d.points.front())
			var label := str(d.get("name", ""))
			var row := UI.vbox()
			if k in ["wall", "light"]:
				if not _valid(t):
					row.free()
					continue
				if label.is_empty():
					label = I18n.t("Door") if k == "wall" else I18n.t("Light")
			else:
				var g := Library.organizer.group(str(d.get("asset_id", "")))
				if g.is_empty():
					row.free()
					continue
				label = g.name
				t = selected.get(d.id, {"kind": k, "id": d.id, "group": g.id, "off": g.items[0].id, "on": g.items[1].id})
				var names := []
				for m: Dictionary in g.items:
					names.append([m.name, m.id])
				row.add_child(UI.hbox([UI.label(I18n.t("Off")), UI.option(names, t.off, func(v: String) -> void: t.off = v),
					UI.label(I18n.t("On")), UI.option(names, t.on, func(v: String) -> void: t.on = v)]))
				row.visible = selected.has(d.id)
			box.add_child(UI.check("%s · %d, %d · %s" % [label, pos.x, pos.y, str(d.id).left(5)], selected.has(d.id), func(v: bool) -> void:
				row.visible = v
				if v:
					selected[t.id] = t
				else:
					selected.erase(t.id)))
			box.add_child(row)
	if box.get_child_count() == 0:
		box.add_child(UI.muted(I18n.t("Place doors, lights or variant objects on this level first."), true))
	var sc := UI.scroll(box)
	sc.custom_minimum_size = UI.sv(460, 300)
	var win := UI.dialog(Play.get_view(), I18n.t("Linked targets"), sc, func() -> void:
		if scene == Play.active_scene().get("id"):
			var data: Dictionary = state.get(id, {})
			data.links = selected.values()
			state[id] = data
			Play.mark_dirty(), I18n.t("Save"), 540)
	Play.scene_changed.connect(win.queue_free, CONNECT_ONE_SHOT)
