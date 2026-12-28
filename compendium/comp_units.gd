class_name CompUnits
extends RefCounted
## Distances of compendium sources written in metres (manifest "distance_unit": "m", e.g. the German SRD 5.2.1
## package): shown in the campaign's unit at display time. 1.5 m = 5 ft (nearest 5 ft); with a campaign the feet
## go through CampaignUnits.text(cid, cells, "<n> ft", "sheet") (no own unit = "<n> ft"); no campaign = feet.
## Compendium.get_entry() converts the text fields of such entries already (convert_entry); call
## convert_distances() only for texts that did not come out of get_entry() \u2013 a converted text must not be
## converted twice (an own unit may itself be written in metres).
## Everything here is static and headless-safe.

## Pass as campaign id for plain feet (anything that is stored: library creatures, docs for tokens).
const NO_CAMPAIGN := "-"
## SRD conversion: 1.5 m = 5 ft.
const M_PER_5FT := 1.5
## Manifest values of "distance_unit" that mean metres.
const METRE_UNITS := ["m", "metre", "metres", "meter", "meters"]
## German number words used for distances in the SRD texts ("im Abstand von bis zu neun Metern").
const NUMBER_WORDS := {  # i18n-ok
	"zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9, "zehn": 10,  # i18n-ok
	"zwölf": 12, "fünfzehn": 15, "achtzehn": 18, "zwanzig": 20, "dreißig": 30, "sechzig": 60,  # i18n-ok
}
const _LETTERS := "A-Za-zÄÖÜäöüßÀ-ÿ"  # i18n-ok

static var _dist_re: RegEx
static var _feet_re: RegEx
static var _word_re: RegEx
static var _range_re: RegEx
static var _times_re: RegEx


## True when a source manifest (or Compendium.get_source() info) writes its distances in metres.
static func applies(source: Dictionary) -> bool:
	return METRE_UNITS.has(str(source.get("distance_unit", "")).strip_edges().to_lower())


## The campaign whose units apply: the running scene's, else the one selected in the app, else "".
static func current_campaign() -> String:
	if Play.is_running():
		var c := Play.active_campaign()
		if not c.is_empty():
			return str(c["id"])
	var sel: Variant = App.get_setting("campaigns_selection", {})
	var cid := str((sel as Dictionary).get("campaign_id", "")) if sel is Dictionary else ""
	return cid if not cid.is_empty() and not Campaigns.get_campaign(cid).is_empty() else ""


## Changes when the texts of the compendium show lengths differently.
static func signature() -> String:
	var c := current_campaign()
	return "%s|%s|%s" % [c, _unit_text(c, 15), Measures.convert_text("10 lb, 2 gallons, 2 kg", c)]


## Metres in a German text → feet: "9 m", "9 Meter(n)", "1,5 m", "9-m-Radius", "9 bis 18 m", "neun Metern",
## weapon ranges "Reichweite 6/18" (metres without a unit) and "das 1,5-Fache … in Metern".
## cid: "" = current_campaign(), NO_CAMPAIGN = plain feet, else that campaign's unit. A compound becomes
## "30-ft-Radius" or, with an own unit, "Radius (3 goblins (30 ft))". Only a plain "m" (not "km", "mm", "3 mal")
## and the word Meter count; kilometres and other numbers stay.
static func convert_distances(text: String, cid: String = "") -> String:
	if text.is_empty() or not (text.contains("m") or text.contains("M") or text.contains("Reichweite")):
		return text
	var c := current_campaign() if cid.is_empty() else ("" if cid == NO_CAMPAIGN else cid)
	_compile()
	var out := _convert_ranges(text, c)      # first: "Reichweite 24/96 m" is one range, not "96 m"
	out = _convert_numbers(out, c)
	out = _convert_words(out, c)
	return out if _unit_text(c, 5).ends_with(" m") else _times_re.sub(out, "5-$1$2in ft", true)


