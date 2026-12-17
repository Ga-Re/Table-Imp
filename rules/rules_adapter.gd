class_name RulesAdapter
extends RefCounted
## Edition differences that live in code, not in data (design 2.3). Rules2024 and Rules2014 override what differs;
## the base holds what both editions share. Pure: everything comes in as arguments.

## Ability bonuses that are not ASIs/feats/items: [{ability, value, src}] (2024: background; 2014: species + subrace).
func ability_bonuses(_doc: Dictionary, _rs: RuleSet) -> Array:
	return []


## Prepared spells allowed (-1 = the class does not prepare: it knows spells).
func prepared_max(_rs: RuleSet, _class_slug: String, _class_level: int, _mod: int) -> int:
	return -1


## Known spells allowed (-1 = the class prepares instead).
func known_max(_rs: RuleSet, _class_slug: String, _class_level: int) -> int:
	return -1


## Cantrips known at a class level (column "c" of the class table).
func cantrips_max(rs: RuleSet, class_slug: String, class_level: int) -> int:
	return Store.i(rs.class_row(class_slug, class_level).get("c", 0))


## Multiclass caster level: half casters round up (2024) or down (2014).
func half_caster_round_up() -> bool:
	return true


## Hit dice regained on a long rest of max_total.
func long_rest_hit_dice(max_total: int) -> int:
	return max_total


## HP of one level: how "first" = the die, "avg"/"legacy" = die/2+1, "roll" = roll (1..die), "max" = the die only with the
## campaign house rule (house.hp_max, Q3), "manual" = roll as typed (free sheets). -> {ok, value, error (issue code)}
func hp_level(die: int, how: String, roll: int, house: Dictionary) -> Dictionary:
	match how:
		"first":
			return {"ok": true, "value": die, "error": ""}
		"avg", "legacy", "":
			return {"ok": true, "value": die / 2 + 1, "error": ""}
		"roll":
			if roll < hp_level_min() or roll > die:
				return {"ok": false, "value": 0, "error": "hp_roll_out_of_range"}
			return {"ok": true, "value": roll, "error": ""}
		"max":
			if not bool(house.get("hp_max", false)):
				return {"ok": false, "value": 0, "error": "hp_max_not_allowed"}
			return {"ok": true, "value": die, "error": ""}
		"manual":
			return {"ok": true, "value": maxi(0, roll), "error": ""}
	return {"ok": false, "value": 0, "error": "choice_invalid"}


## Exhaustion effects of a level: {level, d20, speed, dead, …}.
func exhaustion(level: int) -> Dictionary:
	return {"level": level, "d20": 0, "speed": 0, "dead": level >= 6}


## Starting languages: {fixed: [slugs], choose: n, from: list id or Array, sources: [{id, n, from}]}.
func starting_languages(_doc: Dictionary, _rs: RuleSet) -> Dictionary:
	return {"fixed": [], "choose": 0, "from": "standard_languages", "sources": []}


## The origin feat of the character's background ("" when the edition has none).
func origin_feat(_doc: Dictionary, _rs: RuleSet) -> String:
	return ""


## Lowest HP a level can give.
func hp_level_min() -> int:
	return 1


## Cantrip damage multiplier by CHARACTER level (both editions: ×2 at 5, ×3 at 11, ×4 at 17).
func cantrip_tier(character_level: int) -> int:
	return 1 + int(character_level >= 5) + int(character_level >= 11) + int(character_level >= 17)


## Weapon mastery exists in this edition.
func has_mastery() -> bool:
	return false


## A shield without shield training gives no Armor Class bonus (2024). 2014: it still counts (disadvantage, no spellcasting).
func shield_needs_training() -> bool:
	return false


## Only the first class grants saving throw proficiencies (both editions).
func saves_from_first_class_only() -> bool:
	return true


static func _sheet(doc: Dictionary) -> Dictionary:
	return doc["sheet"] if doc.get("sheet") is Dictionary else {}
