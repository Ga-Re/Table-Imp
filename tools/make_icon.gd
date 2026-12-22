extends SceneTree
## Builds every app icon file from ONE picture (PNG / WebP / JPEG, square, transparent outside its rounded frame):
##   tools/godot.sh -s res://tools/make_icon.gd -- /path/to/picture.webp
##   iconutil -c icns app/icon/TableImp.iconset -o app/icon/icon.icns && rm -rf app/icon/TableImp.iconset
## Without an argument it rebuilds everything from app/icon/icon.png.
## Output:
##   app/icon/icon.png     1024 px, the whole picture: window / taskbar icon (config/icon), sidebar, About, welcome page
##   app/icon/splash.png   640 px: the boot splash (boot_splash/image, drawn unscaled and centred)
##   app/icon/TableImp.iconset/  the macOS sizes for iconutil: the picture on Apple's icon grid (824 of 1024 px,
##                         transparent margin), so the Dock shows it as large as other apps
## project.godot: config/icon = res://app/icon/icon.png, config/macos_native_icon = res://app/icon/icon.icns.

const SIZES := [16, 32, 64, 128, 256, 512, 1024]
const GRID := 824.0 / 1024.0             # Apple's macOS icon grid: body size within the canvas
const SPLASH := 640


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var src_path := args[0] if not args.is_empty() else ProjectSettings.globalize_path("res://app/icon/icon.png")
	var src := Image.load_from_file(src_path)
	if src == null or src.is_empty():
		print("ICON FAIL: cannot read ", src_path)
		quit(1)
		return
	src.convert(Image.FORMAT_RGBA8)
	var out_dir := ProjectSettings.globalize_path("res://app/icon")
	var set_dir := out_dir.path_join("TableImp.iconset")
	DirAccess.make_dir_recursive_absolute(set_dir)
	_sized(src, 1024).save_png(out_dir.path_join("icon.png"))
	_clean(_sized(src, SPLASH)).save_png(out_dir.path_join("splash.png"))
	for px: int in SIZES:
		var img := _on_grid(src, px)
		if px <= 512:
			img.save_png(set_dir.path_join("icon_%dx%d.png" % [px, px]))
		if px >= 32:
			var half := px / 2
			img.save_png(set_dir.path_join("icon_%dx%d@2x.png" % [half, half]))
	print("ICON OK: ", out_dir)
	quit(0)


static func _sized(src: Image, px: int) -> Image:
	var img := src.duplicate() as Image
	img.resize(px, px, Image.INTERPOLATE_LANCZOS)
	return img


## Nearly invisible specks outside the frame become fully clear (the splash floats over the desktop).
static func _clean(img: Image) -> Image:
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a < 0.06:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
	return img


## The picture at Apple's grid size, centred on a transparent px × px canvas.
static func _on_grid(src: Image, px: int) -> Image:
	var body := maxi(1, int(round(px * GRID)))
	var pic := _sized(src, body)
	var canvas := Image.create_empty(px, px, false, Image.FORMAT_RGBA8)
	canvas.fill(Color(0, 0, 0, 0))
	var at := (px - body) / 2
	canvas.blit_rect(pic, Rect2i(0, 0, body, body), Vector2i(at, at))
	return canvas
