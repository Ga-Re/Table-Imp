extends Node
## Term links: index, German / English matching, BBCode + Markdown linking, hover cards, pins.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/term_linking_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


# ================================================================ fixtures

const DE := "t-de"
const EN := "t-en"


static func _row(src: String, type: String, key: String, name: String, en: String = "", tags: Array = [], system: String = "dnd5e-2024") -> Dictionary:
	return {"id": "%s:%s:%s" % [src, type, key], "source": src, "system": system, "type": type, "name": name,
		"name_en": en if not en.is_empty() else name, "tags": tags, "summary": "", "license": "CC-BY-4.0"}


func _rows() -> Array:
	return [
		_row(DE, "rule", "nachteil", "Nachteil", "Disadvantage", ["chapter:glossar"]),   # i18n-ok
		_row(DE, "rule", "krit", "Kritischer Treffer", "Critical Hit", ["chapter:glossar"]),   # i18n-ok
		_row(DE, "rule", "rw", "Rettungswurf", "Saving Throw"),   # i18n-ok
		_row(DE, "rule", "trw", "Todesrettungswurf", "Death Saving Throw"),   # i18n-ok
		_row(DE, "rule", "arten", "Schadensarten", "Damage Types"),   # i18n-ok
		_row(DE, "rule", "slow", "Verlangsamen", "Slow", ["chapter:waffenmeisterschaft"]),   # i18n-ok
		_row(DE, "rule", "kreatur", "Kreatur", "Creature"),   # i18n-ok
		_row(DE, "condition", "kampfunfaehig", "Kampfunfähig", "Incapacitated", ["chapter:zustaende"]),   # i18n-ok
		_row(DE, "condition", "unsichtbar", "Unsichtbar", "Invisible"),   # i18n-ok
		_row(DE, "condition", "erschoepfung", "Erschöpfung", "Exhaustion"),   # i18n-ok
		_row(DE, "spell", "unsichtbarkeit", "Unsichtbarkeit", "Invisibility"),   # i18n-ok
		_row(DE, "spell", "feuerball", "Feuerball", "Fireball"),   # i18n-ok
		_row(DE, "spell", "schild", "Schild", "Shield"),   # i18n-ok
		_row(DE, "item", "schild", "Schild", "Shield"),   # i18n-ok
		_row(DE, "monster", "drache", "Drache", "Dragon"),   # i18n-ok
		_row(DE, "monster", "adult-black", "Ausgewachsener schwarzer Drache", "Adult Black Dragon"),   # i18n-ok
		_row(EN, "rule", "advdis", "Advantage/Disadvantage"),
		_row(EN, "rule", "types", "Damage Types"),
		_row(EN, "rule", "hp", "Hit Points"),
		_row(EN, "rule", "checks", "Ability Checks"),
		_row(EN, "condition", "poisoned", "Poisoned"),
		_row(EN, "spell", "fireball", "Fireball"),
		_row(EN, "spell", "mm", "Magic Missile"),
		_row(EN, "monster", "goblin", "Goblin"),
		_row(EN, "magic_item", "poh", "Potion of Healing"),
	]


func _index() -> TermIndex:
	var idx := TermIndex.new()
	idx.build(_rows(), {DE: "de", EN: "en"})
	return idx


## [matched text, entry key, frag] of every match.
func _found(idx: TermIndex, text: String, opts: Dictionary = {}) -> Array:
	var out: Array = []
	for m: Dictionary in idx.find(text, opts):
		var t := TermIndex.pick(m["term"], str(opts.get("system", "")))
		out.append([text.substr(int(m["start"]), int(m["end"]) - int(m["start"])), str(t["id"]).get_slice(":", 2), str(t["frag"])])
	return out


func _hit(idx: TermIndex, text: String, opts: Dictionary = {}) -> String:
	var f := _found(idx, text, opts)
	return "" if f.is_empty() else "%s=%s%s" % [f[0][0], f[0][1], ("#" + str(f[0][2])) if not str(f[0][2]).is_empty() else ""]


func run() -> void:
	get_window().size = Vector2i(1280, 800)
	_test_index()
	_test_german()
	_test_english()
	_test_review_fixes()
	_test_bbcode()
	_test_markdown()
	_test_performance()
	_test_colors()
	await _test_with_compendium()

