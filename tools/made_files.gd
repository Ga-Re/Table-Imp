extends RefCounted
## Which files of a folder a script wrote last: <folder>/generated.json = {"about": …, "files": {"terrain/grass.png": sha256}}.
## A file that looks different now was changed by hand: the script leaves it alone and names it. So it does with a picture that
## was swapped for one of another format (grass.png deleted, grass.webp put in): a new grass.png would win over it.
##
##   var made := MadeFiles.new("res://assets/textures", force)
##   if made.may_write("terrain/grass.png"): img.save_png(made.path("terrain/grass.png")); made.wrote("terrain/grass.png")
##   made.save()

const FILE := "generated.json"
const PICTURES: Array[String] = ["png", "webp", "jpg", "jpeg"]      # AppAssets.IMAGES (its class is not there yet in a -s script)

var folder := ""
var force := false
var changed := PackedStringArray()       # left alone
var _files: Dictionary = {}


func _init(p_folder: String, p_force: bool = false) -> void:
	folder = p_folder
	force = p_force
	if FileAccess.file_exists(path(FILE)):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path(FILE)))
		if d is Dictionary and (d as Dictionary).get("files") is Dictionary:
			_files = d["files"]


func path(rel: String) -> String:
	return folder.path_join(rel)


func may_write(rel: String) -> bool:
	var there := FileAccess.file_exists(path(rel))
	var swapped := "" if there else _swapped(rel)
	if force or (swapped.is_empty() and (not there or FileAccess.get_sha256(path(rel)) == str(_files.get(rel, "")))):
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path(rel).get_base_dir()))
		return true
	changed.append(rel if swapped.is_empty() else swapped)
	return false


# the picture of the same name with another ending ("" = none)
func _swapped(rel: String) -> String:
	var dir := path(rel).get_base_dir()
	if PICTURES.has(rel.get_extension()) and DirAccess.dir_exists_absolute(dir):
		for f in DirAccess.get_files_at(dir):
			if PICTURES.has(f.get_extension().to_lower()) and f.get_basename().to_lower() == rel.get_file().get_basename().to_lower():
				return rel.get_base_dir().path_join(f)
	return ""


func wrote(rel: String) -> void:
	_files[rel] = FileAccess.get_sha256(path(rel))


func save() -> void:
	_files.sort()
	var f := FileAccess.open(path(FILE), FileAccess.WRITE)
	f.store_string(JSON.stringify({"about": "Written by the tools: SHA-256 of every file as it was made. A file with another hash was changed by hand and stays.", "files": _files}, "\t") + "\n")
	f.close()
	for rel in changed:
		print("CHANGED BY HAND, left as it is (--force overwrites): ", path(rel))
