extends Node
## Integration of the German package work (December 2026): stat blocks D (compendium, bestiary) and G (Play), term links
## in the compendium, reader views and link windows, hover cards in dialogs, the settings switches, language package
## builds (rebuilt packages reach installed apps) and the attribution of copied encounter lists.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/term_integration_test.gd

var failures := 0

const DE := "t-de"
const MON := "t-de:monster:mephit"


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	_install()
	TermIndex.reset_shared()
	await _test_compendium_view()
	await _test_bestiary()
	await _test_play()
	await _test_reader_views()
	await _test_dialog_hover()
	await _test_settings()
	_test_language_builds()
	_test_credits()


## The fixture source of term_linking_test (rules, conditions, spells …) plus a German monster with a breath weapon.
func _install() -> void:
	var fixture: Node = (load("res://tests/term_linking_test.gd") as GDScript).new()
	fixture.call("_install_source")
	fixture.free()
	var dir := App.ws("compendium", "cache", DE)
	var mon := {"id": MON, "source": DE, "system": "dnd5e-2024", "type": "monster", "name": "Dampf-Mephit", "name_en": "Steam Mephit",   # i18n-ok
		"summary": "Kleines Elementar", "tags": [], "license": "CC-BY-4.0", "url": "https://bugbearlamp.com/x", "body_md": "",   # i18n-ok
		"data": {"ac": 10, "hp": 21, "hit_dice": "6d6", "init_bonus": 0, "cr": "1/4", "xp": 50, "size": "small", "type": "elemental",
			"abilities": {"str": 5, "dex": 11, "con": 10, "int": 11, "wis": 10, "cha": 12},
			"kind_line": "Kleines Elementar, neutral böse",   # i18n-ok
			"traits": [{"name": "Explosiver Tod", "desc": "Wenn der Mephit stirbt, erleidet jede Kreatur im Umkreis Feuerschaden und ist im Nachteil."}],   # i18n-ok
			"actions": [{"name": "Klauen", "kind": "action", "desc": "*Nahkampfangriffswurf:* +2, Reichweite 1,5 m. *Treffer:* 2 (1W4) Hiebschaden plus 2 (1W4) Feuerschaden."},   # i18n-ok
				{"name": "Dampfodem (Aufladung 6)", "kind": "action", "desc": "*Geschicklichkeitsrettungswurf:* SG 10. *Misserfolg:* 5 (2W4) Feuerschaden. Das Ziel ist kampfunfähig."}]}}   # i18n-ok
	var bucket: Dictionary = Store.read_json(dir.path_join("entries/monster.0.json"), {})
	bucket[MON] = mon
	Store.write_json(dir.path_join("entries/monster.0.json"), bucket)
	var index: Dictionary = Store.read_json(dir.path_join("index.json"), {})
	(index["rows"] as Array).append(["mephit", "monster", mon["name"], mon["summary"], [], 0, 0, mon["name_en"]])
	Store.write_json(dir.path_join("index.json"), index)
	Compendium.reload()
	check(not Compendium.get_row(MON).is_empty(), "fixture monster installed")


static func _has_term_link(labels: Array) -> bool:
	for l: Variant in labels:
		if l is RichTextLabel and (l as RichTextLabel).text.contains("[url=dmc:cmp/"):
			return true
	return false


static func _hovered(labels: Array) -> bool:
	for l: Variant in labels:
		if l is RichTextLabel and (l as RichTextLabel).get_node_or_null("TermHover") == null:
			return false
	return not labels.is_empty()


