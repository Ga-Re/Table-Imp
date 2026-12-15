class_name RichIcons
extends RefCounted
## Extra Lucide icons for the editor toolbar that are not part of ui/icon_data.gd
## (ISC license, see ui/ICONS_LICENSE.txt). Falls back to UI.icon() for every other name.

const _HEAD := "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"#ffffff\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\">"
const DATA := {
	"strikethrough": "<path d=\"M16 4H9a3 3 0 0 0-2.83 4\"/><path d=\"M14 12a4 4 0 0 1 0 8H6\"/><line x1=\"4\" x2=\"20\" y1=\"12\" y2=\"12\"/>",
	"heading-1": "<path d=\"M4 12h8\"/><path d=\"M4 18V6\"/><path d=\"M12 18V6\"/><path d=\"m17 12 3-2v8\"/>",
	"heading-2": "<path d=\"M4 12h8\"/><path d=\"M4 18V6\"/><path d=\"M12 18V6\"/><path d=\"M21 18h-4c0-4 4-3 4-6 0-1.5-2-2.5-4-1\"/>",
	"heading-3": "<path d=\"M4 12h8\"/><path d=\"M4 18V6\"/><path d=\"M12 18V6\"/><path d=\"M17.5 10.5c1.7-1 3.5 0 3.5 1.5a2 2 0 0 1-2 2\"/><path d=\"M17 17.5c2 1.5 4 .3 4-1.5a2 2 0 0 0-2-2\"/>",
	"align-left": "<path d=\"M21 6H3\"/><path d=\"M15 12H3\"/><path d=\"M17 18H3\"/>",
	"align-center": "<path d=\"M21 6H3\"/><path d=\"M17 12H7\"/><path d=\"M19 18H5\"/>",
	"align-right": "<path d=\"M21 6H3\"/><path d=\"M21 12H9\"/><path d=\"M21 18H7\"/>",
	"square-code": "<path d=\"m10 9-3 3 3 3\"/><path d=\"m14 15 3-3-3-3\"/><rect x=\"3\" y=\"3\" width=\"18\" height=\"18\" rx=\"2\"/>",
}

static var _cache: Dictionary = {}


static func icon(name: String, size: float = 18.0) -> Texture2D:
	if not DATA.has(name):
		return UI.icon(name, size)
	var px := maxi(4, UI.s(size))
	var key := "%s|%d" % [name, px]
	if _cache.has(key):
		return _cache[key]
	var img := Image.new()
	if img.load_svg_from_string(_HEAD + str(DATA[name]) + "</svg>", px / 24.0) != OK:
		return UI.icon("circle-help", size)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex
