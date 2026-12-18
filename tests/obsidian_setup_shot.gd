extends Node
## Screenshot driver: every page of the Obsidian setup.
##   tools/shot.sh notes <out.png> 2 '{}' res://tests/obsidian_setup_shot.gd   (env OBS_VAULT = a folder, OBS_OUT = a folder)

func run() -> void:
	Campaigns.create_campaign("Grauenfels")
	var content := ObsidianSetup.new()
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.add_child(center)
	var panel := UI.panel(UI.margin(content, 16), "")
	panel.custom_minimum_size = UI.sv(640, 0)
	center.add_child(panel)
	get_tree().root.add_child(dim)
	content.call("_build")
	content.call("_choose", OS.get_environment("OBS_VAULT"))
	for step in 5:
		if step == 4:
			content.call("_apply")
		else:
			content.call("_go", step)
		for i in 12:
			await get_tree().process_frame
		OS.low_processor_usage_mode = false      # an idle window never draws again otherwise
		RenderingServer.force_draw(false)
		get_tree().root.get_texture().get_image().save_png(OS.get_environment("OBS_OUT").path_join("step%d.png" % step))
	# the settings of the target that was just set up
	dim.queue_free()
	var edit := ObsidianSetup.new()
	edit.set("_target", NotesSync.targets()[0].duplicate(true))
	edit.set("_edit", true)
	var dim2 := ColorRect.new()
	dim2.color = Color(0, 0, 0, 0.6)
	dim2.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center2 := CenterContainer.new()
	center2.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim2.add_child(center2)
	var panel2 := UI.panel(UI.margin(edit, 16), "")
	center2.add_child(panel2)
	get_tree().root.add_child(dim2)
	edit.call("_build")
	for step in [0, 2]:
		edit.call("_go", step)
		for i in 12:
			await get_tree().process_frame
		OS.low_processor_usage_mode = false      # an idle window never draws again otherwise
		RenderingServer.force_draw(false)
		get_tree().root.get_texture().get_image().save_png(OS.get_environment("OBS_OUT").path_join("edit%d.png" % step))
	print("SHOT done")
