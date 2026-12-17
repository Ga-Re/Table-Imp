extends Node
## Integration of the translation layer with the compendium autoload (no network): a small English
## source (5e-bits JSON file, system dnd5e-2014), a pack imported from a file (index names, search in
## both languages, get_entry overlay / original, to_creature, library_item_for of older items,
## unmatched, switches, renderer, view), broken pack files, and the official pack of the repository
## (official-packages/compendium-de-srd521.json) over a faked OfficialPacks network: "More translations …"
## (install, "Update to <version>" by version, sha256 check, offline), search with German names against a
## small SRD 5.2 source, and its attribution in the Markdown copy, to_creature notes, library items, the
## detail pane and Settings → About.
##
##   tools/godot.sh -s res://tools/test.gd -- res://tests/comp_translations_integration_test.gd

const Render := preload("res://compendium/compendium_render.gd")
const TrDialog := preload("res://compendium/comp_tr_dialog.gd")
const SRC := "tr-test"
const SRC24 := "tr-test-24"
const PACK := "test-de"
const OFFICIAL := "de-srd521"
const OFFICIAL_FILE := "res://official-packages/compendium-de-srd521.json"
const DL_URL := "https://example.test/official/compendium-de-srd521.json"

var failures := 0
var fx: Dictionary = {}
var _net := {"online": true, "index": {}, "files": {}, "calls": []}   # faked OfficialPacks network


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s: got %s, expected %s" % [msg, a, b])


func run() -> void:
	var f: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://tests/compendium_fixtures.json"))
	check(f is Dictionary, "fixtures load")
	if not (f is Dictionary):
		return
	fx = f
	await _install_source()
	_test_import_and_index()
	_test_entry_overlay()
	_test_creature_and_library()
	_test_units_not_stored()
	_test_other_searches()
	_test_srd_scope()
	_test_switches()
	_test_render()
	_test_variants()
	_test_broken_files()
	await _test_view()
	_test_remove()
	await _test_official()
	_cleanup()
	OfficialPacks.fetch_override = Callable()
	OfficialPacks.reset()
	print("comp_translations_integration_test: %d failures" % failures)

# ================================================================ fake English source

func _install_source() -> void:
	var gob: Dictionary = (fx["bits_monsters"] as Array)[0]
	var imp := gob.duplicate(true)
	imp["index"] = "fire-imp"
	imp["name"] = "Fire Imp"
	imp["actions"] = [{"name": "Fire Bolt", "desc": "Ranged Attack Roll: +4, range 60 ft. Hit: 5 (1d10) Fire damage."}]
	imp["bonus_actions"] = []
	var fire: Dictionary = (fx["bits_spells"] as Array)[0]
	var acid := fire.duplicate(true)
	acid["index"] = "acid-arrow"
	acid["name"] = "Acid Arrow"
	Store.write_json(App.ws("tr-monsters.json"), [gob, imp])
	Store.write_json(App.ws("tr-spells.json"), [fire, acid])
	var r := Compendium.add_source(_manifest(true))
	check(bool(r["ok"]), "source added: %s" % r)
	check(await Compendium.sync(SRC), "source synced")
	eq(Compendium.count(), 4, "four English entries")
	eq(_names(Compendium.search("", ["spell"])), ["Acid Arrow", "Fireball"], "English names before any pack")


func _manifest(srd: bool) -> Dictionary:
	return {"id": SRC, "name": "Translation test source", "system": "dnd5e-2014", "srd": srd, "license": "CC-BY-4.0",
		"type": "json_file", "map_preset": "5e_bits", "collections": [
			{"type": "monster", "path": App.ws("tr-monsters.json")}, {"type": "spell", "path": App.ws("tr-spells.json")}]}


func _names(rows: Array) -> Array:
	return rows.map(func(r: Dictionary) -> String: return str(r["name"]))


func _id(name_en: String) -> String:
	for r in Compendium.search("", [], 0):
		if str(r["name_en"]) == name_en:
			return str(r["id"])
	return ""

# ================================================================ pack from a file

func _pack() -> Dictionary:
	return {
		"format": 1, "id": PACK, "name": "Test (Deutsch)", "language": "de", "systems": ["dnd5e-2014"],
		"license": "CC-BY-4.0", "attribution": "Test-Übersetzung", "homepage": "https://example.test",  # i18n-ok
		"entries": {
			"spell": {
				"fireball": {"name": "Feuerball", "en": "Fireball", "subtitle": "Grad 3, Hervorrufung",  # i18n-ok
					"facts": [["Reichweite", "45 m"], ["Zeitaufwand", "1 Aktion"]],  # i18n-ok
					"body_md": "Ein heller Strahl … in einer Kugel mit 6 m Radius."},  # i18n-ok
			},
			"monster": {
				"goblin-warrior": {"name": "Goblinkrieger", "en": "Goblin Warrior", "subtitle": "Kleines Feenwesen, chaotisch neutral",  # i18n-ok
					"actions": [
						{"name": "Krummsäbel", "desc": "Nahkampfangriff: +4, Reichweite 1,5 m.", "kind": "action", "en": "Scimitar"},  # i18n-ok
						{"name": "Flinkes Entkommen", "desc": "Der Goblin führt Rückzug oder Verstecken aus.", "kind": "bonus", "en": "Nimble Escape"},  # i18n-ok
					]},
				"owlbear": {"name": "Eulenbär", "en": "Owlbear"},  # i18n-ok
				"fire-imp": {"name": "Fire Imp", "en": "Fire Imp", "subtitle": "Kleiner Unhold"},   # same name in both languages
			},
		},
	}


