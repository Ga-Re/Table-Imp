extends Node
## Reviewer driver (performance lens): Compendium with a big cached index (synthetic 12,000 rows in
## 2 sources): reload() (runs synchronously at app start), search(), type_counts(). Headless ok.

func ms(label: String, c: Callable, reps: int = 1) -> void:
	var t0 := Time.get_ticks_usec()
	for i in reps:
		c.call()
	print("COMP %-52s %8.2f ms" % [label, (Time.get_ticks_usec() - t0) / 1000.0 / reps])


func run() -> void:
	var types := ["spell", "monster", "item", "magic_item", "feat"]
	var words := ["Ancient", "Red", "Dragon", "Goblin", "Fire", "Bolt", "Sword", "Cloak", "Shadow", "Storm", "Giant", "Wyrmling", "Potion", "Ring"]
	var total := 0
	for s in 2:
		var sid := "bigsrc%d" % s
		Store.write_json(App.ws("compendium").path_join("sources").path_join(sid + ".json"), {"id": sid, "name": "Big %d" % s, "system": "dnd5e-2024", "license": "CC-BY-4.0", "enabled": true, "endpoints": []})
		var rows: Array = []
		for i in 6000:
			rows.append(["e%05d" % i, types[i % types.size()], "%s %s %s %d" % [words[i % 14], words[(i * 7 + 3) % 14], words[(i * 5 + 1) % 14], i], "Medium beast, unaligned - a short summary line for the list", ["cr:%d" % (i % 30), "school:evocation", "size:medium"], float(i % 30), i / 200])
		Store.write_json(App.ws("compendium").path_join("cache").path_join(sid).path_join("index.json"), {"v": Compendium.SCHEMA_VERSION, "rows": rows})
		Store.write_json(App.ws("compendium").path_join("cache").path_join(sid).path_join("meta.json"), {"count": rows.size(), "schema_version": Compendium.SCHEMA_VERSION, "lang": I18n.language})
		total += rows.size()
	print("COMP index.json bytes=", FileAccess.get_file_as_bytes(App.ws("compendium").path_join("cache/bigsrc0/index.json")).size())
	ms("Compendium.reload() (sync, runs in _ready at startup)", func() -> void: Compendium.reload())
	print("COMP rows=", Compendium.count(), " sources=", Compendium.sources().size())
	ms("  part: Store.read_json(index.json) x1", func() -> void: Store.read_json(App.ws("compendium").path_join("cache/bigsrc0/index.json")))
	ms("  part: _rebuild() (sort)", func() -> void: Compendium.call("_rebuild"))
	ms("search('') limit 100", func() -> void: Compendium.search(""), 5)
	ms("search('dragon') limit 100", func() -> void: Compendium.search("dragon"), 5)
	ms("search('red dra', [monster]) limit 100", func() -> void: Compendium.search("red dra", ["monster"]), 5)
	ms("search('zzz') (no hit, full scan)", func() -> void: Compendium.search("zzz"), 5)
	ms("search sort=num", func() -> void: Compendium.search("", [], 100, {"sort": "num"}), 2)
	ms("type_counts()", func() -> void: Compendium.type_counts(), 3)
	ms("count([monster])", func() -> void: Compendium.count(["monster"]), 3)
	ms("tag_values('cr:')", func() -> void: Compendium.tag_values("cr:"), 3)
