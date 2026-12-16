extends Node
## Package 1, task 8: party count and average level agree everywhere (retired characters do not count); the campaign's
## party tab lists every character once; an encounter row linked to a library creature takes its CR; an encounter
## without any CR is rated "unknown", not "low".   tools/godot.sh -s res://tools/test.gd -- res://tests/encounter_party_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	I18n.setup("en")
	var c := Campaigns.create_campaign("Party count")
	c["system"] = "dnd5e-2024"
	for def: Array in [["Ada", 3], ["Bo", 5], ["Cy", 4], ["Old", 10]]:
		var ch := Model.character(str(def[0]))
		ch["level"] = def[1]
		if def[0] == "Old":
			ch["status"] = "retired"
		Campaigns.save_character(ch)
		(c["character_ids"] as Array).append(ch["id"])
	Campaigns.save_campaign(c)
	var cid := str(c["id"])

	# one shared function: the active party
	var party: Array = CampaignOps.party_of(cid)
	check(party.size() == 3, "party_of: 3 active characters (got %d)" % party.size())
	check(EncounterMath.party_levels(cid).size() == 3, "encounter budget counts the same 3 characters")

	# overview and party tab of the campaign page show 3 characters and avg. level 4
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(5)
	var all := ""
	var names := 0
	for tab: String in ["overview", "party"]:
		App.navigate("campaigns", {"campaign_id": cid, "tab": tab})
		await _frames(8)
		var cv: Node = main.get("_views")["campaigns"]
		for l in cv.find_children("*", "Label", true, false):
			if (l as Label).is_visible_in_tree():
				all += (l as Label).text + "\n"
		if tab == "party":
			for b in cv.find_children("*", "Button", true, false):
				if (b as Button).is_visible_in_tree() and (b as Button).text.begins_with("Ada"):
					names += 1
	check(all.contains("3 characters") and not all.contains("4 characters"), "campaign page counts 3 characters")
	check(all.contains("avg. level 4"), "campaign page: avg. level 4 (3, 5, 4)")
	check(names == 1, "party tab lists Ada once (found %d)" % names)
	main.queue_free()
	await _frames(2)

	# CR from the linked library creature
	var cdoc := Model.creature("Ogre")
	cdoc["cr"] = "2"
	var item := Library.create_item("creature", "Ogre", {"doc": cdoc})
	var e := Model.encounter_entry("Ogre")
	e["creature_id"] = str(item["id"])
	e["cr"] = ""
	check(EncounterMath.entry_cr(e) == "2", "linked creature gives CR 2 (got “%s”)" % EncounterMath.entry_cr(e))
	var r := EncounterMath.rate([e], EncounterMath.party_levels(cid), "dnd5e-2024")
	check(int(r["xp"]) > 0, "linked ogre counts XP (got %d)" % int(r["xp"]))
	check(str(r["label"]) != "Unknown##difficulty", "linked ogre: difficulty is known")

	# no CR at all: unknown, not low
	var x := Model.encounter_entry("Strange shadow")
	x["cr"] = ""
	var r2 := EncounterMath.rate([x], EncounterMath.party_levels(cid), "dnd5e-2024")
	check(str(r2["label"]) == "Unknown##difficulty", "only rows without CR: difficulty unknown (got “%s”)" % r2["label"])
	check(EncounterGen.difficulty_label("unknown") == I18n.t("Unknown##difficulty"), "generator label for unknown")
	I18n.setup("de")
	check(I18n.t("Unknown##difficulty") == "Unbekannt", "German: Unbekannt")
	I18n.setup(I18n.DEFAULT)