func _test_import_and_index() -> void:
	var path := App.ws("my-pack.json")
	Store.write_json(path, _pack())
	var changed := {"n": 0}
	var on_changed := func() -> void: changed["n"] += 1
	Compendium.changed.connect(on_changed)
	var r := Compendium.import_translation(path)
	Compendium.changed.disconnect(on_changed)
	check(bool(r["ok"]) and str(r["id"]) == PACK and not bool(r["replaced"]), "import: %s" % r)
	check(int(changed["n"]) > 0, "changed emitted after the import")
	eq(str(CompTranslations.get_pack(PACK).get("provider", "")), "file", "imported pack is an own file")
	# index rows carry the translated name, sorting follows it
	eq(_names(Compendium.search("", ["spell"])), ["Acid Arrow", "Feuerball"], "translated name in the index, sorted by it")
	var row := Compendium.get_row(_id("Fireball"))
	eq([row.get("name"), row.get("name_en"), row.get("translated")], ["Feuerball", "Fireball", true], "row fields")
	eq(Compendium.get_row(_id("Acid Arrow")).get("translated"), false, "untranslated row")
	# search finds German and English names
	eq(_names(Compendium.search("feuer")), ["Feuerball"], "search German name")
	eq(_names(Compendium.search("fireball")), ["Feuerball"], "search English name")
	eq(_names(Compendium.search("goblin war")), ["Goblinkrieger"], "search English words")
	eq(_names(Compendium.search("goblinkr")), ["Goblinkrieger"], "search German prefix")
	eq(_names(Compendium.search("ball", ["spell"])), ["Feuerball"], "substring of both names, once")
	# unmatched: the owlbear has no English counterpart in the installed source
	var un := Compendium.translation_unmatched(PACK)
	eq(un, [{"type": "monster", "en": "Owlbear", "name": "Eulenbär"}], "unmatched (live)")  # i18n-ok
	eq((CompTranslations.get_pack(PACK).get("unmatched", []) as Array).size(), 1, "unmatched stored in the pack file")
	var hs := Compendium.translations()
	check(hs.size() == 1 and bool(hs[0]["has_source"]) and str(hs[0]["provider"]) == "file", "translations() header: %s" % [hs])
	# invalid file
	Store.write_json(App.ws("bad-pack.json"), {"format": 1, "id": "x", "name": "x", "systems": [], "entries": {}})
	var bad := Compendium.import_translation(App.ws("bad-pack.json"))
	check(not bool(bad["ok"]) and not str(bad["error"]).is_empty(), "invalid pack rejected: %s" % bad)
	check(not Compendium.import_translation(App.ws("missing.json"))["ok"], "missing file rejected")


func _test_entry_overlay() -> void:
	var id := _id("Fireball")
	var e := Compendium.get_entry(id)
	eq([e.get("name"), e.get("name_en")], ["Feuerball", "Fireball"], "get_entry translated")
	check(str(e.get("body_md", "")).contains("20 ft Radius") or str(e.get("body_md", "")).contains("20-ft"), "body distances in feet: %s" % e.get("body_md"))
	var trd: Dictionary = e.get("tr", {})
	eq(trd.get("facts"), [["Reichweite", "150 ft"], ["Zeitaufwand", "1 Aktion"]], "facts converted (45 m = 150 ft)")  # i18n-ok
	eq(trd.get("pack"), PACK, "tr names the pack")
	var o := Compendium.get_entry(id, {"original": true})
	check(str(o.get("name")) == "Fireball" and not o.has("tr"), "get_entry original")
	check(str(o.get("body_md", "")).contains("bright streak"), "original body")
	eq(Compendium.get_entry(_id("Acid Arrow")).get("name"), "Acid Arrow", "entry without a translation")
	check(not Compendium.get_entry(_id("Acid Arrow")).has("tr"), "no tr without a translation")
	check(Compendium.is_translated(id) and not Compendium.is_translated(_id("Acid Arrow")), "is_translated")


func _test_creature_and_library() -> void:
	var id := _id("Goblin Warrior")
	var c := Compendium.to_creature(Compendium.get_entry(id))
	eq(c["name"], "Goblinkrieger", "creature: German name")
	var acts: Array = c["actions"]
	eq(acts.map(func(a: Dictionary) -> String: return str(a["name"])), ["Krummsäbel", "Flinkes Entkommen"], "creature: German action names")  # i18n-ok
	eq(acts.map(func(a: Dictionary) -> String: return str(a["kind"])), ["action", "bonus"], "creature: kinds kept")
	check(str(acts[0]["desc"]).contains("5 ft"), "creature: action distance in feet: %s" % acts[0]["desc"])
	eq([c["ac"], c["hp"]], [15, 10], "creature: values from the English source")
	check(str(c["notes"]).contains("Test (Deutsch)"), "creature notes name the translation")
	var imp := Compendium.to_creature(Compendium.get_entry(_id("Fire Imp")))
	eq(imp["name"], "Fire Imp", "creature without a translation stays English")
	# an item made before the pack (English name, no compendium_id) is still found
	var lib := get_node_or_null("/root/Library")
	if lib == null:
		check(false, "Library autoload missing")
		return
	var old: Dictionary = lib.call("create_item", "creature", "Goblin Warrior", {"doc": Model.creature("Goblin Warrior"), "source": {"source_id": "compendium:" + SRC}})
	eq(Compendium.library_item_for(id), str(old.get("id", "?")), "library_item_for: older item by its English name")
	lib.call("delete_item", str(old["id"]))
	var item := Compendium.add_to_library(id)
	eq(str(item.get("name", "")), "Goblinkrieger", "add_to_library: German name")
	check(str((item.get("source", {}) as Dictionary).get("attribution", "")).contains("Test-Übersetzung"), "library item carries the translation attribution")  # i18n-ok
	eq(Compendium.library_item_for(id), str(item.get("id", "?")), "library_item_for: new item")
	lib.call("delete_item", str(item["id"]))


