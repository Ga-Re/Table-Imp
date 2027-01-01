class_name PlayDrop
extends RefCounted
## What dragged content does in Play (31 Dec 2026): one place answers for the map, the rows of "Tokens" and the fight tab,
## so the same thing dropped on the same figure always does the same. Every function returns a plan
##   {ok: bool, text: String (for the card at the pointer), run: Callable}      {} = this has nothing to do with it
## and changes nothing until run is called.


static func _yes(text: String, run: Callable) -> Dictionary:
	return {"ok": true, "text": text, "run": run}


static func _no(text: String) -> Dictionary:
	return {"ok": false, "text": text, "run": Callable()}

# ================================================================ onto a figure

## who: {name, token_id, combatant_id, character_id}. row = true: a line of a list (a picture goes to the player's phone
## there; on the map a picture is always put onto the map).
static func on_figure(data: Variant, who: Dictionary, row: bool = true) -> Dictionary:
	var cond := DragData.condition_of(data)
	if not cond.is_empty():
		return _condition(cond, int(data.get("rounds", 0)), who)
	var goods := DragData.goods_of(data)
	if not goods.is_empty():
		return _goods(goods, str(data.get("name", "")), who)
	var h := DragData.handout_of(data, row)
	if not h.is_empty():
		var ch := Campaigns.get_character(str(who.get("character_id", "")))
		if ch.is_empty():
			return _no(I18n.t("Only a player gets this: drop it on a character")) if row else {}
		return _yes(I18n.t("Only %s sees it, on the phone") % str(ch["name"]), func() -> void: give_handout(ch, h))
	return {}


static func takes_figure(data: Variant, row: bool = true) -> bool:
	return not DragData.condition_of(data).is_empty() or not DragData.goods_of(data).is_empty() or not DragData.handout_of(data, row).is_empty()


## The figures a drop on this one means: all selected ones when it belongs to the selection.
static func group_of(token_id: String) -> PackedStringArray:
	if not token_id.is_empty() and Play.selected_tokens.size() > 1 and Play.is_token_selected(token_id):
		return Play.selected_tokens.duplicate()
	return PackedStringArray([token_id])


static func _condition(cond: String, rounds: int, who: Dictionary) -> Dictionary:
	var label := Conditions.label(cond)
	var tid := str(who.get("token_id", ""))
	if tid.is_empty() or Play.find_token(tid).is_empty():
		var cid := str(who.get("combatant_id", ""))
		var c := Play.initiative.find(cid)
		if c.is_empty():
			return {}
		if PlayInitiative.has_cond(c, cond):
			return _no(I18n.t("%s already has it") % str(who["name"]))
		return _yes("%s: %s" % [who["name"], label], func() -> void:
			Play.initiative.toggle_condition(cid, cond)
			if rounds > 0:
				Play.initiative.set_rounds(cid, cond, rounds))
	var open := Array(group_of(tid)).filter(func(t: String) -> bool: return not PlayPanel.condition_on(Play.token_conditions(t), cond))
	if open.is_empty():
		return _no(I18n.t("%s already has it") % str(who["name"]) if group_of(tid).size() == 1 else I18n.t("They all have it already"))
	var name := str(who["name"]) if open.size() == 1 else I18n.t("%d figures") % open.size()
	if open.size() == 1:
		name = str(Play.find_token(str(open[0])).get("name", name))
	var text := "%s: %s" % [name, label]
	if rounds > 0:
		text += " · " + I18n.t("%d R##rounds") % rounds
	return _yes(text, func() -> void:
		for t: String in open:
			Play.token_toggle_condition(t, cond)
			var c := Play.initiative.find_by_token(t)
			if rounds > 0 and not c.is_empty():
				Play.initiative.set_rounds(str(c["id"]), cond, rounds))


static func _goods(rows: Array, name: String, who: Dictionary) -> Dictionary:
	var ch := Campaigns.get_character(str(who.get("character_id", "")))
	if ch.is_empty():
		return _no(I18n.t("%s has no character sheet") % str(who["name"]))
	var what := str((rows[0] as Dictionary).get("name", name)) if rows.size() == 1 else I18n.t("%d things") % rows.size()
	return _yes(I18n.t("%s gets: %s") % [str(ch["name"]), what], func() -> void: give_goods(ch, rows))


## Puts things into the equipment of a character. Returns how many of the rows arrived.
static func give_goods(ch: Dictionary, rows: Array) -> int:
	var got := PackedStringArray()
	var error := ""
	for r: Dictionary in rows:
		var qty := maxi(1, Store.i(r.get("qty", 1), 1))
		var res := SheetService.add_item_by_name(ch, str(r.get("name_en", r.get("name", ""))), qty)
		if not bool(res.get("ok", false)):       # a free item with the shown name
			res = SheetService.add_item_by_name(ch, str(r.get("name", "")), qty)
		if bool(res.get("ok", false)):
			got.append(str(r.get("name", "")))
		else:
			error = str(res.get("error", ""))
	if got.is_empty():
		App.toast(error if not error.is_empty() else I18n.t("This character has no sheet that takes items."), "warning")
	else:
		App.toast(I18n.t("%s now has: %s") % [str(ch.get("name", "?")), ", ".join(got)], "success")
	return got.size()


