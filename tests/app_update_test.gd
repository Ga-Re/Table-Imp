extends Node
## App updates (app shell step 3).   tools/godot.sh -s res://tools/test.gd -- res://tests/app_update_test.gd
## Offline: versions, choosing a release, where it can install, the checksum, the disk image and the swap script.

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	_versions()
	_pick()
	_blocker()
	_checksum()
	await _stage()
	_swap()
	App.set_setting(AppUpdate.SETTING_DONE, App.VERSION)
	var once := AppUpdate.just_updated()
	check(str(once.get("version", "")) == App.VERSION and bool(once.get("ok", false)) and AppUpdate.just_updated().is_empty(), "\"updated\" once")
	App.set_setting(AppUpdate.SETTING_DONE, "99.0.0")
	App.set_setting(AppUpdate.SETTING_LAST, "2026-01-01")
	var failed := AppUpdate.just_updated()
	check(not bool(failed.get("ok", true)) and str(App.get_setting(AppUpdate.SETTING_LAST, "x")).is_empty(), "a failed swap is reported and offered again")
	App.set_setting(AppUpdate.SETTING_AUTO, false)
	check((await AppUpdate.check_at_start()).is_empty(), "no look at start when switched off")
	App.set_setting(AppUpdate.SETTING_AUTO, true)
	App.set_setting(AppUpdate.SETTING_LAST, Time.get_date_string_from_system())
	check((await AppUpdate.check_at_start()).is_empty(), "at most once a day")


func _versions() -> void:
	for c: Array in [["0.1.0", "0.1.0", 0], ["v0.2.0", "0.1.0", 1], ["0.1.9", "0.1.10", -1], ["1.0.0-beta.1", "1.0.0", -1],
			["1.0.0-beta.2", "1.0.0-beta.10", -1], ["1.0.0-alpha", "1.0.0-beta", -1], ["1.0.0-rc.1", "0.9.9", 1], ["1.0", "1.0.0", 0], ["1.0.0+build5", "1.0.0", 0]]:
		check(AppUpdate.compare(c[0], c[1]) == c[2], "compare %s %s = %d (%d)" % [c[0], c[1], c[2], AppUpdate.compare(c[0], c[1])])


func _rel(tag: String, pre: bool = false, dmg: bool = true, draft: bool = false) -> Dictionary:
	var assets: Array = [{"name": "notes.txt", "browser_download_url": "https://x/notes.txt"}]
	if dmg:
		assets.append({"name": "Table-Imp.dmg", "browser_download_url": "https://github.com/x/%s.dmg" % tag, "size": 100, "digest": "sha256:ABCDEF"})
	return {"tag_name": tag, "name": "Table Imp " + tag.substr(1), "body": "Changes of " + tag, "prerelease": pre, "draft": draft, "html_url": "https://github.com/x/" + tag, "assets": assets}


func _pick() -> void:
	var rels: Array = [_rel("v0.1.0"), _rel("v0.2.0"), _rel("v0.3.0"), _rel("v0.4.0", false, false), _rel("v0.5.0-beta.1", true), _rel("v0.9.0", false, true, true)]
	var u := AppUpdate.pick(rels, "0.1.0", false)
	check(u.get("version", "") == "0.3.0", "newest stable with a disk image (%s)" % u.get("version", ""))
	check(str(u.get("notes", "")).contains("Changes of v0.3.0") and str(u.get("notes", "")).contains("Changes of v0.2.0") and not str(u.get("notes", "")).contains("v0.1.0"), "changes of every newer version")
	check(str(u["notes"]).find("v0.3.0") < str(u["notes"]).find("v0.2.0"), "newest first")
	check(u["asset"]["sha256"] == "abcdef" and str(u["asset"]["url"]).ends_with("v0.3.0.dmg"), "asset and checksum")
	var p := AppUpdate.pick(rels, "0.1.0", true)
	check(p.get("version", "") == "0.5.0-beta.1" and bool(p["prerelease"]), "test versions when wanted")
	check(AppUpdate.pick(rels, "0.5.0", false).is_empty(), "nothing newer")
	check(AppUpdate.pick([{"x": 1}, "bad"], "0.1.0", true).is_empty(), "odd data is ignored")
	check(AppUpdate.pick([_rel("v0.2.0", false, false)], "0.1.0", false).is_empty(), "no disk image, no update")


