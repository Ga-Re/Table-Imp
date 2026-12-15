extends RefCounted
## Demo data for the play module tests / visual driver (tests/play_*.gd):
## players + characters, a campaign with one session and three scenes (demo dungeon map, a scene
## without map, a second map scene). Returns {campaign, session, scenes: [..], characters: [..], map_id}.


static func seed_all() -> Dictionary:
	var players: Array = []
	for def: Array in [["Lena", "#4c9be8"], ["Jonas", "#e0a84a"], ["Miriam", "#7bc96f"]]:
		var p := Model.player(str(def[0]))
		p["color"] = def[1]
		Campaigns.save_player(p)
		players.append(p)
	var chars: Array = []
	for def: Array in [
		# name, player, hp, hp_max, ac, init, darkvision, light
		["Thalia Sturmkind", 0, 29, 36, 16, 4, 12.0, {}],
		["Borin Eisenfaust", 1, 17, 44, 18, 0, 12.0, {"bright": 4.0, "dim": 8.0, "color": "#ffb561", "anim": {"type": "torch", "speed": 1.0, "intensity": 0.4}}],
		["Mira Funkenflug", 2, 26, 26, 12, 2, 0.0, {}],
	]:
		var ch := Model.character(str(def[0]))
		ch["player_id"] = str(players[int(def[1])]["id"])
		ch["hp"] = def[2]
		ch["hp_max"] = def[3]
		ch["ac"] = def[4]
		ch["init_bonus"] = def[5]
		ch["darkvision"] = def[6]
		ch["light"] = def[7]
		ch["class_name"] = "Abenteurer"
		ch["level"] = 4
		Campaigns.save_character(ch)
		chars.append(ch)
	var retired := Model.character("Kesswick (im Ruhestand)")
	retired["status"] = "retired"
	Campaigns.save_character(retired)

	var c := Campaigns.create_campaign("Die Schatten von Grauenfels")
	for ch in chars:
		(c["character_ids"] as Array).append(ch["id"])
	(c["character_ids"] as Array).append(retired["id"])
	for p in players:
		(c["player_ids"] as Array).append(p["id"])
	Campaigns.save_campaign(c)
	var session := Campaigns.create_session(str(c["id"]), "Der dritte Stollen")

	# the engine's demo dungeon as a library map item — without its own PC tokens, so the
	# campaign's characters are auto-placed next to the first token (the hidden spy in room A)
	var demo: GDScript = load("res://map/demo/map_demo.gd")
	var doc: Dictionary = demo.call("build_doc")
	var toks: Array = []
	for t in doc["tokens"]:
		if str(t["kind"]) != "pc":
			if str(t["name"]) == "Spion":
				toks.push_front(t)
			else:
				toks.append(t)
	doc["tokens"] = toks
	var item: Dictionary = Library.create_item("map", "Demo-Gewölbe", {"doc": doc})
	var ogre := Model.creature("Oger")
	ogre["size"] = "Groß"
	ogre["type"] = "Riese"
	ogre["ac"] = 11
	ogre["hp"] = 59
	ogre["hit_dice"] = "7W10+21"
	ogre["cr"] = "2"
	ogre["init_bonus"] = -1
	ogre["token_size"] = 2.0
	ogre["abilities"] = {"str": 19, "dex": 8, "con": 16, "int": 5, "wis": 7, "cha": 7}
	ogre["actions"] = [{"name": "Zweihandkeule", "desc": "*Nahkampfwaffenangriff:* +6 auf Treffer, 2W8+4 Wuchtschaden.", "kind": "action"}]
	var ogre_item: Dictionary = Library.create_item("creature", "Oger", {"doc": ogre})

	var s1 := Campaigns.create_scene(str(c["id"]), str(session["id"]), "Die Kristallhalle")
	s1["map_id"] = str(item["id"])
	s1["kind"] = "combat"
	s1["description"] = "> Kalte Luft schlägt euch entgegen. Hinter der Tür glimmt **bläuliches Licht**, und etwas Großes atmet im Dunkeln.\n\nDer Oger bewacht den Kristall. Die Goblins im Süden fliehen, sobald er fällt."
	var e1 := Model.encounter_entry("Goblin")
	e1["count"] = 2
	e1["hp"] = 7
	e1["ac"] = 15
	e1["init_bonus"] = 2
	var e2 := Model.encounter_entry("Oger")
	e2["hp"] = 59
	e2["ac"] = 11
	e2["init_bonus"] = -1
	e2["creature_id"] = str(ogre_item["id"])
	s1["encounter"] = [e1, e2]
	var h1 := Model.handout("Brief des Vorarbeiters")
	h1["text"] = "## An den Rat von Grauenfels\n\nDer dritte Stollen ist **versiegelt**. Schickt niemanden mehr hinunter.\n\n*— Harl, Vorarbeiter*"
	var h2 := Model.handout("Runen an der Tür")
	s1["handouts"] = [h1, h2]
	Campaigns.save_scene(s1)
	var s2 := Campaigns.create_scene(str(c["id"]), str(session["id"]), "Verhör im Gasthaus")
	s2["kind"] = "social"
	s2["description"] = "Die Wirtin weiß mehr, als sie zugibt.\n\n- Sie hat den Vorarbeiter zuletzt gesehen\n- Sie fürchtet den Kult"
	Campaigns.save_scene(s2)
	var s3 := Campaigns.create_scene(str(c["id"]), str(session["id"]), "Rückweg durch das Gewölbe")
	s3["map_id"] = str(item["id"])
	Campaigns.save_scene(s3)
	return {"campaign": c, "session": session, "scenes": [s1, s2, s3], "characters": chars, "map_id": str(item["id"])}
