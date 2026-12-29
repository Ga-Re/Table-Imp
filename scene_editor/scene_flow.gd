class_name SceneFlow
extends RefCounted
## The flow of a scene: "when → then" triggers (scene.triggers, user decision 5). Pure and static (no tree access): the
## model helpers, plain-language descriptions, validation, area hit tests and the event matcher. Play (P7) and the scene
## editor's test figure / dry run (P6) feed events into a SceneFlowRunner, which runs the effects through a host.
##
## TRIGGER {id, name, enabled, mode: "auto" | "confirm" | "manual", once, when: [condition], then: [effect]}
##   the conditions are alternatives (any one fires the trigger); the effects run in order.
## CONDITIONS {type: "enter_area", area_id, who: "pc" | "any"} | {type: "round", round} | {type: "manual"} |
##   {type: "combat_end"} | {type: "combat_start"} | {type: "time", phase: dawn|day|dusk|night} | {type: "scene_start"}
## EFFECTS {type: "read_aloud", text} | {type: "handout", handout_id} | {type: "music", sound_id} |
##   {type: "sound", sound_id (library) | map_sound_id (a sound source of the map)} | {type: "light", light_id, on} |
##   {type: "door", door_id, state: 0 closed | 1 open | 2 locked} | {type: "trap", save, dc, damage, damage_type, half,
##   detect_skill, detect_dc} | {type: "group_appears", group_id} | {type: "start_combat"} |
##   {type: "reveal_area", area_id} | {type: "gm_note", text} |
##   {type: "weather", kind (WeatherKinds), way: now | slow | front, only_scene (false: the calendar changes too)} |
##   {type: "room_light", mood ("" = leave it, "@scene" = back to the scene's own), effect ("" = none)}   lights in the room (extension)
## EVENTS {type: "enter_area", area_id, token: {kind, …}} | {type: "round", round, from?} | {type: "combat_end"} |
##   {type: "combat_start"} | {type: "time", phase} | {type: "scene_start"} | {type: "manual", trigger_id}
##
##   SceneFlow.new_trigger(name, when_type) / new_condition(type) / new_effect(type) / normalize(t) / normalize_all(list)
##   SceneFlow.find(list, id) / areas_with_triggers(list) / triggers_of_area(list, id) / remap_refs(list, ids) / is_dice(t)
##   SceneFlow.describe_condition(c, names) / describe_when(t, names) / describe_effect(fx, names) / describe_then(t, names)
##   SceneFlow.names_from(scene, doc) -> {areas, groups, lights, doors, map_sounds, handouts, sounds}
##   SceneFlow.validate(t, names) -> [problem]            # English sources, translated
##   SceneFlow.areas_at(doc, level, pos) / areas_entered(doc, level, from, to) -> [area ids]
##   SceneFlow.matches(triggers, event, fired, never) -> [trigger]   # ("match" is a GDScript keyword)

const MODES: Array[String] = ["auto", "confirm", "manual"]
const MODE_LABELS := {"auto": "Automatic", "confirm": "With confirmation", "manual": "By hand"}
const MODE_HELP := {
	"auto": "Happens at once, without a question.",
	"confirm": "In play a question appears – you decide.",
	"manual": "Only through its button in the play view.",
}
const WHEN_TYPES: Array[String] = ["enter_area", "round", "manual", "combat_end", "combat_start", "time", "scene_start"]
## The quick chips of "+ Trigger" (in this order) — the other conditions are picked in the card's editor.
const QUICK_WHEN: Array[String] = ["enter_area", "round", "manual", "combat_end", "time"]
const WHEN_LABELS := {
	"enter_area": "Area entered", "round": "Round reached", "manual": "By hand", "combat_end": "Combat ends",
	"combat_start": "Combat starts", "time": "Time of day", "scene_start": "Scene starts",
}
const WHEN_ICONS := {
	"enter_area": "footprints", "round": "repeat", "manual": "hand", "combat_end": "flag", "combat_start": "swords",
	"time": "moon", "scene_start": "play",
}
const THEN_TYPES: Array[String] = ["read_aloud", "handout", "music", "sound", "weather", "room_light", "light", "door", "trap", "group_appears",
	"start_combat", "reveal_area", "gm_note"]
