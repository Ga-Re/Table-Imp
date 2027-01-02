class_name NoteImages
extends RefCounted
## Pictures of notes beyond storage (notesimg, wave 9): showing one on the player display, copying it to the
## system clipboard and reading copied Finder files. Storage / links: core/notes.gd (attachment API).
##
##   NoteImages.show_on_tv(owner, abs_path, caption, note)   # Play handout (TV + player phones)
##   NoteImages.copy_image(abs_path, markdown)                # picture + its Markdown on the clipboard
##   NoteImages.clipboard_files(cb)                           # paths of files copied in Finder / Explorer

## Library tag of pictures that were shown from a note (English source; created in the active language).
const TV_TAG := "Note picture"
## Library item ids of pictures already shown ("abs path:mtime" -> id).
static var _tv_items: Dictionary = {}


## Shows a note picture as a handout on the player display through Play's public handout API. The picture
## is added to the library once (kind "handout", identical content is never copied twice) — that is the
## handout path the TV and the player phones already understand. GIF / BMP / TGA are converted to PNG first
## (the library imports GIFs as video). Respects Play: nothing is shown without a running scene; while the
## player display is closed the handout waits there (and reaches phones only when the GM allowed that).
## A picture of a note that is not marked "Visible to players" asks first.
static func show_on_tv(owner: Node, abs_path: String, caption: String, note: Dictionary = {}) -> void:
	if abs_path.is_empty() or not FileAccess.file_exists(abs_path):
		App.toast(I18n.t("The picture file is missing."), "warning")
		return
	if not Play.is_running():
		App.toast(I18n.t("Start a scene in Play first – handouts appear on the player display while a scene is running."), "warning")
		return
	var go := func() -> void: _show(abs_path, caption)
	if not note.is_empty() and not bool(note.get("player_visible", false)):
		UI.confirm(owner, I18n.t("Show on TV"), I18n.t("This note is not marked as visible to players. Show this picture on the player display anyway?"), go, I18n.t("Show on TV"))
		return
	go.call()


static func _show(abs_path: String, caption: String) -> void:
	if not _known_item(abs_path).is_empty():
		_show_prepared(abs_path, "", caption)
		return
	# notesimg-fix: GIF / BMP / TGA are converted on a worker thread (a 2000 px GIF took 838 ms on the main thread)
	prepare_for_tv(abs_path, func(src: String) -> void: _show_prepared(abs_path, src, caption))


## Library item made for this file by an earlier "Show on TV" ({} when none / deleted since).
static func _known_item(abs_path: String) -> Dictionary:
	var id := str(_tv_items.get("%s:%d" % [abs_path, FileAccess.get_modified_time(abs_path)], ""))
	return {} if id.is_empty() else Library.get_item(id)


static func _show_prepared(abs_path: String, src: String, caption: String) -> void:
	var key := "%s:%d" % [abs_path, FileAccess.get_modified_time(abs_path)]
	var item := _known_item(abs_path)
	if item.is_empty() and not src.is_empty():
		item = _import_handout(src)
		if not item.is_empty():
			_tv_items[key] = str(item["id"])        # the next "Show on TV" of this file skips the import
	if item.is_empty():
		App.toast(I18n.t("The picture could not be prepared for the player display."), "error")
		return
	if not Play.is_running():
		return                                   # the scene ended while the picture was converted
	var title := caption if not caption.strip_edges().is_empty() else abs_path.get_file().get_basename()
	Play.show_handout({"id": "note-image-" + str(item["id"]), "title": title, "caption": caption.strip_edges(), "asset_id": str(item["id"])})
	if Play.is_player_window_open():
		App.toast(I18n.t("Shown on the player display."), "success")
	else:
		App.toast(I18n.t("The player display is closed – the picture appears as soon as you open it."), "info")


## Library item (kind "handout") holding the picture; imported on first use. {} on failure.
## Synchronous (decodes GIF / BMP / TGA on the calling thread) — the UI uses prepare_for_tv() instead.
static func library_item_for(abs_path: String) -> Dictionary:
	var src := tv_source(abs_path, App.cache_dir("note_images"))
	return {} if src.is_empty() else _import_handout(src)


## File the library can import as a handout for `abs_path` -> cb.call(path) on the main thread ("" on failure).
## Formats the library shows as pictures are used as they are; GIF / BMP / TGA become a PNG in the cache,
## converted on a worker thread.
static func prepare_for_tv(abs_path: String, cb: Callable) -> void:
	if _library_format(abs_path):
		cb.call(abs_path)
		return
	var cache := App.cache_dir("note_images")
	Store.spawn(func() -> void:
		cb.call_deferred(tv_source(abs_path, cache)), "note picture for the TV")


## Thread-safe part of prepare_for_tv(): `abs_path` itself or its PNG conversion inside `cache_dir` ("" on failure).
static func tv_source(abs_path: String, cache_dir: String) -> String:
	if _library_format(abs_path):
		return abs_path
	var img := RichImage.decode(abs_path)
	if img == null or img.is_empty():
		return ""
	var bytes := img.save_png_to_buffer()
	var src := cache_dir.path_join("%s-%s.png" % [Store.slugify(abs_path.get_file().get_basename(), 40), Notes.attachment_hash(bytes).left(10)])
	if not FileAccess.file_exists(src) and not Store.write_bytes(src, bytes):
		return ""
	return src


static func _library_format(abs_path: String) -> bool:
	return ["png", "jpg", "jpeg", "webp", "svg"].has(abs_path.get_extension().to_lower())


