class_name PlayKeys
extends RefCounted
## Campaign preference. Switching modes never moves or deletes inventory.

static func actor(c: Dictionary) -> Dictionary:
	for ch: Dictionary in CampaignOps.party_of(c.id):
		if ch.id == c.get("key_actor", ""):
			return ch
	return {}


static func personal(c: Dictionary) -> bool:
	return bool(c.get("personal_keys", false))


static func matches(c: Dictionary, key: String) -> bool:
	if key.is_empty():
		return true
	if not personal(c):
		for name: String in c.get("party_keys", []):
			if key.nocasecmp_to(name) == 0:
				return true
		return false
	var ch := actor(c)
	if ch.is_empty():
		return false
	var session := SheetSession.open(ch.id)
	if session == null:
		return false
	for item: Dictionary in session.doc.get("sheet", {}).get("items", []):
		if int(item.get("qty", 1)) > 0 and key.nocasecmp_to(SheetGearUI.item_name(session, item).strip_edges()) == 0:
			return true
	return false


static func give(c: Dictionary, key: String) -> bool:
	if key.is_empty():
		return true
	if personal(c):
		var ch := actor(c)
		return not ch.is_empty() and SheetService.add_item_by_name(ch, key).get("ok", false)
	if matches(c, key):
		return true
	var data := c.duplicate(true)
	var keys: Array = data.get("party_keys", [])
	keys.append(key)
	data.party_keys = keys
	return Campaigns.save_campaign(data)


static func edit(host: Node, cid: String) -> void:
	var c := Campaigns.get_campaign(cid)
	if c.is_empty():
		return
	var draft := {"personal_keys": personal(c), "key_actor": c.get("key_actor", ""), "party_keys": c.get("party_keys", []).duplicate()}
	var ring := UI.vbox()
	var rows := UI.vbox()
	var field := UI.line_edit(I18n.t("Key name"))
	var add := func() -> void:
		var key := field.text.strip_edges()
		if not key.is_empty() and not draft.party_keys.any(func(k: String) -> bool: return k.nocasecmp_to(key) == 0):
			draft.party_keys.append(key)
			_list(rows, draft.party_keys)
		field.clear()
	field.text_submitted.connect(func(_t: String) -> void: add.call())
	ring.add_child(UI.hbox([UI.expand(field), UI.icon_button("plus", I18n.t("Add key"), add)]))
	var sc := UI.scroll(rows)
	sc.custom_minimum_size.y = UI.s(150)
	ring.add_child(sc)
	_list(rows, draft.party_keys)
	var choices := [[I18n.t("Choose character …"), ""]]
	for ch: Dictionary in CampaignOps.party_of(cid):
		choices.append([ch.name, ch.id])
	var inventory := UI.vbox([UI.form_row(I18n.t("Acting character"), UI.option(choices, draft.key_actor, func(v: String) -> void: draft.key_actor = v)),
		UI.muted(I18n.t("Keys are checked by name in this character’s equipment. Newly acquired keys go there too."), true)])
	var mode := UI.option([[I18n.t("Shared keyring"), false], [I18n.t("Character inventory"), true]], draft.personal_keys, func(v: bool) -> void:
		draft.personal_keys = v
		inventory.visible = v
		ring.visible = not v)
	inventory.visible = draft.personal_keys
	ring.visible = not draft.personal_keys
	var content := UI.vbox([UI.h3(c.name), mode, ring, inventory, UI.muted(I18n.t("Switching modes keeps both inventories intact."), true)])
	var win := UI.dialog(host, I18n.t("Campaign keys"), content, func() -> void:
		if not draft.personal_keys:
			add.call()
		var latest := Campaigns.get_campaign(cid)
		if not latest.is_empty():
			Campaigns.save_campaign(latest.merged(draft, true)), I18n.t("Save"), 500)
	App.workspace_leaving.connect(win.queue_free)


static func _list(box: VBoxContainer, keys: Array) -> void:
	UI.clear(box)
	for key: String in keys:
		var remove := UI.icon_button("x", I18n.t("Remove key"), func() -> void:
			keys.erase(key)
			_list(box, keys))
		var label := UI.label(key)
		label.clip_text = true
		box.add_child(UI.hbox([UI.icon_rect("key", 16, AppTheme.ACCENT), UI.expand(label), remove]))
