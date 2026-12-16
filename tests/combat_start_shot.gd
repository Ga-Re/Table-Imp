extends "res://tests/atlas_land_shot.gd"
## Visual driver for "Start a fight" (package 4): the window over a running scene in two designs.
##   C1_OUT=<dir> TT_LANG=de tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/combat_start_shot.gd


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	var fixture: Node = (load("res://tests/combat_start_test.gd") as GDScript).new()
	add_child(fixture)
	var cr: Dictionary = Library.create_item("creature", "Goblin", {"doc": {"name": "Goblin", "abilities": {"dex": 14}, "init_bonus": 2}})
	fixture.set("_creature_id", str(cr["id"]))
	await fixture.call("_start")
	App.navigate("play")
	await _frames(20)
	var pvs := get_tree().root.find_children("*", "PlayView", true, false)
	if pvs.is_empty():
		print("SHOT ERROR: no Play view")
		return
	var pv: Node = pvs[0]
	App.set_continuous("shot", true)
	I18n.setup("de")
	for id: String in ["standard", "infernal"]:
		AppLooks.apply(id)
		get_tree().root.theme = AppTheme.build()
		await _frames(5)
		var d: ConfirmationDialog = CombatStartDialog.open(pv)
		await _frames(5)
		var fs := d.find_children("*", "LineEdit", true, false)
		if not fs.is_empty():
			(fs[0] as LineEdit).text = "16"
		await snap("combat_start_" + id, d)     # the window is a window of its own
		print("SHOT saved combat_start_" + id)
		d.hide()
		d.queue_free()
		await _frames(3)
	AppLooks.apply("standard")
	get_tree().root.theme = AppTheme.build()
	App.set_continuous("shot", false)
	I18n.setup(I18n.DEFAULT)
