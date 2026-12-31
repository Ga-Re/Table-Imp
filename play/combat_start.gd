class_name CombatStart
extends RefCounted
## "Start a fight": which combatants the window offers (candidates) and what "Fight!" does (begin).
## The party types the initiative its players rolled (empty = the app rolls); enemies are the ones the party sees, or
## the GM's selection; everything else on the shown level is offered unchecked under "More on the map".
##
## A row: {type: "pc" | "token" | "entry" | "combatant", name, bonus: int, checked: bool, value: String (pc: typed
## initiative), character_id, token_id, combatant_id, hidden: bool, entry: Dictionary (type "entry")}


static func _row(type: String, name: String, bonus: int, checked: bool) -> Dictionary:
	return {"type": type, "name": name, "bonus": bonus, "checked": checked, "value": "", "character_id": "",
		"token_id": "", "combatant_id": "", "hidden": false, "entry": {}}


## A token that fights against the party: a monster, or anything hostile – never a player character or the marker.
static func is_enemy(t: Dictionary) -> bool:
	var kind := str(t.get("kind", "pc"))
	if kind in ["pc", "marker"]:
		return false
	return kind == "monster" or str(t.get("disposition", "")) == "hostile"


## Initiative bonus of a token, combatant or encounter entry: its own init_bonus, else that of its creature (library
## creature or compendium entry: init_bonus, else the dexterity modifier), else 0.
static func creature_bonus(src: Dictionary) -> int:
	if src.has("init_bonus"):
		return Store.i(src["init_bonus"])
	var doc: Dictionary = {}
	var cid := str(src.get("creature_id", ""))
	if not cid.is_empty():
		doc = Library.load_doc(cid)
	if doc.is_empty() and not str(src.get("compendium_id", "")).is_empty():
		doc = EnemyDB.creature_doc("cmp:" + str(src["compendium_id"]))
	if doc.has("init_bonus"):
		return Store.i(doc["init_bonus"])
	if doc.get("abilities") is Dictionary and (doc["abilities"] as Dictionary).has("dex"):
		return int(floor((Store.f(doc["abilities"]["dex"], 10.0) - 10.0) / 2.0))
	return 0


## An initiative value for display: "17", "12,5".
static func init_text(v: float) -> String:
	if is_equal_approx(v, roundf(v)):
		return str(int(roundf(v)))
	return String.num(v, 1).replace(".", ",")


