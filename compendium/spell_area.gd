class_name SpellArea
extends RefCounted
## The area of a spell read out of its text (English and German, feet and metres): which template it puts on the map
## when it is dragged there. The rules data has no field for it.
##   SpellArea.of(entry) -> {shape: "circle" | "cone" | "cube" | "line", feet, own}    {} = no area in the text
## own: it starts at the caster ("Self (30-foot cone)", cones and lines always).

const SHAPES := {
	"circle": "radius|sphere|cylinder|emanation|kugel|sphäre|zylinder",
	"cone": "cone|kegels?",
	"cube": "cube|square|würfels?|quadrats?",
	"line": "line(?! of)|linie",
}
const REACH := 70                        # letters between a shape and its length

static var _word: RegEx
static var _length: RegEx


static func of(entry: Dictionary) -> Dictionary:
	var d: Dictionary = entry.get("data", {}) if entry.get("data") is Dictionary else {}
	var reach := str(d.get("range", ""))
	for text: String in [str(d.get("area", "")), reach, str(entry.get("body", ""))]:
		var found := read(text)
		if not found.is_empty():
			var r := reach.to_lower()
			found["own"] = str(found["shape"]) in ["cone", "line"] or r.begins_with("self") or r.begins_with("selbst")
			return found
	return {}


## The first shape with a length near it (in the same sentence).
static func read(text: String) -> Dictionary:
	if _word == null:
		var parts := PackedStringArray()
		for s: String in SHAPES:
			parts.append("(?<%s>%s)" % [s, SHAPES[s]])
		_word = RegEx.create_from_string("(?<![a-zäöüß])(?:%s)(?![a-zäöüß])" % "|".join(parts))
		_length = RegEx.create_from_string("(\\d+(?:[.,]\\d+)?)[\\s\\-‑–]*(feet|foot|ft|fuß|metern?|meters|m)(?![a-zäöüß])")
	var low := text.to_lower()
	for w in _word.search_all(low):
		var shape := ""
		for s: String in SHAPES:
			if not w.get_string(s).is_empty():
				shape = s
		var best := 0.0
		var near := REACH + 1
		for m in _length.search_all(low, maxi(0, w.get_start() - REACH), mini(low.length(), w.get_end() + REACH)):
			var between := low.substr(m.get_end(), w.get_start() - m.get_end()) if m.get_end() <= w.get_start() \
				else low.substr(w.get_end(), m.get_start() - w.get_end())
			if between.contains(". ") or between.contains("\n"):
				continue
			var n := m.get_string(1).replace(",", ".").to_float()
			if m.get_string(2).begins_with("m"):
				n = n / 1.5 * 5.0
			var gap := between.length()
			if (shape == "line" and n > best) or (shape != "line" and gap < near):      # a line has a width too: the longer one
				best = n
				near = gap
		if best >= 1.0:
			return {"shape": shape, "feet": roundf(best)}
	return {}
