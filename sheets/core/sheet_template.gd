class_name SheetTemplate
extends RefCounted
## One sheet template (format "table-imp-sheet", format_version 1): sections of whitelisted widgets, custom fields, extra
## calculations (SheetFormula) and the layout of every view kind (tabs, paper, table, sidebar, compact). A template never
## holds character values: they live in doc.sheet (rules data) and doc.sheet.custom (template fields).
##
## Format (see the design, 4.2):
##   {format: "table-imp-sheet", format_version: 1, id, version, rules: "" | rule set id, title: loc, subtitle?: loc,
##    author?, license?, attribution?, description?: loc, preview?: "media/<file>", options: {}, labels: {key: loc},
##    fields: {key: {type: int|text|bool|choice, label: loc, help?, min?, max?, default?, options?}},
##    calc: {key: formula}, sections: {id: {title: loc, show_if?: formula, help?, widgets: [{w, show_if?, …params}]}},
##    views: {tabs: {header: [ref], strip: [ref], tabs: [{id, title, sections: [ref], show_if?}]},
##            paper: {pages: [{rows: [{cols: [[ref]], weights?: [n]}]}]},
##            table: {columns: [[ref]]}, sidebar: {fixed: [ref], sections: [ref], add_panel: bool},
##            compact: {sections: [ref]}},
##    migrate: {old_custom_key: new_custom_key}}
##   loc = "text" | {"en": "…", "de": "…", …}. A view "ref" is a section id or "<w>_only" (a virtual section that renders
##   exactly that one widget with default parameters and without a section frame).
##
## check() returns English errors (empty = valid); check_localized() the same in the UI language; check_full() adds the
## warnings (unknown parameters / options / keys, missing view kinds). Whether the rules id is INSTALLED is not checked here
## (the official rules come as optional packages; the sheet shows the install offer instead).

const FORMAT := "table-imp-sheet"
const FORMAT_VERSION := 1
const VIEW_KINDS := ["tabs", "paper", "table", "sidebar", "compact"]

const MAX_BYTES := 512 * 1024
const MAX_SECTIONS := 64
const MAX_WIDGETS := 400
const MAX_FIELDS := 200
const MAX_CALC := 100
const MAX_TABS := 12
const MAX_PAGES := 6
const MAX_ROWS := 32
const MAX_COLUMNS := 4
const MAX_STRING := 200
const MAX_LONG := 2000
const MAX_TEXT_FIELD := 4000
const MAX_OPTIONS := 50
const MAX_NESTING := 24
const MAX_MEDIA_BYTES := 2 * 1024 * 1024

## Keys whose strings may be long (≤ MAX_LONG) and contain line breaks.
const LONG_KEYS := ["help", "attribution", "description"]
## Keys whose strings are formulas or dice templates (their own limits apply).
const FORMULA_KEYS := ["show_if", "value", "roll"]
const TOP_KEYS := ["format", "format_version", "id", "version", "rules", "title", "subtitle", "author", "license", "attribution",
	"description", "preview", "options", "labels", "fields", "calc", "sections", "views", "migrate"]
## option -> "bool" | [allowed values]
const OPTIONS := {"heroic_inspiration": "bool", "weapon_mastery": "bool", "origin_feat": "bool", "size_choice": "bool",
	"exhaustion_model": ["2024", "2014"]}
const FIELD_TYPES := ["int", "text", "bool", "choice"]

const IDENTITY_FIELDS := ["name", "player", "species", "class", "subclass", "background", "level", "xp", "alignment", "status",
	"portrait", "token"]
const STRIP_VALUES := ["ac", "shield", "init", "speed", "size", "passive", "pb", "inspiration"]
const TEXT_KEYS := ["appearance", "backstory", "personality", "ideals", "bonds", "flaws", "allies", "other"]
const ATTACK_COLUMNS := ["name", "bonus", "damage", "type", "range", "props", "mastery", "notes"]
const SPELL_COLUMNS := ["level", "name", "time", "range", "flags", "notes"]
const EQUIPMENT_COLUMNS := ["name", "qty", "weight", "equipped", "attuned", "charges", "cost", "notes"]
const ACTION_KINDS := ["attack", "spell", "check", "save", "feature"]