## {party: rows, enemies: rows (checked), more: rows (unchecked)} for the running scene. use_selection: selected figures
## are the enemies (else, or without a selection, the ones the party sees).
static func candidates(use_selection: bool = true) -> Dictionary:
	var ini: PlayInitiative = Play.initiative
	var party: Array[Dictionary] = []
	var enemies: Array[Dictionary] = []
	var more: Array[Dictionary] = []
	var sc := Play.active_scene()
	var away := CampaignOps.absent_of(CampaignOps.session_now(str(sc.get("campaign_id", ""))))
	for ch in Campaigns.characters_of_campaign(str(sc.get("campaign_id", ""))):
		if str(ch.get("status", "active")) != "active":
			continue
		var r := _row("pc", str(ch.get("name", "")), Store.i(ch.get("init_bonus", 0)), not away.has(str(ch["id"])))
		r["character_id"] = str(ch["id"])
		# every fight the players roll anew: the field starts empty (review: an old value plus a typed digit made "714")
		var c := ini.find_by_character(str(ch["id"]))
		if not c.is_empty():
			r["combatant_id"] = str(c["id"])
		party.append(r)
	var covered := {}          # combatant ids already shown through a token row
	if Play.has_map():
		var selected := {}
		if use_selection:
			for id in Play.selected_tokens:
				selected[str(id)] = true
		for t: Dictionary in Play.tokens():
			var kind := str(t.get("kind", "pc"))
			if kind in ["pc", "marker"]:
				continue
			var enemy := is_enemy(t)
			if not enemy and kind != "npc":
				continue
			var tid := str(t["id"])
			var c := ini.find_by_token(tid)
			if not c.is_empty() and bool(c.get("dead", false)):
				continue
			var hidden := bool(t.get("hidden", false))
			var seen := not hidden and _seen(tid)
			var chosen: bool
			if not selected.is_empty():
				chosen = selected.has(tid)
			else:
				chosen = enemy and seen
			if not c.is_empty():
				chosen = true      # already in the list: it stays unless the GM unticks it
				covered[str(c["id"])] = true
			var r := _row("token", str(t.get("name", "")), creature_bonus(t), chosen)
			r["token_id"] = tid
			r["hidden"] = hidden
			if not c.is_empty():
				r["combatant_id"] = str(c["id"])
			(enemies if chosen else more).append(r)
	else:
		for e: Variant in sc.get("encounter", []):
			if not (e is Dictionary):
				continue
			var entry: Dictionary = (e as Dictionary).duplicate()
			# enemies of this entry already in the list (alive or dead) are not offered again
			var count := maxi(1, Store.i(entry.get("count", 1), 1)) - _of_entry(str(entry.get("id", "")))
			if count <= 0:
				continue
			entry["count"] = count
			var name := str(entry.get("name", I18n.t("Enemy")))
			var r := _row("entry", ("%s ×%d" % [name, count]) if count > 1 else name, creature_bonus(entry), true)
			r["entry"] = entry
			enemies.append(r)
	var in_party := {}
	for r: Dictionary in party:
		in_party[str(r["character_id"])] = true
	for c: Dictionary in ini.combatants:
		if bool(c.get("dead", false)) or covered.has(str(c["id"])):
			continue
		var pc := str(c["kind"]) == "pc"
		if pc and in_party.has(str(c.get("character_id", ""))):
			continue
		# already in the list (added by hand, a guest PC, a token on another level): checked, keeps its value
		var r := _row("combatant", str(c["name"]), Store.i(c.get("init_bonus", 0)), true)
		r["combatant_id"] = str(c["id"])
		r["token_id"] = str(c.get("token_id", ""))
		r["hidden"] = bool(c.get("hidden", false))
		r["value"] = init_text(Store.f(c.get("init", 0.0))) if bool(c.get("rolled", false)) else ""
		(party if pc else enemies).append(r)
	return {"party": party, "enemies": enemies, "more": more}


## How hard a fight with the checked rows is for the party (SceneFigures.challenge); {} without a checked enemy.
static func challenge(rows: Dictionary) -> Dictionary:
	var entries: Array = []
	for k: String in ["enemies", "more"]:
		for r: Dictionary in rows.get(k, []):
			if not bool(r["checked"]):
				continue
			if str(r["type"]) == "entry":
				entries.append(r["entry"])
				continue
			var src := Play.find_token(str(r["token_id"]))
			if src.is_empty():
				src = Play.initiative.find(str(r["combatant_id"]))
			elif not is_enemy(src):
				continue
			var ref := creature_ref(src)
			entries.append(EnemyDB.encounter_entry(ref, 1) if not ref.is_empty() else Model.encounter_entry(str(r["name"])))
	return SceneFigures.challenge(entries, str(Play.active_scene().get("campaign_id", ""))) if not entries.is_empty() else {}


## EnemyDB reference of a token, combatant or encounter entry ("" = no creature behind it).
static func creature_ref(src: Dictionary) -> String:
	if not str(src.get("creature_id", "")).is_empty():
		return "lib:" + str(src["creature_id"])
	return "cmp:" + str(src["compendium_id"]) if not str(src.get("compendium_id", "")).is_empty() else ""


static func _of_entry(entry_id: String) -> int:
	if entry_id.is_empty():
		return 0
	var n := 0
	for c: Dictionary in Play.initiative.combatants:
		if str(c.get("entry_id", "")) == entry_id:
			n += 1
	return n


static func _seen(token_id: String) -> bool:
	if Play.view == null:
		return true
	var node: MapToken = Play.view.get_token_node(token_id)
	return node != null and node.player_visible


## A typed initiative: "" → null (the app rolls), "17" / "-1" / "12,5" / "12.5" → float, anything else → false.
static func parse_init(text: String) -> Variant:
	var t := text.strip_edges().replace(",", ".")
	if t.is_empty():
		return null
	if not t.is_valid_float() or t.to_float() <= -99.0 or t.to_float() >= 1000.0:
		return false
	return t.to_float()


