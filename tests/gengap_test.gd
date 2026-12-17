extends Node
## gengap (wave 8) regression tests — one block per closed gap:
##  1 German item names (every bundled SRD 5.2.1 item, compendium spellings, patterns, GM's own names, results,
##    saved notes, re-localising, warning for unknown names)
##  2 NPC entity in people/ (store, filter/search, persistence, Save as NPC, note conversion, links, view)
##  3 Roll loot (GenEngine.treasure with encounter groups, GenLoot panel, enemies buttons)
##  4 other gen requests (no duplicate valuables / magic items in a hoard, UI.option_set_items refills)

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
	_t1_every_item_has_german()
	_t1_patterns()
	_t1_results_in_german()
	_t1_overrides_and_relocalize()
	_t2_store()
	_t2_from_result_and_save_as_npc()
	_t2_convert_notes()
	_t2_links()
	await _t2_view()
	_t3_loot_engine()
	await _t3_loot_ui()
	_t4_no_duplicates()
	await _t4_option_refill()
	_t5_multi_table_import()
	_t5_dice_delegation()
	_t5_translate_results()
	await _t5_recent_persisted()
	_t5_people_saves_exhaustion()
	await _t5_sheet_ui()
	await _t5_tables_link()
	I18n.setup("en")
	print("gengap_test: %d checks, %d failures" % [checks, failures])

# ---------------------------------------------------------------- 1 German item names

func _t1_every_item_has_german() -> void:
	var items: Array = GenEngine.data("srd_magic_items").get("items", [])
	check(items.size() >= 280, "bundled list loaded (%d)" % items.size())
	var seen := {}
	for it: Dictionary in items:
		var de := str(it.get("de", ""))
		check(not de.strip_edges().is_empty(), "item has a German name: %s" % it["name"])
		check(not seen.has(de), "German name unique: %s" % de)
		seen[de] = true
		check(GenItems.german(str(it["name"])) == de, "GenItems.german(%s) == de" % it["name"])
		check(GenItems.localize(str(it["name"]), "de") == de and GenItems.localize(str(it["name"]), "en") == str(it["name"]), "localize by language: %s" % it["name"])
	# own wording, not the publisher's: a few distinctive names of the official German edition must not appear
	for official: String in ["Nimmervoller Beutel", "Praktischer Rucksack", "Handschuhe der Geschosshemmung"]:  # i18n-ok
		check(not seen.has(official), "own wording, not the official translation: %s" % official)
	# gems, art objects, goods, coins: bilingual data
	var t := GenEngine.data("treasure")
	for band: String in (t.get("gems", {}) as Dictionary):
		for g: Array in t["gems"][band]:
			check(g.size() == 2 and not str(g[1]).is_empty(), "gem has German: %s" % g[0])
	for band: String in (t.get("art", {}) as Dictionary):
		for a: Array in t["art"][band]:
			check(a.size() == 2 and not str(a[1]).is_empty(), "art object has German: %s" % a[0])
	for it: Array in GenEngine.data("shop").get("items", []):
		check(not str(it[1]).is_empty(), "shop good has German: %s" % it[0])
	I18n.setup("de")
	for c: String in ["cp", "sp", "ep", "gp", "pp"]:
		check(I18n.t(c) != c, "coin %s is translated (%s)" % [c, I18n.t(c)])
	I18n.setup("en")


func _t1_patterns() -> void:
	var cases := {
		"+1 Weapon": "Waffe, +1", "Weapon +2": "Waffe, +2", "Armor (+3)": "Rüstung, +3",  # i18n-ok
		"Spell Scroll (3rd Level)": "Zauberschriftrolle (Grad 3)", "Spell Scroll (Level 9)": "Zauberschriftrolle (Grad 9)",  # i18n-ok
		"Armor of Resistance (Fire)": "Rüstung des Widerstands (Feuer)", "Dragon Scale Mail (Red)": "Drachenschuppenpanzer (Rot)",  # i18n-ok
		"Potion of Greater Healing": "Heiltrank (stark)", "Belt of Hill Giant Strength": "Gürtel der Riesenstärke (Hügelriese)",  # i18n-ok
		"Ammunition of Slaying (Dragons)": "Tödliche Munition (Drachen)", "potion of healing": "Heiltrank",  # i18n-ok
		"Bag of Holding": "Beutel des Fassens", "Heward’s Handy Haversack": "Handlicher Tornister",  # i18n-ok
		"Figurine of Wondrous Power (Onyx Dog)": "Figur der wundersamen Kraft (Onyxhund)",  # i18n-ok
	}
	for en: String in cases:
		check(GenItems.german(en) == str(cases[en]), "pattern %s → %s (got %s)" % [en, cases[en], GenItems.german(en)])
	check(GenItems.german("Zorbo's Unheard-of Spoon").is_empty(), "unknown name → \"\"")
	check(GenItems.localize("Zorbo's Unheard-of Spoon", "de") == "Zorbo's Unheard-of Spoon", "unknown stays English")


