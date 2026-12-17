class_name CompTranslations
extends RefCounted
## Translation layer of the rules compendium: translation packs put a German (or other) name and
## text over the ENGLISH normalized entries. Numbers and values always stay from the English
## source; a pack only supplies names and texts. No pack ships inside the app: the official packs are
## offered in the app's repository (official-packages/, index type "compendium_translation", installed with
## Compendium.install_official_translation) and anyone can install an own pack file (install_file).
## A pack's licence usually asks for attribution: wherever translated text is shown or leaves the app
## (detail pane, Markdown copy, library creatures, Settings → About) the pack's "attribution" goes with it.
##
## Files: <workspace>/compendium/translations/<pack id>.json
##   {format: 1, id, name, provider: "official" | "file" (or another source name), language: "de",
##    version (String, e.g. "1.0.0"; compared with the repository's index for updates),
##    systems: ["dnd5e-2024"],               compendium source systems the pack applies to
##    license, license_url, attribution, homepage, source_url, updated (ISO), enabled (bool), counts {type: n},
##    srd_only (bool, default false for own files, true for any other provider): applies to SRD sources only,
##    entries: {<type>: {<key_of(en)>: {name, en, url?, subtitle?, facts?: [[label, value]], body_md?,
##              traits?: [{name, desc, en?}], actions?: [{name, desc, kind?, en?}]}}},
##    unmatched: []}                          pack entries without an English counterpart
##
## Matching: an English entry is found by key_of(entry name) within its type (item <-> magic_item are
## aliases); when that fails, by the key without "(…)" parts and by the key with sorted words
## ("Red Dragon, Adult" = "Adult Red Dragon"). Every stage is tried over all ENABLED packs whose `systems`
## contain the entry's system before the next (looser) stage; within a stage own files (provider "file")
## come first, then the packs by id. A pack with srd_only (e.g. the official one) only applies to entries of
## SRD sources (Compendium.is_srd_source: e.g. not Tome of Beasts, although it is "dnd5e-2014" as well).
## Everything here is static and headless-safe; the cache reloads itself when the workspace changes.
## Error texts are English; show them with I18n.t() (see ERROR_TEXTS).

const FORMAT := 1
## Index type of the official translation packs (OfficialPacks.entries).
const OFFICIAL_TYPE := "compendium_translation"
## Setting key of the global switch "Use translations in the compendium" (default on).
const SETTING := "compendium_translations"
## Pass as campaign id to apply() for plain feet (no campaign units).
const NO_CAMPAIGN := "-"
## Content types a pack may contain (the compendium's types).
const TYPES := ["spell", "monster", "species", "class", "subclass", "feat", "background", "item", "magic_item", "condition", "rule"]
## Types that find each other's translations.
const ALIASES := {"item": ["item", "magic_item"], "magic_item": ["magic_item", "item"]}
const ACTION_KINDS := ["action", "bonus", "reaction", "legendary"]
## Every error text validate() / save_pack() / remove_pack() / set_enabled() can return (English catalog keys).
const ERROR_TEXTS := [
	"Not a translation pack.",
	"Unsupported translation pack format.",
	"The translation pack has no valid id.",
	"The translation pack has no name.",
	"The translation pack names no rules system.",
	"The translation pack contains no translations.",
	"The translation pack contains an unknown content type.",
	"The translation pack contains an invalid entry.",
	"The translation pack could not be saved.",
	"The translation pack could not be removed.",
	"This translation pack does not exist.",
	"The file could not be read.",
]
## SRD conversion: 1.5 m = 5 ft.
const M_PER_5FT := 1.5
## Leftover resume files of the former website loaders (<dir>/<pack id>.partial.json): no packs; reload_packs() deletes them.
const PARTIAL_SUFFIX := ".partial.json"

# Diacritics folded by key_of(); "ß" etc. become two letters.
const _FOLD := {  # i18n-ok
	"ß": "ss", "ä": "a", "ö": "o", "ü": "u", "à": "a", "á": "a", "â": "a", "ã": "a", "å": "a", "ā": "a",  # i18n-ok
	"æ": "ae", "ç": "c", "è": "e", "é": "e", "ê": "e", "ë": "e", "ē": "e", "ì": "i", "í": "i", "î": "i",  # i18n-ok
	"ï": "i", "ñ": "n", "ò": "o", "ó": "o", "ô": "o", "õ": "o", "ø": "o", "œ": "oe", "ù": "u", "ú": "u",  # i18n-ok
	"û": "u", "ý": "y", "ÿ": "y", "ð": "d", "þ": "th", "ł": "l", "š": "s", "ž": "z", "č": "c", "ř": "r",  # i18n-ok
}
const _APOSTROPHES := "'’‘`´ʼ"
const _ID_RE := "^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$"
const _LETTERS := "A-Za-zÄÖÜäöüßÀ-ÿ"  # i18n-ok

