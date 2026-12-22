class_name LibCreatureEditor
extends RefCounted
## Dialog with the full stat block form of a library creature (Model.creature()).
##
##   LibCreatureEditor.open(self, item_id)                      # edit an existing creature item
##   LibCreatureEditor.open(self, item_id, func(id): ...)       # callback after saving

## Label tables: [English source label, stored value] / [key, English label]; translated at display.
const SIZES := [["Tiny##creature size", "Tiny"], ["Small##creature size", "Small"], ["Medium##creature size", "Medium"], ["Large##creature size", "Large"], ["Huge##creature size", "Huge"], ["Gargantuan##creature size", "Gargantuan"]]
const SIZE_CELLS := {"Tiny": 0.5, "Small": 1.0, "Medium": 1.0, "Large": 2.0, "Huge": 3.0, "Gargantuan": 4.0}
const ABILITIES := [["str", "STR##ability"], ["dex", "DEX"], ["con", "CON"], ["int", "INT"], ["wis", "WIS"], ["cha", "CHA"]]
const ACTION_KINDS := [["Action", "action"], ["Bonus action", "bonus"], ["Reaction", "reaction"], ["Legendary", "legendary"]]
## Environment keys (same keys as the Enemies module, enemies/enemy_db.gd ENVIRONMENTS) + English label.
const ENVIRONMENTS := [
	["arctic", "Arctic##environment"], ["coastal", "Coastal##environment"], ["desert", "Desert##environment"],
	["dungeon", "Dungeon##environment"], ["forest", "Forest##environment"], ["grassland", "Grassland##environment"],
	["hill", "Hill##environment"], ["mountain", "Mountain##environment"], ["planar", "Planar##environment"],
	["swamp", "Swamp##environment"], ["underdark", "Underdark##environment"], ["underwater", "Underwater##environment"],
	["urban", "Urban##environment"],
]
const CR_XP := {
	"0": 10, "1/8": 25, "1/4": 50, "1/2": 100, "1": 200, "2": 450, "3": 700, "4": 1100, "5": 1800, "6": 2300,
	"7": 2900, "8": 3900, "9": 5000, "10": 5900, "11": 7200, "12": 8400, "13": 10000, "14": 11500, "15": 13000,
	"16": 15000, "17": 18000, "18": 20000, "19": 22000, "20": 25000, "21": 33000, "22": 41000, "23": 50000,
	"24": 62000, "25": 75000, "26": 90000, "27": 105000, "28": 120000, "29": 135000, "30": 155000,
}


static func size_label(size: String) -> String:
	for s in SIZES:
		if s[1] == size:
			return I18n.t(str(s[0]))
	return size


## [[translated label, value], …] for UI.option()
static func _translated(pairs: Array) -> Array:
	var out: Array = []
	for p: Array in pairs:
		out.append([I18n.t(str(p[0])), p[1]])
	return out


static func modifier(score: int) -> String:
	var m := int(floor((score - 10) / 2.0))
	return ("+%d" % m) if m >= 0 else str(m)


