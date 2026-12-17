class_name Rules2024
extends RulesAdapter
## 5E 2024 (SRD 5.2.1) edition rules that live in code (design 2.3).


## The background's ability increase (+2/+1 or +1/+1/+1, stored in sheet.background.asi).
func ability_bonuses(doc: Dictionary, _rs: RuleSet) -> Array:
	var out: Array = []
	var bg: Variant = _sheet(doc).get("background", {})
	if not (bg is Dictionary):
		return out
	var ref := str((bg as Dictionary).get("ref", ""))
	var asi: Variant = (bg as Dictionary).get("asi", {})
	if asi is Dictionary:
		for a: Variant in asi:
			var v := Store.i(asi[a])
			if v != 0 and str(a) in RulesSchema.ABILITIES:
				out.append({"ability": str(a), "value": v, "src": "background:" + (ref if not ref.is_empty() else "free")})
	return out


## Every 2024 caster prepares; the count is the class table column "p".
func prepared_max(rs: RuleSet, class_slug: String, class_level: int, _mod: int) -> int:
	if rs.cast_of(class_slug).is_empty():
		return -1
	return Store.i(rs.class_row(class_slug, class_level).get("p", 0))


func half_caster_round_up() -> bool:
	return true


func long_rest_hit_dice(max_total: int) -> int:
	return max_total


## −2 per level on every d20 test, −5 ft speed per level, death at 6.
func exhaustion(level: int) -> Dictionary:
	var l := clampi(level, 0, 6)
	return {"level": l, "d20": -2 * l, "speed": -5 * l, "dead": l >= 6}


## Common + 2 standard languages (core.languages.start).
func starting_languages(_doc: Dictionary, rs: RuleSet) -> Dictionary:
	var langs: Variant = rs.core("languages", {})
	var start: Variant = (langs as Dictionary).get("start", {}) if langs is Dictionary else {}
	var st: Dictionary = start if start is Dictionary else {}
	var fixed: Array = st.get("fixed", ["common"]) if st.get("fixed", ["common"]) is Array else ["common"]
	var n := Store.i(st.get("choose", 2))
	var from: Variant = st.get("from", "standard")
	if from is String and not ((from as String).ends_with("_languages") or (from as String) == "languages"):
		from = str(from) + "_languages"
	return {"fixed": fixed, "choose": n, "from": from, "sources": [{"id": "languages:start", "n": n, "from": from}] if n > 0 else []}


func origin_feat(doc: Dictionary, rs: RuleSet) -> String:
	var bg: Variant = _sheet(doc).get("background", {})
	if not (bg is Dictionary):
		return ""
	var f: Variant = rs.background(str((bg as Dictionary).get("ref", ""))).get("feat", {})
	return str((f as Dictionary).get("ref", "")) if f is Dictionary else ""


func has_mastery() -> bool:
	return true


func shield_needs_training() -> bool:
	return true