static var _packs: Dictionary = {}          # id -> full pack (as loaded, keys normalized)
static var _order: Array[String] = []       # pack ids in lookup order
static var _idx: Dictionary = {}            # id -> {type: {key: entry}}
static var _alt: Dictionary = {}            # id -> {type: {"b:" + base key | "s:" + sorted key: entry}} (keys shared by several entries left out)
static var _errors: Dictionary = {}         # file name -> error text of packs that could not be loaded
static var _loaded := false
static var _loaded_ws := ""                # workspace the cache belongs to
static var _key_memo: Dictionary = {}
static var _id_re: RegEx
static var _dist_re: RegEx
static var _paren_re: RegEx

# ================================================================ keys

## Match key of a name: lower case, diacritics folded (ß → ss, ä → a …), apostrophes removed, every run of
## other characters → "-", trimmed. "Tasha's Hideous Laughter" → "tashas-hideous-laughter".
static func key_of(name: String) -> String:
	var memo: Variant = _key_memo.get(name)
	if memo != null:
		return str(memo)
	var low := name.to_lower()
	var out := ""
	var dash := false
	for ch in low:
		if _APOSTROPHES.contains(ch):
			continue
		var c: String = ch
		if _FOLD.has(c):
			c = str(_FOLD[c])
		var code := c.unicode_at(0)
		if c.length() > 1 or (code >= 97 and code <= 122) or (code >= 48 and code <= 57):
			if dash and not out.is_empty():
				out += "-"
			dash = false
			out += c
		else:
			dash = true
	if _key_memo.size() > 50000:
		_key_memo.clear()
	_key_memo[name] = out
	return out


## Key without "(…)" parts: "Fire Breath (Recharge 5–6)" → "fire-breath".
static func base_key(name: String) -> String:
	if _paren_re == null:
		_paren_re = RegEx.create_from_string("\\([^)]*\\)|\\[[^\\]]*\\]")
	return key_of(_paren_re.sub(name, " ", true))


## Key with sorted words: "Red Dragon, Adult" and "Adult Red Dragon" → "adult-dragon-red".
static func sorted_key(name: String) -> String:
	var parts := base_key(name).split("-", false)
	parts.sort()
	return "-".join(parts)

# ================================================================ packs

static func dir() -> String:
	return App.ws("compendium", "translations")


## Global switch (App setting "compendium_translations", default on).
static func enabled() -> bool:
	return bool(App.get_setting(SETTING, true))


## Pack headers in lookup order (no entries): {id, name, provider, language, version, systems, license, license_url,
## attribution, homepage, source_url, updated, enabled, srd_only, counts, unmatched_count, file}.
static func packs() -> Array[Dictionary]:
	_ensure()
	var out: Array[Dictionary] = []
	for id in _order:
		out.append(_header(_packs[id]))
	return out


## Full pack (deep copy), {} if unknown.
static func get_pack(id: String) -> Dictionary:
	_ensure()
	return (_packs[id] as Dictionary).duplicate(true) if _packs.has(id) else {}


## Files that could not be read at the last reload: {file name: English error}.
static func load_errors() -> Dictionary:
	_ensure()
	return _errors.duplicate()


## Read all packs from disk again (after a workspace change or an install). Not named reload(): from other scripts
## CompTranslations.reload() would call the built-in GDScript.reload() (re-parsing this script) instead.
static func reload_packs() -> void:
	_packs.clear()
	_order.clear()
	_idx.clear()
	_alt.clear()
	_errors.clear()
	_loaded = true
	_loaded_ws = App.workspace
	var d := dir()
	if not DirAccess.dir_exists_absolute(d):
		return
	for f in DirAccess.get_files_at(d):
		if f.ends_with(PARTIAL_SUFFIX):
			DirAccess.remove_absolute(d.path_join(f))     # state of a website download the app no longer offers
			continue
		if not f.ends_with(".json"):
			continue
		var data: Variant = Store.read_json(d.path_join(f))
		var err := validate(data)
		if err.is_empty() and str((data as Dictionary)["id"]) != f.get_basename():
			err = ERROR_TEXTS[2]
		if not err.is_empty():
			_errors[f] = err
			continue
		_add(_normalized(data as Dictionary, false))
	_sort()