static func open(owner: Node, item_id: String, on_saved: Callable = Callable()) -> void:
	var item := Library.get_item(item_id)
	if item.is_empty() or str(item["kind"]) != "creature":
		return
	var doc := Library.load_doc(item_id)
	if doc.is_empty():
		doc = Model.creature(str(item["name"]))
	var f := {}                         # field name -> control
	var form := UI.vbox([], 10)

	# ---- head
	f["name"] = UI.line_edit(I18n.t("Name"), str(doc["name"]))
	form.add_child(UI.form_row(I18n.t("Name"), f["name"]))
	f["size"] = UI.option(_translated(SIZES), str(doc["size"]))
	f["type"] = UI.line_edit(I18n.t("e.g. humanoid (goblinoid)"), str(doc["type"]))
	f["alignment"] = UI.line_edit(I18n.t("e.g. neutral evil"), str(doc["alignment"]))
	form.add_child(UI.form_row(I18n.t("Size / type"), UI.hbox([f["size"], f["type"]])))
	form.add_child(UI.form_row(I18n.t("Alignment##creature"), f["alignment"]))

	f["cr"] = UI.line_edit("1/4", str(doc["cr"]))
	f["cr"].custom_minimum_size.x = UI.s(70)
	f["cr"].size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	f["xp"] = UI.spin(0, 1000000, 1, Store.f(doc["xp"]), Callable(), " " + I18n.t("XP"))
	f["cr"].text_changed.connect(func(t: String) -> void:
		if CR_XP.has(t.strip_edges()):
			(f["xp"] as SpinBox).value = CR_XP[t.strip_edges()])
	form.add_child(UI.form_row(I18n.t("Challenge"), UI.hbox([f["cr"], f["xp"], UI.spacer()])))

	# environments (random encounters / bestiary filter)
	var envs: Array = doc.get("environments", []) if doc.get("environments") is Array else []
	var env_flow := HFlowContainer.new()
	env_flow.add_theme_constant_override("h_separation", UI.s(10))
	var env_boxes := {}
	for e: Array in ENVIRONMENTS:
		var cb := CheckBox.new()
		cb.text = I18n.t(str(e[1]))
		cb.button_pressed = envs.has(e[0])
		env_boxes[e[0]] = cb
		env_flow.add_child(cb)
	var extra_envs: Array = []           # unknown keys (other tools) are kept as they are
	for e in envs:
		if not env_boxes.has(str(e)):
			extra_envs.append(str(e))
	form.add_child(UI.form_row(I18n.t("Environments"), env_flow))

	f["ac"] = UI.spin(0, 40, 1, Store.f(doc["ac"]))
	f["hp"] = UI.spin(0, 9999, 1, Store.f(doc["hp"]))
	f["hit_dice"] = UI.line_edit(I18n.t("Hit dice, e.g. 2d6"), str(doc["hit_dice"]))
	form.add_child(UI.form_row(I18n.t("AC / HP"), UI.hbox([f["ac"], f["hp"], f["hit_dice"]])))
	f["speed"] = UI.line_edit("30 ft.", str(doc["speed"]))
	f["init_bonus"] = UI.spin(-10, 30, 1, Store.f(doc["init_bonus"]))
	f["init_bonus"].prefix = I18n.t("Init##initiative")
	form.add_child(UI.form_row(I18n.t("Speed##movement"), UI.hbox([f["speed"], f["init_bonus"]])))

	# ---- abilities
	var ab_grid := UI.grid(6)
	var abilities: Dictionary = doc["abilities"] if doc["abilities"] is Dictionary else {}
	for a in ABILITIES:
		var mod := UI.muted(modifier(Store.i(abilities.get(a[0], 10), 10)))
		mod.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var sp := UI.spin(1, 30, 1, Store.f(abilities.get(a[0], 10), 10.0), func(v: float) -> void: mod.text = modifier(int(v)))
		sp.custom_minimum_size.x = UI.s(72)
		f["ab_" + str(a[0])] = sp
		var head := UI.label(I18n.t(str(a[1])), "Small")
		head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		ab_grid.add_child(UI.vbox([head, sp, mod], 2))
	form.add_child(UI.section(I18n.t("Ability scores"), ab_grid))

	# ---- text properties
	var props := UI.vbox([], 6)
	for p in [["saves", I18n.t("Saving throws"), I18n.t("DEX +4, WIS +2")], ["skills", I18n.t("Skills"), I18n.t("Stealth +6")],
			["senses", I18n.t("Senses"), I18n.t("Darkvision 60 ft., passive Perception 9")], ["languages", I18n.t("Languages"), I18n.t("Common, Goblin")],
			["resistances", I18n.t("Resistances"), ""], ["immunities", I18n.t("Immunities"), ""], ["vulnerabilities", I18n.t("Vulnerabilities"), ""],
			["condition_immunities", I18n.t("Condition immunities"), ""]]:
		f[p[0]] = UI.line_edit(str(p[2]), str(doc[p[0]]))
		props.add_child(UI.form_row(str(p[1]), f[p[0]], 150))
	f["darkvision"] = UI.spin(0, 60, 1, Store.f(doc["darkvision"]), Callable(), " " + I18n.t("cells"))
	f["darkvision"].tooltip_text = I18n.t("Darkvision range in cells (60 ft. = 12 cells). Used for vision and fog on the map.")
	props.add_child(UI.form_row(I18n.t("Darkvision (map)"), UI.hbox([f["darkvision"], UI.spacer()]), 150))
	form.add_child(UI.section(I18n.t("Properties"), props))

	# ---- traits / actions
	var traits_box := UI.vbox([], 8)
	var trait_list: Variant = doc["traits"]
	if trait_list is Array:
		for t in trait_list:
			if t is Dictionary:
				traits_box.add_child(_entry_row(t, false))
	var add_trait := UI.button(I18n.t("Add trait"), "plus", func() -> void: traits_box.add_child(_entry_row({}, false)))
	add_trait.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	form.add_child(UI.section(I18n.t("Traits"), UI.vbox([traits_box, add_trait], 8)))

	var actions_box := UI.vbox([], 8)
	var action_list: Variant = doc["actions"]
	if action_list is Array:
		for a in action_list:
			if a is Dictionary:
				actions_box.add_child(_entry_row(a, true))
	var add_action := UI.button(I18n.t("Add action"), "plus", func() -> void: actions_box.add_child(_entry_row({"kind": "action"}, true)))
	add_action.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	form.add_child(UI.section(I18n.t("Actions"), UI.vbox([actions_box, add_action], 8)))

	# ---- token
	var token := {"id": str(doc["token_asset"])}
	var token_rect := TextureRect.new()
	token_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	token_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	token_rect.custom_minimum_size = UI.sv(56, 56)
	var token_name := UI.muted(I18n.t("No token image (colored disc with initials)"))
	var show_token := func() -> void:
		var tid := str(token["id"])
		var titem := Library.get_item(tid)
		if titem.is_empty():
			token_rect.texture = UI.icon("skull", 40, AppTheme.FAINT)
			token_name.text = I18n.t("No token image (colored disc with initials)")
		else:
			token_name.text = str(titem["name"])
			Library.request_thumbnail(tid, func(tex: Texture2D) -> void:
				if is_instance_valid(token_rect) and str(token["id"]) == tid and tex != null:
					token_rect.texture = tex, 128)
	show_token.call()
	var token_filter := {"kind": "image", "category": ["token", "portrait", "object", "other"]}
	var token_chosen := func(it: Dictionary) -> void:
		token["id"] = str(it["id"])
		if is_instance_valid(token_name):
			show_token.call()
	var pick_btn := UI.button(I18n.t("Choose token …"), "image", func() -> void:
		AssetPicker.pick(form, token_filter, token_chosen, I18n.t("Choose token image")))
	var clear_btn := UI.icon_button("x", I18n.t("Remove token image"), func() -> void:
		token["id"] = ""
		show_token.call())
	f["token_size"] = UI.spin(0.25, 8, 0.25, Store.f(doc["token_size"], 1.0), Callable(), " " + I18n.t("cells"))
	(f["size"] as OptionButton).item_selected.connect(func(_i: int) -> void:
		(f["token_size"] as SpinBox).value = float(SIZE_CELLS.get(str(UI.option_value(f["size"])), 1.0)))
	form.add_child(UI.section(I18n.t("Token"), UI.vbox([
		AssetPicker.drop_on(UI.hbox([token_rect, UI.vbox([token_name, UI.hbox([pick_btn, clear_btn])], 4)], 10), token_filter, token_chosen),
		UI.form_row(I18n.t("Token size"), UI.hbox([f["token_size"], UI.spacer()])),
	], 8)))

	# ---- portrait
	var portrait := {"id": str(doc.get("portrait_asset", ""))}
	form.add_child(UI.section(I18n.t("Portrait"), _asset_row(form, portrait, I18n.t("No portrait (the token image is used)"),
		I18n.t("Choose portrait …"), I18n.t("Choose portrait image"), I18n.t("Remove portrait"),
		{"kind": ["image", "handout"], "category": ["portrait", "token", "object", "other"]})))

	f["legendary_intro"] = UI.text_edit(str(doc.get("legendary_intro", "")), I18n.t("e.g. The dragon can take 3 legendary actions …"), 50)
	form.add_child(UI.form_row(I18n.t("Legendary actions intro"), f["legendary_intro"]))

	f["notes"] = UI.text_edit(str(doc["notes"]), I18n.t("Tactics, loot, background …"), 90)
	form.add_child(UI.section(I18n.t("Notes"), f["notes"]))

	# ---- source (stat block origin)
	var item_source: Dictionary = item["source"] if item["source"] is Dictionary else {}
	f["page_url"] = UI.line_edit("https://…", str(item_source.get("page_url", "")))
	f["page_url"].tooltip_text = I18n.t("Web page of the stat block (only http / https links can be opened).")
	f["source_book"] = UI.line_edit(I18n.t("e.g. Monster Manual p. 166"), str(item_source.get("attribution", "")))
	var copy_md := UI.button(I18n.t("Copy stat block as Markdown"), "copy", func() -> void:
		DisplayServer.clipboard_set(statblock_markdown(doc))
		App.toast(I18n.t("Stat block copied as Markdown.")))
	copy_md.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	form.add_child(UI.section(I18n.t("Source##stat block"), UI.vbox([
		UI.form_row(I18n.t("Web link##stat block"), f["page_url"]),
		UI.form_row(I18n.t("Book / page"), f["source_book"]),
		copy_md,
	], 6)))

	var scroll := UI.scroll(UI.margin(form, 4, 4, 4))
	scroll.custom_minimum_size = UI.sv(700, 560)

	var save := func() -> void:
		var name := str((f["name"] as LineEdit).text).strip_edges()
		if name.is_empty():
			name = str(item["name"])
		doc["name"] = name
		doc["size"] = str(UI.option_value(f["size"]))
		for k in ["type", "alignment", "cr", "hit_dice", "speed", "saves", "skills", "senses", "languages", "resistances", "immunities", "vulnerabilities", "condition_immunities"]:
			doc[k] = str((f[k] as LineEdit).text).strip_edges()
		for k in ["xp", "ac", "hp", "init_bonus"]:
			doc[k] = int((f[k] as SpinBox).value)
		doc["darkvision"] = (f["darkvision"] as SpinBox).value
		doc["token_size"] = (f["token_size"] as SpinBox).value
		var ab := {}
		for a in ABILITIES:
			ab[a[0]] = int((f["ab_" + str(a[0])] as SpinBox).value)
		doc["abilities"] = ab
		doc["traits"] = _collect(traits_box, false)
		doc["actions"] = _collect(actions_box, true)
		doc["notes"] = (f["notes"] as TextEdit).text
		doc["token_asset"] = str(token["id"])
		doc["portrait_asset"] = str(portrait["id"])
		doc["legendary_intro"] = str((f["legendary_intro"] as TextEdit).text).strip_edges()
		var env_out: Array = []
		for e: Array in ENVIRONMENTS:
			if (env_boxes[e[0]] as CheckBox).button_pressed:
				env_out.append(e[0])
		env_out.append_array(extra_envs)
		doc["environments"] = env_out
		var saved := Library.save_doc(item_id, doc)     # a failed write is shown and tried again by the app
		var live := Library.get_item(item_id)
		if live.is_empty():
			App.toast(I18n.t("The library entry is gone."), "warning")
		if not live.is_empty():
			var touched := false
			if str(live["name"]) != name:
				live["name"] = name
				touched = true
			var src: Dictionary = live["source"]
			for pair in [["page_url", str((f["page_url"] as LineEdit).text).strip_edges()], ["attribution", str((f["source_book"] as LineEdit).text).strip_edges()]]:
				if str(src.get(pair[0], "")) != pair[1]:
					if str(pair[1]).is_empty():
						src.erase(pair[0])
					else:
						src[pair[0]] = pair[1]
					touched = true
			if touched:
				Library.save_item(live)
		if saved and on_saved.is_valid():
			on_saved.call(item_id)
	UI.dialog(owner, I18n.t("Edit creature"), scroll, save, I18n.t("Save"), 740, 640)
	(f["name"] as LineEdit).grab_focus.call_deferred()