# ================================================================ index + matching

func _test_index() -> void:
	var idx := _index()
	check(idx.size() > 20, "index has terms (%d)" % idx.size())
	eq(idx.kind_of(DE + ":rule:slow"), "mastery", "rule with the mastery chapter is a weapon mastery")
	eq(idx.kind_of(DE + ":condition:unsichtbar"), "condition", "condition kind")
	eq(idx.kind_of(EN + ":magic_item:poh"), "item", "magic items are items")
	eq(TermIndex.kind_of_row({"type": "rule", "name": "Sap"}), "mastery", "English mastery by name")
	eq(_found(idx, "Die Kreatur greift an."), [], "too common glossary words are not linked")
	eq(TermIndex.tokenize("W20-Prüfung"), [PackedStringArray(["w20", "prüfung"]), PackedStringArray(["-"])], "tokenize keeps separators")   # i18n-ok


func _test_german() -> void:
	var idx := _index()
	eq(_hit(idx, "Das ist ein kritischer Treffer."), "kritischer Treffer=krit", "adjective ending -er")   # i18n-ok
	eq(_hit(idx, "Zwei kritische Treffer"), "kritische Treffer=krit", "adjective ending -e")   # i18n-ok
	eq(_hit(idx, "wegen des kritischen Treffers"), "kritischen Treffers=krit", "genitive")   # i18n-ok
	eq(_hit(idx, "sofern der Mephit nicht kampfunfähig ist"), "kampfunfähig=kampfunfaehig", "condition in lower case")   # i18n-ok
	eq(_hit(idx, "gegen kampfunfähigen Gegner"), "kampfunfähigen=kampfunfaehig", "condition inflected")   # i18n-ok
	eq(_hit(idx, "Angriffswürfe sind im Nachteil."), "Nachteil=nachteil", "im Nachteil")   # i18n-ok
	eq(_hit(idx, "trotz des Nachteils"), "Nachteils=nachteil", "genitive -s")   # i18n-ok
	eq(_hit(idx, "Misserfolg: 5 (2W4) Feuerschaden."), "Feuerschaden=arten#dmg:fire", "compound <type>schaden -> damage type")   # i18n-ok
	eq(_hit(idx, "erleidet 7 nekrotischen Schaden"), "nekrotischen Schaden=arten#dmg:necrotic", "adjective damage type")   # i18n-ok
	eq(_found(idx, "Feuer, Gift"), [], "bare damage words only on request")   # i18n-ok
	eq(_hit(idx, "Immunitäten: Feuer, Gift", {"damage_words": true}), "Feuer=arten#dmg:fire", "bare damage words with damage_words")   # i18n-ok
	eq(_hit(idx, "einen Geschicklichkeitsrettungswurf ablegen"), "Geschicklichkeitsrettungswurf=rw", "compound ending in a rule")   # i18n-ok
	eq(_hit(idx, "einen Todesrettungswurf"), "Todesrettungswurf=trw", "own entry before the compound rule")   # i18n-ok
	eq(_hit(idx, "wirkt Unsichtbarkeit"), "Unsichtbarkeit=unsichtbarkeit", "spell, not the condition inside it")   # i18n-ok
	eq(_hit(idx, "ist unsichtbar"), "unsichtbar=unsichtbar", "condition adjective")   # i18n-ok
	eq(_hit(idx, "Immun: Erschöpft"), "Erschöpft=erschoepfung", "alias Erschöpft")   # i18n-ok
	eq(_found(idx, "Sie verlangsamen ihn."), [], "verb in lower case is no mastery")   # i18n-ok
	eq(_hit(idx, "Meisterschaft: Verlangsamen"), "Verlangsamen=slow", "mastery with capital")   # i18n-ok
	eq(_hit(idx, "Er hebt den Schild."), "Schild=schild", "name shared by item and spell")   # i18n-ok
	var f := _found(idx, "Er hebt den Schild.")   # i18n-ok
	eq(str(f[0][1]), "schild", "shared name")
	var t := TermIndex.pick(idx.find("den Schild")[0]["term"])   # i18n-ok
	eq(str(t["kind"]), "item", "the item wins over the spell")
	# longest match
	eq(_hit(idx, "zwei ausgewachsenen schwarzen Drachen"), "ausgewachsenen schwarzen Drachen=adult-black", "longest match, inflected")   # i18n-ok
	eq(_hit(idx, "ein Drache"), "Drache=drache", "the short name alone")   # i18n-ok
	eq(_found(idx, "kritischer\nTreffer"), [], "no match across a line break")   # i18n-ok