## Check a pack. Returns "" or an English error (one of ERROR_TEXTS).
static func validate(pack: Variant) -> String:
	if not (pack is Dictionary):
		return ERROR_TEXTS[0]
	var p: Dictionary = pack
	if not (p.get("entries") is Dictionary):
		return ERROR_TEXTS[0]
	if Store.i(p.get("format", 0)) != FORMAT:
		return ERROR_TEXTS[1]
	if _id_re == null:
		_id_re = RegEx.create_from_string(_ID_RE)
	if not (p.get("id") is String) or _id_re.search(str(p["id"])) == null:
		return ERROR_TEXTS[2]
	if not (p.get("name") is String) or str(p["name"]).strip_edges().is_empty():
		return ERROR_TEXTS[3]
	var systems: Variant = p.get("systems")
	if not (systems is Array) or (systems as Array).is_empty():
		return ERROR_TEXTS[4]
	for s: Variant in systems:
		if not (s is String) or str(s).is_empty():
			return ERROR_TEXTS[4]
	var entries: Dictionary = p["entries"]
	var total := 0
	for t: Variant in entries:
		if not TYPES.has(t):
			return ERROR_TEXTS[6]
		if not (entries[t] is Dictionary):
			return ERROR_TEXTS[7]
		for k: Variant in entries[t]:
			if not _valid_entry(entries[t][k]):
				return ERROR_TEXTS[7]
			total += 1
	if total == 0:
		return ERROR_TEXTS[5]
	return ""


## Save (create or replace) a pack: fills format / language / enabled / updated / counts, keys entries by
## key_of(en), lower-cases the id, validates and writes atomically. Returns "" or an English error.
static func save_pack(pack: Dictionary) -> String:
	var err := validate(pack)
	if not err.is_empty():
		return err
	_ensure()
	var p := _normalized(pack, true)
	if not Store.write_json(_path(str(p["id"])), p, false):
		return ERROR_TEXTS[8]
	_remove_cached(str(p["id"]))
	_add(p)
	_sort()
	return ""


## Install a pack from a JSON file: read, validate and save it (save_pack; its "version" is kept).
## origin "official" (downloaded from the app's repository) marks the pack provider "official"; any other
## file without a provider – or claiming "official" – becomes "file". The id is stored in lower case (file names on
## macOS ignore case). -> {ok, id, name, error (English, one of ERROR_TEXTS), replaced}
static func install_file(path: String, origin: String = "file") -> Dictionary:
	var data: Variant = read_file(path)
	if data == null:
		return {"ok": false, "id": "", "name": "", "error": ERROR_TEXTS[11], "replaced": false}
	var err := validate(data)
	if not err.is_empty():
		return {"ok": false, "id": "", "name": "", "error": err, "replaced": false}
	var pack: Dictionary = (data as Dictionary).duplicate(true)
	if origin == "official":
		pack["provider"] = "official"
	elif str(pack.get("provider", "")).strip_edges().is_empty() or str(pack["provider"]).strip_edges().to_lower() == "official":
		pack["provider"] = "file"     # only a download from the repository is an official pack
	var id := str(pack["id"]).to_lower()
	pack["id"] = id
	_ensure()
	var prev: Dictionary = _packs.get(id, {})
	if not prev.is_empty():
		pack["enabled"] = bool(prev.get("enabled", true))    # an update keeps the pack's switch
	err = save_pack(pack)
	if not err.is_empty():
		return {"ok": false, "id": id, "name": "", "error": err, "replaced": not prev.is_empty()}
	return {"ok": true, "id": id, "name": str(pack["name"]), "error": "", "replaced": not prev.is_empty()}


## Parsed JSON of a pack file chosen by the user (null if missing or not JSON). Unlike Store.read_json it leaves a
## broken file alone (no backup copy next to it, no warning toast): it is not the app's own file.
static func read_file(path: String) -> Variant:
	if path.is_empty() or not FileAccess.file_exists(path):
		return null
	var j := JSON.new()
	if j.parse(FileAccess.get_file_as_string(path)) != OK:
		return null
	return j.data