func _t1_results_in_german() -> void:
	I18n.setup("de")
	var english_names := {}
	for it: Dictionary in GenEngine.data("srd_magic_items").get("items", []):
		english_names[str(it["name"])] = true
	var magic_seen := 0
	for s in 40:
		var r := GenEngine.treasure({"mode": "hoard", "tier": "t3", "magic_source": "srd"}, 5000 + s)
		check(str(r["lang"]) == "de", "German result")
		for row: Dictionary in GenEngine.get_field(r, "magic").get("data", {}).get("rows", []):
			magic_seen += 1
			check(bool(row["translated"]) and not english_names.has(str(row["name"])) and str(row["name"]) == GenItems.german(str(row["name_en"])),
				"magic item German: %s / %s" % [row["name"], row["name_en"]])
		for line: Variant in GenEngine.get_field(r, "magic").get("items", []):
			for en: String in ["Potion of", "Ring of", "Wand of", "Scroll"]:
				check(not str(line).contains(en), "no English name in the item line: %s" % line)
		check(not r.has("warning"), "no untranslated warning with bundled names")
		var md := GenEngine.to_markdown(r)
		check(not md.contains("Potion of") and not md.contains(" gp"), "Markdown in German")
	check(magic_seen > 10, "enough magic items checked (%d)" % magic_seen)
	# the magic shop too
	var shop := GenEngine.shop({"kind": "magic", "settlement": "city", "magic_source": "srd"}, 77)
	for row: Dictionary in GenEngine.get_field(shop, "magic").get("data", {}).get("rows", []):
		check(str(row["name"]) == GenItems.german(str(row["name_en"])), "shop magic item German: %s" % row["name"])
	# saved note keeps the German names
	var c := Campaigns.create_campaign("Gengap Schatz")  # i18n-ok
	var r2 := GenEngine.treasure({"mode": "hoard", "tier": "t2", "magic_source": "srd"}, 4242)
	var rows: Array = GenEngine.get_field(r2, "magic").get("data", {}).get("rows", [])
	var n := GenEngine.save_note(r2, str(c["id"]))
	var body := str(Notes.get_note(str(n["id"])).get("body", ""))
	for row: Dictionary in rows:
		check(body.contains(str(row["name"])), "saved note has the German name %s" % row["name"])
	# compendium-like English rows (any source) are localised when known, flagged when not
	var fake := [GenEngine._named({"name": "Potion of Greater Healing", "rarity": "uncommon", "gp": 200}),
		GenEngine._named({"name": "Zorbo's Unheard-of Spoon", "rarity": "rare", "gp": 4000})]
	check(str(fake[0]["name"]) == "Heiltrank (stark)" and bool(fake[0]["translated"]), "compendium spelling localised")  # i18n-ok
	check(str(fake[1]["name"]) == "Zorbo's Unheard-of Spoon" and not bool(fake[1]["translated"]), "unknown compendium item flagged")
	var res := GenEngine._flag_untranslated({"lang": "de", "fields": []}, fake)
	check(str(res.get("warning", "")).contains("1 ") and (res.get("untranslated", []) as Array) == ["Zorbo's Unheard-of Spoon"], "warning names the count: %s" % res.get("warning", ""))
	I18n.setup("en")
	var en_r := GenEngine.treasure({"mode": "hoard", "tier": "t3", "magic_source": "srd"}, 5001)
	for row: Dictionary in GenEngine.get_field(en_r, "magic").get("data", {}).get("rows", []):
		check(str(row["name"]) == str(row["name_en"]), "English result keeps English names")


func _t1_overrides_and_relocalize() -> void:
	I18n.setup("de")
	var en := "Zorbo's Unheard-of Spoon"
	var r := {"kind": "treasure", "lang": "de", "fields": [{"key": "magic", "label": "Magic items", "text": "", "items": [],
		"data": {"rows": [GenEngine._named({"name": en, "rarity": "rare", "gp": 4000})]}}]}
	r = GenEngine._flag_untranslated(r, GenEngine.get_field(r, "magic")["data"]["rows"])
	check(r.has("warning"), "warning before own name")
	GenItems.set_override(en, "Zorbos unerhörter Löffel")  # i18n-ok
	check(FileAccess.file_exists(GenItems.overrides_path()), "own names saved in the workspace")
	var disk: Variant = Store.read_json(GenItems.overrides_path())
	check(disk is Dictionary and str((disk as Dictionary).get("de", {}).get(en, "")) == "Zorbos unerhörter Löffel", "file content")  # i18n-ok
	GenItems.reset()
	check(GenItems.german(en) == "Zorbos unerhörter Löffel", "own name read back after reset")  # i18n-ok
	GenEngine.relocalize(r)
	var row: Dictionary = GenEngine.get_field(r, "magic")["data"]["rows"][0]
	check(str(row["name"]) == "Zorbos unerhörter Löffel" and bool(row["translated"]) and not r.has("warning"), "relocalize applies the own name, warning gone")  # i18n-ok
	check(str(GenEngine.get_field(r, "magic")["items"][0]).begins_with("Zorbos unerhörter Löffel"), "item line rebuilt")  # i18n-ok
	# own name beats the bundled one; clearing returns to the bundled one
	GenItems.set_override("Bag of Holding", "Nimmersatt-Sack")  # i18n-ok
	check(GenItems.german("Bag of Holding") == "Nimmersatt-Sack" and GenItems.bundled_german("Bag of Holding") == "Beutel des Fassens", "own name wins")  # i18n-ok
	GenItems.set_override("Bag of Holding", "")
	check(GenItems.german("Bag of Holding") == "Beutel des Fassens", "cleared → bundled")  # i18n-ok
	# the editor lists every name and edits through the tree
	var ed := GenItemNames.new()
	add_child(ed)
	check((ed.get("_rows") as Array).size() >= 280, "names editor lists the bundled names")
	ed.queue_free()
	GenItems.set_override(en, "")
	I18n.setup("en")

# ---------------------------------------------------------------- 2 NPC entity

