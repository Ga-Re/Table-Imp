extends "res://tests/atlas_land_shot.gd"
## Visual driver: the "More languages" dialog (an installed test language, the repository list).
##   C1_OUT=<dir> C1_SIZE=1800x1080 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/language_shot.gd


func run() -> void:
	App.set_continuous("language_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	LanguagePacks.install_data({"lang": "fr", "name": "Français", "version": "0.1.0", "app_version": App.VERSION, "modules": {"app": {"Settings": "Paramètres"}}})
	await get_tree().create_timer(0.4).timeout
	App.navigate("settings", {"tab": "general"})
	await get_tree().create_timer(5.0).timeout
	await snap("l1_general")
	LanguageDialog.open(get_tree().root)
	await get_tree().create_timer(5.0).timeout
	var dlgs := get_tree().root.find_children("*", "AcceptDialog", true, false)
	await snap("l2_dialog", (dlgs.back() as Window) if not dlgs.is_empty() else null)
	LanguagePacks.remove("fr")