## Texts shown for a campaign use its units; what is stored (library creatures, docs for tokens) keeps feet.
func _test_units_not_stored() -> void:
	var c := Campaigns.create_campaign("Goblin units")
	c["settings"]["units"] = {"on": true, "count": 0.5, "one": "goblin", "many": "goblins", "show": {"map": {"gm": "both", "players": "both"}, "sheet": {"gm": "both", "players": "both"}}}
	Campaigns.save_campaign(c)
	var cid := str(c["id"])
	var old_sel: Variant = App.get_setting("campaigns_selection", {})
	App.set_setting("campaigns_selection", {"campaign_id": cid})
	eq(CompTranslations.current_campaign(), cid, "units: selected campaign is the current one")
	var id := _id("Goblin Warrior")
	var shown: Array = Compendium.get_entry(id)["data"]["actions"]
	check(str(shown[0]["desc"]).contains("goblin"), "units: shown entry uses the campaign unit: %s" % shown[0]["desc"])
	var lib := get_node_or_null("/root/Library")
	if lib != null:
		var item := Compendium.add_to_library(id)
		var doc: Dictionary = lib.call("load_doc", str(item.get("id", "")))
		var acts: Array = doc.get("actions", [])
		check(not acts.is_empty() and str(acts[0]["desc"]).contains("5 ft") and not str(acts[0]["desc"]).contains("goblin"),
			"units: library creature keeps plain feet: %s" % [acts])
		lib.call("delete_item", str(item.get("id", "")))
	var cd := EnemyDB.creature_doc("cmp:" + id)
	check(str((cd.get("actions", [{}]) as Array)[0].get("desc", "")).contains("5 ft") and not str(cd["actions"][0]["desc"]).contains("goblin"),
		"units: EnemyDB.creature_doc keeps plain feet")
	App.set_setting("campaigns_selection", old_sel)
	Campaigns.delete_campaign(cid)


## The "/" link search and the Enemies filter find a translated entry by its English name too.
func _test_other_searches() -> void:
	var titles := AppLinks.search("fireball").map(func(r: Dictionary) -> String: return str(r["title"]))
	check(titles.has("Feuerball"), "link search finds the German entry by its English name: %s" % [titles])
	var recs := EnemyDB.filter(EnemyDB.records(), {"text": "goblin war", "source": "compendium"})
	eq(recs.map(func(r: Dictionary) -> String: return str(r["name"])), ["Goblinkrieger"], "enemies filter: English name")
	recs = EnemyDB.filter(EnemyDB.records(), {"text": "goblinkrieger", "source": "compendium"})
	eq(recs.size(), 1, "enemies filter: German name")


## Provider packs (srd_only) apply to SRD sources only; own file packs to every source of the system.
func _test_srd_scope() -> void:
	check(Compendium.is_srd_source(SRC), "test source is marked SRD")
	check(Compendium.is_srd_source("open5e-srd-2014") and not Compendium.is_srd_source("open5e-tob"), "SRD by the preset of the same id (Tome of Beasts is not)")
	var ps := Compendium.presets().filter(func(p: Dictionary) -> bool: return str(p["id"]) in ["open5e-srd-2014", "open5e-tob"])
	for p: Dictionary in ps:
		eq(bool(p.get("srd", false)), str(p["id"]) == "open5e-srd-2014", "preset srd flag: " + str(p["id"]))
	var p := {"format": 1, "id": "prov-srd", "name": "P", "provider": "official", "systems": ["dnd5e-2014"],
		"entries": {"spell": {"x": {"name": "Feuerball P", "en": "Fireball"}}}}  # i18n-ok
	eq(CompTranslations.save_pack(p), "", "provider-style pack saved")
	check(bool(CompTranslations.get_pack("prov-srd").get("srd_only", false)), "provider pack is srd_only by default")
	eq(CompTranslations.translated_name("dnd5e-2014", "spell", "Fireball", false), "Feuerball", "non-SRD source: only the own file pack applies")
	CompTranslations.set_enabled(PACK, false)
	eq(CompTranslations.translated_name("dnd5e-2014", "spell", "Fireball", false), "", "non-SRD source: provider pack does not apply")
	eq(CompTranslations.translated_name("dnd5e-2014", "spell", "Fireball", true), "Feuerball P", "SRD source: provider pack applies")
	CompTranslations.set_enabled(PACK, true)
	eq(CompTranslations.remove_pack("prov-srd"), "", "provider-style pack removed")


func _test_switches() -> void:
	var id := _id("Fireball")
	App.set_setting(CompTranslations.SETTING, false)
	eq(Compendium.get_row(id).get("name"), "Fireball", "global switch off: English row")
	eq(Compendium.get_entry(id).get("name"), "Fireball", "global switch off: English entry")
	App.set_setting(CompTranslations.SETTING, true)
	eq(Compendium.get_row(id).get("name"), "Feuerball", "global switch on again")
	eq(Compendium.set_translation_enabled(PACK, false), "", "pack off")
	eq(Compendium.get_row(id).get("name"), "Fireball", "pack off: English")
	eq(Compendium.set_translation_enabled(PACK, true), "", "pack on")
	eq(Compendium.get_row(id).get("name"), "Feuerball", "pack on: German")


func _test_render() -> void:
	var src := Compendium.get_source(SRC)
	var md := Render.markdown(Compendium.get_entry(_id("Fireball")), src, true)
	check(md.begins_with("# Feuerball"), "markdown title German")
	check(md.contains("*Grad 3, Hervorrufung*") and md.contains("**Reichweite:** 150 ft"), "translated facts rendered: %s" % md)  # i18n-ok
	check(md.contains("Ein heller Strahl") and not md.contains("bright streak"), "German body only")
	check(md.contains("Test (Deutsch)") and md.contains("Test-Übersetzung"), "translation attribution in the export")  # i18n-ok
	var mon := Compendium.get_entry(_id("Goblin Warrior"))
	var mmd := Render.markdown(mon, src)
	check(mmd.contains("*Kleines Feenwesen, chaotisch neutral*"), "monster type line from the pack")  # i18n-ok
	check(mmd.contains("**Krummsäbel.**") and mmd.contains("**Flinkes Entkommen.**"), "monster actions German")  # i18n-ok
	check(mmd.contains("15"), "monster values stay")
	eq(str(Render.monster_head(mon["data"], mon)["kind_line"]), "Kleines Feenwesen, chaotisch neutral", "monster_head kind line")  # i18n-ok
	var bb := Render.bbcode(mon, src)
	check(bb.contains("Krummsäbel"), "bbcode monster German")  # i18n-ok

