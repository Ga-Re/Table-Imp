class_name JournalHp
extends RefCounted
## HP events of the session log (wave 8, journalgap): which hit-point changes become log entries, per
## campaign and per side (party / enemies). Headless-safe static helpers; the live bookkeeping
## (deduplication, corrections) lives in SessionLog.hp_event().
##
## Thresholds (5e/SRD 5.2 "Bloodied" = at or below half of the hit point maximum):
##   band 0  healthy   hp > 50 %
##   band 1  bloodied  25 % < hp ≤ 50 %
##   band 2  critical  0 < hp ≤ 25 %
##   band 3  down      hp = 0
## Events (one per change, the most severe threshold crossed):
##   bloodied   0 → 1          critical   0|1 → 2          down       any → 3
##   back_up    3 → 0|1|2      recovered  1|2 → 0
##   death      marked dead in the initiative list, or a non-player token at 0 HP removed from the map
##              (JournalHpWatch; a player character at 0 HP is dying, not dead — SRD 5.2 death saves)
##
## Settings file (owned by journal/, next to the campaign document, trashed with the campaign):
##   campaigns/<cid>/journal.json  {"version": 1, "hp_events": {<event>: {"party": bool, "enemies": bool}}}
## Missing keys fall back to DEFAULTS, so old campaigns need no migration.

const FILE := "journal.json"
const EVENTS := ["bloodied", "critical", "down", "death", "back_up", "recovered"]
const SIDES := ["party", "enemies"]

## English source labels (translate at display).
const LABELS := {
	"bloodied": "Bloodied (≤ 50 % HP)",
	"critical": "Critical (≤ 25 % HP)",
	"down": "Down (0 HP)",
	"death": "Death",
	"back_up": "Back on their feet",
	"recovered": "Recovered (above 50 % HP)",
}
const HINTS := {
	"bloodied": "Logged when a creature drops to half of its hit points or below.",
	"critical": "Logged when a creature drops to a quarter of its hit points or below.",
	"down": "Logged when a creature drops to 0 hit points.",
	"death": "Logged when a creature in the initiative list is marked dead (Kill, or a non-player creature dropping to 0 HP), or when a non-player token at 0 HP is taken off the map. A player character at 0 HP is dying, not dead: use Kill in the initiative list.",
	"back_up": "Logged when a creature at 0 hit points is healed.",
	"recovered": "Logged when a creature is healed back above half of its hit points.",
}
## Entry text patterns (English source; name, hp, max).
const TEXTS := {
	"bloodied": "%s is bloodied (%d/%d HP)",
	"critical": "%s is critically wounded (%d/%d HP)",
	"back_up": "%s is back on their feet (%d/%d HP)",
	"recovered": "%s has recovered (%d/%d HP)",
}
## Defaults: party events are news for everyone; enemy HP is GM only anyway, and an enemy at 0 HP /
## dead is already logged by Play as "… defeated" — so down / death are off for enemies by default.
const DEFAULTS := {
	"bloodied": {"party": true, "enemies": true},
	"critical": {"party": true, "enemies": false},
	"down": {"party": true, "enemies": false},
	"death": {"party": true, "enemies": false},
	"back_up": {"party": true, "enemies": true},
	"recovered": {"party": false, "enemies": false},
}
## Severe events are never swallowed by the repeat / bounce rules (only by a quick correction).
const MAJOR := ["down", "death", "back_up"]
## Direction of the minor events: a minor event opposite to the last one shortly before is a bounce.
const WORSE := ["bloodied", "critical"]


static func path_for(campaign_id: String) -> String:
	return Campaigns.campaign_dir(campaign_id).path_join(FILE)


## Defaults merged with the campaign's journal.json (never null; unknown keys dropped).
static func load_settings(campaign_id: String) -> Dictionary:
	var out := default_settings()
	if campaign_id.is_empty():
		return out
	var d: Variant = Store.read_json(path_for(campaign_id), {})
	var hp: Variant = (d as Dictionary).get("hp_events", {}) if d is Dictionary else {}
	if hp is Dictionary:
		for ev: String in EVENTS:
			var row: Variant = (hp as Dictionary).get(ev, {})
			if row is Dictionary:
				for side: String in SIDES:
					if (row as Dictionary).has(side):
						out[ev][side] = bool(row[side])
	return out


static func default_settings() -> Dictionary:
	return DEFAULTS.duplicate(true)


