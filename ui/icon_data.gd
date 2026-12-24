class_name IconData
extends RefCounted
## The interface icons: one SVG per icon in assets/icons, the file name is the icon name. A new file is there by its name, a file
## of the same name swaps an icon. From Lucide (https://lucide.dev), ISC License: assets/icons/LICENSE.txt.
##
##   IconData.has("sword")    IconData.svg("sword")  ("" = unknown or broken)    IconData.names()
##
## A drawing is read when it is first used, the folder is only listed for has() and names().
## White (#ffffff) is the colour UI.icon() replaces; "currentColor", "white" and "#fff" of other icon sets count as white.

const FOLDER := "icons"
## Shown when even the replacement icon cannot be read.
const NEUTRAL := "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"#ffffff\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\" ><rect width=\"16\" height=\"16\" x=\"4\" y=\"4\" rx=\"3\" /><path d=\"M12 12h.01\" /></svg>"

static var _names: Dictionary = {}       # name -> path
static var _svgs: Dictionary = {}        # name -> drawing
static var _relative: RegEx


static func _list() -> Dictionary:
	if _names.is_empty():
		var found := {}
		for f in AppAssets.files(AppAssets.at(FOLDER), ["svg"]):
			found[f.get_file().get_basename()] = f
		_names = found
	return _names


static func has(name: String) -> bool:
	return _list().has(name)


## All icon names, sorted.
static func names() -> Array:
	return _list().keys()


static func svg(name: String) -> String:
	if not _svgs.has(name):
		# straight to the file: the start needs a few icons, not the whole list
		var path := AppAssets.at(FOLDER).path_join(name + ".svg")
		if not FileAccess.file_exists(path):
			path = str(_list().get(name, ""))      # Name.SVG: the exported app tells capitals apart
		_svgs[name] = read(path) if name.is_valid_filename() and not path.is_empty() else ""
	return _svgs[name]


## The drawing of a file, ready for UI.icon() and IconPacks.styled() ("" = missing or no SVG).
static func read(path: String) -> String:
	var t := AppAssets.text(path)
	var a := t.find("<svg")
	var b := t.rfind("</svg>")
	if a < 0 or b < a:
		AppAssets.warn(path)
		return ""
	t = t.substr(a, b + 6 - a)
	for white: String in ["currentColor", "\"white\"", "\"#fff\"", "\"#FFF\"", "\"#FFFFFF\""]:
		t = t.replace(white, "#ffffff" if white == "currentColor" else "\"#ffffff\"")
	# width="1em" or "100%" says nothing about the drawing: the viewBox counts
	var end := t.find(">")
	if _relative == null:
		_relative = RegEx.create_from_string("\\s(width|height)\\s*=\\s*[\"'][^\"']*(em|%)[\"']")
	return _relative.sub(t.left(end), "", true) + t.substr(end)


static func forget() -> void:
	_names = {}
	_svgs = {}