## A handout for one player: only that player's phone shows it, the player display does not change.
static func give_handout(ch: Dictionary, h: Dictionary) -> void:
	Play.give_handout(str(ch["id"]), h)
	var text := I18n.t("%s has “%s” on the phone now.") % [str(ch["name"]), str(h.get("title", ""))]
	if not Remote.has_phone(str(ch["id"])):
		text = I18n.t("“%s” waits for %s: no phone is connected for this character right now.") % [str(h.get("title", "")), str(ch["name"])]
	App.offer(text, I18n.t("Take back"), func() -> void: Play.take_handout(str(ch["id"])))

# ================================================================ into the fight

static func takes_fight(data: Variant) -> bool:
	return Play.is_running() and (not DragData.token_ids(data).is_empty() or DragData.type_of(data) in ["dmc_entry", "dmc_enemy", "dmc_enemies", "dmc_npc", "dmc_pc"])


## Joins the running order (everybody rolls like with "Into the fight").
static func into_fight(data: Variant) -> Dictionary:
	if not takes_fight(data):
		return {}
	var ini: PlayInitiative = Play.initiative
	var tids := Array(DragData.token_ids(data))
	if not tids.is_empty():
		var new := tids.filter(func(t: String) -> bool:
			var tok := Play.find_token(t)
			return not tok.is_empty() and str(tok.get("kind", "")) != "marker" and ini.find_by_token(t).is_empty())
		if new.is_empty():
			return _no(I18n.t("Already in the fight"))
		var name := str(Play.find_token(str(new[0])).get("name", "")) if new.size() == 1 else I18n.t("%d figures") % new.size()
		return _yes(I18n.t("%s: into the fight") % name, func() -> void:
			PlayActionMenu.group_to_initiative(new)
			_tell_joined(new.size(), name))
	var name := str(data.get("name", ""))
	match DragData.type_of(data):
		"dmc_pc":
			var ch := Campaigns.get_character(str(data.get("character_id", "")))
			if ch.is_empty():
				return {}
			if not ini.find_by_character(str(ch["id"])).is_empty():
				return _no(I18n.t("Already in the fight"))
			return _yes(I18n.t("%s: into the fight") % str(ch["name"]), func() -> void:
				var c := ini.add_character(ch)
				c["token_id"] = Play.token_of_character(str(ch["id"]))
				ini.changed.emit()
				_tell_joined(1, str(ch["name"])))
		"dmc_npc":
			var npc := NpcStore.get_npc(str(data.get("id", "")))
			if npc.is_empty():
				return {}
			for t: Dictionary in Play.tokens() if Play.has_map() else []:
				if str(t.get("npc_id", "")) == str(npc["id"]):
					return into_fight(DragData.tokens([str(t["id"])]))
			return _yes(I18n.t("%s: into the fight, without a figure") % str(npc["name"]), func() -> void:
				var t := WikiDrop.npc_token(npc)
				var c := ini.add(CombatStart.token_combatant(t, CombatStart.creature_bonus(t)))
				c["token_id"] = ""
				ini.changed.emit()
				_tell_joined(1, str(npc["name"])))
		"dmc_entry", "dmc_enemy":
			var e := entry_of(data)
			var n := maxi(1, Store.i(e.get("count", 1), 1))
			return _yes(I18n.t("%s: into the fight") % (name if n == 1 else "%d× %s" % [n, name]), func() -> void:
				var got := Play.spawn_entry(e, false, true)
				_tell_joined(got.size(), name))
		"dmc_enemies":
			return _yes(I18n.t("%s: into the fight") % name, func() -> void:
				for e: Dictionary in EnemyPick.entries_of(data["members"]):
					Play.spawn_entry(e, false, true)
				_tell_joined(1, name))
	return {}


static func _tell_joined(n: int, name: String) -> void:
	if n > 0:
		App.toast(I18n.t("%s joined the fight.") % name, "success")


## The encounter entry behind a dragged enemy (an entry of the scene, a creature, a monster of the Compendium).
static func entry_of(data: Dictionary) -> Dictionary:
	if DragData.type_of(data) == "dmc_entry":
		return data["entry"]
	var e := EnemyDB.encounter_entry(CombatStart.creature_ref(data), int(data.get("count", 1)), str(data.get("name", "")))
	e["id"] = ""
	e["hp_roll"] = bool(data.get("hp_roll", false))
	return e