const THEN_LABELS := {
	"read_aloud": "Show read-aloud text", "handout": "Show handout", "music": "Play music", "sound": "Play sound",
	"light": "Switch light", "door": "Door state", "trap": "Trap", "group_appears": "Group appears",
	"start_combat": "Start combat", "reveal_area": "Reveal area", "gm_note": "Note for the GM", "weather": "Weather", "room_light": "Light in the room",
}
const THEN_ICONS := {
	"read_aloud": "scroll", "handout": "image", "music": "music", "sound": "volume-2", "light": "lightbulb",
	"door": "door-open", "trap": "triangle-alert", "group_appears": "users", "start_combat": "swords",
	"reveal_area": "eye", "gm_note": "notebook-pen", "weather": "cloud-rain", "room_light": "lamp",
}
const PHASES: Array[String] = ["dawn", "day", "dusk", "night"]
const PHASE_LABELS := {"dawn": "Dawn", "day": "Day", "dusk": "Dusk", "night": "Night"}   # = CampaignCalendar.PHASE_LABELS
const PHASE_BEGINS := {"dawn": "Dawn begins", "day": "Day begins", "dusk": "Dusk begins", "night": "Night begins"}
const PHASE_ICONS := {"dawn": "sunrise", "day": "sun", "dusk": "sunrise", "night": "moon"}
const WHO := ["pc", "any"]
const SAVES: Array[String] = ["str", "dex", "con", "int", "wis", "cha"]
const SAVE_LABELS := {"str": "STR", "dex": "DEX", "con": "CON", "int": "INT", "wis": "WIS", "cha": "CHA"}
const ABILITY_NAMES := {"str": "Strength", "dex": "Dexterity", "con": "Constitution", "int": "Intelligence",
	"wis": "Wisdom", "cha": "Charisma"}
## Skills that find a trap: skill -> [label, ability].
const DETECT_SKILLS := {
	"perception": ["Perception", "wis"], "investigation": ["Investigation", "int"], "insight": ["Insight", "wis"],
	"survival": ["Survival", "wis"], "arcana": ["Arcana", "int"], "nature": ["Nature", "int"],
}
const DAMAGE_TYPES: Array[String] = ["acid", "bludgeoning", "cold", "fire", "force", "lightning", "necrotic",
	"piercing", "poison", "psychic", "radiant", "slashing", "thunder"]
const DAMAGE_LABELS := {
	"acid": "Acid##damage", "bludgeoning": "Bludgeoning##damage", "cold": "Cold##damage", "fire": "Fire##damage",
	"force": "Force##damage", "lightning": "Lightning##damage", "necrotic": "Necrotic##damage",
	"piercing": "Piercing##damage", "poison": "Poison##damage", "psychic": "Psychic##damage",
	"radiant": "Radiant##damage", "slashing": "Slashing##damage", "thunder": "Thunder##damage",
}
const DOOR_STATES := {0: "Closed##door", 1: "Open##door", 2: "Locked##door"}
## Figure kinds that count as "a player character" for enter_area (the party marker stands for the party).
const PC_KINDS: Array[String] = ["pc", "marker"]
## Keys of conditions / effects that refer to other things (remap_refs).
const REF_KEYS: Array[String] = ["area_id", "handout_id", "group_id", "light_id", "door_id", "sound_id", "map_sound_id"]
const _DICE := "^\\s*(\\d+\\s*[dDwW]\\s*\\d+|\\d+)(\\s*[+-]\\s*(\\d+\\s*[dDwW]\\s*\\d+|\\d+))*\\s*$"

# ================================================================ model

## A new trigger with one condition of `when_type` ("" = none yet). Mode: entering an area asks first (confirm), a
## trigger by hand waits for its button (manual), the others run at once (auto).
static func new_trigger(name: String = "", when_type: String = "manual") -> Dictionary:
	var mode := "auto"
	if when_type == "enter_area":
		mode = "confirm"
	elif when_type == "manual":
		mode = "manual"
	var t := {"id": Store.new_id(), "name": name if not name.is_empty() else I18n.t("New trigger"), "enabled": true,
		"mode": mode, "once": true, "when": [], "then": []}
	if WHEN_TYPES.has(when_type):
		(t["when"] as Array).append(new_condition(when_type))
	return t


static func new_condition(type: String) -> Dictionary:
	match type:
		"enter_area":
			return {"type": type, "area_id": "", "who": "pc"}
		"round":
			return {"type": type, "round": 1}
		"time":
			return {"type": type, "phase": "night"}
	return {"type": type}


