class_name AppAssets
extends RefCounted
## The standard files of the app: res://assets (textures, icons, sounds …). Finds, lists and reads them. Static, headless-safe.
##
##   AppAssets.at("sounds/steps/grass")                       full path of a folder or file
##   AppAssets.files(AppAssets.at("icons"), ["svg"])          every file in it, also ones that were just dropped in
##   AppAssets.find(folder, "clouds", AppAssets.IMAGES)       the file with this name, whatever its format ("" = none)
##   AppAssets.real(path)                                     the path as the file is spelled (.JPG, .PNG), "" = none
##   AppAssets.image(path) / audio(path) / text(path) / data(path)     null / null / "" / {} when missing or broken
##
## Nothing here fails: a missing or damaged file gives the empty value and one warning, the caller has its own fallback
## (MapTextures the generated picture, UI.icon a neutral sign, sounds stay silent).
## The file itself is read when it is there, so a swapped file counts at the next start without a new import. In the exported app
## some files (sounds) only exist in their imported form: then the ResourceLoader delivers them.
## Pictures and drawings are shipped as they are (importer "keep", written by tools/keep_assets.sh).

const STANDARD := "res://assets"
const IMAGES: Array[String] = ["png", "webp", "jpg", "jpeg"]        # the first one wins when a name is there twice
const AUDIO: Array[String] = ["ogg", "wav", "mp3"]

## Tests point this to a folder of their own (use_root), so that they never touch the real files.
static var root := STANDARD
static var _warned: Dictionary = {}
## The app runs from its exported pack: imported files (sounds) are there without their original.
static var _packed := OS.has_feature("template") or not FileAccess.file_exists("res://project.godot")


static func at(rel: String) -> String:
	return root.path_join(rel)


## Another folder instead of res://assets ("" = the standard one again). Forgets everything read so far.
static func use_root(dir: String) -> void:
	root = STANDARD if dir.is_empty() else dir
	_warned.clear()
	IconData.forget()
	MapTextures.forget()
	GroundKinds.forget()
	GenEngine._data.clear()
	GenEngine._mark = 0
	GenLists._defs.clear()


## The file names of a folder as they are really spelled.
static func _names(folder: String) -> Array:
	var out := {}
	if DirAccess.dir_exists_absolute(folder):
		for f in DirAccess.get_files_at(folder):
			if _packed:                            # the exported app lists "rain.ogg.import" instead of "rain.ogg"
				f = f.trim_suffix(".import").trim_suffix(".remap")
			if not f.begins_with("."):
				out[f] = true
	return out.keys()


## Full paths of the files of a folder with one of these extensions, sorted by name (thunder2 before thunder10).
static func files(folder: String, extensions: Array) -> PackedStringArray:
	var list := _names(folder).filter(func(f: String) -> bool: return extensions.has(f.get_extension().to_lower()))
	list.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	var out := PackedStringArray()
	for f: String in list:
		out.append(folder.path_join(f))
	return out


## {name in small letters: full path} of a folder: finds "card.PNG" as "card.png".
static func listing(folder: String) -> Dictionary:
	var out := {}
	for f: String in _names(folder):
		out[f.to_lower()] = folder.path_join(f)
	return out


## The file `stem` of a folder in the first of these formats ("" = none), spelled as it is.
static func find(folder: String, stem: String, extensions: Array) -> String:
	return pick(listing(folder), stem, extensions)


## The same from a listing() that is already there.
static func pick(list: Dictionary, stem: String, extensions: Array) -> String:
	for ext: String in extensions:
		var p := str(list.get((stem + "." + ext).to_lower(), ""))
		if not p.is_empty():
			return p
	return ""


## The path of a file as it is spelled ("" = there is none). The exported app tells capitals from small letters, the Mac's and
## Windows' file systems do not: a "clouds.JPG" must not work in one and be missing in the other.
static func real(path: String) -> String:
	if _there(path):
		return path
	return str(listing(path.get_base_dir()).get(path.get_file().to_lower(), "")) if not path.get_file().is_empty() else ""