func _test_compendium_view() -> void:
	var view: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	view.size = Vector2(1400, 900)
	get_tree().root.add_child(view)
	await _frames(2)
	view.call("open", {"entry_id": MON})
	await _frames(3)
	var head: Node = view.get("_stat_head")
	var sb := head.get_node_or_null("StatBlock") as StatBlockD
	check(sb != null, "compendium: monster shown as stat block D")
	if sb != null:
		check(not (sb.find_child("Name", true, false) as Control).visible, "compendium: the block leaves the name to the title row")
		check(_has_term_link(sb.text_labels()), "compendium: terms linked in the stat block")
		check(_hovered(sb.text_labels()), "compendium: hover cards on the stat block texts")
		check(sb.recharge_state().has("Dampfodem"), "compendium: recharge chip")
		var all := "".join(sb.text_labels().map(func(l: RichTextLabel) -> String: return l.text))
		check(all.contains("dmc:cmp/t-de%3Acondition%3Akampfunfaehig") or all.contains("dmc:cmp/t-de:condition:kampfunfaehig"), "compendium: condition linked: " + all.left(300))
		check(all.contains("[url=dice:"), "compendium: dice links stay")
	check(not (view.get("_text") as Control).visible and not (view.get("_src_line") as Control).visible, "compendium: monster text label and foot hidden (the block has them)")
	# a rule: its text links other terms, never itself
	view.call("open", {"entry_id": DE + ":rule:arten"})
	await _frames(3)
	var t := (view.get("_text") as RichTextLabel)
	check(t.visible and t.get_node_or_null("TermHover") != null, "compendium: rule text with hover cards")
	check(not t.text.contains("t-de%3Arule%3Aarten") and not t.text.contains("t-de:rule:arten)"), "compendium: an entry does not link itself")
	# a click on a term opens its entry
	view.call("_on_meta_clicked", AppLinks.href("cmp", DE + ":rule:nachteil"))
	await _frames(3)
	eq(str(view.get("_selected_id")), DE + ":rule:nachteil", "compendium: clicking a term opens its entry")
	view.queue_free()
	await _frames(1)


## Bestiary merge (December 2026): the bestiary is the Compendium's Monster area; a monster opened by its enemy ref and an
## own enemy both show stat block D there.
func _test_bestiary() -> void:
	EnemyDB.reset_cache()
	var view: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	view.size = Vector2(1200, 900)
	get_tree().root.add_child(view)
	await _frames(2)
	view.call("open", {"type": "monster", "ref": "cmp:" + MON})
	await _frames(3)
	var sb := (view.get("_stat_head") as Node).get_node_or_null("StatBlock") as StatBlockD
	check(sb != null, "bestiary: compendium monster as stat block D")
	if sb != null:
		check(_has_term_link(sb.text_labels()) and _hovered(sb.text_labels()), "bestiary: term links + hover")
		check(str(sb.get_model().get("attribution", "")).contains("System Reference Document"), "bestiary: package attribution in the footer")
	var orc := EnemyDB.create_custom("Test Orc")
	var ref := "lib:" + str(orc["id"])
	var doc := EnemyDB.creature_doc(ref)
	doc["traits"] = [{"name": "Aggressive", "desc": "The orc has Disadvantage on nothing."}]
	doc["cr"] = "2"
	doc["environments"] = ["forest"]
	Library.save_doc(str(orc["id"]), doc)
	EnemyDB.reset_cache()
	CompEnemies.invalidate()
	view.call("open", {"ref": ref})
	await _frames(3)
	var sb2 := (view.get("_stat_head") as Node).get_node_or_null("StatBlock") as StatBlockD
	check(sb2 != null, "bestiary: custom enemy as stat block D too")
	if sb2 != null:
		var m := sb2.get_model()
		check((m["chips"] as PackedStringArray).size() >= 2 and str(m["habitat"]).length() > 0, "bestiary: custom enemy chips (CR + XP) and habitat: %s / %s" % [m["chips"], m["habitat"]])
	view.queue_free()
	await _frames(1)