static func new_effect(type: String) -> Dictionary:
	match type:
		"read_aloud", "gm_note":
			return {"type": type, "text": ""}
		"handout":
			return {"type": type, "handout_id": ""}
		"music":
			return {"type": type, "sound_id": ""}
		"sound":
			return {"type": type, "sound_id": "", "map_sound_id": ""}
		"light":
			return {"type": type, "light_id": "", "on": true}
		"door":
			return {"type": type, "door_id": "", "state": 1}
		"trap":
			return {"type": type, "save": "dex", "dc": 12, "damage": "2d6", "damage_type": "bludgeoning", "half": true,
				"detect_skill": "perception", "detect_dc": 14}
		"group_appears":
			return {"type": type, "group_id": ""}
		"reveal_area":
			return {"type": type, "area_id": ""}
		"weather":
			return {"type": type, "kind": "rain", "way": "slow", "only_scene": false}
		"room_light":
			return {"type": type, "mood": "", "effect": ""}
	return {"type": type}


## A trigger loaded from a file with every key it needs (in place; returns it). Unknown condition / effect types stay
## (a newer app version may know them) but never match / run.
static func normalize(t: Dictionary) -> Dictionary:
	if str(t.get("id", "")).is_empty():
		t["id"] = Store.new_id()
	if not (t.get("name") is String):
		t["name"] = str(t.get("name", ""))
	if not (t.get("enabled") is bool):
		t["enabled"] = bool(t.get("enabled", true))
	if not MODES.has(str(t.get("mode", ""))):
		t["mode"] = "auto"
	if not (t.get("once") is bool):
		t["once"] = bool(t.get("once", true))
	for k: String in ["when", "then"]:
		if not (t.get(k) is Array):
			t[k] = []
	var when: Array = t["when"]
	for i in when.size():
		if when[i] is Dictionary:
			Model.fill(when[i], new_condition(str((when[i] as Dictionary).get("type", ""))))
	var then: Array = t["then"]
	for i in then.size():
		if then[i] is Dictionary:
			Model.fill(then[i], new_effect(str((then[i] as Dictionary).get("type", ""))))
	t["when"] = when.filter(func(c: Variant) -> bool: return c is Dictionary)
	t["then"] = then.filter(func(fx: Variant) -> bool: return fx is Dictionary)
	return t


## Every trigger of a list normalized (in place); non-dictionaries are dropped. Returns the list.
static func normalize_all(list: Array) -> Array:
	var clean: Array = list.filter(func(t: Variant) -> bool: return t is Dictionary)
	for t: Dictionary in clean:
		normalize(t)
	list.assign(clean)
	return list


## The trigger with `id` in `list` ({} = none).
static func find(list: Array, id: String) -> Dictionary:
	for t: Variant in list:
		if t is Dictionary and str((t as Dictionary).get("id", "")) == id:
			return t
	return {}


## Ids of the areas (regions) that fire triggers (enter_area conditions; reveal_area targets are not counted) — lightning
## badges. triggers_of_area() also lists the triggers that reveal an area.
static func areas_with_triggers(list: Array) -> Dictionary:
	var out := {}
	for t: Variant in list:
		if not (t is Dictionary):
			continue
		for c: Variant in (t as Dictionary).get("when", []):
			if c is Dictionary and str((c as Dictionary).get("type", "")) == "enter_area" and not str((c as Dictionary).get("area_id", "")).is_empty():
				out[str((c as Dictionary)["area_id"])] = true
	return out


## The triggers that use an area (enter_area condition or reveal_area effect).
static func triggers_of_area(list: Array, area_id: String) -> Array:
	return list.filter(func(t: Variant) -> bool:
		if not (t is Dictionary):
			return false
		for c: Variant in (t as Dictionary).get("when", []):
			if c is Dictionary and str((c as Dictionary).get("area_id", "")) == area_id:
				return true
		for fx: Variant in (t as Dictionary).get("then", []):
			if fx is Dictionary and str((fx as Dictionary).get("area_id", "")) == area_id:
				return true
		return false)


## Point the references of the triggers' conditions / effects (area_id, handout_id, group_id, light_id, door_id,
## sound_id, map_sound_id) at new ids (in place): `ids` = {old id: new id} — for copies of a scene whose handouts /
## groups got new ids. Returns the number of changed references.
static func remap_refs(list: Array, ids: Dictionary) -> int:
	var n := 0
	for t: Variant in list:
		if not (t is Dictionary):
			continue
		for part: String in ["when", "then"]:
			for e: Variant in (t as Dictionary).get(part, []):
				if not (e is Dictionary):
					continue
				for k: String in REF_KEYS:
					var v := str((e as Dictionary).get(k, ""))
					if not v.is_empty() and ids.has(v):
						(e as Dictionary)[k] = str(ids[v])
						n += 1
	return n


