class_name GenActions
extends RefCounted
## Shared result actions for the Generators view, the roll tables panel and GenQuickPopup:
## copy as Markdown, save as note / NPC, add to the current scene (a note linked to the scene; an NPC result
## also becomes a real NPC, see GenEngine.add_to_scene).

const SETTING_CAMPAIGN := "gen_campaign"
const SETTING_ENV := "gen_env"               # the surroundings entries of lists may ask for (EnemyDB.ENVIRONMENTS), "" = any


static func env() -> String:
	return str(App.get_setting(SETTING_ENV, ""))


static func set_env(key: String) -> void:
	App.set_setting(SETTING_ENV, key)


static func env_items() -> Array:
	return [[I18n.t("Any##place"), ""]] + EnemyDB.ENVIRONMENTS.map(func(e: Array) -> Array: return [I18n.t(str(e[1])), e[0]])


## For the options of a generator: {} as long as no entry of the lists in use asks for it.
static func env_opts() -> Dictionary:
	return {"env": env()} if not env().is_empty() and GenLists.asks_for("place") else {}


## Campaign that new notes go to: the running Play scene's campaign, else the last choice, else the
## first campaign, else "" (general notes).
static func default_campaign() -> String:
	var play := GenEngine._autoload("Play")
	if play != null and play.has_method("active_campaign"):
		var c: Dictionary = play.call("active_campaign")
		if not c.is_empty():
			return str(c.get("id", ""))
	var last := str(App.get_setting(SETTING_CAMPAIGN, ""))
	if last == "-" or (not last.is_empty() and not Campaigns.get_campaign(last).is_empty()):
		return "" if last == "-" else last
	var all := Campaigns.list_campaigns()
	return str(all[0]["id"]) if not all.is_empty() else ""


static func set_campaign(id: String) -> void:
	App.set_setting(SETTING_CAMPAIGN, "-" if id.is_empty() else id)


## Options for a campaign picker: [[label, id]] with "General notes" first.
static func campaign_items() -> Array:
	var items: Array = [[I18n.t("General notes"), ""]]
	for c in Campaigns.list_campaigns():
		items.append([str(c.get("name", "?")), str(c["id"])])
	return items


## A result in a window of its own: from the history, when the table or generator it came from is gone.
static func show_window(owner: Node, result: Dictionary) -> AcceptDialog:
	var card := GenCard.new()
	card.compact = true
	card.show_result(result)
	card.custom_minimum_size.x = UI.s(380)
	var box := UI.vbox([UI.scroll(card), UI.flow([UI.button(I18n.t("Copy"), "copy", func() -> void: copy(result), "Flat"),
		UI.button(save_label(result), "notebook-pen", func() -> void: save_note(result, default_campaign()), "Flat")], 4)], 8)
	return UI.dialog(owner, str(result.get("title", "")), box, Callable(), I18n.t("Close"), 420, 380)


static func copy(result: Dictionary, players := false) -> void:
	if result.is_empty():
		return
	DisplayServer.clipboard_set(GenEngine.to_markdown(result, true, players))
	App.toast(I18n.t("Copied to the clipboard."), "success")


## Copy from a button: a result with lines only for the GM asks for whom.
static func ask_copy(owner: Node, result: Dictionary) -> void:
	if not (result.get("fields", []) as Array).any(func(f: Dictionary) -> bool: return bool(f.get("gm", false))):
		copy(result)
		return
	UI.context_menu(owner, [[I18n.t("Everything, for you"), "copy", func() -> void: copy(result)],
		[I18n.t("For the players, without your own lines"), "eye-off", func() -> void: copy(result, true)]])


## Wiki merge: the template a result is saved with (tavern → place, shop → shop, hook → quest, rumour → clue …).
const WIKI_TEMPLATES := {"tavern": "location", "shop": "shop", "hook": "quest", "rumour": "clue", "treasure": "item"}


static func save_label(result: Dictionary) -> String:
	if GenEngine.note_type(result) == "npc":
		return I18n.t("Save as NPC")
	var key := wiki_template(result, default_campaign())
	if not key.is_empty():
		return I18n.t("Save in the wiki as %s") % I18n.t(str(WikiTpl.get_tpl(_world(default_campaign()), key).get("label", "")))
	return I18n.t("Save as note")


static func _world(campaign_id: String) -> String:
	if not campaign_id.is_empty():
		return str(Wiki.world_of(campaign_id).get("id", ""))
	return WorldContext.world_id()


## The wiki template for a result in the world of campaign_id ("" = a plain note / before the merge).
static func wiki_template(result: Dictionary, campaign_id: String) -> String:
	if not WikiMerge.merged():
		return ""
	var wid := _world(campaign_id)
	var key := str(WIKI_TEMPLATES.get(str(result.get("kind", "")), "note"))
	if not str(result.get("save", "")).is_empty():       # an own generator says itself what it makes
		key = str(result["save"])
	if wid.is_empty() or not WikiTpl.exists(wid, key) or not WikiTpl.is_on(wid, key):
		return ""
	return key


