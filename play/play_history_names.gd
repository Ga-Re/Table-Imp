class_name PlayHistoryNames
extends RefCounted
## What a step of PlayHistory is called: read from the difference of two states, in the words of the GM ("Goblin 2
## moved", "Mira: −5 hit points · Door opened"). At most two things are named.

const FEW := 2


## [title (translated), icon]
static func of(was: Dictionary, now: Dictionary, parts: Dictionary, fog: Dictionary) -> Array:
	var all: Array = []                  # [[title, icon], …], the most telling first
	_fight(all, was["fight"], now["fight"])
	_life(all, was, now, parts)
	_tokens(all, was, now, parts.get("tokens", {}))
	_items(all, was["items"], now["items"])
	_map(all, parts.get("map", {}))
	_pins(all, was["pins"], now["pins"])
	if bool(fog["manual"]):
		var more := false
		for lid: String in fog["levels"]:
			var pair: Array = fog["levels"][lid]
			more = more or pair[1].revealed > pair[0].revealed
		all.append([I18n.t("Fog uncovered") if more else I18n.t("Fog drawn"), "cloud-fog"])
	if parts.has("sight"):
		var x: Dictionary = parts["sight"][0]
		var y: Dictionary = parts["sight"][1]
		if x["los"] != y["los"]:
			all.append([I18n.t("Line of sight on") if y["los"] else I18n.t("Line of sight off"), "eye"])
		else:
			all.append([I18n.t("Fog settings"), "cloud-fog"])
	if parts.has("env"):
		all.append([I18n.t("Light of the scene"), "moon"])
	if all.is_empty() and parts.has("flow"):
		all.append([I18n.t("Trigger"), "zap"])
	if all.is_empty():
		all.append([I18n.t("Placed pictures"), "image"])
	var out := PackedStringArray()
	for e: Array in all.slice(0, FEW):
		out.append(str(e[0]))
	return [" · ".join(out) + (" …" if all.size() > FEW else ""), all[0][1]]


## "Goblin" · "Goblin, Ogre" · "5 figures"
static func who(names: Array) -> String:
	if names.size() <= FEW:
		return ", ".join(PackedStringArray(names))
	return I18n.t("%d figures") % names.size()


static func _title(d: Dictionary) -> String:
	var n := str(d.get("name", "")).strip_edges()
	return n if not n.is_empty() else I18n.t("Figure")


static func _by_id(fight: Dictionary) -> Dictionary:
	var out := {}
	for c: Dictionary in fight["combatants"]:
		out[str(c["id"])] = c
	return out


static func _fight(all: Array, a: Dictionary, b: Dictionary) -> void:
	if int(a["round"]) == 0 and int(b["round"]) > 0:
		all.append([I18n.t("Fight started"), "swords"])
		return
	if int(a["round"]) > 0 and int(b["round"]) == 0:
		all.append([I18n.t("Fight ended"), "swords"])
		return
	var x := _by_id(a)
	var y := _by_id(b)
	var came: Array = []
	var gone: Array = []
	for id: String in y:
		if not x.has(id):
			came.append(_title(y[id]))
	for id: String in x:
		if not y.has(id):
			gone.append(_title(x[id]))
	if not came.is_empty():
		all.append([I18n.t("Into the fight: %s") % who(came), "swords"])
	if not gone.is_empty():
		all.append([I18n.t("Out of the fight: %s") % who(gone), "swords"])
	var at := func(f: Dictionary) -> String: return str(f["combatants"][f["turn"]]["id"]) if int(f["turn"]) >= 0 and int(f["turn"]) < (f["combatants"] as Array).size() else ""
	var turn: String = at.call(b)
	if not turn.is_empty() and turn != at.call(a) or int(a["round"]) != int(b["round"]):
		all.append([I18n.t("Turn: %s") % _title(y.get(turn, {})), "chevron-right"])
	elif came.is_empty() and gone.is_empty() and x.keys() != y.keys():
		all.append([I18n.t("Order of the fight"), "list"])