func _t2_store() -> void:
	var c1 := Campaigns.create_campaign("NPC camp A")
	var c2 := Campaigns.create_campaign("NPC camp B")
	var a := NpcStore.create("Berta Fenwick", {"occupation": "Ferrywoman", "location": "Ashford", "faction": "River Guild",
		"tags": ["ally", "river"], "campaign_ids": [c1["id"]], "attitude": "friendly", "secret": "Smuggles bells"})
	var b := NpcStore.create("Old Corwin", {"occupation": "Bell founder", "location": "Ashford", "faction": "Silent Sisters",
		"tags": ["villain"], "campaign_ids": [c2["id"]], "attitude": "hostile", "status": "missing"})
	NpcStore.create("Nobody", {})
	check(FileAccess.file_exists(App.ws("people", "npcs", str(a["id"]) + ".json")), "NPC file written")
	check(NpcStore.count() == 3 and NpcStore.list()[0]["name"] == "Berta Fenwick", "list sorted by name")
	check(NpcStore.filter(NpcStore.list(), {"text": "bells"}).size() == 1, "search in the secret")
	check(NpcStore.filter(NpcStore.list(), {"text": "ashford founder"}).size() == 1, "multi-word search")
	check(NpcStore.filter(NpcStore.list(), {"campaign_id": str(c1["id"])}).size() == 1, "campaign filter")
	check(NpcStore.filter(NpcStore.list(), {"campaign_id": "-"}).size() == 1, "no campaign filter")
	check(NpcStore.filter(NpcStore.list(), {"faction": "river guild"}).size() == 1, "faction filter (case-insensitive)")
	check(NpcStore.filter(NpcStore.list(), {"tag": "VILLAIN"}).size() == 1, "tag filter")
	check(NpcStore.filter(NpcStore.list(), {"status": "missing"}).size() == 1 and NpcStore.filter(NpcStore.list(), {"attitude": "friendly"}).size() == 1, "status / attitude filter")
	check(Array(NpcStore.values_of("faction")) == ["River Guild", "Silent Sisters"], "factions: %s" % [NpcStore.values_of("faction")])
	check(Array(NpcStore.values_of("tags")) == ["ally", "river", "villain"], "tags: %s" % [NpcStore.values_of("tags")])
	check(NpcStore.of_campaign(str(c2["id"]))[0]["name"] == "Old Corwin", "of_campaign")
	# edit + persistence through a fresh load
	var e := NpcStore.get_npc(str(b["id"]))
	e["statblock"] = {"ref": "cmp:srd-2024_mage", "name": "Mage"}
	NpcStore.save(e)
	NpcStore.reset()
	var back := NpcStore.get_npc(str(b["id"]))
	check(str(back["statblock"]["name"]) == "Mage" and str(back["status"]) == "missing", "persisted after reload")
	var md := NpcStore.to_markdown(back)
	check(md.begins_with("# Old Corwin") and md.contains("**Stat block:** Mage") and md.contains("Bell founder"), "Markdown export")
	var dup := NpcStore.duplicate_npc(str(a["id"]))
	check(str(dup["name"]).contains("Berta") and str(dup["id"]) != str(a["id"]), "duplicate")
	NpcStore.delete(str(dup["id"]))
	check(NpcStore.get_npc(str(dup["id"])).is_empty() and not FileAccess.file_exists(App.ws("people", "npcs", str(dup["id"]) + ".json")), "delete → trash")
	# a damaged doc is normalised
	var raw := {"id": "rawnpc", "name": "Raw", "tags": "x", "status": "zombie", "statblock": 5}
	Store.write_json(App.ws("people", "npcs", "rawnpc.json"), raw)
	NpcStore.reload()
	var r2 := NpcStore.get_npc("rawnpc")
	check(r2["tags"] is Array and str(r2["status"]) == "alive" and r2["statblock"] is Dictionary, "normalised damaged doc")
	NpcStore.delete("rawnpc")


func _t2_from_result_and_save_as_npc() -> void:
	for lang: String in ["en", "de"]:
		I18n.setup(lang)
		var r := GenEngine.npc({"species": "dwarf", "gender": "f"}, 99)
		var d := NpcStore.from_result(r)
		check(str(d["name"]) == GenEngine.field_text(r, "name"), "%s: name" % lang)
		check(not str(d["species"]).is_empty() and not str(d["gender"]).is_empty() and not str(d["age"]).is_empty(), "%s: species/gender/age: %s %s %s" % [lang, d["species"], d["gender"], d["age"]])
		for k: String in ["occupation", "appearance", "personality", "voice", "quirk", "motivation", "secret"]:
			check(str(d[k]) == GenEngine.field_text(r, k) and not str(d[k]).is_empty(), "%s: field %s" % [lang, k])
		check(str(d["source"]["kind"]) == "gen" and int(d["source"]["seed"]) == 99, "%s: source" % lang)
	I18n.setup("en")
	var c := Campaigns.create_campaign("Save as NPC camp")
	var before := NpcStore.count()
	var notes_before := Notes.list_notes("*").size()
	var r2 := GenEngine.npc({}, 1234)
	var saved := GenActions.save_note(r2, str(c["id"]))
	check(NpcStore.count() == before + 1 and str(saved.get("name", "")) == GenEngine.field_text(r2, "name"), "Save as NPC creates an NPC entity")
	check((saved["campaign_ids"] as Array) == [c["id"]], "assigned to the chosen campaign")
	check(Notes.list_notes("*").size() == notes_before + 1 and Wiki.kind_of(Notes.get_note(str(saved.get("page_id", "")))) == "npc", "… and no note of its own any more, only its wiki page (December 2026)")
	check(GenActions.save_label(r2) == "Save as NPC", "button label")
	check(NpcStore.create_from_result(GenEngine.tavern({}, 3)).is_empty(), "non-NPC results are not NPCs")


