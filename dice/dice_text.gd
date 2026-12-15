class_name DiceText
extends RefCounted
## Finds rollable values in stat-block text and turns them into clickable BBCode links.
## Pure static, headless-safe.
##
## Recognised (English SRD 5.1 / 5.2 wording + the common German wording):
##   attack   "+5 to hit", "Melee Attack Roll: +4", "Angriffswurf: +4", "+4 zum Treffen"
##   damage   "7 (1d8 + 3) piercing", "Hit: 5 (1W6 + 2) Hiebschaden", bare "2d6" / "1d10 + 2"
##   save     "DC 13 Dexterity saving throw", "Dexterity Saving Throw: DC 13", "SG 13", "DC 13 Dex save", "spell save DC 13"
##            (no ability: the GM picks it), German "Rettungswurf auf Geschicklichkeit: SG 13", "GES-Rettungswurf SG 13"
##   check    "DC 12 Wisdom (Perception) check", "SG 12 Weisheitswurf (Wahrnehmung)" → k "check" with dc (no save bonus)
##   recharge "Recharge 5–6", "Recharge 6", "Aufladung 5–6"
##   checks   fact lines "Dex +4, Wis +2" / "Perception +4, Stealth +6" (link_bonuses)
## dicegap-fix (wave 8) widened the patterns: several dice in one average ("13 (2d8 + 1d6 + 2) fire"), en-dash minus
## ("–1 to hit"), ability abbreviations near a DC. Free text of other publishers can still word things differently: such
## values stay plain text and can be typed into the tray (⌘⇧D) — every formula the links produce can be typed there too.
##
## A link's meta is "dice:" + uri-encoded JSON payload {k, b, f, dc, ab, min, l, w, d}:
##   k = "attack" | "damage" | "save" | "recharge" | "check" | "init"; b = bonus; f = formula;
##   dc / ab = save DC + ability; min = recharge minimum; l = label (action name); w = creature; d = damage formulas
##   (attack: its hit damage; save (wave 8): the damage of a failed save); h = save: half damage on a success.
## DiceTray.handle_meta(meta) rolls it.

const PREFIX := "dice:"
const ABILITY_WORDS := {
	"strength": "str", "dexterity": "dex", "constitution": "con", "intelligence": "int", "wisdom": "wis", "charisma": "cha",
	"stärke": "str", "geschicklichkeit": "dex", "konstitution": "con", "intelligenz": "int", "weisheit": "wis",
}
## Abbreviations near a DC (whole words only: "Dex save", "DC 13 GES", "KON-Rettungswurf"). # i18n-ok
const ABILITY_ABBR := {"str": "str", "dex": "dex", "con": "con", "int": "int", "wis": "wis", "cha": "cha",
	"stä": "str", "ges": "dex", "kon": "con", "wei": "wis"}   # i18n-ok
const ABILITY_NAMES := {"str": "Strength", "dex": "Dexterity", "con": "Constitution", "int": "Intelligence", "wis": "Wisdom", "cha": "Charisma"}
const DAMAGE_TYPES := ["acid", "bludgeoning", "cold", "fire", "force", "lightning", "necrotic", "piercing", "poison",
	"psychic", "radiant", "slashing", "thunder",
	"säure", "wucht", "kälte", "feuer", "energie", "kraft", "blitz", "nekrotisch", "stich", "gift", "psychisch",
	"gleißend", "hieb", "schall", "donner"]

static var _rx: Dictionary = {}


static func _re(key: String, pattern: String) -> RegEx:
	if not _rx.has(key):
		_rx[key] = RegEx.create_from_string(pattern)
	return _rx[key]


## "1W6 + 2" → "1d6+2"
static func clean_formula(f: String) -> String:
	var s := f.replace(" ", "").replace("−", "-").replace("–", "-")
	return _re("w", "(?i)(\\d*)w(\\d)").sub(s, "$1d$2", true)


static func _bonus(s: String) -> int:
	var t := s.replace(" ", "").replace("−", "-").replace("–", "-")
	return int(t.trim_prefix("+"))

# ================================================================ finding

