class_name AppIcon
extends RefCounted
## The app icon (res://app/icon/icon.png, 1024 px) drawn small: next to the name in the sidebar, in Settings → About
## and on the welcome page. Scaled down once per pixel size with a good filter (the imported texture has no mipmaps).

const PATH := "res://app/icon/icon.png"

static var _cache := {}       # pixel size -> Texture2D


## The icon as a texture of `size` logical px (UI scale applied); null if the picture cannot be loaded.
static func texture(size: float) -> Texture2D:
	var px := maxi(8, UI.s(size))
	if _cache.has(px):
		return _cache[px]
	var src := load(PATH) as Texture2D
	if src == null:
		return null
	var img := src.get_image()
	if img == null or img.is_empty():
		return null
	if img.is_compressed():
		img.decompress()
	img.resize(px, px, Image.INTERPOLATE_LANCZOS)
	var tex := ImageTexture.create_from_image(img)
	_cache[px] = tex
	return tex


## A TextureRect with the icon, `size` logical px square, keeping its aspect.
static func rect(size: float) -> TextureRect:
	var r := TextureRect.new()
	r.texture = texture(size)
	r.custom_minimum_size = UI.sv(size, size)
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return r
