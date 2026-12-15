extends Node
## gen/ wave-7 review fixes (docs/reports/fix-input/w7-gen.md), one regression block per finding:
##  1 plain lines with commas are not CSV      2 Markdown with intro text / frontmatter
##  3 reference budget + one table load per roll   4 field re-roll keeps dependent fields consistent
##  5 magic items: 5e systems only, chosen source, per-source attribution   6 own treasure values
##  7 magic shop has no empty "Stock" row       8 "#1 suspect" is a row      9 generic header names
## 10 Markov names capitalised per word        11 SRD fallback list unique    12 tables panel "Notes go to"
## 13 generated notes survive a Notion round trip

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _rows(p: Dictionary) -> Array:
	var out: Array = []
	for r: Dictionary in p.get("rows", []):
		out.append(str(r["text"]))
	return out


func run() -> void:
	I18n.setup("en")
	_t1_commas()
	_t2_markdown_blocks()
	_t8_hash_rows()
	_t9_generic_names()
	_t3_budget()
	_t4_dependencies()
	_t5_magic_sources()
	_t6_treasure_values()
	_t7_magic_shop()
	_t10_markov_caps()
	_t11_srd_unique()
	_t13_notion_round_trip()
	await _t12_panel_campaign()
	I18n.setup("en")
	print("gen_fix_test: %d failures" % failures)


func _t1_commas() -> void:
	var p := GenTables.parse("A merchant, lost on the road\nTwo wolves, hungry\nThick fog")
	check(_rows(p) == ["A merchant, lost on the road", "Two wolves, hungry", "Thick fog"] and str(p["name"]).is_empty(),
		"#1 plain lines with commas stay rows: %s name=%s" % [_rows(p), p["name"]])
	p = GenTables.parse("- Rain, then sun\n- Snow, windy")
	check(_rows(p) == ["Rain, then sun", "Snow, windy"], "#1 list items with commas: %s" % [_rows(p)])
	p = GenTables.parse("1. Rain, then sun\n2. Snow, windy\n3. Fog")
	check(_rows(p) == ["Rain, then sun", "Snow, windy", "Fog"], "#1 numbered rows with commas: %s" % [_rows(p)])
	p = GenTables.parse("1-3: Clear, windy\n4-6: Rain, cold")
	check(_rows(p) == ["Clear, windy", "Rain, cold"] and GenTables.die_size(p) == 6, "#1 range rows with commas: %s" % [_rows(p)])
	# real CSV still works
	p = GenTables.parse("weight,text\n3,\"Goblins, lots of them\"\n1,A lost child")
	check(_rows(p) == ["Goblins, lots of them", "A lost child"] and int(p["rows"][0]["weight"]) == 3, "#1 CSV with header")
	p = GenTables.parse("1-2,Wolves\n3-6,Nothing")
	check(GenTables.die_size(p) == 6 and _rows(p) == ["Wolves", "Nothing"], "#1 CSV with ranges")
	p = GenTables.parse("Goblin,Ambush\nWolf,Howl", "csv")
	check(_rows(p) == ["Goblin — Ambush", "Wolf — Howl"], "#1 .csv file without header keeps the first row: %s" % [_rows(p)])
	p = GenTables.parse("Goblin\tAmbush\nWolf\tHowl")
	check(_rows(p).size() == 2, "#1 TSV without header keeps the first row: %s" % [_rows(p)])


func _t2_markdown_blocks() -> void:
	var md := "Roll when the party travels:\n\n| d6 | Event |\n|---|---|\n| 1-3 | Nothing |\n| 4-5 | Wolves |\n| 6 | Storm |\n\nAfterwards, rest."
	var p := GenTables.parse(md)
	check(_rows(p) == ["Nothing", "Wolves", "Storm"] and GenTables.die_size(p) == 6, "#2 intro text ignored, table block parsed: %s" % [_rows(p)])
	var fm := "---\ntitle: Travel\ntags: [road]\n---\n| d6 | Event |\n|---|---|\n| 1-3 | Nothing |\n| 4-6 | Wolves |\n"
	p = GenTables.parse(fm)
	check(_rows(p) == ["Nothing", "Wolves"] and str(p["name"]) == "Travel", "#2 frontmatter skipped, title names the table: %s %s" % [_rows(p), p["name"]])
	p = GenTables.parse("---\ntitle: Travel\n---\n# Road events\n\nSome text.\n\n| d4 | Event |\n|:--|:--|\n| 1-2 | A |\n| 3-4 | B |")
	check(_rows(p) == ["A", "B"] and str(p["name"]) == "Road events", "#2 heading above the table wins: %s %s" % [_rows(p), p["name"]])
	p = GenTables.parse("| d4 | NPC |\n|---|---|\n| 1-2 | [[Bob|the smith]] |\n| 3-4 | A \\| B |")
	check(_rows(p) == ["[[Bob|the smith]]", "A | B"], "#2 wiki alias links and escaped pipes stay in one cell: %s" % [_rows(p)])
	var back := GenTables.parse(GenTables.to_markdown({"name": "X", "rows": [{"weight": 2, "text": "[[Bob|the smith]] or A | B"}]}))
	check(_rows(back) == ["[[Bob|the smith]] or A | B"], "#2 to_markdown → parse keeps pipes: %s" % [_rows(back)])
	p = GenTables.parse("---\ntitle: Loot\n---\n- Coin\n- Ring")
	check(_rows(p) == ["Coin", "Ring"] and str(p["name"]) == "Loot", "#2 frontmatter before a list: %s" % [_rows(p)])


func _t8_hash_rows() -> void:
	var p := GenTables.parse("#1 suspect\n#2 suspect\nNobody")
	check(_rows(p) == ["#1 suspect", "#2 suspect", "Nobody"] and str(p["name"]).is_empty(), "#8 '#1' lines are rows: %s" % [_rows(p)])
	p = GenTables.parse("# Suspects\n#1 the cook\nNobody")
	check(str(p["name"]) == "Suspects" and _rows(p) == ["#1 the cook", "Nobody"], "#8 '# ' heading names the table")


func _t9_generic_names() -> void:
	check(str(GenTables.parse("weight,text\n1,a\n1,b")["name"]).is_empty(), "#9 CSV 'text' header is no name")
	check(str(GenTables.parse("Roll\tResult\n1\ta\n2\tb")["name"]).is_empty(), "#9 TSV 'Result' header is no name")
	check(str(GenTables.parse("| d8 | Result |\n|---|---|\n| 1-8 | x |")["name"]).is_empty(), "#9 Markdown 'Result' header is no name")
	check(str(GenTables.parse("| d8 | Weather |\n|---|---|\n| 1-8 | x |")["name"]) == "Weather", "#9 meaningful header still names the table")
	var path := App.ws("cache", "Loot table.csv")
	Store.ensure_dir(path.get_base_dir())
	Store.write_text(path, "weight,text\n2,Copper coins\n1,\"A ring, tarnished\"\n")
	var imp := GenTables.import_file(path)
	check(imp["ok"] and str(imp["table"]["name"]) == "Loot table" and GenTables.die_size(imp["table"]) == 3, "#9 import falls back to the file name: %s" % [imp.get("table", {}).get("name", "")])
	GenTables.delete(str(imp["table"]["id"]))