## Markdown paragraphs for the licence notes (Settings → About): one per installed pack with its name, licence and
## attribution. "" without packs. Labels are translated; names and attributions are pack data.
static func about_text() -> String:
	var parts := PackedStringArray()
	for h in packs():
		var lic := str(h.get("license", ""))
		var head := I18n.t("**Compendium translation “%s”**") % str(h["name"]).replace("*", "")
		if not lic.is_empty():
			head += " – " + I18n.t("License: %s") % lic
		parts.append(head)
		var attr := str(h.get("attribution", "")).strip_edges()
		if not attr.is_empty():
			parts.append("> " + attr.replace("\n", " "))
	return "\n\n".join(parts)


## Delete a pack file. Returns "" or an English error.
static func remove_pack(id: String) -> String:
	_ensure()
	if not _packs.has(id):
		return ERROR_TEXTS[10]
	var path := _path(id)
	if FileAccess.file_exists(path) and DirAccess.remove_absolute(path) != OK:
		return ERROR_TEXTS[9]
	_remove_cached(id)
	return ""


## Switch one pack on or off (written to its file). Returns "" or an English error.
static func set_enabled(id: String, on: bool) -> String:
	_ensure()
	if not _packs.has(id):
		return ERROR_TEXTS[10]
	var p: Dictionary = _packs[id]
	if bool(p.get("enabled", true)) == on:
		return ""
	p["enabled"] = on
	if not Store.write_json(_path(id), p, false):
		p["enabled"] = not on
		return ERROR_TEXTS[8]
	return ""

# ================================================================ lookup

## Translation of an English entry: a copy of the pack entry plus "pack" (pack id); {} when there is none
## (global switch off, no enabled pack for the system, no counterpart). srd: the entry comes from an SRD
## source (false = packs with srd_only are left out).
static func lookup(system: String, type: String, english_name: String, srd: bool = true) -> Dictionary:
	var hit := _find(system, type, english_name, "", srd)
	if hit.is_empty():
		return {}
	var e := (hit[1] as Dictionary).duplicate(true)
	e["pack"] = str(hit[0])
	return e


## Translated name only ("" if none) – cheap, for index rows and the search. srd: see lookup().
static func translated_name(system: String, type: String, english_name: String, srd: bool = true) -> String:
	var hit := _find(system, type, english_name, "", srd)
	return str((hit[1] as Dictionary).get("name", "")) if not hit.is_empty() else ""


## Entries of one pack that no English row finds: [{type, en, name}], sorted by type and name.
## rows: compendium index rows ({system, type, name_en or name, srd}) – usually every installed row.
## Ignores the global and per-pack switches (it asks what the pack WOULD translate).
static func unmatched(pack_id: String, rows: Array) -> Array:
	_ensure()
	if not _packs.has(pack_id):
		return []
	var used := {}
	for r: Variant in rows:
		if not (r is Dictionary):
			continue
		var row: Dictionary = r
		var en := str(row.get("name_en", row.get("name", "")))
		var hit := _find(str(row.get("system", "")), str(row.get("type", "")), en, pack_id, bool(row.get("srd", true)))
		if not hit.is_empty():
			used["%s|%s" % [hit[2], key_of(str((hit[1] as Dictionary).get("en", "")))]] = true
	var out: Array = []
	var entries: Dictionary = (_packs[pack_id] as Dictionary).get("entries", {})
	for t: String in entries:
		for key: String in entries[t]:
			var e: Dictionary = entries[t][key]
			if not used.has("%s|%s" % [t, key]):
				out.append({"type": t, "en": str(e.get("en", "")), "name": str(e.get("name", ""))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["type"]) < str(b["type"]) if a["type"] != b["type"] else str(a["en"]).naturalnocasecmp_to(str(b["en"])) < 0)
	return out


## Store the unmatched list of a pack in its file (shown by the view). Returns "" or an English error.
static func set_unmatched(pack_id: String, list: Array) -> String:
	_ensure()
	if not _packs.has(pack_id):
		return ERROR_TEXTS[10]
	var p: Dictionary = _packs[pack_id]
	p["unmatched"] = list.duplicate(true)
	if not Store.write_json(_path(pack_id), p, false):
		return ERROR_TEXTS[8]
	return ""