## A copy of a normalized entry with every text field converted (see convert_distances): body_md, data.facts values,
## data.traits / data.actions / data.effects desc, data.languages, data.senses_text, data.speed_text,
## data.kind_line, data.properties, data.range, data.casting_time, data.higher_level and the species' data.speed / data.size. Numbers in data stay feet.
static func convert_entry(entry: Dictionary, cid: String = "", from_feet: bool = false) -> Dictionary:
	var c := current_campaign() if cid.is_empty() else cid
	if c.is_empty():
		c = NO_CAMPAIGN
	var weighs := c != NO_CAMPAIGN and (Measures.changes(c, "weight") or Measures.changes(c, "volume"))
	if from_feet and not weighs and not CampaignUnits.changes(c if c != NO_CAMPAIGN else ""):
		return entry
	var lengths := convert_feet if from_feet else convert_distances
	var conv := lengths if not weighs else func(t: String, at: String) -> String: return Measures.convert_text(lengths.call(t, at), at)
	var out := entry.duplicate(true)
	if out.get("body_md") is String:
		out["body_md"] = conv.call(str(out["body_md"]), c)
	var d: Dictionary = out["data"] if out.get("data") is Dictionary else {}
	for k: String in ["languages", "senses_text", "speed_text", "kind_line", "properties", "range", "casting_time", "higher_level"]:
		if d.get(k) is String:
			d[k] = conv.call(str(d[k]), c)
	if str(out.get("type", "")) == "species":
		for k: String in ["speed", "size", "traits"]:
			if d.get(k) is String:
				d[k] = conv.call(str(d[k]), c)
	if d.get("facts") is Array:
		for f: Variant in d["facts"]:
			if f is Array and (f as Array).size() >= 2 and f[1] is String:
				f[1] = conv.call(str(f[1]), c)
	for k: String in ["traits", "actions", "effects"]:
		if d.get(k) is Array:
			for a: Variant in d[k]:
				if a is Dictionary and (a as Dictionary).get("desc") is String:
					a["desc"] = conv.call(str(a["desc"]), c)
	return out

# ================================================================ internals

static func _compile() -> void:
	if _dist_re != null:
		return
	var num := "(\\d{1,3}(?:\\.\\d{3})+(?!\\d)|\\d+(?:[.,]\\d{1,2})?)"
	var l := _LETTERS
	_dist_re = RegEx.create_from_string(
		"(?<![" + l + "0-9.,/])" + num
		+ "(?:([ \u00a0\u202f]?(?:-|\u2013|bis)[ \u00a0\u202f]?)" + num + ")?"
		+ "(?:[ \u00a0\u202f]?|-)(?:m|Metern|Meters|Meter)"
		+ "(?:-([" + l + "]+)|(?![" + l + "0-9\u00b2\u00b3]))"
		+ "(?![ \u00a0]?\\(\\d[\\d.,]* ft\\))")       # "3 m (10 ft)": an own unit in metres, converted already
	_word_re = RegEx.create_from_string("(?<![" + l + "])((?i:" + "|".join(PackedStringArray(NUMBER_WORDS.keys()))
		+ "))[ \u00a0\u202f](?:Metern|Meters|Meter)(?![" + l + "])")
	# weapon ranges: "Reichweite 6/18" (metres, no unit) or "Reichweite 6/18 m"
	_range_re = RegEx.create_from_string("(Reichweite[ \u00a0])(\\d+(?:,\\d+)?)/(\\d+(?:,\\d+)?)(?!\\d|,\\d|/|[ \u00a0]?ft)"
		+ "(?:[ \u00a0]?(?:m|Metern|Meter)(?![" + l + "0-9]))?")
	# "das 1,5-Fache deines Intelligenzmodifikators in Metern" → "das 5-Fache … in ft"
	_times_re = RegEx.create_from_string("1,5-(Fache[n]?)([^.\\n]{0,80}?)in Metern")


static func _convert_numbers(text: String, c: String) -> String:
	var out := ""
	var pos := 0
	for m in _dist_re.search_all(text):
		out += text.substr(pos, m.get_start() - pos)
		pos = m.get_end()
		var lo := _feet(m.get_string(1))
		var own := _unit_text(c, lo)
		var word := m.get_string(4)
		if m.get_string(3).is_empty():
			if word.is_empty():
				out += own
			elif not own.contains("("):
				out += "%s-%s" % [own.replace(" ", "-"), word]
			else:
				out += "%s (%s)" % [word, own]
			continue
		var hi := _feet(m.get_string(3))
		var sep := m.get_string(2)
		var txt := _range(own, sep, _unit_text(c, hi))
		out += txt + ("-" + word if not word.is_empty() else "")
	return out + text.substr(pos)


static func _convert_ranges(text: String, c: String) -> String:
	if not text.contains("Reichweite"):
		return text
	var out := ""
	var pos := 0
	for m in _range_re.search_all(text):
		out += text.substr(pos, m.get_start() - pos)
		pos = m.get_end()
		var lo := _feet(m.get_string(2))
		var hi := _feet(m.get_string(3))
		var own := _unit_text(c, lo)
		out += m.get_string(1) + _range(own, "/", _unit_text(c, hi))
	return out + text.substr(pos)


static func _convert_words(text: String, c: String) -> String:
	var out := ""
	var pos := 0
	for m in _word_re.search_all(text):
		out += text.substr(pos, m.get_start() - pos)
		pos = m.get_end()
		var ft := roundi(float(NUMBER_WORDS.get(m.get_string(1).to_lower(), 0)) / M_PER_5FT) * 5
		out += _unit_text(c, maxi(5, ft))
	return out + text.substr(pos)


static func _feet(num: String) -> int:
	var s := num
	if s.contains(".") and s.length() - s.rfind(".") == 4:
		s = s.replace(".", "")                  # 1.500 = thousands
	var metres := s.replace(",", ".").to_float()
	var ft := roundi(metres / M_PER_5FT) * 5
	return 5 if ft == 0 and metres > 0.0 else ft


## "9 m", "36 m" -> "9/36 m"; with an own unit or two units both are written out.
static func _range(a: String, sep: String, b: String) -> String:
	for unit: String in [" ft", " m"]:
		if a.ends_with(unit) and b.ends_with(unit):
			return a.trim_suffix(unit) + sep + b
	return a + sep + b


## The same for texts written in feet ("30 feet", "a 15-foot cone", "range 30/120 ft."), only when the campaign shows
## lengths differently (CampaignUnits.changes).
static func convert_feet(text: String, cid: String = "") -> String:
	var c := current_campaign() if cid.is_empty() else cid
	if text.is_empty() or c.is_empty() or c == NO_CAMPAIGN or not CampaignUnits.changes(c):
		return text
	if _feet_re == null:
		_feet_re = RegEx.create_from_string("(?<![\\w.,/])(\\d{1,3}(?:[.,]\\d{3})+|\\d+)(?:([ \u00a0]?(?:/|-|\u2013|to|or|bis|oder)[ \u00a0]?)(\\d{1,3}(?:[.,]\\d{3})+|\\d+))?"
			+ "[ \u00a0-]?(?:feet|foot|ft\\.?|Fuß)(?![A-Za-zß])(?:-([" + _LETTERS + "]+))?(?![ \u00a0]?\\([\\d.,]+ m\\))")
	var out := ""
	var pos := 0
	for m in _feet_re.search_all(text):
		out += text.substr(pos, m.get_start() - pos)
		pos = m.get_end()
		var own := _unit_text(c, int(m.get_string(1).replace(",", "").replace(".", "")))
		if not m.get_string(3).is_empty():
			own = _range(own, m.get_string(2), _unit_text(c, int(m.get_string(3).replace(",", "").replace(".", ""))))
		var word := m.get_string(4)
		out += own if word.is_empty() else ("%s-%s" % [own.replace(" ", "-"), word] if not own.contains("(") else "%s %s" % [own, word])
	return out + text.substr(pos)


static func _unit_text(c: String, ft: int) -> String:
	var plain := "%d ft" % ft
	if c.is_empty() or c == NO_CAMPAIGN:
		return plain
	return CampaignUnits.text(c, ft / 5.0, plain, "sheet")
