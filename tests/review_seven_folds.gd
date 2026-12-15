extends Node
## Reviewer (seven): toggle every Collapsible in every view (windowed) and check mid-tween / end sizes.
var failures := 0

func _f(n: int = 1) -> void:
	for i in n:
		await get_tree().process_frame

func note(m: String) -> void:
	print("RV: " + m)

func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout

func _label(c: Collapsible) -> String:
	var s := RvSeven.all_nodes(c).filter(func(n: Node) -> bool: return (n is Label or n is Button) and not str(n.get("text")).is_empty())
	var txt := str(s[0].get("text")).left(24) if not s.is_empty() else "-"
	var p: Node = c
	var owner_script := "?"
	while p != null:
		if p.get_script() != null and p.get_script() != c.get_script():
			owner_script = (p.get_script() as Script).resource_path.get_file()
			break
		p = p.get_parent()
	return "%s[%s]" % [owner_script, txt]

func run() -> void:
	App.set_continuous("rv_seven", true)
	await Library.wait_idle()
	var seed_script: GDScript = load("res://tests/campaign_shot_seed.gd")
	var d: Dictionary = seed_script.call("seed_all")
	var sc: Dictionary = d["scenes"]["entrance"]
	var n := Notes.create_note(str(d["campaign"]["id"]), "Fold note", {"body": "x [[Hausregeln]]"})
	await _f(5)
	var tour := [
		["dashboard", {}], ["campaigns", {"campaign_id": d["campaign"]["id"], "session_id": d["sessions"][1]["id"], "scene_id": sc["id"]}],
		["play", {"scene_id": sc["id"]}], ["map_editor", {"map_id": d["map_id"]}], ["asset_editor", {"new": true}],
		["library", {}], ["people", {"character_id": d["characters"][1]["id"]}], ["notes", {"note_id": n["id"]}],
		["compendium", {}], ["market", {}], ["settings", {}],
	]
	var shot_i := 0
	for step: Array in tour:
		App.navigate(step[0], step[1])
		await _f(25)
		var view: Node = null
		for v: Node in get_tree().root.find_children("*", "Control", true, false):
			if v.name == str(step[0]).to_pascal_case():
				view = v
				break
		var cols: Array = get_tree().root.find_children("*", "Collapsible", true, false).filter(func(c: Collapsible) -> bool:
			return c.get_parent() != null and (c.get_parent() as Control).is_visible_in_tree())
		note("== %s: %d collapsibles" % [step[0], cols.size()])
		var done := 0
		for c: Collapsible in cols:
			if not is_instance_valid(c) or done >= 14:
				continue
			done += 1
			var ax := 1 if c.vertical else 0
			var was := c.is_expanded()
			var s0: float = c.size[ax] if c.visible else 0.0
			c.expanded = not was
			await _wait(0.07)
			var mid: float = c.size[ax] if c.visible else 0.0
			if shot_i < 6 and s0 > 150.0:
				shot_i += 1
				await RenderingServer.frame_post_draw
				get_tree().root.get_texture().get_image().save_png("/tmp/dmc-review-seven/fold_mid_%d_%s.png" % [shot_i, step[0]])
			await _wait(0.35)
			var s1: float = c.size[ax] if c.visible else 0.0
			var need := 0.0
			for ch in c.get_children():
				if ch is Control and (ch as Control).visible:
					need = maxf(need, (ch as Control).get_combined_minimum_size()[ax])
			var issues := []
			var lo := minf(s0, s1)
			var hi := maxf(s0, s1)
			if hi - lo > 12.0 and not (mid > lo + 1.0 and mid < hi - 1.0):
				issues.append("NOT ANIMATED (mid %.0f)" % mid)
			if c.is_expanded() and s1 < need - 1.0:
				issues.append("CLIPPED after expand: size %.0f < content min %.0f" % [s1, need])
			if not c.is_expanded() and c.visible:
				issues.append("still visible after collapse (%.0f)" % s1)
			c.expanded = was
			await _wait(0.4)
			var s2: float = c.size[ax] if c.visible else 0.0
			if absf(s2 - s0) > 1.5:
				issues.append("size after round trip %.0f != %.0f" % [s2, s0])
			if was and s2 < need - 1.0:
				issues.append("CLIPPED after round trip: %.0f < %.0f" % [s2, need])
			note("  %s %s %s: %.0f -> mid %.0f -> %.0f -> back %.0f  %s" % [_label(c), "V" if c.vertical else "H", "open" if was else "closed", s0, mid, s1, s2, "  ISSUE: " + "; ".join(issues) if not issues.is_empty() else ""])