## A copy of a normalized entry with its translation laid over it; the entry itself (unchanged) when
## there is none. system "" = entry.system. cid: campaign for the distance units ("" = current_campaign(),
## NO_CAMPAIGN = plain feet – use that for anything that is stored, e.g. library creatures). srd: the entry
## comes from an SRD source (see lookup). The result has:
##   name (translated), name_local (translated), name_en (original), body_md (translated when the pack has one),
##   data.traits / data.actions with translated name + desc where a counterpart was found (kind and the rest stay),
##   tr: {pack, pack_name, language, license, license_url, attribution, homepage, url, subtitle, facts,
##        matched: {traits: [n, total], actions: [n, total]}, original: {name, body_md, traits, actions}}
## Distances (metres) in body, facts, trait and action texts are converted, see convert_distances().
static func apply(entry: Dictionary, system: String = "", cid: String = "", srd: bool = true) -> Dictionary:
	var sys := system if not system.is_empty() else str(entry.get("system", ""))
	var hit := _find(sys, str(entry.get("type", "")), str(entry.get("name", "")), "", srd)
	if hit.is_empty():
		return entry
	var c := current_campaign() if cid.is_empty() else ("" if cid == NO_CAMPAIGN else cid)
	var t: Dictionary = hit[1]
	var pack: Dictionary = _packs[str(hit[0])]
	var out := entry.duplicate(true)
	var data: Dictionary = out["data"] if out.get("data") is Dictionary else {}
	var orig_traits: Array = (data.get("traits", []) as Array).duplicate(true) if data.get("traits") is Array else []
	var orig_actions: Array = (data.get("actions", []) as Array).duplicate(true) if data.get("actions") is Array else []
	out["name_en"] = str(entry.get("name", ""))
	out["name"] = str(t["name"])
	out["name_local"] = str(t["name"])
	var body := str(t.get("body_md", "")).strip_edges()
	if not body.is_empty():
		out["body_md"] = convert_distances(body, c)
	var facts: Array = []
	if t.get("facts") is Array:
		for f: Variant in t["facts"]:
			if f is Array and (f as Array).size() >= 2:
				facts.append([str(f[0]), convert_distances(str(f[1]), c)])
	var matched := {"traits": [0, orig_traits.size()], "actions": [0, orig_actions.size()]}
	if data.get("traits") is Array and t.get("traits") is Array:
		matched["traits"] = [_overlay(data["traits"], t["traits"], false, c), orig_traits.size()]
	if data.get("actions") is Array and t.get("actions") is Array:
		matched["actions"] = [_overlay(data["actions"], t["actions"], true, c), orig_actions.size()]
	out["tr"] = {
		"pack": str(pack["id"]), "pack_name": str(pack["name"]), "language": str(pack.get("language", "")),
		"license": str(pack.get("license", "")), "license_url": str(pack.get("license_url", "")),
		"attribution": str(pack.get("attribution", "")), "homepage": str(pack.get("homepage", "")),
		"url": str(t.get("url", "")), "subtitle": str(t.get("subtitle", "")), "facts": facts, "matched": matched,
		"original": {"name": str(entry.get("name", "")), "body_md": str(entry.get("body_md", "")),
			"traits": orig_traits, "actions": orig_actions},
	}
	return out

## Pack id + version stamp of the translation an entry would get ("" if none) – cheap, to notice that the
## translation of a shown entry changed (pack switched, updated or removed).
static func stamp(system: String, type: String, english_name: String, srd: bool = true) -> String:
	var hit := _find(system, type, english_name, "", srd)
	if hit.is_empty():
		return ""
	var p: Dictionary = _packs[str(hit[0])]
	return "%s@%s@%s" % [hit[0], p.get("version", ""), p.get("updated", "")]

# ================================================================ distances

## The campaign whose units apply: the running scene's, else the one selected in the app, else "".
static func current_campaign() -> String:
	if Play.is_running():
		var c := Play.active_campaign()
		if not c.is_empty():
			return str(c["id"])
	var sel: Variant = App.get_setting("campaigns_selection", {})
	var cid := str((sel as Dictionary).get("campaign_id", "")) if sel is Dictionary else ""
	return cid if not cid.is_empty() and not Campaigns.get_campaign(cid).is_empty() else ""


