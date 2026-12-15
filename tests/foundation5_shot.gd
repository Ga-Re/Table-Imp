extends Node
## Shot driver (wave 5 foundation). F5_CASE selects the scenario:
##   min    window at the minimum size (1100x680 logical) -> sidebar auto-collapses; F5_VIEW = view to show
##   table  notes view with a note containing a Markdown table (rich view, grid rendering)
##   fold   prints the heights of a Collapsible while it expands and collapses (animation check)
##   welcome nothing (use with DMC_FIRST_RUN=1)


func run() -> void:
	var case := OS.get_environment("F5_CASE")
	match case:
		"min":
			await _min()
		"table":
			await _table()
		"fold":
			await _fold()
	for i in 10:
		await get_tree().process_frame


func _min() -> void:
	var seed: GDScript = load("res://tests/foundation_shot_seed.gd")
	var s: Node = seed.new()
	add_child(s)
	await s.call("run")
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	await get_tree().process_frame
	win.size = win.min_size
	for i in 20:
		await get_tree().process_frame
	var view := OS.get_environment("F5_VIEW")
	App.navigate(view if not view.is_empty() else "dashboard", {})
	for i in 20:
		await get_tree().process_frame
	print("F5 window size %s min %s scale %s" % [win.size, win.min_size, UI.scale])


func _table() -> void:
	var body := "## Loot\n\nThe chest holds:\n\n| Item | Value | Who |\n|:---|---:|:---:|\n| **Silver dagger** | 25 gp | Ann |\n| Potion of healing | 50 gp | `Vex` |\n| A very long description of a cursed amulet that wraps in its cell | 120 gp | – |\n\nAfter the table, a paragraph."
	var n := Notes.create_note("", "Loot table", {"body": body})
	App.navigate("notes", {"note_id": n["id"]})
	for i in 20:
		await get_tree().process_frame


func _fold() -> void:
	var content := UI.vbox([UI.label("line 1"), UI.label("line 2"), UI.label("line 3"), UI.label("line 4")])
	var box := UI.fold("Fold test", content, false)
	var host := PanelContainer.new()
	host.position = Vector2(400, 200)
	host.custom_minimum_size = Vector2(300, 0)
	host.add_child(box)
	get_tree().root.add_child(host)
	var col: Collapsible = null
	for c in box.find_children("*", "Collapsible", true, false):
		col = c
	await get_tree().process_frame
	var heights: Array = []
	col.expanded = true
	for i in 16:
		await get_tree().process_frame
		heights.append(int(col.size.y))
	print("F5 FOLD expand heights: ", heights)
	heights.clear()
	col.expanded = false
	for i in 16:
		await get_tree().process_frame
		heights.append(int(col.size.y))
	print("F5 FOLD collapse heights: ", heights)
	host.queue_free()
