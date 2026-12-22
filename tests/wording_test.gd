extends Node
## Package 1, task 9: one German wording. No "Spielerbildschirm", "Sitzungsprotokoll", English leftovers ("Theater of
## the Mind", "Recap", "SL-Mitte"), no "(e)" / "(s)" count forms, one greeting. "Universal VTT" stays (file format).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wording_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	var cat := I18n.catalog("de")
	var banned := ["Spielerbildschirm", "Sitzungsprotokoll", "Session-Log", "Theater of the Mind", "Recap", "SL-Mitte"]
	var bracket := RegEx.create_from_string("[A-Za-zÄÖÜäöüß]\\((e|en|n|er|s)\\)")
	var greetings := PackedStringArray()
	for key: String in cat:
		var v := str(cat[key])
		for w: String in banned:
			check(not v.contains(w), "“%s” in: %s" % [w, v])
		var m := bracket.search(v.replace("http(s)", "http"))
		check(m == null, "count form “%s” in: %s" % [m.get_string() if m != null else "", v])
		if v.begins_with("Willkommen,") and not v.contains("Table Imp") and not greetings.has(v):
			greetings.append(v)
	check(greetings.size() == 1, "one greeting, found: %s" % " | ".join(greetings))
	check(str(cat.get("Welcome back, Dungeon Master.", "")) == "Willkommen, Spielleitung!", "dashboard greets “Willkommen, Spielleitung!” (%s)" % cat.get("Welcome back, Dungeon Master.", ""))
	check(not cat.has("Welcome, Game Master!") or str(cat["Welcome, Game Master!"]) == "Willkommen, Spielleitung!", "campaigns greet the same (%s)" % cat.get("Welcome, Game Master!", ""))
