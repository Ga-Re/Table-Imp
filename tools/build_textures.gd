extends SceneTree
## Writes the built-in map textures (MapTextures.BUILTIN) as WebP files (lossless) to assets/textures/<category>/<key>.webp. The app shows the
## files; the generator is only the fallback for a missing or broken one. Files changed by hand stay.
##   tools/godot.sh -s res://tools/build_textures.gd [-- --force]


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	# loaded here: a -s script is compiled before the autoloads that MapTextures needs
	var textures: GDScript = load("res://map/map_textures.gd")
	var made: RefCounted = (load("res://tools/made_files.gd") as GDScript).new("res://assets/textures", OS.get_cmdline_user_args().has("--force"))
	var n := 0
	var table: Dictionary = textures.get("BUILTIN")
	for key: String in table:
		var rel := "%s/%s.webp" % [table[key]["category"], key]
		if made.may_write(rel):
			var img: Image = textures.call("generate", key)
			if img.save_webp(made.path(rel), false) == OK:
				made.wrote(rel)
				n += 1
	made.save()
	print("TEXTURES %d written, %d left alone" % [n, made.changed.size()])
	quit()