## Writes the settings (other keys of journal.json are kept). False if the campaign folder is gone.
static func save_settings(campaign_id: String, settings: Dictionary) -> bool:
	if campaign_id.is_empty() or not DirAccess.dir_exists_absolute(Campaigns.campaign_dir(campaign_id)):
		return false
	var path := path_for(campaign_id)
	var d: Variant = Store.read_json(path, {})
	var doc: Dictionary = d if d is Dictionary else {}
	var clean := {}
	for ev: String in EVENTS:
		var row: Dictionary = settings.get(ev, DEFAULTS[ev]) if settings.get(ev, null) is Dictionary else DEFAULTS[ev]
		clean[ev] = {}
		for side: String in SIDES:
			clean[ev][side] = bool(row.get(side, DEFAULTS[ev][side]))
	doc["version"] = 1
	doc["hp_events"] = clean
	return Store.write_json(path, doc)


static func enabled(settings: Dictionary, event: String, side: String) -> bool:
	var row: Variant = settings.get(event, DEFAULTS.get(event, {}))
	return row is Dictionary and bool((row as Dictionary).get(side, false))


## "party" for player characters and allies, "enemies" for everything else. Accepts a token /
## combatant dictionary or a plain side string ("party", "enemy", "pc", "ally", "monster", "npc" …).
## An explicit "side" wins. Otherwise (journalgap-fix) kind + disposition: a pc is party; an NPC (or any
## other non-"monster" kind) with disposition "friendly" — a hireling, a companion — is party too. A token of
## kind "monster" stays an enemy whatever its ring says: the map editor's "Enemy" template keeps the token
## default disposition "friendly" (editor/tools/tool_token.gd blank_template), so the ring is no evidence.
static func side_of(token: Variant) -> String:
	var s := ""
	if token is Dictionary:
		var t: Dictionary = token
		s = str(t.get("side", ""))
		if s.is_empty():
			s = str(t.get("kind", ""))
			var k := s.strip_edges().to_lower()
			if not k in PARTY_WORDS and k != "monster" and str(t.get("disposition", "")).strip_edges().to_lower() == "friendly":
				return "party"
	else:
		s = str(token)
	return "party" if s.strip_edges().to_lower() in PARTY_WORDS else "enemies"


const PARTY_WORDS := ["party", "pc", "player", "ally", "allies", "friend", "friendly"]


## Threshold band (see header); -1 when unknown. Without a maximum only "down" (0) vs "up" is known.
static func band(hp: int, max_hp: int) -> int:
	if hp <= 0:
		return 3
	if max_hp <= 0:
		return 0
	if hp * 4 <= max_hp:
		return 2
	if hp * 2 <= max_hp:
		return 1
	return 0


## Event of a band change ("" = none, e.g. critical → bloodied while healing).
static func transition(old_band: int, new_band: int) -> String:
	if old_band == new_band or old_band < 0 or new_band < 0:
		return ""
	if new_band == 3:
		return "down"
	if old_band == 3:
		return "back_up"
	if new_band == 2 and old_band < 2:
		return "critical"
	if new_band == 1 and old_band == 0:
		return "bloodied"
	if new_band == 0:
		return "recovered"
	return ""


## journalgap-fix: every event a band change crosses, most severe first — the first one switched on is
## logged, so a switched-off "critical" no longer swallows an enabled "bloodied" on a big hit (0 → 2), and
## a switched-off "back on their feet" falls back to "recovered" when healed from 0 above half. No fallback
## from "down" (an enemy at 0 is "… defeated" anyway; a party member at 0 is "down", nothing less).
static func crossed(old_band: int, new_band: int) -> Array:
	var ev := transition(old_band, new_band)
	match ev:
		"":
			return []
		"critical":
			return ["critical", "bloodied"] if old_band == 0 else ["critical"]
		"back_up":
			return ["back_up", "recovered"] if new_band == 0 else ["back_up"]
	return [ev]


## Translated entry text of an event.
static func text(event: String, name: String, hp: int, max_hp: int) -> String:
	match event:
		"down":
			return JournalKinds.text_for("character_down", [name])
		"death":
			return JournalKinds.text_for("death", [name])
	if not TEXTS.has(event):
		return name
	if max_hp <= 0:
		return I18n.t("%s is back on their feet") % name if event == "back_up" else name
	return I18n.t(str(TEXTS[event])) % [name, hp, max_hp]


## Log kind of an event: party down = "character_down", death = "death", everything else "hp".
static func kind_of(event: String, side: String) -> String:
	if event == "death":
		return "death"
	if event == "down" and side == "party":
		return "character_down"
	return "hp"


static func label(event: String) -> String:
	return I18n.t(str(LABELS.get(event, event)))


static func hint(event: String) -> String:
	return I18n.t(str(HINTS.get(event, "")))