## Hit points and conditions: through the combatant, else the figure on the map, else the character sheet.
static func _life(all: Array, was: Dictionary, now: Dictionary, parts: Dictionary) -> void:
	var pairs: Array = []
	var seen := {}
	var x := _by_id(was["fight"])
	var y := _by_id(now["fight"])
	for id: String in y:
		if x.has(id):
			pairs.append([x[id], y[id]])
			seen[str(y[id]["token_id"])] = true
			seen[str(y[id]["character_id"])] = true
	seen.erase("")
	for id: String in parts.get("tokens", {}):
		var t: Dictionary = (now["tokens"] as Dictionary).get(id, {})
		var o: Dictionary = (was["tokens"] as Dictionary).get(id, {})
		if not t.is_empty() and not o.is_empty() and not seen.has(id) and not seen.has(str(t["d"].get("character_id", "-"))):
			pairs.append([o["d"], t["d"]])
	for cid: String in parts.get("sheets", {}):
		var s: Array = parts["sheets"][cid]
		if s[0].get("death_saves") != s[1].get("death_saves") and s[0].get("hp") == s[1].get("hp"):
			all.append([I18n.t("%s: death save") % _title(Campaigns.get_character(cid)), "heart-pulse"])
	var hp: Array = []
	var conds: Array = []
	for p: Array in pairs:
		var o: Dictionary = p[0]
		var n: Dictionary = p[1]
		var d := Store.i(n.get("hp", 0)) + Store.i(n.get("hp_temp", 0)) - Store.i(o.get("hp", 0)) - Store.i(o.get("hp_temp", 0))
		if d != 0:
			hp.append([_title(n), d])
		for c: Variant in _conditions(n):
			if not _conditions(o).has(c):
				conds.append(I18n.t("%s: %s##on") % [_title(n), PlayPanel.condition_label(str(c))])
		for c: Variant in _conditions(o):
			if not _conditions(n).has(c):
				conds.append(I18n.t("%s: %s over") % [_title(n), PlayPanel.condition_label(str(c))])
	if hp.size() == 1:
		all.append([I18n.t("%s: %s hit points") % [hp[0][0], ("+%d" if hp[0][1] > 0 else "−%d") % absi(hp[0][1])], "heart-pulse"])
	elif hp.size() > 1:
		all.append([I18n.t("Hit points: %s") % who(hp.map(func(e: Array) -> String: return e[0])), "heart-pulse"])
	if conds.size() == 1:
		all.append([conds[0], "activity"])
	elif conds.size() > 1:
		all.append([I18n.t("%d conditions changed") % conds.size(), "activity"])


static func _conditions(d: Dictionary) -> Array:
	var out: Array = (d.get("conditions", []) as Array).duplicate() if d.get("conditions") is Array else []
	if bool(d.get("concentration", false)) and not out.has("Concentration"):
		out.append("Concentration")
	return out


static func _tokens(all: Array, was: Dictionary, now: Dictionary, toks: Dictionary) -> void:
	var lists := {"came": [], "gone": [], "level": [], "moved": [], "hidden": [], "shown": [], "other": []}
	for id: String in toks:
		var e: Dictionary = toks[id]
		if e.has("whole"):
			if (e["whole"][0] as Dictionary).is_empty():
				lists["came"].append(_title(e["whole"][1]["d"]))
			else:
				lists["gone"].append(_title(e["whole"][0]["d"]))
			continue
		var t: Dictionary = now["tokens"][id]["d"]
		var a: Dictionary = e["a"]
		var keys: Array = PlayHistory._keys(a, e["b"])
		if e["level"][0] != e["level"][1]:
			lists["level"].append(_title(t))
		elif keys.has("pos"):
			if str(t.get("attached_to", "")).is_empty() or not toks.has(str(t["attached_to"])):
				lists["moved"].append(_title(t))
		elif keys.has("hidden"):
			lists["hidden" if bool(t.get("hidden", false)) else "shown"].append(_title(t))
		elif not keys.all(func(k: Variant) -> bool: return str(k) in ["hp", "hp_max", "hp_temp", "conditions", "death_saves"]):
			lists["other"].append(_title(t))
	for def: Array in [["came", I18n.t("%s placed"), "user-plus"], ["gone", I18n.t("%s removed"), "trash-2"], ["level", I18n.t("%s: other level"), "layers"],
			["moved", I18n.t("%s moved"), "move"], ["hidden", I18n.t("%s hidden"), "eye-off"], ["shown", I18n.t("%s visible"), "eye"], ["other", I18n.t("%s changed"), "pencil"]]:
		if not (lists[def[0]] as Array).is_empty():
			all.append([str(def[1]) % who(lists[def[0]]), def[2]])


