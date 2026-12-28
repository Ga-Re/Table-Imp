class_name Measures
extends RefCounted
## Weights and volumes as a world shows them, and the converter. World settings "measures" (WorldPrefs):
##   {weight: {base "" = as the source says | the rules' unit | the metric one, on, size (an own unit in lb / gal), one, many, gm, players}, volume: {…}}
## gm / players: one of MODES. Lengths: CampaignUnits, distances on world maps: WorldPrefs "travel", temperature: the calendar.
## 1 lb = 0.5 kg and 1 pint = 0.5 l as in the metric rules texts. Stored numbers always stay lb.

const KINDS := {
	"weight": {"title": "Weight", "rules": "lb", "metric": "kg", "per": 0.5, "names": ["Pounds", "Kilograms"], "sample": 10.0, "example": ["Stone", "Stones##weight", 14.0]},
	"volume": {"title": "Volume##measure", "rules": "gal", "metric": "l", "per": 4.0, "names": ["Gallons", "Litres"], "sample": 2.0, "example": ["Barrel", "Barrels", 40.0]},
}
const MODES := ["original", "other", "two", "own", "both", "all"]
## Words of the texts -> [kind, how many lb / gal]. Longer words first.
const WORDS := [["pounds", "weight", 1.0], ["pound", "weight", 1.0], ["lbs", "weight", 1.0], ["lb", "weight", 1.0], ["Pfund", "weight", 1.0],  # i18n-ok
	["kilograms", "weight", 2.0], ["kilogram", "weight", 2.0], ["Kilogramm", "weight", 2.0], ["kg", "weight", 2.0],  # i18n-ok
	["gallons", "volume", 1.0], ["gallon", "volume", 1.0], ["Gallonen", "volume", 1.0], ["Gallone", "volume", 1.0],  # i18n-ok
	["quarts", "volume", 0.25], ["quart", "volume", 0.25], ["pints", "volume", 0.125], ["pint", "volume", 0.125],
	["litres", "volume", 0.25], ["liters", "volume", 0.25], ["Litern", "volume", 0.25], ["Liter", "volume", 0.25], ["liter", "volume", 0.25], ["litre", "volume", 0.25]]  # i18n-ok
const METRIC := ["kilograms", "kilogram", "kilogramm", "kg", "litres", "liters", "litern", "liter", "litre"]

static var _re: RegEx
static var _known: Dictionary = {}


static func defaults() -> Dictionary:
	var one := {"base": "", "on": false, "size": 1.0, "one": "", "many": "", "gm": "original", "players": "original"}
	return {"weight": one.duplicate(), "volume": one.duplicate()}


static func of(cid: String, kind: String) -> Dictionary:
	var s: Variant = WorldPrefs.of(cid, "measures").get(kind)
	return Model.fill(s if s is Dictionary else {}, defaults()[kind])


static func has_own(m: Dictionary) -> bool:
	return bool(m["on"]) and not str(m["many"]).strip_edges().is_empty() and Store.f(m["size"]) > 0.0


## Does the campaign show this differently from the source?
static func changes(cid: String, kind: String, players: bool = false) -> bool:
	if cid.is_empty() or cid == CompUnits.NO_CAMPAIGN:
		return false
	var m := of(cid, kind)
	return not str(m["base"]).is_empty() or _mode(m, players) != "original"


static func _mode(m: Dictionary, players: bool) -> String:
	var mode := str(m["players" if players else "gm"])
	if not has_own(m):
		mode = {"own": "original", "both": "original", "all": "two"}.get(mode, mode)
	return mode


## `value` in lb / gal; metric = the source writes kg / l.
static func text(cid: String, kind: String, value: float, metric: bool = false, players: bool = false) -> String:
	var m := of(cid, kind)
	return shown(m, kind, _mode(m, players), value, metric, str(CampaignUnits.of(cid).get("round", "")))


static func shown(m: Dictionary, kind: String, mode: String, value: float, metric: bool = false, rounding: String = "") -> String:
	var k: Dictionary = KINDS[kind]
	var first_metric: bool = metric if str(m["base"]).is_empty() else str(m["base"]) == str(k["metric"])
	var words := func(in_metric: bool) -> String:
		var v := value * float(k["per"]) if in_metric else value
		return "%s %s" % [CampaignUnits.decimal(v if in_metric == metric else CampaignUnits.rounded(v, rounding)), I18n.t(str(k["metric"] if in_metric else k["rules"]) + "##unit")]
	var usual: String = words.call(first_metric)
	if not has_own(m):
		mode = {"own": "original", "both": "original", "all": "two"}.get(mode, mode)
	match mode:
		"other":
			return words.call(not first_metric)
		"two":
			return "%s (%s)" % [usual, words.call(not first_metric)]
		"own":
			return own_text(m, value)
		"both":
			return "%s (%s)" % [own_text(m, value), usual]
		"all":
			return "%s (%s / %s)" % [own_text(m, value), usual, words.call(not first_metric)]
	return usual


