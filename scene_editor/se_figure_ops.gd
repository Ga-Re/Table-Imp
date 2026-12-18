class_name SeFigureOps
extends RefCounted
## The figure operations of the scene editor (package P4): place enemies / "?" figures / saved groups / NPCs, figure
## groups, start points and the party order — each ONE undo step that changes the map (tokens) AND the scene record
## (groups, encounter, start points) together (SceneEditorView.record_after_step). The encounter stays in sync with the
## placed enemies (SceneFigures: one entry per (group, type), placing raises the count, removing lowers it).
##
##   var ops := ed.figures
##   ops.place_enemies(ref, [pos, …], {group_id, new_group, base_name, hidden, hp_roll}) -> Array[String] token ids
##   ops.place_unknown([pos, …], {group_id, new_group, hidden})                         -> ids
##   ops.place_saved_group(saved_group_id, pos, {hidden})                               -> ids (a new group)
##   ops.place_entry(entry_id, pos)                                                     -> id  ("Not placed yet")
##   ops.place_npc(npc_id, pos, {attitude, group_id, hidden, replace_id})               -> id
##   ops.set_group(token_ids, group_id) · ops.set_type(token_id, ref)
##   ops.add_group(name, kind) · rename_group · delete_group · set_group_visible · set_group_flag
##   ops.add_start(pos) · move_start(i, pos) · remove_start(i) · move_start_index(i, dir) · move_party(char_id, dir)
## group_id "__new" = a new group (opts.new_group = its name); NEW_NPC_GROUP = the scene's NPC group (made when missing).

const NEW_GROUP := "__new"
const NPC_GROUP := "__npcs"

var ed: SceneEditorView
## True while an operation runs (the view's remove_items hook leaves the encounter to it).
var busy := false


func _init(p_ed: SceneEditorView) -> void:
	ed = p_ed

# ================================================================ reading

## The scene's own tokens of every level (live documents).
func tokens() -> Array:
	var out: Array = []
	var d := ed.doc
	if d.is_empty():
		return out
	var lids := MapLevels.ids(d)
	if lids.is_empty():
		lids.append(MapLevels.active_id(d))
	for lid in lids:
		var data := MapLevels.data_of(d, lid)
		for t: Variant in data.get("tokens", []) if data.get("tokens") is Array else []:
			if t is Dictionary and not str((t as Dictionary).get("id", "")).begins_with(SceneEditorView.TRANSIENT_PREFIX) \
					and not ed.is_map_item("token", str((t as Dictionary).get("id", "")), lid):
				out.append(t)
	return out


func members(gid: String) -> Array:
	return tokens().filter(func(t: Dictionary) -> bool: return str(t.get("group_id", "")) == gid and (SceneFigures.is_enemy(t) or SceneFigures.is_npc(t)))


## The token of an NPC in this scene ({} = not placed).
func npc_token(npc_id: String) -> Dictionary:
	for t: Variant in tokens():
		if str((t as Dictionary).get("npc_id", "")) == npc_id:
			return t
	return {}


func campaign_id() -> String:
	return str(ed.scene.scene.get("campaign_id", "")) if ed.scene.active() else ""


## The challenge of a group (SceneFigures.challenge) — extra = more entries to add ("after" of the Enemies tool).
func group_challenge(gid: String, extra: Array = []) -> Dictionary:
	var entries := SceneFigures.group_entries(ed.record(), tokens(), gid)
	entries.append_array(extra)
	return SceneFigures.challenge(entries, campaign_id())


## The challenge of every enemy of the scene (all groups).
func scene_challenge() -> Dictionary:
	var entries: Array = (ed.record().get("encounter", []) as Array).duplicate()
	for t: Variant in tokens():
		if not str((t as Dictionary).get("npc_id", "")).is_empty() and not str((t as Dictionary).get("group_id", "")).is_empty():
			var g := SceneFigures.group(ed.record(), str((t as Dictionary)["group_id"]))
			if str(g.get("kind", "")) == "enemies":
				entries.append_array(SceneFigures.group_entries({"encounter": []}, [t], str(g["id"])))
	return SceneFigures.challenge(entries, campaign_id())

