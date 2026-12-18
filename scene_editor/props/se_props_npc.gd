class_name SePropsNpc
extends SePropsBase
## An NPC figure selected (preview SeAuswahlNsc, "Mira Fährfrau"): the NPC's wiki values apply everywhere, the rest only
## in this scene. Head (portrait, name, role, attitude + status chips, "Open wiki page ↗", "Show as card"), then
## IN THIS SCENE (group, visible at the start, attitude here, start position, behaviour), TOKEN (picture, size,
## rotation, sight, carried light, name for the players), STATS (stat block from the wiki, AC / HP, in combat),
## CONVERSATION (from the wiki: appearance, voice, NPC actions, secret – GM only, hidden until clicked), LINKED
## (triggers that mention it, linked notes), footer "Remove from the scene" / "Duplicate".



func npc() -> Dictionary:
	var nid := str(item().get("npc_id", ""))
	return NpcStore.get_npc(nid) if not nid.is_empty() else {}


static func att_color(a: String) -> Color:
	match a:
		"friendly":
			return AppTheme.SUCCESS
		"hostile":
			return AppTheme.DANGER
		"neutral":
			return AppTheme.INFO
	return AppTheme.FAINT


func build() -> void:
	var it := item()
	if it.is_empty():
		return
	var n := npc()
	_head(it, n)
	var f := form()
	add_child(f)
	# ---- in this scene
	fold(f, I18n.t("In this scene"), I18n.t("only this scene"))
	group_row(f)
	f.check(I18n.t("Visible at the start"), "__visible", I18n.t("Off: hidden until a trigger lets it appear"))
	var wiki_att := str(n.get("attitude", ""))
	f.option(I18n.t("Attitude here"), "__attitude", [
		[I18n.tf("As in the wiki (%s)", [NpcStore.attitude_label(wiki_att)]), ""],
		[NpcStore.attitude_label("friendly"), "friendly"], [NpcStore.attitude_label("neutral"), "neutral"], [NpcStore.attitude_label("hostile"), "hostile"],
	]).name = "AttitudeHere"
	var pos := UI.label(cell_text(), "")
	pos.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	custom(f, I18n.t("Start position"), pos, func() -> void: pos.text = cell_text())
	f.multiline(I18n.t("Behaviour"), "behavior", 54.0, I18n.t("e.g. stays at the jetty; flees when combat starts"))
	# ---- token
	fold(f, I18n.t("Token"), I18n.t("only this scene"))
	f.asset(I18n.t("Picture"), "asset_id", {"kind": "image", "category": ["token", "portrait"]}, I18n.t("Choose a token image"))
	f.spin(I18n.t("Size"), "size", 0.25, 12.0, 0.25, I18n.t(" cells"))
	f.slider(I18n.t("Rotation"), "rotation", 0.0, 359.0, 1.0)
	f.spin(I18n.t("Darkvision"), "vision.darkvision", 0.0, 500.0, 1.0, I18n.t(" cells"))
	EdForms.token_light(f)
	f.text(I18n.t("Name for the players"), "player_name", str(n.get("name", it.get("name", ""))))
	f.note(I18n.t("Players only see this until you reveal the name."))
	# ---- stats
	fold(f, I18n.t("Stats"), I18n.t("stat block from the wiki"))
	var sb: Dictionary = n.get("statblock", {}) if n.get("statblock") is Dictionary else {}
	var ref := str(sb.get("ref", ""))
	var sb_row := UI.hbox([], 6)
	var sb_name := UI.label(str(sb.get("name", "")) if not ref.is_empty() else I18n.t("none"), "")
	sb_name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	sb_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sb_row.add_child(sb_name)
	if not ref.is_empty():
		sb_row.add_child(UI.button(I18n.t("View"), "scroll", func() -> void: SePropsBase.show_stat_block(self, str(sb.get("name", "")), ref), "Flat"))
	custom(f, I18n.t("Stat block"), sb_row)
	f.spin_int(I18n.t("AC"), "ac", 0, 99)
	f.spin_int(I18n.t("HP"), "hp", 0, 9999)
	f.spin_int(I18n.t("Max. HP"), "hp_max", 0, 9999)
	f.option(I18n.t("In combat"), "disposition", [[I18n.t("Ally of the party"), "friendly"], [I18n.t("Neutral##attitude"), "neutral"], [I18n.t("Hostile##attitude"), "hostile"]])
	f.end_fold()
	_conversation(n)
	_linked(it, n)
	var dup := duplicate_button()
	dup.disabled = true
	dup.tooltip_text = I18n.t("Every NPC stands only once in a scene.")
	actions(self, [remove_button(), dup])


