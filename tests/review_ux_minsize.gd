extends Node
## Reviewer (UX lens): combined minimum size of every main view vs. the content area at the minimum window size.
var failures := 0

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _widest(n: Node, depth: int, out: Array) -> void:
	# follow the child with the largest min width to name the culprit chain
	var best: Control = null
	for c in n.get_children():
		if c is Control and (c as Control).visible:
			if best == null or (c as Control).get_combined_minimum_size().x > best.get_combined_minimum_size().x:
				best = c
	if best != null and depth < 9:
		out.append("%s[%s]=%d" % [best.name, best.get_class(), int(best.get_combined_minimum_size().x)])
		_widest(best, depth + 1, out)

func run() -> void:
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(5)
	await Library.wait_idle()
	var d: Dictionary = (load("res://tests/campaign_shot_seed.gd") as GDScript).call("seed_all")
	var avail := Vector2(1100 - 216 - 1, 680)
	print("RV lang=", App.language(), " scale=", UI.scale, " content area at min window = ", avail)
	for def in Views.LIST:
		var id: String = def["id"]
		var args := {}
		var sc: Dictionary = d["scenes"]["entrance"]
		match id:
			"campaigns": args = {"campaign_id": d["campaign"]["id"], "session_id": d["sessions"][1]["id"], "scene_id": sc["id"]}
			"play": args = {"scene_id": sc["id"]}
			"map_editor": args = {"map_id": d["map_id"]}
			"people": args = {"character_id": d["characters"][1]["id"]}
		App.navigate(id, args)
		await _frames(12)
		var v: Control = main.get("_views")[id]
		var ms := v.get_combined_minimum_size()
		for c in v.get_children():
			if c is Control and (c as Control).visible:
				ms = ms.max((c as Control).get_combined_minimum_size())
		var flag := "OVERFLOW" if ms.x > avail.x or ms.y > avail.y else "ok"
		var chain: Array = []
		if flag == "OVERFLOW":
			_widest(v, 0, chain)
		print("RV %-13s min=%s %s %s" % [id, ms, flag, " > ".join(chain)])
