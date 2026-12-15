extends RefCounted
## Realistic demo data for the visual drivers of campaign/ and people/ (tests/*_shot_*.gd).
## Usage:  var d: Dictionary = load("res://tests/campaign_shot_seed.gd").seed_all()
## Returns {campaign, sessions: [..], scenes: {key: scene}, players: [..], characters: [..]}.


static func _first(filter: Dictionary) -> String:
	var ids := Library.query_ids(filter)
	return str(ids[0]) if ids.size() > 0 else ""


static func seed_people() -> Dictionary:
	var players: Array = []
	for def: Array in [
		["Lena Brandt", "lena.brandt@example.org", "#e0a84a", "Bringt meistens die Snacks mit. Mag Rätsel und Intrigen, weniger lange Kämpfe."],
		["Jonas Weidemann", "Signal: @jonas.w", "#5aa9e6", "Kann nur jeden zweiten Freitag. Spielt gern taktisch."],
		["Miriam Okafor", "miriam@example.org", "#7bc96f", ""],
		["Tobias Kern", "0151 5550142", "#c77dff", "Neu in der Runde, erste Kampagne."],
	]:
		var p := Model.player(str(def[0]))
		p["contact"] = def[1]
		p["color"] = def[2]
		p["notes"] = def[3]
		Campaigns.save_player(p)
		players.append(p)
	var token := _first({"kind": "image", "category": "token"})
	var lights := Library.query_ids({"kind": "light"})
	var chars: Array = []
	for def: Array in [
		# name, player idx, species, class, subclass, background, level, abilities, ac, hp_max, hp, temp, speed, pp, dc, dv, languages, conditions
		["Thalia Sturmkind", 0, "Waldelfin", "Waldläuferin", "Jägerin", "Einsiedlerin", 4, [12, 18, 14, 10, 16, 8], 16, 36, 29, 0, 35, 15, 13, 12.0, "Gemeinsprache, Elfisch, Sylvanisch", []],
		["Borin Eisenfaust", 1, "Hügelzwerg", "Kämpfer", "Kampfmeister", "Soldat", 4, [18, 10, 16, 8, 12, 10], 18, 44, 17, 5, 25, 11, 0, 12.0, "Gemeinsprache, Zwergisch", ["Poisoned"]],
		["Mira Funkenflug", 2, "Felsengnomin", "Magierin", "Schule der Hervorrufung", "Gelehrte", 4, [8, 14, 14, 18, 12, 10], 12, 26, 26, 0, 25, 11, 14, 12.0, "Gemeinsprache, Gnomisch, Drakonisch, Elfisch", ["Concentration"]],
		["Bruder Aldric von Hohenwacht", 3, "Mensch", "Kleriker", "Domäne des Lebens", "Akolyth", 3, [14, 10, 14, 10, 17, 12], 18, 24, 6, 0, 30, 13, 13, 0.0, "Gemeinsprache, Celestisch", ["Prone", "Frightened"]],
		["Kesswick der Flinke", -1, "Halbling", "Schurke", "", "Scharlatan", 2, [8, 17, 12, 13, 10, 15], 14, 15, 15, 0, 25, 10, 0, 0.0, "Gemeinsprache, Halblingisch, Diebeszeichen", []],
	]:
		var ch := Model.character(str(def[0]))
		ch["player_id"] = str(players[int(def[1])]["id"]) if int(def[1]) >= 0 else ""
		ch["species"] = def[2]
		ch["class_name"] = def[3]
		ch["subclass"] = def[4]
		ch["background"] = def[5]
		ch["level"] = def[6]
		var ab: Array = def[7]
		ch["abilities"] = {"str": ab[0], "dex": ab[1], "con": ab[2], "int": ab[3], "wis": ab[4], "cha": ab[5]}
		ch["ac"] = def[8]
		ch["hp_max"] = def[9]
		ch["hp"] = def[10]
		ch["hp_temp"] = def[11]
		ch["speed"] = def[12]
		ch["passive_perception"] = def[13]
		ch["spell_save_dc"] = def[14]
		ch["darkvision"] = def[15]
		ch["languages"] = def[16]
		ch["conditions"] = def[17]
		ch["alignment"] = "Neutral gut"
		ch["init_bonus"] = int(floor((int(ab[1]) - 10) / 2.0))
		ch["token_asset"] = token
		ch["notes"] = "## Hintergrund\n\nAufgewachsen am Rand des **Nebelforsts**. Sucht ihren verschollenen Bruder.\n\n- Schuldet dem Schmied von Grauenfels 20 GM\n- Fürchtet tiefes Wasser\n"
		Campaigns.save_character(ch)
		chars.append(ch)
	if lights.size() > 0 and chars.size() > 1:
		chars[1]["light"] = {"bright": 4.0, "dim": 8.0, "color": "#ffb561", "intensity": 1.0, "anim": {"type": "torch", "speed": 1.0, "intensity": 0.5}, "preset_id": str(lights[0]), "preset": "", "name": str(Library.get_item(str(lights[0])).get("name", "Fackel"))}
		Campaigns.save_character(chars[1])
	chars[4]["status"] = "retired"
	Campaigns.save_character(chars[4])
	return {"players": players, "characters": chars}