## Saves a result: an NPC result becomes a real NPC (people/ NpcStore, assigned to `campaign_id`; gengap,
## wave 8), everything else a wiki entry of its template (a plain note before the merge). Returns the NPC / note.
static func save_note(result: Dictionary, campaign_id: String) -> Dictionary:
	if GenEngine.note_type(result) == "npc":
		return save_npc(result, campaign_id)
	var key := wiki_template(result, campaign_id)
	if not key.is_empty():
		var wid := _world(campaign_id)
		var title := str(result.get("title", "")).strip_edges()
		if title.is_empty():
			title = GenEngine.kind_label(result)
		var scope := campaign_id if WikiScope.default_scope(wid, key, campaign_id) == "campaign" else ""
		var e := Wiki.new_entry(wid, key, title, scope)
		if not e.is_empty():
			var n := Notes.get_note(str(e["id"]))
			n["body"] = GenEngine.to_markdown(result, false)
			n["tags"] = [GenEngine.generated_tag()]
			NotesOps.save(n)
			App.toast(I18n.t("Saved in the wiki as “%s”.") % str(n.get("title", "")), "success")
			return Notes.get_note(str(n["id"]))
	var n := GenEngine.save_note(result, campaign_id)
	if n.is_empty():
		App.toast(I18n.t("Could not save the note."), "error")
	else:
		App.toast(I18n.t("Saved as note “%s”.") % str(n.get("title", "")), "success")
	return n


## "Save as NPC": creates an NPC entity (Players, characters & NPCs → NPCs). Returns it.
static func save_npc(result: Dictionary, campaign_id: String) -> Dictionary:
	var d := NpcStore.create_from_result(result, campaign_id)
	if d.is_empty():
		App.toast(I18n.t("Could not save the NPC."), "error")
	else:
		App.toast(I18n.t("Saved as NPC “%s” (Players, characters & NPCs → NPCs).") % str(d.get("name", "")), "success")
	return d


## Coins of a treasure result go into the party purse of the campaign. False without coins.
static func to_purse(result: Dictionary, campaign_id: String) -> bool:
	var f := GenEngine.get_field(result, "coins")
	var coins: Variant = (f.get("data", {}) as Dictionary).get("coins", {}) if f.get("data") is Dictionary else {}
	var cp := GenEngine.coins_gp(coins) * 100.0 if coins is Dictionary else 0.0
	var c := Campaigns.get_campaign(campaign_id)
	if c.is_empty():
		App.toast(I18n.t("Choose a campaign first – the money goes into its party purse."), "warning")
		return false
	var v := GenEngine.get_field(result, "valuables")
	var rows: Variant = (v.get("data", {}) as Dictionary).get("rows", []) if v.get("data") is Dictionary else []
	if rows is Array and (rows as Array).is_empty():       # a loot table: gems, art objects and valuables of the wiki among its items
		var found: Variant = GenEngine.get_field(result, "items").get("data", {})
		rows = ((found as Dictionary).get("rows", []) as Array).filter(func(r: Variant) -> bool:
			return r is Dictionary and purse_item(r)) if found is Dictionary and (found as Dictionary).get("rows") is Array else []
	var things: Array = (rows as Array).filter(func(r: Variant) -> bool: return r is Dictionary and Store.f((r as Dictionary).get("gp")) > 0.0) if rows is Array else []
	if cp <= 0.0 and things.is_empty():
		App.toast(I18n.t("This result contains no coins."), "info")
		return false
	var list: Array = CampaignMoney.local(campaign_id)["coins"]
	var purse := CampaignMoney.party_purse(campaign_id)
	if cp > 0.0:
		CampaignMoney.give(list, purse, cp)
	for r: Dictionary in things:
		var qty := maxi(1, Store.i(r.get("qty", 1), 1))
		CampaignMoney.add_thing(purse, str(r["name"]), Store.f(r.get("unit_gp", Store.f(r["gp"]) / qty)) * 100.0, qty, _entry_of(r, campaign_id))
	Campaigns.save_campaign(c)
	App.toast(I18n.t("%s added to the party purse of “%s”.") % [" + ".join(PackedStringArray(([CampaignMoney.text(list, cp)] if cp > 0.0 else []) + ([I18n.t("%d valuables") % things.size() if things.size() > 1 else str(things[0]["name"])] if not things.is_empty() else []))), c["name"]], "success")
	return true


static func purse_item(row: Dictionary) -> bool:
	return Store.f(row.get("gp")) > 0.0 and (str(row.get("kind", "")) in ["gem", "art"] or _is_valuable(row))


