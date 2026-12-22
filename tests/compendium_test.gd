extends Node
## Offline tests of the compendium module (no network): mapping engine, normalization of both API
## shapes, sync engine against a fake fetcher (paging, retry, conditional requests, cancel),
## search / filters, cache round trip, to_creature, license gating, renderers, view smoke.
## Fixtures: tests/compendium_fixtures.json (trimmed real responses).
##
##   tools/godot.sh -s res://tools/test.gd -- res://tests/compendium_test.gd

const Map := preload("res://compendium/compendium_map.gd")
const Norm := preload("res://compendium/compendium_normalize.gd")
const Render := preload("res://compendium/compendium_render.gd")
const BASE := "https://fake.test/v2"

var failures := 0
var fx: Dictionary = {}
var requests: Array = []          # [url, headers]
var fail_once: Dictionary = {}    # url substring -> http code to answer once
var not_modified := false
var slow := false


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if typeof(a) in [TYPE_INT, TYPE_FLOAT] and typeof(b) in [TYPE_INT, TYPE_FLOAT]:
		check(is_equal_approx(float(a), float(b)), "%s: got %s, expected %s" % [msg, a, b])
	else:
		check(a == b, "%s: got %s, expected %s" % [msg, a, b])


func run() -> void:
	var f: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://tests/compendium_fixtures.json"))
	check(f is Dictionary, "fixtures load")
	if not (f is Dictionary):
		return
	fx = f
	Compendium.retry_base_sec = 0.0
	Compendium.set_fetcher(_fake_fetch)
	_test_mapping()
	_test_normalize()
	_test_i18n_de()
	_test_presets()
	await _test_view_empty()
	await _test_sync()
	_test_search()
	_test_to_creature()
	_test_render()
	await _test_cache_round_trip()
	await _test_json_file_and_gating()
	await _test_cancel()
	await _test_view_with_data()
	_test_remove()
	Compendium.set_fetcher(Callable())
	print("compendium_test: %d failures" % failures)

# ================================================================ fake HTTP

func _res(code: int, data: Variant, headers: Dictionary = {}) -> Dictionary:
	var body := JSON.stringify(data).to_utf8_buffer() if data != null else PackedByteArray()
	return {"ok": code >= 200 and code < 400, "code": code, "headers": headers, "body": body, "error": "" if code < 400 else "HTTP %d" % code, "url": ""}


func _page(list: Array, next: Variant = null, count: int = -1) -> Dictionary:
	return {"count": count if count >= 0 else list.size(), "next": next, "previous": null, "results": list}


func _fake_fetch(url: String, opts: Dictionary) -> Dictionary:
	requests.append([url, opts.get("headers", [])])
	if slow:
		await get_tree().process_frame
		await get_tree().process_frame
	for k: String in fail_once.keys():
		if url.contains(k):
			var code := int(fail_once[k])
			fail_once.erase(k)
			return _res(code, null, {"retry-after": "0"})
	var conditional := false
	for h: Variant in opts.get("headers", []):
		if str(h).begins_with("If-Modified-Since") or str(h).begins_with("If-None-Match"):
			conditional = true
	if not_modified and conditional:
		return _res(304, null)
	var lm := {"last-modified": "Mon, 07 Dec 2026 10:00:00 GMT"}
	if url.begins_with(BASE + "/spells/"):
		var spells: Array = fx["o5_spells"]
		if url.contains("page=2"):
			return _res(200, _page(spells.slice(3), null, spells.size()), lm)
		return _res(200, _page(spells.slice(0, 3), BASE + "/spells/?document__key__in=srd-2024&limit=3&page=2", spells.size()), lm)
	for pair: Array in [["/creatures/", "o5_creatures"], ["/classes/", "o5_classes"], ["/species/", "o5_species"], ["/feats/", "o5_feats"],
			["/backgrounds/", "o5_backgrounds"], ["/items/", "o5_items"], ["/magicitems/", "o5_magicitems"], ["/rules/", "o5_rules"]]:
		if url.begins_with(BASE + str(pair[0])):
			return _res(200, _page(fx[pair[1]]), lm)
	if url.ends_with("/5e-SRD-Conditions.json"):
		return _res(200, fx["bits_conditions"], {"etag": "\"abc\""})
	if url.ends_with("/5e-SRD-Spells.json"):
		return _res(200, fx["bits_spells"], {"etag": "\"s1\""})
	if url.ends_with("/5e-SRD-Monsters.json"):
		return _res(200, fx["bits_monsters"], {"etag": "\"m1\""})
	if url.begins_with("https://ogl.test/"):
		return _res(200, _page(fx["o5_creatures"]) if url.contains("/creatures/") else _page([]))
	return _res(404, null)


func _manifest() -> Dictionary:
	return {
		"id": "t-srd", "name": "Test SRD", "system": "dnd5e-2024", "license": "CC-BY-4.0", "attribution": "Test attribution",
		"type": "open5e_v2", "base_url": BASE, "params": {"document__key": "srd-2024", "limit": "3"},
		"collections": [
			{"type": "spell", "endpoint": "/spells/"}, {"type": "monster", "endpoint": "/creatures/"},
			{"type": "species", "endpoint": "/species/"},
			{"type": "class", "endpoint": "/classes/", "filter": {"subclass_of": null}},
			{"type": "subclass", "endpoint": "/classes/", "filter_not": {"subclass_of": null}},
			{"type": "feat", "endpoint": "/feats/"}, {"type": "background", "endpoint": "/backgrounds/"},
			{"type": "item", "endpoint": "/items/"}, {"type": "magic_item", "endpoint": "/magicitems/"},
			{"type": "rule", "endpoint": "/rules/"},
			{"type": "condition", "adapter": "json_file", "map_preset": "5e_bits", "url": "https://raw.fake.test/5e-SRD-Conditions.json"},
		],
	}

# ================================================================ mapping engine