func _test_english() -> void:
	var idx := _index()
	eq(_hit(idx, "the target has Disadvantage on it"), "Disadvantage=advdis", "part of A/B")
	eq(_hit(idx, "you regain Hit Points"), "Hit Points=hp", "two words")
	eq(_hit(idx, "regains 1 hit point"), "hit point=hp", "singular of a plural name, any case for two words")
	eq(_hit(idx, "make an ability check"), "ability check=checks", "singular")
	eq(_hit(idx, "throws two Fireballs"), "Fireballs=fireball", "plural")
	eq(_hit(idx, "the Goblin's dagger"), "Goblin's=goblin", "possessive")
	eq(_found(idx, "a fireball of words"), [], "single word in lower case is not linked")
	eq(_hit(idx, "the target is poisoned"), "poisoned=poisoned", "condition in lower case")
	eq(_hit(idx, "7 (2d6) Fire damage"), "Fire damage=types#dmg:fire", "English damage type")
	eq(_hit(idx, "casts Magic Missile"), "Magic Missile=mm", "multi-word spell")
	eq(_hit(idx, "drinks a Potion of Healing"), "Potion of Healing=poh", "item with 'of'")

## Umlaut plurals, stop words by German name, verbs after an article, capital conditions, damage words, the text's
## language, "once" after a skipped tag.
func _test_review_fixes() -> void:
	var rows := _rows()
	rows.append_array([
		_row(DE, "rule", "heilung", "Heilung", "Healing"),   # i18n-ok
		_row(DE, "spell", "heal", "Heilung", "Heal"),   # i18n-ok
		_row(DE, "rule", "cleave", "Spalten", "Cleave", ["chapter:waffenmeisterschaft"]),   # i18n-ok
		_row(DE, "condition", "taub", "Taub", "Deafened"),   # i18n-ok
		_row(DE, "condition", "blind", "Blind", "Blinded"),   # i18n-ok
		_row(DE, "spell", "blitz", "Blitz", "Lightning Bolt"),   # i18n-ok
		_row(DE, "rule", "angriff", "Angriffswurf", "Attack Roll"),   # i18n-ok
		_row(DE, "monster", "schatten", "Schatten", "Shadow"),   # i18n-ok
	])
	var idx := TermIndex.new()
	idx.build(rows, {DE: "de", EN: "en"})
	var de := {"lang": "de"}
	# umlaut plurals: own entries and compounds
	eq(_hit(idx, "Angriffswürfe gegen sie", de), "Angriffswürfe=angriff", "umlaut plural of a rule")   # i18n-ok
	eq(_hit(idx, "zwei Rettungswürfen", de), "Rettungswürfen=rw", "umlaut plural + ending")   # i18n-ok
	eq(_hit(idx, "alle Todesrettungswürfe", de), "Todesrettungswürfe=trw", "umlaut plural of a longer rule")   # i18n-ok
	eq(_hit(idx, "bei Geschicklichkeitsrettungswürfen", de), "Geschicklichkeitsrettungswürfen=rw", "umlaut plural in a compound")   # i18n-ok
	# a stopped name stops every entry of that name
	eq(_found(idx, "Im Notfall hilft nur Heilung.", de), [], "stopped rule name does not hand over to the spell")   # i18n-ok
	eq(_found(idx, "Sie stehen im Schatten.", de), [], "everyday words of STOP_DE")   # i18n-ok
	# verbs after an article are nouns
	eq(_found(idx, "Durch die Spalten pfeift der Wind.", de), [], "verb rule after an article")   # i18n-ok
	eq(_hit(idx, "Meisterschaft: Spalten", de), "Spalten=cleave", "mastery name still linked")   # i18n-ok
	# capital conditions inside a sentence: only the exact name
	eq(_found(idx, "Eine Taube sitzt dort.", de), [], "noun that starts like a condition")   # i18n-ok
	eq(_hit(idx, "Er erhält den Zustand Taub.", de), "Taub=taub", "condition by its exact name")   # i18n-ok
	eq(_hit(idx, "ist taub", de), "taub=taub", "condition in lower case")   # i18n-ok
	# damage words: the bare damage type wins over a spell of the same name
	eq(_hit(idx, "Blitz, Feuer", {"damage_words": true, "lang": "de"}), "Blitz=arten#dmg:lightning", "damage type before the spell Blitz")   # i18n-ok
	eq(_hit(idx, "Er wirkt Blitz.", de), "Blitz=blitz", "the spell without damage_words")   # i18n-ok
	# the text's language: no German condition in English text
	eq(_found(idx, "A blind beggar", {"lang": "en"}), [], "German condition not in English text")
	eq(_hit(idx, "ein blinder Bettler", de), "blinder=blind", "German condition in German text")   # i18n-ok
	eq(_hit(idx, "the target is poisoned", {"lang": "en"}), "poisoned=poisoned", "English condition in English text")
	# once per paragraph: an occurrence inside an existing link uses up nothing
	var bb := TermLinker.linkify_bbcode("[url=x]Nachteil[/url] und Nachteil", {"index": idx, "lang": "de"})   # i18n-ok
	eq(_links(bb), 1, "the term after a linked one is linked: " + bb)
	bb = TermLinker.linkify_bbcode("Nachteil und Nachteil", {"index": idx, "lang": "de"})   # i18n-ok
	eq(_links(bb), 1, "still once per paragraph")

