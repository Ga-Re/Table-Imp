class_name CompConditions
extends RefCounted
## Conditions in the Compendium: joins the rules text of the sources (entries of type "condition") with the app's
## condition catalogue (Conditions / ConditionStore: picture on tokens, placement, who sees it, own conditions).
## Static, headless-safe.
##
## A compendium entry of type "condition" belongs to the rule condition whose English key is its (English) name
## ("Prone", German package: name_en "Prone"): key_for_row(). Its detail shows the rules text and the token settings.
## Conditions the sources do not describe are listed with PSEUDO rows (ids "cond:<catalogue key>"):
##   * own conditions (key "custom:<id>")                    source "own", own = true  → marked "Own" in the list
##   * rule conditions without an entry in any active source  source "app", own = false
## A pseudo row has the shape of a Compendium index row plus {own, cond_key}.

const PREFIX := "cond:"
## Source id of own entries (the source filter "Own entries").
const OWN_SOURCE := Compendium.OWN
const APP_SOURCE := "app"


static func is_pseudo(id: String) -> bool:
	return id.begins_with(PREFIX)


static func pseudo_id(key: String) -> String:
	return PREFIX + key


## The catalogue key of a pseudo id or of a compendium condition entry ("" = none).
static func key_of(id: String) -> String:
	if is_pseudo(id):
		return id.substr(PREFIX.length())
	return key_for_row(Compendium.get_row(id))


## The rule condition a compendium row describes ("" when it is no condition or the catalogue does not know it).
static func key_for_row(row: Dictionary) -> String:
	if str(row.get("type", "")) != "condition":
		return ""
	var en := str(row.get("name_en", row.get("name", ""))).strip_edges().to_lower()
	for k: String in Model.CONDITIONS:
		if k.to_lower() == en:
			return k
	return ""


## Rule conditions that have an entry in an active source.
static func covered() -> Dictionary:
	var out := {}
	for row in Compendium.search("", ["condition"], 0):
		var k := key_for_row(row)
		if not k.is_empty():
			out[k] = true
	return out


## The pseudo row of a catalogue key ({} when the world does not know it or it is deleted).
## world: "-" = global only, else a world id.
static func row_for(key: String, world := "-") -> Dictionary:
	var d := Conditions.def(key, world)
	if bool(d.get("removed", false)) or (not bool(d.get("builtin", false)) and str(d.get("scope", "")).is_empty()):
		return {}
	return _row(d)


## Pseudo rows for the list. opts as Compendium.search: system, source, tags, favorites.
static func rows(world := "-", text := "", opts: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var source := str(opts.get("source", ""))
	if not str(opts.get("system", "")).is_empty() or not (opts.get("tags", []) as Array).is_empty():
		return out
	if not source.is_empty() and source != OWN_SOURCE:
		return out
	var words := text.strip_edges().to_lower().split(" ", false)
	var have := covered()
	for d: Dictionary in Conditions.all(world, true):
		var builtin := bool(d.get("builtin", false))
		if builtin and (have.has(str(d["key"])) or source == OWN_SOURCE):
			continue
		var row := _row(d)
		if bool(opts.get("favorites", false)) and not Compendium.is_favorite(str(row["id"])):
			continue
		var hay := (str(row["name"]) + " " + str(row["name_en"])).to_lower()
		var ok := true
		for w in words:
			if not hay.contains(w):
				ok = false
				break
		if ok:
			out.append(row)
	return out


## How many pseudo rows the scope has (type pill counts).
static func count(world := "-", opts: Dictionary = {}) -> int:
	return rows(world, "", {"system": opts.get("system", ""), "source": opts.get("source", "")}).size()


## One line about a condition's token settings ("Aura below + Symbol at the edge · players see it" / "No picture").
static func summary(d: Dictionary) -> String:
	var parts: Array = []
	if not Conditions.effect_asset(d).is_empty():
		parts.append(I18n.t("Aura below") if str((d["art"] as Dictionary).get("placement", "over")) == "under" else I18n.t("Over the token"))
	if not Conditions.badge_asset(d).is_empty():
		parts.append(I18n.t("Symbol at the edge"))
	if parts.is_empty():
		return I18n.t("No picture")
	return "%s · %s" % [" + ".join(parts), I18n.t("players see it") if bool(d.get("players", true)) else I18n.t("GM only")]


static func _row(d: Dictionary) -> Dictionary:
	var key := str(d["key"])
	var builtin := bool(d.get("builtin", false))
	return {
		"id": pseudo_id(key), "source": APP_SOURCE if builtin else OWN_SOURCE, "system": "", "srd": false, "type": "condition",
		"name": str(d["name"]), "name_en": key if builtin else str(d["name"]), "summary": summary(d), "tags": [], "num": 0.0,
		"license": "", "own": not builtin, "cond_key": key, "world": str(d.get("scope", "")) == "world",
	}
