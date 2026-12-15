extends Node
## Visual driver: C1_OUT=<dir> tools/shot.sh library <dir>/end.png 5 '{}' res://tests/live_preview_shot.gd  (master bus muted)

var out := OS.get_environment("C1_OUT")


func run() -> void:
	AudioServer.set_bus_mute(0, true)
	App.set_continuous("design_shot", true)
	await Library.wait_idle()
	for id: String in ["starter-asset-fackel", "starter-asset-lagerfeuer", "starter-asset-kerze"]:
		App.navigate("library", {"item_id": id})
		await get_tree().create_timer(2.0).timeout
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(out.path_join(id + ".png"))
	var p: LibLivePreview = get_tree().root.find_children("*", "LibLivePreview", true, false)[0]
	App.navigate("library", {"item_id": "starter-asset-fackel"})
	await get_tree().create_timer(1.0).timeout
	Store.write_text(out.path_join("sound.txt"), "playing=%s gain=%s" % [p.composite().sounds[0].is_playing(), p.composite().sounds[0].current_gain()])
	p._open_large()
	await get_tree().create_timer(2.0).timeout
	await RenderingServer.frame_post_draw
	for w: LibLivePreview in get_tree().root.find_children("*", "LibLivePreview", true, false):
		if w != p:
			w.get_window().get_texture().get_image().save_png(out.path_join("large.png"))