func _t2_convert_notes() -> void:
	var c := Campaigns.create_campaign("Convert camp")
	var cid := str(c["id"])
	# a wave-7 generated NPC note (German labels) and a hand-written one
	I18n.setup("de")
	var gen := GenEngine.npc({"species": "human"}, 555)
	var n1 := GenEngine.save_note(gen, cid)            # the old wave-7 path: a note of type npc
	I18n.setup("en")
	var n2: Dictionary = Notes.create_note(cid, "Mother Magpie", {"type": "npc", "tags": ["villain"], "body":
		"**Role:** Leader of the Silent Sisters\n\n**Wants:** The seventh bell cast.\n\n**Voice:** whispers, repeats the last word.\n\nAllied with [[Sexton Vehl]] – he does not know yet.\n\n- owes the party a favour"})
	var n3: Dictionary = Notes.create_note(cid, "Just a place", {"type": "location", "body": "Not an NPC"})
	var conv := NpcStore.convertible_notes(cid)
	var ids := conv.map(func(n: Dictionary) -> String: return str(n["id"]))
	check(ids.has(n1["id"]) and ids.has(n2["id"]) and not ids.has(n3["id"]), "convertible = NPC notes only")
	var d1 := NpcStore.convert_note(str(n1["id"]))
	check(str(d1["name"]) == GenEngine.field_text(gen, "name"), "converted name (German note)")
	for k: String in ["occupation", "personality", "voice", "quirk", "motivation", "secret"]:
		check(str(d1[k]) == GenEngine.field_text(gen, k), "German label parsed: %s = %s" % [k, d1[k]])
	check(str(d1["appearance"]) == GenEngine.field_text(gen, "appearance"), "appearance parsed")
	check((d1["campaign_ids"] as Array) == [cid] and (d1["note_ids"] as Array) == [n1["id"]], "campaign + link kept")
	var linked: Dictionary = Notes.get_note(str(n1["id"]))
	check(str(linked.get("extra", {}).get("dmc_npc", "")) == str(d1["id"]), "note carries dmc_npc frontmatter")
	var d2 := NpcStore.convert_note(str(n2["id"]))
	check(str(d2["occupation"]) == "Leader of the Silent Sisters" and str(d2["motivation"]) == "The seventh bell cast." and str(d2["voice"]).begins_with("whispers"), "hand-written labels: %s / %s / %s" % [d2["occupation"], d2["motivation"], d2["voice"]])
	check(str(d2["notes"]).contains("[[Sexton Vehl]]") and str(d2["notes"]).contains("owes the party a favour"), "rest goes to notes: %s" % d2["notes"])
	check((d2["tags"] as Array) == ["villain"], "tags kept")
	check(NpcStore.convertible_notes(cid).is_empty(), "converted notes are not offered again")
	# convert all + trash option
	var n4: Dictionary = Notes.create_note(cid, "Hinnerk the ferryman", {"type": "npc", "body": "Silent, deaf in the left ear."})
	var n5: Dictionary = Notes.create_note("", "Crow mother", {"type": "npc", "body": "**Personality:** speaks only in questions"})
	var made := NpcStore.convert_notes("*", {"trash_note": true})
	check(made.size() == 2, "convert all: %d" % made.size())
	check(not Notes.has_note(str(n4["id"])) and not Notes.has_note(str(n5["id"])), "trash option removes the notes")
	var crow: Array = NpcStore.filter(NpcStore.list(), {"text": "crow mother"})
	check(crow.size() == 1 and str(crow[0]["personality"]) == "speaks only in questions" and (crow[0]["note_ids"] as Array).is_empty(), "trashed note: not linked, content kept")


func _t2_links() -> void:
	var d := NpcStore.create("Linky")
	var n: Dictionary = Notes.create_note("", "Linky's diary", {"type": "note", "body": "x"})
	NpcStore.link_note(str(d["id"]), str(n["id"]))
	check((NpcStore.get_npc(str(d["id"]))["note_ids"] as Array) == [n["id"]], "linked")
	check(NpcStore.for_note(str(n["id"])).size() == 1, "for_note")
	check(str(Notes.get_note(str(n["id"])).get("extra", {}).get("dmc_npc", "")) == str(d["id"]), "note side linked")
	NpcStore.link_note(str(d["id"]), str(n["id"]), false)
	check((NpcStore.get_npc(str(d["id"]))["note_ids"] as Array).is_empty() and not Notes.get_note(str(n["id"])).get("extra", {}).has("dmc_npc"), "unlinked both sides")
	var made := NpcStore.create_note(str(d["id"]))
	check(not made.is_empty() and str(made.get("type", "")) == "npc" and (NpcStore.get_npc(str(d["id"]))["note_ids"] as Array).has(made["id"]), "create_note links a new NPC note")
	NpcStore.delete(str(d["id"]))
	check(not Notes.get_note(str(made["id"])).get("extra", {}).has("dmc_npc"), "deleting the NPC unlinks its notes (notes stay)")


func _t2_view() -> void:
	get_tree().root.theme = AppTheme.build()
	var view: Control = (load("res://people/people_view.gd") as GDScript).new()
	get_tree().root.add_child(view)
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	var tabs: Array = view.get("TABS")
	check(tabs.map(func(t: Array) -> String: return str(t[0])).has("npcs"), "NPCs tab registered")
	var berta: Array = NpcStore.filter(NpcStore.list(), {"text": "berta"})
	view.call("open", {"npc_id": str(berta[0]["id"])})
	await get_tree().process_frame
	await get_tree().process_frame
	var panel: Control = view.get("_npc_panel")
	check(panel.visible and str(panel.call("current_id")) == str(berta[0]["id"]), "open({npc_id}) shows the NPC")
	var tree: Tree = view.get("_npc_tree")
	check(tree.get_root() != null and tree.get_root().get_child_count() == NpcStore.count(), "list shows every NPC")
	var search: LineEdit = view.get("_npc_search")
	search.text = "corwin"
	view.call("_refresh_npcs")
	check(tree.get_root().get_child_count() == 1, "search filters the list")
	search.text = ""
	view.call("_refresh_npcs")
	# edits in the form autosave
	var doc: Dictionary = panel.get("_doc")
	doc["location"] = "Bell tower"
	panel.call("_touch")
	panel.call("flush")
	check(str(NpcStore.get_npc(str(berta[0]["id"]))["location"]) == "Bell tower", "form edit saved")
	# the convert banner appears for unconverted NPC notes
	Notes.create_note("", "Fresh NPC note", {"type": "npc", "body": "**Occupation:** Baker"})
	view.call("_refresh_npcs")
	check(bool((view.get("_npc_convert") as Collapsible).expanded), "convert banner shown")
	NpcStore.convert_notes("*")
	view.call("_refresh_npcs")
	check(not bool((view.get("_npc_convert") as Collapsible).expanded), "banner hidden after converting")
	for t: Array in tabs:
		view.call("open", {"tab": str(t[0])})
		await get_tree().process_frame
	view.queue_free()
	await get_tree().process_frame

# ---------------------------------------------------------------- 3 Roll loot

func _t3_loot_engine() -> void:
	var groups := [{"name": "Goblin", "cr": "1/4", "count": 3}, {"name": "Bugbear Warrior", "cr": "1", "count": 1}]
	var r := GenEngine.treasure({"groups": groups, "mode": "individual"}, 11)
	var cr := GenEngine.get_field(r, "creatures")
	check(bool(cr.get("derived", false)) and (cr.get("items", []) as Array).size() == 2, "Defeated field lists the groups")
	check(str(r["title"]).begins_with("Loot: Goblin"), "title: %s" % r["title"])
	check(GenEngine.get_field(r, "magic").is_empty(), "individual loot has no hoard fields")
	# per-creature tier: a CR 12 creature rolls t3 individual coins, a CR 1/4 one t1
	var lo := 0.0
	var hi := 0.0
	for s in 60:
		lo += float(GenEngine.get_field(GenEngine.treasure({"groups": [{"name": "Rat", "cr": "1/4", "count": 1}]}, s), "total").get("data", {}).get("gp", 0.0))
		hi += float(GenEngine.get_field(GenEngine.treasure({"groups": [{"name": "Giant", "cr": "12", "count": 1}]}, s), "total").get("data", {}).get("gp", 0.0))
	check(hi > lo * 5.0, "CR scales individual loot (%.0f vs %.0f)" % [hi, lo])
	# 3 creatures roll 3 times
	var one := 0.0
	var three := 0.0
	for s in 60:
		one += float(GenEngine.get_field(GenEngine.treasure({"groups": [{"name": "G", "cr": "1", "count": 1}]}, s), "total").get("data", {}).get("gp", 0.0))
		three += float(GenEngine.get_field(GenEngine.treasure({"groups": [{"name": "G", "cr": "1", "count": 3}]}, s), "total").get("data", {}).get("gp", 0.0))
	check(three > one * 2.0, "count multiplies rolls (%.0f vs %.0f)" % [three, one])
	# hoard at the strongest creature's tier
	var h := GenEngine.treasure({"groups": [{"name": "Kobold", "cr": "1/8", "count": 6}, {"name": "Young Dragon", "cr": "10", "count": 1}], "mode": "hoard"}, 7)
	check(str(h["title"]).begins_with("Loot hoard:") and not GenEngine.get_field(h, "magic").is_empty(), "hoard loot")
	check(str(h["title"]) == "Loot hoard: Kobold, Young Dragon", "hoard title: %s" % h["title"])
	var t2 := GenEngine.treasure({"mode": "hoard", "tier": "t2"}, 7)
	check(GenEngine.field_text(h, "coins") == GenEngine.field_text(t2, "coins"), "hoard tier = tier of CR 10 (t2)")
	# re-roll keeps the groups; EncounterGen groups and encounter entries are accepted
	var rr := GenEngine.reroll(r)
	check(str(rr["title"]) == str(r["title"]) and (GenEngine.get_field(rr, "creatures").get("items", []) as Array).size() == 2, "re-roll keeps the creatures")
	var entry := Model.encounter_entry("Orc")
	entry["name"] = "Orc"
	entry["cr"] = "1/2"
	var r3 := GenEngine.treasure({"groups": [entry]}, 3)
	check(str(r3["title"]) == "Loot: Orc", "encounter entry accepted: %s" % r3["title"])
	check(GenEngine.cr_num("1/4") == 0.25 and GenEngine.cr_num("12") == 12.0 and GenEngine.cr_num("x") == 0.0, "cr_num")


func _t3_loot_ui() -> void:
	var loot := GenLoot.new()
	add_child(loot)
	loot.setup([{"name": "Goblin", "cr": "1/4", "count": 4}], {"mode": "individual"})
	check(not loot.result.is_empty() and str(loot.result["title"]) == "Loot: Goblin", "panel rolls on setup")
	var mode: OptionButton = loot.get("_mode")
	UI.option_select(mode, "hoard")
	mode.item_selected.emit(mode.selected)
	check(str(loot.result["title"]).begins_with("Loot hoard"), "mode switch re-rolls as hoard")
	var c := Campaigns.create_campaign("Loot camp")
	var n := GenActions.save_note(loot.result, str(c["id"]))
	check(not n.is_empty() and str(Notes.get_note(str(n["id"])).get("body", "")).contains("Goblin"), "loot saved as note")
	loot.queue_free()
	# enemies: the encounter panel footer and the tables panel offer "Roll loot"
	var ep := EncounterPanel.new()
	add_child(ep)
	await get_tree().process_frame
	ep.call("show_groups", [{"ref": "", "name": "Goblin", "cr": "1/4", "xp": 50, "count": 2, "locked": false, "src": "", "type": ""}])
	var found := false
	for b: Node in ep.find_children("*", "Button", true, false):
		if (b as Button).text == "Roll loot":
			found = (b as Button).is_visible_in_tree()
	check(found, "encounter panel shows Roll loot")
	ep.queue_free()
	await get_tree().process_frame

# ---------------------------------------------------------------- 4 other requests

