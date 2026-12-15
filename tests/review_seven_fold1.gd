extends Node
var failures := 0
func run() -> void:
	App.set_continuous("rv_seven", true)
	for i in 20: await get_tree().process_frame
	for v: Node in get_tree().root.find_children("*", "VBoxContainer", true, false):
		if not v.has_meta("collapsible") or not (v as Control).is_visible_in_tree():
			continue
		var c: Collapsible = v.get_meta("collapsible")
		var head: Button = v.get_meta("header")
		for round in 2:
			var was := c.is_expanded()
			head.pressed.emit()
			var sizes := []
			for i in 14:
				await get_tree().process_frame
				sizes.append(roundi(c.size.y) if c.visible else 0)
			print("RV: fold '%s' %s via header click, height per frame: %s" % [head.text, "collapse" if was else "EXPAND", str(sizes)])