func _test_mapping() -> void:
	var item := {"a": {"b": {"c": 5}}, "list": [{"name": "X", "n": 1}, {"name": "Y", "n": 2}], "s": "txt", "empty": "", "nul": null,
		"map": {"k1": {"name": "one"}, "k2": {"name": "two"}}, "flag": true}
	eq(Map.resolve(item, "a.b.c"), 5, "dotted path")
	eq(Map.resolve(item, "a.x.c"), null, "missing path")
	eq(Map.resolve(item, "list[].name"), ["X", "Y"], "[] projection")
	eq(Map.resolve(item, "map[].name"), ["one", "two"], "[] over dictionary values")
	eq(Map.resolve(item, "list[0].name"), "X", "index")
	eq(Map.resolve(item, "list[-1].name"), "Y", "negative index")
	eq(Map.resolve(item, "list[9].name"), null, "index out of range")
	eq(Map.resolve(item, "empty|nul|s"), "txt", "alternatives")
	eq(Map.resolve(item, "=literal"), "literal", "literal")
	eq(Map.resolve(item, "nul|=fallback"), "fallback", "literal as last alternative")
	eq(Map.resolve(item, "{s} – {a.b.c} {@base}", {"base": "B"}), "txt – 5 B", "template + context")
	eq(Map.resolve(item, ["s", "empty", "list[].name"]), ["txt", "X", "Y"], "concatenation flattens and skips empty")
	eq(Map.resolve(item, {"x": "s", "y": {"z": "a.b.c"}}), {"x": "txt", "y": {"z": 5}}, "nested object")
	eq(Map.resolve(item, {"path": "list[].name", "as": "join", "join": "/"}), "X/Y", "join format")
	eq(Map.resolve(item, {"path": "list[].name", "as": "bullets", "heading": "H"}), "## H\n\n- X\n- Y", "bullets + heading")
	eq(Map.resolve({"t": [{"name": "Trait", "desc": "Does things."}]}, {"path": "t", "as": "named"}), "**Trait.** Does things.", "named format")
	eq(Map.resolve(item, {"path": "s", "label": "L"}), "**L.** txt", "label")
	eq(Map.resolve(item, {"path": "nul", "label": "L"}), null, "empty formatted value")
	var sc := Map.scalars({"key": "k", "name": "N", "level": 3, "school": {"name": "Evo"}, "big": {"x": 1}})
	eq(sc, {"level": 3, "school": "Evo"}, "@scalars")
	# apply
	var m := Map.apply(item, {"id": "s", "name": "list[0].name", "body": ["s", "=more"], "tags": ["s", "list[].name"], "data": {"c": "a.b.c"}})
	eq(m["id"], "txt", "apply id")
	eq(m["name"], "X", "apply name")
	eq(m["body"], "txt\n\nmore", "apply body concatenation")
	eq(m["tags"], ["txt", "x", "y"], "apply tags lower-case")
	eq(m["data"], {"c": 5}, "apply data")
	# filters
	check(Map.passes({"subclass_of": null}, {"filter": {"subclass_of": null}}), "filter null matches empty")
	check(not Map.passes({"subclass_of": {"name": "Fighter"}}, {"filter": {"subclass_of": null}}), "filter null rejects value")
	check(Map.passes({"subclass_of": {"name": "Fighter"}}, {"filter_not": {"subclass_of": null}}), "filter_not")
	check(Map.passes({"type": "Fey", "lvl": 2}, {"filter": {"type": "fey", "lvl": 2.0}}), "filter values (case/number)")
	check(not Map.passes({"type": "Fey"}, {"filter": {"type": "dragon"}}), "filter mismatch")
	# html
	var md := Map.html_to_md("<p>A <strong>bold</strong> and <em>it</em> text &amp; more.</p><ul><li>one</li><li>two</li></ul><p>@UUID[Compendium.x.y]{Fireball} hits</p>")
	check(md.contains("**bold**") and md.contains("& more") and md.contains("- one") and md.contains("Fireball hits") and not md.contains("<"), "html_to_md: " + md)
	# defaults: minimal manifests
	var cols := Map.collections_for({"type": "open5e_v2", "base_url": "https://x.test/v2", "params": {"document__key": "tob"}})
	eq(cols.size(), 10, "open5e default collections")
	eq(cols[0]["url"], "https://x.test/v2/spells/", "default endpoint url")
	eq(cols[0]["params"], {"document__key__in": "tob", "limit": "500"}, "default limit param; exact document filter becomes __in")
	check(Map.passes({"name": "A", "document": {"key": "tob"}}, cols[0]), "document filter keeps the requested document")
	check(not Map.passes({"name": "A", "document": {"key": "vom"}}, cols[0]), "document filter drops foreign documents (object)")
	check(not Map.passes({"name": "A", "document": "https://x.test/v2/documents/srd-2014/"}, cols[0]), "document filter drops foreign documents (url)")
	check(Map.passes({"name": "A"}, cols[0]), "items without document info pass")
	check((cols[1]["map"] as Dictionary)["data"].has("abilities"), "default monster map")
	eq(cols[3]["raw"], cols[4]["raw"], "class + subclass share one raw file")
	var one := Map.collections_for({"type": "json_file", "url": "/tmp/x/my-monsters.json", "entry_type": "monster"})
	eq(one.size(), 1, "single file source")
	eq(one[0]["type"], "monster", "entry_type")
	eq(one[0]["raw"], "my-monsters", "raw key from file name")
	var over := Map.map_for("open5e_v2", "spell", {"name": "title", "data": {"extra": "x.y"}})
	eq(over["name"], "title", "map override")
	check((over["data"] as Dictionary).has("extra") and (over["data"] as Dictionary).has("level"), "map data merged key by key")
	eq(Map.collections_for({"type": "json_file", "map_preset": "5e_bits", "base_url": "https://r.test/en"}).size(), 10, "5e-bits default collections")

# ================================================================ normalization

func _col(src: Dictionary, type: String) -> Dictionary:
	for c in Map.collections_for(src):
		if c["type"] == type:
			return c
	return {}


func _find(list: Array, key: String, field: String = "key") -> Dictionary:
	for it: Variant in list:
		if it is Dictionary and str(it.get(field, "")).ends_with(key):
			return it
	return {}


