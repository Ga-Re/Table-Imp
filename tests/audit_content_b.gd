extends "res://tests/audit_content_base.gd"
## UI audit part B: compendium, marketplace (4 tabs), settings (8 tabs).
##   AUDIT_TAG=x C1_OUT=<dir> C1_SIZE=1440x900 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/audit_content_b.gd


func run() -> void:
	await setup_window()
	var only := OS.get_environment("AUDIT_ONLY")
	if only.is_empty() or only.contains("comp"):
		await go("compendium", {}, 1.5)
		await shot("compendium")
		await go("compendium", {"tab": "sources"}, 1.2)
		await shot("compendium_sources")
	if only.is_empty() or only.contains("market"):
		await go("market", {}, 1.5)
		await shot("market_browse")
		for t: String in ["downloads", "sources", "packages"]:
			await go("market", {"tab": t}, 1.0)
			await shot("market_" + t)
	if only.is_empty() or only.contains("set"):
		for t: String in ["general", "appearance", "table", "devices", "notes", "content", "accounts", "about"]:
			await go("settings", {"tab": t}, 2.5 if t == "appearance" else 0.8)
			await shot("settings_" + t)
	finish()
