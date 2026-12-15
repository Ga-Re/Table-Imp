extends RefCounted
## Seed data for the notes/sync screenshot drivers (tests/notes_shot_*.gd, tests/sync_shot_*.gd):
## two campaigns, sessions, scenes, players + characters and ~40 notes of every type.
## Usage in a driver:  var S: GDScript = load("res://tests/notes_shot_seed.gd");  var ctx := S.seed(self)

const OUT := "/tmp/dmc-shots-notes"


## Returns {c1, c2, sessions: [..], scenes: [..], ids: {title: note_id}}.
static func seed(host: Node) -> Dictionary:
	var campaigns: Node = host.get_node("/root/Campaigns")
	var notes: Node = host.get_node("/root/Notes")
	var c1: Dictionary = campaigns.call("create_campaign", "Die Glocken von Aschenfurt")
	var c2: Dictionary = campaigns.call("create_campaign", "Schatten über dem Rabenmoor")
	var sessions: Array = []
	var scenes: Array = []
	var plan := [
		["Ankunft im Nebel", ["Die Fähre über die Asch", "Gasthaus „Zum Stummen Glöckner“", "Überfall am Mühlwehr"]],
		["Das Schweigen der Glocken", ["Der Glockenturm", "Archiv des Küsters", "Verfolgung über die Dächer"]],
		["Unter der Krypta", ["Abstieg in die Gruft", "Die Kammer der sieben Klöppel"]],
	]
	for p: Array in plan:
		var s: Dictionary = campaigns.call("create_session", c1["id"], p[0])
		sessions.append(s)
		for t: String in p[1]:
			scenes.append(campaigns.call("create_scene", c1["id"], s["id"], t))
	var s2: Dictionary = campaigns.call("create_session", c2["id"], "Der Ruf der Krähen")
	var sc2: Dictionary = campaigns.call("create_scene", c2["id"], s2["id"], "Das versunkene Zollhaus")

	var roster := [["Miriam", "Thessaly Dornhain", "Halbelfin", "Bardin"], ["Jonas", "Brakk Eisenschwur", "Zwerg", "Kleriker"],
		["Aylin", "Sirrah vom Dunst", "Tabaxi", "Schurkin"], ["Felix", "Orlen Wacholder", "Mensch", "Magier"]]
	for r: Array in roster:
		var pl := Model.player(r[0])
		campaigns.call("save_player", pl)
		var ch := Model.character(r[1])
		ch["player_id"] = pl["id"]
		ch["species"] = r[2]
		ch["class_name"] = r[3]
		ch["level"] = 3
		campaigns.call("save_character", ch)
		(c1["player_ids"] as Array).append(pl["id"])
		(c1["character_ids"] as Array).append(ch["id"])
	campaigns.call("save_campaign", c1)

	var ids := {}
	var a: String = c1["id"]
	var b: String = c2["id"]
	var defs := [
		# [campaign, title, type, session idx (-1), scene idx (-1), tags, body, player_visible]
		[a, "Kampagnenübersicht Aschenfurt", "campaign", -1, -1, ["übersicht", "planung"], LONG_OVERVIEW, false],
		[a, "Fraktionen und ihre Ziele", "campaign", -1, -1, ["fraktionen", "planung"], FACTIONS, false],
		[a, "Offene Handlungsfäden", "note", -1, -1, ["planung", "todo"], THREADS, false],
		[a, "Hausregeln", "note", -1, -1, ["regeln"], "## Hausregeln\n\n- Tränke als **Bonusaktion** (selbst), Aktion (andere)\n- Inspiration verfällt am Ende der Session\n- Kritische Treffer: maximaler Würfelschaden + Wurf\n- Flankieren gibt +2 statt Vorteil\n", true],
		[a, "Session 1 – Vorbereitung", "session", 0, -1, ["vorbereitung"], PREP1, false],
		[a, "Session 1 – Rückblick", "session", 0, -1, ["rückblick"], "Die Gruppe erreichte Aschenfurt bei dichtem Nebel. [[Küster Albrecht Vehl]] wirkte nervös, als das Gespräch auf die Glocken kam.\n\n- Thessaly hat dem Fährmann ein Lied versprochen\n- Brakk schuldet der Wirtin 12 GM\n- Sirrah hat den Schlüssel zum [[Glockenturm von Aschenfurt]] eingesteckt\n", false],
		[a, "Session 2 – Vorbereitung", "session", 1, -1, ["vorbereitung"], "## Ziele\n\n- [x] Karte Glockenturm fertig\n- [x] Werte der Klöppelgeister\n- [ ] Handout: Brief des Küsters drucken\n- [ ] Musik: Glockenspiel-Playlist\n\n## Starke Einstiegsszene\n\nMitternacht. Zum ersten Mal seit vierzig Jahren schlägt *keine* Glocke.\n", false],
		[a, "Session 3 – Ideen", "session", 2, -1, ["vorbereitung", "ideen"], "Krypta als Abwärtsspirale. Jede Kammer nimmt einen Sinn: erst **Gehör**, dann **Sicht**.\n\nSiehe [[Die sieben Klöppel]] und [[Mutter Elster]].\n", false],
		[a, "Fähre – Vorlesetext", "scene", 0, 0, ["vorlesetext"], "> Das Wasser der Asch ist schwarz wie Tinte. Der Fährmann stößt wortlos ab, und mit jedem Stakenschlag verschluckt der Nebel ein Stück des Ufers hinter euch.\n\nFährmann: [[Hinnerk der Fährmann]], verlangt 2 SM pro Kopf.\n", false],
		[a, "Gasthaus – Gerüchte", "scene", 0, 1, ["gerüchte", "tabelle"], RUMORS, false],
		[a, "Überfall – Taktik", "scene", 0, 2, ["kampf"], "## Gegner\n\n| Kreatur | Anzahl | TP | RK |\n| --- | --- | --- | --- |\n| Nebelräuber | 4 | 11 | 12 |\n| Anführerin Kessa | 1 | 32 | 14 |\n\nKessa flieht bei unter 10 TP über das Wehr. Wer ihr folgt: GE-Rettungswurf SG 12 oder Sturz ins Wasser.\n", false],
		[a, "Glockenturm – Räume", "scene", 1, 3, ["dungeon"], TOWER, false],
		[a, "Archiv – Fundstücke", "scene", 1, 4, ["hinweise"], "1. Taufregister, Seite zu 1387 herausgerissen\n2. Rechnung über **sieben** Klöppel – der Turm hat nur sechs Glocken\n3. Skizze eines Schachts unter dem Altar\n\nVerweis: [[Die sieben Klöppel]]\n", false],
		[a, "Verfolgung – Hindernisse", "scene", 1, 5, ["verfolgung", "tabelle"], "| W6 | Hindernis | Probe |\n| --- | --- | --- |\n| 1 | Lose Schindeln | Akrobatik SG 12 |\n| 2 | Wäscheleine | Athletik SG 10 |\n| 3 | Taubenschwarm | Wahrnehmung SG 13 |\n| 4 | Dachluke klemmt | Stärke SG 14 |\n| 5 | Schornsteinfeger | Überzeugen SG 11 |\n| 6 | Sprung über die Gasse | Athletik SG 15 |\n", false],
		[a, "Gruft – Fallen", "scene", 2, 6, ["dungeon", "fallen"], "- **Stolperdraht** (SG 13): Glöckchen alarmiert die Wächter\n- **Schallgrube**: 2W6 Schallschaden, KO-Rettungswurf SG 13 halbiert\n", false],
		[a, "Küster Albrecht Vehl", "npc", -1, -1, ["nsc", "aschenfurt", "verdächtig"], NPC_VEHL, false],
		[a, "Mutter Elster", "npc", -1, -1, ["nsc", "antagonistin"], "**Rolle:** Anführerin der Stillen Schwestern\n\n**Will:** Die siebte Glocke gießen lassen.\n\n**Stimme:** flüstert, wiederholt das letzte Wort jedes Satzes.\n\nVerbündet mit [[Küster Albrecht Vehl]] – er weiß es nur noch nicht.\n", false],
		[a, "Hinnerk der Fährmann", "npc", -1, -1, ["nsc", "aschenfurt"], "Schweigsam, taub auf dem linken Ohr. Hat vor vierzig Jahren die letzte Glocke über den Fluss gebracht.\n", false],
		[a, "Wirtin Odila Brandt", "npc", -1, -1, ["nsc", "aschenfurt", "verbündete"], "Führt das Gasthaus „Zum Stummen Glöckner“. Kennt jedes Gerücht, glaubt keines.\n\n- Preisliste: Bett 5 SM, Eintopf 3 KM\n- Schuldet der Gruppe einen Gefallen\n", false],
		[a, "Kessa Dreifinger", "npc", -1, -1, ["nsc", "räuber"], "Anführerin der Nebelräuber. Hat nur drei Finger an der rechten Hand – den Rest hat der Glockenstrang genommen.\n", false],
		[a, "Glockenturm von Aschenfurt", "location", -1, -1, ["ort", "aschenfurt"], "Sechs Glocken, sieben Aufhängungen. 112 Stufen. Der Schlüssel liegt beim [[Küster Albrecht Vehl]].\n", false],
		[a, "Aschenfurt", "location", -1, -1, ["ort", "aschenfurt"], "Kleinstadt an der Asch, 900 Einwohner. Bekannt für ihr Glockenspiel, das seit drei Nächten schweigt.\n\n## Wichtige Orte\n\n- [[Glockenturm von Aschenfurt]]\n- Gasthaus „Zum Stummen Glöckner“ ([[Wirtin Odila Brandt]])\n- Mühlwehr\n", true],
		[a, "Das Mühlwehr", "location", -1, -1, ["ort"], "Altes Stauwehr nördlich der Stadt. Versteck der Nebelräuber unter dem Mühlrad.\n", false],
		[a, "Brief des Küsters", "handout", -1, -1, ["handout"], "> Verehrter Magistrat,\n>\n> ich bitte inständig, die Glocken bis auf Weiteres **nicht** läuten zu lassen. Was ich im Archiv fand, duldet keinen Aufschub.\n>\n> *A. Vehl, Küster*\n", true],
		[a, "Steckbrief Kessa Dreifinger", "handout", -1, -1, ["handout", "räuber"], "# GESUCHT\n\n**Kessa „Dreifinger“** – wegen Wegelagerei und Glockendiebstahl.\n\nBelohnung: **50 Goldmünzen**, lebend.\n", true],
		[a, "Tagebuch – 3. Nebelmond", "journal", -1, -1, ["tagebuch"], "Wir kamen spät an. Der Fährmann sprach kein Wort. In der Stadt läutet nichts, nicht einmal zur vollen Stunde.\n", true],
		[a, "Tagebuch – 4. Nebelmond", "journal", -1, -1, ["tagebuch"], "Räuber am Wehr. Brakk hat einen von ihnen ins Wasser geworfen. Der Küster verschweigt etwas.\n", true],
		[a, "Die sieben Klöppel", "note", -1, -1, ["hintergrund", "geheimnis"], "Jeder Klöppel bindet eine Stimme. Der siebte fehlt – er liegt in der Krypta unter dem [[Glockenturm von Aschenfurt]].\n\nWer alle sieben schlägt, weckt, was unter der Stadt schläft.\n", false],
		[a, "Idee: Glocke als Falle", "inbox", -1, -1, [], "Im Zug notiert: Was, wenn die siebte Glocke nicht läutet, sondern *schluckt*? Jeder Zauber mit verbaler Komponente scheitert in 9 m Umkreis.\n", false],
		[a, "Musik für die Krypta", "inbox", -1, -1, ["musik"], "- tiefe Drones\n- einzelne Glockenschläge, stark verhallt\n", false],
		[b, "Kampagnenidee Rabenmoor", "campaign", -1, -1, ["übersicht"], "Sumpf-Sandbox, Stufe 1–5. Zentrale Frage: **Wer füttert die Krähen?**\n\nStart in [[Das versunkene Zollhaus]].\n", false],
		[b, "Session 1 – Vorbereitung", "session", 3, -1, ["vorbereitung"], "- [ ] Zufallstabelle Moor\n- [ ] Drei Gerüchte\n- [x] Startszene\n", false],
		[b, "Das versunkene Zollhaus", "location", -1, -1, ["ort", "moor"], "Halb im Morast versunken. Im Keller steht das Wasser knietief.\n", false],
		[b, "Zollhaus – Begegnung", "scene", 3, 9, ["kampf", "moor"], "2 Moorghule lauern unter den Dielen. Passive Wahrnehmung 14 bemerkt Luftblasen.\n", false],
		[b, "Die Krähenmutter", "npc", -1, -1, ["nsc", "moor"], "Alte Vettel, handelt mit Erinnerungen. Spricht nur in Fragen.\n", false],
		[b, "Zufallsbegegnungen im Moor", "note", -1, -1, ["tabelle", "moor"], "| W8 | Begegnung |\n| --- | --- |\n| 1 | Irrlichter |\n| 2 | Torfstecher |\n| 3 | Versunkener Karren |\n| 4 | Riesenkröte |\n", false],
		["", "Namensliste NSCs", "note", -1, -1, ["namen", "tabelle"], "| Vorname | Nachname | Beruf |\n| --- | --- | --- |\n| Gerwin | Aschbach | Schmied |\n| Liese | Krummholz | Hebamme |\n| Ottokar | Fenn | Zöllner |\n", false],
		["", "Checkliste Spielabend", "note", -1, -1, ["checkliste"], "- [x] TV-Tisch aufbauen\n- [x] Würfel, Stifte, Initiativekarten\n- [ ] Snacks\n- [ ] Playlist prüfen\n- [ ] Akkus laden\n", false],
		["", "Regelfrage Unterwasserkampf", "inbox", -1, -1, ["regeln"], "Nachschlagen: Nachteil auf Nahkampfangriffe ohne Schwimmbewegung? Fernkampf über normale Reichweite automatisch verfehlt.\n", false],
		["", "Einkaufsliste Minis", "inbox", -1, -1, [], "Ghule (4), Räuber (6), Glockenturm-Terrain?\n", false],
		["", "Notiz mit einem wirklich außergewöhnlich langen Titel, der in der Liste abgeschnitten werden muss", "note", -1, -1, ["test", "ein-ziemlich-langer-tag-name"], "Kurzer Text.\n", false],
	]
	var all_sessions := sessions.duplicate()
	all_sessions.append(s2)
	var all_scenes := scenes.duplicate()
	all_scenes.append({})
	all_scenes.append(sc2)
	for d: Array in defs:
		var opts := {"type": d[2], "tags": d[5], "body": d[6], "player_visible": d[7]}
		if int(d[3]) >= 0:
			opts["session"] = all_sessions[int(d[3])]["id"]
		if int(d[4]) >= 0:
			opts["scene"] = all_scenes[int(d[4])]["id"]
		var n: Dictionary = notes.call("create_note", d[0], d[1], opts)
		ids[d[1]] = n["id"]
	return {"c1": c1, "c2": c2, "sessions": all_sessions, "scenes": all_scenes, "ids": ids}