## The closed widget whitelist: w -> {param: spec}. spec: {t: bool|int|enum|list|loc|str|formula|dice|keys, of?, min?, max?,
## req?}. Every widget also takes "show_if" (formula). Widgets are app code (sheets/stats, sheets/gear, sheets/rest).
const WIDGETS := {
	"identity": {"fields": {"t": "list", "of": IDENTITY_FIELDS}},
	"ability_block": {"saves": {"t": "bool"}, "layout": {"t": "enum", "of": ["column", "row"]}},
	"skills": {"columns": {"t": "int", "min": 1, "max": 2}, "compact": {"t": "bool"}},
	"combat_strip": {"show": {"t": "list", "of": STRIP_VALUES}},
	"hp": {"compact": {"t": "bool"}},
	"hit_dice": {}, "death_saves": {}, "inspiration": {}, "conditions": {},
	"senses_light": {}, "campaigns": {}, "languages": {}, "profs": {}, "alignment": {},
	"coins": {"campaign": {"t": "enum", "of": ["all", "current"]}},
	"supplies": {},
	"text": {"key": {"t": "enum", "of": TEXT_KEYS, "req": true}, "lines": {"t": "int", "min": 1, "max": 40}},
	"notes": {},
	"stat": {"label": {"t": "loc", "req": true}, "value": {"t": "formula", "req": true}, "unit": {"t": "str"}, "roll": {"t": "dice"}},
	"custom_fields": {"keys": {"t": "keys"}},
	"attacks": {"columns": {"t": "list", "of": ATTACK_COLUMNS}},
	"spellcasting": {}, "spell_slots": {},
	"spell_list": {"group": {"t": "enum", "of": ["level", "class"]}, "columns": {"t": "list", "of": SPELL_COLUMNS}},
	"features": {}, "traits": {}, "feats": {},
	"equipment": {"columns": {"t": "list", "of": EQUIPMENT_COLUMNS}},
	"attunement": {}, "resources": {},
	"actions": {"kinds": {"t": "list", "of": ACTION_KINDS}},
	"rests": {},
}

var id := ""
var version := ""
var rules := ""
var data: Dictionary = {}
## Warnings of the last load (English): unknown parameters, missing view kinds filled from the built-in, …
var warnings := PackedStringArray()

static var _id_re: RegEx
static var _key_re: RegEx
static var _ver_re: RegEx
static var _lang_re: RegEx
static var _media_re: RegEx

# ================================================================ loading

## A template from its JSON data, or null when check() finds errors. View kinds that are missing are filled from the
## built-in template of the same rules (else "free"), with the sections they need; each fill is a warning.
static func load_data(d: Dictionary) -> SheetTemplate:
	var res := check_full(d)
	if not (res["errors"] as Array).is_empty():
		return null
	var t := SheetTemplate.new()
	t.data = d.duplicate(true)
	t.id = str(d["id"])
	t.version = str(d["version"])
	t.rules = str(d.get("rules", ""))
	t.warnings = PackedStringArray(res["warnings"])
	for k: String in ["options", "labels", "fields", "calc", "sections", "views", "migrate"]:
		if not (t.data.get(k) is Dictionary):
			t.data[k] = {}
	var views: Dictionary = t.data["views"]
	var missing: Array[String] = []
	for kind: String in VIEW_KINDS:
		if not (views.get(kind) is Dictionary):
			missing.append(kind)
	if not missing.is_empty():
		var bid := SheetTemplates.builtin_for(t.rules)
		var bd := SheetTemplates.builtin_data(bid)
		var bviews: Dictionary = bd.get("views", {})
		var bsecs: Dictionary = bd.get("sections", {})
		var secs: Dictionary = t.data["sections"]
		for kind in missing:
			if not (bviews.get(kind) is Dictionary):
				continue
			views[kind] = (bviews[kind] as Dictionary).duplicate(true)
			for ref: String in _view_refs(views[kind]):
				if not secs.has(ref) and bsecs.has(ref) and not ref.ends_with("_only"):
					secs[ref] = (bsecs[ref] as Dictionary).duplicate(true)
	return t

# ================================================================ accessors

## Title in the UI language.
func title() -> String:
	return text_of(data.get("title", ""), id)


func subtitle() -> String:
	return text_of(data.get("subtitle", ""), "")


## A template label (labels.<key>) in the UI language, else fallback (already translated by the caller).
func label(key: String, fallback: String) -> String:
	var labels: Dictionary = data.get("labels", {})
	return text_of(labels.get(key), fallback) if labels.has(key) else fallback


func option(key: String, default: Variant = null) -> Variant:
	return (data.get("options", {}) as Dictionary).get(key, default)


func view(kind: String) -> Dictionary:
	var v: Variant = (data.get("views", {}) as Dictionary).get(kind)
	return v if v is Dictionary else {}


## A section by id; "<w>_only" gives a virtual section {title: "", widgets: [{w}], virtual: true}. {} if unknown.
func section(sid: String) -> Dictionary:
	var s: Variant = (data.get("sections", {}) as Dictionary).get(sid)
	if s is Dictionary:
		return s
	var w := virtual_widget(sid)
	if not w.is_empty():
		return {"title": "", "widgets": [{"w": w}], "virtual": true}
	return {}


func field(key: String) -> Dictionary:
	var f: Variant = (data.get("fields", {}) as Dictionary).get(key)
	return f if f is Dictionary else {}


## Every section ref a view kind uses (unique, in order).
func view_sections(kind: String) -> PackedStringArray:
	return _view_refs(view(kind))