func _t3_budget() -> void:
	var ids: Array[String] = []
	var refs := ""
	for i in 8:
		refs += "[[table:Mesh%d]] " % i
	for i in 8:
		ids.append(str(GenTables.create("Mesh%d" % i, [{"weight": 1, "text": "m%d: %s" % [i, refs]}])["id"]))
	var t0 := Time.get_ticks_msec()
	var r := GenTables.roll(GenTables.get_table(ids[0]), {"seed": 3})
	var ms := Time.get_ticks_msec() - t0
	check(ms < 2000, "#3 8-table reference mesh rolls fast: %d ms (was 26 s)" % ms)
	check(bool(r["truncated"]) and str(r["text"]).contains("…"), "#3 budget reached → truncated with …")
	check(str(r["text"]).length() < 20000, "#3 bounded output: %d chars" % str(r["text"]).length())
	t0 = Time.get_ticks_msec()
	var res := GenTables.roll_result(GenTables.get_table(ids[0]), {"count": 10}, 5)
	ms = Time.get_ticks_msec() - t0
	check(ms < 5000 and not str(res.get("warning", "")).is_empty(), "#3 10× mesh roll: %d ms, warning shown" % ms)
	# a normal nested table is untouched by the budget
	var gem := GenTables.create("Gemfix", [{"weight": 1, "text": "Opal"}])
	var many := ""
	for _i in 10:
		many += "[[table:Gemfix]] "
	var bag := GenTables.create("Bagfix", [{"weight": 1, "text": many.strip_edges()}])
	var rb := GenTables.roll(bag, {"seed": 1})
	check(str(rb["text"]) == "Opal Opal Opal Opal Opal Opal Opal Opal Opal Opal" and not bool(rb["truncated"]), "#3 10 refs resolve normally: " + str(rb["text"]))
	# the context loads the tables once: a lookup by name and by id
	var ctx := GenTables.new_context()
	check(str(GenTables._ctx_find(ctx, "gemfix").get("id", "")) == str(gem["id"]) and str(GenTables._ctx_find(ctx, str(gem["id"])).get("name", "")) == "Gemfix", "#3 context finds by name and id")
	check(GenTables.expand("[[Obsidian note]] [[d1]]", GenEngine.rng(1)) == "[[Obsidian note]] 1", "#3 links stay literal, dice resolve")
	for id in ids:
		GenTables.delete(id)
	GenTables.delete(str(gem["id"]))
	GenTables.delete(str(bag["id"]))


func _shop_kind_of(r: Dictionary) -> Dictionary:
	var key := str(GenEngine.get_field(r, "kind").get("data", {}).get("kind", ""))
	for k: Dictionary in GenEngine.data("shop").get("kinds", []):
		if str(k["key"]) == key:
			return k
	return {}


func _stock_consistent(r: Dictionary) -> bool:
	var kind := _shop_kind_of(r)
	var factor := float(GenEngine.get_field(r, "mood")["data"]["factor"])
	var by_name := {}
	for it: Array in GenEngine.data("shop").get("items", []):
		by_name[str(it[0])] = it
	for row: Dictionary in GenEngine.get_field(r, "stock").get("data", {}).get("rows", []):
		var it: Array = by_name.get(str(row["name"]), [])
		if it.is_empty() or not (str(it[3]) in (kind.get("tags", []) as Array)) or int(row["cp"]) != GenEngine.round_price(float(it[2]) * factor):
			return false
	return true