## Something the triggers point at was deleted (an area, a group): conditions / effects whose `key` (area_id, group_id …)
## is in `ids` ({id: true}) go (in place); a trigger left without any condition or without any effect by that goes as a
## whole. Returns the number of conditions / effects / triggers removed (0 = nothing pointed at them).
static func drop_refs(list: Array, key: String, ids: Dictionary) -> int:
	var n := 0
	for i in range(list.size() - 1, -1, -1):
		var t: Variant = list[i]
		if not (t is Dictionary):
			continue
		var emptied := false
		for part: String in ["when", "then"]:
			if not ((t as Dictionary).get(part) is Array):
				continue
			var arr: Array = (t as Dictionary)[part]
			var had := arr.size()
			var rest: Array = arr.filter(func(e: Variant) -> bool:
				return not (e is Dictionary and ids.has(str((e as Dictionary).get(key, "")))))
			if rest.size() < had:
				n += had - rest.size()
				arr.assign(rest)
				if rest.is_empty():
					emptied = true
		if emptied:
			list.remove_at(i)
			n += 1
	return n


## Is the damage text a dice expression ("2d6", "1d8 + 2", "3", "2W6")?
static func is_dice(text: String) -> bool:
	var re := RegEx.create_from_string(_DICE)
	return re.search(text) != null

# ================================================================ names

## Display names the descriptions use: {areas, groups, lights, doors, map_sounds, handouts, sounds: {id: name}} from
## the scene record and its composed map document (every level). Library sound names come from the Library when it is
## there (headless-safe without it).
static func names_from(scene: Dictionary, doc: Dictionary) -> Dictionary:
	var out := {"areas": {}, "groups": {}, "lights": {}, "doors": {}, "map_sounds": {}, "handouts": {}, "sounds": {}}
	if not doc.is_empty():
		var lids: Array = Array(MapLevels.ids(doc))
		if lids.is_empty():
			lids = [""]
		for lid: String in lids:
			var data: Dictionary = MapLevels.data_of(doc, lid) if not lid.is_empty() else doc
			for r: Variant in data.get("regions", []):
				if r is Dictionary:
					(out["areas"] as Dictionary)[str((r as Dictionary).get("id", ""))] = _name_or(r, "name", I18n.t("Area"))
			for l: Variant in data.get("lights", []):
				if l is Dictionary:
					(out["lights"] as Dictionary)[str((l as Dictionary).get("id", ""))] = _name_or(l, "name", I18n.t("Light"))
			for w: Variant in data.get("walls", []):
				if w is Dictionary and int((w as Dictionary).get("door", 0)) != 0:
					(out["doors"] as Dictionary)[str((w as Dictionary).get("id", ""))] = _name_or(w, "name", I18n.t("Door"))
			for s: Variant in data.get("sounds", []):
				if s is Dictionary:
					(out["map_sounds"] as Dictionary)[str((s as Dictionary).get("id", ""))] = _name_or(s, "name", I18n.t("Sound source"))
	for g: Variant in scene.get("groups", []):
		if g is Dictionary:
			(out["groups"] as Dictionary)[str((g as Dictionary).get("id", ""))] = _name_or(g, "name", I18n.t("Group##noun"))
	for h: Variant in scene.get("handouts", []):
		if h is Dictionary:
			(out["handouts"] as Dictionary)[str((h as Dictionary).get("id", ""))] = _name_or(h, "title", I18n.t("Handout"))
	var lib: Node = _library()
	if lib != null:
		var ids: Array = []
		ids.append_array(scene.get("playlist", []))
		ids.append(str(scene.get("combat_music", "")))
		for t: Variant in scene.get("triggers", []):
			if t is Dictionary:
				for fx: Variant in (t as Dictionary).get("then", []):
					if fx is Dictionary and not str((fx as Dictionary).get("sound_id", "")).is_empty():
						ids.append(str((fx as Dictionary)["sound_id"]))
		for id: Variant in ids:
			var it: Variant = lib.call("get_item", str(id)) if not str(id).is_empty() else {}
			if it is Dictionary and not (it as Dictionary).is_empty():
				(out["sounds"] as Dictionary)[str(id)] = str((it as Dictionary).get("name", ""))
	return out


static func _name_or(d: Dictionary, key: String, fallback: String) -> String:
	var n := str(d.get(key, "")).strip_edges()
	return n if not n.is_empty() else fallback


static func _library() -> Node:
	var ml := Engine.get_main_loop()
	return (ml as SceneTree).root.get_node_or_null("Library") if ml is SceneTree else null


static func _lookup(names: Dictionary, group: String, id: String, fallback: String) -> String:
	var n := str((names.get(group, {}) as Dictionary).get(id, "")) if names.get(group) is Dictionary else ""
	if not n.is_empty():
		return n
	return fallback if not id.is_empty() else I18n.t("(not chosen)")

# ================================================================ descriptions (English sources, translated)

