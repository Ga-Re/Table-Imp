class_name CompEnemyUi
extends RefCounted
## The old bestiary's controls in the Compendium's Monster area (bestiary merge, December 2026): enemy groups (menu and
## "Manage groups …"), environment chips and the environment chooser of a compendium monster, the stat block of an own
## enemy, "Add to scene …". Static; the controls call `changed` after they wrote something.
##
##   groups_menu(owner, ref, changed) -> Button       check items per group, "New group …", "Manage groups …"
##   add_to_group(ref, name) -> Dictionary            new group with the enemy in it
##   manage_groups(owner, changed)                    rename / delete groups, random encounter with a group
##   chips(ref, rec) -> Control                       environments + groups of the enemy (null when it has none)
##   env_editor(ref, rec, changed) -> Control         environments of a compendium monster (kept in the workspace)
##   stat_block(ref, term) -> StatBlockD              an own enemy's stat block (layout D; term = TermLinker options)
##   add_to_scene(owner, ref)                         scene chooser (current campaign preselected), then one entry
##   loot_menu(owner, ref) -> Button                  the monster's loot table (LootTables): choose, none, edit tables


static func groups_menu(owner: Node, ref: String, changed: Callable) -> Button:
	var mb := EnemyRender.popup_button(I18n.t("Groups"), "users", I18n.t("Enemy groups are themes for the random encounter generator, e.g. “Goblin tribe”."))
	mb.name = "Groups"
	var pm: PopupMenu = mb.get_meta("popup")
	pm.hide_on_checkable_item_selection = false
	var gs := EnemyDB.groups()
	var mine := EnemyDB.groups_of(ref)
	for i in gs.size():
		pm.add_check_item(str(gs[i]["name"]), i)
		pm.set_item_checked(pm.item_count - 1, mine.has(str(gs[i]["id"])))
	if not gs.is_empty():
		pm.add_separator()
	pm.add_item(I18n.t("New group …"), 1000)
	if not gs.is_empty():
		pm.add_item(I18n.t("Manage groups …"), 1001)
	pm.id_pressed.connect(func(id: int) -> void:
		if id == 1000:
			UI.prompt(owner, I18n.t("New group"), I18n.t("Name of the group"), "", func(n: String) -> void:
				if not add_to_group(ref, n).is_empty() and changed.is_valid():
					changed.call())
		elif id == 1001:
			manage_groups(owner, changed)
		elif id >= 0 and id < gs.size():
			var idx := pm.get_item_index(id)
			var on := not pm.is_item_checked(idx)
			pm.set_item_checked(idx, on)
			EnemyDB.set_in_group(str(gs[id]["id"]), ref, on)
			if changed.is_valid():
				changed.call_deferred())
	return mb


## Creates the group `group_name` and puts the enemy `ref` into it. Returns the group ({} for an empty name).
static func add_to_group(ref: String, group_name: String) -> Dictionary:
	if group_name.strip_edges().is_empty():
		return {}
	var g := EnemyDB.create_group(group_name.strip_edges())
	if not g.is_empty():
		EnemyDB.set_in_group(str(g["id"]), ref, true)
	return g


static func manage_groups(owner: Node, changed: Callable) -> void:
	var box := UI.vbox([], 6)
	var holder := {"dlg": null}
	var tell := func() -> void:
		if changed.is_valid():
			changed.call()
	var fill := func(fill_ref: Callable) -> void:
		UI.clear(box)
		var gs := EnemyDB.groups()
		if gs.is_empty():
			box.add_child(UI.muted(I18n.t("No groups."), true))
		for g in gs:
			var gid := str(g["id"])
			var name := UI.line_edit(I18n.t("Name"), str(g["name"]))
			name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			name.text_submitted.connect(func(t: String) -> void:
				if not t.strip_edges().is_empty():
					EnemyDB.rename_group(gid, t.strip_edges())
					tell.call())
			name.focus_exited.connect(func() -> void:
				if not name.text.strip_edges().is_empty() and name.text.strip_edges() != str(g["name"]):
					EnemyDB.rename_group(gid, name.text.strip_edges())
					tell.call())
			var count := UI.muted(I18n.t("%d enemies") % (g["refs"] as Array).size())
			var roll := UI.icon_button("dices", I18n.t("Random encounter with this group"), func() -> void:
				var d: Variant = holder["dlg"]
				if d is Window and is_instance_valid(d):
					(d as Window).hide()
					(d as Window).queue_free()
				App.navigate("generators", {"section": "encounter", "group_id": gid, "campaign_id": CompEnemies.scene_campaign()}), 15)
			var del := UI.icon_button("trash-2", I18n.t("Delete group"), func() -> void:
				EnemyDB.delete_group(gid)
				tell.call()
				fill_ref.call(fill_ref), 15)
			box.add_child(UI.hbox([name, count, roll, del], 6))
	fill.call(fill)
	holder["dlg"] = UI.dialog(owner, I18n.t("Enemy groups"), UI.vbox([UI.muted(I18n.t("Deleting a group does not delete its enemies."), true), box], 10),
		Callable(), I18n.t("Close"), 420)