func _t4_dependencies() -> void:
	# shop: kind and mood drive stock + magic
	var changed_kind := 0
	var changed_mood := 0
	for s in 40:
		var sh := GenEngine.shop({"settlement": "town"}, s)
		var k0 := GenEngine.field_text(sh, "kind")
		var sh2 := GenEngine.reroll(sh, "kind", s + 500)
		if GenEngine.field_text(sh2, "kind") != k0:
			changed_kind += 1
			check(_stock_consistent(sh2), "#4 shop stock follows the re-rolled kind (seed %d)" % s)
			check(GenEngine.field_text(sh2, "owner") == GenEngine.field_text(sh, "owner"), "#4 independent field kept")
		var sh3 := GenEngine.reroll(sh, "mood", s + 900)
		if GenEngine.field_text(sh3, "mood") != GenEngine.field_text(sh, "mood"):
			changed_mood += 1
			check(_stock_consistent(sh3), "#4 shop prices follow the re-rolled mood (seed %d)" % s)
	check(changed_kind > 5 and changed_mood > 5, "#4 re-rolls changed kind %d× and mood %d×" % [changed_kind, changed_mood])
	# tavern: quality drives rooms + menu
	var rooms_ok := 0
	for s in 40:
		var t := GenEngine.tavern({}, s)
		var t2 := GenEngine.reroll(t, "quality", s + 1000)
		var q: Dictionary = GenEngine.get_field(t2, "quality")["data"]
		if GenEngine.field_text(t2, "rooms").begins_with(GenEngine.price(int(q["room"])) + " "):
			rooms_ok += 1
		check(GenEngine.field_text(t2, "name") == GenEngine.field_text(t, "name"), "#4 tavern name kept on quality re-roll")
	check(rooms_ok == 40, "#4 lodging price follows the re-rolled quality: %d/40" % rooms_ok)
	# NPC (German): species/gender drives name + occupation
	I18n.setup("de")
	var stale := 0
	var flips := 0
	for s in 60:
		var n := GenEngine.npc({}, s)
		var n2 := GenEngine.reroll(n, "species", s + 3000)
		var g0 := str(GenEngine.get_field(n, "species")["data"]["gender"])
		var g1 := str(GenEngine.get_field(n2, "species")["data"]["gender"])
		if g0 != g1:
			flips += 1
			if GenEngine.field_text(n2, "name") == GenEngine.field_text(n, "name"):
				stale += 1
	check(flips > 5 and stale == 0, "#4 NPC name re-rolled with the species/gender (%d flips, %d stale)" % [flips, stale])
	I18n.setup("en")
	# a locked dependant blocks re-rolling its source alone, and a full re-roll keeps the source
	var n3 := GenEngine.set_locked(GenEngine.npc({}, 42), "name", true)
	check(not GenEngine.can_reroll(n3, "species") and GenEngine.reroll_blocker(n3, "species") == "name", "#4 locked name blocks species re-roll")
	check(JSON.stringify(GenEngine.reroll(n3, "species", 7)) == JSON.stringify(n3), "#4 blocked re-roll returns the result unchanged")
	var n4 := GenEngine.reroll(n3, "", 8)
	check(GenEngine.field_text(n4, "species") == GenEngine.field_text(n3, "species") and GenEngine.field_text(n4, "name") == GenEngine.field_text(n3, "name"), "#4 full re-roll keeps the source of a locked field")
	check(GenEngine.can_reroll(n3, "quirk") and GenEngine.dependants("shop", "kind") == ["stock", "magic"], "#4 helpers")
	# hook text follows place / giver / reward
	var h := GenEngine.hook({}, 5)
	var h2 := GenEngine.reroll(h, "place", 77)
	var place := GenEngine.field_text(h2, "place")
	check(place != GenEngine.field_text(h, "place") and str(h2["title"]).contains(place), "#4 hook title follows place")
	var ok := 0
	for s in 20:
		var h0 := GenEngine.hook({}, s)
		var old := GenEngine.field_text(h0, "place")
		var hx := GenEngine.reroll(h0, "place", s + 50)
		var new := GenEngine.field_text(hx, "place")
		if new == old or not GenEngine.field_text(hx, "hook").contains(old):
			ok += 1
	check(ok == 20, "#4 hook text follows the re-rolled place: %d/20" % ok)


