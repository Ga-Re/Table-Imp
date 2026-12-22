class_name NpcActions
extends RefCounted
## What an NPC can do when the party talks to them, prepared on the NPC's page and started with one click in the NPC's
## window (AppLinks) or in the action menu of their token in Play. Every action is written to the session log.
##
## npc.actions: [{id, kind, label, used, …}] with, per kind:
##   place    place ("<campaign id>/<place id>"), status ("known" | "rumour"), lift (veil around it)
##   handout  asset_id (picture) or note_id
##   give     items (text, one per line), gold (gp) – the GM picks the character who gets it
##   scene    scene_id
##   quest    title, text – a quest note and a log entry

## [kind, icon, English label of the menu, English default label of the action]
const KINDS := [["place", "map-pin", "Show a place on the world map", "Shows the way to %s"], ["handout", "image", "Show a handout", "Shows %s"],
	["give", "package", "Give items or gold", "Gives something"], ["scene", "film", "Start a scene", "%s"], ["quest", "flag", "Give a quest", "Quest: %s"]]


static func of(npc: Dictionary) -> Array:
	var list: Variant = npc.get("actions", [])
	return (list as Array).filter(func(a: Variant) -> bool: return a is Dictionary and not str((a as Dictionary).get("kind", "")).is_empty()) if list is Array else []


static func icon(kind: String) -> String:
	for k: Array in KINDS:
		if str(k[0]) == kind:
			return str(k[1])
	return "zap"


static func blank(kind: String) -> Dictionary:
	return {"id": Store.new_id(), "kind": kind, "label": "", "used": 0, "place": "", "status": "known", "lift": true, "asset_id": "", "note_id": "",
		"items": "", "gold": 0.0, "scene_id": "", "title": "", "text": ""}


static func label(a: Dictionary) -> String:
	if not str(a.get("label", "")).strip_edges().is_empty():
		return str(a["label"])
	var what := ""
	match str(a["kind"]):
		"place":
			what = str(Atlas.get_place(str(a["place"]).get_slice("/", 0), str(a["place"]).get_slice("/", 1)).get("name", "?"))
		"handout":
			what = str(Library.get_item(str(a["asset_id"])).get("name", "")) if not str(a["asset_id"]).is_empty() else str(Notes.get_note(str(a["note_id"])).get("title", "?"))
		"scene":
			what = str(Campaigns.find_scene(str(a["scene_id"])).get("title", "?"))
		"quest":
			what = str(a["title"])
		"give":
			what = gift_text(a, AppLinks.context_campaign())
			if not what.is_empty():
				return I18n.t("Gives %s") % what
	for k: Array in KINDS:
		if str(k[0]) == str(a["kind"]):
			return I18n.t(str(k[3])) % what if str(k[3]).contains("%s") else I18n.t(str(k[3]))
	return what


## Campaign an action works in: a place knows it; else the running game's, else the NPC's first one.
static func campaign_of(npc: Dictionary, a: Dictionary = {}) -> String:
	if str(a.get("kind", "")) == "place":
		return str(a["place"]).get_slice("/", 0)
	if Play.is_running():
		return str(Play.active_scene().get("campaign_id", ""))
	var camps: Array = npc.get("campaign_ids", [])
	return str(camps[0]) if not camps.is_empty() else AppLinks.context_campaign()

# ================================================================ doing it