## Fallback keys never hand one variant the translation of another variant.
func _test_variants() -> void:
	var p := {"format": 1, "id": "variants", "name": "V", "systems": ["dnd5e-2014"], "entries": {"magic_item": {
		"a": {"name": "Flammenzungendolch", "en": "Flame Tongue (Dagger)"},  # i18n-ok
		"b": {"name": "Flammenzungen-Langschwert", "en": "Flame Tongue (Longsword)"},  # i18n-ok
		"c": {"name": "Feueratem", "en": "Fire Breath (Recharge 5–6)"},  # i18n-ok
		"d": {"name": "Tragbares Loch", "en": "Portable Hole"}}}}  # i18n-ok
	eq(CompTranslations.save_pack(p), "", "variant pack saved")
	eq(CompTranslations.translated_name("dnd5e-2014", "magic_item", "Flame Tongue (Dagger)"), "Flammenzungendolch", "exact variant")  # i18n-ok
	eq(CompTranslations.translated_name("dnd5e-2014", "magic_item", "Flame Tongue (Greatsword)"), "", "other variant: none")
	eq(CompTranslations.translated_name("dnd5e-2014", "magic_item", "Flame Tongue"), "", "ambiguous base: none")
	eq(CompTranslations.translated_name("dnd5e-2014", "magic_item", "Fire Breath"), "Feueratem", "pack name with (…) found by the plain name")
	eq(CompTranslations.translated_name("dnd5e-2014", "magic_item", "Portable Hole (Variant)"), "Tragbares Loch", "name with (…) finds the plain pack name")  # i18n-ok
	eq(CompTranslations.remove_pack("variants"), "", "variant pack removed")


## Broken pack files are refused with a message, and nothing is installed.
func _test_broken_files() -> void:
	Store.write_text(App.ws("not-json.json"), "{ this is not JSON")
	var r := Compendium.import_translation(App.ws("not-json.json"))
	check(not bool(r["ok"]) and str(r["error"]) == I18n.t("The file could not be read."), "broken JSON reported: %s" % r)
	check(not Array(DirAccess.get_files_at(App.ws(""))).any(func(f: String) -> bool: return f.begins_with("not-json.json.corrupt")),
		"a chosen file is never copied as a damaged backup")
	var bad := _pack()
	bad["entries"]["spell"]["fireball"].erase("en")
	Store.write_json(App.ws("bad-entry.json"), bad)
	r = Compendium.import_translation(App.ws("bad-entry.json"))
	check(not bool(r["ok"]) and str(r["error"]) == I18n.t(CompTranslations.ERROR_TEXTS[7]), "invalid entry reported: %s" % r)
	var wrong := _pack()
	wrong["format"] = 7
	Store.write_json(App.ws("bad-format.json"), wrong)
	r = Compendium.import_translation(App.ws("bad-format.json"))
	check(not bool(r["ok"]) and str(r["error"]) == I18n.t(CompTranslations.ERROR_TEXTS[1]), "unknown format reported: %s" % r)
	eq(CompTranslations.packs().map(func(h: Dictionary) -> String: return str(h["id"])), [PACK], "nothing installed from broken files")


func _test_remove() -> void:
	var id := PACK
	eq(Compendium.remove_translation(id), "", "own pack removed")
	check(CompTranslations.packs().is_empty(), "no packs left")
	eq(Compendium.get_row(_id("Fireball")).get("name"), "Fireball", "English after removal")
	check(not Compendium.remove_translation(id).is_empty(), "removing twice reports an error")

# ================================================================ view smoke

func _test_view() -> void:
	var view: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(view)
	await get_tree().process_frame
	view.call("open", {"entry_id": _id("Fireball")})
	for i in 4:
		await get_tree().process_frame
	eq((view.get("_title") as Label).text, "Feuerball", "detail title German")
	check((view.get("_tr_line") as Label).text.contains("Test (Deutsch)") and (view.get("_tr_line") as Label).visible, "translation line names the pack")
	check((view.get("_tr_attribution") as Label).text == "Test-Übersetzung", "translation attribution shown")  # i18n-ok
	view.call("_toggle_original", _id("Fireball"))
	eq((view.get("_title") as Label).text, "Fireball", "toggle: original")
	view.call("_toggle_original", _id("Fireball"))
	eq((view.get("_title") as Label).text, "Feuerball", "toggle: translation again")
	# German name = English name: switching the translation off must still refresh the shown entry
	view.call("open", {"entry_id": _id("Fire Imp")})
	await _frames(4)
	check((view.get("_entry") as Dictionary).has("tr"), "same-name entry shown translated")
	App.set_setting(CompTranslations.SETTING, false)
	await _frames(4)
	check(not (view.get("_entry") as Dictionary).has("tr"), "switch off: the same-name entry is shown without the translation")
	App.set_setting(CompTranslations.SETTING, true)
	await _frames(4)
	check((view.get("_entry") as Dictionary).has("tr"), "switch on: translated again")
	# a pack update with the same names refreshes the shown text
	var upd := _pack()
	upd["entries"]["monster"]["fire-imp"]["subtitle"] = "Winziger Unhold"
	upd["updated"] = "2099-01-01T00:00:00"
	Store.write_json(App.ws("my-pack.json"), upd)
	Compendium.import_translation(App.ws("my-pack.json"))
	await _frames(4)
	eq(str(((view.get("_entry") as Dictionary).get("tr", {}) as Dictionary).get("subtitle", "")), "Winziger Unhold", "pack update: shown entry refreshed")
	Store.write_json(App.ws("my-pack.json"), _pack())
	view.call("open", {"tab": "sources"})
	for i in 4:
		await get_tree().process_frame
	var labels := (view.get("_sources_box") as Node).find_children("*", "Label", true, false).map(func(l: Node) -> String: return (l as Label).text)
	check(labels.has("Test (Deutsch)"), "pack card in the sources tab")
	view.queue_free()
	await get_tree().process_frame


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame

# ================================================================ official pack (faked repository)