func _head(it: Dictionary, n: Dictionary) -> void:
	var pic := CampaignUi.thumb(str(n.get("portrait_asset", it.get("asset_id", ""))), 52, 52, "user")
	var name_l := UI.h3(str(n.get("name", it.get("name", ""))))
	name_l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name_l.clip_text = true
	var role := UI.label(NpcStore.summary(n) if not n.is_empty() else I18n.t("not linked to the wiki"), "Small")
	role.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	role.add_theme_color_override("font_color", AppTheme.MUTED)
	var chips := UI.hbox([], 4)
	if not n.is_empty():
		var att := str(it.get("attitude", "")) if not str(it.get("attitude", "")).is_empty() else str(n.get("attitude", ""))
		chips.add_child(EdScene.badge(NpcStore.attitude_label(att), att_color(att)))
		chips.add_child(EdScene.badge(NpcStore.status_label(str(n.get("status", "alive"))), AppTheme.MUTED))
	var col := UI.vbox([name_l, role, chips], 2)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var head := UI.hbox([pic, col], 10)
	head.name = "NpcHead"
	add_child(head)
	if n.is_empty():
		note(self, I18n.t("This figure is not linked to an NPC of the wiki – place NPCs with the tool NPC (N)."))
		return
	var nid := str(n.get("id", ""))
	var pid := str(n.get("page_id", ""))
	var wiki := UI.button(I18n.t("Open wiki page ↗"), "book", func() -> void:
		if not pid.is_empty():
			App.navigate("wiki", {"page_id": pid})
		else:
			App.navigate("people", {"tab": "npcs", "npc_id": nid}), "")
	wiki.name = "OpenWikiPage"
	var card := UI.button(I18n.t("Show as card"), "eye", func() -> void: AppLinks.show(self, AppLinks.href("npc", nid)), "Flat")
	card.name = "ShowAsCard"
	add_child(UI.flow([wiki, card], 6))


func _conversation(n: Dictionary) -> void:
	if n.is_empty():
		return
	var box := UI.vbox([], 6)
	var t := UI.label(I18n.t("Conversation").to_upper() + "   ·  " + I18n.t("from the wiki"), "Small")
	t.add_theme_color_override("font_color", AppTheme.MUTED)
	box.add_child(t)
	for pair: Array in [["appearance", "Appearance##npc"], ["voice", "Voice##npc"]]:
		var v := str(n.get(str(pair[0]), "")).strip_edges()
		if not v.is_empty():
			var l := UI.label("%s: %s" % [I18n.t(str(pair[1])), v], "Small")
			l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			box.add_child(l)
	var acts: Array = (n.get("actions", []) as Array) if n.get("actions") is Array else []
	if not acts.is_empty():
		box.add_child(UI.label(I18n.t("NPC actions"), "Muted"))
		for a: Variant in acts:
			if a is Dictionary:
				var al := UI.label("•  " + str((a as Dictionary).get("label", "")), "Small")
				al.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				al.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				box.add_child(al)
		note(box, I18n.t("In play they are buttons at the NPC."))
	var secret := str(n.get("secret", "")).strip_edges()
	if not secret.is_empty():
		var sl := UI.label(secret, "Small")
		sl.name = "Secret"
		sl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		sl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sl.visible = false
		var reveal := UI.button(I18n.t("Secret · GM only – click to show"), "eye-off", Callable(), "Flat")
		reveal.name = "ShowSecret"
		reveal.alignment = HORIZONTAL_ALIGNMENT_LEFT
		reveal.pressed.connect(func() -> void:
			sl.visible = not sl.visible
			reveal.text = I18n.t("Secret · GM only – click to hide") if sl.visible else I18n.t("Secret · GM only – click to show")
			reveal.icon = UI.icon("eye" if sl.visible else "eye-off", 16))
		box.add_child(reveal)
		box.add_child(sl)
	if box.get_child_count() > 1:
		box.name = "Conversation"
		add_child(box)


## Triggers whose read-aloud text names the NPC or that let its group appear; the NPC's linked notes.
func _linked(it: Dictionary, n: Dictionary) -> void:
	var rows: Array = []
	var nm := str(n.get("name", it.get("name", ""))).strip_edges()
	var gid := str(it.get("group_id", ""))
	for t: Variant in ed.record().get("triggers", []):
		if not (t is Dictionary):
			continue
		var why := ""
		for fx: Variant in (t as Dictionary).get("then", []):
			if not (fx is Dictionary):
				continue
			if str((fx as Dictionary).get("type", "")) == "read_aloud" and not nm.is_empty() and str((fx as Dictionary).get("text", "")).contains(nm):
				why = I18n.t("names it in the read-aloud text")
			elif str((fx as Dictionary).get("type", "")) == "group_appears" and not gid.is_empty() and str((fx as Dictionary).get("group_id", "")) == gid:
				why = I18n.t("lets its group appear")
		if not why.is_empty():
			rows.append([I18n.tf("Trigger “%s”", [str((t as Dictionary).get("name", ""))]), why, "zap", func() -> void: ed.set_tool("flow")])
	for nid: Variant in n.get("note_ids", []) if n.get("note_ids") is Array else []:
		var note_d := Notes.get_note(str(nid))
		if not note_d.is_empty():
			var note_id := str(nid)
			rows.append([I18n.tf("Note “%s”", [str(note_d.get("title", ""))]), I18n.t("linked note of the wiki page"), "notebook-pen", func() -> void: App.navigate("notes", {"note_id": note_id})])
	if rows.is_empty():
		return
	var box := UI.vbox([], 4)
	box.name = "Linked"
	var t2 := UI.label(I18n.t("Linked").to_upper() + "   ·  %d" % rows.size(), "Small")
	t2.add_theme_color_override("font_color", AppTheme.MUTED)
	box.add_child(t2)
	for r: Array in rows:
		var l := UI.label(str(r[0]), "")
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.clip_text = true
		var s := UI.label(str(r[1]), "Small")
		s.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		s.add_theme_color_override("font_color", AppTheme.MUTED)
		var col := UI.vbox([l, s], 0)
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(UI.hbox([UI.icon_rect(str(r[2]), 14, AppTheme.MUTED), col, UI.button(I18n.t("Open"), "", r[3], "Flat")], 8))
	add_child(box)