func _test_normalize() -> void:
	var o5 := _manifest()
	var bits := {"id": "bits", "system": "dnd5e-2024", "license": "CC-BY-4.0", "type": "json_file", "map_preset": "5e_bits", "base_url": "https://raw.fake.test"}
	# ---- spell, Open5e v2 shape
	var e := Norm.build(o5, _col(o5, "spell"), _find(fx["o5_spells"], "_fireball"), 123)
	eq(e["id"], "t-srd:spell:srd-2024_fireball", "o5 spell id")
	eq(e["summary"], "Level 3 Evocation · 150 ft · Instantaneous", "o5 spell summary")
	eq(e["num"], 3.0, "o5 spell num")
	eq(e["url"], BASE + "/spells/srd-2024_fireball/", "o5 spell url")
	eq(e["fetched_at"], 123, "fetched_at")
	var d: Dictionary = e["data"]
	eq(d["level"], 3, "o5 spell level")
	eq(d["school"], "Evocation", "o5 spell school")
	eq(d["classes"], ["Sorcerer", "Wizard"], "o5 spell classes")
	eq(d["components"], "V, S, M (a ball of bat guano and sulfur)", "o5 spell components")
	eq(d["save"], "Dexterity", "o5 spell save")
	check(str(e["body_md"]).contains("**Using a higher-level spell slot.** The damage increases"), "o5 spell higher level in body")
	for t: String in ["level:3", "school:evocation", "class:wizard", "class:sorcerer"]:
		check((e["tags"] as Array).has(t), "o5 spell tag " + t)
	var dm := Norm.build(o5, _col(o5, "spell"), _find(fx["o5_spells"], "_detect-magic"))
	check((dm["tags"] as Array).has("concentration") and (dm["tags"] as Array).has("ritual"), "detect magic tags: " + str(dm["tags"]))
	check(str(dm["summary"]).ends_with("Conc. · Ritual"), "detect magic summary: " + str(dm["summary"]))
	var light := Norm.build(o5, _col(o5, "spell"), _find(fx["o5_spells"], "_light"))
	check(str(light["summary"]).begins_with("Cantrip · Evocation · Touch"), "cantrip summary: " + str(light["summary"]))
	var shield := Norm.build(o5, _col(o5, "spell"), _find(fx["o5_spells"], "_shield"))
	check(str(shield["data"]["casting_time"]).begins_with("reaction, which you take"), "reaction condition: " + str(shield["data"]["casting_time"]))
	eq(Norm.time_text(str(shield["data"]["casting_time"])), "Reaction", "time_text short")
	check(str(shield["summary"]).contains("Self") and str(shield["summary"]).contains("1 round"), "shield summary: " + str(shield["summary"]))
	# ---- spell, 5e-bits shape
	var b := Norm.build(bits, _col(bits, "spell"), fx["bits_spells"][0])
	eq(b["id"], "bits:spell:fireball", "bits spell id")
	eq(b["summary"], "Level 3 Evocation · 150 ft · Instantaneous", "bits spell summary")
	eq(b["data"]["components"], "V, S, M (a ball of bat guano and sulfur)", "bits spell components")
	eq(b["data"]["classes"], ["Sorcerer", "Wizard"], "bits spell classes")
	eq(b["data"]["damage_types"], "Fire", "bits damage type")
	eq(b["url"], "https://www.dnd5eapi.co/api/2024/spells/fireball", "bits url")
	check(str(b["body_md"]).contains("Using a higher-level spell slot"), "bits higher level")
	# ---- monster, Open5e v2 shape
	var g := Norm.build(o5, _col(o5, "monster"), _find(fx["o5_creatures"], "_goblin-boss"))
	eq(g["summary"], "Small Fey · CR 1 · AC 17 · HP 21", "o5 monster summary")
	var gd: Dictionary = g["data"]
	eq(gd["ac"], 17, "o5 ac")
	eq(gd["hp"], 21, "o5 hp")
	eq(gd["hit_dice"], "6d6", "o5 hit dice")
	eq(gd["cr"], "1", "o5 cr")
	eq(gd["xp"], 200, "o5 xp")
	eq(gd["speed"], {"walk": 30}, "o5 speed")
	eq(gd["abilities"], {"str": 10, "dex": 15, "con": 10, "int": 10, "wis": 8, "cha": 10}, "o5 abilities")
	eq(gd["skills"], {"stealth": 6}, "o5 skills")
	eq(gd["senses"]["darkvision_ft"], 60, "o5 darkvision")
	eq(gd["senses"]["passive_perception"], 9, "o5 passive perception")
	eq(gd["languages"], "Common, Goblin", "o5 languages")
	eq(gd["init_bonus"], 2, "o5 init bonus")
	var kinds := PackedStringArray()
	for a: Dictionary in gd["actions"]:
		kinds.append(str(a["kind"]))
	eq(Array(kinds), ["action", "action", "action", "bonus", "reaction"], "o5 action kinds in stat block order")
	for t: String in ["type:fey", "size:small", "cr:1"]:
		check((g["tags"] as Array).has(t), "o5 monster tag " + t)
	var dr := Norm.build(o5, _col(o5, "monster"), _find(fx["o5_creatures"], "_adult-red-dragon"))
	var dd: Dictionary = dr["data"]
	eq(dr["summary"], "Huge Dragon · CR 17 · AC 19 · HP 256", "dragon summary")
	eq(dd["speed"], {"walk": 40, "climb": 40, "fly": 80}, "dragon speeds")
	eq(dd["senses"]["blindsight_ft"], 60, "dragon blindsight")
	eq(dd["immunities"], "fire", "dragon immunities")
	eq(dd["saves"]["dex"], 6, "dragon dex save")
	check(str(dd["traits"][0]["name"]).begins_with("Legendary Resistance (3/Day"), "dragon trait name: " + str(dd["traits"][0]["name"]))
	var legendary := 0
	var recharge := false
	for a: Dictionary in dd["actions"]:
		legendary += 1 if a["kind"] == "legendary" else 0
		recharge = recharge or str(a["name"]) == "Fire Breath (Recharge 5–6)"
	eq(legendary, 3, "dragon legendary actions")
	check(recharge, "recharge suffix on Fire Breath")
	# ---- monster, 5e-bits shape
	var w := Norm.build(bits, _col(bits, "monster"), fx["bits_monsters"][0])
	var wd: Dictionary = w["data"]
	eq(w["summary"], "Small Fey · CR 1/4 · AC 15 · HP 10", "bits monster summary")
	eq(w["num"], 0.25, "bits monster num")
	eq(wd["ac"], 15, "bits ac")
	eq(wd["ac_detail"], "Leather Armor", "bits ac detail")
	eq(wd["speed"], {"walk": 30}, "bits speed parsed from '30 ft.'")
	eq(wd["abilities"]["dex"], 15, "bits abilities")
	eq(wd["skills"], {"stealth": 6}, "bits skills from proficiencies")
	eq(wd["senses"]["darkvision_ft"], 60, "bits darkvision parsed from '60 ft.'")
	eq(wd["senses"]["passive_perception"], 9, "bits passive perception")
	eq(wd["xp"], 50, "bits xp")
	eq(wd["init_bonus"], 2, "bits init from dex")
	eq(wd["gear"], "Leather Armor, Scimitar, Shield, Shortbow", "bits gear")
	eq((wd["actions"] as Array).size(), 2, "bits actions")
	eq(wd["actions"][1]["kind"], "bonus", "bits bonus action kind")
	check((w["tags"] as Array).has("cr:1/4") and (w["tags"] as Array).has("type:fey"), "bits monster tags: " + str(w["tags"]))
	# ---- other types
	var cls := Norm.build(o5, _col(o5, "class"), _find(fx["o5_classes"], "_fighter"))
	check(str(cls["summary"]).begins_with("Class · HD d10"), "class summary: " + str(cls["summary"]))
	check(str(cls["body_md"]).contains("## Class table") and str(cls["body_md"]).contains("### Level 2: Action Surge"), "class body sections")
	var sub := Norm.build(o5, _col(o5, "subclass"), _find(fx["o5_classes"], "_champion"))
	eq(sub["summary"], "Subclass · Fighter", "subclass summary")
	check((sub["tags"] as Array).has("class:fighter"), "subclass tag")
	var sp := Norm.build(o5, _col(o5, "species"), fx["o5_species"][0])
	check(str(sp["summary"]).begins_with("Species · 30 ft"), "species summary: " + str(sp["summary"]))
	check(str(sp["body_md"]).contains("**Darkvision.**"), "species traits in body")
	var feat := Norm.build(o5, _col(o5, "feat"), fx["o5_feats"][0])
	check(str(feat["summary"]).begins_with("Feat (Origin)"), "feat summary: " + str(feat["summary"]))
	var bg := Norm.build(o5, _col(o5, "background"), fx["o5_backgrounds"][0])
	check(str(bg["summary"]).contains("Feat: Magic Initiate (Cleric)"), "background summary: " + str(bg["summary"]))
	var sword := Norm.build(o5, _col(o5, "item"), _find(fx["o5_items"], "_longsword"))
	eq(sword["summary"], "Weapon · 1d8 Slashing · 15 gp · 3 lb", "item summary")
	eq(sword["data"]["mastery"], "Sap", "weapon mastery")
	var mail := Norm.build(o5, _col(o5, "item"), _find(fx["o5_items"], "_chain-mail"))
	check(str(mail["summary"]).contains("AC 16"), "armor summary: " + str(mail["summary"]))
	var cloak := Norm.build(o5, _col(o5, "magic_item"), _find(fx["o5_magicitems"], "_cloak-of-protection"))
	check((cloak["tags"] as Array).has("rarity:uncommon") and (cloak["tags"] as Array).has("attunement"), "magic item tags: " + str(cloak["tags"]))
	eq(cloak["num"], 2.0, "rarity rank")
	check(str(cloak["summary"]).contains("Uncommon") and str(cloak["summary"]).contains("Attunement"), "magic item summary: " + str(cloak["summary"]))
	var cond := Norm.build(bits, _col(bits, "condition"), _find(fx["bits_conditions"], "prone", "index"))
	eq(cond["id"], "bits:condition:prone", "condition id")
	check(str(cond["body_md"]).length() > 40 and not str(cond["summary"]).is_empty(), "condition body + summary")
	# ---- generic map on a user file with unknown fields
	var gen := {"id": "home", "system": "custom", "type": "json_file", "url": "/x/things.json", "entry_type": "trap"}
	var ge := Norm.build(gen, Map.collections_for(gen)[0], {"title": "Pit Trap", "text": "A hole.", "danger": "low", "dc": 12})
	eq(ge["id"], "home:trap:Pit Trap", "generic id from name")
	eq(ge["type"], "trap", "free-form type")
	eq(ge["body_md"], "A hole.", "generic body")
	eq(ge["data"], {"danger": "low", "dc": 12}, "generic data scalars")
	eq(Norm.build(gen, Map.collections_for(gen)[0], {"text": "nameless"}), {}, "items without a name are skipped")
	# ---- helpers
	eq(Norm.cr_text(0.125), "1/8", "cr_text")
	eq(Norm.ability_mod(8), -1, "ability_mod")
	eq(Norm.size_type_label("Large", "Aberration"), "Large Aberration", "size_type_label")
	eq(Norm.duration_text("Concentration, up to 10 minutes"), "up to 10 minutes", "duration_text")
	eq(Norm.speed_text({"walk": 30, "fly": 60, "hover": true}), "30 ft., Fly 60 ft. (hover)", "speed_text")
	eq(Norm.cost_text(0.5), "5 sp", "cost_text")

