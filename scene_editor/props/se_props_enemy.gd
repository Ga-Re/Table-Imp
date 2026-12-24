class_name SePropsEnemy
extends SePropsBase
## An enemy figure selected (or a "?" figure whose type comes later): TYPE (stat block from the bestiary, "View stat
## block", "Set type …" / "Change type …"), IN THIS SCENE (name, name for the players, group, visible at the start, roll
## HP at the first start), STATS (HP, max. HP, AC), TOKEN (picture, size, rotation, disposition), footer.


func build() -> void:
	var it := item()
	if it.is_empty():
		return
	var unknown := bool(it.get("unknown", false))
	var ref := SePropsBase.token_ref(it)
	var rec := EnemyDB.record(ref) if not ref.is_empty() else {}
	# ---- type
	var type_box := UI.vbox([], 6)
	type_box.name = "EnemyType"
	var tl := UI.label(I18n.t("Type").to_upper(), "Small")
	tl.add_theme_color_override("font_color", AppTheme.MUTED)
	type_box.add_child(tl)
	var line := ""
	if unknown or ref.is_empty():
		line = I18n.t("? figure – its type is not set yet. Until then it does not count for the challenge.")
	else:
		line = "%s · %s %s · %s" % [str(rec.get("name", it.get("name", ""))), I18n.t("CR"), str(rec.get("cr", "?")),
			str(rec.get("source_name", "")) if str(rec.get("src", "")) == "compendium" else I18n.t("My enemies")]
	var ll := UI.label(line, "")
	ll.name = "TypeLine"
	ll.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	ll.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	type_box.add_child(ll)
	var btns: Array = []
	var set_type := UI.button(I18n.t("Set type …") if (unknown or ref.is_empty()) else I18n.t("Change type …"), "swords", func() -> void: choose_type(), "Primary" if unknown else "")
	set_type.name = "SetType"
	btns.append(set_type)
	if not ref.is_empty():
		var nm := str(rec.get("name", it.get("name", "")))
		btns.append(UI.button(I18n.t("View stat block"), "scroll", func() -> void: SePropsBase.show_stat_block(self, nm, ref), "Flat"))
	type_box.add_child(UI.flow(btns, 6))
	add_child(type_box)
	var f := form()
	add_child(f)
	fold(f, I18n.t("In this scene"), I18n.t("only this scene"))
	f.text(I18n.t("Name"), "name")
	f.text(I18n.t("Name for the players"), "player_name", I18n.t("as its name"))
	group_row(f)
	f.check(I18n.t("Visible at the start"), "__visible", I18n.t("Off: hidden until a trigger lets it appear"))
	f.check(I18n.t("Roll hit points at the first start"), "hp_roll")
	fold(f, I18n.t("Stats"))
	f.spin_int(I18n.t("HP"), "hp", 0, 9999)
	f.spin_int(I18n.t("Max. HP"), "hp_max", 0, 9999)
	f.spin_int(I18n.t("AC"), "ac", 0, 99)
	fold(f, I18n.t("Loot"), I18n.t("only this scene"), false)
	var loot_items: Array = [[I18n.t("Like its type"), ""], [I18n.t("Nothing"), LootTables.NONE]]
	for lt: Dictionary in LootTables.list():
		loot_items.append([str(lt["name"]), str(lt["id"])])
	var lo := f.option(I18n.t("Drops"), "loot_table", loot_items)
	lo.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	lo.tooltip_text = I18n.t("What this figure drops when it is looted in Play. “Like its type”: the monster's table or a rule; without one it drops nothing.")
	fold(f, I18n.t("Token"), "", false)
	picture_rows(f, I18n.t("Use the type's picture"))   # token art (A3): own picture + back to the source's
	f.spin(I18n.t("Size"), "size", 0.25, 12.0, 0.25, I18n.t(" cells"))
	f.slider(I18n.t("Rotation"), "rotation", 0.0, 359.0, 1.0)
	f.option(I18n.t("Disposition"), "disposition", EdOps.tr_items(EdForms.DISPOSITIONS))
	f.end_fold()
	actions(self, [duplicate_button(), remove_button()])


## "Set type …": the scene editor's bestiary (search, filters, stat line — SeBestiary); the figure takes the chosen
## type (one undo step, its encounter entry follows).
func choose_type() -> void:
	SeBestiary.pick_dialog(self, I18n.t("Set type …"), func(ref: String) -> void: set_type(ref), {"ref": SePropsBase.token_ref(item())})


## Give the figure the bestiary type `ref` ("lib:<id>" | "cmp:<id>"). One undo step (with the encounter entry of its
## group and type). Returns false when unknown.
func set_type(ref: String) -> bool:
	var probe := item().duplicate(true)
	if not SePropsBase.apply_type(probe, ref):
		App.toast(I18n.t("This enemy was not found in the bestiary."), "warning")
		return false
	if ed.figures != null:
		ed.figures.set_type(id, ref)
	else:
		ed.edit(I18n.t("Set type"), [{"kind": kind, "id": id}], func(d: Dictionary) -> void: SePropsBase.apply_type(d, ref))
	ed.focus_inspector()
	return true
