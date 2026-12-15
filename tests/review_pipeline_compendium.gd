extends Node
## Reviewer driver (pipeline lens): compendium (cached SRD 5.2) -> library enemy -> encounter -> play initiative.
const Render := preload("res://compendium/compendium_render.gd")
var failures := 0


func note(msg: String) -> void:
	print("R: " + msg)


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func _first(type: String, text: String) -> Dictionary:
	var rows := Compendium.search(text, [type], 5)
	return rows[0] if not rows.is_empty() else {}


func run() -> void:
	await Library.wait_idle()
	for s in Compendium.sources():
		note("source %s installed=%s count=%s counts=%s stale=%s license=%s needs_ack=%s" % [s["id"], str(s.get("installed")), str(s.get("count")), str(s.get("counts")), str(s.get("stale")), str(s.get("license")), str(s.get("needs_ack"))])
	note("type counts: %s" % str(Compendium.type_counts()))
	# ---- offline: a fetcher that always fails
	if OS.get_environment("DMC_REVIEW_SYNC") == "offline":
		Compendium.set_fetcher(func(_url: String, _opts: Variant = null) -> Dictionary: return {"ok": false, "status": 0, "error": "offline (review)", "text": "", "headers": {}})
		var before := Compendium.count()
		var sid := str(Compendium.sources()[0]["id"])
		Compendium.sync(sid, {"force": true})
		var t0 := Time.get_ticks_msec()
		while Compendium.is_syncing(sid) and Time.get_ticks_msec() - t0 < 60000:
			await get_tree().create_timer(0.2).timeout
		note("OFFLINE forced sync: result=%s; entries before=%d after=%d" % [str(Compendium.last_sync_result(sid)), before, Compendium.count()])
	elif OS.get_environment("DMC_REVIEW_SYNC") == "live":
		var sid2 := str(Compendium.sources()[0]["id"])
		var t1 := Time.get_ticks_msec()
		Compendium.sync(sid2, {})
		while Compendium.is_syncing(sid2) and Time.get_ticks_msec() - t1 < 240000:
			await get_tree().create_timer(0.5).timeout
		note("LIVE sync (%d ms): result=%s; count=%d syncing=%s" % [Time.get_ticks_msec() - t1, str(Compendium.last_sync_result(sid2)), Compendium.count(), str(Compendium.is_syncing(sid2))])
	# ---- renderers
	for q: Array in [["spell", "Fireball"], ["class", "Wizard"], ["species", "Dwarf"], ["monster", "Goblin"], ["magic_item", "Bag of Holding"], ["feat", "Alert"], ["background", "Acolyte"], ["condition", "Prone"]]:
		var row := _first(q[0], q[1])
		if row.is_empty():
			note("RENDER %s '%s': NOT FOUND" % q)
			continue
		var e := Compendium.get_entry(str(row["id"]))
		var md := Render.markdown(e, Compendium.get_source(str(e.get("source", ""))), true)
		var bb := Render.bbcode(e, Compendium.get_source(str(e.get("source", ""))))
		note("RENDER %s '%s' -> %s | summary=%s | md %d chars, bb %d chars" % [q[0], q[1], e.get("name"), str(row.get("summary")).left(90), md.length(), bb.length()])
		if q[1] in ["Fireball", "Wizard", "Dwarf"]:
			print("----- " + str(q[1]) + "\n" + md.left(1500) + "\n-----")
		for bad in ["<null>", "Null", "{ \"", "[{", "%s", "%d"]:
			if md.contains(bad):
				note("  SUSPICIOUS token '%s' in markdown of %s: …%s…" % [bad, e.get("name"), md.substr(maxi(0, md.find(bad) - 60), 160).replace("\n", " ")])
	# ---- monster -> library
	var grow := _first("monster", "Goblin Warrior")
	if grow.is_empty():
		grow = _first("monster", "Goblin")
	var ge := Compendium.get_entry(str(grow["id"]))
	var d: Dictionary = ge["data"]
	note("monster %s: data hp=%s ac=%s init_bonus=%s dex=%s cr=%s" % [ge["name"], str(d.get("hp")), str(d.get("ac")), str(d.get("init_bonus")), str((d.get("abilities", {}) as Dictionary).get("dex")), str(d.get("cr"))])
	var cv: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	add_child(cv)
	cv.size = Vector2(1600, 1000)
	await frames(6)
	cv.call("_add_to_library", str(ge["id"]))
	await frames()
	var citem := {}
	for it in Library.query({"kind": "creature"}):
		if str(it["name"]) == str(ge["name"]) and str(it["collection"]) != "starter":
			citem = it
	note("library creature: %s tags=%s source=%s" % [str(citem.get("id")), str(citem.get("tags")), str(citem.get("source"))])
	var cdoc := Library.load_doc(str(citem["id"]))
	note("creature doc: hp=%s ac=%s init_bonus=%s cr=%s speed=%s senses=%s traits=%d actions=%d compendium_id=%s" % [str(cdoc["hp"]), str(cdoc["ac"]), str(cdoc["init_bonus"]), str(cdoc["cr"]), str(cdoc["speed"]), str(cdoc["senses"]), (cdoc["traits"] as Array).size(), (cdoc["actions"] as Array).size(), str(cdoc["compendium_id"])])
	# add twice -> duplicate?
	cv.call("_add_to_library", str(ge["id"]))
	await frames()
	var n := 0
	for it in Library.query({"kind": "creature"}):
		if str(it["name"]) == str(ge["name"]) and str(it["collection"]) != "starter":
			n += 1
	note("after adding the same monster twice: %d library creatures with that name" % n)
	# ---- encounter entry in a scene
	var camp := Campaigns.create_campaign("C")
	var sess := Campaigns.create_session(str(camp["id"]), "S")
	var sc := Campaigns.create_scene(str(camp["id"]), str(sess["id"]), "Ambush")
	var map := Model.map("M", 2000, 2000)
	var mitem := Library.create_item("map", "M", {"doc": map})
	sc["map_id"] = mitem["id"]
	var entry := EncounterMath.entry_from_creature(citem, cdoc)
	entry["count"] = 3
	(sc["encounter"] as Array).append(entry)
	Campaigns.save_scene(sc)
	note("encounter entry: %s" % str(entry))
	Play.start_scene(sc)
	await frames(8)
	var out := Play.spawn_entry(entry, true, true)
	await frames()
	for c in Play.initiative.combatants:
		note("combatant %s init=%s bonus=%s hp=%s/%s ac=%s creature_id=%s token=%s" % [c["name"], str(c["init"]), str(c["init_bonus"]), str(c["hp"]), str(c["hp_max"]), str(c["ac"]), str(c["creature_id"]), str(c.get("token_id"))])
	var c0: Dictionary = Play.initiative.combatants[0]
	var sb := PlayPanel.stat_block_md(str(c0["creature_id"]), str(c0["compendium_id"]), "")
	print("----- STAT BLOCK (library creature)\n" + sb.left(1400) + "\n-----")
	# delete the library creature -> popup falls back to the compendium?
	Library.delete_item(str(citem["id"])) if Library.has_method("delete_item") else null
	await frames()
	var sb2 := PlayPanel.stat_block_md(str(c0["creature_id"]), str(c0["compendium_id"]), "")
	note("stat block after deleting the library creature: %d chars: %s" % [sb2.length(), sb2.left(120).replace("\n", " | ")])
	Play.stop()
	note("DONE")