## Thumbnail + name + choose / remove buttons for one library image reference (holder.id).
static func _asset_row(owner: Control, holder: Dictionary, empty_text: String, pick_text: String, pick_title: String, remove_text: String, filter: Dictionary) -> Control:
	var rect := TextureRect.new()
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.custom_minimum_size = UI.sv(56, 56)
	var name_lbl := UI.muted(empty_text)
	name_lbl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var show := func() -> void:
		var aid := str(holder["id"])
		var a := Library.get_item(aid)
		if a.is_empty():
			rect.texture = UI.icon("image", 40, AppTheme.FAINT)
			name_lbl.text = empty_text
		else:
			name_lbl.text = str(a["name"])
			Library.request_thumbnail(aid, func(tex: Texture2D) -> void:
				if is_instance_valid(rect) and str(holder["id"]) == aid and tex != null:
					rect.texture = tex, 128)
	show.call()
	var chosen := func(it: Dictionary) -> void:
		holder["id"] = str(it["id"])
		if is_instance_valid(rect):
			show.call()
	var pick := UI.button(pick_text, "image", func() -> void: AssetPicker.pick(owner, filter, chosen, pick_title))
	var clear := UI.icon_button("x", remove_text, func() -> void:
		holder["id"] = ""
		show.call())
	return AssetPicker.drop_on(UI.hbox([rect, UI.vbox([name_lbl, UI.hbox([pick, clear])], 4)], 10), filter, chosen)