## All rollable spans in plain text → [{start, end, payload}] sorted by start, non-overlapping.
## action = name of the action / trait (label), who = creature name.
static func find_rolls(text: String, action: String = "", who: String = "") -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	action = action_label(action)
	# damage with an average: "7 (1d8 + 3) piercing"
	# dicegap-fix: further dice groups inside the average's parentheses too ("13 (2d8 + 1d6 + 2) fire")
	var dmg_rx := _re("dmg", "(\\d+)\\s*\\(\\s*(\\d*[dDwW]\\d+(?:\\s*[+\\-−–]\\s*(?:\\d*[dDwW])?\\d+)*)\\s*\\)(?:\\s+([A-Za-zÄÖÜäöüß]+)(\\s+(?:damage|Schaden))?)?")   # i18n-ok
	var damages: Array[Dictionary] = []
	for m in dmg_rx.search_all(text):
		var f := clean_formula(m.get_string(2))
		var typ := _damage_type(m.get_string(3), m.get_string(4))
		var end := m.get_end(2) + text.substr(m.get_end(2)).find(")") + 1
		var p := {"k": "damage", "f": f, "l": action, "w": who}
		if not typ.is_empty():
			p["t"] = typ
		damages.append({"start": m.get_start(), "end": end, "payload": p, "f": f + ("[%s]" % typ if not typ.is_empty() else "")})
	found.append_array(damages)
	# attack bonus. Its damage buttons take only the hit damage: collecting stops at the next attack or at
	# the first saving-throw part ("DC 11 Constitution saving throw, taking 10 (3d6) poison damage on a
	# failed save" — that damage needs a failed save and is never doubled by a critical hit).
	var attacks: Array[RegExMatch] = []
	for pat: String in ["(?i)([+\\-−–]\\s?\\d+)\\s+to hit", "(?i)attack(?: roll)?:\\s*([+\\-−–]\\s?\\d+)", "(?i)angriffswurf:\\s*([+\\-−–]\\s?\\d+)", "(?i)([+\\-−–]\\s?\\d+)\\s+(?:auf|zum) treffe"]:   # i18n-ok
		attacks.append_array(_re(pat, pat).search_all(text))
	# dicegap (wave 8): a grapple's "escape DC 13" / German "Entkommen SG 13" is no save part — hit damage after it
	# ("… (escape DC 13) … plus 5 (1d10) …") still belongs to the attack
	var save_rx := _re("save_part", "(?<!(?i:escape) )(?<!(?i:entkommen) )\\b(?:DC|SG)\\s*\\d|(?i:saving throw|rettungswurf|failure:|fehlschlag:)")   # i18n-ok
	for m in attacks:
		var from := m.get_start(1)
		var stop := text.length()
		var sm := save_rx.search(text, m.get_end(1))
		if sm != null:
			stop = sm.get_start()
		for other in attacks:
			if other.get_start(1) > from:
				stop = mini(stop, other.get_start(1))
		var dl: Array = []
		for d: Dictionary in damages:
			if int(d["start"]) > from and int(d["start"]) < stop:
				dl.append(d["f"])
		_add(found, m.get_start(1), m.get_end(1), {"k": "attack", "b": _bonus(m.get_string(1)), "l": action, "w": who, "d": dl})
	# save DC — not "DC 5 plus the damage taken" (SRD Zombie): that DC is not a fixed number
	var dcs := _re("dc", "\\b(?:DC|SG)\\s*(\\d+)(?!\\d)(?!\\s*(?:plus\\b|\\+))").search_all(text)
	var half_rx := _re("half", "(?i)half as much|half (?:the )?damage|success:\\s*half|halb so viel|halben schaden|hälfte des schadens|erfolg:\\s*halb")   # i18n-ok
	for di in dcs.size():
		var m: RegExMatch = dcs[di]
		var p := {"k": "save", "dc": int(m.get_string(1)), "l": action, "w": who}
		var ab := _ability_near(text, m.get_start(), m.get_end())
		# dicegap-fix: "spell save DC 13" names no ability (the spell does — the GM picks it in the save picker);
		# "DC 12 Wisdom (Perception) check" is an ability check, not a save (no save bonus applies)
		if _re("spell_dc", "(?i)(?:spell save|zauberrettungswurf[- ]?)\\s*$").search(text.substr(maxi(0, m.get_start() - 24), mini(24, m.get_start()))) != null:   # i18n-ok
			ab = ""
		elif _is_check_dc(text, m.get_start(), m.get_end()):
			p["k"] = "check"
		if not ab.is_empty():
			p["ab"] = ab
		# dicegap (wave 8): the damage a failed save deals (d) and whether a success halves it (h) — up to the next
		# DC or attack, so the save picker can apply it to every target
		var stop := text.length() if di + 1 >= dcs.size() else (dcs[di + 1] as RegExMatch).get_start()
		for a in attacks:
			if a.get_start(1) > m.get_end():
				stop = mini(stop, a.get_start(1))
		var sd: Array = []
		for d: Dictionary in damages:
			if int(d["start"]) > m.get_end() and int(d["start"]) < stop:
				sd.append(d["f"])
		if not sd.is_empty() and p["k"] == "save":
			p["d"] = sd
			p["h"] = half_rx.search(text.substr(m.get_end(), stop - m.get_end())) != null
		_add(found, m.get_start(), m.get_end(), p)
	# recharge
	for m in _re("rch", "(?i)(?:recharge|aufladung)\\s*(\\d)(?:\\s*[–\\-−]\\s*(\\d))?").search_all(text):
		_add(found, m.get_start(), m.get_end(), {"k": "recharge", "min": int(m.get_string(1)), "l": action, "w": who})
	# bare dice ("regains 2d8 Hit Points"). Not rules terms: SRD 5.2 "D20 Test(s)", "D20 Rolls",
	# German "W20-Probe" / "W20-Wurf" — a capital D without a count is the rules term, never a roll.
	var bare_rx := _re("bare", "(?<![\\w(])(\\d*[dDwW]\\d+(?:\\s*[+\\-−]\\s*\\d+)?)(?![\\w)])")
	var term_rx := _re("bare_term", "(?i)^\\s*-?\\s*(?:tests?|rolls?|würfe|wurf|proben?)\\b")   # i18n-ok
	for m in bare_rx.search_all(text):
		var f := m.get_string(1)
		if f.begins_with("D"):
			continue
		if term_rx.search(text.substr(m.get_end(1), 16)) != null:
			continue
		_add(found, m.get_start(1), m.get_end(1), {"k": "damage", "f": clean_formula(f), "l": action, "w": who})
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["start"]) < int(b["start"]))
	for d: Dictionary in found:
		d.erase("f")
	return found


## Action name without "(Recharge 5–6)" / "(3/Day)" parts and the trailing period.
static func action_label(name: String) -> String:
	return _re("paren", "\\s*\\([^)]*\\)").sub(name, "", true).strip_edges().trim_suffix(".").strip_edges()


static func _add(found: Array[Dictionary], start: int, end: int, payload: Dictionary) -> void:
	for d: Dictionary in found:
		if start < int(d["end"]) and end > int(d["start"]):
			return
	found.append({"start": start, "end": end, "payload": payload})


static func _damage_type(word: String, damage_word: String) -> String:
	var w := word.strip_edges()
	if w.is_empty():
		return ""
	var low := w.to_lower()
	if low.ends_with("schaden") and low.length() > 7:
		return w.substr(0, w.length() - 7)
	if not damage_word.strip_edges().is_empty() or low in DAMAGE_TYPES:
		return w
	return ""


## Ability key named within ±48 characters of a DC (nearest wins), "" if none. Full names match inside German
## compounds ("Geschicklichkeitsrettungswurf"); abbreviations only as whole words ("Dex save", "GES-Rettungswurf").
static func _ability_near(text: String, start: int, end: int) -> String:
	var from := maxi(0, start - 48)
	var win := text.substr(from, end + 48 - from).to_lower()
	var best := ""
	var best_d := 1 << 30
	for word: String in ABILITY_WORDS:
		var at := win.find(word)
		while at >= 0:
			var pos := from + at
			var d := absi(pos - start) if pos < start else absi(pos - end)
			if d < best_d:
				best_d = d
				best = ABILITY_WORDS[word]
			at = win.find(word, at + 1)
	for m in _re("abbr", "(?<![a-zäöüß])(str|dex|con|int|wis|cha|stä|ges|kon|wei)\\.?(?![a-zäöüß])").search_all(win):   # i18n-ok
		var pos := from + m.get_start(1)
		var d := absi(pos - start) if pos < start else absi(pos - end)
		if d < best_d:
			best_d = d
			best = str(ABILITY_ABBR[m.get_string(1)])
	return best


## "DC 12 Wisdom (Perception) check", "SG 12 Weisheitsprobe", "eine Weisheitsprobe (Wahrnehmung) gegen SG 12": the clause
## around a DC names a check, not a save. The keyword nearest to the DC wins — after it first ("DC 13 Strength (Athletics)
## check or a DC 13 Dexterity saving throw" → check, then save), then before it.
static func _is_check_dc(text: String, start: int, end: int) -> bool:
	var kw := _re("dc_kind", "(?i)(sav|rettung)|(\\bcheck\\b|probe\\b|\\bescape\\b|entkommen|(?:stärke|geschicklichkeits|konstitutions|intelligenz|weisheits|charisma)wurf)")   # i18n-ok
	var after := _clause(text.substr(end, 56), true)
	var m := kw.search(after)
	if m != null:
		return m.get_string(2) != ""
	var before := _clause(text.substr(maxi(0, start - 56), mini(56, start)), false)
	var last: RegExMatch = null
	for x in kw.search_all(before):
		last = x
	return last != null and last.get_string(2) != ""


## The part of a text window that belongs to the DC's clause: up to the first (forward) / after the last (backward)
## sentence or clause mark.
static func _clause(win: String, forward: bool) -> String:
	var cut := -1
	for c: String in [".", ";", ":", ",", "!", "?"]:
		var at := win.find(c) if forward else win.rfind(c)
		if at >= 0 and (cut < 0 or (at < cut if forward else at > cut)):
			cut = at
	if cut < 0:
		return win
	return win.substr(0, cut) if forward else win.substr(cut + 1)


# ================================================================ BBCode

static func meta_for(payload: Dictionary) -> String:
	return PREFIX + JSON.stringify(payload).uri_encode()


## Payload of a link meta ({} if it is not a dice link).
static func payload(meta: Variant) -> Dictionary:
	var s := str(meta)
	if not s.begins_with(PREFIX):
		return {}
	var v: Variant = JSON.parse_string(s.substr(PREFIX.length()).uri_decode())
	return v if v is Dictionary else {}


static func _open(payload_d: Dictionary) -> String:
	return "[url=%s][color=#%s]" % [meta_for(payload_d), AppTheme.ACCENT.to_html(false)]


const _CLOSE := "[/color][/url]"


## Wrap every rollable span of a BBCode fragment in a dice link. Spans that would cross a tag are
## left alone (keeps the markup well-formed). action = action / trait name, who = creature name.
static func linkify(bb: String, action: String = "", who: String = "") -> String:
	if bb.is_empty():
		return bb
	# plain text + map plain index → bb index, and segment id (text between two tags)
	var plain := ""
	var idx := PackedInt32Array()
	var seg := PackedInt32Array()
	var s := 0
	var i := 0
	var n := bb.length()
	while i < n:
		if bb[i] == "[":
			var close := bb.find("]", i)
			if close > i:
				var tag := bb.substr(i, close - i + 1)
				if tag == "[lb]" or tag == "[rb]":
					plain += "[" if tag == "[lb]" else "]"
					idx.append(i)
					seg.append(-1)            # never part of a link
				s += 1
				i = close + 1
				continue
		plain += bb[i]
		idx.append(i)
		seg.append(s)
		i += 1
	var rolls := find_rolls(plain, action, who)
	if rolls.is_empty():
		return bb
	var out := ""
	var at := 0
	for r: Dictionary in rolls:
		var a := int(r["start"])
		var b := int(r["end"]) - 1
		if a < 0 or b >= idx.size() or b < a:
			continue
		if seg[a] < 0 or seg[a] != seg[b]:
			continue
		var ok := true
		for k in range(a, b + 1):
			if seg[k] != seg[a]:
				ok = false
				break
		if not ok:
			continue
		out += bb.substr(at, idx[a] - at) + _open(r["payload"]) + bb.substr(idx[a], idx[b] + 1 - idx[a]) + _CLOSE
		at = idx[b] + 1
	return out + bb.substr(at)


## Fact line "Saving throws  Dex +4, Wis +2" (label in tags, values after): each "Name +N" becomes
## a check link (payload k "check"; kind "save" labels it "Dex save").
static func link_bonuses(line: String, kind: String = "check", who: String = "") -> String:
	var cut := line.find("[/color]")
	var head := line.substr(0, cut + 8) if cut >= 0 else ""
	var rest := line.substr(head.length())
	var parts := rest.split(",")
	var out := PackedStringArray()
	var rx := _re("bon", "^(\\s*)(.*?\\S)\\s+([+\\-−]\\s?\\d+)(\\s*)$")
	for p in parts:
		var m := rx.search(p)
		if m == null or m.get_string(2).contains("["):
			out.append(p)
			continue
		var name := m.get_string(2)
		var payload_d := {"k": "check", "b": _bonus(m.get_string(3)), "l": (I18n.t("%s save") % name) if kind == "save" else name, "w": who}
		out.append(m.get_string(1) + _open(payload_d) + name + " " + m.get_string(3) + _CLOSE + m.get_string(4))
	return head + ",".join(out)


## Make a stat-block table cell ("[cell …][center]…[/center][/cell]") one roll link.
static func link_cell(cell: String, payload_d: Dictionary) -> String:
	var a := cell.find("[center]")
	var b := cell.rfind("[/center]")
	if a < 0 or b < a:
		return cell
	a += 8
	return cell.substr(0, a) + "[url=%s]" % meta_for(payload_d) + cell.substr(a, b - a) + "[/url]" + cell.substr(b)


## Wrap a whole BBCode fragment (e.g. a stat-block tile's content) in one link.
static func wrap(bb: String, payload_d: Dictionary) -> String:
	return "[url=%s]%s[/url]" % [meta_for(payload_d), bb]


## Readable short label of a payload ("Scimitar · attack", "DC 13 Dexterity save").
static func describe(p: Dictionary) -> String:
	var l := str(p.get("l", ""))
	match str(p.get("k", "")):
		"attack":
			return (I18n.t("%s · attack") % l) if not l.is_empty() else I18n.t("Attack roll")
		"damage":
			var t := str(p.get("t", ""))
			var base := (I18n.t("%s · damage") % l) if not l.is_empty() else I18n.t("Damage")
			return base + ((" (%s)" % t) if not t.is_empty() else "")
		"save":
			var ab := str(p.get("ab", ""))
			var what := I18n.t("%s save") % I18n.t(str(ABILITY_NAMES[ab])) if ABILITY_NAMES.has(ab) else I18n.t("Saving throw")
			return "%s %d · %s" % [I18n.t("DC"), int(p.get("dc", 10)), what]
		"recharge":
			var mn := int(p.get("min", 6))
			var r := ("%d–6" % mn) if mn < 6 else "6"
			return (I18n.t("%s · recharge %s") % [l, r]) if not l.is_empty() else I18n.t("Recharge %s") % r
		"check":
			var ab := str(p.get("ab", ""))
			if p.has("dc"):
				var what := (I18n.t("%s check") % I18n.t(str(ABILITY_NAMES[ab]))) if ABILITY_NAMES.has(ab) else I18n.t("Ability check")
				return "%s %d · %s" % [I18n.t("DC"), int(p["dc"]), what]
			if l.is_empty() and ABILITY_NAMES.has(ab):
				return I18n.t("%s check") % I18n.t(str(ABILITY_NAMES[ab]))
			return l
		"init":
			return I18n.t("Initiative")
	return l
