extends Node
## NETWORK test of the compendium (kept separate from the offline tests in compendium_test.gd):
## performs ONE real sync of the shipped "SRD 5.2 (Open5e)" preset (about 15 polite requests with
## limit=500 paging) and of the 5e-bits 2024 conditions file, then checks counts and normalization.
##
##   tools/godot.sh -s res://tools/test.gd -- res://tests/compendium_net_test.gd
##
## Set DMC_NET_VERBOSE=1 to print sample entries.

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	var verbose := not OS.get_environment("DMC_NET_VERBOSE").is_empty()
	var presets := Compendium.presets()
	check(presets.size() >= 6, "presets shipped: %d" % presets.size())
	check(not presets.is_empty() and presets[0]["id"] == "open5e-srd-2024", "SRD 5.2 preset is first / recommended")
	var r := Compendium.add_preset("open5e-srd-2024")
	check(r["ok"], "add_preset: " + str(r["error"]))
	var last := {"text": ""}
	Compendium.sync_progress.connect(func(_id: String, info: Dictionary) -> void:
		if verbose and info["text"] != last["text"]:
			last["text"] = info["text"]
			print("  progress %3d%% %s" % [int(float(info["fraction"]) * 100.0), info["text"]]))
	var t0 := Time.get_ticks_msec()
	var ok: bool = await Compendium.sync("open5e-srd-2024")
	var src := Compendium.get_source("open5e-srd-2024")
	print("NET sync open5e-srd-2024 ok=%s in %.1fs count=%d counts=%s error=%s" % [ok, (Time.get_ticks_msec() - t0) / 1000.0, src["count"], src["counts"], src["error"]])
	check(ok, "sync failed: " + str(src["error"]))
	if not ok:
		return
	var counts: Dictionary = src["counts"]
	# counts from docs/research/dnd-sources.md (with tolerance for upstream edits)
	_range(counts, "spell", 320, 360)
	_range(counts, "monster", 310, 350)
	_range(counts, "species", 8, 12)
	_range(counts, "class", 12, 12)
	_range(counts, "subclass", 10, 14)
	_range(counts, "feat", 15, 20)
	_range(counts, "background", 4, 6)
	_range(counts, "item", 190, 230)            # only srd-2024: Open5e ignores document__key on /items/, the engine sends __in
	_range(counts, "magic_item", 700, 820)
	_range(counts, "rule", 40, 80)
	_range(counts, "condition", 14, 16)
	check(str(src["error"]).is_empty(), "partial errors: " + str(src["error"]))

	# ---- spell
	var hits := Compendium.search("fireball", ["spell"])
	check(not hits.is_empty() and hits[0]["name"] == "Fireball", "search fireball")
	if not hits.is_empty():
		check(hits[0]["summary"] == "Level 3 Evocation · 150 ft · Instantaneous", "fireball summary: " + str(hits[0]["summary"]))
		var e := Compendium.get_entry(hits[0]["id"])
		var d: Dictionary = e["data"]
		check(int(d["level"]) == 3 and d["school"] == "Evocation", "fireball level/school")
		check((d["classes"] as Array).has("Wizard"), "fireball classes: " + str(d["classes"]))
		check(str(d["components"]).begins_with("V, S, M"), "fireball components: " + str(d["components"]))
		check(str(e["body_md"]).contains("8d6"), "fireball body")
		check(str(e["url"]).begins_with("https://api.open5e.com/v2/spells/"), "fireball url: " + str(e["url"]))
		if verbose:
			print(JSON.stringify(e, "  "))
	check(Compendium.search("", ["spell"], 0, {"tags": ["level:0"]}).size() > 15, "cantrips by tag")
	check(Compendium.search("", ["spell"], 0, {"tags": ["concentration"]}).size() > 80, "concentration spells")
	check(Compendium.search("", ["spell"], 0, {"tags": ["class:wizard"]}).size() > 150, "wizard spells")
	check(Compendium.tag_values("school:", ["spell"]).size() == 8, "8 schools: " + str(Compendium.tag_values("school:", ["spell"])))

	# ---- monster
	hits = Compendium.search("goblin boss", ["monster"])
	check(not hits.is_empty(), "search goblin boss")
	if not hits.is_empty():
		check(hits[0]["summary"] == "Small Fey · CR 1 · AC 17 · HP 21", "goblin boss summary: " + str(hits[0]["summary"]))
		var m := Compendium.get_entry(hits[0]["id"])
		var md: Dictionary = m["data"]
		check(int(md["ac"]) == 17 and int(md["hp"]) == 21 and md["hit_dice"] == "6d6", "goblin boss ac/hp")
		check(int(md["senses"]["darkvision_ft"]) == 60, "goblin boss darkvision")
		check(int(md["abilities"]["dex"]) == 15, "goblin boss dex")
		check(int(md["speed"]["walk"]) == 30, "goblin boss speed")
		var kinds := {}
		for a: Dictionary in md["actions"]:
			kinds[a["kind"]] = true
			check(not str(a["name"]).is_empty() and not str(a["desc"]).is_empty(), "action text: " + str(a))
		check(kinds.has("action") and kinds.has("bonus") and kinds.has("reaction"), "goblin boss action kinds: " + str(kinds.keys()))
		var c := Compendium.to_creature(m)
		check(is_equal_approx(float(c["darkvision"]), 12.0), "to_creature darkvision cells")
		check(c["cr"] == "1" and int(c["xp"]) == 200, "to_creature cr/xp")
		if verbose:
			print(JSON.stringify(m, "  "))
			print(JSON.stringify(c, "  "))
	hits = Compendium.search("adult red dragon", ["monster"])
	check(not hits.is_empty(), "search adult red dragon")
	if not hits.is_empty():
		var dr := Compendium.get_entry(hits[0]["id"])
		var dd: Dictionary = dr["data"]
		var legendary := 0
		for a: Dictionary in dd["actions"]:
			if a["kind"] == "legendary":
				legendary += 1
		check(legendary >= 2, "dragon legendary actions: %d" % legendary)
		check(int(dd["speed"].get("fly", 0)) == 80, "dragon fly speed: " + str(dd["speed"]))
		check(not (dd["saves"] as Dictionary).is_empty(), "dragon saves")
		check(not str(dd["immunities"]).is_empty(), "dragon immunities: " + str(dd["immunities"]))
		check(not (dd["traits"] as Array).is_empty(), "dragon traits")
		check(int(dd["senses"].get("blindsight_ft", 0)) == 60, "dragon blindsight")
		if verbose:
			print(JSON.stringify(dr, "  "))
	# sanity over all monsters
	var bad := 0
	for row in Compendium.search("", ["monster"], 0):
		var e2 := Compendium.get_entry(row["id"])
		var d2: Dictionary = e2["data"]
		if int(d2["ac"]) <= 0 or int(d2["hp"]) <= 0 or str(d2["size"]).is_empty() or str(d2["type"]).is_empty() or (d2["actions"] as Array).is_empty() and (d2["traits"] as Array).is_empty():
			bad += 1
			if bad <= 5:
				print("  odd monster: %s %s" % [row["name"], row["summary"]])
	check(bad <= 3, "monsters with odd stats: %d" % bad)
	check(Compendium.search("", ["monster"], 0, {"num_min": 20.0}).size() >= 10, "CR 20+ monsters")

	# ---- other types
	for probe: Array in [["class", "Wizard"], ["subclass", ""], ["species", "Elf"], ["feat", "Alert"], ["background", "Acolyte"], ["item", "Longsword"], ["magic_item", "Bag of Holding"], ["rule", ""], ["condition", "Blinded"]]:
		var rows := Compendium.search(probe[1], [probe[0]], 3)
		check(not rows.is_empty(), "search %s '%s'" % probe)
		if rows.is_empty():
			continue
		var e3 := Compendium.get_entry(rows[0]["id"])
		check(not str(e3.get("body_md", "")).is_empty(), "%s body empty: %s" % [probe[0], rows[0]["name"]])
		check(not str(rows[0]["summary"]).is_empty(), "%s summary empty" % probe[0])
		print("NET %-10s %-22s | %s" % [probe[0], rows[0]["name"], rows[0]["summary"]])
		if verbose:
			print(JSON.stringify(e3["data"], "  "))
			print(str(e3["body_md"]).substr(0, 700))
	check(Compendium.tag_values("rarity:", ["magic_item"]).size() >= 5, "rarities: " + str(Compendium.tag_values("rarity:", ["magic_item"])))

	# ---- second sync uses conditional requests / stays consistent; renormalize works offline
	var before: int = src["count"]
	check(await Compendium.renormalize("open5e-srd-2024"), "renormalize")
	check(Compendium.get_source("open5e-srd-2024")["count"] == before, "renormalize keeps count")

	# ---- 5e-bits 2024 conditions file (json_file adapter, one request)
	r = Compendium.add_source({
		"id": "bits-conditions", "name": "5e-bits conditions", "system": "dnd5e-2024", "license": "CC-BY-4.0",
		"type": "json_file", "map_preset": "5e_bits",
		"base_url": "https://raw.githubusercontent.com/5e-bits/5e-database/main/src/2024/en",
		"collections": [{"type": "condition"}],
	})
	check(r["ok"], "add 5e-bits conditions: " + str(r["error"]))
	ok = await Compendium.sync("bits-conditions")
	var bsrc := Compendium.get_source("bits-conditions")
	print("NET sync bits-conditions ok=%s counts=%s error=%s" % [ok, bsrc["counts"], bsrc["error"]])
	check(ok and int(bsrc["count"]) == 15, "5e-bits conditions count: %d" % int(bsrc["count"]))
	var cond := Compendium.search("prone", ["condition"], 5, {"source": "bits-conditions"})
	check(not cond.is_empty(), "condition prone")
	if not cond.is_empty():
		var ce := Compendium.get_entry(cond[0]["id"])
		check(str(ce["body_md"]).length() > 40, "prone body: " + str(ce["body_md"]))
		print("NET condition %s | %s" % [ce["name"], str(ce["body_md"]).substr(0, 120).replace("\n", " ")])
	# conditional request: unchanged file -> 304 -> still ok and same count
	ok = await Compendium.sync("bits-conditions")
	check(ok and int(Compendium.get_source("bits-conditions")["count"]) == 15, "conditional re-sync")
	if not OS.get_environment("DMC_NET_PF2E").is_empty():
		await _pf2e(verbose)
	print("NET done, failures=%d" % failures)