static func _chip(text: String, icon: String) -> Button:
	var b := UI.button(text, "", Callable(), "Chip")
	b.icon = UI.icon(icon, 13, AppTheme.MUTED)
	b.toggle_mode = false
	b.mouse_default_cursor_shape = Control.CURSOR_ARROW
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return b


## Environments and groups of an enemy as chips (null when it has none).
static func chips(ref: String, rec: Dictionary) -> Control:
	var fl := UI.flow([], 6)
	fl.name = "EnemyChips"
	for e: Variant in rec.get("envs", []):
		fl.add_child(_chip(EnemyDB.env_label(str(e)), "trees"))
	for gid in EnemyDB.groups_of(ref):
		fl.add_child(_chip(str(EnemyDB.get_group(gid).get("name", "")), "users"))
	if fl.get_child_count() == 0:
		fl.free()
		return null
	return fl


## Environments of a compendium monster (stored in the workspace: the compendium sources carry none).
static func env_editor(ref: String, rec: Dictionary, changed: Callable) -> Control:
	var envs: Array = (rec.get("envs", []) as Array).duplicate()
	var fl := UI.flow([], 6)
	for e: Array in EnemyDB.ENVIRONMENTS:
		var key: String = e[0]
		fl.add_child(UI.chip(I18n.t(str(e[1])), envs.has(key), func(on: bool) -> void:
			if on and not envs.has(key):
				envs.append(key)
			elif not on:
				envs.erase(key)
			EnemyDB.set_field(ref, "environments", envs.duplicate())
			if changed.is_valid():
				changed.call()))
	var hint := UI.muted(I18n.t("The compendium sources do not list environments. Choose them here for the random encounter generator; they are saved in your workspace."), true)
	var f := UI.fold(I18n.t("Environments"), UI.vbox([fl, hint], 6), not envs.is_empty())
	f.name = "Environments"
	return f


## The stat block (layout D) of an own enemy: dice links, term links; a package's attribution in its footer. null = gone.
static func stat_block(ref: String, term: Dictionary) -> StatBlockD:
	var doc := EnemyDB.creature_doc(ref)
	if doc.is_empty():
		return null
	var entry := StatBlockD.from_creature(doc)
	if Store.i(entry["data"].get("xp", 0)) <= 0 and not str(entry["data"].get("cr", "")).is_empty():
		entry["data"]["xp"] = EnemyDB.cr_xp(str(entry["data"]["cr"]))
	var envs := PackedStringArray()
	for e: Variant in doc.get("environments", []):
		envs.append(EnemyDB.env_label(str(e)))
	entry["data"]["habitat"] = ", ".join(envs)
	# copied from a compendium package: its attribution in the footer
	StatBlockD.set_attr(entry, Compendium.creature_attr(doc, Library.get_item(EnemyDB.ref_id(ref))))
	var o := TermLinker.statblock_opts(term)
	o["show_name"] = false
	var sb := StatBlockD.create(entry, {}, o)
	sb.name = "StatBlock"
	return sb


## "Add to scene …": scene chooser (the current campaign preselected), then one encounter entry of `ref`.
static func add_to_scene(owner: Node, ref: String) -> void:
	EncounterPanel.pick_scene(owner, {"campaign_id": CompEnemies.scene_campaign()}, func(scene: Dictionary) -> void:
		CompEnemies.add_to_scene_doc(ref, scene))


## "Loot": the loot table this monster drops from (radio items; "None" = the rules decide, else nothing drops).
static func loot_menu(_owner: Node, ref: String) -> Button:
	var mb := EnemyRender.popup_button(I18n.t("Loot"), "package", I18n.t("What this monster drops when the players loot it in Play"))
	mb.name = "Loot"
	var pm: PopupMenu = mb.get_meta("popup")
	var fill := func() -> void:
		pm.clear()
		var cur := LootTables.monster_table(ref)
		var tables := LootTables.list()
		pm.add_radio_check_item(I18n.t("No table of its own"), 0)
		pm.set_item_checked(0, cur.is_empty() or LootTables.get_table(cur).is_empty())
		for i in tables.size():
			pm.add_radio_check_item(str(tables[i]["name"]), i + 1)
			pm.set_item_checked(pm.item_count - 1, str(tables[i]["id"]) == cur)
		pm.add_separator()
		pm.add_item(I18n.t("Edit loot tables …"), 1000)
		var via := LootTables.table_for({"ref": ref})
		mb.text = I18n.t("Loot: %s") % LootTables.name_of(str(via["table"])) if not str(via["table"]).is_empty() else I18n.t("Loot")
		mb.tooltip_text = I18n.t("This table comes from a rule (creature type and challenge).") if str(via.get("via", "")) == "rule" \
			else I18n.t("What this monster drops when the players loot it in Play")
	fill.call()
	mb.pressed.connect(fill)
	pm.id_pressed.connect(func(id: int) -> void:
		if id == 1000:
			App.navigate("generators", {"tab": "loot", "table_id": LootTables.monster_table(ref)})
			return
		var tables := LootTables.list()
		LootTables.set_monster_table(ref, "" if id <= 0 or id > tables.size() else str(tables[id - 1]["id"]))
		fill.call())
	return mb
