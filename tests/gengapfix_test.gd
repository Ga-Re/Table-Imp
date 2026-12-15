extends Node
## gengap-fix (wave 8) regression tests — one block per review finding (docs/reports/fix-input/w8-gengap.md):
##  D1  every magic item name of the SRD 5.2 (Open5e) compendium has a German name (fixture of all 760 names),
##      results generated from that compendium in German carry no English item and no warning
##  D2  translate() keeps person and place names (seed sweep), Recent comes back with the same names
##  D3  no magic item twice in a hoard with a 1-item compendium pool (top-up), a forced repeat is merged (×N)
##  D4  compendium consumables are valued at half the rarity value like SRD 5.2.1
##  D5  "Add to scene" of an NPC result creates an NPC entity + a linked scene note (not convertible)
##  D6  the "generated" tag is created in the active language
##  D8  the NPC list scrolls to the opened NPC
##  D9  an NPC's own note converts back with gender, age, occupation and stat block, no stray blank lines
##  D10 one note belongs to one NPC (both sides of the link stay in sync)
##  D11 a sync-conflict copy "<id> 2.json" does not bring a deleted NPC back
##  D12 NPCs of a deleted campaign appear under "No campaign"
##  D13 tables inside fenced code are not imported

const FIXTURE := "res://tests/gengapfix_open5e_srd2024_magic_items.json"
const BIG := "gengapfix-srd2024"
const TINY := "gengapfix-tiny"
const RARITY_RANK := {"common": 1, "uncommon": 2, "rare": 3, "very rare": 4, "legendary": 5, "artifact": 6}

var failures := 0
var checks := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	I18n.setup("en")
	GenItems.reset()
	NpcStore.reset()
	_d1_fixture_names()
	_d1_shop_names_consistent()
	_install_source(BIG, "SRD 5.2 (fixture)", _fixture_rows())
	_install_source(TINY, "Tiny (fixture)", [["Potion of Climbing", "potion", "common"]])
	Compendium.set_source_enabled(TINY, false)
	_d1_results_from_compendium()
	_d4_consumable_values()
	_d3_no_repeats()
	_d2_names_kept()
	await _d2_recent_names()
	_d5_add_to_scene_npc()
	_d6_generated_tag()
	await _d8_scroll_to_npc()
	_d9_convert_own_note()
	_d10_one_note_one_npc()
	_d11_conflict_copy()
	_d12_deleted_campaign()
	_d13_fenced_tables()
	Compendium.remove_source(BIG)
	Compendium.remove_source(TINY)
	I18n.setup("en")
	print("gengapfix_test: %d checks, %d failures" % [checks, failures])

# ---------------------------------------------------------------- helpers

func _fixture_rows() -> Array:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))
	return (d as Dictionary).get("items", []) if d is Dictionary else []


## A compendium source in the (isolated) test workspace made from [name, category, rarity] rows.
func _install_source(id: String, name: String, items: Array) -> void:
	var root := App.ws("compendium")
	var cache := root.path_join("cache").path_join(id)
	Store.ensure_dir(cache)
	Store.ensure_dir(root.path_join("sources"))
	var rows: Array = []
	for i in items.size():
		var it: Array = items[i]
		rows.append(["%s-%d" % [id, i], "magic_item", str(it[0]), "", ["category:" + str(it[1]), "rarity:" + str(it[2])],
			float(RARITY_RANK.get(str(it[2]), 0)), 0])
	Store.write_json(cache.path_join("index.json"), {"v": Compendium.SCHEMA_VERSION, "source": id, "rows": rows})
	Store.write_json(cache.path_join("meta.json"), {"schema_version": Compendium.SCHEMA_VERSION, "count": 0, "lang": I18n.language})
	Store.write_json(root.path_join("sources").path_join(id + ".json"), {"id": id, "name": name, "system": "dnd5e-2024",
		"license": "CC-BY-4.0", "attribution": "SRD 5.2.1 by Wizards of the Coast LLC, CC-BY-4.0 (test fixture).",
		"type": "open5e_v2", "enabled": true, "collections": []})
	Compendium.reload()
	check(Compendium.search("", ["magic_item"], 0, {"source": id}).size() == items.size(), "fixture source %s installed" % id)


func _magic_rows(r: Dictionary) -> Array:
	return (GenEngine.get_field(r, "magic").get("data", {}) as Dictionary).get("rows", [])

# ---------------------------------------------------------------- D1

