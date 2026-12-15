extends "res://tests/atlas_land_shot.gd"
## Visual driver: Settings → About with the updates card, and the update dialog (sample release data, no network).
##   C1_OUT=<dir> C1_SIZE=1800x1080 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/update_shot.gd


func run() -> void:
	App.set_continuous("update_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	AppUpdate.found = AppUpdate.pick([
		{"tag_name": "v0.3.0", "name": "Table Imp 0.3.0", "prerelease": false, "body": "### New\n- **Icon packages:** choose the icons separately from the design.\n- Nine new designs.\n\n### Fixed\n- The calendar remembers the last month.",
			"assets": [{"name": "Table-Imp.dmg", "browser_download_url": "https://example.org/x.dmg", "size": 74000000, "digest": "sha256:00"}]},
		{"tag_name": "v0.2.0", "name": "Table Imp 0.2.0", "prerelease": false, "body": "### New\n- **Language packages:** English is built in, other languages can be downloaded.\n- **App updates** from the project page.",
			"assets": [{"name": "Table-Imp.dmg", "browser_download_url": "https://example.org/y.dmg", "size": 74000000, "digest": "sha256:00"}]}], App.VERSION, false)
	await get_tree().create_timer(0.4).timeout
	App.navigate("settings", {"tab": "about"})
	await get_tree().create_timer(5.0).timeout
	await snap("u1_about")
	UpdateDialog.open(get_tree().root, AppUpdate.found)
	await get_tree().create_timer(1.5).timeout
	var dlgs := get_tree().root.find_children("*", "AcceptDialog", true, false)
	await snap("u2_dialog", (dlgs.back() as Window) if not dlgs.is_empty() else null)