func _t4_no_duplicates() -> void:
	var dup_magic := 0
	var dup_val := 0
	for s in 300:
		var r := GenEngine.treasure({"mode": "hoard", "tier": "t4", "magic_source": "srd"}, s)
		var seen := {}
		for row: Dictionary in GenEngine.get_field(r, "magic").get("data", {}).get("rows", []):
			if seen.has(row["name_en"]):
				dup_magic += 1
			seen[row["name_en"]] = true
		var vs := {}
		var sum := 0
		for row: Dictionary in GenEngine.get_field(r, "valuables").get("data", {}).get("rows", []):
			if vs.has(row["name"]):
				dup_val += 1
			vs[row["name"]] = true
			sum += int(row["gp"])
		var total := float(GenEngine.get_field(r, "total")["data"]["gp"])
		var parts := float(GenEngine.get_field(r, "coins")["data"]["gp"]) + sum
		for row: Dictionary in GenEngine.get_field(r, "magic").get("data", {}).get("rows", []):
			parts += float(row["gp"])
		check(absf(total - parts) < 0.01, "total = parts with merged valuables")
	check(dup_magic == 0, "no magic item twice in a hoard (%d)" % dup_magic)
	check(dup_val == 0, "no valuable twice in a hoard (%d)" % dup_val)


func _t4_option_refill() -> void:
	var v: Control = (load("res://gen/gen_view.gd") as GDScript).new()
	add_child(v)
	await get_tree().process_frame
	var c := Campaigns.create_campaign("Refill camp")
	v.call("_fill_campaigns")
	var o: OptionButton = v.get("_campaign_opt")
	UI.option_select(o, str(c["id"]))
	o.item_selected.emit(o.selected)
	check(str(App.get_setting(GenActions.SETTING_CAMPAIGN, "")) == str(c["id"]), "campaign picker still works after a refill")
	v.queue_free()
	await get_tree().process_frame

# ---------------------------------------------------------------- 5 remaining wave-7 gen gaps / requests

func _t5_multi_table_import() -> void:
	var md := "# Region\n\nIntro text.\n\n## Weather\n\n| d4 | Weather |\n|---|---|\n| 1 | Rain |\n| 2-3 | Fog |\n| 4 | Sun |\n\n" \
		+ "Some words between.\n\n## Rumours\n\n| d6 | Rumour |\n|----|----|\n| 1-3 | The mill is haunted |\n| 4-6 | The mayor lies |\n\n" \
		+ "| Weight | Loot |\n|---|---|\n| 2 | A rusty key |\n| 1 | 5 gp |\n"
	var parts := GenTables.parse_all(md)
	check(parts.size() == 3, "three Markdown tables found (%d)" % parts.size())
	if parts.size() == 3:
		check(str(parts[0]["name"]) == "Weather" and (parts[0]["rows"] as Array).size() == 3, "table 1 named by its heading: %s" % parts[0]["name"])
		check(int(parts[0]["rows"][1]["weight"]) == 2, "range 2-3 = weight 2")
		check(str(parts[1]["name"]) == "Rumours" and (parts[1]["rows"] as Array).size() == 2, "table 2: %s" % parts[1]["name"])
		check(str(parts[2]["name"]) == "Loot" and int(parts[2]["rows"][0]["weight"]) == 2, "table 3 named by its header cell: %s" % parts[2]["name"])
	# a single table / plain lines still parse exactly as before
	var one := GenTables.parse_all("| d2 | X |\n|--|--|\n| 1 | a |\n| 2 | b |")
	check(one.size() == 1 and (one[0]["rows"] as Array).size() == 2, "single table unchanged")
	check(GenTables.parse_all("1. a\n2. b\n3. c").size() == 1, "plain list unchanged")
	# import_file creates every table
	var path := OS.get_cache_dir().path_join("gengap_multi_%d.md" % Time.get_ticks_usec())
	if Store.write_text(path, md):
		var before := GenTables.list().size()
		var res := GenTables.import_file(path)
		check(bool(res.get("ok", false)) and (res.get("tables", []) as Array).size() == 3, "import_file made 3 tables")
		check(GenTables.list().size() == before + 3, "3 tables stored")
		check(str(res["table"]["name"]) == "Weather", "first table returned")
		DirAccess.remove_absolute(path)


func _t5_dice_delegation() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 5
	# simple formulas keep the old engine (same seeded results) …
	check(GenEngine.parse_dice("2d6+3").get("n", 0) == 2 and not GenEngine.parse_dice("2d6+3").has("dice_engine"), "simple form stays local")
	# … richer ones go to DiceEngine
	for f: String in ["4d6kh3", "1d6!", "(2d6+3)*2", "8d6/2", "1d8+2d6", "2d20kl1", "4d6max5"]:
		check(GenEngine.valid_dice(f), "valid through DiceEngine: %s" % f)
	check(GenEngine.dice_range("4d6kh3") == Vector2i(3, 18), "4d6kh3 range %s" % GenEngine.dice_range("4d6kh3"))
	check(GenEngine.dice_range("(2d6+3)*2") == Vector2i(10, 30), "(2d6+3)*2 range %s" % GenEngine.dice_range("(2d6+3)*2"))
	check(GenEngine.dice_range("3d6x10") == Vector2i(30, 180), "3d6x10 still local")
	var ok := true
	for i in 200:
		var v := GenEngine.roll_dice("4d6kh3", r)
		ok = ok and v >= 3 and v <= 18
	check(ok, "4d6kh3 rolls in range")
	# words stay table references, not dice
	for f: String in ["adv", "Vorteil", "2d6 goblins", "Goblin", "d20 vs 15", ""]:  # i18n-ok
		check(not GenEngine.valid_dice(f), "not dice: '%s'" % f)
	# roll tables: [[4d6kh3]] is expanded
	var t := GenTables.create("Stat roll", [{"weight": 1, "text": "Score [[4d6kh3]]"}])
	var res := GenTables.roll(t, {"seed": 3})
	var txt := str(res.get("text", ""))
	check(txt.begins_with("Score ") and txt.substr(6).is_valid_int(), "[[4d6kh3]] expanded: %s" % txt)
	GenTables.delete(str(t["id"]))