func _t5_magic_sources() -> void:
	var comp: Node = get_tree().root.get_node_or_null("Compendium")
	if comp == null:
		check(false, "#5 Compendium autoload missing")
		return
	var rows: Array[Dictionary] = comp.get("_rows")
	var names: PackedStringArray = comp.get("_names")
	var man: Dictionary = comp.get("_manifests")
	var rows0 := rows.duplicate()
	var names0 := names.duplicate()
	var add := [
		["fix-a5e", "a5e", "Ring of the Faithful Hound (A5E)", "OGL-1.0a", "Level Up A5E SRD, OGL 1.0a, EN Publishing."],
		["fix-pf2e", "pf2e", "Bag of Holding (Type II) PF2E", "ORC", "PF2E attribution"],
		["fix-bf", "black-flag", "Lantern of Kobold Light (BFRD)", "CC-BY-4.0", "Black Flag SRD by Kobold Press, CC-BY-4.0."],
		["fix-custom", "custom", "Homebrew Amulet", "own", ""],
	]
	for a: Array in add:
		man[a[0]] = {"id": a[0], "name": "Src " + str(a[0]), "system": a[1], "license": a[3], "attribution": a[4], "enabled": true}
		rows.append({"id": "%s:magic_item:%s" % [a[0], a[2]], "source": a[0], "system": a[1], "type": "magic_item", "name": a[2],
			"summary": "", "tags": ["rarity:uncommon", "category:wondrous"], "num": 2.0, "license": a[3], "_b": 0})
		names.append(str(a[2]).to_lower())
	comp.set("_rows", rows)
	comp.set("_names", names)
	var pool_names: Array = []
	for p: Dictionary in GenEngine.magic_items("uncommon"):
		pool_names.append(p["name"])
	check(pool_names.has("Ring of the Faithful Hound (A5E)") and pool_names.has("Lantern of Kobold Light (BFRD)"), "#5 auto pool has 5e-compatible items: %s" % [pool_names])
	check(not pool_names.has("Bag of Holding (Type II) PF2E") and not pool_names.has("Homebrew Amulet"), "#5 auto pool excludes PF2E and unknown systems")
	var only: Array = []
	for p: Dictionary in GenEngine.magic_items("uncommon", [], "fix-custom"):
		only.append(p["name"])
	check(only == ["Homebrew Amulet"], "#5 a chosen source only: %s" % [only])
	var srcs: Array = []
	for s in GenEngine.magic_sources():
		srcs.append(s["id"])
	check(srcs.has("fix-a5e") and srcs.has("fix-custom") and not srcs.has("fix-pf2e"), "#5 sources offered to the GM: %s" % [srcs])
	var shop := GenEngine.shop({"kind": "magic", "settlement": "city", "magic_source": "fix-a5e"}, 3)
	var attr := str(shop["attribution"])
	var used_a5e := GenEngine.field_text(shop, "magic").contains("Faithful Hound")
	check(used_a5e and attr.contains("EN Publishing") and attr.contains("Src fix-a5e"), "#5 attribution names the compendium source used: %s" % attr)
	check(not attr.contains("Black Flag") and not attr.contains("PF2E"), "#5 unused sources are not attributed")
	var srd_shop := GenEngine.shop({"kind": "magic", "settlement": "city", "magic_source": "srd"}, 3)
	check(str(srd_shop["attribution"]).contains("magic item names") and not str(srd_shop["attribution"]).contains("EN Publishing"), "#5 bundled list → SRD names attribution")
	var md := GenEngine.to_markdown(shop)
	check(md.contains("*Magic item names from Src fix-a5e:"), "#5 attribution in the note, one line per source")
	comp.set("_rows", rows0)
	comp.set("_names", names0)
	for a: Array in add:
		man.erase(a[0])


