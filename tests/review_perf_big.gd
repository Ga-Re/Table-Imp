extends Node
## Reviewer driver (performance lens): big workspace (20k library items, 300 notes) latencies.
## Run with DMC_WORKSPACE pointing at a seeded workspace (see docs/reports/review-perf.md).

var _max_gap := 0
var _last := 0


func _process(_d: float) -> void:
	var now := Time.get_ticks_usec()
	if _last > 0:
		_max_gap = maxi(_max_gap, now - _last)
	_last = now


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func gap_reset() -> void:
	_max_gap = 0
	_last = Time.get_ticks_usec()


func mem() -> String:
	return "static=%.0fMB tex=%.0fMB nodes=%d objs=%d" % [OS.get_static_memory_usage() / 1048576.0,
		Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0,
		int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), int(Performance.get_monitor(Performance.OBJECT_COUNT))]


## Runs `c`, then lets the app settle for `sec`; prints the synchronous call time and the longest
## main-loop gap (stall) in that window.
func step(label: String, c: Callable, sec: float = 2.0) -> void:
	await get_tree().process_frame
	gap_reset()
	var t0 := Time.get_ticks_usec()
	c.call()
	var call_ms := (Time.get_ticks_usec() - t0) / 1000.0
	await _wait(sec)
	print("BIG %-44s call=%8.1f ms  longest_stall=%8.1f ms  %s" % [label, call_ms, _max_gap / 1000.0, mem()])


func _find(n: Node, cls: String) -> Node:
	if n.get_script() != null and (n.get_script() as Script).get_global_name() == cls:
		return n
	for c in n.get_children(true):
		var r := _find(c, cls)
		if r != null:
			return r
	return null


func run() -> void:
	gap_reset()
	var t0 := Time.get_ticks_msec()
	print("BIG driver start uptime=%d ms loaded=%s %s" % [t0, Library.is_loaded(), mem()])
	await Library.wait_idle()
	print("BIG library idle after +%d ms (uptime %d) items=%d notes=%d longest_stall=%.1f ms %s" % [Time.get_ticks_msec() - t0, Time.get_ticks_msec(), Library.item_count(), Notes.list_notes().size(), _max_gap / 1000.0, mem()])
	await _wait(1.0)
	await step("navigate library (first)", func() -> void: App.navigate("library", {}), 3.0)
	var main := get_tree().root.get_node("Main")
	var lv: Node = main.get("_views")["library"]
	var br: AssetBrowser = lv.get("_browser")
	print("BIG library list rows=", br.list.item_count)
	await step("search 'torch' (set_text)", func() -> void: br.set_text("torch"))
	print("BIG   rows=", br.list.item_count)
	await step("search 'torch oak 12'", func() -> void: br.set_text("torch oak 12"))
	await step("clear search", func() -> void: br.set_text(""))
	await step("tag filter ['oak']", func() -> void: br.set_tags(["oak"]))
	print("BIG   rows=", br.list.item_count)
	await step("tag filter reset", func() -> void: br.set_tags([]))
	await step("scroll to 50%", func() -> void: br.list.get_v_scroll_bar().value = br.list.get_v_scroll_bar().max_value * 0.5)
	await step("scroll to 90%", func() -> void: br.list.get_v_scroll_bar().value = br.list.get_v_scroll_bar().max_value * 0.9)
	await step("view mode list", func() -> void: br.set_view_mode("list"))
	await step("view mode grid", func() -> void: br.set_view_mode("grid"))
	await step("icon size 160", func() -> void: br.set_icon_size(160))
	var ids := br.listed_ids()
	await step("set_favorite one item", func() -> void: Library.set_favorite(ids[5000], true), 1.0)
	await step("Library.flush() after 1 change", func() -> void: Library.flush(), 1.0)
	await step("rename 1 item (save_item)", func() -> void:
		var it := Library.get_item(ids[6000]); it["name"] = "Renamed thing"; Library.save_item(it), 1.0)
	await step("auto flush window (4s)", func() -> void: pass, 4.0)
	await step("add_tags to 2000 items", func() -> void: Library.add_tags(Array(ids.slice(0, 2000)), ["bulk"]), 4.0)
	await step("lib_view rail refresh (kind=sound)", func() -> void: br.set_filter({"kinds": ["sound"]}), 2.0)
	await step("back to all", func() -> void: br.set_filter({}), 2.0)
	await step("navigate notes (first)", func() -> void: App.navigate("notes", {}), 3.0)
	await step("Notes.rescan()", func() -> void: Notes.rescan(), 2.0)
	var notes := Notes.list_notes()
	await step("Notes.save_note (1 note)", func() -> void:
		var n := Notes.get_note(str(notes[10]["id"])); n["body"] = str(n["body"]) + "\nmore"; Notes.save_note(n), 2.0)
	await step("navigate map_editor (first)", func() -> void: App.navigate("map_editor", {"new": true}), 4.0)
	await step("navigate campaigns", func() -> void: App.navigate("campaigns", {}), 2.0)
	await step("navigate people", func() -> void: App.navigate("people", {}), 2.0)
	await step("navigate play", func() -> void: App.navigate("play", {}), 2.0)
	await step("navigate compendium", func() -> void: App.navigate("compendium", {}), 2.0)
	await step("navigate library (again)", func() -> void: App.navigate("library", {}), 2.0)
	await step("navigate dashboard", func() -> void: App.navigate("dashboard", {}), 2.0)
	print("BIG end ", mem())