func _d1_fixture_names() -> void:
	var rows := _fixture_rows()
	check(rows.size() == 760, "fixture has the 760 open5e-srd-2024 names (%d)" % rows.size())
	var missing: Array = []
	var by_de := {}
	var clashes: Array = []
	for it: Array in rows:
		var en := str(it[0])
		var de := GenItems.german(en)
		if de.is_empty():
			missing.append(en)
			continue
		if by_de.has(de) and str(by_de[de]) != en:
			clashes.append("%s = %s → %s" % [by_de[de], en, de])
		by_de[de] = en
	check(missing.is_empty(), "every SRD 5.2 (Open5e) item has a German name — %d without: %s" % [missing.size(), missing.slice(0, 20)])
	check(clashes.is_empty(), "two different items never share a German name: %s" % [clashes.slice(0, 10)])
	var expect := {
		"Longsword (+1)": "Langschwert, +1", "Chain Shirt (+3)": "Kettenhemd, +3", "Ammunition (+2)": "Munition, +2",  # i18n-ok
		"Defender (Longsword)": "Verteidiger (Langschwert)", "Giant Slayer (Maul)": "Riesentöter (Zweihandhammer)",  # i18n-ok
		"Nine Lives Stealer (Sling)": "Neunlebenräuber (Schleuder)", "Oathbow (Longbow)": "Schwurbogen (Langbogen)",  # i18n-ok
		"Flame Tongue Rapier": "Flammenzunge (Rapier)", "Vicious Warhammer": "Grausamer Kriegshammer",  # i18n-ok
		"Vicious Longsword": "Grausames Langschwert", "Vicious Whip": "Grausame Peitsche",  # i18n-ok
		"Dancing Scimitar": "Tanzender Krummsäbel", "Vorpal Glaive": "Vorpal-Glefe", "Berserker Halberd": "Berserker-Hellebarde",  # i18n-ok
		"Demon Plate Armor": "Dämonen-Plattenrüstung", "Elven Chain Shirt": "Elfisches Kettenhemd",  # i18n-ok
		"Elven Chain Mail": "Elfischer Kettenpanzer", "Dwarven Half Plate": "Zwergische Halbplattenrüstung",  # i18n-ok
		"Longsword of Wounding": "Langschwert des Verwundens", "Glaive of Life Stealing": "Glefe des Lebensraubs",  # i18n-ok
		"Half Plate Armor of Etherealness": "Halbplattenrüstung der Körperlosigkeit",  # i18n-ok
		"Ammunition of Dragon Slaying": "Tödliche Munition (Drachen)", "Ammunition of Undead Slaying": "Tödliche Munition (Untote)",  # i18n-ok
		"Adamantine Armor (Plate)": "Adamantrüstung (Plattenrüstung)",  # i18n-ok
		"Armor of Resistance (Chain Mail)": "Rüstung des Widerstands (Kettenpanzer)",  # i18n-ok
		"Armor of Resistance (Fire)": "Rüstung des Widerstands (Feuer)",  # i18n-ok
		"Belt of Giant Strength (Fire)": "Gürtel der Riesenstärke (Feuerriese)",  # i18n-ok
		"Belt of Giant Strength (Cloud)": "Gürtel der Riesenstärke (Wolkenriese)",  # i18n-ok
		"Belt of Giant Strength (Frost or Stone)": "Gürtel der Riesenstärke (Frostriese oder Steinriese)",  # i18n-ok
		"Hammer of Thunderbolts (Maul)": "Donnerkeilhammer (Zweihandhammer)", "Dragon Orb": "Drachenkugel",  # i18n-ok
	}
	for en: String in expect:
		check(GenItems.german(en) == str(expect[en]), "%s → %s (got %s)" % [en, expect[en], GenItems.german(en)])
	# the same item in two spellings has the same German name
	check(GenItems.german("Elven Chain Shirt") == GenItems.german("Elven Chain"), "Elven Chain Shirt = bundled Elven Chain")
	check(GenItems.german("Ammunition (+3)") == GenItems.german("Ammunition, +3"), "Ammunition (+3) = Ammunition, +3")
	# a plain weapon is not a magic item name on its own; unknown words stay unknown
	check(GenItems.german("Zorbo's Unheard-of Spoon").is_empty() and GenItems.german("Shiny Longsword").is_empty(), "unknown names stay unknown")


