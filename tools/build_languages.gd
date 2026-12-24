extends Node
## Builds the language packages of the repository from the module catalogs (res://<module>/i18n_<lang>.gd):
##   tools/godot.sh -s res://tools/test.gd -- res://tools/build_languages.gd   (runs like a test: the app's autoloads are there)
## Writes
##   core/i18n_keys.json                       every English key by module (the app's translation template uses it)
##   official-packages/language-<lang>.timp    one language package per catalog language (not English)
##   official-packages/index.json              its "language" entries (download URL, size, sha256, version, app_version, build);
##                                             the other entries (designs, icons, compendium packages) stay as they are
## Run it before a release; the packages are pushed with the release.
## DMC_PACKS_OUT=<folder> writes everything there instead (to compare first).
## Only the keys (core/i18n_keys.json, e.g. after new strings; the release files stay as they are):
##   LANG_KEYS_ONLY=1 tools/godot.sh -s res://tools/test.gd -- res://tools/build_languages.gd

const RAW := "https://raw.githubusercontent.com/Ga-Re/Table-Imp/main/official-packages/"


var failures := 0


func run() -> void:
	var keys := {}
	var langs := {}
	for m: String in I18n.MODULES:
		for f in DirAccess.get_files_at("res://%s" % m):
			if f.begins_with("i18n_") and f.ends_with(".gd"):
				langs[f.trim_prefix("i18n_").trim_suffix(".gd")] = true
				var script: Variant = load("res://%s/%s" % [m, f])
				var data: Variant = (script as GDScript).get_script_constant_map().get("DATA") if script is GDScript else null
				if data is Dictionary:
					if not keys.has(m):
						keys[m] = []
					for k: Variant in data:
						if not (keys[m] as Array).has(str(k)):
							(keys[m] as Array).append(str(k))
	for m: Variant in keys:
		(keys[m] as Array).sort()
	var official := ProjectSettings.globalize_path("res://official-packages")
	var out_dir := OS.get_environment("DMC_PACKS_OUT") if not OS.get_environment("DMC_PACKS_OUT").is_empty() else official
	Store.ensure_dir(out_dir)
	Store.write_json(ProjectSettings.globalize_path(LanguagePacks.KEYS_PATH) if out_dir == official else out_dir.path_join(LanguagePacks.KEYS_PATH.get_file()), keys)
	if OS.get_environment("LANG_KEYS_ONLY") == "1":
		print("LANG keys only: %d modules" % keys.size())
		return
	var index_path := out_dir.path_join("index.json")
	var index: Variant = Store.read_json(index_path if FileAccess.file_exists(index_path) else official.path_join("index.json"), {})
	if not (index is Dictionary):
		index = {}
	var entries: Array = ((index as Dictionary).get("entries", []) as Array).filter(func(e: Variant) -> bool: return not (e is Dictionary and str(e.get("type", "")) == "language"))
	for lang: String in langs:
		var data := LanguagePacks.data_from_source(lang)
		var file := "language-%s.timp" % lang
		var path := out_dir.path_join(file)
		var err := LanguagePacks.write_package(data, path)
		if not err.is_empty():
			print("LANG FAIL %s: %s" % [lang, err])
			failures += 1
			continue
		var bytes := FileAccess.get_file_as_bytes(path)
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_SHA256)
		ctx.update(bytes)
		# build: fingerprint of the translations – a rebuilt package for the same app version reaches installed apps
		entries.append({"title": str(data["name"]), "type": "language", "lang": lang, "version": str(data["version"]),
			"app_version": str(data["app_version"]), "build": str(data["build"]),
			"download": RAW + file, "size": bytes.size(), "sha256": ctx.finish().hex_encode()})
		var n := 0
		for m: Variant in data["modules"]:
			n += (data["modules"][m] as Dictionary).size()
		print("LANG %s: %d translations, %d bytes" % [lang, n, bytes.size()])
	index["entries"] = entries
	Store.write_json(index_path, index)
	print("LANG keys: %d modules" % keys.size())
