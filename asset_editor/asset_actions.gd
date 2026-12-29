class_name AssetActions
extends RefCounted
## Rules live in the workspace, never in the source package. Artwork IDs are
## stable even if the group, cover or a variant's display name changes.

const SLOTS := ["from", "to", "fail"]


static func definition(aid: String) -> Dictionary:
	var g := Library.organizer.group(aid)
	if g.is_empty():
		g = {"id": aid, "name": Library.get_item(aid).get("name", ""), "items": [{"id": aid, "name": Library.get_item(aid).get("name", "")}],
			"actions": Library.organizer.asset_rules(aid)}
	return g


static func rule(title: String = "") -> Dictionary:
	return {"id": Store.new_id(), "name": title, "from": "", "to": "", "fail": "",
		"dc": 0, "bonus": 0, "require": "", "grant": "", "note": "", "sound": "", "loot": "",
		"link": "", "switch_id": "", "switch_op": "toggle", "enabled": true, "once": false}


static func switches(aid: String) -> Array:
	if Library.get_item(aid).get("kind") != "composite":
		return []
	return AssetDoc.switch_defs(Library.load_doc(aid))


static func validate(g: Dictionary, rules: Array, cached_loot := false) -> String:
	var seen := {}
	for a: Dictionary in rules:
		if (a.has("_note") and a.note.is_empty()) or (a.has("_grant") and a.grant.is_empty()):
			return I18n.t("Complete or remove empty effects for “%s”.") % a.name
		if a.name.strip_edges().is_empty():
			return I18n.t("Give every action a name.")
		for slot in SLOTS:
			if not a[slot].is_empty() and (not Library.has_item(a[slot]) or not g.items.any(func(m: Dictionary) -> bool: return m.id == a[slot])):
				return I18n.t("Check the variants for “%s”.") % a.name
		if a.get("switch_id", "") != "":
			for m: Dictionary in g.items:
				var target: String = a.to if a.to != "" else a.from
				if target != "" and m.id != target:
					continue
				if not switches(m.id).any(func(sw: Dictionary) -> bool: return sw.id == a.switch_id):
					return I18n.t("Missing asset switch for “%s”.") % a.name
		if not a.sound.is_empty() and Library.get_item(a.sound).get("kind") != "sound":
			return I18n.t("Missing sound for “%s”.") % a.name
		if not cached_loot and not a.loot.is_empty() and LootTables.get_table(a.loot).is_empty():
			return I18n.t("Choose a loot table for “%s”.") % a.name
		if [a.to, a.sound, a.note, a.loot, a.grant, a.link, a.get("switch_id", "")].all(func(v: String) -> bool: return v.is_empty()):
			return I18n.t("Add an effect to “%s”.") % a.name
		var key: String = a.name.strip_edges().to_lower()
		var sources: Array = seen.get(key, [])
		if sources.has("") or sources.has(a.from) or (a.from == "" and not sources.is_empty()):
			return I18n.t("Duplicate action “%s”.") % a.name
		sources.append(a.from)
		seen[key] = sources
	return ""


static func save(aid: String, rules: Array) -> bool:
	var g := definition(aid)
	if not Library.has_item(aid) or not validate(g, rules).is_empty():
		return false
	if g.items.size() == 1:
		return Library.organizer.put("behaviors", aid, {} if rules.is_empty() else {"actions": rules})
	g.actions = rules
	return Library.organizer.save_group(g)


static func presets() -> Array:
	var chest := I18n.t("Chest")
	var opening := I18n.t("Open")
	var closing := I18n.t("Close")
	var key := I18n.t("Brass key")
	return [
		{"name": chest, "actions": [{"name": opening, "from": 0, "to": 1, "loot": "?"},
			{"name": closing, "from": 1, "to": 0},
			{"name": I18n.t("Force open"), "from": 0, "to": 2, "dc": 14, "loot": "?"},
			{"name": I18n.t("Burn"), "from": 0, "to": 3}]},
		{"name": I18n.t("Locked chest"), "actions": [{"name": opening, "from": 0, "to": 1, "require": key, "loot": "?"},
			{"name": closing, "from": 1, "to": 0}]},
		{"name": I18n.t("Key"), "actions": [{"name": I18n.t("Pick up key"), "grant": key, "once": true}]},
		{"name": I18n.t("Lever"), "lever": true, "actions": [{"name": I18n.t("Pull lever"), "link": "toggle"}]},
		{"name": I18n.t("Door"), "actions": [{"name": opening, "from": 0, "to": 1}, {"name": closing, "from": 1, "to": 0}]},
		{"name": I18n.t("Fireplace"), "actions": [{"name": I18n.t("Ignite"), "from": 1, "to": 0, "link": "on"},
			{"name": I18n.t("Extinguish"), "from": 0, "to": 1, "link": "off"}]},
	]


static func template(name: String, g: Dictionary, rules: Array) -> Dictionary:
	var out := {"name": name, "actions": rules.duplicate(true)}
	for a: Dictionary in out.actions:
		for slot in SLOTS:
			if a[slot] == "":
				a.erase(slot)
			else:
				a[slot] = g.items.find_custom(func(m: Dictionary) -> bool: return m.id == a[slot])
	return out


static func apply_template(g: Dictionary, preset: Dictionary) -> Array:
	var result := []
	var specs: Array = preset.actions
	if preset.get("lever", false) and g.items.size() == 2:
		specs = [{"name": I18n.t("Pull lever"), "from": 0, "to": 1, "link": "on"},
			{"name": I18n.t("Reset lever"), "from": 1, "to": 0, "link": "off"}]
	for spec: Dictionary in specs:
		var a := rule()
		a.merge(spec, true)
		a.id = Store.new_id()
		for slot in SLOTS:
			if spec.has(slot):
				var i := int(spec[slot])
				a[slot] = g.items[i].id if i >= 0 and i < g.items.size() else "?"
		result.append(a)
	return result
static func check_roll(a: Dictionary) -> Dictionary:
	if int(a.dc) == 0:
		return {"ok": true, "text": I18n.t("Success")}
	var die := randi_range(1, 20)
	var total := die + int(a.bonus)
	var ok := total >= int(a.dc)
	return {"ok": ok, "text": "%s · %d %+d = %d · %s %d" % [I18n.t("Success") if ok else I18n.t("Failure"), die, int(a.bonus), total, I18n.t("DC"), int(a.dc)]}
