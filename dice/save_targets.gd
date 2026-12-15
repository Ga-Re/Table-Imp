class_name SaveTargets
extends RefCounted
## Who can make a saving throw (dicegap, wave 8): the party characters of a campaign (people/ data, read only),
## the current combatants of Play's initiative tracker (if any), and manual entries. Pure static; every
## lookup is defensive (autoloads are reached through the tree, missing data gives an empty list).
##
## A target is the Dictionary DiceTray.roll_saves() / DiceEngine.roll_saves() take:
##   {id, name, bonus, mode ("" | "adv" | "dis"), auto_fail, reason (English condition name or ""),
##    kind ("pc" | "npc" | "monster" | "manual"), hidden (bool: a hidden combatant — never shown on the TV),
##    detail (SaveBonus.detail()), character_id?, combatant_id?,
##    cond_mode / feature_mode (where `mode` came from: a condition / an SRD feature such as Danger Sense; adv + dis cancel),
##    evasion (bool: Evasion — a Dex save for half damage takes none on a success, half on a failure), features,
##    penalty (Exhaustion: −2 per level, already in bonus), exhaustion (level), exhaustion_assumed (no level given → 1)}
##   id: "char:<character id>" | "cmb:<combatant id>" | "man:<n>"


static func _node(path: String) -> Node:
	var loop := Engine.get_main_loop()
	return (loop as SceneTree).root.get_node_or_null(path) if loop is SceneTree else null


## Campaigns that have characters: [[name, id], …] (sorted by name).
static func campaigns() -> Array:
	var out: Array = []
	var camps := _node("Campaigns")
	if camps == null:
		return out
	for c: Dictionary in camps.call("list_campaigns"):
		if not (camps.call("characters_of_campaign", str(c["id"])) as Array).is_empty():
			out.append([str(c.get("name", "")), str(c["id"])])
	return out


## The campaign whose party is offered first: the one running in Play, else the setting
## "dice_save_campaign" (last choice), else the most recently changed campaign with characters.
static func default_campaign() -> String:
	var play := _node("Play")
	if play != null and play.has_method("is_running") and bool(play.call("is_running")):
		var ac: Variant = play.call("active_campaign")
		if ac is Dictionary and not str((ac as Dictionary).get("id", "")).is_empty():
			return str(ac["id"])
	var camps := _node("Campaigns")
	if camps == null:
		return ""
	var last := str(App.get_setting("dice_save_campaign", ""))
	var best := ""
	var best_t := ""
	for c: Dictionary in camps.call("list_campaigns"):
		var id := str(c["id"])
		if (camps.call("characters_of_campaign", id) as Array).is_empty():
			continue
		if id == last:
			return id
		var t := str(c.get("updated", c.get("created", "")))
		if best.is_empty() or t > best_t:
			best = id
			best_t = t
	return best


