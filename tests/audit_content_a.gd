extends "res://tests/audit_content_base.gd"
## UI audit part A: library, people (all tabs), generators, notes, wiki.
##   AUDIT_TAG=x C1_OUT=<dir> C1_SIZE=1440x900 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/audit_content_a.gd


func run() -> void:
	await setup_window()
	await Library.wait_idle()
	var only := OS.get_environment("AUDIT_ONLY")
	if only.is_empty() or only.contains("lib"):
		await go("library", {}, 2.0)
		await shot("library")
	if only.is_empty() or only.contains("ppl"):
		for t: String in ["players", "characters", "party", "npcs", "enemies"]:
			await go("people", {"tab": t}, 1.2)
			await shot("people_" + t)
	if only.is_empty() or only.contains("gen"):
		await go("generators", {"tab": "npc"}, 1.2)
		await shot("gen_npc")
		await go("generators", {"tab": "encounter"}, 1.2)
		await shot("gen_encounter")
	if only.is_empty() or only.contains("notes"):
		await go("notes", {}, 1.5)
		await shot("notes")
	if only.is_empty() or only.contains("wiki"):
		var ids := {}
		for l: String in FileAccess.get_file_as_string(out.path_join("ids.txt")).split("\n", false):
			ids[l.get_slice("=", 0)] = l.get_slice("=", 1)
		await go("wiki", {"world_id": str(ids.get("wid", ""))}, 1.5)
		await shot("wiki_home")
		await go("wiki", {"page_id": str(ids.get("town", ""))}, 1.5)
		await shot("wiki_page")
	finish()
