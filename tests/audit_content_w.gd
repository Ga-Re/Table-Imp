extends "res://tests/audit_content_base.gd"
## UI audit: the first-start page (run with DMC_FIRST_RUN=1 so App.configured is false).


func run() -> void:
	await setup_window()
	await get_tree().create_timer(4.0).timeout
	await shot("welcome")
	for n: Node in get_tree().root.find_children("*", "CenterContainer", true, false):
		var c := n as CenterContainer
		if c.is_visible_in_tree() and c.get_child_count() > 0:
			var m := (c.get_child(0) as Control).get_combined_minimum_size()
			report.append("welcome card min %s viewport %s %s" % [str(m), str(get_viewport().get_visible_rect().size),
				"OVERFLOW" if m.y > get_viewport().get_visible_rect().size.y or m.x > get_viewport().get_visible_rect().size.x else "ok"])
	finish()