# ================================================================ German catalog

## The module runs in English by default; German is a translation of the same keys.
func _test_i18n_de() -> void:
	I18n.setup("de")
	eq(I18n.t("Manage sources"), "Quellen verwalten", "de: view chrome")
	eq(I18n.t("%d entries") % 3, "3 Einträge", "de: format after translating")
	eq(Compendium.type_label("spell", true), "Zauber", "de: type label plural")
	eq(Compendium.type_label("magic_item"), "Magischer Gegenstand", "de: type label from const table")
	eq(Compendium.system_label("dnd5e-2024"), "5E (2024) kompatibel · SRD 5.2", "de: system label")
	eq(Norm.size_type_label("Large", "Aberration"), "Große Aberration", "de: size adjective follows the gender (f)")
	eq(Norm.size_type_label("Small", "Fey"), "Kleines Feenwesen", "de: size adjective follows the gender (n)")
	eq(Norm.size_type_label("Huge", "Dragon"), "Riesiger Drache", "de: size adjective follows the gender (m)")
	eq(Norm.duration_text("Concentration, up to 10 minutes"), "bis zu 10 Minuten", "de: duration")
	eq(Norm.time_text("reaction, which you take when hit"), "Reaktion", "de: casting time")
	eq(Norm.cost_text(0.5), "5 SM", "de: coins")
	eq(Norm.die_label("d8"), "W8", "de: dice notation")
	eq(Norm.rarity_label("Uncommon"), "Ungewöhnlich", "de: rarity")
	eq(Render.key_label("casting_time"), "Zeitaufwand", "de: renderer key label")
	eq(Render.key_label("group"), "Gruppe", "de: context key")
	var o5 := _manifest()
	var e := Norm.build(o5, _col(o5, "spell"), _find(fx["o5_spells"], "_fireball"), 123)
	eq(e["summary"], "3. Grad Hervorrufung · 150 ft · Sofort", "de: spell summary")
	eq(e["data"]["school"], "Evocation", "de: rule content stays untranslated")
	check((e["tags"] as Array).has("school:evocation"), "de: facet tags stay stable keys")
	var preset_keys := PackedStringArray()
	for p in Compendium.presets():
		preset_keys.append(str(p["name"]))
		preset_keys.append(str(p["description"]))
	eq(Array(I18n.missing("de", preset_keys)), [], "de: preset names and descriptions translated")
	I18n.setup("en")
	eq(I18n.t("Manage sources"), "Manage sources", "back to English")
	eq(Norm.size_type_label("Large", "Aberration"), "Large Aberration", "en: no gender forms")

# ================================================================ presets

