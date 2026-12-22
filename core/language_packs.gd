class_name LanguagePacks
extends RefCounted
## Languages as packages: the app ships English only; every other language is a language package (.timp, area "language")
## from the repository's official-packages/ folder, a file, or one the user built from a translation template.
## Installed languages live in the settings folder (all workspaces): <user>/languages/<lang>.json
##   {lang, name, version, app_version, build, modules: {module: {English key: translation}}}
## "build" is a fingerprint of the translations (build_of): a package rebuilt for the same app version (fixed or new
## texts) keeps its version but gets a new build, and installed official packages are fetched again (refresh_outdated).
## Checks and tests (DMC_WORKSPACE set) use <workspace>/languages instead.

const INDEX_URL := OfficialPacks.INDEX_URL
const TEMPLATE_FORMAT := "table-imp-language-template"
const KEYS_PATH := "res://core/i18n_keys.json"
const CHECK_SETTING := "language_check"

## Known names of languages (shown before a package is installed).
const NAMES := {"de": "Deutsch", "fr": "Français", "es": "Español", "it": "Italiano", "nl": "Nederlands", "pl": "Polski", "pt": "Português"}


static func dir() -> String:
	var iso := OS.get_environment("DMC_WORKSPACE")
	var d := iso.path_join("languages") if not iso.is_empty() else OS.get_user_data_dir().path_join("languages")
	Store.ensure_dir(d)
	return d


static var _installed: Array = []          # installed(), read once: a package is close to 1 MB and the wiki asks for every heading
static var _installed_dir := ""            # the folder _installed was read from ("" = read again)


## [{lang, name, version, app_version}] of the installed language packages (kept until a package is installed or removed).
static func installed() -> Array:
	var d := dir()
	if _installed_dir != d:
		_installed = _read_installed()
		_installed_dir = d
	return _installed.duplicate(true)


static func _read_installed() -> Array:
	var out: Array = []
	for f in DirAccess.get_files_at(dir()):
		if f.get_extension() != "json":
			continue
		var d: Variant = Store.read_json(dir().path_join(f), {})
		if d is Dictionary and not str((d as Dictionary).get("lang", "")).is_empty():
			out.append({"lang": str(d["lang"]), "name": str(d.get("name", d["lang"])), "version": str(d.get("version", "")), "app_version": str(d.get("app_version", "")),
				"origin": str(d.get("origin", "file")), "build": str(d.get("build", ""))})
	return out


static func is_installed(lang: String) -> bool:
	return FileAccess.file_exists(dir().path_join(Store.safe_filename(lang) + ".json"))


## {English key: translation} of an installed language ({} = not installed).
static func messages(lang: String) -> Dictionary:
	var d: Variant = Store.read_json(dir().path_join(Store.safe_filename(lang) + ".json"), {})
	var out := {}
	if d is Dictionary and (d as Dictionary).get("modules") is Dictionary:
		for m: Variant in d["modules"]:
			var data: Variant = d["modules"][m]
			if data is Dictionary:
				out.merge(data, true)
	return out


## Install the data of a language package entry {lang, name, version, app_version, modules}. origin: "official" (from the
## repository; replaced by newer official versions after an app update) or "file" (the user's own or a third party's: never
## replaced by itself). -> "" or an English error.
static func install_data(data: Dictionary, origin: String = "file") -> String:
	var lang := str(data.get("lang", "")).strip_edges().to_lower()
	if lang.is_empty() or lang.length() > 12 or Store.safe_filename(lang) != lang or lang == I18n.DEFAULT:
		return "This is not a language package."
	if not (data.get("modules") is Dictionary):
		return "This is not a language package."
	var clean := {}
	var count := 0
	for m: Variant in data["modules"]:
		var src: Variant = data["modules"][m]
		if not (src is Dictionary):
			continue
		var mod := {}
		for k: Variant in src:
			var v := str(src[k])
			# a translation whose %s / %d do not match the English text would break the formatting: English is used instead
			if not v.strip_edges().is_empty() and str(k).length() <= 2000 and v.length() <= 4000 and placeholders(str(k)) == placeholders(v):
				mod[str(k)] = v
				count += 1
		clean[Store.safe_filename(str(m))] = mod
	if count == 0:
		return "The language package holds no translations."
	var out := {"lang": lang, "name": str(data.get("name", NAMES.get(lang, lang))).left(60), "version": str(data.get("version", "")),
		"app_version": str(data.get("app_version", "")), "origin": "official" if origin == "official" else "file",
		"build": str(data.get("build", "")).left(64), "modules": clean}
	if not Store.write_json(dir().path_join(lang + ".json"), out, true, false):
		return "The file could not be written."
	_reload(lang)
	return ""