## One condition in words: "A player character enters “East bank”", "Round 3 reached", "Night begins" …
static func describe_condition(c: Dictionary, names: Dictionary = {}) -> String:
	match str(c.get("type", "")):
		"enter_area":
			var area := _lookup(names, "areas", str(c.get("area_id", "")), I18n.t("Area"))
			if str(c.get("who", "pc")) == "any":
				return I18n.t("Any figure enters “%s”") % area
			return I18n.t("A player character enters “%s”") % area
		"round":
			return I18n.t("Round %d reached") % maxi(1, int(c.get("round", 1)))
		"manual":
			return I18n.t("By hand")
		"combat_end":
			return I18n.t("Combat ends")
		"combat_start":
			return I18n.t("Combat starts")
		"time":
			return I18n.t(str(PHASE_BEGINS.get(str(c.get("phase", "")), "Time of day")))
		"scene_start":
			return I18n.t("The scene starts")
	return I18n.t("Unknown condition")


## All conditions of a trigger ("By hand or round 3 reached"); "" when it has none.
static func describe_when(t: Dictionary, names: Dictionary = {}) -> String:
	var parts: Array[String] = []
	for c: Variant in t.get("when", []):
		if c is Dictionary:
			parts.append(describe_condition(c, names))
	if parts.is_empty():
		return I18n.t("No condition yet")
	var s := parts[0]
	for i in range(1, parts.size()):
		s = I18n.t("%s or %s") % [s, mid_sentence(parts[i])]
	return s


## A condition in the middle of a sentence ("… or a player character enters …"): the first letter lower-case in English;
## in German only articles and "Von" ("eine Spielfigur betritt …", "von Hand") — nouns stay capitalised.
static func mid_sentence(text: String) -> String:
	return text.left(1).to_lower() + text.substr(1) if _lower_ok(text) else text


static func _lower_ok(text: String) -> bool:
	if text.begins_with("“") or text.begins_with("„"):
		return false
	if I18n.language == "en":
		return true
	if I18n.language == "de":
		return text.get_slice(" ", 0) in ["Eine", "Ein", "Die", "Der", "Das", "Von"]
	return false


## Who counts for an enter_area condition (the muted line under the condition).
static func describe_who(c: Dictionary) -> String:
	if str(c.get("type", "")) != "enter_area":
		return ""
	if str(c.get("who", "pc")) == "any":
		return I18n.t("Counts: every figure on the map")
	return I18n.t("Counts: player characters · not NPCs or enemies")