## OfficialPacks.fetch_override: the index and the pack file from _net (no network).
func _fake_net(url: String, _opts: Dictionary) -> Dictionary:
	await get_tree().process_frame
	(_net["calls"] as Array).append(url)
	if not bool(_net["online"]):
		return {"ok": false, "code": 0, "body": PackedByteArray(), "error": "offline"}
	if url == OfficialPacks.INDEX_URL:
		return {"ok": true, "code": 200, "body": JSON.stringify(_net["index"]).to_utf8_buffer()}
	if (_net["files"] as Dictionary).has(url):
		return {"ok": true, "code": 200, "body": _net["files"][url]}
	return {"ok": false, "code": 404, "body": PackedByteArray()}


## The repository's index entry of the official pack (as in official-packages/index.json) pointing at the fake URL,
## serving `bytes` (with their real sha256 unless sha is given).
func _serve(version: String, bytes: PackedByteArray, sha: String = "") -> Dictionary:
	var idx: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://official-packages/index.json"))
	var entry: Dictionary = {}
	for e: Variant in (idx as Dictionary)["entries"]:
		if str((e as Dictionary).get("type", "")) == CompTranslations.OFFICIAL_TYPE:
			entry = (e as Dictionary).duplicate(true)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	entry["version"] = version
	entry["download"] = DL_URL
	entry["sha256"] = sha if not sha.is_empty() else ctx.finish().hex_encode()
	entry["size"] = bytes.size()
	_net["index"] = {"format": 1, "entries": [{"type": "look", "id": "x", "title": "X"}, entry]}
	_net["files"] = {DL_URL: bytes}
	OfficialPacks.reset()
	return entry


func _official_bytes(version: String) -> PackedByteArray:
	var bytes := FileAccess.get_file_as_bytes(OFFICIAL_FILE)
	if version == "1.0.0":
		return bytes
	var p: Dictionary = JSON.parse_string(bytes.get_string_from_utf8())
	p["version"] = version
	return JSON.stringify(p).to_utf8_buffer()


func _buttons(n: Node) -> Array:
	return n.find_children("*", "Button", true, false).map(func(b: Node) -> String: return (b as Button).text)


func _labels(n: Node) -> Array:
	return n.find_children("*", "Label", true, false).map(func(l: Node) -> String: return (l as Label).text)