## Optional (DMC_NET_PF2E=1): the experimental Foundry PF2E preset through the json_index adapter,
## limited to the small conditions pack and a handful of creatures (about 55 small requests).
func _pf2e(verbose: bool) -> void:
	var preset := {}
	for p in Compendium.presets():
		if p["id"] == "foundry-pf2e":
			preset = p
	check(not preset.is_empty(), "pf2e preset shipped")
	if preset.is_empty():
		return
	preset.erase("installed")
	preset["id"] = "pf2e-sample"
	for col: Dictionary in preset["collections"]:
		if col["type"] == "monster":
			col["max_entries"] = 8
	var r := Compendium.add_source(preset)
	check(r["ok"], "add pf2e sample: " + str(r["error"]))
	var ok: bool = await Compendium.sync("pf2e-sample")
	var src := Compendium.get_source("pf2e-sample")
	print("NET sync pf2e-sample ok=%s counts=%s error=%s" % [ok, src["counts"], src["error"]])
	check(ok and str(src["error"]).is_empty(), "pf2e sync: " + str(src["error"]))
	check(int((src["counts"] as Dictionary).get("monster", 0)) == 8, "pf2e monsters (limited to 8)")
	check(int((src["counts"] as Dictionary).get("condition", 0)) >= 35, "pf2e conditions")
	for row in Compendium.search("", ["monster"], 3, {"source": "pf2e-sample"}):
		var e := Compendium.get_entry(row["id"])
		var d: Dictionary = e["data"]
		print("NET pf2e %-28s | %s" % [row["name"], row["summary"]])
		check(int(d["ac"]) > 0 and int(d["hp"]) > 0 and d.has("level"), "pf2e monster stats: " + str(row["name"]))
		check(not (d["actions"] as Array).is_empty(), "pf2e monster actions: " + str(row["name"]))
		check(str(e["url"]).begins_with("https://github.com/foundryvtt/pf2e/blob/"), "pf2e url: " + str(e["url"]))
		var c := Compendium.to_creature(e)
		check(int(c["ac"]) == int(d["ac"]) and not str(c["cr"]).is_empty(), "pf2e to_creature")
		if verbose:
			print(JSON.stringify(e, "  "))
	var cond := Compendium.search("blinded", ["condition"], 1, {"source": "pf2e-sample"})
	check(not cond.is_empty(), "pf2e condition blinded")
	if not cond.is_empty():
		var ce := Compendium.get_entry(cond[0]["id"])
		check(str(ce["body_md"]).length() > 30 and not str(ce["body_md"]).contains("<p>"), "pf2e condition body is markdown: " + str(ce["body_md"]).substr(0, 80))
		print("NET pf2e condition %s | %s" % [ce["name"], str(ce["body_md"]).substr(0, 140).replace("\n", " ")])
	# unchanged files are reused by blob sha: a forced re-sync only fetches the two indexes
	ok = await Compendium.sync("pf2e-sample", {"force": true})
	check(ok and int(Compendium.get_source("pf2e-sample")["count"]) == int(src["count"]), "pf2e incremental re-sync")


func _range(counts: Dictionary, type: String, lo: int, hi: int) -> void:
	var n := int(counts.get(type, 0))
	check(n >= lo and n <= hi, "count %s = %d (expected %d..%d)" % [type, n, lo, hi])
