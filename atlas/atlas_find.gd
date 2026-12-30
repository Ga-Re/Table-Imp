class_name AtlasFind
extends RefCounted
## Search in the places of a map as people ask: "Wo gibt es Heiltränke?", "all taverns". Question words are left out, words are
## compared by their stem ("Tavernen" finds "Taverne", "Heiltränke" the "Heiltrank"), and what a place is and sells counts too.

const ASK := ["wo", "wer", "was", "gibt", "es", "bekommt", "bekomme", "man", "kann", "ich", "wir", "finde", "finden", "kaufen", "verkauft", "alle", "alles", "ein", "eine", "einen", "der", "die", "das", "den",
	"im", "in", "am", "und", "oder", "hier", "ist", "sind", "hat", "zeig", "zeige", "mir", "nach",   # i18n-ok
	"where", "who", "what", "is", "are", "the", "a", "an", "all", "can", "i", "we", "you", "buy", "find", "get", "sells", "sell", "any", "some", "there", "and", "or", "here", "show", "me", "of"]
const ENDINGS := ["innen", "ies", "en", "er", "es", "e", "n", "s"]

static var _texts: Dictionary = {}       # page id -> [its entry in the index of the notes (a new one after every change), folded goods]


## Lower case, without accents and punctuation.
static func fold(s: String) -> String:
	s = s.to_lower()
	for e: Array in [["ä", "a"], ["ö", "o"], ["ü", "u"], ["ß", "ss"], ["é", "e"], ["è", "e"], ["á", "a"], ["à", "a"], ["ô", "o"], ["ê", "e"], ["?", " "], ["!", " "], [",", " "], [".", " "], ["’", ""], ["'", ""]]:
		s = s.replace(e[0], e[1])
	return s


static func words(text: String) -> PackedStringArray:
	var all := fold(text).split(" ", false)
	var kept := PackedStringArray(Array(all).filter(func(w: String) -> bool: return not ASK.has(w)))
	var out := PackedStringArray()
	for w in kept if not kept.is_empty() else all:
		out.append(stem(w))
	return out


static func stem(w: String) -> String:
	for e: String in ENDINGS:
		if w.ends_with(e) and w.length() - e.length() >= 4:
			return w.substr(0, w.length() - e.length())
	return w


## The kind and the goods of a place, folded.
static func of_page(p: Dictionary) -> String:
	var n := AtlasTown.entry_of(p)
	if n.is_empty():
		return ""
	var id := str(n["id"])
	var old: Array = _texts.get(id, [])
	if old.is_empty() or not is_same(old[0], n):
		n = AtlasTown.page_of(p)             # the goods are in its text
		if n.is_empty():
			return ""
		old = [Notes.entry(id), fold(" ".join(PackedStringArray(AtlasShop.rows(n).map(func(r: Dictionary) -> String: return str(r["item"])))))]
		_texts[id] = old
	var k := AtlasTown.kind(str(Wiki.field(n, "category")))
	return " %s %s" % [fold(I18n.t(str(k[1]))) if not k.is_empty() else "", old[1]]


## "Healing potion – 50 gp": what was looked for among the goods of a place, at the prices there (at most three).
static func wares(cid: String, p: Dictionary, text: String) -> PackedStringArray:
	var out := PackedStringArray()
	var looked := words(text)
	if looked.is_empty() or not Array(looked).any(func(w: String) -> bool: return w.length() > 2 and of_page(p).contains(w)):
		return out
	var pid := str(p.get("page_id", ""))
	for r: Dictionary in AtlasShop.rows(AtlasTown.page_of(p)):
		var item := fold(str(r["item"]))
		if Array(looked).any(func(w: String) -> bool: return w.length() > 2 and item.contains(w)):
			var cp := AtlasShop.cost(cid, pid, r)
			out.append("%s – %s" % [r["item"], AtlasShop.price_text(cid, pid, cp) if cp >= 0.0 else str(r["price"])])
			if out.size() == 3:
				break
	return out
