extends SceneTree
## Renders res://icon.svg into the PNG sizes of a macOS iconset (run once after editing the SVG):
##   tools/godot.sh -s res://tools/make_icon.gd && iconutil -c icns app/icon/TableImp.iconset -o app/icon/icon.icns \
##     && rm -rf app/icon/TableImp.iconset
## Output: app/icon/icon.png (1024 px) + the temporary app/icon/TableImp.iconset/ for iconutil.
## project.godot uses res://icon.svg (config/icon) and res://app/icon/icon.icns (config/macos_native_icon).

const SIZES := [16, 32, 64, 128, 256, 512, 1024]


func _init() -> void:
	var svg := FileAccess.get_file_as_string("res://icon.svg")
	var out_dir := ProjectSettings.globalize_path("res://app/icon")
	var set_dir := out_dir.path_join("TableImp.iconset")
	DirAccess.make_dir_recursive_absolute(set_dir)
	for px: int in SIZES:
		var img := Image.new()
		var err := img.load_svg_from_string(svg, px / 1024.0)
		if err != OK:
			print("ICON FAIL: ", error_string(err))
			quit(1)
			return
		if px <= 512:
			img.save_png(set_dir.path_join("icon_%dx%d.png" % [px, px]))
		if px >= 32:
			var half := px / 2
			img.save_png(set_dir.path_join("icon_%dx%d@2x.png" % [half, half]))
		if px == 1024:
			img.save_png(out_dir.path_join("icon.png"))
	print("ICON OK: ", out_dir)
	quit(0)
