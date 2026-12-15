class_name JournalKinds
extends RefCounted
## Standard session-log event kinds, their display labels, icons, summary groups and suggested
## texts. Labels/texts are ENGLISH source strings — translate at display with I18n.t().
## Kinds are stable ids stored in log files (never translated). Unknown kinds are accepted by
## SessionLog.add() and shown with a neutral icon in the "story" group.
##
## Suggested text: `JournalKinds.text_for(kind, args)` → translated; with args it fills the
## "text" pattern (e.g. "%s defeated"), without args it returns the label ("Enemy defeated").

const KINDS := {
	# ---- manual entries / quick tags
	"note": {"label": "Note", "icon": "notebook-pen", "group": "story", "text": "%s"},
	"decision": {"label": "Player decision", "icon": "route", "group": "decision", "text": "Decision: %s"},
	"npc": {"label": "NPC met", "icon": "user", "group": "npc", "text": "Met %s"},
	"loot": {"label": "Loot", "icon": "package", "group": "loot", "text": "Loot: %s"},
	"quest": {"label": "Quest", "icon": "flag", "group": "quest", "text": "Quest: %s"},
	"rule": {"label": "Rule note", "icon": "book-open", "group": "rule", "text": "Rule: %s"},
	# ---- session lifecycle (written by SessionLog itself)
	"session_start": {"label": "Session started", "icon": "play", "group": "system", "text": "Session started"},
	"session_resume": {"label": "Session resumed", "icon": "circle-play", "group": "system", "text": "Session resumed"},
	"session_end": {"label": "Session ended", "icon": "circle-stop", "group": "system", "text": "Session ended"},
	# ---- automatic play events (wired by play/ and other modules)
	"scene": {"label": "Scene switched", "icon": "film", "group": "place", "text": "Scene: %s"},
	"map": {"label": "Map switched", "icon": "map", "group": "place", "text": "Map: %s"},
	"level": {"label": "Level changed", "icon": "layers", "group": "place", "text": "Level: %s"},
	"door": {"label": "Door opened", "icon": "door-open", "group": "place", "text": "Door opened: %s"},
	"handout": {"label": "Handout shown", "icon": "scroll", "group": "story", "text": "Handout shown: %s"},
	"encounter": {"label": "Encounter rolled", "icon": "dices", "group": "combat", "text": "Encounter rolled: %s"},
	"combat_start": {"label": "Combat started", "icon": "swords", "group": "combat", "text": "Combat started: %s"},
	"combat_end": {"label": "Combat ended", "icon": "shield", "group": "combat", "text": "Combat ended after %s rounds"},
	"enemy_defeated": {"label": "Enemy defeated", "icon": "skull", "group": "combat", "text": "%s defeated"},
	"character_down": {"label": "Character down", "icon": "heart-pulse", "group": "combat", "text": "%s is down"},
	# journalgap (wave 8): HP events (SessionLog.hp_event, JournalHp)
	"hp": {"label": "Hit points", "icon": "heart", "group": "combat", "text": "%s"},
	"damage": {"label": "Damage", "icon": "swords", "group": "combat", "text": "%s"},
	"death": {"label": "Death", "icon": "skull", "group": "combat", "text": "%s died"},
	"dice": {"label": "Dice roll", "icon": "dice-5", "group": "dice", "text": "%s"},
	"time": {"label": "Time passed", "icon": "clock", "group": "time", "text": "Time: %s"},
	"weather": {"label": "Weather changed", "icon": "cloud-rain", "group": "time", "text": "Weather: %s"},
	"rest": {"label": "Rest", "icon": "tent", "group": "time", "text": "Rest: %s"},
}

## Quick tags offered for manual entries, in display order.
const QUICK_TAGS := ["note", "decision", "npc", "loot", "quest", "rule"]

## Summary groups in display order: [group id, English heading]. "dice" and "system" are not
## listed as sections (dice rolls are only counted).
const GROUPS := [
	["story", "Story"],
	["decision", "Player decisions"],
	["npc", "NPCs met"],
	["quest", "Quests"],
	["loot", "Loot & treasure"],
	["combat", "Combat"],
	["place", "Places & scenes"],
	["time", "Time & weather"],
	["rule", "Rule notes"],
]

## Filter choices of the log panel: [English label, group id or "" = all].
const FILTERS := [
	["All entries", ""],
	["Story", "story"],
	["Player decisions", "decision"],
	["NPCs met", "npc"],
	["Quests", "quest"],
	["Loot & treasure", "loot"],
	["Combat", "combat"],
	["Places & scenes", "place"],
	["Time & weather", "time"],
	["Rule notes", "rule"],
	["Dice rolls", "dice"],
]

## Entry reference keys accepted flat in SessionLog.add(data) and moved into entry.refs.
const REF_KEYS := ["scene", "map", "level", "token", "enemy", "character", "door", "handout", "note", "encounter", "roll"]


static func info(kind: String) -> Dictionary:
	return KINDS.get(kind, {"label": kind.capitalize(), "icon": "circle-dot", "group": "story", "text": "%s"})


static func label(kind: String) -> String:
	if KINDS.has(kind):
		return I18n.t(str(KINDS[kind]["label"]))
	return kind.capitalize()


static func icon(kind: String) -> String:
	return str(info(kind)["icon"])


static func group(kind: String) -> String:
	return str(info(kind)["group"])


static func is_known(kind: String) -> bool:
	return KINDS.has(kind)


## Suggested (translated) text for an event. args: a value or an Array of values for the
## pattern; empty → the plain label (e.g. "Door opened").
static func text_for(kind: String, args: Variant = []) -> String:
	var list: Array = args if args is Array else [args]
	var pattern := str(info(kind)["text"])
	if list.is_empty() or pattern.count("%") == 0:
		return label(kind) if not KINDS.has(kind) or pattern.count("%") > 0 else I18n.t(pattern)
	var tpl := I18n.t(pattern) if pattern != "%s" else pattern
	var n := tpl.count("%s")
	if n == 0:
		return tpl
	var vals: Array = []
	for i in n:
		vals.append(str(list[i]) if i < list.size() else "")
	return tpl % vals