static func own_text(m: Dictionary, value: float) -> String:
	var n := value / maxf(0.0001, Store.f(m["size"], 1.0))
	var one := str(m["one"]).strip_edges()
	return "%s %s" % [small(n), one if absf(n) <= 1.001 and n > 0.001 and not one.is_empty() else str(m["many"]).strip_edges()]


## An amount of an own unit; a tiny one keeps two digits ("0.07") instead of becoming 0.
static func small(n: float) -> String:
	return CampaignUnits.number(n) if n >= 0.2 or n <= 0.0 else CampaignUnits.decimal(maxf(0.01, n))


## Weights and volumes in a rules text ("10 pounds", "1,5 kg", "4 gallons").
static func convert_text(txt: String, cid: String, players: bool = false) -> String:
	var kinds := KINDS.keys().filter(func(k: String) -> bool: return changes(cid, k, players))
	if txt.is_empty() or kinds.is_empty():
		return txt
	if _re == null:
		for w: Array in WORDS:
			_known[str(w[0]).to_lower()] = w
		_re = RegEx.create_from_string("(?i)(?<![\\w.,/])(\\d{1,3}(?:[.,]\\d{3})+(?!\\d)|\\d+(?:[.,]\\d{1,2})?|[½¼¾]|\\d+[½¼¾])[ \u00a0-]?("
			+ "|".join(PackedStringArray(WORDS.map(func(w: Array) -> String: return str(w[0])))) + ")(?![A-Za-zÄÖÜäöüß])(\\.(?=\\s+[a-zäöü(,]|,|\\)))?")  # i18n-ok
	var out := ""
	var pos := 0
	for m in _re.search_all(txt):
		var w: Array = _known[m.get_string(2).to_lower()]
		if not kinds.has(str(w[1])):
			continue
		out += txt.substr(pos, m.get_start() - pos) + text(cid, str(w[1]), amount(m.get_string(1)) * float(w[2]), METRIC.has(m.get_string(2).to_lower()), players)
		pos = m.get_end()
	return out + txt.substr(pos)


## "1,500" -> 1500, "1,5" -> 1.5, "2½" -> 2.5
static func amount(t: String) -> float:
	for f: Array in [["½", 0.5], ["¼", 0.25], ["¾", 0.75]]:
		if t.ends_with(str(f[0])):
			return t.trim_suffix(str(f[0])).to_float() + float(f[1])
	var at := maxi(t.rfind("."), t.rfind(","))
	if at >= 0 and t.length() - at == 4:
		return t.replace(".", "").replace(",", "").to_float()
	return t.replace(",", ".").to_float()

# ================================================================ forms

## Form that edits one kind in place and calls changed().
static func form(m: Dictionary, kind: String, rounding: String, changed: Callable) -> Control:
	Model.fill(m, defaults()[kind])
	var k: Dictionary = KINDS[kind]
	var see := UI.grid(2)
	see.add_theme_constant_override("h_separation", UI.s(14))
	see.add_theme_constant_override("v_separation", UI.s(6))
	var own := UI.hbox([], 6)
	var fill := func() -> void:
		own.visible = bool(m["on"])
		UI.clear(see)
		for head: String in [I18n.t("You (GM)"), I18n.t("Players")]:
			see.add_child(UI.label(head, "Small"))
		for who: String in ["gm", "players"]:
			var modes: Array = MODES if has_own(m) else MODES.slice(0, 3)
			var o := UI.option(modes.map(func(x: String) -> Array: return [shown(m, kind, x, float(k["sample"]), false, rounding), x]), _mode(m, who == "players"), func(v: Variant) -> void:
				m[who] = str(v)
				changed.call())
			o.name = "Show_%s_%s" % [kind, who]
			o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			see.add_child(o)
	var refresh := func() -> void:
		fill.call()
		changed.call()
	var names: Array = k["names"]
	var base := UI.option([[I18n.t("As in the source##unit"), ""], [I18n.t(str(names[0])), str(k["rules"])], [I18n.t(str(names[1])), str(k["metric"])]], str(m["base"]), func(v: Variant) -> void:
		m["base"] = str(v)
		refresh.call())
	base.name = "Base_" + kind
	base.custom_minimum_size.x = UI.s(200)
	var edit := func(key: String, hint: String) -> LineEdit:
		var e := UI.line_edit(hint, str(m[key]), func(t: String) -> void:
			m[key] = t
			refresh.call())
		e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		return e
	var one: LineEdit = edit.call("one", I18n.t("one, e.g. sack"))
	var many: LineEdit = edit.call("many", I18n.t("several, e.g. sacks"))
	var metric := str(m["base"]) == str(k["metric"])
	var per := float(k["per"]) if metric else 1.0
	var size := UI.spin(0.01, 100000.0, 0.01, Store.f(m["size"], 1.0) * per, func(v: float) -> void:
		m["size"] = v / per
		refresh.call(), " " + I18n.t(str(k["metric"] if metric else k["rules"]) + "##unit"))
	for c: Control in [UI.label("1"), one, many, UI.label("="), size]:
		own.add_child(c)
	var use := UI.check(I18n.t("Use an own unit"), bool(m["on"]), func(on: bool) -> void:
		m["on"] = on
		if on and str(m["many"]).is_empty():
			take_example(m, kind)
			one.text = str(m["one"])
			many.text = str(m["many"])
			size.set_value_no_signal(float(m["size"]) * per)
		refresh.call())
	use.name = "Own_" + kind
	fill.call()
	var line := UI.label(I18n.t(str(k["title"])))
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.vbox([UI.hbox([line, base], 12), use, own, see], 10)