## Run an action of an NPC. The give action asks who gets it (owner: for that dialog).
static func run(owner: Node, npc_id: String, action_id: String) -> void:
	var npc := NpcStore.get_npc(npc_id)
	var a := {}
	for x: Dictionary in of(npc):
		if str(x["id"]) == action_id:
			a = x
	if a.is_empty():
		return
	var who := "[%s](%s)" % [npc["name"], AppLinks.href("npc", npc_id)]
	var cid := campaign_of(npc, a)
	match str(a["kind"]):
		"place":
			var pid := str(a["place"]).get_slice("/", 1)
			var p := Atlas.get_place(cid, pid)
			if p.is_empty():
				App.toast(I18n.t("The place no longer exists."), "warning")
				return
			Atlas.set_status(cid, pid, str(a["status"]))
			var m := Atlas.get_map(cid, str(p["map_id"]))
			if bool(a["lift"]) and AtlasVeil.is_on(m):
				var at := Store.v2(p["pos"])
				AtlasVeil.stroke(cid, m, at, at, maxf(AtlasVeil.sight(m), 0.02))
				AtlasVeil.keep(cid, m)
				Atlas.save(cid)
			_log("npc", I18n.t("%s shows the party the way to %s") % [who, "[%s](%s)" % [p["name"], AppLinks.href("place", cid + "/" + pid)]])
			App.toast(I18n.t("“%s” is now on the map of the players.") % p["name"], "success")
		"handout":
			if not str(a["asset_id"]).is_empty():
				Play.show_handout({"title": label(a), "asset_id": str(a["asset_id"]), "caption": ""})
			else:
				Play.show_handout({"title": str(Notes.get_note(str(a["note_id"])).get("title", "")), "note_id": str(a["note_id"]), "caption": ""})
			if not Play.is_player_window_open():
				App.toast(I18n.t("The player window is not open. The handout appears as soon as you open it."), "warning")
		"give":
			_give(owner, npc, a, cid, who)
		"scene":
			var sc := Campaigns.find_scene(str(a["scene_id"]))
			if sc.is_empty():
				App.toast(I18n.t("The scene no longer exists."), "warning")
				return
			_log("npc", I18n.t("Talk with %s") % who)
			Play.start_scene(sc)
		"quest":
			var title := str(a["title"]).strip_edges() if not str(a["title"]).strip_edges().is_empty() else I18n.t("New quest")
			var body := "%s\n\n%s: %s" % [str(a["text"]), I18n.t("Given by"), who]
			var note := Notes.create_note(cid, title, {"type": "quest", "body": body.strip_edges()})
			NpcStore.link_note(npc_id, str(note["id"]))
			_log("quest", I18n.t("%s gives the quest %s") % [who, "[[%s]]" % title])
			App.toast(I18n.t("Quest “%s” noted.") % title, "success")
	_used(npc_id, action_id)
	WikiDiscover.action_used(npc_id, cid)        # wiki stage 4: asks whether the players know the NPC now


static func _used(npc_id: String, action_id: String) -> void:
	var npc := NpcStore.get_npc(npc_id)
	for x: Dictionary in of(npc):
		if str(x["id"]) == action_id:
			x["used"] = Store.i(x.get("used", 0)) + 1
	NpcStore.save(npc)


## Who gets it? Gold into the character's purse, items into the character's notes.
static func _give(owner: Node, npc: Dictionary, a: Dictionary, cid: String, who: String) -> void:
	var chars := Campaigns.characters_of_campaign(cid) if not cid.is_empty() else Campaigns.list_characters()
	if chars.is_empty():
		App.toast(I18n.t("This campaign has no characters."), "warning")
		return
	var pick := UI.option(chars.map(func(c: Dictionary) -> Array: return [str(c["name"]), str(c["id"])]), str(chars[0]["id"]))
	pick.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var what := UI.muted(gift_text(a, cid), true)
	what.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	UI.dialog(owner, I18n.t("Who gets it?"), UI.vbox([what, pick], 8), func() -> void:
		var ch := Campaigns.get_character(str(UI.option_value(pick)))
		give_to(ch, a, cid)
		_log("loot", I18n.t("%s gives %s: %s") % [who, "[%s](%s)" % [ch["name"], AppLinks.href("character", str(ch["id"]))], gift_text(a, cid)])
		App.toast(I18n.t("%s got it.") % ch["name"], "success"), I18n.t("Give"), 360)


static func gift_text(a: Dictionary, cid: String) -> String:
	var parts := PackedStringArray()
	for line in str(a["items"]).split("\n", false):
		if not line.strip_edges().is_empty():
			parts.append(line.strip_edges())
	if Store.f(a["gold"]) > 0.0:
		parts.append("%s %s" % [MapGeo.format_distance(Store.f(a["gold"]), ""), I18n.t("gp")])
	return ", ".join(parts)


## Gold into the character's purse of the campaign; items onto the character sheet (sheet.v >= 1: SheetService.add_item_by_name
## – a rules or compendium item when the name matches, else a free item; "2 Torches" / "2x Torch" give 2) or, without a
## sheet, as "- item" lines into the notes. An item the sheet refuses still lands in the notes.
static func give_to(ch: Dictionary, a: Dictionary, cid: String) -> void:
	if ch.is_empty():
		return
	if Store.f(a["gold"]) > 0.0:
		CampaignMoney.give(CampaignMoney.coins(cid), CampaignMoney.character_purse(ch, cid), Store.f(a["gold"]) * 100.0)
	var lines := PackedStringArray()
	for line in str(a["items"]).split("\n", false):
		if not line.strip_edges().is_empty():
			lines.append(line.strip_edges())
	var on_sheet := SheetDoc.has_sheet(ch) and not str(ch.get("id", "")).is_empty()
	var notes := PackedStringArray() if on_sheet else lines
	Campaigns.save_character(ch)
	if on_sheet:
		for line: String in lines:
			var q := item_qty(line)
			var r := SheetService.add_item_by_name(Campaigns.get_character(str(ch["id"])), str(q["name"]), int(q["qty"]))
			if not bool(r.get("ok", false)):
				notes.append(line)
	if notes.is_empty():
		return
	var cur: Dictionary = Campaigns.get_character(str(ch.get("id", ""))) if on_sheet else ch
	var items := PackedStringArray()
	for line: String in notes:
		items.append("- " + line)
	cur["notes"] = (str(cur.get("notes", "")).strip_edges() + "\n\n" + "\n".join(items)).strip_edges()
	Campaigns.save_character(cur)


## "2 Torches" / "2x Torch" / "Torch" -> {name, qty}.
static func item_qty(line: String) -> Dictionary:
	var m := RegEx.create_from_string("^(\\d{1,3})\\s*[x×]?\\s+(.+)$").search(line.strip_edges())
	if m != null and m.get_string(1).to_int() > 0:
		return {"name": m.get_string(2).strip_edges(), "qty": m.get_string(1).to_int()}
	return {"name": line.strip_edges(), "qty": 1}


static func _log(kind: String, text: String) -> void:
	var session_log := (Engine.get_main_loop() as SceneTree).root.get_node_or_null("/root/SessionLog")
	if session_log != null:
		session_log.call("add", kind, text)

# ================================================================ in windows and menus

## Buttons for the window of an NPC (null = the NPC has no actions).
static func buttons(owner: Node, npc_id: String) -> Control:
	var list := of(NpcStore.get_npc(npc_id))
	if list.is_empty():
		return null
	var row := UI.flow([], 6)
	for a: Dictionary in list:
		var b := UI.button(label(a), icon(str(a["kind"])), run.bind(owner, npc_id, str(a["id"])), "" if Store.i(a.get("used", 0)) > 0 else "Primary",
			I18n.t("Done %d times") % Store.i(a["used"]) if Store.i(a.get("used", 0)) > 0 else "")
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		row.add_child(b)
	return UI.vbox([UI.label(I18n.t("IN CONVERSATION"), "Small"), row], 4)


## The NPC a token of the running scene stands for: its npc_id, else an NPC of the campaign with the same name.
static func npc_of_token(t: Dictionary) -> Dictionary:
	if not str(t.get("npc_id", "")).is_empty():
		return NpcStore.get_npc(str(t["npc_id"]))
	var cid := str(Play.active_scene().get("campaign_id", ""))
	for n in NpcStore.list():
		var camps: Array = n.get("campaign_ids", [])
		if str(n["name"]).strip_edges().to_lower() == str(t.get("name", "")).strip_edges().to_lower() and (camps.is_empty() or camps.has(cid)):
			return n
	return {}

# ================================================================ editing on the NPC page

## The card on the NPC page. doc: the NPC being edited, changed.call() saves it.
static func editor(owner: Node, doc: Dictionary, changed: Callable) -> Control:
	var box := UI.vbox([], 6)
	var fill := func(again: Callable) -> void:
		UI.clear(box)
		if not (doc.get("actions") is Array):
			doc["actions"] = []
		var list: Array = doc["actions"]
		if list.is_empty():
			box.add_child(UI.muted(I18n.t("What can this NPC do when the party talks to them? Show a place, give a handout, items or a quest, start a scene."), true))
		for a: Dictionary in list:
			var b := UI.button(label(a), icon(str(a["kind"])), func() -> void: edit(owner, a, func() -> void:
				changed.call()
				again.call(again)), "Flat", I18n.t("Edit"))
			AtlasTray._flat(b)
			box.add_child(UI.hbox([b, UI.icon_button("trash-2", I18n.t("Delete"), func() -> void:
				list.erase(a)
				changed.call()
				again.call(again), 14)], 2))
		box.add_child(UI.button(I18n.t("Add action …"), "plus", func() -> void:
			UI.context_menu(owner, KINDS.map(func(k: Array) -> Array: return [I18n.t(str(k[2])), str(k[1]), func() -> void:
				var a := blank(str(k[0]))
				edit(owner, a, func() -> void:
					list.append(a)
					changed.call()
					again.call(again))])), "Flat"))
	fill.call(fill)
	return box


## Dialog for one action; done.call() after OK.
static func edit(owner: Node, a: Dictionary, done: Callable) -> void:
	var name := UI.line_edit(I18n.t("Text on the button (empty = automatic)"), str(a["label"]))
	var form := UI.vbox([UI.form_row(I18n.t("Button"), name, 110)], 8)
	var apply: Array[Callable] = []
	match str(a["kind"]):
		"place":
			var places: Array = []
			for c in Campaigns.list_campaigns():
				for p: Dictionary in Atlas.state(str(c["id"]))["places"]:
					places.append(["%s · %s" % [Atlas.place_path(str(c["id"]), str(p["id"])), c["name"]], "%s/%s" % [c["id"], p["id"]]])
			var pick := UI.option(places if not places.is_empty() else [[I18n.t("There are no places on the world maps yet."), ""]], str(a["place"]))
			pick.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			pick.fit_to_longest_item = false
			pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var status := UI.option([[I18n.t("Known##place"), "known"], [I18n.t("Rumour (a “?”)"), "rumour"]], str(a["status"]))
			var lift := UI.toggle(I18n.t("Lift the veil around the place"), bool(a["lift"]))
			form.add_child(UI.form_row(I18n.t("Place##location"), pick, 110))
			form.add_child(UI.form_row(I18n.t("The players learn"), status, 110))
			form.add_child(lift)
			apply.append(func() -> void:
				a["place"] = str(UI.option_value(pick))
				a["status"] = str(UI.option_value(status))
				a["lift"] = lift.button_pressed)
		"handout":
			var shown := UI.muted(label(a) if not (str(a["asset_id"]) + str(a["note_id"])).is_empty() else I18n.t("Nothing chosen yet."), true)
			form.add_child(shown)
			var chosen := func(it: Dictionary) -> void:
				if not it.is_empty() and is_instance_valid(shown):
					a["asset_id"] = str(it["id"])
					a["note_id"] = ""
					shown.text = str(it["name"])
			var filter := {"kind": ["image", "handout"]}
			form.add_child(UI.flow([AssetPicker.drop_on(UI.button(I18n.t("Picture …"), "image", func() -> void: AssetPicker.pick(owner, filter, chosen)), filter, chosen),
				UI.button(I18n.t("Note …"), "notebook-pen", func() -> void: NpcPicker.pick_note(owner, func(nid: String) -> void:
					a["note_id"] = nid
					a["asset_id"] = ""
					shown.text = str(Notes.get_note(nid).get("title", ""))))], 6))
		"give":
			var items := UI.text_edit(str(a["items"]), I18n.t("One item per line"), 80)
			var gold := UI.spin(0, 1000000, 1, Store.f(a["gold"]), Callable(), " " + I18n.t("gp"))
			form.add_child(UI.form_row(I18n.t("Items"), items, 110))
			form.add_child(UI.form_row(I18n.t("Gold"), gold, 110))
			form.add_child(UI.muted(I18n.t("When it happens you choose the character who gets it: gold into their purse, items into their notes."), true))
			apply.append(func() -> void:
				a["items"] = items.text
				a["gold"] = gold.value)
		"scene":
			var scenes: Array = []
			for c in Campaigns.list_campaigns():
				for s in Campaigns.list_sessions(str(c["id"])):
					for sc in Campaigns.list_scenes(str(c["id"]), str(s["id"])):
						scenes.append(["%s · %s" % [sc["title"], CampaignOps.session_label(s)], str(sc["id"])])
			var pick2 := UI.option(scenes if not scenes.is_empty() else [[I18n.t("There are no scenes yet."), ""]], str(a["scene_id"]))
			pick2.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			pick2.fit_to_longest_item = false
			pick2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			form.add_child(UI.form_row(I18n.t("Scene"), pick2, 110))
			apply.append(func() -> void: a["scene_id"] = str(UI.option_value(pick2)))
		"quest":
			var title := UI.line_edit(I18n.t("Name of the quest"), str(a["title"]))
			var text := UI.text_edit(str(a["text"]), I18n.t("What is it about? (becomes the quest note)"), 90)
			form.add_child(UI.form_row(I18n.t("Quest"), title, 110))
			form.add_child(UI.form_row(I18n.t("Text"), text, 110))
			apply.append(func() -> void:
				a["title"] = title.text
				a["text"] = text.text)
	form.custom_minimum_size.x = UI.s(460)
	UI.dialog(owner, I18n.t("Action"), form, func() -> void:
		a["label"] = name.text.strip_edges()
		for f: Callable in apply:
			f.call()
		done.call(), I18n.t("OK"), 500)