static func _items(all: Array, a: Dictionary, b: Dictionary) -> void:
	var came: Array = []
	var gone: Array = []
	var moved: Array = []
	var other: Array = []
	for id: String in b:
		if not a.has(id):
			came.append(b[id]["name"])
		elif a[id]["pos"] != b[id]["pos"]:
			moved.append(b[id]["name"])
		elif a[id]["all"] != b[id]["all"]:
			other.append(b[id]["name"])
	for id: String in a:
		if not b.has(id):
			gone.append(a[id]["name"])
	for def: Array in [[came, I18n.t("%s placed")], [gone, I18n.t("%s removed")], [moved, I18n.t("%s moved")], [other, I18n.t("%s changed")]]:
		if not (def[0] as Array).is_empty():
			var names: Array = def[0]
			all.append([str(def[1]) % (", ".join(PackedStringArray(names)) if names.size() <= FEW else I18n.t("%d pictures") % names.size()), "image"])


static func _map(all: Array, maps: Dictionary) -> void:
	for lid: String in maps:
		var l: Dictionary = maps[lid]
		var types: Dictionary = l.get("door_types", {})
		if not types.is_empty():
			all.append([I18n.t("Secret door found"), "door-open"])
		for id: String in (l.get("doors", {}) as Dictionary):
			match int(l["doors"][id][1]):
				Model.DOOR_OPEN: all.append([I18n.t("Door opened"), "door-open"])
				Model.DOOR_LOCKED: all.append([I18n.t("Door locked"), "lock"])
				_: all.append([I18n.t("Door closed"), "door-closed"])
			break
		for id: String in (l.get("lights", {}) as Dictionary):
			all.append([I18n.t("Light on") if bool(l["lights"][id][1]) else I18n.t("Light off"), "lightbulb"])
			break
		for id: String in (l.get("regions", {}) as Dictionary):
			all.append([I18n.t("Area uncovered") if bool(l["regions"][id][1]) else I18n.t("Area hidden"), "cloud-fog"])
			break
		if l.has("roofs"):
			all.append([I18n.t("Roof"), "house"])
		if l.has("sounds"):
			all.append([I18n.t("Sound on the map"), "volume-2"])
		if l.has("switches") or (l.has("light_anim_off") and not l.has("lights")):
			all.append([I18n.t("Object switched"), "zap"])


static func _pins(all: Array, a: Dictionary, b: Dictionary) -> void:
	if a == b:
		return
	var x := _pin_names(a)
	var y := _pin_names(b)
	for id: String in y:
		if not x.has(id):
			all.append([I18n.t("%s placed") % y[id], "map-pin"])
			return
	for id: String in x:
		if not y.has(id):
			all.append([I18n.t("%s removed") % x[id], "map-pin"])
			return
	all.append([I18n.t("Marker changed"), "map-pin"])


static func _pin_names(p: Dictionary) -> Dictionary:
	var out := {}
	for l: Dictionary in p.values():
		for key: String in PlayPins.KEYS.values():
			for d: Dictionary in l[key]:
				var n := str(d.get("name", d.get("title", "")))
				out[str(d["id"])] = n if not n.is_empty() else (I18n.t("Sound") if key == "sounds" else I18n.t("Marker"))
	return out