func _test_play() -> void:
	var entry := PlayPanel.monster_entry("", MON)
	eq(str(entry.get("id", "")), MON, "play: compendium monster entry")
	var g := PlayPanel.stat_card(entry)
	get_tree().root.add_child(g)
	await _frames(1)
	check(_has_term_link(g.text_labels()) and _hovered(g.text_labels()), "play: G card with term links and hover cards")
	check(g.recharge_state().has("Dampfodem"), "play: recharge chip on the G card")
	g.queue_free()
	# a library creature wins over the compendium entry
	var item := Library.create_item("creature", "Bandit", {"doc": Model.creature("Bandit")})
	var e2 := PlayPanel.monster_entry(str(item["id"]), MON)
	eq(str(e2.get("name", "")), "Bandit", "play: the library creature is shown")
	check(PlayPanel.monster_entry("", "").is_empty() and PlayPanel.monster_entry("", DE + ":rule:arten").is_empty(), "play: nothing / no monster -> {}")
	# a library creature copied from the package keeps the package's attribution on the G card
	var lib := Compendium.add_to_library(MON)
	var e3 := PlayPanel.monster_entry(str(lib.get("id", "")), "")
	check(str((e3.get("attr", {}) as Dictionary).get("attribution", "")).contains("System Reference Document"), "play: library copy carries attr")
	var g3 := PlayPanel.stat_card(e3)
	get_tree().root.add_child(g3)
	await _frames(1)
	var foot3 := g3.find_child("Footer", true, false) as RichTextLabel
	check(foot3 != null and foot3.text.contains("System Reference Document"), "play: G card of a library copy shows the attribution")
	g3.queue_free()
	# recharge state kept on the combatant; a roll button rolls into the dice hub
	var c := Play.initiative.add({"name": "Dampf-Mephit", "init": 12, "compendium_id": MON})   # i18n-ok
	var cid := str(c.get("id", ""))
	var g4 := PlayPanel.stat_card(entry, cid)
	get_tree().root.add_child(g4)
	await _frames(1)
	g4.set_recharge_ready("Dampfodem", false)   # i18n-ok
	g4.queue_free()
	var g5 := PlayPanel.stat_card(entry, cid)
	get_tree().root.add_child(g5)
	await _frames(1)
	eq(g5.recharge_state().get("Dampfodem"), false, "play: recharge state kept on the combatant")   # i18n-ok
	var before := DiceTray.hub().history.size()
	var roll_btn: Button = null
	for b in g5.find_children("Roll", "Button", true, false):
		roll_btn = b as Button
		break
	check(roll_btn != null, "play: G card has roll buttons")
	if roll_btn != null:
		roll_btn.pressed.emit()
		await _frames(1)
		check(DiceTray.hub().history.size() > before, "play: a roll button rolls into the dice hub (%d -> %d)" % [before, DiceTray.hub().history.size()])
	g5.queue_free()
	Play.initiative.remove(cid)
	# the dialog
	var host := Control.new()
	get_tree().root.add_child(host)
	var d := PlayPanel.show_creature(host, "Dampf-Mephit", "", MON, "")   # i18n-ok
	await _frames(1)
	check(d != null and d.find_child("StatCard", true, false) != null, "play: show_creature opens the G card")
	if d != null:
		d.queue_free()
	await _frames(1)
	# text stat block (characters, notes): terms linked after the dice
	var d2 := PlayPanel.show_stat_block(host, "Note", "The goblin is at a Disadvantage. Nachteil.", "notes")   # i18n-ok
	await _frames(1)
	var found := false
	for r in d2.find_children("*", "RichTextLabel", true, false):
		if (r as RichTextLabel).text.contains("dmc:cmp/"):
			found = true
	check(found, "play: note dialog links terms")
	d2.queue_free()
	host.queue_free()
	await _frames(1)


func _test_reader_views() -> void:
	var md := "Die Kreatur ist im Nachteil.\n\n# Nachteil\n\n`Nachteil`"   # i18n-ok
	var bb := TermLinker.markdown_bb(md, {"place": "wiki"})
	check(bb.count("dmc:cmp/") == 1, "reader: one link, none in the heading or code: " + bb)
	App.set_setting(TermLinker.SETTING_NOTES, false)
	check(not TermLinker.markdown_bb(md, {"place": "notes"}).contains("dmc:cmp/"), "reader: notes switch off")
	check(TermLinker.markdown_bb(md, {"place": "sheet"}).contains("dmc:cmp/"), "reader: character sheets follow the main switch only")
	App.set_setting(TermLinker.SETTING_NOTES, true)
	# the editor's preview (Markdown view)
	var ed := MarkdownEditor.new()
	ed.term_place = "notes"
	get_tree().root.add_child(ed)
	await _frames(1)
	ed.set_view("markdown")
	ed.set_mode("split")
	ed.text = "Du bist im Nachteil."   # i18n-ok
	await _frames(1)
	var pv := ed.get("_preview") as RichTextLabel
	check(pv.text.contains("dmc:cmp/") and pv.get_node_or_null("TermHover") != null, "editor preview: term links + hover: " + pv.text)
	ed.queue_free()
	# link windows: a compendium entry links like the compendium, other links like the wiki
	eq(AppLinks.term_opts(AppLinks.href("cmp", MON))["self_id"], MON, "link window: the entry itself is not linked")
	eq(AppLinks.term_opts(AppLinks.href("note", "X"))["place"], "wiki", "link window: notes like the wiki")
	await _frames(1)