func _t6_treasure_values() -> void:
	# the 2014 DMG hoard coin dice and gem/art steps must not be used (they are not SRD content)
	var dmg := {
		"t1": {"cp": ["6d6", 100], "sp": ["3d6", 100], "gp": ["2d6", 10]},
		"t2": {"cp": ["2d6", 100], "sp": ["2d6", 1000], "gp": ["6d6", 100], "pp": ["3d6", 10]},
		"t3": {"gp": ["4d6", 1000], "pp": ["5d6", 100]},
		"t4": {"gp": ["12d6", 1000], "pp": ["8d6", 1000]},
	}
	var td := GenEngine.data("treasure")
	for t: Dictionary in td.get("tiers", []):
		var coins: Dictionary = t["hoard"]["coins"]
		for c: String in coins:
			var spec: Array = coins[c]
			var d: Dictionary = dmg[str(t["key"])]
			check(not (d.has(c) and str(d[c][0]) == str(spec[0]) and int(d[c][1]) == int(spec[1])), "#6 %s hoard %s is not the DMG dice" % [t["key"], c])
		for row: Dictionary in t.get("individual", []):
			for c2: String in row["coins"]:
				check(str(row["coins"][c2][0]) != "5d6" and str(row["coins"][c2][0]) != "4d6", "#6 %s individual dice are own" % t["key"])
	var gem_keys: Array = (td.get("gems", {}) as Dictionary).keys()
	var art_keys: Array = (td.get("art", {}) as Dictionary).keys()
	check(gem_keys != ["10", "50", "100", "500", "1000", "5000"] and art_keys != ["25", "250", "750", "2500", "7500"], "#6 own gem/art value steps: %s %s" % [gem_keys, art_keys])
	for t2: Dictionary in td.get("tiers", []):
		for b: Array in t2["hoard"]["valuables"]["bands"]:
			var key := str(int(b[0]))
			check((td.get("gems" if str(b[1]) == "gem" else "art", {}) as Dictionary).has(key), "#6 band %s %s has a list" % [b[1], key])
	# design targets: hoard coins ≈ one item of the tier's signature rarity (SRD 5.2.1 values)
	var targets := {"t1": [250.0, 500.0], "t2": [3000.0, 5200.0], "t3": [18000.0, 30000.0], "t4": [140000.0, 230000.0]}
	for tier: String in GenEngine.TIERS:
		var sum := 0.0
		for s in 200:
			sum += float(GenEngine.get_field(GenEngine.treasure({"mode": "hoard", "tier": tier, "magic_source": "srd"}, s), "coins")["data"]["gp"])
		var avg := sum / 200.0
		check(avg >= float(targets[tier][0]) and avg <= float(targets[tier][1]), "#6 %s hoard coins average %.0f gp in %s" % [tier, avg, targets[tier]])
	check(str(td.get("_about", "")).contains("OWN tables") and str(td.get("_about", "")).contains("commercial rulebook"), "#6 provenance text explains the redesign")
	var ind := GenEngine.treasure({"mode": "individual", "tier": "t1"}, 1)
	check(str(ind["attribution"]).begins_with("Coin values: System Reference Document 5.2.1"), "#6 individual treasure attributes coin values only: " + str(ind["attribution"]).left(60))


func _t7_magic_shop() -> void:
	for s in 10:
		var mg := GenEngine.shop({"kind": "magic", "settlement": "town", "magic_source": "srd"}, s)
		check(GenEngine.get_field(mg, "stock").is_empty(), "#7 magic shop has no Stock row")
		check(not GenEngine.to_markdown(mg).contains("**Stock:**"), "#7 no empty Stock line in the note")
		for f: Dictionary in mg["fields"]:
			check(not GenEngine.field_text(mg, str(f["key"])).is_empty(), "#7 field %s has a value" % f["key"])
	var gen := GenEngine.shop({"kind": "general", "settlement": "village"}, 1)
	check(not GenEngine.field_text(gen, "stock").is_empty(), "#7 general store still has stock")
	# kind re-rolled from magic to another kind brings a stock row back
	var found := false
	for s2 in 30:
		var m := GenEngine.shop({"settlement": "town"}, s2)
		if str(GenEngine.get_field(m, "kind")["data"]["kind"]) != "magic":
			continue
		var m2 := GenEngine.reroll(m, "kind", s2 + 11)
		if str(GenEngine.get_field(m2, "kind")["data"]["kind"]) != "magic":
			found = true
			check(not GenEngine.get_field(m2, "stock").is_empty(), "#7 stock row returns after re-rolling the kind")
			break
	check(found, "#7 a random shop became a magic shop and was re-rolled")


func _t10_markov_caps() -> void:
	check(GenNames.cap_words("mary anne") == "Mary Anne" and GenNames.cap_words("jo-beth") == "Jo-Beth" and GenNames.cap_words("ka'thar") == "Ka'thar", "#10 cap_words")
	var samples := PackedStringArray(["Mary Ann", "Jo Beth", "Anna Lee", "Sue Ellen", "Lou Ann", "Mae Belle", "Ella Mae", "Rosa Lynn"])
	var r := GenEngine.rng(4, "mk")
	var spaced := 0
	for _i in 80:
		var n := GenNames.markov(samples, r, 3, 12)
		if n.contains(" "):
			spaced += 1
			for w in n.split(" ", false):
				check(w.substr(0, 1) == w.substr(0, 1).to_upper(), "#10 every word capitalised: " + n)
	check(spaced > 0, "#10 some generated names contain a space")


