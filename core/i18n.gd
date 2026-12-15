class_name I18n
extends RefCounted
## Localisation. ENGLISH IS THE SOURCE LANGUAGE: every user-visible string in code is written in
## English and passed through tr("…") (in Nodes) or I18n.t("…") (static code / RefCounted).
## Other languages are translations keyed by the exact English string.
##
## Each module owns its translations in  res://<module>/i18n_<lang>.gd :
##     extends RefCounted
##     const DATA := {
##         "New campaign": "Neue Kampagne",
##         "%d entries": "%d Einträge",          # format strings: translate the pattern, then % args
##     }
## Rules:
##   * Format AFTER translating:  tr("%d entries") % n   — never tr("%d entries" % n).
##   * Never translate user data (names, titles, note text, tags, file names).
##   * Stable identifiers stored in files (ids, kinds, categories, preset keys, folder names) stay
##     untranslated English keys; only their display label is translated.
##   * Same English text with different German meaning: add context with a suffix after "##",
##     e.g. tr("Open##verb") / tr("Open##state") — I18n strips "##…" when no translation exists.
##   * Language changes rebuild the UI (main scene reload), so build-time tr() calls are fine.

const MODULES := ["core", "ui", "app", "library", "map", "video", "editor", "asset_editor", "campaign", "people", "enemies", "notes", "sync", "market", "compendium", "play", "dice", "gen", "calendar", "journal", "remote", "atlas", "links", "wiki", "packages"]
## [label, locale]
const LANGUAGES: Array = [["English", "en"], ["Deutsch", "de"]]
const DEFAULT := "en"

static var _loaded: Dictionary = {}
static var language := DEFAULT


## Load the catalogs for `lang` (once) and make it the active locale.
static func setup(lang: String) -> void:
	var valid := false
	for l: Array in LANGUAGES:
		if l[1] == lang:
			valid = true
	if not valid:
		lang = DEFAULT
	language = lang
	if lang != DEFAULT and not _loaded.has(lang):
		var tr_res := Translation.new()
		tr_res.locale = lang
		for m: String in MODULES:
			var path := "res://%s/i18n_%s.gd" % [m, lang]
			if not ResourceLoader.exists(path):
				continue
			var script: Variant = load(path)
			if not (script is GDScript):
				continue
			var data: Variant = (script as GDScript).get_script_constant_map().get("DATA")
			if data is Dictionary:
				for k: Variant in data:
					tr_res.add_message(str(k), str(data[k]))
		TranslationServer.add_translation(tr_res)
		_loaded[lang] = tr_res
	TranslationServer.set_locale(lang)


## Translate an English source string (static contexts). Strips a "##context" suffix.
static func t(text: String) -> String:
	var out := str(TranslationServer.translate(text))
	if out == text:
		var i := text.find("##")
		if i >= 0:
			return text.substr(0, i)
	return out


## Translate + format: I18n.tf("%d of %d", [a, b])
static func tf(text: String, args: Array) -> String:
	return t(text) % args


## All source strings that have no translation in `lang` among `keys` (for tests).
static func missing(lang: String, keys: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	var cat: Translation = _loaded.get(lang)
	for k in keys:
		if cat == null or str(cat.get_message(k)).is_empty():
			out.append(k)
	return out