## The view instance of a main view ("notes").
static func view(host: Node, id: String) -> Control:
	for c in host.get_tree().root.get_children():
		var v: Variant = c.get("_views")
		if v is Dictionary and (v as Dictionary).has(id):
			return v[id]
	return null


static func frames(host: Node, n: int = 6) -> void:
	for i in n:
		await host.get_tree().process_frame


static func shot(host: Node, name: String, wait: int = 8) -> void:
	await frames(host, wait)
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(OUT)
	var img := host.get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT.path_join(name + ".png"))
		print("SHOT step ", name)


const LONG_OVERVIEW := "# Die Glocken von Aschenfurt\n\nEine Mystery-Kampagne für vier Charaktere der Stufen 3–7.\n\n## Prämisse\n\nSeit drei Nächten schweigt das berühmte Glockenspiel von [[Aschenfurt]]. Der Magistrat spricht von Wartung, der [[Küster Albrecht Vehl]] von einem Fluch. Die Wahrheit liegt tiefer – in der Krypta unter dem [[Glockenturm von Aschenfurt]].\n\n## Akte\n\n1. **Ankunft im Nebel** – die Stadt, die Gerüchte, der erste Überfall\n2. **Das Schweigen der Glocken** – Turm, Archiv, Verfolgung\n3. **Unter der Krypta** – [[Die sieben Klöppel]] und [[Mutter Elster]]\n\n## Ton\n\n> Leise, neblig, unheimlich. Geräusche sind wichtiger als Bilder: Was die Gruppe *nicht* hört, ist der Hinweis.\n\n## Wichtige NSCs\n\n| Name | Rolle | Haltung |\n| --- | --- | --- |\n| Küster Albrecht Vehl | Hüter des Turms | ängstlich |\n| Mutter Elster | Antagonistin | geduldig |\n| Wirtin Odila Brandt | Informantin | freundlich |\n| Kessa Dreifinger | Räuberin | käuflich |\n\n## Offene Fragen\n\n- [ ] Wer hat den siebten Klöppel vergraben?\n- [ ] Warum ist Hinnerk taub?\n- [x] Wo beginnt die Gruppe? → an der Fähre\n\n## Belohnungen\n\n- Stufe 4 nach Akt 1\n- *Stimmgabel der Wahrheit* (ungewöhnlich) im Archiv\n- Ehrenbürgerschaft, falls die Glocken wieder läuten\n\n---\n\nWeitere Planung unter [[Offene Handlungsfäden]] und [[Fraktionen und ihre Ziele]].\n"
const FACTIONS := "## Die Stillen Schwestern\n\nOrden unter [[Mutter Elster]]. Glauben, dass Stille heilig ist.\n\n## Der Magistrat\n\nWill vor allem das Herbstfest retten.\n\n## Nebelräuber\n\nAngeführt von [[Kessa Dreifinger]]. Stehlen Metall – für wen?\n"
const THREADS := "- [ ] Schlüssel zum Glockenturm zurückgeben?\n- [ ] Schuld bei der Wirtin begleichen\n- [x] Fährmann befragt\n- [ ] Herausgerissene Seite im Taufregister\n- [ ] Wer bezahlt die Nebelräuber?\n\nSiehe auch [[Kampagnenübersicht Aschenfurt]].\n"
const PREP1 := "## Checkliste\n\n- [x] Karte der Fähre\n- [x] Gerüchtetabelle\n- [ ] Namen für Räuber\n- [ ] Preise im Gasthaus\n\n## Szenen\n\n1. Fähre – [[Hinnerk der Fährmann]]\n2. Gasthaus – [[Wirtin Odila Brandt]]\n3. Überfall am [[Das Mühlwehr]]\n\n## Geheimnisse und Hinweise\n\n- Der Küster war seit drei Tagen nicht im Turm\n- Die Räuber stehlen nur *Metall*\n- Eine Glocke fehlt in den Büchern\n"
const RUMORS := "## Gerüchte (W6)\n\n| W6 | Gerücht | Wahr? |\n| --- | --- | --- |\n| 1 | Der Küster trinkt | nein |\n| 2 | Im Turm brennt nachts Licht | ja |\n| 3 | Die Räuber zahlen in altem Silber | ja |\n| 4 | Der Fährmann ist ein Geist | nein |\n| 5 | Unter dem Altar ist ein Schacht | ja |\n| 6 | Die siebte Glocke wurde nie gegossen | halb |\n\nQuelle der meisten Gerüchte: [[Wirtin Odila Brandt]].\n"
const TOWER := "## Erdgeschoss\n\nSchwere Eichentür (verschlossen, SG 15). Dahinter Seile, die in die Dunkelheit führen.\n\n## Glockenstube\n\nSechs Glocken, eine leere Aufhängung. **Wahrnehmung SG 13:** frische Kratzer am siebten Joch.\n\n## Laterne\n\nBlick über die ganze Stadt. Bei Nebel Sicht 9 m.\n\n```\nStufen: 112\nHöhe:   38 m\n```\n"
const NPC_VEHL := "**Rolle:** Küster des Glockenturms\n\n**Aussehen:** hager, tintenfleckige Finger, zuckt bei lauten Geräuschen zusammen\n\n**Will:** dass niemand das Archiv betritt\n\n**Weiß:** von der siebten Aufhängung – siehe [[Die sieben Klöppel]]\n\n## Zitate\n\n> „Manche Dinge läutet man besser nicht ein.“\n\n## Werte\n\n| RK | TP | Bewegung |\n| --- | --- | --- |\n| 10 | 9 (2W8) | 9 m |\n\n- [ ] Stimme üben\n- [x] Porträt in der Bibliothek\n"