## Full stat block as Markdown (for notes, handouts, the clipboard). English structure words are
## translated with I18n.t; user text is copied as is.
static func statblock_markdown(doc: Dictionary) -> String:
	var lines := PackedStringArray()
	lines.append("## " + str(doc.get("name", "")))
	var head := size_label(str(doc.get("size", "")))
	if not str(doc.get("type", "")).is_empty():
		head += " " + str(doc["type"])
	if not str(doc.get("alignment", "")).is_empty():
		head += ", " + str(doc["alignment"])
	lines.append("*" + head.strip_edges() + "*")
	lines.append("")
	var hp := str(Store.i(doc.get("hp", 0)))
	if not str(doc.get("hit_dice", "")).is_empty():
		hp += " (%s)" % str(doc["hit_dice"])
	lines.append("- **%s** %d" % [I18n.t("Armor Class"), Store.i(doc.get("ac", 10))])
	lines.append("- **%s** %s" % [I18n.t("Hit Points"), hp])
	lines.append("- **%s** %s" % [I18n.t("Speed##movement"), str(doc.get("speed", ""))])
	lines.append("")
	var ab: Dictionary = doc.get("abilities", {}) if doc.get("abilities") is Dictionary else {}
	var heads := PackedStringArray()
	var vals := PackedStringArray()
	for a in ABILITIES:
		var v := Store.i(ab.get(a[0], 10), 10)
		heads.append(I18n.t(str(a[1])))
		vals.append("%d (%s)" % [v, modifier(v)])
	lines.append("| " + " | ".join(heads) + " |")
	lines.append("|" + "---|".repeat(heads.size()))
	lines.append("| " + " | ".join(vals) + " |")
	lines.append("")
	for p in [["saves", "Saving throws"], ["skills", "Skills"], ["resistances", "Resistances"], ["immunities", "Immunities"],
			["vulnerabilities", "Vulnerabilities"], ["condition_immunities", "Condition immunities"], ["senses", "Senses"], ["languages", "Languages"]]:
		var v := str(doc.get(p[0], "")).strip_edges()
		if not v.is_empty():
			lines.append("- **%s** %s" % [I18n.t(str(p[1])), v])
	var xp := Library.creature_xp(doc)
	lines.append("- **%s** %s%s" % [I18n.t("Challenge"), str(doc.get("cr", "–")), (" (%d XP)" % xp) if xp > 0 else ""])
	var traits: Array = doc.get("traits", []) if doc.get("traits") is Array else []
	if not traits.is_empty():
		lines.append("")
		for t in traits:
			if t is Dictionary:
				lines.append("***%s.*** %s" % [str(t.get("name", "")), str(t.get("desc", ""))])
				lines.append("")
	var actions: Array = doc.get("actions", []) if doc.get("actions") is Array else []
	for kind: Array in ACTION_KINDS:
		var block: Array = []
		for a in actions:
			if a is Dictionary and str(a.get("kind", "action")) == kind[1]:
				block.append(a)
		if block.is_empty():
			continue
		lines.append("### " + I18n.t(str(_ACTION_HEADS.get(kind[1], kind[0]))))
		if kind[1] == "legendary" and not str(doc.get("legendary_intro", "")).is_empty():
			lines.append(str(doc["legendary_intro"]))
			lines.append("")
		for a: Dictionary in block:
			lines.append("***%s.*** %s" % [str(a.get("name", "")), str(a.get("desc", ""))])
			lines.append("")
	return "\n".join(lines).strip_edges() + "\n"