# ================================================================ BBCode / Markdown

func _links(bb: String) -> int:
	return bb.count("[url=dmc:cmp/")


func _test_bbcode() -> void:
	var idx := _index()
	var base := {"index": idx, "lang": "de"}
	var bb := "Nachteil und Nachteil.\nNachteil"   # i18n-ok
	eq(_links(TermLinker.linkify_bbcode(bb, base)), 2, "once per paragraph")
	eq(_links(TermLinker.linkify_bbcode(bb, base.merged({"once": "text"}))), 1, "once per text")
	eq(_links(TermLinker.linkify_bbcode(bb, base.merged({"once": "all"}))), 3, "every occurrence")
	eq(_links(TermLinker.linkify_bbcode(bb, base.merged({"self_id": DE + ":rule:nachteil"}))), 0, "never the entry's own name")
	var out := TermLinker.linkify_bbcode("Im Nachteil.", base)   # i18n-ok
	var col := TermLinker.kind_color("rule").to_html(false)
	eq(out, "Im [url=dmc:cmp/%s][color=#%s]Nachteil[/color][/url]." % [(DE + ":rule:nachteil").uri_encode(), col], "link markup")   # i18n-ok
	# safety: existing links, code, headings, pictures, escapes, tags in the middle of a term
	var src := "[url=x]Nachteil[/url] [b]Nachteil[/b] [code]Nachteil[/code] [font_size=22][b]Nachteil[/b][/font_size] [lb]Nachteil[rb] " \
		+ "[img]res://Nachteil.png[/img] [i]kritischer [b]Treffer[/b][/i] [url=dice:%7B%7D][color=#fff]Nachteil[/color][/url]"   # i18n-ok
	var safe := TermLinker.linkify_bbcode(src, base.merged({"once": "all"}))
	eq(_links(safe), 2, "only the bold and the escaped term are linked: " + safe)
	eq(safe.count("[url"), safe.count("[/url]"), "url tags balanced")
	check(safe.contains("[code]Nachteil[/code]") and safe.contains("[img]res://Nachteil.png[/img]") and safe.contains("[url=x]Nachteil[/url]"), "skipped parts unchanged")   # i18n-ok
	check(safe.contains("[i]kritischer [b]Treffer[/b][/i]"), "no link across tags")   # i18n-ok
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	add_child(rt)
	var shown := src.replace("[img]res://Nachteil.png[/img]", "")   # i18n-ok
	rt.text = shown
	var plain_before := rt.get_parsed_text()
	rt.text = TermLinker.linkify_bbcode(shown, base.merged({"once": "all"}))
	eq(rt.get_parsed_text(), plain_before, "the shown text is the same")
	rt.queue_free()
	eq(TermLinker.linkify_bbcode("[b]broken [url=x", base), "[b]broken [url=x", "broken markup left alone")
	eq(TermLinker.linkify_bbcode("Nachteil [unclosed", base.merged({"once": "all"})).count("[url="), 1, "text before an unclosed bracket still linked")   # i18n-ok
	# table cells are paragraphs
	eq(_links(TermLinker.linkify_bbcode("[table=2][cell]Nachteil[/cell][cell]Nachteil[/cell][/table]", base)), 2, "cells count as paragraphs")   # i18n-ok
	# kinds filter
	eq(_links(TermLinker.linkify_bbcode("Nachteil, kampfunfähig", base.merged({"kinds": ["condition"]}))), 1, "kinds filter")   # i18n-ok