func _test_dialog_hover() -> void:
	var host := Control.new()
	get_tree().root.add_child(host)
	var d := UI.dialog(host, "x", Label.new())
	await _frames(1)
	var meta := AppLinks.href("cmp", DE + ":rule:nachteil")
	var c := TermHover.show_card(meta, Vector2(10, 10), d)
	check(c != null and c.get_window() == d, "hover card of a label in a dialog appears in the dialog")
	TermHover.close_card()
	var c2 := TermHover.show_card(meta, Vector2(10, 10))
	await _frames(1)
	check(c2 != null and c2.get_window() == get_tree().root, "hover card of the main window in the main window")
	TermHover.close_card()
	d.queue_free()
	host.queue_free()
	await _frames(1)


func _test_settings() -> void:
	var sv: Control = (load("res://app/views/settings_view.gd") as GDScript).new()
	get_tree().root.add_child(sv)
	await _frames(2)
	var all := sv.find_child("TermLinks", true, false) as CheckButton
	var notes := sv.find_child("TermLinksNotes", true, false) as CheckButton
	check(all != null and notes != null, "settings: the two term link switches (Content)")
	if all != null and notes != null:
		all.button_pressed = false
		check(not bool(App.get_setting(TermLinker.SETTING, true)) and notes.disabled, "settings: off, the notes switch greys out")
		check(not TermLinker.enabled_for("compendium"), "settings: no links when off")
		all.button_pressed = true
		check(bool(App.get_setting(TermLinker.SETTING, false)) and not notes.disabled, "settings: on again")
	sv.queue_free()
	await _frames(1)


func _test_language_builds() -> void:
	var a := LanguagePacks.build_of({"app": {"A": "B", "C": "D"}})
	eq(a, LanguagePacks.build_of({"app": {"C": "D", "A": "B"}}), "build: order does not matter")
	check(a != LanguagePacks.build_of({"app": {"A": "B", "C": "E"}}) and a.length() == 12, "build: a changed text gives another build")
	check(not str(LanguagePacks.data_from_source("de").get("build", "")).is_empty(), "build in the source package data")
	var inst := {"app_version": App.VERSION, "version": App.VERSION, "build": "aaa"}
	check(LanguagePacks.is_outdated(inst, {"app_version": App.VERSION, "version": App.VERSION, "build": "bbb"}), "rebuilt package for the same app version: outdated")
	check(not LanguagePacks.is_outdated(inst, {"app_version": App.VERSION, "version": App.VERSION, "build": "aaa"}), "same build: not outdated")
	check(not LanguagePacks.is_outdated(inst, {"app_version": "9.9.9", "version": "9.9.9", "build": "ccc"}), "a package for another app version does not replace a current one")
	check(LanguagePacks.is_outdated({"app_version": App.VERSION, "version": App.VERSION}, {"app_version": App.VERSION, "version": App.VERSION, "build": "x"}), "installed without build: outdated")
	check(LanguagePacks.is_outdated({"app_version": "0.0.1", "version": "0.0.1"}, {"app_version": App.VERSION, "version": App.VERSION, "build": "x"}), "older app version: outdated")
	check(LanguagePacks.install_data({"lang": "xx", "name": "X", "build": "b1", "modules": {"app": {"Settings": "S-xx"}}}).is_empty(), "installed with build")
	check(LanguagePacks.installed().any(func(l: Dictionary) -> bool: return l["lang"] == "xx" and l["build"] == "b1"), "installed() reports the build")
	LanguagePacks.remove("xx")


func _test_credits() -> void:
	var line := Compendium.credits_for([MON, MON, "nope:monster:x"])
	check(line.contains("SRD 5.2.1 (Test)") and line.contains("System Reference Document") and line.count("\n") == 0, "credits: one line per package: " + line)
	var txt := EncounterGen.as_text({"groups": [{"ref": "cmp:" + MON, "name": "Dampf-Mephit", "cr": "1/4", "xp": 50, "count": 2}],   # i18n-ok
		"xp": 100, "budget": 200, "rating": "easy"})
	check(txt.contains("System Reference Document"), "encounter text carries the package attribution")
	var plain := EncounterGen.as_text({"groups": [{"ref": "", "name": "Wolf", "cr": "1/4", "xp": 50, "count": 1}], "xp": 50, "budget": 100, "rating": "easy"})
	check(not plain.contains("Source"), "no attribution without package monsters")