const _ACTION_HEADS := {"action": "Actions", "bonus": "Bonus actions", "reaction": "Reactions", "legendary": "Legendary actions"}


static func _entry_row(entry: Dictionary, with_kind: bool) -> Control:
	var name := UI.line_edit(I18n.t("Name"), str(entry.get("name", "")))
	var desc := UI.text_edit(str(entry.get("desc", "")), I18n.t("Description"), 58)
	var row := UI.vbox([], 4)
	var head := UI.hbox([name], 6)
	if with_kind:
		var kind := UI.option(_translated(ACTION_KINDS), str(entry.get("kind", "action")))
		head.add_child(kind)
		row.set_meta("kind", kind)
	head.add_child(UI.icon_button("trash-2", I18n.t("Remove"), func() -> void:
		row.get_parent().remove_child(row)
		row.queue_free()))
	row.add_child(head)
	row.add_child(desc)
	row.set_meta("name", name)
	row.set_meta("desc", desc)
	return row


static func _collect(box: Control, with_kind: bool) -> Array:
	var out: Array = []
	for row in box.get_children():
		if not row.has_meta("name"):
			continue
		var name := str((row.get_meta("name") as LineEdit).text).strip_edges()
		var desc := str((row.get_meta("desc") as TextEdit).text).strip_edges()
		if name.is_empty() and desc.is_empty():
			continue
		var e := {"name": name, "desc": desc}
		if with_kind:
			e["kind"] = str(UI.option_value(row.get_meta("kind")))
		out.append(e)
	return out