## The %-placeholders of a text in order (%% does not count): a translation must keep them.
static func placeholders(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	var rx := RegEx.create_from_string("%(%|[-+0#]*[0-9*]*(?:\\.[0-9*]+)?[sdifxXoc])")
	for m in rx.search_all(text):
		if m.get_string() != "%%":
			out.append(m.get_string().substr(1))
	return out


## A language package changed: the language in use is loaded again at once (views built from now on use the new texts).
static func _reload(lang: String) -> void:
	_installed_dir = ""
	I18n.forget(lang)
	if lang == I18n.language:
		I18n.setup(lang)


static func remove(lang: String) -> void:
	DirAccess.remove_absolute(dir().path_join(Store.safe_filename(lang) + ".json"))
	_reload(lang)


## A language package file (.timp). -> {ok, lang, error (English)}
static func install_file(path: String, origin: String = "file") -> Dictionary:
	var r := DmcPack.read(path)
	if not bool(r.get("ok", false)):
		return {"ok": false, "lang": "", "error": str(r.get("error", ""))}
	for e: Variant in (r["manifest"] as Dictionary).get("entries", []):
		if e is Dictionary and str((e as Dictionary).get("area", "")) == "language":
			var full := DmcPack.json_of(r["files"], str(e.get("file", "")))
			var err := install_data(full.get("data", {}) if full.get("data") is Dictionary else {}, origin)
			return {"ok": err.is_empty(), "lang": str((full.get("data", {}) as Dictionary).get("lang", "")), "error": err}
	return {"ok": false, "lang": "", "error": "This is not a language package."}

# ================================================================ building

## The language package data of `lang` from the module catalogs of the source project (res://<module>/i18n_<lang>.gd).
static func data_from_source(lang: String, name: String = "") -> Dictionary:
	var modules := {}
	for m: String in I18n.MODULES:
		var path := "res://%s/i18n_%s.gd" % [m, lang]
		if not ResourceLoader.exists(path):
			continue
		var script: Variant = load(path)
		var data: Variant = (script as GDScript).get_script_constant_map().get("DATA") if script is GDScript else null
		if data is Dictionary:
			modules[m] = (data as Dictionary).duplicate()
	return {"lang": lang, "name": name if not name.is_empty() else str(NAMES.get(lang, lang)), "version": App.VERSION, "app_version": App.VERSION,
		"build": build_of(modules), "modules": modules}


## Fingerprint of the translations of a package (12 hex digits of the sha256 of its sorted modules and keys): the same
## catalogs always give the same build, every changed text a new one.
static func build_of(modules: Dictionary) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	var mods := modules.keys()
	mods.sort()
	for m: Variant in mods:
		var mod: Variant = modules[m]
		if not (mod is Dictionary):
			continue
		var keys := (mod as Dictionary).keys()
		keys.sort()
		ctx.update(("\u0001" + str(m)).to_utf8_buffer())
		for k: Variant in keys:
			ctx.update(("\u0002%s\u0003%s" % [str(k), str(mod[k])]).to_utf8_buffer())
	return ctx.finish().hex_encode().left(12)


## Write a language package file. -> "" or an English error.
static func write_package(data: Dictionary, path: String) -> String:
	var lang := str(data.get("lang", ""))
	var entry := {"area": "language", "id": lang, "title": str(data.get("name", lang)), "data": data}
	var manifest := {"format": DmcPack.FORMAT, "format_version": DmcPack.FORMAT_VERSION, "id": "language-" + lang, "title": str(data.get("name", lang)),
		"author": "Table Imp", "version": str(data.get("version", App.VERSION)), "description": "", "license": {"spdx": "GPL-3.0-or-later", "name": "", "url": ""},
		"attribution": "", "created": Store.now_iso(), "cover": "", "counts": {"language": 1},
		"entries": [{"area": "language", "id": lang, "title": entry["title"], "file": "language/%s.json" % lang}], "media": {}, "refs": {}, "changes": ""}
	return DmcPack.write(path, manifest, {"language/%s.json" % lang: JSON.stringify(entry, "\t")})


## Every English key of the app, by module (res://core/i18n_keys.json, made by tools/build_languages.gd).
static func english_keys() -> Dictionary:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(KEYS_PATH)) if FileAccess.file_exists(KEYS_PATH) else null
	return d if d is Dictionary else {}