func _test_markdown() -> void:
	var idx := _index()
	var md := "# Nachteil\nDu hast Nachteil. `Nachteil` [Nachteil](https://x) [[Nachteil]] https://x.test/Nachteil\n```\nNachteil\n```\n\n- im Nachteil\n- kritischer Treffer"   # i18n-ok
	var out := TermLinker.linkify_markdown(md, {"index": idx, "lang": "de"})
	var lines := out.split("\n")
	eq(lines[0], "# Nachteil", "headings untouched")   # i18n-ok
	eq(lines[1], "Du hast [Nachteil](%s). `Nachteil` [Nachteil](https://x) [[Nachteil]] https://x.test/Nachteil" % TermLinker.meta_for({"id": DE + ":rule:nachteil"}), "code, links, wiki links and urls untouched")   # i18n-ok
	eq(lines[3], "Nachteil", "fenced code untouched")   # i18n-ok
	check(lines[6].contains("[Nachteil](dmc:cmp/"), "list items are paragraphs of their own: " + lines[6])   # i18n-ok
	check(lines[7].contains("[kritischer Treffer](dmc:cmp/"), "multi-word term in Markdown")   # i18n-ok
	var bb := Markdown.to_bbcode(out)
	check(bb.contains("[url=dmc:cmp/"), "Markdown output renders as links")


func _test_performance() -> void:
	var idx := _index()
	var para := "[b][i]Todesexplosion.[/i][/b] Der Mephit explodiert, wenn er stirbt. [i]Geschicklichkeitsrettungswurf:[/i] SG 10; jede Kreatur in einer Ausströmung von 1,5 Metern. [i]Misserfolg:[/i] 5 (2W4) Feuerschaden. Angriffswürfe gegen ihn sind im Nachteil, sofern er nicht kampfunfähig ist. Ein kritischer Treffer verdoppelt die Würfel.\n"   # i18n-ok
	var text := ""
	while text.length() < 20000:
		text += para
	var t0 := Time.get_ticks_usec()
	var out := TermLinker.linkify_bbcode(text, {"index": idx})
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("term linking: %d chars in %.1f ms, %d links" % [text.length(), ms, _links(out)])
	check(ms < 30.0, "20k characters linked in < 30 ms (%.1f ms)" % ms)
	check(_links(out) > 100, "many links in the long text")
	var t1 := Time.get_ticks_usec()
	var big := TermIndex.new()
	var rows: Array = []
	for i in 4000:
		rows.append(_row(DE, ["spell", "monster", "item", "rule"][i % 4], "k%d" % i, "Eintrag Nummer %d" % i))   # i18n-ok
	rows.append_array(_rows())
	big.build(rows, {DE: "de", EN: "en"})
	var build_ms := (Time.get_ticks_usec() - t1) / 1000.0
	t0 = Time.get_ticks_usec()
	TermLinker.linkify_bbcode(text, {"index": big})
	ms = (Time.get_ticks_usec() - t0) / 1000.0
	print("term index of %d rows built in %.1f ms; linking with it %.1f ms" % [rows.size(), build_ms, ms])
	check(ms < 30.0, "20k characters with a 4000-entry index in < 30 ms (%.1f ms)" % ms)