func calc_order() -> PackedStringArray:
	return PackedStringArray(SheetFormula.order(data.get("calc", {}))["order"])


## Every calc value in order: {key: float | bool | null (error)}. resolve serves all refs except @calc.*.
func eval_calc(resolve: Callable) -> Dictionary:
	var out := {}
	var calc: Dictionary = data.get("calc", {})
	var chained := func(ref: String) -> Variant:
		if ref.begins_with("calc."):
			return out.get(ref.substr(5))
		return resolve.call(ref)
	for k: String in calc_order():
		var r := SheetFormula.evaluate(str(calc[k]), chained)
		out[k] = r["value"] if bool(r["ok"]) else null
	return out


## Is a section / tab / widget visible? No show_if → true. A show_if that fails to evaluate counts as TRUE: a broken
## template must never hide HP or any other section.
static func visible(node: Dictionary, resolve: Callable) -> bool:
	var src: Variant = node.get("show_if")
	if not (src is String) or str(src).strip_edges().is_empty():
		return true
	var r := SheetFormula.evaluate(str(src), resolve)
	if not bool(r["ok"]):
		return true
	return SheetFormula.truthy(r["value"])


## Rename doc.sheet.custom keys by the template's migrate map (a target that already has a value is left alone; unknown
## keys are always kept) and remember the template version. -> true when something changed.
static func migrate_custom(doc: Dictionary, t: SheetTemplate) -> bool:
	if t == null or not (doc.get("sheet") is Dictionary):
		return false
	var sheet: Dictionary = doc["sheet"]
	if not (sheet.get("custom") is Dictionary):
		sheet["custom"] = {}
	var custom: Dictionary = sheet["custom"]
	var changed := false
	var mig: Dictionary = t.data.get("migrate", {})
	for old: Variant in mig:
		var o := str(old)
		var n := str(mig[old])
		if o == n or not custom.has(o) or custom.has(n):
			continue
		custom[n] = custom[o]
		custom.erase(o)
		changed = true
	if str(sheet.get("template_version", "")) != t.version:
		sheet["template_version"] = t.version
		changed = true
	return changed


## "<w>_only" -> w (a whitelisted widget), else "".
static func virtual_widget(ref: String) -> String:
	if not ref.ends_with("_only"):
		return ""
	var w := ref.trim_suffix("_only")
	return w if WIDGETS.has(w) else ""


## A loc value ("text" or {lang: text}) in the UI language → English → any; fallback when empty.
static func text_of(v: Variant, fallback: String) -> String:
	if v is String:
		return v if not str(v).is_empty() else fallback
	if v is Dictionary:
		var d: Dictionary = v
		for lang: String in [I18n.language, "en"]:
			if d.get(lang) is String and not str(d[lang]).is_empty():
				return d[lang]
		for k: Variant in d:
			if d[k] is String and not str(d[k]).is_empty():
				return d[k]
	return fallback

# ================================================================ validation

## English errors; empty = valid.
static func check(d: Variant) -> Array[String]:
	var out: Array[String] = []
	for e: Array in _run_check(d)["errors"]:
		out.append(str(e[0]) % e[1] if not (e[1] as Array).is_empty() else str(e[0]))
	return out


## The errors in the UI language.
static func check_localized(d: Variant) -> Array[String]:
	var out: Array[String] = []
	for e: Array in _run_check(d)["errors"]:
		out.append(I18n.t(str(e[0])) % e[1] if not (e[1] as Array).is_empty() else I18n.t(str(e[0])))
	return out


## -> {errors: Array[String], warnings: Array[String]} (English)
static func check_full(d: Variant) -> Dictionary:
	var r := _run_check(d)
	var errs: Array[String] = []
	var warns: Array[String] = []
	for e: Array in r["errors"]:
		errs.append(str(e[0]) % e[1] if not (e[1] as Array).is_empty() else str(e[0]))
	for e: Array in r["warnings"]:
		warns.append(str(e[0]) % e[1] if not (e[1] as Array).is_empty() else str(e[0]))
	return {"errors": errs, "warnings": warns}