## Metres in a German text → feet (1.5 m = 5 ft, nearest 5 ft): "9 m", "9 Meter(n)", "1,5 m", "9-m-Radius",
## "9 bis 18 m". With a campaign the feet go through CampaignUnits.text(cid, cells, "30 ft", "sheet")
## (no own unit = "30 ft"). A compound becomes "30-ft-Radius" or, with an own unit, "Radius (3 goblins (30 ft))".
## Only a plain "m" (not "km", "mm", "3 mal") and the word Meter count; other numbers stay.
static func convert_distances(text: String, cid: String = "") -> String:
	if text.is_empty() or not (text.contains("m") or text.contains("M")):
		return text
	if _dist_re == null:
		var num := "(\\d{1,3}(?:\\.\\d{3})+(?!\\d)|\\d+(?:[.,]\\d{1,2})?)"
		var l := _LETTERS
		_dist_re = RegEx.create_from_string(
			"(?<![" + l + "0-9.,])" + num
			+ "(?:([ \u00a0\u202f]?(?:-|\u2013|bis)[ \u00a0\u202f]?)" + num + ")?"
			+ "(?:[ \u00a0\u202f]?|-)(?:m|Metern|Meters|Meter)"
			+ "(?:-([" + l + "]+)|(?![" + l + "0-9\u00b2\u00b3]))")
	var out := ""
	var pos := 0
	for m in _dist_re.search_all(text):
		out += text.substr(pos, m.get_start() - pos)
		pos = m.get_end()
		var lo := _feet(m.get_string(1))
		var own := _unit_text(cid, lo)
		var word := m.get_string(4)
		if m.get_string(3).is_empty():
			if word.is_empty():
				out += own
			elif own == "%d ft" % lo:
				out += "%d-ft-%s" % [lo, word]
			else:
				out += "%s (%s)" % [word, own]
			continue
		var hi := _feet(m.get_string(3))
		var sep := m.get_string(2)
		var txt := "%d%s%d ft" % [lo, sep, hi] if own == "%d ft" % lo else own + sep + _unit_text(cid, hi)
		out += txt + ("-" + word if not word.is_empty() else "")
	return out + text.substr(pos)


static func _feet(num: String) -> int:
	var s := num
	if s.contains(".") and s.length() - s.rfind(".") == 4:
		s = s.replace(".", "")                  # 1.500 = thousands
	var metres := s.replace(",", ".").to_float()
	var ft := roundi(metres / M_PER_5FT) * 5
	return 5 if ft == 0 and metres > 0.0 else ft


static func _unit_text(cid: String, ft: int) -> String:
	var plain := "%d ft" % ft
	if cid.is_empty() or cid == NO_CAMPAIGN:
		return plain
	return CampaignUnits.text(cid, ft / 5.0, plain, "sheet")

# ================================================================ internals

static func _ensure() -> void:
	if not _loaded or _loaded_ws != App.workspace:
		reload_packs()


static func _path(id: String) -> String:
	return dir().path_join(id + ".json")


static func _valid_entry(v: Variant) -> bool:
	if not (v is Dictionary):
		return false
	var e: Dictionary = v
	if not (e.get("name") is String) or str(e["name"]).strip_edges().is_empty():
		return false
	if not (e.get("en") is String) or key_of(str(e["en"])).is_empty():
		return false
	for k: String in ["url", "subtitle", "body_md"]:
		if e.has(k) and not (e[k] is String):
			return false
	if e.has("facts"):
		if not (e["facts"] is Array):
			return false
		for f: Variant in e["facts"]:
			if not (f is Array) or (f as Array).size() < 2:
				return false
	for k: String in ["traits", "actions"]:
		if not e.has(k):
			continue
		if not (e[k] is Array):
			return false
		for a: Variant in e[k]:
			if not (a is Dictionary) or not ((a as Dictionary).get("name") is String):
				return false
	return true