## Indices into rows.party of checked rows whose field is not a number.
static func invalid_rows(rows: Dictionary) -> Array[int]:
	var out: Array[int] = []
	var party: Array = rows.get("party", [])
	for i in party.size():
		var r: Dictionary = party[i]
		if bool(r["checked"]) and str(r["type"]) == "pc" and parse_init(str(r["value"])) is bool:
			out.append(i)
	return out


## A combatant for a map token (not a character's): its values, its bonus, rolled with `roll` ({} = roll now).
static func token_combatant(t: Dictionary, bonus: int, roll: Dictionary = {}) -> Dictionary:
	var kind := str(t.get("kind", "monster"))
	var c := PlayInitiative.combatant(str(t.get("name", "Token")), kind if kind in ["monster", "npc", "pc"] else "npc")
	c["hp"] = Store.i(t.get("hp", 0))
	c["hp_max"] = Store.i(t.get("hp_max", 0))
	c["ac"] = Store.i(t.get("ac", 0))
	c["creature_id"] = str(t.get("creature_id", ""))
	c["compendium_id"] = str(t.get("compendium_id", ""))
	c["hidden"] = bool(t.get("hidden", false))
	c["token_id"] = str(t.get("id", ""))
	c["init_bonus"] = bonus
	var r := roll if not roll.is_empty() else Play.initiative.roll_d20(bonus)
	c["init"] = float(r["total"])
	c["init_roll"] = str(r["text"])
	c["rolled"] = true
	return c


## "Fight!": the checked rows join, everything else leaves the list (dead ones from earlier fights too), round 1 starts.
## false (nothing changed) while a checked party field is not a number.
static func begin(rows: Dictionary) -> bool:
	if not invalid_rows(rows).is_empty():
		return false
	var ini: PlayInitiative = Play.initiative
	var all: Array = []
	for k in ["party", "enemies", "more"]:
		all.append_array(rows.get(k, []))
	var keep := {}
	for r: Dictionary in all:
		if bool(r["checked"]) and not str(r["combatant_id"]).is_empty():
			keep[str(r["combatant_id"])] = true
	for c: Dictionary in ini.combatants.duplicate():
		if not keep.has(str(c["id"])) or bool(c.get("dead", false)):
			ini.remove(str(c["id"]))
	for r: Dictionary in rows.get("party", []):
		if not bool(r["checked"]) or str(r["type"]) != "pc":
			continue
		var v: Variant = parse_init(str(r["value"]))
		var c := ini.find_by_character(str(r["character_id"]))
		if c.is_empty():
			var ch := Campaigns.get_character(str(r["character_id"]))
			if ch.is_empty():
				continue
			c = ini.add_character(ch, -100.0 if v == null else float(v))
		elif v == null:
			var roll := ini.roll_d20(Store.i(c.get("init_bonus", 0)))
			c["init"] = float(roll["total"])
			c["init_roll"] = str(roll["text"])
			c["rolled"] = true
		else:
			ini.set_init(str(c["id"]), float(v))
		var tid := Play.token_of_character(str(r["character_id"]))
		if not tid.is_empty():
			c["token_id"] = tid
	var group := bool(App.get_setting("play_group_init", false))
	var shared := {}           # creature key -> roll (same enemies roll together)
	for r: Dictionary in all:
		if not bool(r["checked"]) or not str(r["combatant_id"]).is_empty():
			continue
		match str(r["type"]):
			"token":
				var t := Play.find_token(str(r["token_id"]))
				if t.is_empty() or not ini.find_by_token(str(t["id"])).is_empty():
					continue
				var bonus := int(r["bonus"])
				var key := str(t.get("creature_id", ""))
				if key.is_empty() and not str(t.get("compendium_id", "")).is_empty():
					key = "cmp:" + str(t["compendium_id"])
				var roll: Dictionary = {}
				if group and not key.is_empty():
					if not shared.has(key):
						shared[key] = ini.roll_d20(bonus)
					roll = shared[key]
				ini.add(token_combatant(t, bonus, roll))
			"entry":
				Play.spawn_entry(r["entry"], false, true)
	ini.start()
	return true