## A translation template: every English key with an empty translation (or the one of `from_lang` when installed).
static func template(from_lang: String = "") -> Dictionary:
	var keys := english_keys()
	var known := messages(from_lang) if not from_lang.is_empty() else {}
	var modules := {}
	for m: Variant in keys:
		var mod := {}
		for k: Variant in keys[m]:
			mod[str(k)] = str(known.get(str(k), ""))
		modules[str(m)] = mod
	return {"format": TEMPLATE_FORMAT, "lang": "", "name": "", "app_version": App.VERSION,
		"help": "Fill in \"lang\" (e.g. \"fr\"), \"name\" (e.g. \"Français\") and the translations. Keep %s / %d placeholders; a key ending in ##… is the same English text with a context: translate only the part before ##.",
		"modules": modules}


## A filled template → language package data. -> {ok, data, error (English)}
static func data_from_template(path: String) -> Dictionary:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
	if not (d is Dictionary) or str((d as Dictionary).get("format", "")) != TEMPLATE_FORMAT:
		return {"ok": false, "data": {}, "error": "This is not a translation template."}
	var lang := str(d.get("lang", "")).strip_edges().to_lower()
	if lang.is_empty() or Store.safe_filename(lang) != lang or lang == I18n.DEFAULT:
		return {"ok": false, "data": {}, "error": "Fill in the language code (e.g. \"fr\") in the template."}
	return {"ok": true, "error": "", "data": {"lang": lang, "name": str(d.get("name", lang)), "version": str(d.get("app_version", App.VERSION)),
		"app_version": str(d.get("app_version", App.VERSION)), "modules": d.get("modules", {})}}

# ================================================================ the repository

## [{lang, name, version, download, size, sha256}] of the languages offered in the repository (await). [] = not reachable.
static func available() -> Array:
	var out: Array = []
	for e: Dictionary in await OfficialPacks.entries("language"):
		out.append({"lang": str(e.get("lang", "")), "name": str(e.get("title", e.get("lang", ""))), "version": str(e.get("version", "")),
			"app_version": str(e.get("app_version", e.get("version", ""))), "build": str(e.get("build", "")),
			"download": str(e.get("download", "")), "size": int(e.get("size", 0)), "sha256": str(e.get("sha256", ""))})
	return out


## Download and install a language from the repository (await). -> "" or an English error.
static func download(entry: Dictionary) -> String:
	var d: Dictionary = await OfficialPacks.download(entry)
	if not bool(d["ok"]):
		return "The language package could not be downloaded." if str(d["error"]).contains("could not be downloaded") else str(d["error"])
	var r := install_file(str(d["path"]), "official")
	DirAccess.remove_absolute(str(d["path"]))
	return str(r["error"])


## Official languages are fetched again (quietly) when they were made for another app version (after an app update: at
## every start until it worked, also on the day of an earlier check) or, at most once a day, when the repository has a
## rebuilt package for this app version (another build: fixed or new texts). -> the languages that were updated (await).
static func refresh_outdated() -> Array:
	if not refresh_due():
		return []
	# only official packages: the user's own translations (or one from a file) are never replaced by themselves
	var old := installed().filter(func(l: Dictionary) -> bool: return str(l["origin"]) == "official")
	var offered: Array = await available()
	if offered.is_empty():
		return []                          # not reachable: try again at the next start
	App.set_setting(CHECK_SETTING, Time.get_date_string_from_system())
	var done: Array = []
	for l: Dictionary in old:
		for e: Dictionary in offered:
			if str(e["lang"]) == str(l["lang"]) and is_outdated(l, e):
				if (await download(e)).is_empty():
					done.append(str(l["lang"]))
	return done


## Should the start look for newer official language packages? Yes when one was made for another app version (the app
## was updated: its texts are missing in that package, so it must not wait for tomorrow's check), else once a day.
## Packages from a file are never refreshed.
static func refresh_due() -> bool:
	var old := installed().filter(func(l: Dictionary) -> bool: return str(l["origin"]) == "official")
	if old.is_empty():
		return false
	if old.any(func(l: Dictionary) -> bool: return str(l["app_version"]) != App.VERSION):
		return true
	return str(App.get_setting(CHECK_SETTING, "")) != Time.get_date_string_from_system()


## Is an installed official package `l` older than the offered one `e` (available() entry)? Made for another app
## version and another package version is offered, or the same app version but another build (a rebuilt package; an
## installed package without build counts as older).
static func is_outdated(l: Dictionary, e: Dictionary) -> bool:
	if str(l.get("app_version", "")) != App.VERSION:
		return str(e.get("version", "")) != str(l.get("version", ""))
	var eb := str(e.get("build", ""))
	return str(e.get("app_version", "")) == App.VERSION and not eb.is_empty() and eb != str(l.get("build", ""))