## Copy with defaults filled and entries keyed by key_of(en). for_save: also stamps updated / counts.
static func _normalized(pack: Dictionary, for_save: bool) -> Dictionary:
	var p := pack.duplicate(true)
	p["format"] = FORMAT
	if for_save:
		p["id"] = str(p["id"]).to_lower()     # <id>.json: one file per id, also on file systems that ignore case
	for k: String in ["provider", "language", "version", "license", "license_url", "attribution", "homepage", "source_url", "updated"]:
		p[k] = str(p.get(k, "")) if p.get(k) != null else ""
	if str(p["provider"]).is_empty():
		p["provider"] = "file"
	if str(p["language"]).is_empty():
		p["language"] = "de"
	p["enabled"] = bool(p.get("enabled", true))
	p["srd_only"] = bool(p.get("srd_only", str(p["provider"]) != "file"))
	if not (p.get("unmatched") is Array):
		p["unmatched"] = []
	var entries := {}
	var counts := {}
	for t: String in p["entries"]:
		var by := {}
		for k: Variant in p["entries"][t]:
			var e: Dictionary = p["entries"][t][k]
			by[key_of(str(e["en"]))] = e
		entries[t] = by
		counts[t] = by.size()
	p["entries"] = entries
	if for_save or not (p.get("counts") is Dictionary):
		p["counts"] = counts
	if for_save and str(p["updated"]).is_empty():
		p["updated"] = Store.now_iso()
	return p


static func _add(p: Dictionary) -> void:
	var id := str(p["id"])
	_packs[id] = p
	if not _order.has(id):
		_order.append(id)
	var idx := {}
	var alt := {}
	for t: String in p["entries"]:
		var by: Dictionary = p["entries"][t]
		var a := {}
		var shared := {}
		for k: String in by:
			var e: Dictionary = by[k]
			var b := base_key(str(e["en"]))
			if not b.is_empty() and b != k:
				_alt_put(a, shared, "b:" + b, e)
			var s := _sorted(k)
			if not s.is_empty():
				_alt_put(a, shared, "s:" + s, e)
		for key: String in shared:
			a.erase(key)
		idx[t] = by
		alt[t] = a
	_idx[id] = idx
	_alt[id] = alt


## Alternative keys that several entries share are ambiguous ("Flame Tongue (Dagger)" and
## "Flame Tongue (Longsword)" both have the base "flame-tongue") and are dropped.
static func _alt_put(a: Dictionary, shared: Dictionary, key: String, e: Dictionary) -> void:
	if a.has(key) and not is_same(a[key], e):
		shared[key] = true
	a[key] = e


## Words of a key sorted: "red-dragon-adult" → "adult-dragon-red".
static func _sorted(key: String) -> String:
	var parts := key.split("-", false)
	parts.sort()
	return "-".join(parts)


static func _remove_cached(id: String) -> void:
	_packs.erase(id)
	_order.erase(id)
	_idx.erase(id)
	_alt.erase(id)


static func _sort() -> void:
	_order.sort_custom(func(a: String, b: String) -> bool:
		var fa := str((_packs[a] as Dictionary).get("provider", "")) == "file"
		var fb := str((_packs[b] as Dictionary).get("provider", "")) == "file"
		if fa != fb:
			return fa
		return a < b)


static func _header(p: Dictionary) -> Dictionary:
	var h := {}
	for k: String in ["id", "name", "provider", "language", "version", "license", "license_url", "attribution", "homepage", "source_url", "updated"]:
		h[k] = str(p.get(k, ""))
	h["systems"] = (p.get("systems", []) as Array).duplicate()
	h["enabled"] = bool(p.get("enabled", true))
	h["srd_only"] = bool(p.get("srd_only", false))
	h["counts"] = (p.get("counts", {}) as Dictionary).duplicate()
	h["unmatched_count"] = (p.get("unmatched", []) as Array).size()
	h["file"] = _path(str(p.get("id", "")))
	return h


