class_name PlaySaves
extends RefCounted
## playgap (wave 8): saving throws in Play for the TARGETED tokens (dice/ dicegap API: SaveTargets, DiceTray.roll_saves).
##
## A save link of a stat block in Play ("DC 13 Dexterity saving throw … 8d6 fire damage, half on a success") rolls at
## once for the tokens it is aimed at, each with its real save bonus (character sheet / library creature / compendium
## monster, conditions, SRD 5.2 class features — SaveBonus via SaveTargets):
##   * the tokens inside the measuring template on the map (circle / cone / cube / line — "M", drag the area), else
##   * the selected token.
## Without a target (or for a "spell save DC" without an ability) the dice tray's target picker opens as before.
## The result card in the play view lists every token with d20 + bonus = total, success / failure and the damage it
## takes (half on a success when the effect says so; Evasion …); "Apply damage" subtracts it from each token's HP
## (initiative combatant → token + character sheet, else the token / sheet), once.
## The rolls themselves are recorded by the dice tray (history, session log, public groups on the TV — hidden tokens
## stay GM-only, see DiceTray.roll_saves).

## The source of the targets lives on the Play autoload: `Play.save_target_source` (Callable -> PackedStringArray of
## token ids; the play view sets the bound method PlayTools.save_targets). playgap-fix: it used to be a STATIC var here
## holding a lambda — a lambda in a static var outlives the GDScript runtime at exit and aborted every process that had
## built the Play view (libc++abi "recursive_mutex lock failed", rc 134, also on app quit). Never keep a Callable in a
## static var.


## Token ids a save link applies to right now (template, else the selected token). Dead combatants are left out.
static func target_tokens() -> PackedStringArray:
	var out := PackedStringArray()
	if not Play.has_map():
		return out
	var src: Callable = Play.save_target_source
	if src.is_valid():
		var v: Variant = src.call()
		if v is PackedStringArray or v is Array:
			for id in v:
				out.append(str(id))
	if out.is_empty() and not Play.selected_token.is_empty() and not Play.find_token(Play.selected_token).is_empty():
		out.append(Play.selected_token)
	var alive := PackedStringArray()
	for id in out:
		var c := Play.initiative.find_by_token(id)
		if not c.is_empty() and bool(c.get("dead", false)):
			continue
		if not alive.has(id):
			alive.append(id)
	return alive


## Save target (SaveTargets format) for a token: its combatant when it has one (live conditions, kind), else the
## token's own character / creature. id "cmb:<combatant id>" or "tok:<token id>", plus token_id.
static func target_for_token(token_id: String, ability: String) -> Dictionary:
	var c := Play.initiative.find_by_token(token_id)
	var t: Dictionary
	if not c.is_empty():
		t = SaveTargets.for_combatant(c, ability)
	else:
		var tok := Play.find_token_any(token_id)
		if tok.is_empty():
			return {}
		var conds: Array = (tok.get("conditions", []) as Array).duplicate() if tok.get("conditions") is Array else []
		var probe := {"id": token_id, "name": str(tok.get("name", "")), "character_id": str(tok.get("character_id", "")),
			"creature_id": str(tok.get("creature_id", "")), "compendium_id": str(tok.get("compendium_id", "")),
			"conditions": conds, "kind": str(tok.get("kind", "monster")), "hidden": bool(tok.get("hidden", false))}
		t = SaveTargets.for_combatant(probe, ability)
		t["id"] = "tok:" + token_id
		t.erase("combatant_id")
	t["token_id"] = token_id
	return t


## Can this save link be rolled for tokens? (needs a DC and an ability; a bare "spell save DC" asks the picker)
static func rollable(payload: Dictionary) -> bool:
	return str(payload.get("k", "")) == "save" and int(payload.get("dc", 0)) > 0 and not SaveBonus.ability_key(str(payload.get("ab", ""))).is_empty()