func _test_colors() -> void:
	for kind: String in TermLinker.KIND_COLORS:
		var on_light := TermLinker.readable(Color(str(TermLinker.KIND_COLORS[kind])) if not str(TermLinker.KIND_COLORS[kind]).is_empty() else AppTheme.ACCENT, Color("#f4efe4"))
		check(TermLinker.contrast(on_light, Color("#f4efe4")) >= TermLinker.MIN_CONTRAST, "%s readable on a light design" % kind)
		check(TermLinker.contrast(TermLinker.kind_color(kind), AppTheme.SURFACE) >= TermLinker.MIN_CONTRAST, "%s readable on the design" % kind)
		check(UI.has_icon(TermLinker.kind_icon(kind)), "icon of " + kind)
	check(TermLinker.kind_color("rule") != TermLinker.kind_color("condition"), "kinds have their own colours")

# ================================================================ with the compendium: cards, hover, pins, settings

func _install_source() -> void:
	var dir := App.ws("compendium", "cache", DE)
	Store.ensure_dir(dir.path_join("entries"))
	Store.write_json(App.ws("compendium", "sources", DE + ".json"), {"id": DE, "name": "SRD 5.2.1 (Test)", "system": "dnd5e-2024",
		"language": "de", "type": "packaged", "license": "CC-BY-4.0", "enabled": true,
		"attribution": "Die Inhalte stammen aus dem „System Reference Document 5.2.1“ („SRD 5.2.1“) von Wizards of the Coast LLC."})   # i18n-ok
	var entries := {
		"condition": {"kampfunfaehig": {"name": "Kampfunfähig", "name_en": "Incapacitated", "tags": ["chapter:zustaende"],   # i18n-ok
			"body_md": "***Inaktiv:*** Du kannst keine Aktionen ausführen.\n\n***Sprachlos:*** Du kannst nicht sprechen."}},   # i18n-ok
		"rule": {"arten": {"name": "Schadensarten", "name_en": "Damage Types", "tags": ["chapter:glossar"],   # i18n-ok
			"body_md": "Angriffe bewirken unterschiedliche Schadensarten.\n\n***Blitz:*** Elektrizität. ***Feuer:*** Flammen, unerträgliche Hitze. ***Gift:*** Gifte."},   # i18n-ok
			"nachteil": {"name": "Nachteil", "name_en": "Disadvantage", "tags": ["chapter:glossar"],   # i18n-ok
			"body_md": "## Nachteil\n\nBei Nachteil würfelst du zwei W20 und verwendest das niedrigere Ergebnis.\n\nZweiter Absatz."},   # i18n-ok
			"slow": {"name": "Verlangsamen", "name_en": "Slow", "tags": ["chapter:waffenmeisterschaft"], "body_md": "Die Bewegungsrate sinkt um 3 Meter."}},   # i18n-ok
		"spell": {"feuerball": {"name": "Feuerball", "name_en": "Fireball", "summary": "3. Grad Hervorrufung", "body_md": "Ein heller Strahl schießt hervor."}},   # i18n-ok
		"monster": {"adult-black": {"name": "Ausgewachsener schwarzer Drache", "name_en": "Adult Black Dragon", "summary": "Riesiger Drache",   # i18n-ok
			"data": {"ac": 19, "hp": 195, "cr": "14"}, "body_md": ""}},
		"item": {"schild": {"name": "Schild", "name_en": "Shield", "summary": "Rüstung", "body_md": "+2 RK."}},   # i18n-ok
	}
	var rows: Array = []
	for type: String in entries:
		var bucket := {}
		for key: String in entries[type]:
			var e: Dictionary = (entries[type][key] as Dictionary).duplicate(true)
			var id := "%s:%s:%s" % [DE, type, key]
			e.merge({"id": id, "source": DE, "system": "dnd5e-2024", "type": type, "license": "CC-BY-4.0"})
			if not e.has("tags"):
				e["tags"] = []
			if not e.has("summary"):
				e["summary"] = ""
			bucket[id] = e
			rows.append([key, type, e["name"], e["summary"], e["tags"], 0, 0, e["name_en"]])
		Store.write_json(dir.path_join("entries/%s.0.json" % type), bucket)
	var schema: int = (load("res://compendium/compendium.gd") as GDScript).get_script_constant_map().get("SCHEMA_VERSION", 5)
	Store.write_json(dir.path_join("index.json"), {"v": schema, "rows": rows})
	Store.write_json(dir.path_join("meta.json"), {"count": rows.size(), "schema_version": schema, "lang": I18n.language, "fetched_at": 1, "counts": {}})
	Compendium.reload()


