extends Node
## Screenshot driver (fresh workspace): first-run empty state, source manager with the preset gallery
## before anything is installed, "added but not loaded" state.
##   tools/shot.sh compendium /tmp/dmc-shots-compendium/zz.png 5 '{}' res://tests/compendium_shot_empty.gd

## Output folder: DMC_SHOT_OUT (default /tmp/dmc-shots-i18n-compendium). The language follows the
## workspace settings ({"language": "de"} in <DMC_WORKSPACE>/settings.json for German).
var OUT := OS.get_environment("DMC_SHOT_OUT") if not OS.get_environment("DMC_SHOT_OUT").is_empty() else "/tmp/dmc-shots-i18n-compendium"


func view() -> Control:
	for c in get_tree().root.get_children():
		var v: Variant = c.get("_views")
		if v is Dictionary and (v as Dictionary).has("compendium"):
			return v["compendium"]
	return null


func shot(step: String, wait: int = 8) -> void:
	for i in wait:
		await get_tree().process_frame
	OS.low_processor_usage_mode = false      # another view may have switched it back on: no redraw, no frame_post_draw
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(OUT)
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT.path_join(step + ".png"))
		print("SHOT step ", step)


func run() -> void:
	var v := view()
	await shot("01_first_run")
	v.call("_toggle_sources")
	await shot("02_sources_gallery_top")
	var sc: ScrollContainer = v.get("_sources_panel")
	sc.scroll_vertical = 100000
	await shot("03_sources_gallery_bottom")
	# installed but not loaded (no network: use a fetcher that never gets called)
	Compendium.add_preset("open5e-tob")
	Compendium.add_preset("5e-bits-2024")
	sc.scroll_vertical = 0
	await shot("04_sources_installed_unloaded")
	v.call("_toggle_sources")
	await shot("05_not_loaded")
	print("DRIVER empty done")