## One effect in words: {label, sub (second line, may be ""), icon, detect (trap only: how it is found, may be "")}.
static func describe_effect(fx: Dictionary, names: Dictionary = {}) -> Dictionary:
	var type := str(fx.get("type", ""))
	var out := {"label": "", "sub": "", "icon": str(THEN_ICONS.get(type, "zap")), "detect": ""}
	match type:
		"read_aloud":
			out["label"] = I18n.t("Show read-aloud text")
			out["sub"] = _excerpt(str(fx.get("text", "")))
		"gm_note":
			out["label"] = I18n.t("Note for the GM")
			out["sub"] = _excerpt(str(fx.get("text", "")))
		"handout":
			out["label"] = I18n.t("Show handout “%s”") % _lookup(names, "handouts", str(fx.get("handout_id", "")), I18n.t("Handout"))
		"music":
			out["label"] = I18n.t("Start music “%s”") % _lookup(names, "sounds", str(fx.get("sound_id", "")), I18n.t("Music"))
		"sound":
			if not str(fx.get("map_sound_id", "")).is_empty() and str(fx.get("sound_id", "")).is_empty():
				out["label"] = I18n.t("Switch on sound source “%s”") % _lookup(names, "map_sounds", str(fx["map_sound_id"]), I18n.t("Sound source"))
			else:
				out["label"] = I18n.t("Play sound “%s”") % _lookup(names, "sounds", str(fx.get("sound_id", "")), I18n.t("Sound"))
		"light":
			var ln := _lookup(names, "lights", str(fx.get("light_id", "")), I18n.t("Light"))
			out["label"] = (I18n.t("Light “%s” on") if bool(fx.get("on", true)) else I18n.t("Light “%s” off")) % ln
		"door":
			var dn := _lookup(names, "doors", str(fx.get("door_id", "")), I18n.t("Door"))
			match int(fx.get("state", 1)):
				0:
					out["label"] = I18n.t("Close door “%s”") % dn
				2:
					out["label"] = I18n.t("Lock door “%s”") % dn
				_:
					out["label"] = I18n.t("Open door “%s”") % dn
		"trap":
			out["label"] = I18n.t("Trap: %s saving throw DC %d") % [save_label(str(fx.get("save", "dex"))), int(fx.get("dc", 0))]
			var dmg := str(fx.get("damage", "")).strip_edges()
			if not dmg.is_empty():
				var dmg_text := "%s %s" % [dice_label(dmg), damage_label(str(fx.get("damage_type", "")))]
				out["sub"] = (I18n.t("%s on a failure · half damage on a success") if bool(fx.get("half", true)) \
					else I18n.t("%s on a failure · no damage on a success")) % dmg_text.strip_edges()
			if int(fx.get("detect_dc", 0)) > 0 and not str(fx.get("detect_skill", "")).is_empty():
				out["detect"] = I18n.t("Detect: %s DC %d") % [skill_label(str(fx["detect_skill"])), int(fx["detect_dc"])]
		"group_appears":
			out["label"] = I18n.t("Group “%s” appears") % _lookup(names, "groups", str(fx.get("group_id", "")), I18n.t("Group##noun"))
		"start_combat":
			out["label"] = I18n.t("Start combat")
		"weather":
			var kind := str(fx.get("kind", ""))
			out["icon"] = WeatherKinds.icon(kind)
			out["label"] = I18n.t("Weather: %s") % WeatherKinds.label(kind)
			out["sub"] = "%s · %s" % [WeatherStart.way_label(str(fx.get("way", "slow"))),
				I18n.t("only this scene##weather") if bool(fx.get("only_scene", false)) else I18n.t("also in the campaign calendar")]
		"room_light":
			var what: Array = []
			if str(fx.get("mood", "")) == "@scene":
				what.append(I18n.t("back to the scene's own"))
			elif not str(fx.get("mood", "")).is_empty():
				what.append(room_light_name("moods", str(fx["mood"])))
			if not str(fx.get("effect", "")).is_empty():
				what.append(room_light_name("effects", str(fx["effect"])))
			out["label"] = I18n.t("Light in the room: %s") % (" + ".join(what) if not what.is_empty() else "–")
			if ExtDocks.at("room.light") == null:
				out["sub"] = I18n.t("Needs the extension “Light”.")
		"reveal_area":
			out["label"] = I18n.t("Reveal area “%s”") % _lookup(names, "areas", str(fx.get("area_id", "")), I18n.t("Area"))
		_:
			out["label"] = I18n.t("Unknown effect")
	return out


## Every effect's label, one per line ("" when there is none).
static func describe_then(t: Dictionary, names: Dictionary = {}) -> String:
	var lines: Array[String] = []
	for fx: Variant in t.get("then", []):
		if fx is Dictionary:
			lines.append(str(describe_effect(fx, names)["label"]))
	return "\n".join(lines)


## An event in words (the dry run's log).
static func describe_event(ev: Dictionary, names: Dictionary = {}) -> String:
	match str(ev.get("type", "")):
		"enter_area":
			var who := str((ev.get("token", {}) as Dictionary).get("name", "")) if ev.get("token") is Dictionary else ""
			var area := _lookup(names, "areas", str(ev.get("area_id", "")), I18n.t("Area"))
			return I18n.t("%s enters “%s”") % [who, area] if not who.is_empty() else I18n.t("A figure enters “%s”") % area
		"round":
			return I18n.t("Round %d") % int(ev.get("round", 0))
		"combat_start":
			return I18n.t("Combat starts")
		"combat_end":
			return I18n.t("Combat ends")
		"time":
			return I18n.t(str(PHASE_BEGINS.get(str(ev.get("phase", "")), "Time of day")))
		"scene_start":
			return I18n.t("The scene starts")
		"manual":
			return I18n.t("Started by hand")
	return I18n.t("Unknown event")


static func mode_label(mode: String) -> String:
	return I18n.t(str(MODE_LABELS.get(mode, "Automatic")))


static func mode_help(mode: String) -> String:
	return I18n.t(str(MODE_HELP.get(mode, MODE_HELP["auto"])))


static func save_label(save: String) -> String:
	return I18n.t(str(SAVE_LABELS.get(save, save.to_upper())))


static func skill_label(skill: String) -> String:
	var d: Array = DETECT_SKILLS.get(skill, [skill.capitalize(), "wis"])
	return "%s (%s)" % [I18n.t(str(ABILITY_NAMES.get(str(d[1]), "Wisdom"))), I18n.t(str(d[0]))]


static func door_state_label(state: int) -> String:
	return I18n.t(str(DOOR_STATES.get(state, "Closed##door")))


static func phase_label(phase: String) -> String:
	return I18n.t(str(PHASE_LABELS.get(phase, "Night")))