func _test_with_compendium() -> void:
	_install_source()
	TermIndex.reset_shared()
	var nach := DE + ":rule:nachteil"
	check(not Compendium.get_row(nach).is_empty(), "test source installed")
	var shared := TermIndex.shared()
	eq(shared.kind_of(DE + ":rule:slow"), "mastery", "shared index from the compendium")
	var bb := TermLinker.linkify_bbcode("Du bist im Nachteil und kampfunfähig. 3 Feuerschaden.")   # i18n-ok
	eq(_links(bb), 3, "linked with the app's index: " + bb)
	# settings
	App.set_setting(TermLinker.SETTING_NOTES, false)
	check(not TermLinker.enabled_for("notes") and not TermLinker.enabled_for("wiki") and TermLinker.enabled_for("compendium"), "notes setting")
	eq(_links(TermLinker.linkify_bbcode("Nachteil", {"place": "scenes"})), 0, "scenes follow the notes setting")   # i18n-ok
	eq(_links(TermLinker.linkify_bbcode("Nachteil", {"place": "sheet"})), 1, "other places still link")   # i18n-ok
	App.set_setting(TermLinker.SETTING, false)
	check(not TermLinker.enabled_for("compendium"), "term links switched off")
	eq(TermLinker.linkify_markdown("Nachteil", {"place": "play"}), "Nachteil", "nothing linked when off")   # i18n-ok
	App.set_setting(TermLinker.SETTING, true)
	App.set_setting(TermLinker.SETTING_NOTES, true)
	# disabling the source rebuilds the index lazily
	Compendium.set_source_enabled(DE, false)
	eq(_links(TermLinker.linkify_bbcode("Nachteil")), 0, "disabled source: no links")   # i18n-ok
	Compendium.set_source_enabled(DE, true)
	eq(_links(TermLinker.linkify_bbcode("Nachteil")), 1, "enabled again: links")   # i18n-ok
	# card content per kind
	var href := func(id: String, frag: String = "") -> String: return TermLinker.meta_for({"id": id, "frag": frag})
	eq(AppLinks.parse(str(href.call(DE + ":rule:arten", "dmg:fire"))), {"kind": "cmp", "id": DE + ":rule:arten", "frag": "dmg:fire"}, "link with a part")
	var c := TermLinker.describe(str(href.call(DE + ":condition:kampfunfaehig")))
	eq([c["kind"], c["title"], c["title_en"]], ["condition", "Kampfunfähig", "Incapacitated"], "condition card head")   # i18n-ok
	check(str(c["text_md"]).contains("Inaktiv") and str(c["text_md"]).contains("Sprachlos"), "condition card: the effect list")   # i18n-ok
	eq(c["licence"], "SRD 5.2.1 · CC BY 4.0", "licence line")
	c = TermLinker.describe(str(href.call(nach)))
	eq(c["text_md"], "Bei Nachteil würfelst du zwei W20 und verwendest das niedrigere Ergebnis.", "rule card: first paragraph, no heading")   # i18n-ok
	c = TermLinker.describe(str(href.call(DE + ":rule:arten", "dmg:fire")))
	eq([c["kind"], c["title"], c["title_en"], c["text_md"]], ["damage", "Feuer", "Fire", "Flammen, unerträgliche Hitze."], "damage type card")   # i18n-ok
	eq(TermLinker.describe(str(href.call(DE + ":rule:slow")))["kind"], "mastery", "mastery card")
	c = TermLinker.describe(str(href.call(DE + ":spell:feuerball")))
	check(c["kind"] == "spell" and str(c["text_md"]).begins_with("*3. Grad") and str(c["text_md"]).contains("heller Strahl"), "spell card: line + text")   # i18n-ok
	c = TermLinker.describe(str(href.call(DE + ":monster:adult-black")))
	check(c["kind"] == "monster" and str(c["text_md"]).contains("19") and str(c["text_md"]).contains("195"), "monster card: values " + str(c["text_md"]))
	eq(TermLinker.describe(str(href.call(DE + ":item:schild")))["kind"], "item", "item card")
	check(not bool(TermLinker.describe(str(href.call(DE + ":rule:gone")))["exists"]), "missing entry")
	# card controls
	var card := TermCard.build(str(href.call(nach)), "hover")
	add_child(card)
	check(card.find_child("Pin", true, false) != null and card.find_child("Open", true, false) != null and card.find_child("Close", true, false) == null, "hover card: Pin + Open")
	card.queue_free()
	card = TermCard.build(str(href.call(nach)), "pinned")
	add_child(card)
	check(card.find_child("Close", true, false) != null and card.find_child("Pin", true, false) == null, "pinned card: × + Open")
	card.queue_free()
	var tip := AppLinks.card(str(href.call(nach)))
	check(tip is TermCard and (tip as TermCard).find_child("Pin", true, false) == null, "AppLinks.card of a compendium link is a TermCard")
	tip.free()
	await _test_pins(href)
	await _test_hover(href)
	Compendium.remove_source(DE)
	TermIndex.reset_shared()


func _test_pins(href: Callable) -> void:
	TermPins.clear()
	var a := str(href.call(DE + ":rule:nachteil"))
	var b := str(href.call(DE + ":condition:kampfunfaehig"))
	TermPins.pin(a)
	TermPins.pin(a)
	TermPins.pin(b)
	eq(TermPins.pinned(), PackedStringArray([a, b]), "pinned once each, in order")
	eq(TermPins.cards().size(), 2, "two pinned cards")
	for k in ["slow", "arten", "x1", "x2"]:
		TermPins.pin(str(href.call(DE + ":rule:" + k)))
	eq(TermPins.pinned().size(), TermPins.MAX, "at most MAX pins")
	check(not TermPins.is_pinned(a) and TermPins.is_pinned(b), "the oldest pin goes first")
	eq(TermPins.cards()[0].meta, TermPins.pinned()[TermPins.pinned().size() - 1], "newest pin on top")
	var x := TermPins.cards().back().find_child("Close", true, false) as Button
	x.pressed.emit()
	check(not TermPins.is_pinned(b), "× unpins")
	await get_tree().process_frame
	check(TermPins.host().is_inside_tree(), "the card layer is in the window")
	TermPins.clear()
	eq(TermPins.cards().size(), 0, "cleared")


func _test_hover(href: Callable) -> void:
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.size = Vector2(400, 200)
	add_child(rt)
	TermLinker.attach(rt)
	TermLinker.attach(rt)
	eq(rt.get_children(true).filter(func(n: Node) -> bool: return n is TermHover).size(), 1, "attach once")
	var m := str(href.call(DE + ":rule:nachteil"))
	rt.meta_hover_started.emit("https://example.com")
	await wait(0.4)
	check(TermHover.card() == null, "no card for web links")
	rt.meta_hover_started.emit(m)
	await wait(0.1)
	check(TermHover.card() == null, "no card before the delay")
	await wait(0.35)
	check(TermHover.card() != null and TermHover.card_meta() == m, "card after the delay")
	rt.meta_hover_ended.emit(m)
	await wait(0.1)
	check(TermHover.card() != null, "card stays a moment after leaving")
	await wait(0.4)
	check(TermHover.card() == null, "card gone after leaving link and card")
	# hover ended before the delay: nothing
	rt.meta_hover_started.emit(m)
	await wait(0.1)
	rt.meta_hover_ended.emit(m)
	await wait(0.4)
	check(TermHover.card() == null, "quick pass shows nothing")
	# pin from the hover card
	rt.meta_hover_started.emit(m)
	await wait(0.4)
	var pin := TermHover.card().find_child("Pin", true, false) as Button
	pin.pressed.emit()
	check(TermPins.is_pinned(m) and TermHover.card() == null, "Pin moves the card to the pins")
	# the label goes away (view change): the card goes, the pin stays
	rt.meta_hover_ended.emit(m)
	rt.meta_hover_started.emit(str(href.call(DE + ":spell:feuerball")))
	await wait(0.4)
	check(TermHover.card() != null, "second card")
	rt.queue_free()
	await wait(0.45)
	check(TermHover.card() == null and TermPins.is_pinned(m), "card closes with its label, pins survive")
	TermPins.clear()