func _t5_translate_results() -> void:
	I18n.setup("en")
	var keep := {"name": {"key": "name", "label": "Name", "text": "Mara Quill", "locked": true}}
	for kind: String in ["npc", "tavern", "rumour", "hook", "treasure", "shop"]:
		var opts := {"mode": "hoard", "tier": "t2", "magic_source": "srd"} if kind == "treasure" else ({"magic_source": "srd", "kind": "magic"} if kind == "shop" else {})
		var en := GenEngine.generate(kind, opts, 777)
		en = GenEngine.reroll(en, "", 778) if kind == "npc" else en
		check(GenEngine.can_translate(en), "%s can be translated" % kind)
		I18n.setup("de")
		var de := GenEngine.translate(en)
		var direct := GenEngine.generate(kind, opts, int(en["seed"]))
		check(str(de.get("lang", "")) == "de", "%s translated to German" % kind)
		# gengap-fix: person / place names are kept (proper_names) — everything else equals generating it in German
		var md_direct := GenEngine.to_markdown(direct)
		var nd_names := GenEngine.proper_names(direct)
		var ne_names := GenEngine.proper_names(en)
		for k: String in nd_names:
			if nd_names[k] is Array:
				for i in (nd_names[k] as Array).size():
					md_direct = md_direct.replace(str(nd_names[k][i]), str(ne_names[k][i]))
			else:
				md_direct = md_direct.replace(str(nd_names[k]), str(ne_names[k]))
		check(GenEngine.proper_names(de) == ne_names, "%s: names kept" % kind)
		check(GenEngine.to_markdown(de) == md_direct, "%s: same result as generating it in German (names kept)" % kind)
		I18n.setup("en")
		var back := GenEngine.translate(de)
		check(GenEngine.to_markdown(back) == GenEngine.to_markdown(en), "%s: back to English unchanged" % kind)
	# fields re-rolled one by one keep their own seeds; locks survive
	var n := GenEngine.generate("npc", {}, 11)
	n = GenEngine.reroll(n, "motivation", 99)
	GenEngine.set_locked(n, "personality", true)
	I18n.setup("de")
	var nd := GenEngine.translate(n)
	check(bool(GenEngine.get_field(nd, "personality").get("locked", false)), "lock kept")
	I18n.setup("en")
	var ne := GenEngine.translate(nd)
	check(GenEngine.field_text(ne, "motivation") == GenEngine.field_text(n, "motivation"), "per-field seed reproduces the re-rolled field")
	# a hand-made locked name (Names tab) is kept as it is
	var nn := GenEngine.generate("npc", {}, 12, keep)
	I18n.setup("de")
	var nnd := GenEngine.translate(nn)
	check(GenEngine.field_text(nnd, "name") == "Mara Quill" and str(nnd["lang"]) == "de", "hand-made name kept")
	I18n.setup("en")
	# roll-table results (user text) stay as they are
	var tr_res := {"kind": "table", "lang": "de", "fields": [{"key": "x", "text": "y"}]}
	check(not GenEngine.can_translate(tr_res) and GenEngine.translate(tr_res) == tr_res, "table results unchanged")


func _t5_recent_persisted() -> void:
	I18n.setup("en")
	DirAccess.remove_absolute(GenEngine.recent_path())
	check(not FileAccess.file_exists(GenEngine.recent_path()), "old recent.json removed")
	var v: Control = (load("res://gen/gen_view.gd") as GDScript).new()
	add_child(v)
	await get_tree().process_frame
	v.call("_generate", "npc")
	v.call("_generate", "tavern")
	var first: Dictionary = v.call("result_of", "npc")
	var n_npc := ((v.get("_history") as Dictionary).get("npc", []) as Array).size()   # the shown tab rolled one by itself
	v.queue_free()                       # leaving the view flushes the debounced save
	await get_tree().process_frame
	check(FileAccess.file_exists(GenEngine.recent_path()), "recent.json written")
	# "restart" in German: the list comes back, translated
	I18n.setup("de")
	var v2: Control = (load("res://gen/gen_view.gd") as GDScript).new()
	add_child(v2)
	await get_tree().process_frame
	var hist: Dictionary = v2.get("_history")
	check((hist.get("npc", []) as Array).size() == n_npc and n_npc >= 1 and (hist.get("tavern", []) as Array).size() == 1, "recent results restored, no new roll on open (npc %d, tavern %d, file: %s)" % [(hist.get("npc", []) as Array).size(), (hist.get("tavern", []) as Array).size(), FileAccess.get_file_as_string(GenEngine.recent_path()).left(160)])
	var il: ItemList = (v2.get("_hist_lists") as Dictionary).get("npc")
	check(il != null and il.item_count == (hist.get("npc", []) as Array).size() and il.item_count > 0, "recent list filled")
	if (hist.get("npc", []) as Array).size() >= 1:
		var r: Dictionary = hist["npc"][0]
		check(GenEngine.field_text(v2.call("result_of", "npc"), "name") == GenEngine.field_text(r, "name"), "latest restored result shown in the card")
		check(str(r.get("lang", "")) == "de", "restored result shown in the current language")
		check(GenEngine.field_text(r, "name") == GenEngine.field_text(first, "name"), "same NPC (name kept)")
		il.item_selected.emit(0)
		check(not (v2.call("result_of", "npc") as Dictionary).is_empty(), "clicking a restored entry shows it")
	v2.queue_free()
	await get_tree().process_frame
	I18n.setup("en")


