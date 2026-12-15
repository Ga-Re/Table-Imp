extends Node
## Visual i18n check of the map engine (driver for tools/shot.sh), English and German:
##   tools/shot.sh dashboard /tmp/dmc-shots-i18n-map/en.png 30 '{}' res://tests/map_shot_i18n.gd
##   DMC_WORKSPACE=<dir with settings.json {"language":"de"}> tools/shot.sh dashboard …/de.png 30 '{}' res://tests/map_shot_i18n.gd
## Shows the engine demo (help line, demo names, region / note gizmos) plus a map image whose
## asset is missing (placeholder text).


func run() -> void:
	OS.low_processor_usage_mode = false
	var holder := ColorRect.new()
	holder.color = Color("#101114")
	holder.set_anchors_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(holder)
	var demo: Control = (load("res://map/demo/map_demo.gd") as GDScript).new()
	holder.add_child(demo)
	for i in 6:
		await get_tree().process_frame
	var view: MapView = demo.get("view")
	var doc: Dictionary = demo.get("doc")
	var missing := Model.map_image("no-such-asset")
	missing["pos"] = [1900, 1500]
	doc["images"].append(missing)
	doc["fog"]["enabled"] = false
	doc["environment"]["darkness"] = 0.2
	view.set_map(doc)
	for i in 10:
		await get_tree().process_frame