func _t11_srd_unique() -> void:
	var seen := {}
	var dup: Array = []
	for it: Dictionary in GenEngine.data("srd_magic_items").get("items", []):
		var k := str(it["name"])
		if seen.has(k):
			dup.append(k)
		seen[k] = true
	check(dup.is_empty(), "#11 SRD fallback names are unique: %s" % [dup])
	check(seen.has("Weapon, +1") and seen.has("Weapon, +3"), "#11 +N weapons still listed once")


func _t13_notion_round_trip() -> void:
	var nm: Variant = load("res://sync/notion_md.gd") if ResourceLoader.exists("res://sync/notion_md.gd") else null
	for kind: String in ["npc", "tavern", "treasure", "shop", "hook", "rumour"]:
		var r := GenEngine.generate(kind, {"mode": "hoard", "tier": "t2", "magic_source": "srd"} if kind == "treasure" else {}, 77)
		var md := GenEngine.to_markdown(r, false)
		check(not md.contains("  \n") and not md.ends_with(" "), "#13 no trailing-space hard breaks in %s" % kind)
		if nm != null:
			var back: String = (nm as GDScript).call("from_notion", (nm as GDScript).call("to_notion", md))
			check(back == md, "#13 %s note survives a Notion round trip:\n%s\n----\n%s" % [kind, md.left(300), back.left(300)])
	var bb := Markdown.to_bbcode(GenEngine.to_markdown(GenEngine.npc({}, 3), false))
	check(bb.count("\n") >= 8, "#13 fields render on separate lines")


func _t12_panel_campaign() -> void:
	var c := Campaigns.create_campaign("Gen fix camp")
	var v: Control = (load("res://gen/gen_view.gd") as GDScript).new()
	v.size = Vector2(1100, 680)
	add_child(v)
	await get_tree().process_frame
	var opt: OptionButton = v.get("_campaign_opt")
	var panel: GenTablesPanel = v.get("_tables")
	var values: Array = opt.get_meta("values", [])
	var gi := values.find("")
	opt.select(gi)
	opt.item_selected.emit(gi)
	check(panel.campaign() == "", "#12 'General notes' reaches the tables panel")
	var ci := values.find(str(c["id"]))
	opt.select(ci)
	opt.item_selected.emit(ci)
	check(panel.campaign() == str(c["id"]), "#12 chosen campaign reaches the tables panel")
	# the panel saves a rolled result into that campaign
	var t := GenTables.create("Camp table", [{"weight": 1, "text": "Hello"}])
	panel.set("_result", GenTables.roll_result(t, {}, 1))
	var n := GenActions.save_note(panel.get("_result"), panel.campaign())
	check(str(n.get("campaign", "")) == str(c["id"]), "#12 table result saved into the chosen campaign: %s" % [n.get("campaign", "?")])
	# the magic item source option exists in both tabs and is shared
	var trm: OptionButton = v.get("_tr_magic")
	var shm: OptionButton = v.get("_shop_magic")
	check(trm != null and shm != null, "#5 magic source option in treasure and shop tabs")
	var mv: Array = trm.get_meta("values", [])
	trm.select(mv.find("srd"))
	trm.item_selected.emit(mv.find("srd"))
	check(UI.option_value(shm) == "srd", "#5 shop tab follows the treasure tab's magic source")
	var kt: Array = v.call("_kind_opts", "treasure")
	check(str((kt[1] as Dictionary).get("magic_source", "")) == "srd", "#5 treasure opts carry the magic source")
	var ko: Array = v.call("_kind_opts", "shop")
	check(str((ko[1] as Dictionary).get("magic_source", "")) == "srd", "#5 shop opts carry the magic source")
	v.queue_free()
	await get_tree().process_frame
	GenTables.delete(str(t["id"]))