func _blocker() -> void:
	check(not AppUpdate.install_blocker("Linux", true, "/x/Table Imp.app").is_empty(), "macOS only")
	check(not AppUpdate.install_blocker("macOS", false, "").is_empty(), "not from the source project")
	check(not AppUpdate.install_blocker("macOS", true, "/Volumes/Table Imp/Table Imp.app").is_empty(), "not from the disk image")
	check(not AppUpdate.install_blocker("macOS", true, "/private/var/folders/x/AppTranslocation/y/d/Table Imp.app").is_empty(), "not translocated")
	check(not AppUpdate.install_blocker("macOS", true, "/System/Table Imp.app").is_empty(), "not into a folder without write access")
	var dir := App.cache_dir("update_test")
	check(AppUpdate.install_blocker("macOS", true, dir.path_join("Table Imp.app")).is_empty(), "a writable folder is fine")
	check(AppUpdate.can_install() != "", "this test run cannot install (source project)")


func _checksum() -> void:
	var p := App.cache_dir("update_test").path_join("blob.bin")
	Store.write_text(p, "abc")
	check(AppUpdate.sha256_of(p) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "sha256")


func _fake_app(at: String, id: String, marker: String) -> void:
	Store.ensure_dir(at.path_join("Contents/MacOS"))
	Store.write_text(at.path_join("Contents/Info.plist"), """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>%s</string></dict></plist>""" % id)
	Store.write_text(at.path_join("Contents/MacOS/marker.txt"), marker)


func _stage() -> void:
	check(AppUpdate.has_diskutil_image() or OS.execute("/usr/sbin/diskutil", ["image", "attach", "--help"], [], true) != 0, "diskutil image is used where macOS has it")
	var real_verb := AppUpdate._image_verb
	for verb: int in ([1, 0] if AppUpdate.has_diskutil_image() else [0]):
		AppUpdate._image_verb = verb           # 1: diskutil image (new macOS), 0: hdiutil (older systems)
		await _stage_with(verb)
	AppUpdate._image_verb = real_verb


func _stage_with(verb: int) -> void:
	var dir := App.cache_dir("update_test")
	for case: Array in [[AppUpdate.BUNDLE_ID, true], ["org.example.other", false]]:
		var src := dir.path_join("src")
		OS.execute("/bin/rm", ["-rf", src, dir.path_join("img.dmg")])
		_fake_app(src.path_join("Table Imp.app"), case[0], "new")
		var code := OS.execute("/usr/bin/hdiutil", ["create", "-quiet", "-fs", "HFS+", "-volname", "Table Imp", "-srcfolder", src, "-format", "UDZO", dir.path_join("img.dmg")])
		check(code == 0, "test disk image made")
		var bundle := dir.path_join("Applications/Table Imp.app")
		Store.ensure_dir(bundle.get_base_dir())
		var r: Dictionary = await AppUpdate.stage(dir.path_join("img.dmg"), bundle)
		if case[1]:
			check(bool(r["ok"]) and FileAccess.get_file_as_string(str(r["staged"]).path_join("Contents/MacOS/marker.txt")) == "new", "[%d] staged next to the app (%s)" % [verb, str(r)])
		else:
			check(not bool(r["ok"]) and str(r["error"]).contains("another app"), "[%d] another app is refused (%s)" % [verb, str(r)])
		var mount := OS.get_environment("DMC_WORKSPACE").path_join("update").path_join("mount")
		check(not AppUpdate._is_mounted(mount) and not DirAccess.dir_exists_absolute(mount.path_join("Table Imp.app")), "[%d] disk image closed again" % verb)


func _swap() -> void:
	var dir := App.cache_dir("update_test").path_join("swap")
	OS.execute("/bin/rm", ["-rf", dir])
	var old := dir.path_join("Table Imp.app")
	var staged := dir.path_join(".Table Imp.update.app")
	_fake_app(old, AppUpdate.BUNDLE_ID, "old")
	_fake_app(staged, AppUpdate.BUNDLE_ID, "new")
	var log := dir.path_join("swap.log")
	var script := AppUpdate.write_swap_script()
	# a process id that has already ended: the script does not wait
	var code := OS.execute("/bin/zsh", [script, "999999", old, staged, "0", log])
	check(code == 0 and FileAccess.get_file_as_string(old.path_join("Contents/MacOS/marker.txt")) == "new", "swapped")
	check(not DirAccess.dir_exists_absolute(staged) and not DirAccess.dir_exists_absolute(dir.path_join(".Table Imp.old.app")), "nothing left over")
	check(FileAccess.get_file_as_string(log).contains("ok"), "logged")
	# the new app is missing: the old one is put back
	OS.execute("/bin/zsh", [script, "999999", old, staged, "0", log])
	check(FileAccess.get_file_as_string(old.path_join("Contents/MacOS/marker.txt")) == "new", "old app kept when the new one is missing")
	check(FileAccess.get_file_as_string(log).contains("could not move the new app in"), "failure logged")
