extends RefCounted
## German translations for core/ (autoload messages, note type labels). See core/i18n.gd.

const DATA := {
	"Note": "Notiz",
	"Campaign": "Kampagne",
	"Session": "Session",
	"Scene": "Szene",
	"NPC": "NSC",
	"Location": "Ort",
	"Handout": "Handout",
	"Journal": "Tagebuch",
	"Inbox": "Eingang",
	# default names of new documents (core/models.gd factories, created in the active language)
	"New campaign": "Neue Kampagne",
	"Session %d": "Session %d",
	"New scene": "Neue Szene",
	"Creature": "Gegner",
	"New player": "Neuer Spieler",
	"New character": "Neuer Charakter",
	"New map": "Neue Karte",
	"Token": "Token",
	"Room": "Raum",
	"New asset": "Neues Asset",
	"New creature": "Neuer Gegner",
	# default map layers (found by id: ground / objects / above / gm)
	"Ground": "Boden",
	"Objects": "Objekte",
	"Overhead": "Überkopf",
	"GM only": "Nur SL",
	# wall presets (Model.WALL_PRESETS labels, translated at display)
	"Wall": "Wand",
	"Terrain": "Gelände",
	"Invisible": "Unsichtbar",
	"Ethereal": "Ätherisch",
	"Window": "Fenster",
	"Door": "Tür",
	"Secret door": "Geheimtür",
	# water presets (Model.WATER_PRESETS labels, translated at display)
	"Water": "Wasser",
	"Deep sea": "Tiefsee",
	"Swamp": "Sumpf",
	"Lava": "Lava",
	"Acid": "Säure",
	"Ice": "Eis",
	# fallbacks and errors
	"Untitled##file": "Unbenannt",
	"Network error (%d)": "Netzwerkfehler (%d)",
	# wave 5
	"New table": "Neue Tabelle",
	"Damaged file kept as backup: %s": "Beschädigte Datei als Sicherung aufbewahrt: %s",
	"%d files could not be read. Damaged files are kept as a copy.": "%d Dateien konnten nicht gelesen werden. Beschädigte Dateien bleiben als Kopie erhalten.",
	"The file “%s” could not be read.": "Die Datei „%s“ konnte nicht gelesen werden.",
	"%d note files could not be read. They stay as they are.": "%d Notizdateien konnten nicht gelesen werden. Sie bleiben unverändert.",
	# failed writes
	"Changes cannot be saved right now. Is the disk full or disconnected? They are tried again every few seconds – keep the app open until then.": "Änderungen können gerade nicht gespeichert werden. Ist die Festplatte voll oder nicht verbunden? Es wird alle paar Sekunden erneut versucht – lass die App so lange offen.",
	"All changes are saved.": "Alle Änderungen sind gespeichert.",
	"%d files of the previous workspace could not be saved.": "%d Dateien des vorherigen Arbeitsordners konnten nicht gespeichert werden.",
	"“%s” was changed on disk in the meantime. Your version is kept as “%s”.": "„%s“ wurde inzwischen auf der Festplatte geändert. Deine Fassung liegt als „%s“ daneben.",
	"The scene could not be moved.": "Die Szene konnte nicht verschoben werden.",
	"The file or folder does not exist (any more).": "Die Datei oder der Ordner existiert nicht (mehr).",
	"The old file is kept. “Continue without it” saves the player list again from now on.": "Die alte Datei bleibt erhalten. „Ohne Sicherung weiter“ speichert die Spielerliste ab jetzt wieder.",
	# index guard (package 1)
	"The player list could not be read; it is not saved until you decide.": "Die Spielerliste konnte nicht gelesen werden; sie wird nicht gespeichert, bis du entscheidest.",
	"Restore backup": "Sicherung wiederherstellen",
	"No earlier version was found.": "Es wurde keine frühere Fassung gefunden.",
	"The earlier version cannot be read either.": "Die frühere Fassung ist ebenfalls nicht lesbar.",
	# package 1 review fix: no backup
	"Continue without it": "Ohne Sicherung weiter",
	"The damaged file is kept as “%s”. “Continue without it” saves the player list again from now on.": "Die beschädigte Datei bleibt als „%s“ erhalten. „Ohne Sicherung weiter“ speichert die Spielerliste ab jetzt wieder.",
	"The player list is read-only until you decide – see the notice at the top.": "Die Spielerliste ist schreibgeschützt, bis du entscheidest – siehe Hinweis oben.",
}