func _d1_shop_names_consistent() -> void:
	# weapon / armour German names in item names = the shop's equipment names (one wording in the app)
	var bases: Dictionary = GenEngine.data("item_names_de").get("bases", {})
	var n := 0
	for row: Array in GenEngine.data("shop").get("items", []):
		if str(row[3]) in ["weapon", "armor"] and bases.has(str(row[0])):
			n += 1
			check(str(bases[str(row[0])][0]) == str(row[1]), "same German name in shop and item names: %s (%s / %s)" % [row[0], row[1], bases[str(row[0])][0]])
	check(n >= 45, "every shop weapon / armour has a base name (%d)" % n)


func _d1_results_from_compendium() -> void:
	I18n.setup("de")
	GenItems.reset()
	check(GenEngine.compendium_has_magic_items(), "auto source = the fixture compendium")
	var rows_n := 0
	var untranslated := 0
	var warnings := 0
	var compendium_rows := 0
	var ex := {}
	for s in range(1, 121):
		for t: String in GenEngine.TIERS:
			var r := GenEngine.treasure({"mode": "hoard", "tier": t}, s)
			for it: Dictionary in _magic_rows(r):
				rows_n += 1
				compendium_rows += 1 if str(it.get("source", "")) == "compendium" else 0
				if not bool(it.get("translated", true)):
					untranslated += 1
					ex[str(it.get("name_en", ""))] = true
			warnings += 1 if r.has("warning") else 0
	for s in range(1, 61):
		var shop := GenEngine.shop({"kind": "magic", "settlement": "city"}, s)
		for it: Dictionary in _magic_rows(shop):
			rows_n += 1
			if not bool(it.get("translated", true)):
				untranslated += 1
				ex[str(it.get("name_en", ""))] = true
		warnings += 1 if shop.has("warning") else 0
	check(rows_n > 500 and compendium_rows > rows_n / 2, "enough compendium magic rows (%d, %d from the compendium)" % [rows_n, compendium_rows])
	check(untranslated == 0 and warnings == 0, "German results from the SRD 5.2 compendium: %d English rows, %d warnings: %s" % [untranslated, warnings, ex.keys().slice(0, 10)])
	var known := GenItems.known_names()
	var no_de := known.filter(func(k: Dictionary) -> bool: return str(k["german"]).is_empty())
	check(known.size() >= 760 and no_de.is_empty(), "names editor: %d names, %d without German" % [known.size(), no_de.size()])
	I18n.setup("en")

# ---------------------------------------------------------------- D4

func _d4_consumable_values() -> void:
	var cons := {
		"Ammunition of Dragon Slaying": ["weapon", "very rare", 20000], "Ammunition (+3)": ["weapon", "very rare", 20000],
		"Ammunition (+1)": ["weapon", "uncommon", 200], "Elemental Gem": ["wondrous item", "uncommon", 200],
		"Dust of Disappearance": ["wondrous item", "uncommon", 200], "Dust of Sneezing and Choking": ["wondrous item", "uncommon", 200],
		"Necklace of Fireballs": ["wondrous item", "rare", 2000], "Bead of Force": ["wondrous item", "rare", 2000],
		"Potion of Climbing": ["potion", "common", 50], "Oil of Sharpness": ["potion", "very rare", 20000],
		"Sovereign Glue": ["wondrous item", "legendary", 100000], "Marvelous Pigments": ["wondrous item", "very rare", 20000],
	}
	for en: String in cons:
		var c: Array = cons[en]
		check(GenEngine.is_consumable(en, str(c[0])), "%s is a consumable" % en)
		check(GenEngine.magic_value({"name": en, "rarity": c[1], "consumable": GenEngine.is_consumable(en, str(c[0]))}) == int(c[2]), "%s value %d" % [en, c[2]])
	for en2: String in ["Arrow-Catching Shield", "Longsword (+3)", "Vicious Rapier", "Bag of Holding", "Necklace of Prayer Beads", "Feather Token (Anchor)"]:
		check(not GenEngine.is_consumable(en2, "weapon" if en2.contains("sword") or en2.contains("Rapier") else "wondrous item"), "%s is not a consumable" % en2)
	# through the real compendium path: the rows carry the SRD consumable flag and the halved value
	var seen := 0
	for rar: String in ["uncommon", "rare", "very rare", "legendary"]:
		for it: Dictionary in GenEngine.magic_items(rar, [], BIG):
			var en3 := str(it["name_en"])
			if cons.has(en3):
				seen += 1
				check(bool(it["consumable"]) and GenEngine.magic_value(it) == int(cons[en3][2]), "compendium row %s: consumable %s, %d gp" % [en3, it["consumable"], GenEngine.magic_value(it)])
			if en3.ends_with(" Slaying"):
				check(GenEngine.magic_value(it) == 20000, "%s valued 20,000 gp (%d)" % [en3, GenEngine.magic_value(it)])
	check(seen >= 10, "consumables found in the compendium (%d)" % seen)
	# hoard total = coins + parts
	for s in 30:
		var r := GenEngine.treasure({"mode": "hoard", "tier": "t4", "magic_source": BIG}, 900 + s)
		var gp := float(GenEngine.get_field(r, "coins")["data"]["gp"])
		for k: String in ["valuables", "magic"]:
			for row: Dictionary in (GenEngine.get_field(r, k).get("data", {}) as Dictionary).get("rows", []):
				gp += float(row.get("gp", 0))
				if k == "magic":
					var q := int(row.get("qty", 1))
					check(int(row["gp"]) == GenEngine.magic_value(row) * q, "row value = SRD value × qty: %s" % row["name"])
		check(absf(float(GenEngine.get_field(r, "total")["data"]["gp"]) - gp) < 0.01, "total = sum of the parts")