# ================================================================ the combined step

## One undo step: doc_fn changes the map inside an open history transaction (use add / remove / touch below, never
## ed.edit), rec_fn(record) the scene record afterwards.
func _step(action: String, doc_fn: Callable, rec_fn: Callable) -> void:
	busy = true
	var v0 := ed.hist.ur.get_version()
	ed.hist.begin(action)
	doc_fn.call()
	ed.hist.commit()
	ed.record_after_step(action, v0, rec_fn)
	busy = false


## Change scene tokens inside the open transaction (active level).
func _touch(ids: Array, fn: Callable) -> void:
	var entries: Array = []
	for id: Variant in ids:
		var it := ed.find("token", str(id))
		if it.is_empty():
			continue
		ed.hist.touch("token", str(id))
		fn.call(it)
		entries.append({"kind": "token", "id": str(id)})
	if not entries.is_empty():
		ed.notify_items(entries)


## _touch() for figures on EVERY level (group operations: a group may stand on several floors). Figures of the shown
## level go through _touch(); the others are changed in their level's data (the "levels" section is one snapshot of the
## same transaction, so undo / redo bring them back too).
func _touch_all(ids: Array, fn: Callable) -> void:
	var d := ed.doc
	var shown := MapLevels.active_id(d)
	var here: Array = []
	var other := {}
	for id: Variant in ids:
		if not ed.find("token", str(id)).is_empty():
			here.append(id)
		else:
			other[str(id)] = true
	_touch(here, fn)
	if other.is_empty() or not MapLevels.is_multi(d):
		return
	var snapped := false
	for lid in MapLevels.ids(d):
		if lid == shown:
			continue
		var data := MapLevels.data_of(d, lid)
		for t: Variant in data.get("tokens", []) if data.get("tokens") is Array else []:
			if t is Dictionary and other.has(str((t as Dictionary).get("id", ""))):
				if not snapped:
					ed.hist.touch_section("levels")
					snapped = true
				fn.call(t)


## The group an operation puts figures into: "" none, an id, NEW_GROUP (opts.new_group = name), NPC_GROUP.
func _resolve_group(r: Dictionary, gid: String, new_name: String, kind: String = "enemies", visible: bool = true) -> String:
	match gid:
		NEW_GROUP:
			var g := SceneFigures.add_group(r, SceneFigures.unique_group_name(r, new_name if not new_name.strip_edges().is_empty() else I18n.t("New group")), kind, visible)
			return str(g["id"])
		NPC_GROUP:
			for g: Variant in SceneFigures.groups(r):
				if g is Dictionary and str((g as Dictionary).get("kind", "")) == "npcs":
					return str((g as Dictionary)["id"])
			return str(SceneFigures.add_group(r, SceneFigures.unique_group_name(r, I18n.t("NPCs##group")), "npcs")["id"])
	return gid if not SceneFigures.group(r, gid).is_empty() else ""


## Is a group hidden at the start (its figures are placed hidden)?
func group_hidden(gid: String) -> bool:
	var g := SceneFigures.group(ed.record(), gid)
	return not g.is_empty() and not bool(g.get("visible", true))

# ================================================================ placing