## A media file of a template package: path "media/<file>" (png/webp preview ≤ 2 MB that decodes, or an SVG ornament that
## draws by itself). -> "" or an English error.
static func check_media(rel: String, bytes: PackedByteArray) -> String:
	if not media_path_ok(rel):
		return "Invalid media path “%s” (use media/<file>)." % rel
	if bytes.size() > MAX_MEDIA_BYTES:
		return "“%s” is too large (at most 2 MB)." % rel
	var ext := rel.get_extension().to_lower()
	if ext == "svg":
		return "" if AppLooks.drawing_is_safe(bytes.get_string_from_utf8()) else "“%s” is not a plain drawing." % rel
	# the signature first: the decoders print engine errors for anything else
	var png := bytes.size() > 8 and bytes.slice(0, 8) == PackedByteArray([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
	var webp := bytes.size() > 12 and bytes.slice(0, 4).get_string_from_ascii() == "RIFF" and bytes.slice(8, 12).get_string_from_ascii() == "WEBP"
	if (ext == "png" and not png) or (ext == "webp" and not webp):
		return "“%s” is not a readable picture." % rel
	var img := Image.new()
	var err := img.load_png_from_buffer(bytes) if ext == "png" else img.load_webp_from_buffer(bytes)
	if err != OK or img.is_empty():
		return "“%s” is not a readable picture." % rel
	return ""


static func media_path_ok(rel: String) -> bool:
	if _media_re == null:
		_media_re = RegEx.create_from_string("^media/[A-Za-z0-9][A-Za-z0-9._-]{0,63}\\.(png|webp|svg)$")
	return _media_re.search(rel) != null and not rel.contains("..")


static func _re(pattern: String) -> RegEx:
	return RegEx.create_from_string(pattern)


static func id_ok(s: String) -> bool:
	if _id_re == null:
		_id_re = _re("^[a-z0-9][a-z0-9-]{1,47}$")
	return _id_re.search(s) != null


static func key_ok(s: String) -> bool:
	if _key_re == null:
		_key_re = _re("^[a-z][a-z0-9_]{0,39}$")
	return _key_re.search(s) != null


static func version_ok(s: String) -> bool:
	if _ver_re == null:
		_ver_re = _re("^\\d+(\\.\\d+){0,2}$")
	return _ver_re.search(s) != null


static func _lang_ok(s: String) -> bool:
	if _lang_re == null:
		_lang_re = _re("^[a-z]{2,3}(_[A-Z]{2})?$")
	return _lang_re.search(s) != null


## -> {errors: [[fmt, args]], warnings: [[fmt, args]]}
static func _run_check(d: Variant) -> Dictionary:
	var ctx := {"errors": [], "warnings": [], "fields": {}, "calc": {}, "sections": {}, "widgets": 0}
	if not (d is Dictionary):
		_err(ctx, "The template is not a JSON object.")
		return ctx
	var t: Dictionary = d
	if str(t.get("format", "")) != FORMAT:
		_err(ctx, "Not a sheet template (format must be “table-imp-sheet”).")
		return ctx
	var fv: Variant = t.get("format_version")
	if not (fv is float or fv is int) or int(fv) < 1:
		_err(ctx, "Invalid format_version.")
		return ctx
	if int(fv) > FORMAT_VERSION:
		_err(ctx, "This sheet template needs a newer Table Imp.")
		return ctx
	if JSON.stringify(t).to_utf8_buffer().size() > MAX_BYTES:
		_err(ctx, "The template is too large (at most 512 KB).")
		return ctx
	_walk_strings(ctx, t, "", 0)
	for k: Variant in t:
		if not TOP_KEYS.has(str(k)):
			_warn(ctx, "Unknown key “%s” ignored.", [str(k)])
	if not (t.get("id") is String) or not id_ok(str(t["id"])):
		_err(ctx, "Invalid template id “%s”.", [str(t.get("id", ""))])
	if not (t.get("version") is String) or not version_ok(str(t["version"])):
		_err(ctx, "Invalid version “%s”.", [str(t.get("version", ""))])
	var rid: Variant = t.get("rules", "")
	if not (rid is String) or (not str(rid).is_empty() and not id_ok(str(rid))):
		_err(ctx, "Invalid rules id “%s”.", [str(rid)])
	if not t.has("title") or not _loc_ok(t["title"]) or text_of(t["title"], "").is_empty():
		_err(ctx, "%s: must be a text or a {language: text} object.", ["title"])
	for k: String in ["subtitle", "description"]:
		if t.has(k) and not _loc_ok(t[k]):
			_err(ctx, "%s: must be a text or a {language: text} object.", [k])
	for k: String in ["author", "license", "attribution"]:
		if t.has(k) and not (t[k] is String):
			_err(ctx, "%s: must be a text.", [k])
	if t.has("preview") and (not (t["preview"] is String) or not media_path_ok(str(t["preview"]))):
		_err(ctx, "Invalid media path “%s” (use media/<file>).", [str(t["preview"])])
	_check_options(ctx, t.get("options", {}))
	_check_labels(ctx, t.get("labels", {}))
	_check_fields(ctx, t.get("fields", {}))
	_check_calc(ctx, t.get("calc", {}))
	_check_sections(ctx, t.get("sections", {}))
	_check_views(ctx, t.get("views", {}))
	_check_migrate(ctx, t.get("migrate", {}))
	return ctx


static func _err(ctx: Dictionary, fmt: String, args: Array = []) -> void:
	(ctx["errors"] as Array).append([fmt, args])


static func _warn(ctx: Dictionary, fmt: String, args: Array = []) -> void:
	(ctx["warnings"] as Array).append([fmt, args])


static func _loc_ok(v: Variant) -> bool:
	if v is String:
		return true
	if not (v is Dictionary) or (v as Dictionary).is_empty():
		return false
	for k: Variant in v:
		if not (k is String) or not _lang_ok(str(k)) or not (v[k] is String):
			return false
	return true


## Every string (and key) of the template: no control characters, no links (except "license"), length limits.
static func _walk_strings(ctx: Dictionary, v: Variant, key: String, depth: int) -> void:
	if depth > MAX_NESTING:
		_err(ctx, "The template is nested too deeply.")
		return
	if v is Dictionary:
		for k: Variant in v:
			var ks := str(k)
			if ks.length() > 64 or _has_control(ks, false):
				_err(ctx, "Invalid key “%s”.", [ks.left(64).c_escape()])
				continue
			# the language entries of a loc value keep the key of the loc (long texts stay long)
			var child_key := key if (v[k] is String) and _lang_ok(ks) and key in LONG_KEYS else ks
			_walk_strings(ctx, v[k], child_key, depth + 1)
	elif v is Array:
		for x: Variant in v:
			_walk_strings(ctx, x, key, depth + 1)
	elif v is String:
		var s: String = v
		var long := key in LONG_KEYS
		if FORMULA_KEYS.has(key):
			if _has_control(s, false):
				_err(ctx, "%s: control characters are not allowed.", [key])
			return       # formulas: SheetFormula limits
		if s.length() > (MAX_LONG if long else MAX_STRING):
			_err(ctx, "%s: text too long (at most %d characters).", [key if not key.is_empty() else "text", MAX_LONG if long else MAX_STRING])
		if _has_control(s, long):
			_err(ctx, "%s: control characters are not allowed.", [key if not key.is_empty() else "text"])
		if key != "license" and s.contains("://"):
			_err(ctx, "%s: links (://) are not allowed.", [key if not key.is_empty() else "text"])


static func _has_control(s: String, allow_breaks: bool) -> bool:
	for i in s.length():
		var c := s.unicode_at(i)
		if c < 32 or c == 127:
			if allow_breaks and (c == 10 or c == 9):
				continue
			return true
	return false


static func _check_options(ctx: Dictionary, o: Variant) -> void:
	if not (o is Dictionary):
		_err(ctx, "%s: must be an object.", ["options"])
		return
	for k: Variant in o:
		var ks := str(k)
		if not OPTIONS.has(ks):
			_warn(ctx, "Unknown option “%s” ignored.", [ks])
			continue
		var spec: Variant = OPTIONS[ks]
		var v: Variant = o[k]
		if (spec is String and not (v is bool)) or (spec is Array and not (spec as Array).has(str(v))):
			_err(ctx, "Option “%s” has an invalid value.", [ks])


static func _check_labels(ctx: Dictionary, l: Variant) -> void:
	if not (l is Dictionary):
		_err(ctx, "%s: must be an object.", ["labels"])
		return
	for k: Variant in l:
		if not key_ok(str(k)):
			_err(ctx, "Invalid label key “%s”.", [str(k)])
		elif not _loc_ok(l[k]):
			_err(ctx, "%s: must be a text or a {language: text} object.", ["labels." + str(k)])


static func _check_fields(ctx: Dictionary, f: Variant) -> void:
	if not (f is Dictionary):
		_err(ctx, "%s: must be an object.", ["fields"])
		return
	var fields: Dictionary = f
	if fields.size() > MAX_FIELDS:
		_err(ctx, "Too many fields (at most %d).", [MAX_FIELDS])
		return
	for k: Variant in fields:
		var key := str(k)
		if not key_ok(key):
			_err(ctx, "Invalid field key “%s”.", [key])
			continue
		if not (fields[k] is Dictionary):
			_err(ctx, "Field “%s” must be an object.", [key])
			continue
		var fd: Dictionary = fields[k]
		var type := str(fd.get("type", ""))
		if not FIELD_TYPES.has(type):
			_err(ctx, "Field “%s”: unknown type “%s”.", [key, type])
			continue
		(ctx["fields"] as Dictionary)[key] = type
		if fd.has("label") and not _loc_ok(fd["label"]):
			_err(ctx, "%s: must be a text or a {language: text} object.", ["fields.%s.label" % key])
		for nk: String in ["min", "max", "default"]:
			if fd.has(nk) and type == "int" and not (fd[nk] is float or fd[nk] is int):
				_err(ctx, "Field “%s”: “%s” must be a number.", [key, nk])
		if type == "text" and fd.has("max"):
			if not (fd["max"] is float or fd["max"] is int) or int(fd["max"]) < 1 or int(fd["max"]) > MAX_TEXT_FIELD:
				_err(ctx, "Field “%s”: text limit must be 1 to %d.", [key, MAX_TEXT_FIELD])
		if type == "choice":
			var opts: Variant = fd.get("options")
			if not (opts is Array) or (opts as Array).is_empty():
				_err(ctx, "Field “%s”: a choice needs options.", [key])
			elif (opts as Array).size() > MAX_OPTIONS:
				_err(ctx, "Field “%s”: too many options (at most %d).", [key, MAX_OPTIONS])
			else:
				for op: Variant in opts:
					var ok := op is String or (op is Dictionary and (op as Dictionary).get("value") is String \
						and (not (op as Dictionary).has("label") or _loc_ok(op["label"])))
					if not ok:
						_err(ctx, "Field “%s”: invalid option.", [key])
						break


static func _check_calc(ctx: Dictionary, c: Variant) -> void:
	if not (c is Dictionary):
		_err(ctx, "%s: must be an object.", ["calc"])
		return
	var calc: Dictionary = c
	if calc.size() > MAX_CALC:
		_err(ctx, "Too many calculations (at most %d).", [MAX_CALC])
		return
	var ok := true
	for k: Variant in calc:
		if not key_ok(str(k)) or not (calc[k] is String):
			_err(ctx, "Invalid calculation “%s”.", [str(k)])
			ok = false
			continue
		(ctx["calc"] as Dictionary)[str(k)] = true
	if not ok:
		return
	for k: Variant in calc:
		_check_formula(ctx, str(calc[k]), "calc." + str(k))
	var o := SheetFormula.order(calc)
	if not (o["cycle"] as Array).is_empty():
		_err(ctx, "Calculations refer to each other in a circle: %s.", [" → ".join(PackedStringArray(o["cycle"]))])


## Compile a formula and check its refs against the template (fields, calc). -> refs or [] on errors
static func _check_formula(ctx: Dictionary, src: String, where: String) -> PackedStringArray:
	var c := SheetFormula.compile(src)
	if not bool(c["ok"]):
		_err(ctx, "%s: formula error: %s", [where, str(c["error"])])
		return PackedStringArray()
	_check_refs(ctx, c["refs"], where)
	return c["refs"]


static func _check_refs(ctx: Dictionary, refs: PackedStringArray, where: String) -> void:
	for r: String in refs:
		if r.begins_with("custom."):
			var ft := str((ctx["fields"] as Dictionary).get(r.substr(7), ""))
			if ft != "int" and ft != "bool":
				_err(ctx, "%s: “@%s” is not a number or yes/no field.", [where, r])
		elif r.begins_with("calc.") and not (ctx["calc"] as Dictionary).has(r.substr(5)):
			_err(ctx, "%s: “@%s” does not exist.", [where, r])


static func _check_sections(ctx: Dictionary, s: Variant) -> void:
	if not (s is Dictionary) or (s as Dictionary).is_empty():
		_err(ctx, "%s: must be an object.", ["sections"])
		return
	var secs: Dictionary = s
	if secs.size() > MAX_SECTIONS:
		_err(ctx, "Too many sections (at most %d).", [MAX_SECTIONS])
		return
	for k: Variant in secs:
		var sid := str(k)
		if not key_ok(sid) or sid.ends_with("_only"):
			_err(ctx, "Invalid section id “%s”.", [sid])
			continue
		if not (secs[k] is Dictionary):
			_err(ctx, "Section “%s” must be an object.", [sid])
			continue
		var sec: Dictionary = secs[k]
		(ctx["sections"] as Dictionary)[sid] = true
		if sec.has("title") and not _loc_ok(sec["title"]):
			_err(ctx, "%s: must be a text or a {language: text} object.", ["sections.%s.title" % sid])
		if sec.has("show_if"):
			if not (sec["show_if"] is String):
				_err(ctx, "%s: must be a text.", ["sections.%s.show_if" % sid])
			else:
				_check_formula(ctx, str(sec["show_if"]), "sections.%s.show_if" % sid)
		if not (sec.get("widgets") is Array):
			_err(ctx, "Section “%s”: widgets must be a list.", [sid])
			continue
		var i := 0
		for w: Variant in sec["widgets"]:
			ctx["widgets"] = int(ctx["widgets"]) + 1
			_check_widget(ctx, w, "sections.%s.widgets[%d]" % [sid, i])
			i += 1
	if int(ctx["widgets"]) > MAX_WIDGETS:
		_err(ctx, "Too many widgets (at most %d).", [MAX_WIDGETS])


static func _check_widget(ctx: Dictionary, w: Variant, where: String) -> void:
	if not (w is Dictionary):
		_err(ctx, "%s: a widget must be an object.", [where])
		return
	var wd: Dictionary = w
	var name := str(wd.get("w", ""))
	if not WIDGETS.has(name):
		_err(ctx, "%s: unknown widget “%s”.", [where, name])
		return
	var schema: Dictionary = WIDGETS[name]
	for p: Variant in wd:
		var pn := str(p)
		if pn == "w":
			continue
		if pn == "show_if":
			if not (wd[p] is String):
				_err(ctx, "%s: parameter “%s” has the wrong type.", [where, pn])
			else:
				_check_formula(ctx, str(wd[p]), where + ".show_if")
			continue
		if not schema.has(pn):
			_warn(ctx, "%s: unknown parameter “%s” of widget “%s” ignored.", [where, pn, name])
			continue
		_check_param(ctx, schema[pn], wd[p], where, pn)
	for pn: Variant in schema:
		if bool((schema[pn] as Dictionary).get("req", false)) and not wd.has(pn):
			_err(ctx, "%s: parameter “%s” is required.", [where, str(pn)])


static func _check_param(ctx: Dictionary, spec: Dictionary, v: Variant, where: String, pn: String) -> void:
	var t := str(spec["t"])
	match t:
		"bool":
			if not (v is bool):
				_err(ctx, "%s: parameter “%s” has the wrong type.", [where, pn])
		"int":
			if not (v is float or v is int) or float(v) != floor(float(v)):
				_err(ctx, "%s: parameter “%s” has the wrong type.", [where, pn])
			elif int(v) < int(spec.get("min", -1000000)) or int(v) > int(spec.get("max", 1000000)):
				_err(ctx, "%s: parameter “%s”: value “%s” is not allowed.", [where, pn, str(int(v))])
		"enum":
			if not (v is String):
				_err(ctx, "%s: parameter “%s” has the wrong type.", [where, pn])
			elif not (spec["of"] as Array).has(v):
				_err(ctx, "%s: parameter “%s”: value “%s” is not allowed.", [where, pn, str(v)])
		"list":
			if not (v is Array):
				_err(ctx, "%s: parameter “%s” has the wrong type.", [where, pn])
				return
			for x: Variant in v:
				if not (x is String) or not (spec["of"] as Array).has(x):
					_err(ctx, "%s: parameter “%s”: value “%s” is not allowed.", [where, pn, str(x)])
					return
		"loc":
			if not _loc_ok(v):
				_err(ctx, "%s: must be a text or a {language: text} object.", [where + "." + pn])
		"str":
			if not (v is String):
				_err(ctx, "%s: parameter “%s” has the wrong type.", [where, pn])
		"formula":
			if not (v is String):
				_err(ctx, "%s: parameter “%s” has the wrong type.", [where, pn])
			else:
				_check_formula(ctx, str(v), where + "." + pn)
		"dice":
			if not (v is String):
				_err(ctx, "%s: parameter “%s” has the wrong type.", [where, pn])
			else:
				_check_dice(ctx, str(v), where + "." + pn)
		"keys":
			if not (v is Array):
				_err(ctx, "%s: parameter “%s” has the wrong type.", [where, pn])
				return
			for x: Variant in v:
				if not (x is String) or not (ctx["fields"] as Dictionary).has(x):
					_err(ctx, "%s: unknown field “%s”.", [where, str(x)])


## A roll template: every {formula} compiles with known refs, and with every ref = 0 the text is a valid dice formula.
static func _check_dice(ctx: Dictionary, src: String, where: String) -> void:
	var parts := SheetFormula.split_dice(src)
	if not bool(parts["ok"]):
		_err(ctx, "%s: the dice formula is not valid (%s).", [where, str(parts["error"])])
		return
	for e: String in parts["exprs"]:
		var c := SheetFormula.compile(e)
		if not bool(c["ok"]):
			_err(ctx, "%s: formula error: %s", [where, str(c["error"])])
			return
		_check_refs(ctx, c["refs"], where)
	var zero := func(ref: String) -> Variant:
		if SheetFormula.is_list_ref(ref):
			return []
		return 0.0
	var r := SheetFormula.dice_text(src, zero)
	if not bool(r["ok"]):
		_err(ctx, "%s: the dice formula is not valid (%s).", [where, str(r["error"])])


static func _check_views(ctx: Dictionary, v: Variant) -> void:
	if not (v is Dictionary):
		_err(ctx, "%s: must be an object.", ["views"])
		return
	var views: Dictionary = v
	for k: Variant in views:
		if not VIEW_KINDS.has(str(k)):
			_warn(ctx, "Unknown view “%s” ignored.", [str(k)])
	for kind: String in VIEW_KINDS:
		if not views.has(kind):
			_warn(ctx, "View “%s” is missing; the built-in layout is used.", [kind])
			continue
		if not (views[kind] is Dictionary):
			_err(ctx, "View “%s” is malformed.", [kind])
			continue
		var vd: Dictionary = views[kind]
		match kind:
			"tabs":
				_refs_list(ctx, kind, vd.get("header", []))
				_refs_list(ctx, kind, vd.get("strip", []))
				var tabs: Variant = vd.get("tabs")
				if not (tabs is Array) or (tabs as Array).is_empty():
					_err(ctx, "View “%s” is malformed.", [kind])
				elif (tabs as Array).size() > MAX_TABS:
					_err(ctx, "View “%s”: too many tabs (at most %d).", [kind, MAX_TABS])
				else:
					var seen := {}
					for tab: Variant in tabs:
						if not (tab is Dictionary) or not key_ok(str((tab as Dictionary).get("id", ""))) or seen.has(str(tab["id"])):
							_err(ctx, "View “%s” is malformed.", [kind])
							break
						seen[str(tab["id"])] = true
						if tab.has("title") and not _loc_ok(tab["title"]):
							_err(ctx, "%s: must be a text or a {language: text} object.", ["views.tabs.%s.title" % str(tab["id"])])
						if tab.has("show_if"):
							if tab["show_if"] is String:
								_check_formula(ctx, str(tab["show_if"]), "views.tabs.%s.show_if" % str(tab["id"]))
							else:
								_err(ctx, "%s: must be a text.", ["views.tabs.%s.show_if" % str(tab["id"])])
						_refs_list(ctx, kind, tab.get("sections"))
			"paper":
				var pages: Variant = vd.get("pages")
				if not (pages is Array) or (pages as Array).is_empty():
					_err(ctx, "View “%s” is malformed.", [kind])
				elif (pages as Array).size() > MAX_PAGES:
					_err(ctx, "View “%s”: too many pages (at most %d).", [kind, MAX_PAGES])
				else:
					for page: Variant in pages:
						var rows: Variant = (page as Dictionary).get("rows") if page is Dictionary else null
						if not (rows is Array) or (rows as Array).size() > MAX_ROWS:
							_err(ctx, "View “%s” is malformed.", [kind])
							break
						for row: Variant in rows:
							var cols: Variant = (row as Dictionary).get("cols") if row is Dictionary else null
							if not (cols is Array) or (cols as Array).is_empty():
								_err(ctx, "View “%s” is malformed.", [kind])
								break
							if (cols as Array).size() > MAX_COLUMNS:
								_err(ctx, "View “%s”: too many columns (at most %d).", [kind, MAX_COLUMNS])
								break
							var wts: Variant = (row as Dictionary).get("weights")
							if wts != null and (not (wts is Array) or (wts as Array).size() != (cols as Array).size() \
									or (wts as Array).any(func(x: Variant) -> bool: return not (x is float or x is int) or float(x) <= 0.0)):
								_err(ctx, "View “%s” is malformed.", [kind])
								break
							for col: Variant in cols:
								_refs_list(ctx, kind, col)
			"table":
				var cols: Variant = vd.get("columns")
				if not (cols is Array) or (cols as Array).is_empty():
					_err(ctx, "View “%s” is malformed.", [kind])
				elif (cols as Array).size() > MAX_COLUMNS:
					_err(ctx, "View “%s”: too many columns (at most %d).", [kind, MAX_COLUMNS])
				else:
					for col: Variant in cols:
						_refs_list(ctx, kind, col)
			"sidebar":
				_refs_list(ctx, kind, vd.get("fixed", []))
				_refs_list(ctx, kind, vd.get("sections"))
				if vd.has("add_panel") and not (vd["add_panel"] is bool):
					_err(ctx, "View “%s” is malformed.", [kind])
			"compact":
				_refs_list(ctx, kind, vd.get("sections"))


static func _refs_list(ctx: Dictionary, kind: String, l: Variant) -> void:
	if not (l is Array):
		_err(ctx, "View “%s” is malformed.", [kind])
		return
	for r: Variant in l:
		var rs := str(r)
		if not (r is String) or (not (ctx["sections"] as Dictionary).has(rs) and virtual_widget(rs).is_empty()):
			_err(ctx, "View “%s”: unknown section “%s”.", [kind, rs])


static func _check_migrate(ctx: Dictionary, m: Variant) -> void:
	if not (m is Dictionary):
		_err(ctx, "%s: must be an object.", ["migrate"])
		return
	for k: Variant in m:
		if not key_ok(str(k)) or not (m[k] is String) or not key_ok(str(m[k])):
			_err(ctx, "Invalid migrate entry “%s”.", [str(k)])


## Section refs of a view (unique, in order).
static func _view_refs(v: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	_collect_refs(v, out)
	return out


static func _collect_refs(v: Variant, out: PackedStringArray) -> void:
	if v is Dictionary:
		for k: String in ["header", "strip", "fixed", "sections", "tabs", "pages", "rows", "cols", "columns"]:
			if (v as Dictionary).has(k):
				_collect_refs(v[k], out)
	elif v is Array:
		for x: Variant in v:
			if x is String:
				if not out.has(x):
					out.append(x)
			else:
				_collect_refs(x, out)