static func damage_label(type: String) -> String:
	return I18n.t(str(DAMAGE_LABELS.get(type, type)))


## Dice text in the shown language ("2d6" → "2W6" in German).
static func dice_label(text: String) -> String:
	var d := I18n.t("d##dice")
	var out := ""
	for ch in text.strip_edges():
		out += d if ch in ["d", "D", "w", "W"] else ch
	return out


static func _excerpt(text: String) -> String:
	var line := text.strip_edges().get_slice("\n", 0).strip_edges()
	return line if line.length() <= 70 else line.left(67).strip_edges() + "…"

# ================================================================ validation

## What is missing / wrong in a trigger (English sources, translated): [] = it can run. names = names_from(); a group
## that `names` does not have is not checked against (only that an id is chosen) — names = {} checks no ids.
static func validate(t: Dictionary, names: Dictionary = {}) -> Array[String]:
	var out: Array[String] = []
	var when: Array = t.get("when", []) if t.get("when") is Array else []
	var then: Array = t.get("then", []) if t.get("then") is Array else []
	if when.is_empty():
		out.append(I18n.t("It has no condition."))
	if then.is_empty():
		out.append(I18n.t("It does nothing yet – add an effect."))
	for c: Variant in when:
		if not (c is Dictionary):
			continue
		match str((c as Dictionary).get("type", "")):
			"enter_area":
				_check_ref(out, names, "areas", str((c as Dictionary).get("area_id", "")), I18n.t("Choose the area to enter."), I18n.t("The area of the condition no longer exists."))
			"round":
				if int((c as Dictionary).get("round", 0)) < 1:
					out.append(I18n.t("The round must be 1 or more."))
			"time":
				if not PHASES.has(str((c as Dictionary).get("phase", ""))):
					out.append(I18n.t("Choose a time of day."))
			"manual", "combat_end", "combat_start", "scene_start":
				pass
			_:
				out.append(I18n.t("Unknown condition"))
	for fx: Variant in then:
		if not (fx is Dictionary):
			continue
		var f: Dictionary = fx
		match str(f.get("type", "")):
			"read_aloud":
				if str(f.get("text", "")).strip_edges().is_empty():
					out.append(I18n.t("The read-aloud text is empty."))
			"gm_note":
				if str(f.get("text", "")).strip_edges().is_empty():
					out.append(I18n.t("The note is empty."))
			"handout":
				_check_ref(out, names, "handouts", str(f.get("handout_id", "")), I18n.t("Choose a handout."), I18n.t("The handout no longer exists."))
			"music":
				if str(f.get("sound_id", "")).is_empty():
					out.append(I18n.t("Choose the music."))
			"sound":
				if str(f.get("sound_id", "")).is_empty() and str(f.get("map_sound_id", "")).is_empty():
					out.append(I18n.t("Choose a sound."))
				elif str(f.get("sound_id", "")).is_empty():
					_check_ref(out, names, "map_sounds", str(f["map_sound_id"]), I18n.t("Choose a sound."), I18n.t("The sound source no longer exists."))
			"light":
				_check_ref(out, names, "lights", str(f.get("light_id", "")), I18n.t("Choose a light."), I18n.t("The light no longer exists."))
			"door":
				_check_ref(out, names, "doors", str(f.get("door_id", "")), I18n.t("Choose a door."), I18n.t("The door no longer exists."))
				if not (int(f.get("state", 1)) in [0, 1, 2]):
					out.append(I18n.t("Choose the door's state."))
			"trap":
				if not SAVES.has(str(f.get("save", ""))):
					out.append(I18n.t("Choose the saving throw."))
				if int(f.get("dc", 0)) < 1:
					out.append(I18n.t("The DC must be 1 or more."))
				var dmg := str(f.get("damage", "")).strip_edges()
				if not dmg.is_empty() and not is_dice(dmg):
					out.append(I18n.t("The damage is no dice roll (for example 2d6 + 1)."))
			"group_appears":
				_check_ref(out, names, "groups", str(f.get("group_id", "")), I18n.t("Choose a group."), I18n.t("The group no longer exists."))
			"reveal_area":
				_check_ref(out, names, "areas", str(f.get("area_id", "")), I18n.t("Choose the area to reveal."), I18n.t("The area to reveal no longer exists."))
			"weather":
				if not WeatherKinds.PRESETS.has(str(f.get("kind", ""))):
					out.append(I18n.t("Choose the weather."))
			"room_light":
				if str(f.get("mood", "")).is_empty() and str(f.get("effect", "")).is_empty():
					out.append(I18n.t("Choose a mood or an effect of the light."))
			"start_combat":
				pass
			_:
				out.append(I18n.t("Unknown effect"))
	return out