## Bestiary enemies at `positions` (one each). opts: group_id ("" | id | NEW_GROUP), new_group (name), base_name (names
## "<base> k" continue the scene's numbers; default the type's name), hidden, hp_roll. Returns the new token ids.
func place_enemies(ref: String, positions: Array, opts: Dictionary = {}) -> Array[String]:
	var ids: Array[String] = []
	var rec := EnemyDB.record(ref)
	if rec.is_empty() or positions.is_empty() or not ed.scene.active():
		return ids
	var base := str(opts.get("base_name", "")).strip_edges()
	if base.is_empty():
		base = str(rec.get("name", ""))
	var names := SceneFigures.next_names(tokens(), base, positions.size())
	# the group and the encounter entry are decided on a copy first (the token needs their ids)
	var probe := ed.record().duplicate(true)
	var gid := _resolve_group(probe, str(opts.get("group_id", "")), str(opts.get("new_group", rec.get("name", ""))), "enemies", not bool(opts.get("hidden", false)))
	var made_group := SceneFigures.group(probe, gid) if SceneFigures.group(ed.record(), gid).is_empty() else {}
	var entry := SceneFigures.ensure_entry(probe, gid, ref)
	var eid := str(entry["id"])
	var hidden := bool(opts.get("hidden", false)) or group_hidden(gid) or (not made_group.is_empty() and not bool(made_group.get("visible", true)))
	var list: Array = []
	for i in positions.size():
		var t := SceneFigures.enemy_token(ref, {"name": names[i], "group_id": gid, "entry_id": eid, "hidden": hidden, "hp_roll": bool(opts.get("hp_roll", false))})
		t["pos"] = Store.arr(positions[i])
		list.append({"kind": "token", "item": t})
		ids.append(str(t["id"]))
	var made_entry := SceneFigures.find_entry(ed.record(), eid).is_empty()
	_step(I18n.tf("Place %s", [str(rec.get("name", ""))]), func() -> void: ed.add_items("", list, false), func(r: Dictionary) -> void:
		if not made_group.is_empty():
			if not (r.get("groups") is Array):
				r["groups"] = []
			(r["groups"] as Array).append(made_group.duplicate(true))
		if made_entry:
			if not (r.get("encounter") is Array):
				r["encounter"] = []
			(r["encounter"] as Array).append(entry.duplicate(true))
		SceneFigures.fit_counts(r, tokens()))
	ed.select(ids.map(func(id: String) -> Dictionary: return {"kind": "token", "id": id}))
	return ids


## "?" figures ("?1", "?2" …) whose type is set later. opts: group_id, new_group, hidden.
func place_unknown(positions: Array, opts: Dictionary = {}) -> Array[String]:
	var ids: Array[String] = []
	if positions.is_empty() or not ed.scene.active():
		return ids
	var used := SceneFigures.used_numbers(tokens(), "?")
	var n0 := 1
	for u in used:
		n0 = maxi(n0, u + 1)
	var probe := ed.record().duplicate(true)
	var gid := _resolve_group(probe, str(opts.get("group_id", "")), str(opts.get("new_group", I18n.t("New group"))), "enemies", not bool(opts.get("hidden", false)))
	var made_group := SceneFigures.group(probe, gid) if SceneFigures.group(ed.record(), gid).is_empty() else {}
	var hidden := bool(opts.get("hidden", false)) or group_hidden(gid)
	var list: Array = []
	for i in positions.size():
		var t := SceneFigures.unknown_token("?%d" % (n0 + i), {"group_id": gid, "hidden": hidden})
		t["pos"] = Store.arr(positions[i])
		list.append({"kind": "token", "item": t})
		ids.append(str(t["id"]))
	_step(I18n.t("Place ? figures"), func() -> void: ed.add_items("", list, false), func(r: Dictionary) -> void:
		if not made_group.is_empty():
			if not (r.get("groups") is Array):
				r["groups"] = []
			(r["groups"] as Array).append(made_group.duplicate(true)))
	ed.select(ids.map(func(id: String) -> Dictionary: return {"kind": "token", "id": id}))
	return ids


## A saved enemy group of the bestiary (EnemyDB.groups(): one figure per type) as a NEW group of the scene, in a row
## from `pos`. opts: hidden. Returns the token ids.
func place_saved_group(saved_id: String, pos: Vector2, opts: Dictionary = {}) -> Array[String]:
	var ids: Array[String] = []
	var sg := EnemyDB.get_group(saved_id)
	var refs: Array = (sg.get("refs", []) as Array).filter(func(r: Variant) -> bool: return not EnemyDB.record(str(r)).is_empty())
	if refs.is_empty() or not ed.scene.active():
		return ids
	var probe := ed.record().duplicate(true)
	var hidden := bool(opts.get("hidden", false))
	var g := SceneFigures.add_group(probe, SceneFigures.unique_group_name(probe, str(sg.get("name", I18n.t("New group")))), "enemies", not hidden)
	var gid := str(g["id"])
	var cell := ed.view.get_cell_px()
	var poss := SceneFigures.row_positions(pos, refs.size(), cell)
	var list: Array = []
	var new_entries: Array = []
	var all := tokens()
	for i in refs.size():
		var ref := str(refs[i])
		var e := SceneFigures.ensure_entry(probe, gid, ref)
		if not new_entries.any(func(x: Dictionary) -> bool: return str(x["id"]) == str(e["id"])):
			new_entries.append(e)
		var nm := SceneFigures.next_names(all + list.map(func(x: Dictionary) -> Dictionary: return x["item"]), str(EnemyDB.record(ref).get("name", "")), 1)[0]
		var t := SceneFigures.enemy_token(ref, {"name": nm, "group_id": gid, "entry_id": str(e["id"]), "hidden": hidden})
		t["pos"] = Store.arr(ed.view.snap_center(poss[i], Store.f(t.get("size", 1.0), 1.0)) if ed.snap_on else poss[i])
		list.append({"kind": "token", "item": t})
		ids.append(str(t["id"]))
	_step(I18n.tf("Place %s", [str(sg.get("name", ""))]), func() -> void: ed.add_items("", list, false), func(r: Dictionary) -> void:
		if not (r.get("groups") is Array):
			r["groups"] = []
		(r["groups"] as Array).append(g.duplicate(true))
		if not (r.get("encounter") is Array):
			r["encounter"] = []
		for e: Dictionary in new_entries:
			(r["encounter"] as Array).append(e.duplicate(true))
		SceneFigures.fit_counts(r, tokens()))
	ed.select(ids.map(func(id: String) -> Dictionary: return {"kind": "token", "id": id}))
	return ids


## One figure of an encounter entry that is not on the map yet ("Not placed yet": drag onto the map / click).
func place_entry(entry_id: String, pos: Vector2) -> String:
	var e := SceneFigures.find_entry(ed.record(), entry_id)
	if e.is_empty() or not ed.scene.active():
		return ""
	var ref := SceneFigures.entry_ref(e)
	var gid := str(e.get("group_id", ""))
	var name := SceneFigures.next_names(tokens(), str(e.get("name", I18n.t("Creature"))), 1)[0]
	var t: Dictionary
	if not ref.is_empty() and not EnemyDB.record(ref).is_empty():
		t = SceneFigures.enemy_token(ref, {"name": name, "group_id": gid, "entry_id": entry_id, "hidden": group_hidden(gid)})
	else:
		# a manual entry of the scene page (no bestiary link): its own values
		t = SceneFigures.unknown_token(name, {"group_id": gid, "entry_id": entry_id, "hidden": group_hidden(gid)})
		t.erase("unknown")
		t["color"] = SceneFigures.ENEMY_COLOR
		t["hp"] = Store.i(e.get("hp", 10), 10)
		t["hp_max"] = t["hp"]
		t["ac"] = Store.i(e.get("ac", 10), 10)
	t["pos"] = Store.arr(pos)
	_step(I18n.tf("Place %s", [str(e.get("name", ""))]), func() -> void: ed.add_items("", [{"kind": "token", "item": t}], false),
		func(r: Dictionary) -> void: SceneFigures.fit_counts(r, tokens()))
	ed.select([{"kind": "token", "id": str(t["id"])}])
	return str(t["id"])


## A wiki NPC (every NPC stands at most once in a scene: an NPC already placed is moved to `pos`). opts: attitude (""
## = as in the wiki), group_id ("" | id | NPC_GROUP), hidden, replace_id (a nameless figure the NPC replaces). Returns
## the token id ("" = unknown NPC).
func place_npc(npc_id: String, pos: Vector2, opts: Dictionary = {}) -> String:
	var npc := NpcStore.get_npc(npc_id)
	if npc.is_empty() or not ed.scene.active():
		return ""
	var have := npc_token(npc_id)
	if not have.is_empty():
		var hid := str(have["id"])
		if ed.find("token", hid).is_empty():
			App.toast(I18n.tf("%s already stands in this scene (on another level).", [str(npc.get("name", ""))]), "info")
			return hid
		App.toast(I18n.tf("%s already stands in this scene – moved.", [str(npc.get("name", ""))]), "info")
		_step(I18n.t("Move token"), func() -> void: _touch([hid], func(d: Dictionary) -> void: d["pos"] = Store.arr(pos)), func(_r: Dictionary) -> void: pass)
		ed.select([{"kind": "token", "id": hid}])
		return hid
	var probe := ed.record().duplicate(true)
	var gid := _resolve_group(probe, str(opts.get("group_id", "")), "", "npcs")
	var made_group := SceneFigures.group(probe, gid) if SceneFigures.group(ed.record(), gid).is_empty() else {}
	var t := SceneFigures.npc_token(npc, {"attitude": str(opts.get("attitude", "")), "group_id": gid,
		"hidden": bool(opts.get("hidden", false)) or group_hidden(gid)})
	t["pos"] = Store.arr(pos)
	var rid := str(opts.get("replace_id", ""))
	var replaced := ed.find("token", rid) if not rid.is_empty() else {}
	if not replaced.is_empty() and ed.is_map_item("token", rid):
		replaced = {}
	var old_eid := str(replaced.get("entry_id", ""))
	_step(I18n.tf("Place %s", [str(npc.get("name", ""))]), func() -> void:
		if not replaced.is_empty():
			ed.remove_items("", [{"kind": "token", "id": rid}])
		ed.add_items("", [{"kind": "token", "item": t}], false), func(r: Dictionary) -> void:
		if not made_group.is_empty():
			if not (r.get("groups") is Array):
				r["groups"] = []
			(r["groups"] as Array).append(made_group.duplicate(true))
		if not old_eid.is_empty():
			SceneFigures.detach(r, old_eid, 1))
	ed.select([{"kind": "token", "id": str(t["id"])}])
	return str(t["id"])

# ================================================================ groups

## Move figures into a group ("" = none). Enemies follow in the encounter: their entry becomes the (group, type) one.
func set_group(ids: Array, gid: String) -> void:
	var r0 := ed.record()
	if not gid.is_empty() and SceneFigures.group(r0, gid).is_empty():
		return
	var changes: Array = []   # [token id, old entry id, ref]
	for id: Variant in ids:
		var t := ed.find("token", str(id))
		if t.is_empty() or ed.is_map_item("token", str(id)) or str(t.get("group_id", "")) == gid:
			continue
		changes.append([str(id), str(t.get("entry_id", "")), SceneFigures.ref_of(t) if SceneFigures.is_enemy(t) and not bool(t.get("unknown", false)) else ""])
	if changes.is_empty():
		return
	var probe := r0.duplicate(true)
	var new_eid := {}   # ref -> entry id in the new group
	for c: Array in changes:
		if not str(c[2]).is_empty() and not new_eid.has(c[2]):
			new_eid[c[2]] = str(SceneFigures.ensure_entry(probe, gid, str(c[2]))["id"])
	var new_entries: Array = (probe.get("encounter", []) as Array).filter(func(e: Dictionary) -> bool: return SceneFigures.find_entry(r0, str(e["id"])).is_empty())
	_step(I18n.t("Assign group"), func() -> void:
		for c: Array in changes:
			_touch([c[0]], func(d: Dictionary) -> void:
				d["group_id"] = gid
				if new_eid.has(c[2]):
					d["entry_id"] = new_eid[c[2]]
				# the figure takes the group's "visible at the start" (no group: it keeps its own)
				var g := SceneFigures.group(r0, gid)
				if not g.is_empty():
					d["hidden"] = not bool(g.get("visible", true))), func(r: Dictionary) -> void:
		if not (r.get("encounter") is Array):
			r["encounter"] = []
		for e: Dictionary in new_entries:
			(r["encounter"] as Array).append(e.duplicate(true))
		for c: Array in changes:
			if not str(c[1]).is_empty() and new_eid.has(c[2]) and str(new_eid[c[2]]) != str(c[1]):
				SceneFigures.detach(r, str(c[1]), 1)
		SceneFigures.fit_counts(r, tokens()))


## Give a figure a bestiary type (a "?" figure, or another type): name, stats, picture, and its encounter entry.
func set_type(token_id: String, ref: String) -> bool:
	var t := ed.find("token", token_id)
	if t.is_empty() or EnemyDB.record(ref).is_empty():
		return false
	var probe_t := t.duplicate(true)
	if not SePropsBase.apply_type(probe_t, ref):
		return false
	var gid := str(t.get("group_id", ""))
	var old_eid := str(t.get("entry_id", ""))
	var probe := ed.record().duplicate(true)
	var e := SceneFigures.ensure_entry(probe, gid, ref)
	var made := SceneFigures.find_entry(ed.record(), str(e["id"])).is_empty()
	var eid := str(e["id"])
	_step(I18n.t("Set type"), func() -> void:
		_touch([token_id], func(d: Dictionary) -> void:
			SePropsBase.apply_type(d, ref)
			d["entry_id"] = eid), func(r: Dictionary) -> void:
		if made:
			if not (r.get("encounter") is Array):
				r["encounter"] = []
			(r["encounter"] as Array).append(e.duplicate(true))
		if not old_eid.is_empty() and old_eid != eid:
			SceneFigures.detach(r, old_eid, 1)
		SceneFigures.fit_counts(r, tokens()))
	return true


## A new group (returns its id).
func add_group(name: String, kind: String = "enemies") -> String:
	var gid := [""]
	ed.edit_record(I18n.t("Add group"), func(r: Dictionary) -> void:
		gid[0] = str(SceneFigures.add_group(r, SceneFigures.unique_group_name(r, name), kind)["id"]))
	return str(gid[0])


func rename_group(gid: String, name: String) -> void:
	if name.strip_edges().is_empty():
		return
	ed.edit_record(I18n.t("Rename group"), func(r: Dictionary) -> void:
		var g := SceneFigures.group(r, gid)
		if not g.is_empty():
			g["name"] = name.strip_edges(), "group-name:" + gid)


## Remove a group: its figures stay (without a group), their encounter entries move to "no group".
func delete_group(gid: String) -> void:
	var ids := members(gid).map(func(t: Dictionary) -> String: return str(t["id"]))
	_step(I18n.t("Remove group"), func() -> void:
		_touch_all(ids, func(d: Dictionary) -> void: d.erase("group_id")), func(r: Dictionary) -> void:
		var list := SceneFigures.groups(r)
		for i in range(list.size() - 1, -1, -1):
			if list[i] is Dictionary and str((list[i] as Dictionary).get("id", "")) == gid:
				list.remove_at(i)
		for e: Variant in r.get("encounter", []):
			if e is Dictionary and str((e as Dictionary).get("group_id", "")) == gid:
				(e as Dictionary)["group_id"] = ""
		# "Group … appears" effects of the triggers go with it (a trigger left without effects goes as a whole)
		if r.get("triggers") is Array:
			SceneFlow.drop_refs(r["triggers"], "group_id", {gid: true}))


## "Visible at the start": the group's figures are shown / hidden at the start (one step with the group flag).
func set_group_visible(gid: String, on: bool) -> void:
	var ids := members(gid).map(func(t: Dictionary) -> String: return str(t["id"]))
	_step(I18n.t("Visible at the start"), func() -> void:
		_touch_all(ids, func(d: Dictionary) -> void: d["hidden"] = not on), func(r: Dictionary) -> void:
		var g := SceneFigures.group(r, gid)
		if not g.is_empty():
			g["visible"] = on)


## A plain flag of a group (init_together, combat_on_appear, kind …).
func set_group_flag(gid: String, key: String, value: Variant) -> void:
	ed.edit_record(I18n.t("Change group"), func(r: Dictionary) -> void:
		var g := SceneFigures.group(r, gid)
		if not g.is_empty():
			g[key] = value)

# ================================================================ start points + party

## The level a new start point gets ("" on a single-level map).
func _level() -> String:
	return MapLevels.active_id(ed.doc) if MapLevels.is_multi(ed.doc) else ""


func first_level() -> String:
	var lids := MapLevels.ids(ed.doc)
	return lids[0] if not lids.is_empty() else ""


func start_points() -> Array:
	return ed.record().get("start_points", []) if ed.record().get("start_points") is Array else []


## ★n+1 at `pos` (index returned).
func add_start(pos: Vector2) -> int:
	var sp := Model.start_point(pos, _level())
	ed.edit_record(I18n.t("Add start point"), func(r: Dictionary) -> void:
		if not (r.get("start_points") is Array):
			r["start_points"] = []
		(r["start_points"] as Array).append(sp))
	return start_points().size() - 1


func move_start(i: int, pos: Vector2) -> void:
	ed.edit_record(I18n.t("Move start point"), func(r: Dictionary) -> void:
		var sp: Array = r.get("start_points", [])
		if i >= 0 and i < sp.size() and sp[i] is Dictionary:
			(sp[i] as Dictionary)["pos"] = [pos.x, pos.y])


func remove_start(i: int) -> void:
	ed.edit_record(I18n.t("Remove start point"), func(r: Dictionary) -> void:
		var sp: Array = r.get("start_points", [])
		if i >= 0 and i < sp.size():
			sp.remove_at(i))


## ★ order: the start point at i moves up (dir -1) or down (+1).
func move_start_index(i: int, dir: int) -> void:
	var j := i + dir
	ed.edit_record(I18n.t("Change the order"), func(r: Dictionary) -> void:
		var sp: Array = r.get("start_points", [])
		if i >= 0 and j >= 0 and i < sp.size() and j < sp.size():
			var x: Variant = sp[i]
			sp[i] = sp[j]
			sp[j] = x)


## Which character stands on which star: the character moves one place up / down (party_order is written in full).
func move_party(char_id: String, dir: int) -> void:
	var order: Array = SceneFigures.party(campaign_id(), ed.record().get("party_order", [])).map(func(c: Dictionary) -> String: return str(c["id"]))
	var i := order.find(char_id)
	var j := i + dir
	if i < 0 or j < 0 or j >= order.size():
		return
	order[i] = order[j]
	order[j] = char_id
	ed.set_record_value(I18n.t("Change the order"), "party_order", order)

# ================================================================ removal (the view's hook)

## {entry id: n} of the enemy figures among `entries` (removing them lowers their entries' counts).
func encounter_drops(entries: Array) -> Dictionary:
	var out := {}
	for e: Variant in entries:
		if not (e is Dictionary) or str((e as Dictionary).get("kind", "")) != "token":
			continue
		var t := ed.find("token", str((e as Dictionary)["id"]))
		var eid := str(t.get("entry_id", ""))
		if not eid.is_empty():
			out[eid] = int(out.get(eid, 0)) + 1
	return out