## Roll the save of a link payload ({k "save", dc, ab, l, w, d, h}) for tokens. mods {adv, dis} (⇧ / ⌥ on the link).
## Returns DiceTray.roll_saves()'s result + {token_ids, payload, applied: false} ({ok: false, error} on failure).
static func roll(payload: Dictionary, token_ids: PackedStringArray, mods: Dictionary = {}, opts: Dictionary = {}) -> Dictionary:
	var ab := SaveBonus.ability_key(str(payload.get("ab", "")))
	if ab.is_empty():
		return {"ok": false, "error": I18n.t("This save names no ability – pick it in the dice tray.")}
	var targets: Array = []
	var ids := PackedStringArray()
	var click := ""
	if bool(mods.get("adv", false)) != bool(mods.get("dis", false)):
		click = "adv" if bool(mods.get("adv", false)) else "dis"
	for id in token_ids:
		var t := target_for_token(id, ab)
		if t.is_empty():
			continue
		t.erase("detail")
		if not click.is_empty():
			t["click_mode"] = click
			t["mode"] = DiceEngine.save_mode(t)
		targets.append(t)
		ids.append(id)
	if targets.is_empty():
		return {"ok": false, "error": I18n.t("Select who makes the save.")}
	var dl: Array = payload.get("d", []) if payload.get("d") is Array else []
	var parts := PackedStringArray()
	for f: Variant in dl:
		parts.append(str(f))
	var o := {"label": str(payload.get("l", "")), "who": str(payload.get("w", "")), "damage": " + ".join(parts),
		"half": bool(payload.get("h", false)), "payload": payload, "open": false}
	for k: String in opts:
		o[k] = opts[k]
	var res := DiceTray.roll_saves(int(payload.get("dc", 10)), ab, targets, o)
	res["token_ids"] = ids
	res["payload"] = payload.duplicate(true)
	res["ability"] = ab
	res["dc"] = int(payload.get("dc", 10))
	res["applied"] = false
	return res


## Token id of a save entry ({id: "cmb:…" | "tok:…"}).
static func token_of(entry: Dictionary) -> String:
	var id := str(entry.get("id", ""))
	if id.begins_with("tok:"):
		return id.trim_prefix("tok:")
	if id.begins_with("cmb:"):
		var c := Play.initiative.find(id.trim_prefix("cmb:"))
		return str(c.get("token_id", ""))
	return ""


## Subtract each saver's damage from its HP (combatant → token + sheet; else token / sheet). Once per result.
## only: token ids to apply to ([] = all). Returns the number of tokens that took damage.
static func apply_damage(res: Dictionary, only: Array = []) -> int:
	if bool(res.get("applied", false)) or not bool(res.get("ok", false)):
		return 0
	var n := 0
	for e: Variant in res.get("saves", []):
		if not (e is Dictionary):
			continue
		var dmg := int((e as Dictionary).get("damage", -1))
		if dmg <= 0:
			continue
		var id := str(e.get("id", ""))
		var tid := token_of(e)
		if not only.is_empty() and not only.has(tid):
			continue
		if id.begins_with("cmb:") and not Play.initiative.find(id.trim_prefix("cmb:")).is_empty():
			Play.initiative.damage(id.trim_prefix("cmb:"), dmg)
			n += 1
		elif not tid.is_empty() and not Play.find_token(tid).is_empty():
			Play.token_add_hp(tid, -dmg)
			n += 1
	res["applied"] = true
	return n


## Play's stat-block links: a save link with targets rolls for them and the result appears in the play view
## (Play.saves_rolled); everything else goes to the dice tray (DiceTray.handle_meta). Returns true when handled.
static func handle_meta(meta: Variant) -> bool:
	var p := DiceText.payload(meta)
	if p.is_empty():
		return false
	if Play.is_running() and rollable(p):
		var ids := PackedStringArray()
		# the creature whose stat block forces the save (the selected attacker) does not save against itself
		var who := str(p.get("w", ""))
		for id in target_tokens():
			if who.is_empty() or str(Play.find_token(id).get("name", "")) != who:
				ids.append(id)
		if not ids.is_empty():
			var res := roll(p, ids, DiceTray.current_mods())
			if bool(res.get("ok", false)):
				Play.saves_rolled.emit(res)
				return true
			App.toast(str(res.get("error", "")), "warning")
	return DiceTray.handle_meta(meta)
