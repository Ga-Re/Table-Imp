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