func _test_presets() -> void:
	var presets := Compendium.presets()
	var ids := PackedStringArray()
	for p in presets:
		ids.append(str(p["id"]))
		eq(Compendium.validate_manifest(p), "", "preset %s validates" % p["id"])
		check(not str(p.get("license", "")).is_empty() and not str(p.get("attribution", "")).is_empty(), "preset %s has license + attribution" % p["id"])
		check(not str(p.get("name", "")).to_lower().contains("dungeons") and not str(p.get("description", "")).to_lower().contains("dungeons & dragons"), "preset %s trademark hygiene" % p["id"])
		check(not bool(p["installed"]), "preset %s not installed initially" % p["id"])
	for want: String in ["open5e-srd-2024", "5e-bits-2024", "open5e-srd-2014", "open5e-black-flag", "open5e-a5e", "open5e-tob"]:
		check(ids.has(want), "preset shipped: " + want)
	eq(ids[0], "open5e-srd-2024", "recommended preset first")
	for p in presets:
		match str(p["id"]):
			"open5e-srd-2024":
				check(not Compendium.is_ogl(p), "SRD 5.2 is not OGL gated")
				var types := PackedStringArray()
				for c in Map.collections_for(p):
					types.append(str(c["type"]))
				for t: String in Compendium.TYPES:
					check(types.has(t), "SRD 5.2 preset covers " + t)
			"open5e-tob", "open5e-a5e":
				check(Compendium.is_ogl(p), "%s is OGL gated" % p["id"])
				check(Compendium.license_notice(p).contains("Open Game License"), "OGL notice text")
			"foundry-pf2e":
				var pc := Map.collections_for(p)
				eq(pc[0]["adapter"], "json_index", "pf2e adapter")
				check(str(pc[0]["url"]).contains("git/trees"), "pf2e index url")
	eq(Compendium.add_preset("nope")["ok"], false, "unknown preset")
	eq(Compendium.validate_manifest({"type": "ftp", "name": "x"}).is_empty(), false, "invalid type rejected")
	eq(Compendium.validate_manifest({"type": "json_file", "name": "x", "url": "notaurl"}).is_empty(), false, "invalid url rejected")
	eq(Compendium.system_label("dnd5e-2024"), "5E (2024) compatible · SRD 5.2", "system label")

# ================================================================ sync engine

func _test_sync() -> void:
	var r := Compendium.add_source(_manifest())
	check(r["ok"] and r["id"] == "t-srd", "add_source: " + str(r))
	var src := Compendium.get_source("t-srd")
	check(not src["installed"] and src["count"] == 0 and not src["needs_ack"], "fresh source status")
	fail_once = {"/creatures/": 429, "/feats/": 503}
	requests.clear()
	var progress := {"n": 0, "last": 0.0, "mono": true}
	var on_progress := func(_id: String, info: Dictionary) -> void:
		progress["n"] += 1
		if float(info["fraction"]) + 0.0001 < float(progress["last"]):
			progress["mono"] = false
		progress["last"] = float(info["fraction"])
	Compendium.sync_progress.connect(on_progress)
	var finished := {"ok": false, "n": 0}
	var on_finished := func(_id: String, ok: bool, _msg: String) -> void:
		finished["ok"] = ok
		finished["n"] += 1
	Compendium.sync_finished.connect(on_finished)
	var ok: bool = await Compendium.sync("t-srd")
	Compendium.sync_progress.disconnect(on_progress)
	Compendium.sync_finished.disconnect(on_finished)
	check(ok, "sync ok: " + str(Compendium.get_source("t-srd")["error"]))
	check(finished["ok"] and finished["n"] == 1, "sync_finished emitted once")
	check(progress["n"] > 8 and progress["mono"] and is_equal_approx(progress["last"], 1.0), "progress monotonic to 1.0: " + str(progress))
	# 10 distinct requests (classes shared) + spells page 2 + 2 retries
	eq(requests.size(), 13, "request count (paging + retries)")
	check(str(requests[0][0]).contains("document__key__in=srd-2024") and str(requests[0][0]).contains("limit=3"), "params in url: " + str(requests[0][0]))
	check(str(requests[1][0]).contains("page=2"), "follows next url")
	src = Compendium.get_source("t-srd")
	eq(src["counts"], {"spell": 5, "monster": 3, "species": 1, "class": 1, "subclass": 1, "feat": 1, "background": 1, "item": 2, "magic_item": 2, "rule": 1, "condition": 2}, "counts per type")
	eq(src["count"], 20, "total count")
	check(src["installed"] and not src["stale"] and int(src["fetched_at"]) > 0 and str(src["error"]).is_empty(), "synced status")
	var dir := App.ws("compendium", "cache", "t-srd")
	for fn: String in ["raw/spells.json", "raw/creatures.json", "raw/classes.json", "raw/5e-srd-conditions.json", "index.json", "meta.json", "entries/spell.0.json", "entries/monster.0.json"]:
		check(FileAccess.file_exists(dir.path_join(fn)), "cache file " + fn)
	eq((Store.read_json(dir.path_join("raw/spells.json")) as Array).size(), 5, "raw pages merged")
	check(Store.list_files(dir.path_join("raw")).size() == 10 and not _has_tmp(dir), "no temp files left (atomic writes)")
	eq(Compendium.count(), 20, "count()")
	eq(Compendium.systems().size(), 1, "systems()")


func _has_tmp(dir: String) -> bool:
	for p in Store.walk(dir):
		if p.ends_with(".tmp"):
			return true
	return false

# ================================================================ search / filters

func _names(rows: Array) -> Array:
	var out: Array = []
	for r: Dictionary in rows:
		out.append(r["name"])
	return out


