extends Node
## levels-fix R2-2 visual check: the scene editor's "Music & ambience" tab (German: "Klangspur", never "Ebene").
##   DMC_SHOT_OUT=/tmp/dmc-shots-w7-levels-fix/en_ tools/shot.sh campaigns /tmp/dmc-shots-w7-levels-fix/en_last.png 4 '{}' res://tests/levelsfix_audio_shot.gd
var OUT: String = OS.get_environment("DMC_SHOT_OUT") if OS.has_environment("DMC_SHOT_OUT") else "/tmp/dmc-shots-w7-levels-fix/"


func _find_view(node: Node) -> CampaignView:
	if node is CampaignView:
		return node
	for c in node.get_children():
		var v := _find_view(c)
		if v != null:
			return v
	return null


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String) -> void:
	await frames(16)
	await RenderingServer.frame_post_draw
	get_tree().root.get_texture().get_image().save_png(OUT + name + ".png")
	print("SNAP ", OUT + name)


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT.get_base_dir())
	await Library.wait_idle()
	var view := _find_view(get_tree().root)
	var seed: Dictionary = load("res://tests/campaign_shot_seed.gd").seed_all()
	await frames(10)
	view.select_scene(seed["scenes"]["entrance"])
	var tabs: TabContainer = view.detail_panel().find_children("*", "TabContainer", true, false)[0]
	tabs.current_tab = SceneDetailPanel.TAB_MUSIC
	await snap("audio_top")
	for sc in view.detail_panel().find_children("*", "ScrollContainer", true, false):
		var s := sc as ScrollContainer
		if s.is_visible_in_tree() and s.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
			s.scroll_vertical = int(s.get_v_scroll_bar().max_value * 0.5)
	await snap("audio_mid")