static func _there(path: String) -> bool:
	return FileAccess.file_exists(path) or (_packed and ResourceLoader.exists(path))


static func exists(path: String) -> bool:
	return not real(path).is_empty()


static func text(path: String) -> String:
	path = real(path)
	return FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""


## A JSON file as a Dictionary (comments and trailing commas are fine).
static func data(path: String) -> Dictionary:
	path = real(path)
	if not FileAccess.file_exists(path):
		return {}
	var d: Variant = LibImport.parse_json_lenient(text(path))
	if d is Dictionary:
		return d
	warn(path)
	return {}


## A picture, not larger than `max_side` (0 = as it is), without mipmaps. Any thread.
static func image(path: String, max_side: int = 0) -> Image:
	path = real(path)
	if path.is_empty():
		return null
	var img: Image = null
	if FileAccess.file_exists(path):
		img = LibImport.load_image(path)
	else:
		var tex := load(path) as Texture2D
		img = tex.get_image() if tex != null else null
	if img == null or img.is_empty() or (img.is_compressed() and img.decompress() != OK):
		warn(path)
		return null
	if img.has_mipmaps():
		img.clear_mipmaps()
	var size := fitted(img.get_size(), max_side)
	if size != img.get_size():
		img.resize(size.x, size.y, Image.INTERPOLATE_LANCZOS)
	return img


## Size of a picture as image() returns it; (0, 0) = not readable. A PNG or WebP is not decoded for it.
static func image_size(path: String, max_side: int = 0) -> Vector2i:
	path = real(path)
	if path.is_empty():
		return Vector2i.ZERO
	var f := FileAccess.open(path, FileAccess.READ)
	if f != null and f.get_length() > 30:
		var head := f.get_buffer(30)
		if head.slice(0, 4).hex_encode() == "89504e47":
			f.big_endian = true
			f.seek(16)
			var w := f.get_32()
			var h := f.get_32()
			return fitted(Vector2i(w, h), max_side) if w > 0 and h > 0 and w <= 16384 and h <= 16384 else Vector2i.ZERO
		if head.slice(0, 4).get_string_from_ascii() == "RIFF" and head.slice(8, 12).get_string_from_ascii() == "WEBP":
			var size := _webp_size(head)
			if size != Vector2i.ZERO:
				return fitted(size, max_side)
	var img := image(path, max_side)
	return img.get_size() if img != null else Vector2i.ZERO


# from the first 30 bytes; (0, 0) = another kind of WebP
static func _webp_size(head: PackedByteArray) -> Vector2i:
	match head.slice(12, 16).get_string_from_ascii():
		"VP8X":
			return Vector2i(head.decode_u16(24) | head[26] << 16, head.decode_u16(27) | head[29] << 16) + Vector2i.ONE
		"VP8L":
			var bits := head.decode_u32(21)
			return Vector2i(bits & 0x3fff, bits >> 14 & 0x3fff) + Vector2i.ONE if head[20] == 0x2f else Vector2i.ZERO
		"VP8 ":
			return Vector2i(head.decode_u16(26) & 0x3fff, head.decode_u16(28) & 0x3fff)
	return Vector2i.ZERO


static func fitted(size: Vector2i, max_side: int) -> Vector2i:
	var long := maxi(size.x, size.y)
	if max_side <= 0 or long <= max_side:
		return size
	return Vector2i((Vector2(size) * float(max_side) / float(long)).round()).max(Vector2i.ONE)


static func audio(path: String) -> AudioStream:
	path = real(path)
	if path.is_empty():
		return null
	var s: AudioStream = LibImport.load_audio(path) if FileAccess.file_exists(path) else load(path) as AudioStream
	if s == null:
		warn(path)
	return s


## Says once that a file cannot be used.
static func warn(path: String) -> void:
	if not _warned.has(path):
		_warned[path] = true
		push_warning("Standard file cannot be read, the built-in replacement is used: " + path)