# ---------------------------------------------------------------- D3

func _d3_no_repeats() -> void:
	# a 1-item compendium pool (only "Potion of Climbing" is common) is topped up from the bundled list
	Compendium.set_source_enabled(TINY, true)
	var tdata := GenEngine.data("treasure")
	var tiers: Array = tdata.get("tiers", [])
	var t1: Dictionary = {}
	for t: Dictionary in tiers:
		if str(t.get("key", "")) == "t1":
			t1 = t
	var hd: Dictionary = t1.get("hoard", {})
	var saved_magic: Variant = (hd.get("magic", {}) as Dictionary).duplicate(true)
	hd["magic"] = {"count": "4", "rarity": {"common": 1}}
	var srd_rows := 0
	for s in 40:
		var r := GenEngine.treasure({"mode": "hoard", "tier": "t1", "magic_source": TINY}, 300 + s)
		var keys := {}
		var qty := 0
		for it: Dictionary in _magic_rows(r):
			var k := GenEngine.item_key(it)
			check(not keys.has(k), "seed %d: %s only once" % [300 + s, it["name"]])
			keys[k] = true
			qty += int(it.get("qty", 1))
			srd_rows += 1 if str(it.get("source", "")) == "srd" else 0
		check(qty == 4 and keys.size() == 4, "seed %d: 4 different common items (%d rows, qty %d)" % [300 + s, keys.size(), qty])
		check(str(r.get("attribution", "")).contains("Tiny (fixture)") or _magic_rows(r).all(func(e: Dictionary) -> bool: return str(e["source"]) == "srd"), "attribution names the compendium source")
	check(srd_rows > 0, "the bundled SRD list topped the pool up (%d rows)" % srd_rows)
	# more items than exist at all: the repeat is merged into one row "×N" with the summed value
	hd["magic"] = {"count": "9", "rarity": {"common": 1}}
	var r2 := GenEngine.treasure({"mode": "hoard", "tier": "t1", "magic_source": TINY}, 77)
	var q2 := 0
	var names := {}
	var merged := false
	for it: Dictionary in _magic_rows(r2):
		check(not names.has(GenEngine.item_key(it)), "merged: %s once" % it["name"])
		names[GenEngine.item_key(it)] = true
		q2 += int(it.get("qty", 1))
		if int(it.get("qty", 1)) > 1:
			merged = true
			check(int(it["gp"]) == GenEngine.magic_value(it) * int(it["qty"]), "merged row value summed")
	check(q2 == 9 and merged, "9 items in %d rows, merged %s" % [names.size(), merged])
	var lines: Array = GenEngine.get_field(r2, "magic").get("items", [])
	check(lines.any(func(l: Variant) -> bool: return str(l).contains(" ×")), "item line shows ×N: %s" % [lines])
	hd["magic"] = saved_magic
	# a shop with a 1-item compendium pool is topped up too (a town sells up to 4 common items)
	var more := 0
	for s in 30:
		var shop := GenEngine.shop({"kind": "magic", "settlement": "city", "magic_source": TINY}, 500 + s)
		var common := _magic_rows(shop).filter(func(e: Dictionary) -> bool: return str(e["rarity"]) == "common")
		var ks := {}
		for e: Dictionary in common:
			check(not ks.has(GenEngine.item_key(e)), "shop: %s once" % e["name"])
			ks[GenEngine.item_key(e)] = true
		more = maxi(more, common.size())
	check(more >= 2, "shop offers more than the one compendium common item (%d)" % more)
	Compendium.set_source_enabled(TINY, false)
	# the full compendium: 1200 hoards, never the same item twice
	var dup := 0
	for s in 300:
		for t: String in GenEngine.TIERS:
			var r := GenEngine.treasure({"mode": "hoard", "tier": t}, 10 + s)
			var seen := {}
			for it: Dictionary in _magic_rows(r):
				if seen.has(GenEngine.item_key(it)):
					dup += 1
				seen[GenEngine.item_key(it)] = true
	check(dup == 0, "1200 compendium hoards without a repeated magic item (%d)" % dup)

