extends Node
## Visual driver (Settings → Appearance: design, colour, ornament and icons in one block with a pending preview):
##   tools/shot.sh settings /tmp/dmc-shots-look/end.png 5 '{"tab":"appearance"}' res://tests/appearance_shot.gd

const OUT := "/tmp/dmc-shots-look"


func snap(name: String) -> void:
	await get_tree().create_timer(1.2).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(OUT.path_join(name + ".png"))


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	App.set_language("de")
	App.set_continuous("look_shot", true)
	App.navigate("settings", {"tab": "appearance"})
	await get_tree().create_timer(2.5).timeout
	var v: Node = get_tree().root.find_children("*", "", true, false).filter(func(n: Node) -> bool:
		return n.get_script() != null and str((n.get_script() as Script).resource_path).ends_with("settings_view.gd"))[0]
	await snap("1_in_use")
	var opts: Control = v.get("_look_opts")
	for b: Button in opts.find_child("Accent", true, false).get_children().filter(func(c: Node) -> bool: return c is Button and c.has_meta("accent")):
		if str(b.get_meta("accent")) == "#b493f0":
			b.pressed.emit()
	var orn := opts.find_child("Ornament", true, false) as OptionButton
	UI.option_select(orn, "off")
	orn.item_selected.emit(orn.selected)
	await snap("2_pending")
	print("in use still: ", AppLooks.current, " ", AppLooks.accent_of(AppLooks.current), " ", AppDesign.level)
	v.call("_pick", "dwarvish" if AppLooks.choices().any(func(c: Array) -> bool: return str(c[1]) == "dwarvish") else str(AppLooks.choices()[1][1]))
	await snap("3_other_design")
	App.set_continuous("look_shot", false)
