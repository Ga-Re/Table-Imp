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
##     e.g. tr("Open##verb") / tr("Open##state") — English shows it without the "##…" (core/i18n_keys.json has to know the text:
##     tools/build_languages.gd).
##   * Language changes rebuild the UI (main scene reload), so build-time tr() calls are fine.

## Module folders with catalogs res://<module>/i18n_<lang>.gd. Nested paths work ("sheets/model"); a module without a catalog
## (yet) is skipped everywhere (ResourceLoader.exists).
const MODULES := ["core", "ui", "app", "library", "map", "video", "editor", "asset_editor", "campaign", "people", "enemies", "notes", "sync", "market", "compendium", "play", "dice", "gen", "calendar", "journal", "remote", "atlas", "links", "wiki", "packages", "scene_editor", "conditions", "world", "weather", "extensions", "art", "intro",
		"rules", "sheets/core", "sheets/model", "sheets/migrate", "sheets/session", "sheets/packs", "sheets/print", "sheets/ui", "sheets/play",
		"sheets/stats", "sheets/gear", "sheets/rest", "sheets/wizard"]
## [label, locale] of the languages built into the SOURCE project (module catalogs res://<module>/i18n_<lang>.gd). The exported
## app has none of them: other languages come as language packages (LanguagePacks). Use languages() for what can be chosen.
const LANGUAGES: Array = [["English", "en"], ["Deutsch", "de"]]
const DEFAULT := "en"

static var _loaded: Dictionary = {}
static var language := DEFAULT


## [label, locale] of every language that can be chosen now: English, the installed language packages and the module catalogs
## of the source project.
static func languages() -> Array:
	var out: Array = [["English", DEFAULT]]
	var seen := {DEFAULT: true}
	for l: Dictionary in LanguagePacks.installed():
		if not seen.has(str(l["lang"])):
			seen[str(l["lang"])] = true
			out.append([str(l["name"]), str(l["lang"])])
	for l: Array in LANGUAGES:
		if not seen.has(str(l[1])) and ResourceLoader.exists("res://app/i18n_%s.gd" % l[1]):
			seen[str(l[1])] = true
			out.append(l)
	return out


static func available(lang: String) -> bool:
	return languages().any(func(l: Array) -> bool: return str(l[1]) == lang)


## Load the catalogs for `lang` (once) and make it the active locale. A language that is not available falls back to English.
static func setup(lang: String) -> void:
	if not available(lang):
		lang = DEFAULT
	language = lang
	# English has a catalog too: texts with a context without it (tr() of a node shows the "##…"), and not on a Mac those with
	# keys and "Finder" (also for what a language does not translate)
	if (lang == DEFAULT or not Platform.mac_keys()) and not _loaded.has(DEFAULT):
		_add(DEFAULT)
	if lang != DEFAULT and not _loaded.has(lang):
		_add(lang)
	TranslationServer.set_locale(lang)


static func _add(lang: String) -> void:
	var tr_res := Translation.new()
	tr_res.locale = lang
	var all := catalog(lang)
	for k: Variant in all:
		tr_res.add_message(str(k), str(all[k]))
	TranslationServer.add_translation(tr_res)
	_loaded[lang] = tr_res


## Every translation of `lang`: the installed language package, then the module catalogs of the source project on top. Off the
## Mac the names of keys and of the file manager are those of the system (Platform.fit).
static func catalog(lang: String) -> Dictionary:
	var out := LanguagePacks.messages(lang)
	for m: String in MODULES:
		var path := "res://%s/i18n_%s.gd" % [m, lang]
		if not ResourceLoader.exists(path):
			continue
		var script: Variant = load(path)
		var data: Variant = (script as GDScript).get_script_constant_map().get("DATA") if script is GDScript else null
		if data is Dictionary:
			out.merge(data, true)
	var fit := not Platform.mac_keys()
	if lang == DEFAULT:
		for m: Variant in LanguagePacks.english_keys().values():
			for k: String in m:
				var text := k.get_slice("##", 0)
				if fit and Platform.needs_fit(text):
					text = Platform.fit(text, {})
				if text != k:
					out[k] = text
	elif fit:
		for k: Variant in out:
			if Platform.needs_fit(str(out[k])):
				out[k] = Platform.fit(str(out[k]), out)
	return out


## A language package changed: load it again next time.
static func forget(lang: String) -> void:
	if _loaded.has(lang):
		TranslationServer.remove_translation(_loaded[lang])
		_loaded.erase(lang)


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
