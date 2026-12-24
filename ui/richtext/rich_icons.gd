class_name RichIcons
extends RefCounted
## Extra icons of the editor toolbar that are not part of the interface icons: assets/icons/richtext/<name>.svg (Lucide, ISC
## License, see assets/icons/LICENSE.txt). Falls back to UI.icon() for every other name and for a broken file.

static var _cache: Dictionary = {}


static func icon(name: String, size: float = 18.0) -> Texture2D:
	var px := maxi(4, UI.s(size))
	var key := "%s|%d" % [name, px]
	if _cache.has(key):
		return _cache[key]
	var path := AppAssets.at(IconData.FOLDER + "/richtext/" + name + ".svg")
	if not AppAssets.exists(path):
		return UI.icon(name, size)
	var svg := IconData.read(path)
	var img := Image.new()
	if svg.is_empty() or img.load_svg_from_string(svg, px / maxf(1.0, IconPacks.declared_width(svg))) != OK:
		return UI.icon("circle-help", size)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex
