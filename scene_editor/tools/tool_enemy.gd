extends SeFigureTool
## Enemies (G) — preview SeGegner: HOW AN ENEMY IS PLACED AND ITS TYPE CHOSEN.
##   1 Type from the bestiary: search, filters, the hits with a mini stat line and "View stat block" (SeBestiary)
##   2 Place as: count, group (+ new group), names (numbered on from the scene's), hit points (average | rolled at the
##     scene's start), hidden until a trigger, the challenge of the group before → after
##   Saved groups (bestiary): placed as a whole, as a new group · Quick without type: "?" figures (type set later)
## On the map: ghost figures follow the cursor; click = one, ⇧ click = all that are left in a row, Esc = done. A click
## on a figure of a group makes that group the target. The footer says what a click places.

## idle | type (a bestiary type) | pack (a saved group) | unknown ("?" figures) | entry (one not placed yet)
var mode := "idle"
var ref := ""
var count := 3
## Figures still to place in this round of clicks — derived from the document (the figures placed since arming that
## still stand), so undo / redo keep it right; "entry": what the encounter entry still misses.
var remaining: int:
	get:
		return _remaining_now()
var target := ""                 # group id | SeFigureOps.NEW_GROUP | "" (none)
var base_name := ""
var hp_roll := false
var hidden := false
var pack_id := ""
var entry_id := ""
var finder: Dictionary = {}      # SeBestiary.state() kept over panel rebuilds
var _armed_n := 0                # how many this round of clicks places (count; 1 for a saved group)
var _armed_ids: Array[String] = []   # figures placed since arming (undo removes them from the document)
var _names_lbl: Label
var _names_note: Label


func panel_info() -> String:
	return I18n.t("Choose a type, set it up, click on the map.")


func panel_head() -> Dictionary:
	return {"badge": I18n.t("from the bestiary")}


func type_name() -> String:
	return str(EnemyDB.record(ref).get("name", "")) if not ref.is_empty() else ""


func _target_name() -> String:
	if target == SeFigureOps.NEW_GROUP:
		return I18n.tf("new group “%s”", [_new_group_name()])
	var g := SceneFigures.group(rec(), target)
	return str(g.get("name", "")) if not g.is_empty() else I18n.t("no group")


func _new_group_name() -> String:
	match mode:
		"pack":
			return str(EnemyDB.get_group(pack_id).get("name", I18n.t("New group")))
		"unknown":
			return I18n.t("New group")
	return type_name() if not type_name().is_empty() else I18n.t("New group")


func hint() -> String:
	return I18n.t("Enemies – choose a type, set count and group, then click on the map · ⇧ click: all in a row · Esc: done")


func chip() -> Dictionary:
	match mode:
		"type":
			return {"title": "%s → %s" % [type_name(), _target_name()], "color": COL_ENEMY,
				"text": I18n.tf("Click: place %s (%d left) · ⇧ click: all in a row · Esc: done", [type_name(), remaining])}
		"pack":
			var g := EnemyDB.get_group(pack_id)
			return {"title": I18n.tf("Saved group: %s (%d figures)", [str(g.get("name", "")), (g.get("refs", []) as Array).size()]),
				"text": I18n.t("Click: place it as a whole · Esc: cancel"), "color": COL_ENEMY}
		"unknown":
			return {"title": "%s → %s" % [I18n.t("Enemy without type"), _target_name()], "color": Color(SceneFigures.UNKNOWN_COLOR),
				"text": I18n.tf("Click: place a ? figure (%d left) · set the type later with Select · Esc: done", [remaining])}
		"entry":
			var e := SceneFigures.find_entry(rec(), entry_id)
			return {"title": I18n.tf("Not placed yet: %s", [str(e.get("name", ""))]), "color": COL_ENEMY,
				"text": I18n.tf("Click: place %s (%d left) · Esc: done", [str(e.get("name", "")), remaining])}
	return {"title": I18n.t("Enemies##tool"), "text": I18n.t("Choose a type in the bestiary, then click on the map."), "color": COL_ENEMY}


## Enemy tokens of the scene (monsters and "?" figures).
func enemies() -> Array[Dictionary]:
	return scene_items_of("tokens").filter(func(e: Dictionary) -> bool: return SceneFigures.is_enemy(e["item"]))

# ================================================================ state

## Choose a bestiary type and arm placing (count figures).
func choose_type(r: String) -> void:
	if EnemyDB.record(r).is_empty():
		return
	if r != ref:
		base_name = ""
	ref = r
	finder["ref"] = r
	arm("type")


## mode type | unknown | pack | entry: clicks on the map place from now on.
func arm(m: String) -> void:
	mode = m
	_armed_ids.clear()
	_armed_n = count if m in ["type", "unknown"] else 1
	if target.is_empty() or (target != SeFigureOps.NEW_GROUP and SceneFigures.group(rec(), target).is_empty()):
		target = _default_target()
	_changed()


func disarm() -> void:
	if mode == "idle":
		return
	mode = "idle"
	_armed_ids.clear()
	_armed_n = 0
	_changed()


func _remaining_now() -> int:
	match mode:
		"idle":
			return 0
		"entry":
			var miss := SceneFigures.not_placed(rec(), ops().tokens()).filter(func(x: Dictionary) -> bool: return str((x["entry"] as Dictionary)["id"]) == entry_id)
			return int(miss[0]["missing"]) if not miss.is_empty() else 0
	if _armed_ids.is_empty():
		return _armed_n
	var have := {}
	for t: Variant in ops().tokens():
		have[str((t as Dictionary).get("id", ""))] = true
	return maxi(0, _armed_n - _armed_ids.filter(func(id: String) -> bool: return have.has(id)).size())


## Arm one encounter entry that is not on the map yet ("Not placed yet" of the line-up).
func arm_entry(eid: String) -> void:
	var miss := SceneFigures.not_placed(rec(), ops().tokens()).filter(func(x: Dictionary) -> bool: return str((x["entry"] as Dictionary)["id"]) == eid)
	if miss.is_empty():
		return
	entry_id = eid
	mode = "entry"
	_armed_ids.clear()
	_changed()


func arm_pack(gid: String) -> void:
	if EnemyDB.get_group(gid).is_empty():
		return
	pack_id = gid
	arm("pack")


func set_count(n: int) -> void:
	count = clampi(n, 1, 30)
	if mode in ["type", "unknown"]:
		_armed_ids.clear()
		_armed_n = count
	_changed()


func set_target(gid: String) -> void:
	target = gid
	# an existing group: its figures are shown / hidden at the start as the group is ("Hidden until a trigger" follows it)
	if gid != SeFigureOps.NEW_GROUP and not SceneFigures.group(rec(), gid).is_empty():
		hidden = ops().group_hidden(gid)
	_changed()


## The first enemy group of the scene, else a new group.
func _default_target() -> String:
	for g: Variant in SceneFigures.groups(rec()):
		if g is Dictionary and str((g as Dictionary).get("kind", "")) != "npcs":
			return str((g as Dictionary)["id"])
	return SeFigureOps.NEW_GROUP


func _changed() -> void:
	if ed.tool == self:
		ed.rebuild_options()
	ed.refresh_hint()
	redraw()


func _opts() -> Dictionary:
	return {"group_id": target, "new_group": _new_group_name(), "base_name": base_name, "hidden": hidden, "hp_roll": hp_roll}

# ================================================================ map

func on_press(p: Vector2, m: Dictionary) -> void:
	if mode == "idle":
		press_figure(p, m)
		return
	# a click on a figure of a group makes that group the target
	var hit := view.token_at(p)
	if not hit.is_empty() and mode in ["type", "unknown"]:
		var t := ed.find("token", hit)
		var gid := str(t.get("group_id", ""))
		if not gid.is_empty() and not SceneFigures.group(rec(), gid).is_empty() and str(SceneFigures.group(rec(), gid).get("kind", "")) != "npcs":
			set_target(gid)
			return
	place(p, mod(m, "shift"), m)


## Place at a map position: one figure, or (all = ⇧) every one that is left, in a row.
func place(p: Vector2, all: bool = false, m: Dictionary = {}) -> Array[String]:
	var ids: Array[String] = []
	match mode:
		"type", "unknown", "entry":
			var size := _size()
			var n := remaining if all else 1
			n = maxi(1, mini(n, maxi(remaining, 1)))
			var start := snapped_pos(p, m, size)
			var poss := SceneFigures.row_positions(start, n, cell(), size)
			if ed.snap_on and not mod(m, "alt"):
				for i in poss.size():
					poss[i] = view.snap_center(poss[i], size)
			if mode == "type":
				ids = ops().place_enemies(ref, poss, _opts())
			elif mode == "unknown":
				ids = ops().place_unknown(poss, _opts())
			else:
				for q in poss:
					var id := ops().place_entry(entry_id, q)
					if not id.is_empty():
						ids.append(id)
		"pack":
			ids = ops().place_saved_group(pack_id, snapped_pos(p, m, 1.0), {"hidden": hidden})
	if ids.is_empty():
		return ids
	# a new group was made by the first click: the next clicks go into it
	var first := ed.find("token", ids[0])
	if target == SeFigureOps.NEW_GROUP and mode in ["type", "unknown"]:
		target = str(first.get("group_id", ""))
	_armed_ids.append_array(ids)
	if mode == "pack" or remaining <= 0:
		mode = "idle"
		_armed_ids.clear()
		_armed_n = 0
	_changed()
	return ids


## A bestiary enemy dropped on the map: one figure with the settings of "Place as" (the tool keeps its mode).
func drop_enemy(r: String, p: Vector2) -> Array[String]:
	if EnemyDB.record(r).is_empty():
		return []
	if r != ref:
		ref = r
		base_name = ""
		finder["ref"] = r
	if target.is_empty() or (target != SeFigureOps.NEW_GROUP and SceneFigures.group(rec(), target).is_empty()):
		target = _default_target()
	var size := SceneFigures.cells_of(EnemyDB.creature_doc(r))
	var ids := ops().place_enemies(r, [view.snap_center(p, size) if ed.snap_on else p], _opts())
	if not ids.is_empty() and target == SeFigureOps.NEW_GROUP:
		target = str(ed.find("token", ids[0]).get("group_id", ""))
	_changed()
	return ids


func _size() -> float:
	if mode == "type":
		return SceneFigures.cells_of(EnemyDB.creature_doc(ref))
	if mode == "entry":
		var r := SceneFigures.entry_ref(SceneFigures.find_entry(rec(), entry_id))
		return SceneFigures.cells_of(EnemyDB.creature_doc(r)) if not r.is_empty() else 1.0
	return 1.0


func cancel() -> bool:
	if cancel_drag():
		return true
	if mode != "idle":
		disarm()
		return true
	return false


func draw(ci: MapDrawNode) -> void:
	# the target group's figures get rings
	if mode in ["type", "unknown"] and not target.is_empty() and target != SeFigureOps.NEW_GROUP:
		draw_rings(ci, ops().members(target).map(func(t: Dictionary) -> String: return str(t["id"])))
	if mode == "idle" or not has_cursor() or dragging():
		return
	var labels: Array = []
	var col := COL_ENEMY
	var size := _size()
	match mode:
		"type":
			var names := SceneFigures.next_names(ops().tokens(), base_name if not base_name.is_empty() else type_name(), mini(remaining, SceneFigures.ROW_MAX))
			for nm in names:
				labels.append(SceneFigures.initials(type_name()) + nm.get_slice(" ", nm.get_slice_count(" ") - 1))
		"unknown":
			col = Color(SceneFigures.UNKNOWN_COLOR)
			for i in mini(remaining, SceneFigures.ROW_MAX):
				labels.append("?")
		"entry":
			var e := SceneFigures.find_entry(rec(), entry_id)
			for i in mini(remaining, SceneFigures.ROW_MAX):
				labels.append(SceneFigures.initials(str(e.get("name", "?"))))
		"pack":
			for r: Variant in EnemyDB.get_group(pack_id).get("refs", []):
				labels.append(SceneFigures.initials(str(EnemyDB.record(str(r)).get("name", "?"))))
	var start := view.snap_center(_cur, size) if ed.snap_on else _cur
	var poss := SceneFigures.row_positions(start, labels.size(), cell(), size)
	for i in poss.size():
		draw_ghost(ci, poss[i], size, col, str(labels[i]), 0.95 if i == 0 else 0.45)

# ================================================================ panel

func build_options(box: VBoxContainer) -> void:
	if not ref.is_empty() and EnemyDB.record(ref).is_empty():
		ref = ""
		if mode == "type":
			mode = "idle"
	if target != SeFigureOps.NEW_GROUP and not target.is_empty() and SceneFigures.group(rec(), target).is_empty():
		target = _default_target()
	if target.is_empty():
		target = _default_target()
	_build_type(box)
	_build_place_as(box)
	_build_saved(box)
	_build_quick(box)
	_build_in_scene(box)
	note(box, I18n.t("Your own enemies and saved groups are made in the compendium (Monsters); here they are marked “own”. Groups are arranged in the line-up (U)."))
	se().panel.set_footer(_ready_box())


func _build_type(box: VBoxContainer) -> void:
	var s1 := section(box, I18n.t("1 · Type from the bestiary"))
	s1.name = "TypeFromBestiary"
	var levels := EncounterMath.party_levels(ops().campaign_id())
	var avg := 3.0
	if not levels.is_empty():
		avg = 0.0
		for l: Variant in levels:
			avg += float(l)
		avg /= levels.size()
	var opts := finder.duplicate()
	opts["cr_max"] = maxf(1.0, roundf(avg) - 1.0)
	opts["ref"] = ref
	var b := SeBestiary.new()
	b.name = "Bestiary"
	b.setup(opts)
	b.picked.connect(func(r: String) -> void:
		finder = b.state()
		choose_type(r))
	b.tree_exiting.connect(func() -> void: finder = b.state())
	s1.add_child(b)


func _build_place_as(box: VBoxContainer) -> void:
	var s2 := section(box, I18n.t("2 · Place as"))
	s2.name = "PlaceAs"
	# count
	var n_lbl := UI.label(str(count), "")
	n_lbl.name = "Count"
	n_lbl.custom_minimum_size.x = UI.s(28)
	n_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var dec := UI.button("−", "", func() -> void: set_count(count - 1), "", I18n.t("Fewer"))
	dec.name = "CountDec"
	var inc := UI.button("+", "", func() -> void: set_count(count + 1), "", I18n.t("More"))
	inc.name = "CountInc"
	var row_note := UI.label(I18n.t("⇧ click: in a row"), "Small")
	row_note.add_theme_color_override("font_color", AppTheme.MUTED)
	row_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	s2.add_child(UI.form_row(I18n.t("Count"), UI.vbox([UI.hbox([dec, n_lbl, inc], 6), row_note], 2), 110))
	# group
	var items: Array = []
	for g: Variant in SceneFigures.groups(rec()):
		if g is Dictionary and str((g as Dictionary).get("kind", "")) != "npcs":
			var gd: Dictionary = g
			var sub := SceneFigures.figures_text(ops().members(str(gd["id"])).size()) + " · " + (I18n.t("visible") if bool(gd.get("visible", true)) else I18n.t("hidden until a trigger"))
			items.append(["%s  (%s)" % [str(gd.get("name", "")), sub], str(gd["id"])])
	items.append([I18n.tf("+ New group “%s”", [_new_group_name()]), SeFigureOps.NEW_GROUP])
	items.append([I18n.t("— no group —"), ""])
	var go := UI.option(items, target, func(v: Variant) -> void: set_target(str(v)))
	go.name = "TargetGroup"
	go.fit_to_longest_item = false
	go.clip_text = true
	go.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	go.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s2.add_child(UI.form_row(I18n.t("Group##noun"), go, 110))
	# names
	var ne := UI.line_edit(type_name() if not type_name().is_empty() else I18n.t("Name"), base_name, func(t: String) -> void:
		base_name = t.strip_edges()
		_sync_names())
	ne.name = "BaseName"
	ne.tooltip_text = I18n.t("The names are numbered on from what the scene already has")
	_names_lbl = UI.label("", "")
	_names_lbl.name = "NamesPreview"
	_names_lbl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_names_note = UI.label("", "Small")
	_names_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_names_note.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_names_note.add_theme_color_override("font_color", AppTheme.MUTED)
	s2.add_child(UI.form_row(I18n.t("Names"), UI.vbox([ne, _names_lbl, _names_note], 2), 110))
	_sync_names()
	# hit points
	var cdoc := EnemyDB.creature_doc(ref) if not ref.is_empty() else {}
	var avg_hp := Store.i(EnemyDB.encounter_entry(ref, 1).get("hp", 0)) if not ref.is_empty() else 0
	var hp_seg := segmented([[I18n.tf("Average (%d)", [avg_hp]) if avg_hp > 0 else I18n.t("Average"), false], [I18n.t("Roll at the scene start"), true]], hp_roll,
		func(v: Variant) -> void:
			hp_roll = bool(v)
			_changed(), "HitPoints")
	s2.add_child(UI.form_row(I18n.t("Hit points"), hp_seg, 110))
	var dice := str(cdoc.get("hit_dice", ""))
	note(s2, (I18n.tf("Each figure, %s, rolled when the scene starts in play.", [dice]) if not dice.is_empty() else I18n.t("Each figure is rolled when the scene starts in play.")) if hp_roll
		else (I18n.tf("Each figure starts with %d HP.", [avg_hp]) if avg_hp > 0 else I18n.t("Each figure starts with the average hit points of its type.")))
	# hidden until a trigger
	var hid := UI.check(I18n.t("Hidden until a trigger"), hidden, func(on: bool) -> void:
		hidden = on
		_changed())
	hid.name = "HiddenUntilTrigger"
	s2.add_child(hid)
	var hnote := I18n.t("The players see the figures from the start of the scene.")
	var trig_link: Control = null
	if hidden:
		var trs := SceneFigures.appear_triggers(rec(), target) if target != SeFigureOps.NEW_GROUP else []
		if not trs.is_empty():
			hnote = I18n.tf("They appear with “%s” through the trigger “%s”.", [_target_name(), str(trs[0].get("name", ""))])
		else:
			hnote = I18n.t("Appears through: choose a trigger in the flow (A) – “Group appears”.")
		trig_link = UI.button(I18n.t("In the flow"), "zap", func() -> void: ed.set_tool("flow"), "Flat")
	var hn := UI.hbox([], 6)
	var hl := UI.label(hnote, "Small")
	hl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	hl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hl.add_theme_color_override("font_color", AppTheme.MUTED)
	hl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hn.add_child(hl)
	if trig_link != null:
		hn.add_child(trig_link)
	s2.add_child(hn)
	# challenge before → after
	_build_challenge(s2)


## "Challenge · <group>": before → after placing what is armed (the type × count, a saved group).
func _build_challenge(box: VBoxContainer) -> void:
	var gid := target if target != SeFigureOps.NEW_GROUP else "__none__"
	var before := ops().group_challenge(gid)
	var extra: Array = []
	match mode:
		"type", "idle":
			if not ref.is_empty():
				extra.append(EnemyDB.encounter_entry(ref, maxi(1, remaining if mode == "type" else count)))
		"pack":
			for r: Variant in EnemyDB.get_group(pack_id).get("refs", []):
				if not EnemyDB.record(str(r)).is_empty():
					extra.append(EnemyDB.encounter_entry(str(r), 1))
	var after := ops().group_challenge(gid, extra)
	var title := I18n.t("Challenge") + " · " + (I18n.t("New group") if target == SeFigureOps.NEW_GROUP else _target_name())
	var before_text := I18n.t("before: empty")
	if int(before.get("count", 0)) > 0:
		before_text = I18n.tf("before: %s – %s", [str(before.get("label_text", "")) if bool(before.get("rateable", false)) else "–", str(before.get("xp_text", ""))])
	var extra_line := ""
	if mode == "unknown":
		extra_line = I18n.t("? figures count only once their type is set.")
	var c := challenge_box(box, after, title, extra_line, before_text)
	c.name = "ChallengeBeforeAfter"


func _sync_names() -> void:
	if _names_lbl == null or not is_instance_valid(_names_lbl):
		return
	var base := base_name if not base_name.is_empty() else type_name()
	if base.is_empty():
		_names_lbl.text = I18n.t("Choose a type first")
		_names_note.text = ""
		return
	var n := maxi(1, remaining if mode == "type" and remaining > 0 else count)
	var names := SceneFigures.next_names(ops().tokens(), base, n)
	_names_lbl.text = SceneFigures.names_text(names)
	var used := SceneFigures.used_numbers(ops().tokens(), base)
	var top := 0
	for u in used:
		top = maxi(top, u)
	if top == 0:
		_names_note.text = I18n.t("numbered on")
	elif top == 1:
		_names_note.text = I18n.tf("%s 1 exists already", [base])
	else:
		_names_note.text = I18n.tf("%s 1–%d exist already", [base, top])


func _build_saved(box: VBoxContainer) -> void:
	var s3 := section(box, I18n.t("Saved groups"))
	s3.name = "SavedGroups"
	var gs := EnemyDB.groups()
	if gs.is_empty():
		note(s3, I18n.t("No saved groups yet – make them in the compendium under Monsters (e.g. “Bandit gang”)."))
	for g: Dictionary in gs:
		var refs: Array = (g.get("refs", []) as Array).filter(func(r: Variant) -> bool: return not EnemyDB.record(str(r)).is_empty())
		var names := PackedStringArray()
		for r: Variant in refs:
			names.append(str(EnemyDB.record(str(r)).get("name", "")))
		var on := mode == "pack" and pack_id == str(g["id"])
		var gid := str(g["id"])
		var btn := UI.button(I18n.t("Being placed") if on else I18n.t("Place##figures"), "", func() -> void:
			if mode == "pack" and pack_id == gid:
				disarm()
			else:
				arm_pack(gid), "Primary" if on else "", I18n.t("Place as a whole – as a new group"))
		btn.name = "Pack_" + gid
		btn.disabled = refs.is_empty()
		row(s3, "users", "%s (%d)" % [str(g.get("name", "")), refs.size()], ", ".join(names), [btn], COL_ENEMY)
	note(s3, I18n.t("Places all figures at once, as their own group in the line-up."))


func _build_quick(box: VBoxContainer) -> void:
	var s4 := section(box, I18n.t("Quick without type"))
	s4.name = "QuickWithoutType"
	var on := mode == "unknown"
	var b := UI.button(I18n.t("Being placed") if on else I18n.t("Place##figures"), "", func() -> void:
		if mode == "unknown":
			disarm()
		else:
			arm("unknown"), "Primary" if on else "")
	b.name = "PlaceUnknown"
	var r := row(s4, "", I18n.t("? figure"), I18n.t("Place it now, set its type later"), [b])
	r.add_child(tag("?", Color(SceneFigures.UNKNOWN_COLOR)))
	r.move_child(r.get_child(r.get_child_count() - 1), 0)
	note(s4, I18n.t("Set the type: click the figure with Select, then “Set type …”. Until then it does not count for the challenge."))


func _build_in_scene(box: VBoxContainer) -> void:
	var list := enemies()
	var s5 := section(box, I18n.t("In this scene"), str(list.size()))
	s5.name = "InScene"
	if list.is_empty():
		note(s5, I18n.t("No enemies in this scene yet."))
	for e in list:
		var t: Dictionary = e["item"]
		var tid := str(t.get("id", ""))
		var g := SceneFigures.group(rec(), str(t.get("group_id", "")))
		var sub := str(g.get("name", "")) if not g.is_empty() else ""
		if bool(t.get("unknown", false)):
			sub = (sub + " · " if not sub.is_empty() else "") + I18n.t("type not set")
		if bool(t.get("hidden", false)):
			sub = (sub + " · " if not sub.is_empty() else "") + I18n.t("hidden")
		row(s5, "swords", str(t.get("name", "")), sub, [
			UI.button(I18n.t("Show##map"), "", func() -> void: show_item("token", tid), "Flat")], COL_ENEMY)


## The footer: what a click on the map places now ("Bandit ×3 → Bandits at the bank · Done").
func _ready_box() -> Control:
	var title := ""
	var sub := ""
	var btn_text := ""
	var act := Callable()
	match mode:
		"type":
			title = "%s ×%d → %s" % [type_name(), remaining, _target_name()]
			var nx := SceneFigures.next_names(ops().tokens(), base_name if not base_name.is_empty() else type_name(), 1)
			sub = I18n.tf("A click on the map places %s · ⇧ all in a row", [nx[0]])
			btn_text = I18n.t("Done")
			act = disarm
		"pack":
			var g := EnemyDB.get_group(pack_id)
			title = I18n.tf("%s (%d) → new group", [str(g.get("name", "")), (g.get("refs", []) as Array).size()])
			sub = I18n.t("A click on the map places all of them")
			btn_text = I18n.t("Cancel")
			act = disarm
		"unknown":
			title = "%s ×%d → %s" % [I18n.t("? figure"), remaining, _target_name()]
			sub = I18n.t("A click on the map places a ? figure · type later")
			btn_text = I18n.t("Done")
			act = disarm
		"entry":
			var e := SceneFigures.find_entry(rec(), entry_id)
			title = "%s ×%d" % [str(e.get("name", "")), remaining]
			sub = I18n.t("A click on the map places one that is not placed yet")
			btn_text = I18n.t("Done")
			act = disarm
		_:
			title = I18n.t("Nothing to place")
			sub = I18n.t("Choose a type or a group above")
			if not ref.is_empty():
				btn_text = I18n.tf("Place %s", [type_name()])
				act = func() -> void: arm("type")
	var dot := UI.icon_rect("circle", 10, COL_ENEMY if mode != "idle" else AppTheme.FAINT)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var t := UI.label(title, "")
	t.name = "ReadyTitle"
	t.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	t.clip_text = true
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	t.tooltip_text = title
	var s := UI.label(sub, "Small")
	s.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	s.add_theme_color_override("font_color", AppTheme.MUTED)
	s.clip_text = true
	s.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var col := UI.vbox([t, s], 0)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var parts: Array = [dot, col]
	if not btn_text.is_empty():
		var b := UI.button(btn_text, "", act, "" if mode != "idle" else "Primary")
		b.name = "ReadyButton"
		parts.append(b)
	var h := UI.hbox(parts, 8)
	h.name = "ReadyBox"
	return h
