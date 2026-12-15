extends RefCounted
## German translations for video/ (VideoTools messages). See core/i18n.gd.
## Keys are the exact English source strings.

const DATA := {
	# ffmpeg discovery (VideoTools.ERR_NO_FFMPEG, shown through install_hint())
	"ffmpeg was not found. Video maps need ffmpeg for conversion – please install it (Terminal: “brew install ffmpeg”) or set its path in the settings.": "ffmpeg wurde nicht gefunden. Video-Karten brauchen ffmpeg zum Umwandeln – bitte installieren (Terminal: „brew install ffmpeg“) oder den Pfad in den Einstellungen angeben.",
	# probe / convert
	"File not found: %s": "Datei nicht gefunden: %s",
	"“%s” contains no readable video.": "„%s“ enthält kein lesbares Video.",
	"The destination folder cannot be created: %s": "Zielordner kann nicht angelegt werden: %s",
	"The video cannot be read.": "Video kann nicht gelesen werden.",
	"ffmpeg could not convert “%s”.": "ffmpeg konnte „%s“ nicht umwandeln.",
	"ffmpeg could not convert “%s”: %s": "ffmpeg konnte „%s“ nicht umwandeln: %s",
	"“%s” contains no video frames.": "„%s“ enthält keine Videobilder.",
	"The converted video cannot be read.": "Umgewandeltes Video ist nicht lesbar.",
	"The video file cannot be written.": "Videodatei kann nicht geschrieben werden.",
	"The video file cannot be saved: %s": "Videodatei kann nicht gespeichert werden: %s",
	"ffmpeg could not be started.": "ffmpeg konnte nicht gestartet werden.",
	"Conversion cancelled.": "Umwandlung abgebrochen.",     # VideoTools.ERR_CANCELLED
	# playable file (.dmcv)
	"Video file not found: %s": "Videodatei nicht gefunden: %s",
	"The video file is damaged: %s": "Videodatei ist beschädigt: %s",
	"Not a playable video (please import it again): %s": "Kein abspielbares Video (bitte neu importieren): %s",
}
