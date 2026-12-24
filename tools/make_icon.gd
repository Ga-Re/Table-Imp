extends SceneTree
## Builds every app icon file from ONE picture (PNG / WebP / JPEG, square, transparent outside its rounded frame):
##   tools/godot.sh -s res://tools/make_icon.gd -- /path/to/picture.webp [--force]
## Without a picture it makes the splash and the Mac icon from assets/app/icon.png (put your own there and run it).
## Files changed by hand stay as they are and are named (tools/made_files.gd); --force overwrites them.
## Output (assets/app/):
##   icon.png     1024 px, the whole picture: window / taskbar icon (config/icon), sidebar, About, welcome page
##   splash.png   640 px: the boot splash (boot_splash/image, drawn unscaled and centred)
##   icon.icns    the Mac icon (Finder, Dock): the picture on Apple's icon grid (824 of 1024 px, transparent margin), so the
##                Dock shows it as large as other apps. Made with macOS' iconutil; elsewhere it stays as it is.
## DMC_ICON_OUT=<folder> writes there instead of assets/app.

const SIZES := [16, 32, 64, 128, 256, 512, 1024]
const GRID := 824.0 / 1024.0             # Apple's macOS icon grid: body size within the canvas
const SPLASH := 640


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var force := args.has("--force")
	var out_dir := OS.get_environment("DMC_ICON_OUT") if not OS.get_environment("DMC_ICON_OUT").is_empty() else ProjectSettings.globalize_path("res://assets/app")
	var made := preload("made_files.gd").new(out_dir, force)
	var given := ""
	for a in args:
		if not a.begins_with("--"):
			given = a
	var src_path: String = given if not given.is_empty() else made.path("icon.png")
	var src := Image.load_from_file(src_path)
	if src == null or src.is_empty():
		print("ICON FAIL: cannot read ", src_path)
		quit(1)
		return
	src.convert(Image.FORMAT_RGBA8)
	if not given.is_empty():
		if not made.may_write("icon.png"):
			print("ICON FAIL: icon.png was changed by hand; --force replaces it")
			quit(1)
			return
		_sized(src, 1024).save_png(made.path("icon.png"))
		made.wrote("icon.png")
	if made.may_write("splash.png"):
		_clean(_sized(src, SPLASH)).save_png(made.path("splash.png"))
		made.wrote("splash.png")
	if OS.get_name() == "macOS" and made.may_write("icon.icns"):
		var set_dir := OS.get_temp_dir().path_join("tableimp_%d.iconset" % OS.get_process_id())
		DirAccess.make_dir_recursive_absolute(set_dir)
		for px: int in SIZES:
			var img := _on_grid(src, px)
			if px <= 512:
				img.save_png(set_dir.path_join("icon_%dx%d.png" % [px, px]))
			if px >= 32:
				var half := px / 2
				img.save_png(set_dir.path_join("icon_%dx%d@2x.png" % [half, half]))
		var log: Array = []
		if OS.execute("iconutil", ["-c", "icns", set_dir, "-o", made.path("icon.icns")], log, true) == 0:
			made.wrote("icon.icns")
		else:
			print("ICON FAIL: iconutil: ", "".join(PackedStringArray(log)))
		for f in DirAccess.get_files_at(set_dir):
			DirAccess.remove_absolute(set_dir.path_join(f))
		DirAccess.remove_absolute(set_dir)
	made.save()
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