# ---------------------------------------------------------------- D2

func _d2_names_kept() -> void:
	var changed := 0
	var total := 0
	for kind: String in ["npc", "tavern", "shop", "hook"]:
		var n := 400 if kind == "npc" else 100
		for s in n:
			I18n.setup("en")
			var opts := {"kind": "general", "magic_source": "srd"} if kind == "shop" else {}
			var en := GenEngine.generate(kind, opts, 1000 + s)
			var names_en := GenEngine.proper_names(en)
			I18n.setup("de")
			var de := GenEngine.translate(en)
			check(str(de["lang"]) == "de", "%s %d translated" % [kind, s])
			var names_de := GenEngine.proper_names(de)
			total += 1
			if names_de != names_en:
				changed += 1
				if changed <= 5:
					print("  names changed: %s → %s" % [names_en, names_de])
			# every other field is the German version of the same pick
			var direct := GenEngine.generate(kind, opts, 1000 + s)
			var md_direct := _swap_names(GenEngine.to_markdown(direct), GenEngine.proper_names(direct), names_en)
			check(GenEngine.to_markdown(de) == md_direct, "%s %d: German text, original names" % [kind, s])
			I18n.setup("en")
			var back := GenEngine.translate(de)
			check(GenEngine.to_markdown(back) == GenEngine.to_markdown(en), "%s %d: back to English unchanged" % [kind, s])
	check(changed == 0, "no person / place name changes EN → DE (%d of %d changed)" % [changed, total])
	check(GenEngine.field_text(GenEngine.translate(GenEngine.npc({}, 5)), "name") == GenEngine.field_text(GenEngine.npc({}, 5), "name"), "same language: unchanged")
	I18n.setup("en")


## Replaces the names of `from` by the names of `to` (same keys) in a Markdown text.
func _swap_names(md: String, from: Dictionary, to: Dictionary) -> String:
	var pairs: Array = []
	for k: String in from:
		if from[k] is Array:
			for i in mini((from[k] as Array).size(), (to.get(k, []) as Array).size()):
				pairs.append([str(from[k][i]), str(to[k][i])])
		else:
			pairs.append([str(from[k]), str(to.get(k, from[k]))])
	pairs.sort_custom(func(a: Array, b: Array) -> bool: return str(a[0]).length() > str(b[0]).length())
	for p: Array in pairs:
		if not str(p[0]).is_empty():
			md = md.replace(str(p[0]), "\u0001%d\u0001" % pairs.find(p))
	for i in pairs.size():
		md = md.replace("\u0001%d\u0001" % i, str(pairs[i][1]))
	return md


func _d2_recent_names() -> void:
	I18n.setup("en")
	DirAccess.remove_absolute(GenEngine.recent_path())
	var v: Control = (load("res://gen/gen_view.gd") as GDScript).new()
	add_child(v)
	await get_tree().process_frame
	for _i in 6:
		v.call("_generate", "npc")
	v.call("_generate", "tavern")
	var en_names: Array = ((v.get("_history") as Dictionary).get("npc", []) as Array).map(func(r: Dictionary) -> String: return GenEngine.field_text(r, "name"))
	var tav := GenEngine.proper_names(v.call("result_of", "tavern"))
	v.queue_free()
	await get_tree().process_frame
	I18n.setup("de")
	var v2: Control = (load("res://gen/gen_view.gd") as GDScript).new()
	add_child(v2)
	await get_tree().process_frame
	var hist: Array = (v2.get("_history") as Dictionary).get("npc", [])
	var de_names: Array = hist.map(func(r: Dictionary) -> String: return GenEngine.field_text(r, "name"))
	check(de_names == en_names and not en_names.is_empty(), "Recent NPCs keep their names after the switch: %s / %s" % [en_names, de_names])
	check(hist.all(func(r: Dictionary) -> bool: return str(r["lang"]) == "de"), "… and are German otherwise")
	var tav2 := GenEngine.proper_names(v2.call("result_of", "tavern"))
	check(tav2 == tav, "tavern name, owner and patrons kept: %s / %s" % [tav, tav2])
	v2.queue_free()
	await get_tree().process_frame
	I18n.setup("en")