static func take_example(m: Dictionary, kind: String) -> void:
	var ex: Array = KINDS[kind]["example"]
	m["one"] = I18n.t(str(ex[0]))
	m["many"] = I18n.t(str(ex[1]))
	m["size"] = float(ex[2])


## Every unit the converter knows for a world: [label, group, factor] (°C / °F are computed).
static func units(wid: String) -> Array:
	var out: Array = [[I18n.t("Feet"), "length", 0.3], [I18n.t("Metres"), "length", 1.0], [I18n.t("Squares##measure"), "length", 1.5], [I18n.t("Kilometres"), "way", 1.0], [I18n.t("Miles"), "way", WorldPrefs.KM_PER_MILE]]
	var u: Dictionary = Model.fill(Wiki.section(wid, "units", CampaignUnits.defaults()), CampaignUnits.defaults())
	if CampaignUnits.has_own(u):
		out.append([str(u["many"]), "length", 1.5 / maxf(0.0001, Store.f(u["count"], 1.0))])
	for st: Dictionary in WorldPrefs.steps(WorldPrefs.sec(wid, "travel")):
		out.append([str(st["many"]), "way", Store.f(st["km"], 1.0)])
	for kind: String in KINDS:
		var k: Dictionary = KINDS[kind]
		out.append([I18n.t(str(k["names"][0])), kind, 1.0])
		out.append([I18n.t(str(k["names"][1])), kind, 1.0 / float(k["per"])])
		var m: Dictionary = Model.fill(WorldPrefs.sec(wid, "measures")[kind], defaults()[kind])
		if has_own(m):
			out.append([str(m["many"]), kind, Store.f(m["size"], 1.0)])
	out.append(["°C", "heat", 1.0])
	out.append(["°F", "heat", 1.0])
	return out


## `value` of unit i in every other unit of the same group: ["4.5 Metres", …]
static func into_others(list: Array, i: int, value: float) -> PackedStringArray:
	var out := PackedStringArray()
	for j in list.size():
		if j == i or list[j][1] != list[i][1]:
			continue
		var v := value * float(list[i][2]) / float(list[j][2])
		if list[i][1] == "heat":
			v = value * 1.8 + 32.0 if list[i][0] == "°C" else (value - 32.0) / 1.8
		out.append("%s %s" % [CampaignUnits.decimal(v), list[j][0]])
	return out


static func converter(wid: String) -> Control:
	var list := units(wid)
	var out := UI.label("")
	out.name = "Converted"
	out.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	out.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	out.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var now := {"v": 30.0, "i": 0}
	var show := func() -> void: out.text = "=  " + "  ·  ".join(into_others(list, int(now["i"]), float(now["v"])))
	var value := UI.spin(-1000.0, 1000000.0, 0.01, 30.0, func(v: float) -> void:
		now["v"] = v
		show.call())
	value.name = "ConvertValue"
	var items: Array = []
	for i in list.size():
		items.append([str(list[i][0]), i])
	var from := UI.option(items, 0, func(i: Variant) -> void:
		now["i"] = int(i)
		show.call())
	from.name = "ConvertFrom"
	from.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	from.custom_minimum_size.x = UI.s(150)
	show.call()
	return UI.hbox([value, from, out], 10)