static func _is_valuable(row: Dictionary) -> bool:
	var id := WorldEntries.page_of_link(str(row.get("href", "")))
	return not id.is_empty() and Wiki.kind_of(Notes.get_note(id)) == WorldEntries.VALUABLE


## The wiki entry of a found thing: its link, else the item of that name.
static func _entry_of(row: Dictionary, campaign_id: String) -> String:
	var id := WorldEntries.page_of_link(str(row.get("href", "")))
	return id if not id.is_empty() else WorldEntries.item_page(WorldPrefs.world_for(campaign_id), str(row["name"]))


## Adds to the scene that is running in Play; otherwise asks for a scene (campaign → session → scene). `scene_of`: the
## scene of an editor instead ({} = ask).
static func add_to_scene(owner: Node, result: Dictionary, scene_of := Callable()) -> void:
	if result.is_empty():
		return
	if scene_of.is_valid():
		var own: Dictionary = scene_of.call()
		if own.is_empty():
			pick_scene(owner, func(sc3: Dictionary) -> void: _add(result, sc3))
		else:
			_add(result, own)
		return
	var play := GenEngine._autoload("Play")
	if play != null and play.has_method("active_scene"):
		var sc: Dictionary = play.call("active_scene")
		if not sc.is_empty():
			_add(result, sc)
			return
	pick_scene(owner, func(sc2: Dictionary) -> void: _add(result, sc2))


static func _add(result: Dictionary, scene: Dictionary) -> void:
	var n := GenEngine.add_to_scene(result, scene)
	if n.is_empty():
		App.toast(I18n.t("Could not save the note."), "error")
	elif n.has("npc_id"):
		App.toast(I18n.t("Saved as NPC “%s” and added to the scene “%s” as a note.") % [str(n.get("title", "")), str(scene.get("title", ""))], "success")
	else:
		App.toast(I18n.t("Added to the scene “%s” as a note.") % str(scene.get("title", "")), "success")


## Campaign → session → scene chooser. cb(scene: Dictionary).
static func pick_scene(owner: Node, cb: Callable) -> void:
	var camp := _opt()
	var sess := _opt()
	var scn := _opt()
	var info := UI.muted("", true)
	var fill_scenes := func() -> void:
		scn.clear()
		var cid := str(camp.get_item_metadata(camp.selected)) if camp.selected >= 0 else ""
		var sid := str(sess.get_item_metadata(sess.selected)) if sess.selected >= 0 else ""
		if cid.is_empty() or sid.is_empty():
			return
		for s in Campaigns.list_scenes(cid, sid):
			scn.add_item(str(s.get("title", "?")))
			scn.set_item_metadata(scn.item_count - 1, str(s["id"]))
		if scn.item_count > 0:
			scn.select(0)
	var fill_sessions := func() -> void:
		sess.clear()
		var cid := str(camp.get_item_metadata(camp.selected)) if camp.selected >= 0 else ""
		if not cid.is_empty():
			for s in Campaigns.list_sessions(cid):
				sess.add_item(str(s.get("title", "?")))
				sess.set_item_metadata(sess.item_count - 1, str(s["id"]))
			if sess.item_count > 0:
				sess.select(sess.item_count - 1)
		fill_scenes.call()
	var pre := default_campaign()
	for c in Campaigns.list_campaigns():
		camp.add_item(str(c.get("name", "?")))
		camp.set_item_metadata(camp.item_count - 1, str(c["id"]))
		if str(c["id"]) == pre:
			camp.select(camp.item_count - 1)
	if camp.selected < 0 and camp.item_count > 0:
		camp.select(0)
	fill_sessions.call()
	camp.item_selected.connect(func(_i: int) -> void: fill_sessions.call())
	sess.item_selected.connect(func(_i: int) -> void: fill_scenes.call())
	if camp.item_count == 0:
		info.text = I18n.t("There are no campaigns yet. Create a campaign with a session and a scene first.")
	var content := UI.vbox([
		UI.form_row(I18n.t("Campaign"), camp, 100), UI.form_row(I18n.t("Session"), sess, 100),
		UI.form_row(I18n.t("Scene"), scn, 100), info], 10)
	var dlg := UI.dialog(owner, I18n.t("Add to scene"), content, func() -> void:
		if scn.selected < 0:
			return
		var sc := Campaigns.find_scene(str(scn.get_item_metadata(scn.selected)))
		if not sc.is_empty():
			cb.call(sc), I18n.t("Add"), 440)
	var ok := dlg.get_ok_button()
	ok.disabled = scn.item_count == 0
	for o: OptionButton in [camp, sess, scn]:
		o.item_selected.connect(func(_i: int) -> void: ok.disabled = scn.item_count == 0)


static func _opt() -> OptionButton:
	var o := OptionButton.new()
	o.fit_to_longest_item = false
	o.clip_text = true
	o.focus_mode = Control.FOCUS_NONE
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return o