## Party characters of a campaign as save targets (active characters only; status retired / dead skipped).
static func party(campaign_id: String, ability: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var camps := _node("Campaigns")
	if camps == null or campaign_id.is_empty():
		return out
	for ch: Dictionary in camps.call("characters_of_campaign", campaign_id):
		if str(ch.get("status", "active")) != "active":
			continue
		out.append(for_character(ch, ability))
	return out


static func for_character(ch: Dictionary, ability: String, conditions: Variant = null) -> Dictionary:
	var conds: Array = conditions if conditions is Array else (ch.get("conditions", []) if ch.get("conditions") is Array else [])
	var d := SaveBonus.detail(ch, ability, conds)
	var ce := SaveBonus.condition_effect(conds, ability)
	return {"id": "char:" + str(ch.get("id", "")), "character_id": str(ch.get("id", "")), "name": str(ch.get("name", "")),
		"bonus": int(d["bonus"]) + int(ce["penalty"]), "detail": d, "kind": "pc", "hidden": false,
		"penalty": int(ce["penalty"]), "exhaustion": int(ce["exhaustion"]), "exhaustion_assumed": bool(ce["exhaustion_assumed"]),
		"auto_fail": bool(ce["auto_fail"]), "mode": combine_modes(str(d.get("mode", "")), str(ce["mode"])), "reason": str(ce["reason"]),
		"cond_mode": str(ce["mode"]), "feature_mode": str(d.get("mode", "")), "evasion": bool(d.get("evasion", false)),
		"features": (d.get("features", []) as Array).duplicate()}


## Advantage and disadvantage cancel out (SRD 5.2): "adv" + "dis" → "", "" + x → x.
static func combine_modes(a: String, b: String) -> String:
	a = a if a in ["adv", "dis"] else ""
	b = b if b in ["adv", "dis"] else ""
	if a.is_empty():
		return b
	if b.is_empty() or a == b:
		return a
	return ""


## True while Play runs a scene with at least one combatant.
static func has_combatants() -> bool:
	return not _combatant_list().is_empty()


static func _combatant_list() -> Array:
	var play := _node("Play")
	if play == null or not play.has_method("is_running") or not bool(play.call("is_running")):
		return []
	var ini: Variant = play.get("initiative")
	if not (ini is Object):
		return []
	var list: Variant = (ini as Object).get("combatants")
	return list if list is Array else []


## Current combatants (Play's initiative tracker) as save targets; dead ones are left out.
static func combatants(ability: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c: Variant in _combatant_list():
		if c is Dictionary and not bool((c as Dictionary).get("dead", false)):
			out.append(for_combatant(c, ability))
	return out


static func for_combatant(c: Dictionary, ability: String) -> Dictionary:
	var doc := entity_of_combatant(c)
	var conds: Array = c.get("conditions", []) if c.get("conditions") is Array else []
	var d := SaveBonus.detail(doc, ability, conds)
	var ce := SaveBonus.condition_effect(conds, ability)
	return {"id": "cmb:" + str(c.get("id", "")), "combatant_id": str(c.get("id", "")), "character_id": str(c.get("character_id", "")),
		"name": str(c.get("name", "")), "bonus": int(d["bonus"]) + int(ce["penalty"]), "detail": d, "kind": str(c.get("kind", "monster")),
		"penalty": int(ce["penalty"]), "exhaustion": int(ce["exhaustion"]), "exhaustion_assumed": bool(ce["exhaustion_assumed"]),
		"hidden": bool(c.get("hidden", false)), "auto_fail": bool(ce["auto_fail"]),
		"mode": combine_modes(str(d.get("mode", "")), str(ce["mode"])), "reason": str(ce["reason"]),
		"cond_mode": str(ce["mode"]), "feature_mode": str(d.get("mode", "")), "evasion": bool(d.get("evasion", false)),
		"features": (d.get("features", []) as Array).duplicate()}


## The stat document behind a combatant: its character (people/), its library creature, or its compendium
## monster's data — {} when none is known (the bonus is then 0 and the GM types it).
static func entity_of_combatant(c: Dictionary) -> Dictionary:
	var cid := str(c.get("character_id", ""))
	if not cid.is_empty():
		var camps := _node("Campaigns")
		var ch: Variant = camps.call("get_character", cid) if camps != null else {}
		if ch is Dictionary and not (ch as Dictionary).is_empty():
			return ch
	var lib_id := str(c.get("creature_id", ""))
	var lib := _node("Library")
	if not lib_id.is_empty() and lib != null and bool(lib.call("has_item", lib_id)):
		var doc: Variant = lib.call("load_doc", lib_id)
		if doc is Dictionary and not (doc as Dictionary).is_empty():
			return doc
	var cmp_id := str(c.get("compendium_id", ""))
	var comp := _node("Compendium")
	if not cmp_id.is_empty() and comp != null:
		var e: Variant = comp.call("get_entry", cmp_id)
		if e is Dictionary and (e as Dictionary).get("data") is Dictionary:
			return e["data"]
	return {}


## A manual target (the GM types name and bonus).
static func manual(name: String, bonus: int, n: int = 0) -> Dictionary:
	return {"id": "man:%d" % n, "name": name.strip_edges() if not name.strip_edges().is_empty() else I18n.t("Target %d") % (n + 1),
		"bonus": bonus, "detail": {}, "kind": "manual", "hidden": false, "auto_fail": false, "mode": "", "reason": ""}