func _test_search() -> void:
	eq(_names(Compendium.search("fire")), ["Fireball"], "substring search")
	eq(_names(Compendium.search("FIRE", ["monster"])), [], "type filter excludes")
	eq(_names(Compendium.search("a", ["spell"])), ["Acid Arrow", "Detect Magic", "Fireball"], "prefix hits first, then substring")
	eq(_names(Compendium.search("gob bo")), ["Goblin Boss"], "all words must match")
	eq(_names(Compendium.search("", ["spell"], 2)), ["Acid Arrow", "Detect Magic"], "limit")
	eq(_names(Compendium.search("", ["spell"], 0, {"tags": ["level:3"]})), ["Fireball"], "tag filter")
	eq(_names(Compendium.search("", ["spell"], 0, {"tags": ["class:wizard", "concentration"]})), ["Detect Magic"], "all tags must match")
	eq(_names(Compendium.search("", ["monster"], 0, {"num_min": 1.0})), ["Adult Red Dragon", "Goblin Boss"], "num_min")
	eq(_names(Compendium.search("", ["monster"], 0, {"num_max": 1.0, "sort": "num"})), ["Giant Fly", "Goblin Boss"], "num_max + sort by num")
	eq(Compendium.search("", [], 0, {"system": "pf2e"}).size(), 0, "system filter")
	eq(Compendium.search("", [], 0, {"source": "t-srd"}).size(), 20, "source filter")
	eq(Array(Compendium.tag_values("school:", ["spell"])), ["abjuration", "divination", "evocation"], "tag_values")
	eq(Compendium.type_counts()["spell"], 5, "type_counts")
	eq(Compendium.count(["monster"]), 3, "count(types)")
	var row := Compendium.search("fireball")[0]
	for k: String in ["id", "source", "system", "type", "name", "summary", "tags", "num", "license"]:
		check(row.has(k), "row key " + k)
	var e := Compendium.get_entry(row["id"])
	eq(e["name"], "Fireball", "get_entry")
	eq(e["data"]["level"], 3, "get_entry data")
	check(str(e["body_md"]).contains("8d6"), "get_entry body")
	e["name"] = "changed"
	eq(Compendium.get_entry(row["id"])["name"], "Fireball", "get_entry returns a copy")
	eq(Compendium.get_entry("t-srd:spell:nope"), {}, "unknown entry")
	eq(Compendium.get_entry("garbage"), {}, "malformed id")
	# favorites
	Compendium.set_favorite(row["id"], true)
	check(Compendium.is_favorite(row["id"]), "favorite set")
	eq(_names(Compendium.search("", [], 0, {"favorites": true})), ["Fireball"], "favorites filter")
	# speed: 5k rows
	var t0 := Time.get_ticks_usec()
	for i in 50:
		Compendium.search("o", [], 100)
	check(Time.get_ticks_usec() - t0 < 200000, "search speed")


func _test_to_creature() -> void:
	var e := Compendium.get_entry(Compendium.search("goblin boss")[0]["id"])
	var c := Compendium.to_creature(e)
	var tmpl := Model.creature()
	for k: String in tmpl:
		check(c.has(k), "creature key " + k)
		check(typeof(c[k]) == typeof(tmpl[k]) or (typeof(c[k]) in [TYPE_INT, TYPE_FLOAT] and typeof(tmpl[k]) in [TYPE_INT, TYPE_FLOAT]), "creature type of " + k)
	eq(c["name"], "Goblin Boss", "creature name")
	eq(c["darkvision"], 12.0, "darkvision 60 ft -> 12 cells")
	eq(c["ac"], 17, "creature ac")
	eq(c["hp"], 21, "creature hp")
	eq(c["cr"], "1", "creature cr")
	eq(c["speed"], "30 ft.", "creature speed")
	eq(c["skills"], "Stealth +6", "creature skills")
	eq(c["senses"], "Darkvision 60 ft., Passive Perception 9", "creature senses")
	eq(c["size"], "Small", "creature size")
	eq(c["init_bonus"], 2, "creature init")
	eq(c["compendium_id"], e["id"], "creature origin")
	eq((c["actions"] as Array).size(), 5, "creature actions")
	for a: Dictionary in c["actions"]:
		check(a["kind"] in ["action", "bonus", "reaction", "legendary"], "creature action kind")
	check(str(c["notes"]).contains("Test SRD"), "creature notes carry the source")
	var d := Compendium.to_creature(Compendium.get_entry(Compendium.search("adult red")[0]["id"]))
	eq(d["token_size"], 3.0, "huge token size")
	eq(d["darkvision"], 24.0, "dragon darkvision cells")
	eq(d["immunities"], "fire", "dragon immunities")
	check(str(d["speed"]).contains("Fly 80 ft."), "dragon speed text: " + str(d["speed"]))
	eq(d["type"], "Dragon", "creature type is free text in the UI language")
	eq(d["size"], "Huge", "creature size stays the English key")
	check(str(d["saves"]).contains("Dex +6") and not str(d["saves"]).contains("Str"), "only proficient saves: " + str(d["saves"]))
	eq(Compendium.to_creature({}), {}, "empty entry")


func _test_render() -> void:
	var src := Compendium.get_source("t-srd")
	for row in Compendium.search("", [], 0):
		var e := Compendium.get_entry(row["id"])
		var md := Render.markdown(e, src)
		check(not md.is_empty(), "render %s" % row["id"])
		check(not Markdown.to_bbcode(md).is_empty(), "bbcode %s" % row["id"])
	var spell := Render.markdown(Compendium.get_entry(Compendium.search("fireball")[0]["id"]), src, true)
	for part: String in ["# Fireball", "*Level 3 spell · Evocation*", "**Casting time:** Action", "**Range:** 150 ft", "**Duration:** Instantaneous", "**Classes:** Sorcerer, Wizard", "Saving throw: Dexterity", "Source: Test SRD (CC-BY-4.0)", "Test attribution"]:
		check(spell.contains(part), "spell card contains '%s'" % part)
	var mon := Render.markdown(Compendium.get_entry(Compendium.search("adult red")[0]["id"]), src)
	for part: String in ["*Huge Dragon, chaotic evil*", "**Armor Class:** 19", "**Hit Points:** 256 (19d12+133)", "Fly 80 ft.", "| STR | DEX |", "27 (+8)", "**Immunities:** Fire", "Blindsight 60 ft.", "**Challenge rating:** 17 (18,000 XP, PB +6)", "## Traits", "## Actions", "## Legendary actions", "**Rend.**"]:
		check(mon.contains(part), "stat block contains '%s'" % part)
	check(mon.find("## Actions") < mon.find("## Legendary actions"), "actions grouped by kind in order")
	var gob := Render.markdown(Compendium.get_entry(Compendium.search("goblin boss")[0]["id"]), src)
	check(gob.contains("## Bonus actions") and gob.contains("## Reactions") and not gob.contains("## Legendary"), "goblin action groups")
	var generic := Render.markdown({"type": "trap", "name": "Pit", "data": {"danger": "low", "dc": 12.0}, "body_md": "A hole."})
	check(generic.contains("| Danger | low |") and generic.contains("| Dc | 12 |") and generic.ends_with("A hole."), "generic fallback: " + generic)

# ================================================================ cache round trip / conditional / renormalize