func _test_official() -> void:
	# the real pack file is valid and matches its index entry
	var real: Variant = JSON.parse_string(FileAccess.get_file_as_string(OFFICIAL_FILE))
	eq(CompTranslations.validate(real), "", "official pack file validates")
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(FileAccess.get_file_as_bytes(OFFICIAL_FILE))
	var file_sha := ctx.finish().hex_encode()
	var idx: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://official-packages/index.json"))
	var ie: Array = (idx["entries"] as Array).filter(func(e: Dictionary) -> bool: return str(e.get("type", "")) == CompTranslations.OFFICIAL_TYPE)
	check(ie.size() == 1 and str(ie[0]["id"]) == OFFICIAL and str(ie[0]["sha256"]) == file_sha and int(ie[0]["size"]) == FileAccess.get_file_as_bytes(OFFICIAL_FILE).size(),
		"index entry: id, sha256 and size match the file")
	check(str(ie[0]["version"]) == str((real as Dictionary)["version"]), "index version = pack version")
	# an SRD 5.2 (dnd5e-2024) source instead of the 2014 one
	Compendium.remove_source(SRC)
	var m := _manifest(true)
	m["id"] = SRC24
	m["system"] = "dnd5e-2024"
	check(bool(Compendium.add_source(m)["ok"]), "SRD 5.2 source added")
	check(await Compendium.sync(SRC24), "SRD 5.2 source synced")
	OfficialPacks.fetch_override = _fake_net
	# offline: the dialog says the list could not be loaded
	_net["online"] = false
	OfficialPacks.reset()
	eq(await Compendium.official_translations(), [], "offline: no offers")
	var dlg: Control = TrDialog.new()
	get_tree().root.add_child(dlg)
	await dlg.call("load_offers")
	check(_labels(dlg).has(tr("The list of translation packs could not be loaded. Check the internet connection; you can still install a pack file.")), "offline message in the dialog")
	check(_buttons(dlg).has(tr("Choose file …")), "dialog offers a pack file")
	_net["online"] = true
	# online: the offer with Install
	var entry := _serve("1.0.0", _official_bytes("1.0.0"))
	await dlg.call("load_offers")
	var offers: Array = dlg.call("offers")
	check(offers.size() == 1 and str(offers[0]["installed"]) == "" and not bool(offers[0]["update"]), "one offer, not installed: %s" % [offers.map(func(o: Dictionary) -> String: return str(o["id"]))])
	check(_buttons(dlg).has(tr("Install")), "Install button")
	var texts := _labels(dlg)
	check(texts.has(TrDialog.description_of(entry)) and TrDialog.description_of(entry).contains("Bugbear Lamp"), "description in the interface language")
	check(texts.any(func(t: String) -> bool: return t.contains("CC-BY-4.0")), "licence on the card")
	check(texts.any(func(t: String) -> bool: return t.contains(Compendium.type_label("spell", true))), "counts per type on the card")
	var offer_rich := dlg.find_children("*", "RichTextLabel", true, false).filter(
		func(r: Node) -> bool: return (r as RichTextLabel).text.contains("Bugbear Lamp"))
	check(not offer_rich.is_empty() and (offer_rich[0] as RichTextLabel).text.contains("[url=https://creativecommons.org/licenses/by/4.0/legalcode]"),
		"(a) offer card: full attribution with links before the install")
	await _test_own_pack_conflict(dlg)
	# Settings → About is built once and lives all run: it must follow installs (f)
	var sv: Control = (load("res://app/views/settings_view.gd") as GDScript).new()
	get_tree().root.add_child(sv)
	await _frames(2)
	var about_rt: RichTextLabel = sv.get("_licenses_rt")
	check(about_rt != null and not about_rt.text.contains("Bugbear Lamp"), "About: no translation paragraph before the install")
	# a damaged download is refused
	_net["files"] = {DL_URL: "garbage".to_utf8_buffer()}
	var bad: Dictionary = await Compendium.install_official_translation(entry)
	check(not bool(bad["ok"]) and str(bad["error"]) == I18n.t("The downloaded package is damaged. Please try again."), "sha256 checked: %s" % bad)
	check(CompTranslations.get_pack(OFFICIAL).is_empty(), "nothing installed from a damaged download")
	_net["files"] = {DL_URL: _official_bytes("1.0.0")}
	# install through the dialog
	await dlg.call("_install", offers[0])
	var h := CompTranslations.packs().filter(func(x: Dictionary) -> bool: return str(x["id"]) == OFFICIAL)
	check(h.size() == 1, "official pack installed")
	if h.size() != 1:
		dlg.queue_free()
		return
	var hd: Dictionary = h[0]
	eq([hd["provider"], hd["version"], hd["systems"], hd["srd_only"]], ["official", "1.0.0", ["dnd5e-2024"], true], "installed header")
	var total := 0
	for v: Variant in (hd["counts"] as Dictionary).values():
		total += int(v)
	eq(total, 1176, "all 1176 entries installed")
	check(_labels(dlg).has(tr("Installed")) and not _buttons(dlg).has(tr("Install")), "dialog: Installed after the install")
	check(not FileAccess.file_exists(OfficialPacks.cache_dir().path_join(DL_URL.get_file())), "downloaded file removed after the install")
	# search finds German and English names with the real pack
	eq(_names(Compendium.search("feuerb")), ["Feuerball"], "official pack: German search")
	eq(_names(Compendium.search("fireball")), ["Feuerball"], "official pack: English search")
	eq(_names(Compendium.search("goblinkr")), ["Goblinkrieger"], "official pack: German monster")
	eq(_names(Compendium.search("säurepf")), ["Säurepfeil"], "official pack: second spell")  # i18n-ok
	var attribution := str(hd["attribution"])
	check(attribution.contains("System Reference Document 5.2.1") and attribution.contains("Wizards of the Coast LLC")
		and attribution.contains("CC BY 4.0") and attribution.contains("Bugbear Lamp"), "official attribution text")
	# (c) Markdown copy
	var gid := _id("Goblin Warrior")
	var ge := Compendium.get_entry(gid)
	var md := Render.markdown(ge, Compendium.get_source(SRC24), true)
	check(md.contains("Deutsch – SRD 5.2.1") and md.contains("Wizards of the Coast LLC") and md.contains("Bugbear Lamp"), "Markdown copy carries the attribution")
	# (d) to_creature notes, (e) library item
	var c := Compendium.to_creature(ge)
	eq(c["name"], "Goblinkrieger", "creature from the official pack")
	check(str(c["notes"]).contains("Deutsch – SRD 5.2.1") and str(c["notes"]).contains("Bugbear Lamp") and str(c["notes"]).contains("CC BY 4.0"), "creature notes carry the attribution")
	var lib := get_node_or_null("/root/Library")
	if lib != null:
		var item := Compendium.add_to_library(gid)
		var src: Dictionary = item.get("source", {})
		check(str(src.get("attribution", "")).contains("Bugbear Lamp") and str(src.get("license", "")).contains("CC-BY-4.0"), "library item: attribution + licence: %s" % src)
		var doc: Dictionary = lib.call("load_doc", str(item.get("id", "")))
		check(str(doc.get("notes", "")).contains("Bugbear Lamp"), "stored creature notes carry the attribution")
		lib.call("delete_item", str(item.get("id", "")))
	# (f) Settings → About: the view built before the install shows the pack now
	var about := about_rt.text
	check(about.contains("Deutsch – SRD 5.2.1") and about.contains("Bugbear Lamp") and about.contains("CC-BY-4.0"), "About licences name the installed pack: %s" % about.right(400))
	# the settings switch drives the global setting
	var sw: Array = sv.find_children("*", "CheckButton", true, false).filter(
		func(c: Node) -> bool: return (c as CheckButton).text == tr("Use translations in the compendium"))
	check(sw.size() == 1 and (sw[0] as CheckButton).button_pressed, "settings switch shown, on")
	if sw.size() == 1:
		(sw[0] as CheckButton).button_pressed = false
		check(not CompTranslations.enabled() and Compendium.get_row(_id("Fireball")).get("name") == "Fireball", "settings switch off: English")
		(sw[0] as CheckButton).button_pressed = true
		check(CompTranslations.enabled() and Compendium.get_row(_id("Fireball")).get("name") == "Feuerball", "settings switch on: German")
	# (b) everywhere else a translated entry is shown: link window, stat block in Play, bestiary
	var link := AppLinks.resolve(AppLinks.href("cmp", gid))
	check(str(link.get("md", "")).contains("Deutsch – SRD 5.2.1") and str(link.get("md", "")).contains("Bugbear Lamp"), "link window: attribution: %s" % str(link.get("md", "")).right(300))
	var sb := PlayPanel.stat_block_md("", gid, "")
	check(sb.contains("Deutsch – SRD 5.2.1") and sb.contains("Bugbear Lamp") and sb.contains("CC-BY-4.0"), "Play stat block: attribution: %s" % sb.right(300))
	var abb := Render.attribution_bb(ge)
	check(abb.contains("Bugbear Lamp") and abb.contains("[url=https://bugbearlamp.com]"), "bestiary footer: attribution with links")
	eq(Render.attribution_md({"name": "X", "type": "spell"}), "", "no attribution for an untranslated entry")
	# a newer version in the index: "Update to 1.1.0" in the dialog and on the card
	entry = _serve("1.1.0", _official_bytes("1.1.0"))
	await dlg.call("load_offers")
	offers = dlg.call("offers")
	check(offers.size() == 1 and str(offers[0]["installed"]) == "1.0.0" and bool(offers[0]["update"]), "update detected by version")
	check(_buttons(dlg).has(tr("Update to %s") % "1.1.0"), "dialog: Update to 1.1.0")
	var view: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(view)
	view.call("open", {"entry_id": gid})
	await _frames(4)
	var tl := (view.get("_tr_line") as Label)
	var ta := (view.get("_tr_attribution") as Label)
	check(tl.visible and tl.is_visible_in_tree() and tl.text.contains("Deutsch – SRD 5.2.1") and tl.text.contains("CC-BY-4.0"), "(b) detail pane: pack and licence line: %s" % tl.text)
	check(tl.max_lines_visible < 0 and tl.get_visible_line_count() >= tl.get_line_count(), "(b) the translation line is never cut off (%d of %d lines)" % [tl.get_visible_line_count(), tl.get_line_count()])
	check(ta.visible and ta.text.contains("Bugbear Lamp") and tl.tooltip_text.contains("Bugbear Lamp") and tl.tooltip_text.contains("legalcode"), "(b) detail pane: attribution, whole text in the tooltip")
	check((view.get("_attribution") as Label).visible, "(b) the source attribution is still shown")
	# offline when the sources tab is first shown: no update known, asked again later
	_net["online"] = false
	OfficialPacks.reset()
	view.call("open", {"tab": "sources"})
	await _frames(6)
	check(not _buttons(view.get("_sources_box")).has(tr("Update to %s") % "1.1.0") and not bool(view.get("_tr_offers_asked")), "offline: no update, the view asks again later")
	_net["online"] = true
	_serve("1.1.0", _official_bytes("1.1.0"))
	# "More translations …" loads the index: the installed card learns of the update
	view.call("_open_translation_dialog")
	for i in 30:
		await get_tree().process_frame
		if _buttons(view.get("_sources_box")).has(tr("Update to %s") % "1.1.0"):
			break
	check(_buttons(view.get("_sources_box")).has(tr("Update to %s") % "1.1.0"), "installed card: Update to 1.1.0 (from the dialog)")
	for w in get_tree().root.get_children():
		if w is AcceptDialog:
			w.queue_free()
	# the original / translation switch of the detail pane names both sides
	view.call("open", {"entry_id": gid})
	await _frames(4)
	check(_buttons(view.get("_actions")).has(tr("Original")), "detail: Original button")
	view.call("_toggle_original", gid)
	check(_buttons(view.get("_actions")).has(str(view.call("language_name", "de"))), "detail: language button after switching to the original: %s" % [_buttons(view.get("_actions"))])
	view.call("_toggle_original", gid)
	view.call("open", {"tab": "sources"})
	await _frames(4)
	var rich := (view.get("_sources_box") as Node).find_children("*", "RichTextLabel", true, false).filter(
		func(r: Node) -> bool: return (r as RichTextLabel).text.contains("Bugbear Lamp"))
	check(not rich.is_empty() and (rich[0] as RichTextLabel).text.contains("[url=https://creativecommons.org/licenses/by/4.0/legalcode]"), "(a) card: full attribution with links")
	view.queue_free()
	CompTranslations.set_enabled(OFFICIAL, false)
	await dlg.call("_install", offers[0])
	eq(str(CompTranslations.get_pack(OFFICIAL).get("version", "")), "1.1.0", "updated to 1.1.0")
	eq(CompTranslations.get_pack(OFFICIAL).get("enabled"), false, "the update keeps the pack switched off")
	CompTranslations.set_enabled(OFFICIAL, true)
	check(_labels(dlg).has(tr("Installed")), "dialog: Installed after the update")
	dlg.queue_free()
	await _test_disabled_source()
	await _test_pick_flow()
	await _test_load_errors_and_switch()
	sv.queue_free()
	# without an SRD 5.2 source: the hint and a button for the SRD 5.2 preset
	Compendium.remove_source(SRC24)
	var v2: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	v2.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(v2)
	v2.call("open", {"tab": "sources"})
	await _frames(4)
	var box: Node = v2.get("_sources_box")
	check(_labels(box).has(tr("For this translation you need a source with %s.") % tr("SRD 5.2 (2024)")), "missing-source hint")
	eq(Compendium.preset_for_system("dnd5e-2024"), "open5e-srd-2024", "preset for SRD 5.2")
	var pname := ""
	for pr in Compendium.presets():
		if str(pr["id"]) == "open5e-srd-2024":
			pname = tr(str(pr["name"]))
	check(_buttons(box).has(tr("Add “%s”") % pname), "button adds the SRD 5.2 preset: %s" % [_buttons(box)])
	v2.queue_free()
	await get_tree().process_frame

