extends "res://tests/atlas_land_shot.gd"
## Visual driver: Settings → Accounts (not connected / connected), "My packages" with "Publish on GitHub", the publish
## dialog. The connection is faked in the isolated settings (no keychain); the repository list stays empty (no request
## with a real token).
##   C1_OUT=<dir> C1_SIZE=1800x1080 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/github_shot.gd


func run() -> void:
	App.set_setting("developer_mode", true)      # Accounts, "My packages" and "Publish on GitHub" show only then
	App.set_continuous("github_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	await get_tree().create_timer(1.0).timeout
	App.navigate("settings", {"tab": "accounts"})
	await get_tree().create_timer(4.0).timeout
	await snap("g1_accounts")
	SyncSecrets.put(GitHubAccount.SECRET_ID, "token", "ghp_shot")
	App.set_setting(GitHubAccount.SETTING_LOGIN, "someone")
	App.set_setting(GitHubAccount.SETTING_KIND, "classic")
	App.navigate("dashboard")
	await get_tree().create_timer(0.3).timeout
	var view: Node = get_tree().root.find_children("Settings", "", true, false)[0]
	view.queue_free()
	await get_tree().process_frame
	var main: Node = get_tree().root.find_children("*", "", false, false).filter(func(n: Node) -> bool: return n.has_method("_build_welcome"))[0]
	(main.get("_views") as Dictionary).erase("settings")
	App.navigate("settings", {"tab": "accounts"})
	await get_tree().create_timer(1.0).timeout
	await snap("g2_connected")
	var nid := str(NpcStore.create("Mara", {"occupation": "Peddler"})["id"])
	var path := App.cache_dir("gh_shot").path_join("mara.timp")
	Packages.build(path, {"title": "Mara the Peddler", "author": "someone", "version": "1.0", "license": {"spdx": "CC-BY-4.0"}, "description": "A peddler NPC."}, [["npcs", nid]])
	App.navigate("market", {"tab": "packages"})
	await get_tree().create_timer(1.5).timeout
	await snap("g3_my_packages")
	PkgPublishDialog.open(get_tree().root, path)
	await get_tree().create_timer(3.0).timeout
	var dlgs := get_tree().root.find_children("*", "AcceptDialog", true, false)
	await snap("g4_publish", (dlgs.back() as Window) if not dlgs.is_empty() else null)