func _test_cache_round_trip() -> void:
	Compendium.reload()
	eq(Compendium.count(), 20, "index survives reload (offline-first)")
	eq(_names(Compendium.search("fire")), ["Fireball"], "search after reload")
	eq(Compendium.get_entry("t-srd:monster:srd-2024_goblin-boss")["data"]["ac"], 17, "entry after reload")
	check(Compendium.is_favorite("t-srd:spell:srd-2024_fireball"), "favorites persisted")
	eq(Compendium.get_source("t-srd")["count"], 20, "source count after reload")
	# renormalize without any request
	requests.clear()
	check(await Compendium.renormalize("t-srd"), "renormalize")
	eq(requests.size(), 0, "renormalize makes no request")
	eq(Compendium.count(), 20, "count after renormalize")
	# conditional re-sync: validators are sent, 304 keeps the cache
	not_modified = true
	requests.clear()
	var ok: bool = await Compendium.sync("t-srd")
	not_modified = false
	check(ok, "conditional sync ok")
	eq(requests.size(), 10, "one conditional request per collection")
	var with_validator := 0
	for rq: Array in requests:
		for h: Variant in rq[1]:
			if str(h).begins_with("If-Modified-Since: Mon") or str(h) == "If-None-Match: \"abc\"":
				with_validator += 1
	eq(with_validator, 10, "validators sent")
	eq(Compendium.count(), 20, "count after 304 sync")
	# force ignores validators
	requests.clear()
	ok = await Compendium.sync("t-srd", {"force": true})
	var cond := 0
	for rq: Array in requests:
		for h: Variant in rq[1]:
			if str(h).begins_with("If-"):
				cond += 1
	check(ok and cond == 0, "forced sync sends no validators")
	# enable toggle
	Compendium.set_source_enabled("t-srd", false)
	eq(Compendium.count(), 0, "disabled source is hidden")
	check(not Compendium.get_row("t-srd:spell:srd-2024_fireball").is_empty(), "get_row still finds disabled rows")
	Compendium.reload()
	eq(Compendium.get_source("t-srd")["enabled"], false, "enabled flag persisted")
	Compendium.set_source_enabled("t-srd", true)
	eq(Compendium.count(), 20, "re-enabled")
	# failing source keeps old cache and reports the error
	var m := _manifest()
	m["base_url"] = "https://down.test/v2"
	m["collections"] = [{"type": "spell", "endpoint": "/spells/"}]
	m["id"] = "t-down"
	Compendium.add_source(m)
	ok = await Compendium.sync("t-down")
	check(not ok and str(Compendium.get_source("t-down")["error"]).contains("404"), "failed sync reports error: " + str(Compendium.get_source("t-down")["error"]))
	Compendium.remove_source("t-down")

# ================================================================ json_file (local) + license gating

func _test_json_file_and_gating() -> void:
	var path := App.ws("my-monsters.json")
	Store.write_json(path, {"data": {"monsters": fx["bits_monsters"]}})
	var r := Compendium.add_source({"name": "Hausmonster", "system": "dnd5e-2024", "license": "privat", "type": "json_file", "map_preset": "5e_bits",
		"collections": [{"type": "monster", "path": path, "root_path": "data.monsters"}]})
	check(r["ok"] and r["id"] == "hausmonster", "local source added: " + str(r))
	var t: Dictionary = await Compendium.test_source(Compendium.get_source("hausmonster"))
	check(t["ok"] and t["samples"][0]["name"] == "Goblin Warrior", "test_source: " + str(t))
	check(await Compendium.sync("hausmonster"), "local sync")
	eq(_names(Compendium.search("goblin", ["monster"])), ["Goblin Boss", "Goblin Warrior"], "two sources merged in search")
	eq(_names(Compendium.search("goblin", ["monster"], 0, {"source": "hausmonster"})), ["Goblin Warrior"], "source scoped")
	eq((await Compendium.test_source({"name": "x", "type": "json_file", "url": "/does/not/exist.json"}))["ok"], false, "test_source failure")
	Compendium.remove_source("hausmonster")
	# OGL gating
	r = Compendium.add_source({"id": "t-ogl", "name": "OGL Monsters", "system": "dnd5e-2014", "license": "OGL-1.0a", "attribution": "Section 15 text",
		"type": "open5e_v2", "base_url": "https://ogl.test/v2", "params": {"document__key": "tob"}, "collections": [{"type": "monster", "endpoint": "/creatures/"}]})
	check(r["ok"], "ogl source added")
	check(Compendium.needs_license_ack("t-ogl") and Compendium.get_source("t-ogl")["needs_ack"], "OGL source needs acknowledgment")
	check(not Compendium.needs_license_ack("t-srd"), "CC-BY source needs none")
	requests.clear()
	var ok: bool = await Compendium.sync("t-ogl")
	check(not ok and requests.is_empty(), "sync blocked before acknowledgment (no request made)")
	check(str(Compendium.get_source("t-ogl")["error"]).contains("license"), "blocked sync explains why")
	Compendium.acknowledge_license("t-ogl")
	check(not Compendium.needs_license_ack("t-ogl"), "acknowledged")
	ok = await Compendium.sync("t-ogl")
	check(ok and Compendium.get_source("t-ogl")["count"] == 3, "sync after acknowledgment")
	Compendium.reload()
	check(not Compendium.needs_license_ack("t-ogl"), "acknowledgment persisted")
	var attrs := Compendium.attributions()
	var found := false
	for a in attrs:
		found = found or (a["id"] == "t-ogl" and a["attribution"] == "Section 15 text")
	check(found, "attributions()")
	Compendium.remove_source("t-ogl")
	check(Compendium.get_source("t-ogl").is_empty() and not DirAccess.dir_exists_absolute(App.ws("compendium", "cache", "t-ogl")), "remove_source deletes manifest + cache")

# ================================================================ cancel

func _test_cancel() -> void:
	slow = true
	requests.clear()
	var done := {"ok": true, "set": false}
	var runner := func() -> void:
		done["ok"] = await Compendium.sync("t-srd", {"force": true})
		done["set"] = true
	runner.call()
	await get_tree().process_frame
	check(Compendium.is_syncing("t-srd") and Compendium.get_source("t-srd")["syncing"], "is_syncing")
	check(not await Compendium.sync("t-srd"), "second sync of the same source is rejected")
	Compendium.cancel_sync("t-srd")
	var guard := 0
	while not done["set"] and guard < 600:
		guard += 1
		await get_tree().process_frame
	slow = false
	check(done["set"] and not done["ok"], "cancelled sync returns false")
	check(requests.size() < 11, "cancel stops requesting (%d)" % requests.size())
	check(not Compendium.is_syncing(), "queue empty after cancel")
	eq(Compendium.count(), 20, "cache untouched by cancelled sync")

# ================================================================ view smoke

