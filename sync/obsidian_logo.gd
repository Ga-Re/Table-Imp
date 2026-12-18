class_name ObsidianLogo
extends RefCounted
## The symbol of the Obsidian sync target: a plain crystal drawn for Table Imp (NOT the logo of Obsidian, which is a
## trademark and is not used). Drawn in its own colours (not tinted like the line icons).

const SVG := "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"80\" height=\"100\" viewBox=\"0 0 80 100\"><polygon points=\"40,4 70,26 70,74 40,96 10,74 10,26\" fill=\"#5f7f93\"/><polygon points=\"40,4 70,26 40,40\" fill=\"#a9c6d6\"/><polygon points=\"40,4 10,26 40,40\" fill=\"#86a8ba\"/><polygon points=\"10,26 40,40 40,96 10,74\" fill=\"#4d6b7e\"/><polygon points=\"70,26 40,40 40,96 70,74\" fill=\"#6f92a6\"/><polygon points=\"40,4 70,26 70,74 40,96 10,74 10,26\" fill=\"none\" stroke=\"#d5e4ec\" stroke-width=\"2.5\" stroke-linejoin=\"round\"/></svg>"
const VIEW := Vector2(80, 100)

static var _cache: Dictionary = {}


## The symbol `size` logical px high (its width follows).
static func texture(size: float) -> Texture2D:
	var px := maxi(4, UI.s(size))
	if _cache.has(px):
		return _cache[px]
	var img := Image.new()
	if img.load_svg_from_string(SVG, px / VIEW.y) != OK:
		return null
	var tex := ImageTexture.create_from_image(img)
	_cache[px] = tex
	return tex


## dim: a target that is switched off.
static func rect(size: float, dim: bool = false) -> TextureRect:
	var r := TextureRect.new()
	r.texture = texture(size)
	r.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if dim:
		r.modulate = Color(1, 1, 1, 0.4)
	return r