## [pack id, pack entry, pack type] or []. only: look in this pack alone (ignores the switches; for unmatched()).
## srd = false leaves out packs with srd_only. Stages, each over all candidate packs before the next: exact key;
## the name without "(…)" against exact pack keys; the exact name against pack keys without "(…)"; the same
## with sorted words. A variant never falls back to another variant of the same base ("Flame Tongue
## (Greatsword)" does not get "Flame Tongue (Dagger)").
static func _find(system: String, type: String, english_name: String, only: String = "", srd: bool = true) -> Array:
	if system.is_empty() or english_name.is_empty() or (only.is_empty() and not enabled()):
		return []
	_ensure()
	if _order.is_empty():
		return []
	var k := key_of(english_name)
	if k.is_empty():
		return []
	var cands: Array[String] = []
	for id in _order:
		if not only.is_empty() and id != only:
			continue
		var p: Dictionary = _packs[id]
		if (only.is_empty() and not bool(p.get("enabled", true))) or not (p.get("systems", []) as Array).has(system):
			continue
		if not srd and bool(p.get("srd_only", false)):
			continue
		cands.append(id)
	if cands.is_empty():
		return []
	var types: Array = ALIASES.get(type, [type])
	var b := base_key(english_name)
	var tries: Array = [[false, k]]
	if not b.is_empty() and b != k:
		tries.append([false, b])
	tries.append([true, "b:" + k])
	tries.append([true, "s:" + _sorted(k)])
	if not b.is_empty() and b != k:
		tries.append([true, "s:" + _sorted(b)])
	for tk: Array in tries:
		for id in cands:
			var by_type: Dictionary = _alt[id] if tk[0] else _idx[id]
			for t: String in types:
				var by: Dictionary = by_type.get(t, {})
				if by.has(tk[1]):
					return [id, by[tk[1]], t]
	return []


## Lays the translated list `tr` over the English list `en` (in place). Returns how many were translated.
## First by English name (key, then key without "(…)"), then by position within the same kind when the
## counts of what is left are equal (actions without any kind: over the whole list).
static func _overlay(en: Array, tr: Array, actions: bool, cid: String) -> int:
	var used: Array[bool] = []
	used.resize(tr.size())
	used.fill(false)
	var done: Array[bool] = []
	done.resize(en.size())
	done.fill(false)
	# exact English names first (over the whole list), then names without "(…)": a later exact
	# counterpart is never taken by an earlier variant ("Bite (Bat Form)" before "Bite")
	var by_exact := {}
	var by_base := {}
	for j in tr.size():
		var e := str((tr[j] as Dictionary).get("en", "")) if tr[j] is Dictionary else ""
		if e.is_empty():
			continue
		var ke := key_of(e)
		if not ke.is_empty() and not by_exact.has(ke):
			by_exact[ke] = j
		var kb := base_key(e)
		if not kb.is_empty() and not by_base.has(kb):
			by_base[kb] = j
	var n := 0
	for i in en.size():
		if not (en[i] is Dictionary):
			done[i] = true
	for stage in 2:
		for i in en.size():
			if done[i]:
				continue
			var name := str((en[i] as Dictionary).get("name", ""))
			var tries: Array = [[by_exact, key_of(name)]] if stage == 0 else [[by_base, key_of(name)], [by_exact, base_key(name)], [by_base, base_key(name)]]
			for tk: Array in tries:
				var by: Dictionary = tk[0]
				if by.has(tk[1]) and not used[int(by[tk[1]])]:
					var j := int(by[tk[1]])
					_put(en[i], tr[j], cid)
					used[j] = true
					done[i] = true
					n += 1
					break
	var any_kind := false
	if actions:
		for g: Dictionary in tr:
			if g.has("kind"):
				any_kind = true
				break
	var groups: Array = ["action", "bonus", "reaction", "legendary", ""] if actions and any_kind else [null]
	for kind: Variant in groups:
		var ei: Array[int] = []
		var gi: Array[int] = []
		for i in en.size():
			if not done[i] and (kind == null or _kind(en[i] as Dictionary) == kind or (kind == "" and not ACTION_KINDS.has(_kind(en[i] as Dictionary)))):
				ei.append(i)
		for j in tr.size():
			if not used[j] and (kind == null or _kind(tr[j] as Dictionary) == kind or (kind == "" and not ACTION_KINDS.has(_kind(tr[j] as Dictionary)))):
				gi.append(j)
		if ei.is_empty() or ei.size() != gi.size():
			continue
		for x in ei.size():
			_put(en[ei[x]], tr[gi[x]], cid)
			used[gi[x]] = true
			done[ei[x]] = true
			n += 1
	return n


static func _kind(a: Dictionary) -> String:
	return str(a.get("kind", "action"))


static func _put(target: Dictionary, g: Dictionary, cid: String) -> void:
	var nm := str(g.get("name", "")).strip_edges()
	if not nm.is_empty():
		target["name"] = nm
	var desc := str(g.get("desc", "")).strip_edges()
	if not desc.is_empty():
		target["desc"] = convert_distances(desc, cid)