# ---------------------------------------------------------------- D5 / D6

func _d5_add_to_scene_npc() -> void:
	I18n.setup("en")
	var c := Campaigns.create_campaign("Scene NPC camp")
	var sess := Campaigns.create_session(str(c["id"]), "Session 1")
	var scene := Campaigns.create_scene(str(c["id"]), str(sess["id"]), "Market square")
	var before := NpcStore.count()
	var conv_before := NpcStore.convertible_notes("*").size()
	var r := GenEngine.npc({}, 4711)
	var n := GenEngine.add_to_scene(r, scene)
	check(not n.is_empty() and NpcStore.count() == before + 1, "Add to scene creates an NPC entity (%d → %d)" % [before, NpcStore.count()])
	var npc := NpcStore.get_npc(str(n.get("npc_id", "")))
	check(str(npc.get("name", "")) == GenEngine.field_text(r, "name") and (npc.get("campaign_ids", []) as Array) == [c["id"]], "NPC in the scene's campaign")
	var note: Dictionary = Notes.get_note(str(n.get("id", "")))
	check(str(note.get("scene", "")) == str(scene["id"]) and str(note.get("session", "")) == str(sess["id"]) and str(note.get("campaign", "")) == str(c["id"]), "the note is a scene note")
	check(str(note.get("type", "")) == "npc" and str((note.get("extra", {}) as Dictionary).get("dmc_npc", "")) == str(npc.get("id", "")), "the note is the NPC's own linked note")
	check((npc.get("note_ids", []) as Array).has(str(n["id"])), "the NPC lists the note")
	check(NpcStore.convertible_notes("*").size() == conv_before, "no convert banner for it (%d → %d)" % [conv_before, NpcStore.convertible_notes("*").size()])
	check(str(note.get("body", "")).contains(GenEngine.field_text(r, "personality")), "note body has the NPC's text")
	# other results stay notes
	var nb := NpcStore.count()
	var tn := GenEngine.add_to_scene(GenEngine.tavern({}, 3), scene)
	check(not tn.is_empty() and not tn.has("npc_id") and NpcStore.count() == nb and str(tn.get("scene", "")) == str(scene["id"]), "a tavern stays a scene note")


func _d6_generated_tag() -> void:
	I18n.setup("de")
	var d := NpcStore.from_result(GenEngine.npc({}, 8))
	check((d["tags"] as Array) == ["generiert"], "German NPC tag: %s" % [d["tags"]])  # i18n-ok
	var n := GenEngine.save_note(GenEngine.tavern({}, 8), "")
	check((n.get("tags", []) as Array) == ["generiert"], "German note tag: %s" % [n.get("tags", [])])  # i18n-ok
	I18n.setup("en")
	check((NpcStore.from_result(GenEngine.npc({}, 8))["tags"] as Array) == ["generated"], "English NPC tag")
	check((GenEngine.save_note(GenEngine.tavern({}, 8), "").get("tags", []) as Array) == ["generated"], "English note tag")

# ---------------------------------------------------------------- D8

func _d8_scroll_to_npc() -> void:
	for i in 40:
		NpcStore.create("Scrolltest %02d" % i, {})
	var last: Array = NpcStore.filter(NpcStore.list(), {"text": "scrolltest 39"})
	get_tree().root.theme = AppTheme.build()
	var host := Control.new()
	host.size = Vector2(1100, 680)
	get_tree().root.add_child(host)
	var view: Control = (load("res://people/people_view.gd") as GDScript).new()
	host.add_child(view)
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	view.call("open", {"npc_id": str(last[0]["id"])})
	for _i in 6:
		await get_tree().process_frame
	var tree: Tree = view.get("_npc_tree")
	var sel := tree.get_selected()
	check(sel != null and str(sel.get_metadata(0)) == str(last[0]["id"]), "opened NPC selected")
	check(tree.get_scroll().y > 0.0, "list scrolled (offset %.0f, list height %.0f, %d rows)" % [tree.get_scroll().y, tree.size.y, tree.get_root().get_child_count()])
	if sel != null:
		# get_item_area_rect() is relative to the visible area (scroll offset already applied)
		var rect := tree.get_item_area_rect(sel)
		check(rect.position.y >= 0.0 and rect.end.y <= tree.size.y + 1.0, "selected row visible (row y %.0f–%.0f in a list of %.0f, scroll %.0f)" % [rect.position.y, rect.end.y, tree.size.y, tree.get_scroll().y])
	host.queue_free()
	await get_tree().process_frame
	for d in NpcStore.filter(NpcStore.list(), {"text": "scrolltest"}):
		NpcStore.delete(str(d["id"]))

# ---------------------------------------------------------------- D9

func _d9_convert_own_note() -> void:
	var item := EnemyDB.create_custom("Gengapfix Ogre Guard")
	var ref := "lib:" + str(item.get("id", ""))
	check(not EnemyDB.record(ref).is_empty(), "test creature in the bestiary")
	for lang: String in ["en", "de"]:
		I18n.setup(lang)
		var d := NpcStore.create("Roundtrip %s" % lang, {"gender": "Female", "age": "Old", "occupation": "Gatekeeper",
			"species": "Dwarf", "location": "North gate", "faction": "Watch", "personality": "Grumpy",
			"notes": "Owes the party 5 gp.", "statblock": {"ref": ref, "name": "Gengapfix Ogre Guard"}})
		var n := NpcStore.create_note(str(d["id"]))
		NpcStore.delete(str(d["id"]))
		var conv := NpcStore.convertible_notes("*").filter(func(x: Dictionary) -> bool: return str(x["id"]) == str(n["id"]))
		check(conv.size() == 1, "%s: the NPC's note can be converted back" % lang)
		var back := NpcStore.convert_note(str(n["id"]))
		for k: String in ["gender", "age", "occupation", "species", "location", "faction", "personality"]:
			check(str(back.get(k, "")) == str(d[k]), "%s: %s kept (%s / %s)" % [lang, k, back.get(k, ""), d[k]])
		check(str((back["statblock"] as Dictionary).get("ref", "")) == ref, "%s: stat block link restored: %s" % [lang, back["statblock"]])
		check(str(back["notes"]) == "Owes the party 5 gp.", "%s: notes without stray lines: %s" % [lang, JSON.stringify(back["notes"])])
		NpcStore.delete(str(back["id"]))
	# a stat block name that is not in the bestiary stays in the notes (not lost)
	I18n.setup("en")
	var note: Dictionary = Notes.create_note("", "Unknown stats", {"type": "npc", "body": "**Gender:** Male\n\n\n\n**Stat block:** Nobody Knows This\n\n\nText"})
	var d2 := NpcStore.convert_note(str(note["id"]))
	check(str(d2["gender"]) == "Male" and str(d2["notes"]).contains("Nobody Knows This") and not str(d2["notes"]).contains("\n\n\n"), "unknown stat block kept in the notes: %s" % JSON.stringify(d2["notes"]))
	NpcStore.delete(str(d2["id"]))
	Library.delete_item(str(item.get("id", "")))

# ---------------------------------------------------------------- D10 – D12

func _d10_one_note_one_npc() -> void:
	var b := NpcStore.create("Link B")
	var c := NpcStore.create("Link C")
	var n: Dictionary = Notes.create_note("", "Shared diary", {"type": "note", "body": "x"})
	var nid := str(n["id"])
	NpcStore.link_note(str(b["id"]), nid)
	NpcStore.link_note(str(c["id"]), nid)
	check(not (NpcStore.get_npc(str(b["id"]))["note_ids"] as Array).has(nid), "B no longer lists the note")
	check((NpcStore.get_npc(str(c["id"]))["note_ids"] as Array).has(nid), "C lists the note")
	check(str(Notes.get_note(nid).get("extra", {}).get("dmc_npc", "")) == str(c["id"]), "note links to C")
	check(NpcStore.for_note(nid).size() == 1, "one NPC per note")
	NpcStore.link_note(str(b["id"]), nid, false)        # unlinking an NPC that is not linked changes nothing
	check(str(Notes.get_note(nid).get("extra", {}).get("dmc_npc", "")) == str(c["id"]), "unlinking B keeps C's link")
	NpcStore.link_note(str(c["id"]), nid, false)
	check(not Notes.get_note(nid).get("extra", {}).has("dmc_npc") and NpcStore.for_note(nid).is_empty(), "unlinked on both sides")
	NpcStore.delete(str(b["id"]))
	NpcStore.delete(str(c["id"]))