## An own pack that uses the official id (in another case, claiming provider "official") is stored under the
## lower-case id as an own pack; the offer is marked "own" and never updates it silently.
func _test_own_pack_conflict(dlg: Control) -> void:
	var own := {"format": 1, "id": "DE-SRD521", "name": "My SRD", "provider": "official", "systems": ["dnd5e-2024"],
		"entries": {"spell": {"x": {"name": "Feuerball", "en": "Fireball"}}}}
	Store.write_json(App.ws("own-official.json"), own)
	var ro := Compendium.import_translation(App.ws("own-official.json"))
	check(bool(ro["ok"]) and str(ro["id"]) == OFFICIAL, "own pack id stored in lower case: %s" % ro)
	eq(str(CompTranslations.get_pack(OFFICIAL).get("provider", "")), "file", "an own file never becomes an official pack")
	check(FileAccess.file_exists(CompTranslations.dir().path_join(OFFICIAL + ".json")), "own pack file named by the lower-case id")
	CompTranslations.reload_packs()
	check(not CompTranslations.get_pack(OFFICIAL).is_empty() and CompTranslations.load_errors().is_empty(), "own pack loads again after a reload")
	await _frames(2)
	var offers: Array = dlg.call("offers")
	check(offers.size() == 1 and bool(offers[0]["own"]) and not bool(offers[0]["update"]), "offer marked as replacing an own pack")
	check(_labels(dlg).has(tr("Your own translation pack with the id “%s” is installed. Installing this pack replaces it.") % OFFICIAL), "own-pack warning on the offer card")
	check(not _buttons(dlg).has(tr("Update to %s") % "1.0.0"), "no silent update over an own pack")
	# Install asks first
	var before := get_tree().root.get_children().size()
	dlg.call("_confirm_replace", offers[0])
	await _frames(1)
	var asked := get_tree().root.get_children().filter(func(w: Node) -> bool: return w is ConfirmationDialog)
	check(asked.size() == 1 and get_tree().root.get_children().size() == before + 1, "Install over an own pack asks first")
	for w in asked:
		w.queue_free()
	eq(str(CompTranslations.get_pack(OFFICIAL).get("name", "")), "My SRD", "nothing replaced without a yes")
	eq(Compendium.remove_translation(OFFICIAL), "", "own pack removed")
	DirAccess.remove_absolute(App.ws("own-official.json"))
	await _frames(1)


