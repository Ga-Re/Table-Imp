class_name LinkWords
extends RefCounted
## The link-word register (plan docs/PLAN-wiki-merge.md §3.7): "/npc:", "/nsc:", "/monster:" … name a type in the slash menu.
## Every language counts at once; the menu shows the word of the app language. Wiki templates bring their words (template
## "words" {lang: [word]}); compendium types and app things have the built-in words below. Language packages add words with
## the catalog key "linkword:<type>" (comma separated). The same word may name several types: they are grouped, and on a
## tie the built-in template wins in the template editor's warning.

## type -> {lang: [words]} for the types that are no wiki template.
const BUILTIN := {
	"monster": {"en": ["monster", "creature"], "de": ["monster", "kreatur"]},
	"spell": {"en": ["spell"], "de": ["zauber"]},
	"item": {"en": ["item", "gear"], "de": ["gegenstand", "ausruestung"]},
	"magic_item": {"en": ["magicitem", "item"], "de": ["magischergegenstand", "gegenstand"]},
	"condition": {"en": ["condition"], "de": ["zustand"]},
	"rule": {"en": ["rule"], "de": ["regel"]},
	"species": {"en": ["species", "race"], "de": ["spezies", "volk"]},
	"class": {"en": ["class"], "de": ["klasse"]},
	"background": {"en": ["background"], "de": ["hintergrund"]},
	"feat": {"en": ["feat"], "de": ["talent"]},
	"scene": {"en": ["scene"], "de": ["szene"]},
	"session": {"en": ["session"], "de": ["sitzung", "session"]},
}
static var _cat_words: Dictionary = {}       # lang -> {type: [words]} from the catalogs (cached)
static var _all: Dictionary = {}             # world id -> [stamp, all()] (the slash menu asks on every key)

const COMPENDIUM := ["monster", "spell", "item", "magic_item", "condition", "rule", "species", "class", "background", "feat"]
## Things of the app (no wiki template, no compendium type) that the slash menu finds by their type word.
const APP_TYPES := ["scene"]


## The word as stored: lower case, letters and digits only (umlauts written out).
static func norm(word: String) -> String:
	var s := word.strip_edges().to_lower().replace("ä", "ae").replace("ö", "oe").replace("ü", "ue").replace("ß", "ss")
	var out := ""
	for ch in s:
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch == "_":
			out += ch
	return out


## [{word, type, kind ("wiki" | "compendium" | "app"), lang, builtin}] of a world (wid "" = no wiki templates).
## Kept until a world file or the languages change: shared, do not change it.
static func all(wid: String = "") -> Array:
	Wiki.get_world(wid)                          # reads a changed world file first (world_revision() follows it)
	var stamp := "%s|%d|%s" % [App.workspace, Wiki.world_revision(), I18n.languages()]
	var hit: Array = _all.get(wid, [])
	if hit.is_empty() or str(hit[0]) != stamp:
		hit = [stamp, _collect(wid)]
		_all[wid] = hit
	return hit[1]


static func _collect(wid: String) -> Array:
	var out: Array = []
	if not wid.is_empty():
		for key: String in WikiTpl.enabled(wid):
			var t := WikiTpl.get_tpl(wid, key)
			var words: Dictionary = t.get("words", {})
			for lang: String in words:
				for w: Variant in words[lang]:
					_add(out, norm(str(w)), key, "wiki", lang, not WikiTpl.is_own(wid, key))
	for type: String in BUILTIN:
		var words: Dictionary = BUILTIN[type]
		for lang: String in words:
			for w: String in words[lang]:
				_add(out, w, type, "compendium" if COMPENDIUM.has(type) else "app", lang, true)
	for l: Array in I18n.languages():
		var lang := str(l[1])
		if lang == I18n.DEFAULT:
			continue
		if not _cat_words.has(lang):
			var found := {}
			var cat := I18n.catalog(lang)
			for k: Variant in cat:
				if str(k).begins_with("linkword:"):
					found[str(k).substr(9)] = Array(str(cat[k]).split(",", false))
			_cat_words[lang] = found
		for type: String in _cat_words[lang]:
			for w: String in _cat_words[lang][type]:
				_add(out, norm(w), type, "compendium" if COMPENDIUM.has(type) else ("app" if BUILTIN.has(type) else "wiki"), lang, true)
	return out


## A language package changed.
static func forget() -> void:
	_cat_words.clear()
	_all.clear()


static func _add(out: Array, word: String, type: String, kind: String, lang: String, builtin: bool) -> void:
	if word.is_empty():
		return
	for e: Dictionary in out:
		if e["word"] == word and e["type"] == type:
			return
	out.append({"word": word, "type": type, "kind": kind, "lang": lang, "builtin": builtin})


## The types a word names (all languages), wiki types first. [] = none.
static func types_of(wid: String, word: String) -> Array:
	var w := norm(word)
	var wiki: Array = []
	var other: Array = []
	for e: Dictionary in all(wid):
		if e["word"] == w:
			var list: Array = wiki if e["kind"] == "wiki" else other
			if not list.has(e["type"]):
				list.append(e["type"])
	return wiki + other


## The word of a type in the app language (else English, else any).
static func word_for(wid: String, type: String) -> String:
	return _word_in(all(wid), type)


## word_for() over a list of all() (asked once for many types).
static func _word_in(every: Array, type: String) -> String:
	var best := ""
	for e: Dictionary in every:
		if e["type"] != type:
			continue
		if e["lang"] == I18n.language:
			return str(e["word"])
		if best.is_empty() or e["lang"] == "en":
			best = str(e["word"])
	return best


## The slash menu after a bare "/": one row per type that can be linked now, as AppLinks.search() gives type rows
## (kind "type": choosing one writes "word:" and the menu goes on for that type). The world's switched-on wiki templates in
## category order, the app things (scenes), then the compendium types that have entries (monsters: or creatures of the
## bestiary). Each in the word of the app language; a type without a word, or a word shown already, is left out.
static func type_rows(wid: String) -> Array:
	var types: Array = []
	var tpls := {}                                # template key -> template (read once: icon and label)
	if not wid.is_empty():
		for c: Dictionary in WikiTpl.categories(wid):
			for k: String in c["templates"]:
				if WikiTpl.is_on(wid, k):
					types.append(k)
					tpls[k] = WikiTpl.get_tpl(wid, k)
	types.append_array(APP_TYPES)
	var counts := Compendium.type_counts()
	for t: String in COMPENDIUM:
		if int(counts.get(t, 0)) > 0 or (t == "monster" and Library.count({"kind": "creature"}) > 0):
			types.append(t)
	var every := all(wid)
	var out: Array = []
	var seen := {}
	for t: String in types:
		var w := _word_in(every, t)
		if w.is_empty() or seen.has("t:" + t) or seen.has("w:" + w):
			continue
		seen["t:" + t] = true
		seen["w:" + w] = true
		var tpl: Dictionary = tpls.get(t, {})
		var icon := (str(tpl.get("icon", "")) if not str(tpl.get("icon", "")).is_empty() else "file-text") if not tpl.is_empty() else AppLinks._type_icon(wid, t)
		var label := I18n.t(str(tpl.get("label", t))) if not tpl.is_empty() else AppLinks._type_label(wid, t)
		out.append({"href": "", "title": w + ":", "kind": "type", "word": w, "type": t, "icon": icon, "sub": label, "md": "", "rank": out.size()})
	return out


## Words of a template that other types use as well: {word: [other types]} (for the template editor's warning).
static func clashes(wid: String, key: String) -> Dictionary:
	var mine: Array = []
	var every := all(wid)
	for e: Dictionary in every:
		if e["type"] == key and not mine.has(e["word"]):
			mine.append(e["word"])
	var out := {}
	for e: Dictionary in every:
		if e["type"] != key and mine.has(e["word"]):
			if not out.has(e["word"]):
				out[e["word"]] = []
			if not (out[e["word"]] as Array).has(e["type"]):
				(out[e["word"]] as Array).append(e["type"])
	return out


## The slash query split: "/npc:Hed" → {word: "npc", types: [...], rest: "Hed"}; no ":" → {word: "", types: [], rest: query}.
static func split_query(wid: String, query: String) -> Dictionary:
	var i := query.find(":")
	if i <= 0:
		return {"word": "", "types": [], "rest": query}
	var w := query.substr(0, i)
	var types := types_of(wid, w)
	if types.is_empty():
		return {"word": "", "types": [], "rest": query}
	return {"word": norm(w), "types": types, "rest": query.substr(i + 1)}