static func _import_handout(src: String) -> Dictionary:
	return Library.import_file(src, {"kind": "handout", "silent": true, "tags": [I18n.t(TV_TAG)]})


## Puts the picture on the system clipboard (as picture data plus its Markdown text, so pasting into this app keeps the same
## file and other apps get the picture). On Linux / on failure: the Markdown text.
static func copy_image(abs_path: String, markdown: String) -> void:
	DisplayServer.clipboard_set(markdown)
	if OS.get_name() == "Windows" and not App.is_headless() and FileAccess.file_exists(abs_path):
		var tmp := App.cache_dir("note_images").path_join("clipboard.png")
		Store.spawn(func() -> void: copy_windows(abs_path, markdown, tmp), "copy note picture")
		return
	if OS.get_name() != "macOS" or App.is_headless() or not FileAccess.file_exists(abs_path):
		return
	var ext := abs_path.get_extension().to_lower()
	var cls := "«class PNGf»"
	if ext == "jpg" or ext == "jpeg":
		cls = "JPEG picture"
	elif ext == "gif":
		cls = "GIF picture"
	elif ext != "png":
		return                                   # other formats: the Markdown text only
	var script := "set the clipboard to {%s:(read (POSIX file %s) as %s), «class utf8»:%s}" % [cls, _as_str(abs_path), cls, _as_str(markdown)]
	Store.spawn(func() -> void:
		var out: Array = []
		OS.execute("osascript", PackedStringArray(["-e", script]), out, true), "copy note picture")


## THREAD-SAFE, BLOCKING. Picture, its PNG data (keeps what is transparent) and the text on the clipboard of Windows. tmp: a PNG
## for the formats Windows does not read itself. -> did it work
static func copy_windows(abs_path: String, markdown: String, tmp: String) -> bool:
	var png := abs_path
	if abs_path.get_extension().to_lower() != "png":
		var img := RichImage.decode(abs_path)
		if img == null or img.is_empty() or not Store.write_bytes(tmp, img.save_png_to_buffer()):
			return false
		png = tmp
	var r := Platform.powershell("""
Load-Part 'System.Windows.Forms'
Load-Part 'System.Drawing'
$path = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String((Next)))
$text = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String((Next)))
$bytes = [IO.File]::ReadAllBytes($path)
$all = [Windows.Forms.DataObject]::new()
$all.SetImage([Drawing.Image]::FromStream([IO.MemoryStream]::new($bytes)))
$all.SetData('PNG', $false, [IO.MemoryStream]::new($bytes))
if ($text) { $all.SetText($text, [Windows.Forms.TextDataFormat]::UnicodeText) }
[Windows.Forms.Clipboard]::SetDataObject($all, $true, 20, 50)
""", [Marshalls.utf8_to_base64(png), Marshalls.utf8_to_base64(markdown)])
	return bool(r["ok"])


## THREAD-SAFE, BLOCKING. The files copied in the Explorer.
static func files_windows() -> PackedStringArray:
	var r := Platform.powershell("""
Load-Part 'System.Windows.Forms'
foreach ($f in [Windows.Forms.Clipboard]::GetFileDropList()) { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($f)) }
""")
	var out := PackedStringArray()
	for l: String in r["lines"]:
		var p := Marshalls.base64_to_utf8(l).replace("\\", "/")
		if p.is_absolute_path() and FileAccess.file_exists(p):
			out.append(p)
	return out


## Paths of the files copied in Finder (macOS) or the Explorer (Windows) -> cb.call(PackedStringArray) on the main thread (empty when the
## clipboard holds no file). Finder puts only the file NAME on the text clipboard and the file's ICON as picture
## data, so this asks the system for the copied file URL (osascript, worker thread).
static func clipboard_files(cb: Callable) -> void:
	if OS.get_name() == "Windows" and not App.is_headless():
		Store.spawn(func() -> void: cb.call_deferred(files_windows()), "clipboard files")
		return
	if OS.get_name() != "macOS" or App.is_headless():
		cb.call(PackedStringArray())
		return
	Store.spawn(func() -> void:
		var out: Array = []
		var code := OS.execute("osascript", PackedStringArray(["-e", "POSIX path of (the clipboard as «class furl»)"]), out, true)
		var paths := PackedStringArray()
		if code == 0 and not out.is_empty():
			var p := str(out[0]).strip_edges()
			if p.is_absolute_path() and FileAccess.file_exists(p):
				paths.append(p)
		cb.call_deferred(paths), "clipboard files")


## AppleScript string literal.
static func _as_str(s: String) -> String:
	return "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"") + "\""


## True when the clipboard text is just a file name of a picture (what Finder puts there for a copied file).
static func looks_like_copied_file_name(text: String) -> bool:
	var t := text.strip_edges()
	return not t.is_empty() and not t.contains("\n") and not t.contains("/") and Notes.IMAGE_EXTS.has(t.get_extension().to_lower())


## Picture files named in a pasted text: absolute paths or file:// URLs, one per line (all lines must be such
## files). Empty when the text is anything else.
static func image_paths_in_text(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	for line in text.strip_edges().split("\n", false):
		var p := line.strip_edges().trim_prefix("\"").trim_suffix("\"").replace("\\", "/") if OS.get_name() == "Windows" else line.strip_edges()      # "Copy as path"
		if p.begins_with("file://"):
			p = Platform.local_path(p.uri_file_decode())
		if not p.is_absolute_path() or not FileAccess.file_exists(p) or not Notes.IMAGE_EXTS.has(p.get_extension().to_lower()):
			return PackedStringArray()
		out.append(p)
	return out