func _make_view() -> Control:
	var view: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(view)
	return view


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _test_view_empty() -> void:
	eq(Compendium.sources().size(), 0, "no sources at start")
	var view := _make_view()
	await _frames(3)
	check((view.get("_first_run") as Control).visible, "first-run state visible with empty cache")
	check(not (view.get("_browse") as Control).visible, "browse hidden with empty cache")
	view.call("open", {"tab": "sources"})
	await _frames(3)
	check((view.get("_sources_panel") as Control).visible, "source manager opens")
	check((view.get("_sources_box") as Control).get_child_count() >= 8, "preset gallery lists presets")
	view.call("_custom_manifest", {"type": "open5e_v2", "doc": "tob2, vom", "name": "X"})
	eq(view.call("_custom_manifest", {"type": "open5e_v2", "doc": "tob2, vom", "name": "X"})["params"], {"limit": "500", "document__key__in": "tob2,vom"}, "custom open5e manifest")
	eq(Compendium.validate_manifest(view.call("_custom_manifest", {"type": "json_file", "url": "/a/b.json", "name": "X", "entry_type": "monster"})), "", "custom json_file manifest validates")
	view.call("_toggle_sources")
	await _frames(2)
	check((view.get("_first_run") as Control).visible, "back to first-run state")
	view.queue_free()
	await _frames(2)


func _test_view_with_data() -> void:
	var view := _make_view()
	await _frames(3)
	check((view.get("_browse") as Control).visible, "browse visible with data")
	var tree: Tree = view.get("_tree")
	var pills: Dictionary = view.get("_type_buttons")
	# conditions no source describes (rule conditions, own ones) are listed next to the 20 source rows
	eq(tree.get_root().get_child_count(), 20 + CompConditions.count("-"), "list shows all rows")
	check(tree.hide_root, "wave 5: result list hides its root")
	var flat_row := tree.get_root().get_first_child()
	while flat_row != null:
		check(flat_row.get_first_child() == null, "wave 5: result rows have no children (flat list, nothing to fold)")
		flat_row = flat_row.get_next()
	check(pills.has("") and pills.has("spell") and pills.has("monster"), "type pills")
	check((pills["spell"] as Button).text.begins_with("Spells") and (pills["spell"] as Button).text.ends_with("5"), "pill title: " + (pills["spell"] as Button).text)
	# every type + every row renders
	for t: String in pills.keys():
		view.call("_select_type", t)
		await _frames(1)
		check((pills[t] as Button).button_pressed, "pill pressed: " + t)
		var it := tree.get_root().get_first_child()
		while it != null:
			view.call("_show_entry", str(it.get_metadata(0)))
			# monsters: the stat block (layout D), other entries: the text
			check(not (view.get("_text") as RichTextLabel).text.is_empty() or (view.get("_stat_head") as Node).get_node_or_null("StatBlock") != null \
				or (view.get("_cond_box") as Control).visible,
				"detail renders " + str(it.get_metadata(0)))
			it = it.get_next()
	# spell filters
	view.call("open", {"type": "spell", "query": "a"})
	await _frames(3)
	eq(tree.get_root().get_child_count(), 3, "open({type, query}) filters the list")
	check((view.get("_filter_row") as Control).visible and (view.get("_filter_row") as Control).get_child_count() >= 5, "spell quick filters")
	view.call("_set_f", "level", "3")
	eq(tree.get_root().get_child_count(), 1, "level filter")
	view.call("_set_f", "level", "")
	view.call("_set_f", "concentration", true)
	eq(tree.get_root().get_child_count(), 1, "concentration filter")
	# monster CR range
	view.call("open", {"type": "monster", "query": ""})
	await _frames(3)
	eq(tree.get_root().get_child_count(), 3, "monster tab")
	view.call("_set_f", "cr_min", 1.0)
	view.call("_set_f", "cr_max", 5.0)
	eq(tree.get_root().get_child_count(), 1, "CR range filter")
	# open by entry id
	view.call("open", {"entry_id": "t-srd:monster:srd-2024_adult-red-dragon"})
	await _frames(3)
	eq((view.get("_title") as Label).text, "Adult Red Dragon", "open({entry_id}) shows the entry")
	check((view.get("_stat_head") as Node).find_child("Section_legendary", true, false) != null, "stat block shown (layout D, legendary actions)")
	check((view.get("_detail") as Control).visible, "detail visible")
	check((view.get("_actions") as Control).get_child_count() >= 3, "detail actions")
	view.call("_toggle_favorite")
	check(Compendium.is_favorite("t-srd:monster:srd-2024_adult-red-dragon"), "favorite toggled from the view")
	view.call("_copy_markdown", "t-srd:monster:srd-2024_adult-red-dragon")
	if not App.is_headless():
		check(DisplayServer.clipboard_get().begins_with("# Adult Red Dragon"), "markdown copied")
	# library hand-over (the Library module may still be a stub in parallel builds)
	var lib := get_node_or_null("/root/Library")
	if lib != null and lib.has_method("create_item"):
		var boss := "t-srd:monster:srd-2024_goblin-boss"
		eq(Compendium.library_item_for(boss), "", "wave 5: no library item for the monster yet")
		view.call("_add_to_library", boss)
		var lib_id := Compendium.library_item_for(boss)
		check(not lib_id.is_empty(), "wave 5: library_item_for finds the item made by the view")
		var item := Compendium.add_to_library(boss)
		eq(str(item.get("id", "")), lib_id, "wave 5: add_to_library reuses the existing item")
		eq(str((item.get("meta", {}) as Dictionary).get("compendium_id", "")), boss, "wave 5: item meta carries the compendium id")
		var copy := Compendium.add_to_library(boss, {"duplicate": true, "name": "Boss 2"})
		check(not copy.is_empty() and str(copy["id"]) != lib_id and copy["name"] == "Boss 2", "wave 5: add_to_library(duplicate)")
		eq(Compendium.add_to_library("t-srd:spell:nope"), {}, "wave 5: unknown entry is not added")
		var en := Compendium.to_encounter_entry(boss, 3)
		eq([en["name"], en["count"], en["hp"], en["ac"], en["cr"], en["compendium_id"], en["creature_id"]],
			["Goblin Boss", 3, 21, 17, "1", boss, lib_id], "wave 5: to_encounter_entry")
		for k: String in Model.encounter_entry():
			check(en.has(k), "encounter entry key " + k)
		view.call("_show_entry", boss)
		var labels: Array = []
		for b in (view.get("_actions") as Control).get_children():
			if b is Button:
				labels.append((b as Button).text)
		check(labels.has("Show own copy"), "wave 5 (bestiary merge): detail offers 'Show own copy' for a monster added earlier: " + str(labels))
		lib.call("delete_items", [lib_id, str(copy.get("id", ""))])
	# source manager with an installed source
	view.call("_toggle_sources")
	await _frames(3)
	check((view.get("_sources_panel") as Control).visible, "source manager with data")
	view.call("_toggle_sources")
	await _frames(2)
	view.queue_free()
	await _frames(2)


func _test_remove() -> void:
	Compendium.remove_source("t-srd")
	eq(Compendium.count(), 0, "empty after remove")
	eq(Compendium.sources().size(), 0, "no sources after remove")
	eq(Compendium.favorites().size() >= 0, true, "favorites accessible")