## Short stat block lines for previews.
static func summary(doc: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var head := size_label(str(doc.get("size", "")))
	if not str(doc.get("type", "")).is_empty():
		head += " " + str(doc["type"])
	if not str(doc.get("alignment", "")).is_empty():
		head += ", " + str(doc["alignment"])
	out.append(head.strip_edges())
	var line := I18n.t("AC %d · HP %d") % [Store.i(doc.get("ac", 0)), Store.i(doc.get("hp", 0))]
	if not str(doc.get("hit_dice", "")).is_empty():
		line += " (%s)" % str(doc["hit_dice"])
	line += " · " + str(doc.get("speed", ""))
	out.append(line)
	if Store.i(doc.get("xp", 0)) > 0:
		out.append(I18n.t("CR %s (%d XP)") % [str(doc.get("cr", "–")), Store.i(doc["xp"])])
	else:
		out.append(I18n.t("CR %s") % str(doc.get("cr", "–")))
	var ab: Variant = doc.get("abilities", {})
	if ab is Dictionary:
		var parts := PackedStringArray()
		for a in ABILITIES:
			var v := Store.i((ab as Dictionary).get(a[0], 10), 10)
			parts.append("%s %d (%s)" % [I18n.t(str(a[1])), v, modifier(v)])
		out.append("  ".join(parts))
	return out