func _t5_people_saves_exhaustion() -> void:
	# exhaustion level in the conditions array (format of dice/ SaveBonus)
	var conds: Array = ["Prone"]
	PeopleUtil.set_exhaustion(conds, 3)
	check(conds == ["Prone", "Exhaustion 3"], "level 3 stored as 'Exhaustion 3': %s" % [conds])
	check(PeopleUtil.exhaustion_level(conds) == 3, "level read back")
	PeopleUtil.set_exhaustion(conds, 1)
	check(conds == ["Prone", "Exhaustion"], "level 1 = plain key (Play chips): %s" % [conds])
	conds.append("Exhaustion 4")          # e.g. Play toggled the plain key on top
	check(PeopleUtil.exhaustion_level(conds) == 4, "several entries → highest")
	PeopleUtil.set_exhaustion(conds, 2)
	check(conds == ["Prone", "Exhaustion 2"], "one entry after set: %s" % [conds])
	PeopleUtil.set_exhaustion(conds, 0)
	check(conds == ["Prone"], "level 0 removes it")
	check(SaveBonus.condition_effect(["Exhaustion 3"], "dex")["penalty"] == -6, "dice reads the stored level (−6)")
	I18n.setup("de")
	check(PeopleUtil.condition_label("Exhaustion 3") == "Erschöpfung 3", "German label with level: %s" % PeopleUtil.condition_label("Exhaustion 3"))
	I18n.setup("en")
	check(PeopleUtil.condition_label("Exhaustion 3") == "Exhaustion 3", "English label")
	# save proficiencies: class default + explicit list reaches SaveBonus
	check(PeopleUtil.class_save_proficiencies("Fighter") == ["str", "con"], "class default %s" % [PeopleUtil.class_save_proficiencies("Fighter")])
	check(PeopleUtil.class_save_proficiencies("").is_empty(), "no class → none")
	var ch := Model.character("Saver")
	ch["class_name"] = "Fighter"
	ch["level"] = 5
	ch["abilities"]["wis"] = 14
	var before := int(SaveBonus.detail(ch, "wis", [])["bonus"])
	ch["save_proficiencies"] = ["str", "con", "wis"]       # e.g. the Resilient feat
	var after := int(SaveBonus.detail(ch, "wis", [])["bonus"])
	check(before == 2 and after == 5, "explicit save proficiency adds PB (%d → %d)" % [before, after])
	# set_options wrapper keeps its semantics on top of UI.option_set_items
	var o := UI.option([["A", "a"], ["B", "b"]], "b")
	PeopleUtil.set_options(o, [["X", "x"], ["B", "b"]], "zzz")
	check(UI.option_value(o) == "x", "unknown selection → first entry")
	PeopleUtil.set_options(o, [["X", "x"], ["B", "b"]], "b")
	check(UI.option_value(o) == "b", "known selection kept")
	o.free()


func _t5_sheet_ui() -> void:
	# sheet v1: the class saves come from the rules package (installed for this check only; without it an old character
	# keeps its values as a free sheet and the sheet cannot know the class saves)
	var pkg := "res://official-packages/rules-dnd5e-2024.json"
	check(bool(RuleSets.install_file(pkg, "official").get("ok", false)), "sheet v1: the 2024 rules package installs")
	var ch := Model.character("Sheet saver")
	ch["class_name"] = "Wizard"
	Campaigns.save_character(ch)
	var sheet: Control = (load("res://people/character_sheet.gd") as GDScript).new()
	add_child(sheet)
	sheet.size = Vector2(900, 700)
	await get_tree().process_frame
	sheet.call("edit", str(ch["id"]))
	await get_tree().process_frame
	var hint: Label = sheet.get("_save_hint")
	check(hint != null and hint.text.contains("INT") and hint.text.contains("WIS"), "hint shows the class saves: %s" % (hint.text if hint else ""))
	# sheet v1: own save proficiencies need the rules helper off (free sheet); a dot per save replaces the chips
	var s: SheetSession = sheet.call("session")
	check(s != null and bool(s.act("set_helper", {"on": false}).get("ok", false)), "sheet v1: rules helper off")
	await get_tree().process_frame
	var str_dot: Button = null
	var exh_chip: Button = null
	for b: Node in sheet.find_children("*", "Button", true, false):
		if b.name == "SaveDot" and str(b.get_parent().get_meta("save_row", "")) == "str":
			str_dot = b
		if (b as Button).text == "Exhaustion" and (b as Button).toggle_mode:
			exh_chip = b
	check(str_dot != null and exh_chip != null, "save dot and exhaustion chip exist")
	if str_dot != null and exh_chip != null:
		str_dot.pressed.emit()       # e.g. the Resilient feat: an extra save next to the class saves
		exh_chip.button_pressed = true
		var sp: SpinBox = sheet.get("_exh_spin")
		sp.value = 4
		sheet.call("flush")
		var saved := Campaigns.get_character(str(ch["id"]))
		check(saved.get("save_proficiencies", []) == ["str", "int", "wis"], "save_proficiencies saved: %s" % [saved.get("save_proficiencies")])
		check((saved.get("conditions", []) as Array).has("Exhaustion 4"), "exhaustion level saved: %s" % [saved.get("conditions")])
		exh_chip.button_pressed = false
		sheet.call("flush")
		check(PeopleUtil.exhaustion_level(Campaigns.get_character(str(ch["id"])).get("conditions", [])) == 0, "exhaustion off")
	sheet.queue_free()
	await get_tree().process_frame
	RuleSets.remove("dnd5e-2024")       # sheet v1: the rest of this test runs without rules data, as before


func _t5_tables_link() -> void:
	var tp: Control = (load("res://enemies/tables_panel.gd") as GDScript).new()
	add_child(tp)
	await get_tree().process_frame
	var link: Button = null
	for b: Node in tp.find_children("*", "Button", true, false):
		if (b as Button).text == "Other roll tables …":
			link = b
	check(link != null, "encounter tables tab links to the generators' roll tables")
	var got := {"view": "", "args": {}}
	var cb := func(view: String, args: Dictionary) -> void:
		got["view"] = view
		got["args"] = args
	if App.has_signal("navigate_requested"):
		App.connect("navigate_requested", cb)
	if link != null:
		link.pressed.emit()
	if App.has_signal("navigate_requested"):
		App.disconnect("navigate_requested", cb)
		check(got["view"] == "generators" and str((got["args"] as Dictionary).get("tab", "")) == "tables", "link navigates to generators/tables: %s" % [got])
	tp.queue_free()
	await get_tree().process_frame