## Moods and effects of the lights in the room, as the extension offers them: [[id, name, icon, colours]].
static func room_lights(what: String) -> Array:
	var o := ExtDocks.at("room.light")
	return o.call(what) if o != null else []


static func room_light_name(what: String, id: String) -> String:
	for x: Array in room_lights(what):
		if str(x[0]) == id:
			return str(x[1])
	return I18n.t("unknown##light")


static func _check_ref(out: Array[String], names: Dictionary, group: String, id: String, missing: String, gone: String) -> void:
	if id.is_empty():
		out.append(missing)
	elif names.get(group) is Dictionary and not (names[group] as Dictionary).has(id):
		out.append(gone)

# ================================================================ areas

## Ids of the areas (regions) of `level` ("" = the active level) that contain `pos` (map pixels), in map order.
static func areas_at(doc: Dictionary, level: String, pos: Vector2) -> Array[String]:
	var out: Array[String] = []
	if doc.is_empty():
		return out
	var lid := level if not level.is_empty() and MapLevels.has(doc, level) else MapLevels.active_id(doc)
	var data: Dictionary = MapLevels.data_of(doc, lid) if MapLevels.has(doc, lid) else doc
	for r: Variant in data.get("regions", []):
		if not (r is Dictionary):
			continue
		var poly := polygon_of(r)
		if poly.size() >= 3 and Geometry2D.is_point_in_polygon(pos, poly):
			out.append(str((r as Dictionary).get("id", "")))
	return out


## Areas a figure ENTERS when it moves from `from` to `to` on `level` (inside at `to`, not inside at `from`).
static func areas_entered(doc: Dictionary, level: String, from: Vector2, to: Vector2) -> Array[String]:
	var before := areas_at(doc, level, from)
	var out: Array[String] = []
	for id in areas_at(doc, level, to):
		if not before.has(id):
			out.append(id)
	return out


static func polygon_of(region: Dictionary) -> PackedVector2Array:
	var poly := PackedVector2Array()
	for p: Variant in region.get("points", []):
		if p is Array and (p as Array).size() >= 2:
			poly.append(Vector2(float(p[0]), float(p[1])))
		elif p is Vector2:
			poly.append(p)
	return poly

# ================================================================ matching

## The triggers of `triggers` that `event` fires, in list order: enabled, not in `never`, not used up (once + fired),
## and one of their conditions matches. A manual event ({type: "manual", trigger_id}) matches exactly that trigger
## whatever its conditions and mode (the GM pressed its button) — but never a disabled, never-again or used-up one.
## `fired` = {trigger id: count}.
static func matches(triggers: Array, event: Dictionary, fired: Dictionary = {}, never: Array = []) -> Array:
	var out: Array = []
	var type := str(event.get("type", ""))
	for t: Variant in triggers:
		if not (t is Dictionary):
			continue
		var td: Dictionary = t
		if not can_fire(td, fired, never):
			continue
		if type == "manual":
			if str(td.get("id", "")) == str(event.get("trigger_id", "")):
				out.append(td)
			continue
		for c: Variant in td.get("when", []):
			if c is Dictionary and condition_matches(c, event):
				out.append(td)
				break
	return out


## Not disabled, not "never in this scene", not a once-trigger that already fired.
static func can_fire(t: Dictionary, fired: Dictionary = {}, never: Array = []) -> bool:
	var id := str(t.get("id", ""))
	if not bool(t.get("enabled", true)) or never.has(id):
		return false
	return not (bool(t.get("once", true)) and int(fired.get(id, 0)) > 0)


static func condition_matches(c: Dictionary, event: Dictionary) -> bool:
	var type := str(c.get("type", ""))
	if type != str(event.get("type", "")) or type == "manual":
		return false
	match type:
		"enter_area":
			if str(c.get("area_id", "")).is_empty() or str(c.get("area_id", "")) != str(event.get("area_id", "")):
				return false
			if str(c.get("who", "pc")) == "any":
				return true
			var tok: Dictionary = event.get("token", {}) if event.get("token") is Dictionary else {}
			return PC_KINDS.has(str(tok.get("kind", "pc")))
		"round":
			var want := maxi(1, int(c.get("round", 1)))
			var now := int(event.get("round", 0))
			if event.has("from"):
				return int(event["from"]) < want and now >= want   # the round counter passed it (also when it jumped)
			return now == want
		"time":
			return str(c.get("phase", "")) == str(event.get("phase", ""))
		"combat_end", "combat_start", "scene_start":
			return true
	return false