func _d11_conflict_copy() -> void:
	var d := NpcStore.create("Alda", {"occupation": "Weaver"})
	var id := str(d["id"])
	var copy := d.duplicate(true)
	copy["occupation"] = "Weaver (other device)"
	Store.write_json(NpcStore.dir_path().path_join(id + " 2.json"), copy)
	NpcStore.reload()
	check(NpcStore.count() >= 1 and str(NpcStore.get_npc(id)["occupation"]) == "Weaver", "canonical file wins over the conflict copy")
	var count_before := NpcStore.count()
	NpcStore.delete(id)
	check(not FileAccess.file_exists(NpcStore.dir_path().path_join(id + ".json")) and not FileAccess.file_exists(NpcStore.dir_path().path_join(id + " 2.json")), "both files trashed")
	NpcStore.reload()
	check(NpcStore.get_npc(id).is_empty() and NpcStore.count() == count_before - 1, "deleted NPC stays deleted after a restart")
	# a copy that appears after loading goes too
	var e := NpcStore.create("Brin")
	Store.write_json(NpcStore.dir_path().path_join(str(e["id"]) + " 3.json"), e)
	NpcStore.delete(str(e["id"]))
	NpcStore.reload()
	check(NpcStore.get_npc(str(e["id"])).is_empty(), "late conflict copy trashed too")


func _d12_deleted_campaign() -> void:
	var c := Campaigns.create_campaign("Doomed campaign")
	var d := NpcStore.create("Orphan Odo", {"campaign_ids": [c["id"]]})
	check(NpcStore.filter(NpcStore.list(), {"campaign_id": "-", "text": "odo"}).is_empty(), "in a campaign: not under No campaign")
	Campaigns.delete_campaign(str(c["id"]))
	check(NpcStore.filter(NpcStore.list(), {"campaign_id": "-", "text": "odo"}).size() == 1, "campaign deleted: under No campaign")
	check(NpcStore.live_campaign_ids(NpcStore.get_npc(str(d["id"]))).is_empty(), "no live campaign")
	var n := NpcStore.create_note(str(d["id"]))
	check(str(n.get("campaign", "x")) == "", "its note goes to the general notes")
	NpcStore.delete(str(d["id"]))

# ---------------------------------------------------------------- D13

func _d13_fenced_tables() -> void:
	var txt := "## Real\n\n```\n| d2 | X |\n|---|---|\n| 1 | fake |\n| 2 | fake2 |\n```\n\n| d2 | Y |\n|---|---|\n| 1 | a |\n| 2 | b |\n"
	var parts := GenTables.parse_all(txt, "md")
	check(parts.size() == 1, "one table, the fenced example skipped (%d)" % parts.size())
	var texts: Array = []
	for r: Dictionary in parts[0].get("rows", []):
		texts.append(str(r.get("text", "")))
	check(texts == ["a", "b"], "rows of the real table: %s" % [texts])
	var txt2 := "# Two\n\n~~~md\n| d2 | Z |\n|---|---|\n| 1 | no |\n| 2 | no |\n~~~\n\n## A\n| d2 | A |\n|---|---|\n| 1 | a1 |\n| 2 | a2 |\n\n## B\n| d2 | B |\n|---|---|\n| 1 | b1 |\n| 2 | b2 |\n"
	var p2 := GenTables.parse_all(txt2, "md")
	var all_rows := ""
	for p: Dictionary in p2:
		for r: Dictionary in p.get("rows", []):
			all_rows += str(r.get("text", "")) + ","
	check(p2.size() == 2 and not all_rows.contains("no"), "~~~ fence skipped, 2 real tables: %s" % all_rows)
	# a text that is nothing but a fenced table still imports it
	var only := "```\n| d2 | Only |\n|---|---|\n| 1 | x |\n| 2 | y |\n```"
	var p3 := GenTables.parse_all(only, "md")
	check(p3.size() == 1 and bool(p3[0].get("ok", false)) and (p3[0].get("rows", []) as Array).size() == 2, "fenced-only table still imported")