## A switched-off SRD 5.2 source does not count: the card shows the missing-source hint with "Switch on".
func _test_disabled_source() -> void:
	Compendium.set_source_enabled(SRC24, false)
	check(not Compendium.has_source_for(["dnd5e-2024"], true), "switched-off source: no source for the pack")
	eq(Compendium.disabled_source_for(["dnd5e-2024"], true), SRC24, "the switched-off source is named")
	var v: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(v)
	v.call("open", {"tab": "sources"})
	await _frames(4)
	var box: Node = v.get("_sources_box")
	check(_labels(box).has(tr("For this translation you need a source with %s.") % tr("SRD 5.2 (2024)")), "switched-off source: missing-source hint")
	check(not (_labels(box) + _buttons(box)).any(func(t: String) -> bool: return t.contains("without an English counterpart")),
		"switched-off source: no unmatched list")
	var name := str(Compendium.get_source(SRC24).get("name", ""))
	var on: Array = box.find_children("*", "Button", true, false).filter(func(b: Node) -> bool: return (b as Button).text == tr("Switch on “%s”") % name)
	check(on.size() == 1, "button switches the source on: %s" % [_buttons(box)])
	if on.size() == 1:
		(on[0] as Button).pressed.emit()
	check(Compendium.has_source_for(["dnd5e-2024"], true), "source switched on again")
	Compendium.set_source_enabled(SRC24, true)
	v.queue_free()
	await _frames(1)


## "Choose file …" from the dialog: the replace question and the error open on the dialog's window.
func _test_pick_flow() -> void:
	var view: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(view)
	await _frames(2)
	var box: Control = TrDialog.new()
	var dlg := UI.dialog(view, "T", box)
	await _frames(1)
	Store.write_text(App.ws("not-json.json"), "{ broken")
	view.call("_install_picked", App.ws("not-json.json"), box)
	await _frames(1)
	var alerts := dlg.get_children().filter(func(w: Node) -> bool: return w is AcceptDialog)
	check(alerts.size() == 1 and (alerts[0] as AcceptDialog).dialog_text.contains(I18n.t("The file could not be read.")),
		"broken file: the error opens on the dialog's window")
	for w in alerts:
		w.queue_free()
	await _frames(1)
	# a file with an installed id asks before it replaces the pack; yes installs it
	var upd := _pack()
	upd["id"] = OFFICIAL
	upd["name"] = "Replaced"
	upd["systems"] = ["dnd5e-2024"]
	Store.write_json(App.ws("my-pack.json"), upd)
	view.call("_install_picked", App.ws("my-pack.json"), box)
	await _frames(1)
	var asks := dlg.get_children().filter(func(w: Node) -> bool: return w is ConfirmationDialog)
	check(asks.size() == 1, "installed id: the replace question opens on the dialog's window")
	eq(str(CompTranslations.get_pack(OFFICIAL).get("name", "")), "Deutsch – SRD 5.2.1", "not replaced before the answer")
	if asks.size() == 1:
		(asks[0] as ConfirmationDialog).confirmed.emit()
	eq(str(CompTranslations.get_pack(OFFICIAL).get("name", "")), "Replaced", "replaced after yes")
	eq(str(CompTranslations.get_pack(OFFICIAL).get("provider", "")), "file", "the replacement is an own pack")
	dlg.queue_free()
	view.queue_free()
	await _frames(1)
	# the official pack again for the following checks
	var entry := _serve("1.0.0", _official_bytes("1.0.0"))
	var r: Dictionary = await Compendium.install_official_translation(entry)
	check(bool(r["ok"]) and str(CompTranslations.get_pack(OFFICIAL).get("provider", "")) == "official", "official pack reinstalled")


## A broken file in the translations folder is listed in the sources tab; switched off, the tab says so.
func _test_load_errors_and_switch() -> void:
	Store.write_text(CompTranslations.dir().path_join("broken.json"), "{ nope")
	CompTranslations.reload_packs()
	check(CompTranslations.load_errors().has("broken.json"), "broken pack file noted")
	App.set_setting(CompTranslations.SETTING, false)
	var v: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(v)
	v.call("open", {"tab": "sources"})
	await _frames(4)
	var labels := _labels(v.get("_sources_box"))
	check(labels.has(tr("“%s” could not be read: %s") % ["broken.json", I18n.t(str(CompTranslations.load_errors()["broken.json"]))]), "sources tab: line for the broken file")
	check(labels.has(tr("Translations are switched off (Settings → Content). The entries are shown in English.")), "sources tab: switched-off warning")
	App.set_setting(CompTranslations.SETTING, true)
	for f in DirAccess.get_files_at(CompTranslations.dir()):
		if f.begins_with("broken.json"):
			DirAccess.remove_absolute(CompTranslations.dir().path_join(f))
	CompTranslations.reload_packs()
	v.queue_free()
	await _frames(1)


## The runner shares one workspace between test scripts: leave nothing behind.
func _cleanup() -> void:
	for h in CompTranslations.packs():
		Compendium.remove_translation(str(h["id"]))
	Compendium.remove_source(SRC)
	Compendium.remove_source(SRC24)
	for fn: String in ["tr-monsters.json", "tr-spells.json", "my-pack.json", "bad-pack.json", "not-json.json", "bad-entry.json", "bad-format.json", "own-official.json"]:
		if FileAccess.file_exists(App.ws(fn)):
			DirAccess.remove_absolute(App.ws(fn))
	check(Compendium.sources().is_empty() and CompTranslations.packs().is_empty(), "clean workspace after the test")
