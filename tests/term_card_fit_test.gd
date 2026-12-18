extends Node
## Term cards hug their content: the first measurement (what a tooltip window takes) is already the final height, the
## card (or its tooltip window) is never taller than its content, a long text scrolls at a max height, and a hover card
## stays inside the window. Every kind, every mode, German and English, short and long texts in sequence.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/term_card_fit_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


const SHORT := {
	"de": "Nahkampf-Kriegswaffe · 2W6 Wucht · 10 GM · 5 kg",   # i18n-ok
	"en": "Martial melee weapon · 2d6 bludgeoning · 10 GP · 10 lb.",
}
const TITLES := {
	"de": ["Zweihandhammer", "Maul", "Ausgewachsener schwarzer Drache", "Adult Black Dragon"],   # i18n-ok
	"en": ["Maul", "", "Adult Black Dragon", ""],
}


func _info(kind: String, lang: String, text: String, long_title: bool = false, exists: bool = true) -> Dictionary:
	var t: Array = TITLES[lang]
	var title := str(t[2]) if long_title else str(t[0])
	var en := str(t[3]) if long_title else str(t[1])
	return {"exists": exists, "id": "x:%s:a" % kind, "kind": kind, "title": title, "title_en": en, "text_md": text,
		"licence": "SRD 5.2.1 · CC BY 4.0", "source": "x"}


func _long(lang: String) -> String:
	var de := "Ein langer Absatz mit **fettem** Text und *kursiven* Wörtern, der weit über die Karte hinausreicht. "   # i18n-ok
	var p := de if lang == "de" else "A long paragraph with **bold** text and *italic* words that runs far past the card. "
	return (p.repeat(8) + "\n\n").repeat(4)


func _body(c: TermCard) -> RichTextLabel:
	return c.find_child("Text", true, false) as RichTextLabel


## The card as Godot shows a custom tooltip: a PopupPanel sized to its contents right after adding it (before layout).
func _tooltip(owner_ctl: Control, c: TermCard, label: String) -> Dictionary:
	var p := PopupPanel.new()
	p.add_child(c)
	owner_ctl.add_child(p)
	var first := p.get_contents_minimum_size()
	p.size = Vector2i(first)
	p.show()
	await frames()
	var settled := c.get_combined_minimum_size()
	check(absf(first.y - p.get_contents_minimum_size().y) <= 1.0,
		"%s: first measurement %.0f = settled %.0f" % [label, first.y, p.get_contents_minimum_size().y])
	check(absf(c.size.y - settled.y) <= 1.0, "%s: card %.0f hugs its content %.0f" % [label, c.size.y, settled.y])
	check(absf(float(p.size.y) - p.get_contents_minimum_size().y) <= 1.0,
		"%s: tooltip window %d hugs the card %.0f" % [label, p.size.y, p.get_contents_minimum_size().y])
	var h := c.size.y
	var b := _body(c)
	var out := {"h": h, "scroll": b != null and b.scroll_active, "body": b.size.y if b != null else 0.0,
		"content": float(b.get_content_height()) if b != null else 0.0}
	p.queue_free()
	await frames(1)
	return out


func _check_body(r: Dictionary, label: String, cap: float) -> void:
	if r["scroll"]:
		check(r["body"] <= cap + 1.0 and r["content"] > r["body"], "%s: long text scrolls at max %.0f (body %.0f)" % [label, cap, r["body"]])
	else:
		check(absf(r["body"] - r["content"]) <= 2.0, "%s: text box %.0f = its text %.0f" % [label, r["body"], r["content"]])


func run() -> void:
	var old_size := get_window().size
	var old_lang := I18n.language
	get_window().size = Vector2i(1280, 800)
	var owner_ctl := Control.new()
	owner_ctl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(owner_ctl)
	await frames(1)
	for lang in ["de", "en"]:
		I18n.setup(lang)
		for kind in ["rule", "condition", "spell", "monster", "item", "damage", "mastery"]:
			await _test_kind(owner_ctl, kind, lang)
		await _test_hover(lang)
		await _test_pinned(lang)
	# a card without an entry
	var nf := await _tooltip(owner_ctl, TermCard.from_info(_info("rule", "en", "", false, false), "", "tooltip"), "not found")
	check(nf["h"] < UI.s(140), "not-found card is small (%.0f)" % nf["h"])
	I18n.setup(old_lang)
	owner_ctl.queue_free()
	get_window().size = old_size
	await frames(1)


## Short, long, short (the reported case), long title – one after the other in the same place.
func _test_kind(owner_ctl: Control, kind: String, lang: String) -> void:
	var cap := float(UI.s(TermCard.TEXT_MAX_PX))
	for mode in ["tooltip", "hover"]:
		var label := "%s/%s/%s" % [lang, kind, mode]
		var a := await _tooltip(owner_ctl, TermCard.from_info(_info(kind, lang, SHORT[lang]), "", mode), label + " short")
		var b := await _tooltip(owner_ctl, TermCard.from_info(_info(kind, lang, _long(lang)), "", mode), label + " long")
		var c := await _tooltip(owner_ctl, TermCard.from_info(_info(kind, lang, SHORT[lang]), "", mode), label + " short again")
		var d := await _tooltip(owner_ctl, TermCard.from_info(_info(kind, lang, SHORT[lang], true), "", mode), label + " long title")
		check(not a["scroll"] and not c["scroll"], label + ": a short text does not scroll")
		check(b["scroll"], label + ": a long text scrolls")
		_check_body(a, label + " short", cap)
		_check_body(b, label + " long", cap)
		check(absf(a["h"] - c["h"]) <= 1.0, "%s: short card after a long one is as high as before (%.0f / %.0f)" % [label, a["h"], c["h"]])
		check(b["h"] > a["h"] and b["h"] <= a["h"] + cap, "%s: long card %.0f between short %.0f and short + max text" % [label, b["h"], a["h"]])
		check(d["h"] >= a["h"] and d["h"] < a["h"] + UI.s(60), "%s: long title adds a line at most (%.0f / %.0f)" % [label, d["h"], a["h"]])
		check(a["h"] < UI.s(220), "%s: one-line card is small (%.0f)" % [label, a["h"]])


## The hover card on the card layer: hugs its content and stays inside the window near every edge.
func _test_hover(lang: String) -> void:
	var host := TermPins.host()
	await frames(1)
	var vp := host.get_viewport_rect().size
	for text in [SHORT[lang], _long(lang), SHORT[lang]]:
		for at in [Vector2(20, 20), vp - Vector2(5, 5), Vector2(vp.x - 5, 20), Vector2(20, vp.y - 5), vp / 2]:
			var c := TermCard.from_info(_info("spell", lang, text), "", "hover")
			host.add_child(c)
			TermHover._place(c, at)
			c.resized.connect(func() -> void: TermHover._place(c, at))
			await frames()
			var label := "%s hover at %s" % [lang, str(at)]
			check(absf(c.size.y - c.get_combined_minimum_size().y) <= 1.0, "%s: card %.0f hugs %.0f" % [label, c.size.y, c.get_combined_minimum_size().y])
			var r := c.get_global_rect()
			check(r.position.x >= 0 and r.position.y >= 0 and r.end.x <= vp.x and r.end.y <= vp.y, "%s: card %s inside %s" % [label, str(r), str(vp)])
			c.queue_free()
			await frames(1)


## Pinned cards: short text hugs, long text scrolls at PINNED_TEXT_PX.
func _test_pinned(lang: String) -> void:
	var stack := VBoxContainer.new()
	add_child(stack)
	var cap := float(UI.s(TermCard.PINNED_TEXT_PX))
	for text in [SHORT[lang], _long(lang), SHORT[lang]]:
		var c := TermCard.from_info(_info("condition", lang, text), "", "pinned")
		stack.add_child(c)
		await frames()
		var b := _body(c)
		var label := "%s pinned %d" % [lang, text.length()]
		check(absf(c.size.y - c.get_combined_minimum_size().y) <= 1.0, label + ": card hugs its content")
		if text.length() > 200:
			check(b.scroll_active and absf(b.size.y - cap) <= 1.0, "%s: long text scrolls at %.0f (%.0f)" % [label, cap, b.size.y])
		else:
			check(not b.scroll_active and absf(b.size.y - b.get_content_height()) <= 2.0, "%s: short text hugs (%.0f / %d)" % [label, b.size.y, b.get_content_height()])
		c.queue_free()
		await frames(1)
	stack.queue_free()