static func seed_all(with_people: bool = true) -> Dictionary:
	var out := {"players": [], "characters": []}
	if with_people:
		out = seed_people()
	var c := Campaigns.create_campaign("Die Schatten von Grauenfels")
	c["description"] = "Das Bergdorf **Grauenfels** lebt vom Silber der alten Zwergenmine – bis die Bergleute nicht mehr zurückkehren.\n\n## Roter Faden\n\n1. Die verschwundenen Bergleute\n2. Der Kult der *Hohlen Krone*\n3. Was unter dem dritten Stollen schläft\n\n> „Wer im Berg pfeift, weckt, was besser schläft.“ – Sprichwort aus Grauenfels\n"
	for n in mini(4, (out["characters"] as Array).size()):
		(c["character_ids"] as Array).append(out["characters"][n]["id"])
	for p in out["players"]:
		(c["player_ids"] as Array).append(p["id"])
	c["cover_asset"] = _first({"kind": "image"})
	Campaigns.save_campaign(c)
	var cid := str(c["id"])

	var map_id := _first({"kind": "map"})
	if map_id.is_empty():
		var item: Dictionary = Library.create_item("map", "Silbermine – Ebene 1", {"doc": Model.map("Silbermine – Ebene 1", 4200, 2800), "meta": {"w": 4200, "h": 2800, "grid_px": 140}})
		map_id = str(item.get("id", ""))
	var sounds := Library.query_ids({"kind": "sound"})
	var images := Library.query_ids({"kind": "image"})

	var sessions: Array = []
	var scenes := {}
	var s1 := CampaignOps.create_session(cid, "Ankunft in Grauenfels", "2026-11-13")
	s1["status"] = "done"
	s1["summary"] = "Die Gruppe erreicht Grauenfels bei Einbruch der Nacht. Wirtin **Henrike Dornbusch** berichtet von drei verschwundenen Bergleuten.\n\n- Borin erkennt alte Zwergenrunen am Stolleneingang\n- Thalia findet Schleifspuren im Schnee\n"
	s1["prep_checklist"] = [{"text": "Karte der Taverne vorbereiten", "done": true}, {"text": "NSC-Namen ausdrucken", "done": true}]
	Campaigns.save_session(s1)
	var s2 := CampaignOps.create_session(cid, "In die Silbermine", "2026-11-27")
	s2["status"] = "running"
	s2["prep_checklist"] = [
		{"text": "Karte „Silbermine – Ebene 1“ fertig zeichnen", "done": true},
		{"text": "Handout: Brief des Vorarbeiters drucken", "done": true},
		{"text": "Goblin-Minis und Würfelturm einpacken", "done": false},
		{"text": "Playlist für die Mine zusammenstellen", "done": false},
		{"text": "Werte der Höhlenspinne nachschlagen (Gift-Rettungswurf)", "done": false},
	]
	s2["summary"] = "Der Abstieg beginnt. Am Stolleneingang lauern Goblins der **Hohlen Krone**.\n"
	Campaigns.save_session(s2)
	var s3 := CampaignOps.create_session(cid, "Der dritte Stollen", "2026-12-11")
	var s4 := CampaignOps.create_session(cid, "", "")
	sessions = [s1, s2, s3, s4]

	var defs := [
		[s1, "tavern", "Die Taverne „Zum Tauben Grubenpony“", "social", "done"],
		[s1, "market", "Marktplatz im Schneetreiben", "exploration", "done"],
		[s1, "trail", "Spuren am Bergpfad", "travel", "done"],
		[s2, "entrance", "Hinterhalt am Stolleneingang", "combat", "done"],
		[s2, "shaft", "Der eingestürzte Förderschacht", "exploration", "active"],
		[s2, "spider", "Nest der Höhlenspinne", "combat", "planned"],
		[s2, "foreman", "Das Versteck des Vorarbeiters", "social", "planned"],
		[s3, "gate", "Das versiegelte Runentor", "exploration", "planned"],
		[s3, "cult", "Ritual der Hohlen Krone", "combat", "planned"],
		[s3, "empty", "Flucht durch den Wasserstollen", "travel", "planned"],
	]
	for def: Array in defs:
		var sc := CampaignOps.create_scene(cid, str(def[0]["id"]), str(def[2]), str(def[3]))
		sc["status"] = def[4]
		Campaigns.save_scene(sc)
		scenes[def[1]] = sc

	var full: Dictionary = scenes["entrance"]
	full["description"] = "Der Stolleneingang gähnt schwarz im Fels. Verrostete Loren stehen auf den Schienen, eine Laterne schaukelt quietschend im Wind.\n\n> Kalte Luft schlägt euch entgegen. Irgendwo tief im Berg tropft Wasser – und dann hört ihr es: ein leises, kehliges Kichern.\n\n**Proben**\n\n- Wahrnehmung SG 13: Die Goblins hinter den Loren\n- Heimlichkeit gegen passive Wahrnehmung 9\n"
	full["map_id"] = map_id
	if images.size() > 0:
		CampaignOps.add_handout(full, "Skizze des Stollensystems", str(images[0]))
	if images.size() > 1:
		var h2: Dictionary = CampaignOps.add_handout(full, "Siegel der Hohlen Krone", str(images[1]))
		h2["shown"] = true
	CampaignOps.add_text_handout(full, "Brief des Vorarbeiters Gernot Halbschicht", "Wer das findet:\n\n**Geht nicht in den dritten Stollen.** Wir haben etwas aufgebrochen, das zugemauert war. Die Männer hören es nachts singen.\n\n— G. H.")
	CampaignOps.add_handout(full, "Leeres Handout ohne Inhalt")
	for edef: Array in [["Goblin-Späher", 4, 7, 15, 2, "1/4"], ["Goblin-Boss „Schiefzahn“", 1, 21, 17, 1, "1"], ["Abgerichteter Höhlenwolf", 2, 11, 13, 2, "1/4"], ["Seltsamer Schatten (improvisiert)", 1, 30, 12, 3, ""]]:
		var e := Model.encounter_entry(str(edef[0]))
		e["count"] = edef[1]
		e["hp"] = edef[2]
		e["ac"] = edef[3]
		e["init_bonus"] = edef[4]
		e["cr"] = edef[5]
		(full["encounter"] as Array).append(e)
	var music := Library.query_ids({"kind": "sound", "category": "music"})
	var amb := Library.query_ids({"kind": "sound", "category": "ambience"})
	var sfx := Library.query_ids({"kind": "sound", "category": "sfx"})
	for n in mini(3, music.size()):
		(full["playlist"] as Array).append(str(music[n]))
	if amb.size() > 3:
		(full["playlist"] as Array).append(str(amb[3]))       # an old playlist mixing in an ambience sound
	if music.is_empty():
		for n in mini(4, sounds.size()):
			(full["playlist"] as Array).append(str(sounds[n]))
	(full["playlist"] as Array).append("missing-sound-id")
	for n in mini(3, amb.size()):
		var layer := Model.ambience_layer(str(amb[n]))
		layer["volume"] = [0.8, 0.45, 0.6][n]
		layer["enabled"] = n != 2
		layer["random"] = n == 1
		(full["ambience"] as Array).append(layer)
	if sfx.is_empty():
		sfx = sounds
	for n in mini(6, sfx.size()):
		(full["soundboard"] as Array).append(str(sfx[n]))
	Campaigns.save_scene(full)
	Notes.create_note(cid, "Hinterhalt am Stolleneingang", {"type": "scene", "session": s2["id"], "scene": full["id"], "body": "## Geheimnisse\n\n- Schiefzahn trägt den **Schlüssel zum Förderkorb**\n- Die Goblins fliehen bei halber Stärke in den Schacht\n\n## Beute\n\n17 SM, ein angelaufener Silberbarren (25 GM)\n"})
	Notes.create_note(cid, "NSC: Schiefzahn", {"session": s2["id"], "scene": full["id"], "body": "Feige, verschlagen, lispelt."})
	Notes.create_note(cid, "Ort: Lorenbahnhof", {"session": s2["id"], "scene": full["id"], "body": "Drei Gleise, eine Drehscheibe."})

	var spider: Dictionary = scenes["spider"]
	spider["map_id"] = map_id
	var sp := Model.encounter_entry("Riesige Höhlenspinne")
	sp["hp"] = 26; sp["ac"] = 14; sp["init_bonus"] = 3; sp["cr"] = "1"
	(spider["encounter"] as Array).append(sp)
	Campaigns.save_scene(spider)
	# animated (video) map: a library video wrapped into a map
	var video: Dictionary = Library.create_item("video", "Ritualkammer – flackernde Kohlebecken", {"category": "map_video", "meta": {"w": 2560, "h": 1440, "fps": 30, "duration": 12.0}})
	if not video.is_empty():
		var vmap := CampaignOps.create_map_from_asset(video)
		scenes["cult"]["map_id"] = str(vmap.get("id", ""))
		Campaigns.save_scene(scenes["cult"])
	var shaft: Dictionary = scenes["shaft"]
	shaft["map_id"] = "missing-map-id"
	Campaigns.save_scene(shaft)

	Notes.create_note(cid, "Weltwissen: Grauenfels", {"body": "Bergdorf, 340 Seelen."})
	Notes.create_note(cid, "NSC: Henrike Dornbusch", {"body": "Wirtin."})
	Notes.create_note(cid, "Der Kult der Hohlen Krone", {"body": "…"})
	Notes.create_note(cid, "Abendplan Session 2", {"type": "session", "session": s2["id"], "body": "19:00 Start"})
	Notes.create_note(cid, "Offene Fäden nach Session 2", {"type": "session", "session": s2["id"], "body": "…"})

	# a second and third campaign so the tree shows several roots
	var c2 := Campaigns.create_campaign("Sturm über den Salzinseln")
	c2["status"] = "paused"
	c2["system"] = "pf2e"
	Campaigns.save_campaign(c2)
	var t1 := CampaignOps.create_session(str(c2["id"]), "Schiffbruch", "2026-08-02")
	CampaignOps.create_scene(str(c2["id"]), str(t1["id"]), "Strand der tausend Scherben", "exploration")
	var c3 := Campaigns.create_campaign("Einzelabenteuer: Das Lachen im Brunnen")
	c3["status"] = "finished"
	Campaigns.save_campaign(c3)

	out["campaign"] = c
	out["sessions"] = sessions
	out["scenes"] = scenes
	out["campaign2"] = c2
	out["map_id"] = map_id
	return out
