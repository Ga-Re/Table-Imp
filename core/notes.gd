extends Node
## Autoload `Notes`: Markdown notes with flat YAML frontmatter, stored as plain .md files.
##
## Files:  <workspace>/campaigns/<cid>/notes/<slug>-<id6>.md   (campaign notes)
##         <workspace>/notes/<slug>-<id6>.md                    (global notes, campaign == "")
##
## Frontmatter keys (flat, Obsidian compatible):
##   dmc_id, dmc_type, dmc_campaign, dmc_session, dmc_scene, title, tags, dmc_player_visible
## dmc_type: note | campaign | session | scene | npc | location | handout | journal | inbox
##
## Note dict: {id, title, type, campaign, session, scene, tags: Array, player_visible: bool,
##             folder: String, path: String (absolute), mtime: int, body: String, extra: Dictionary}
##
## FOLDERS are real sub-directories of the notes root of a campaign ("" = global notes):
##   <root>/<folder>/<slug>-<id6>.md      folder = relative path with "/" ("" = root, "NPCs/Villains")
## `folder` is derived from the file location (never stored in frontmatter), so folders made in
## Finder/Obsidian show up after rescan(). Folder names are user data (not translated).
## `list_*` return light entries WITHOUT "body"; use get_note(id) for the full note.
## Entries and notes of a file that is empty now (cut off, or a sync is still writing it) have `blank` = true: what they say
## is not the text of the note, so nothing may be taken over from it.
## `extra` carries unknown frontmatter keys so external tools' properties survive round trips.

signal changed(note_id: String)
## A folder was created / renamed / deleted in the notes root of `campaign_id`.
signal folders_changed(campaign_id: String)

const TYPES := ["note", "campaign", "session", "scene", "npc", "location", "handout", "journal", "quest", "inbox"]
## English source labels — display with Notes.type_label(type) (translated).
const TYPE_LABELS := {
	"note": "Note", "campaign": "Campaign", "session": "Session", "scene": "Scene", "npc": "NPC",
	"location": "Location", "handout": "Handout", "journal": "Journal", "quest": "Quest", "inbox": "Inbox",
}
const _KNOWN := ["dmc_id", "dmc_type", "dmc_campaign", "dmc_session", "dmc_scene", "title", "tags", "dmc_player_visible"]

var _index: Dictionary = {}              # id -> light entry; change it with _index_put / _index_erase (or _index_changed)
var _sorted: Array[Dictionary] = []      # the entries of _index by title (see _sorted_notes)
var _sorted_ok := false
## Grows with every change of the index, also when get_note() finds a file that was changed outside (no `changed` signal
## then): a cache built from list_notes() is valid while this number is the same.
var revision := 0
var _unread := PackedStringArray()       # note files the last rescan() could not read


func _ready() -> void:
	parse_image_refs("![a](b) `c` ![[d.png|1]]")     # notesimg: compile the shared regexes before worker threads use them
	App.workspace_changed.connect(rescan)
	rescan()


## Re-read all note files from disk (after sync or external edits). A file that cannot be read keeps the entry it had and is
## never written; an empty file is listed but not written.
func rescan() -> void:
	var before := {}                     # path -> entry
	for e: Dictionary in _index.values():
		before[str(e["path"])] = e
	var unread := PackedStringArray()
	var kept: Array[Dictionary] = []
	_index.clear()
	_index_changed()
	_name_mutex.lock()
	_name_cache.clear()
	_name_mutex.unlock()
	_missing_names.clear()
	var roots: Array[String] = [App.ws("notes")]
	for cid in Store.list_dirs(App.ws("campaigns")):
		roots.append(App.ws("campaigns", cid, "notes"))
	for root in roots:
		var paths := Store.walk(root, PackedStringArray(["md"]))
		paths.append_array(Store.pending_new_files(root))        # new notes that could not be saved yet stay listed
		for path in paths:
			var r := Store.read_text_checked(path)
			if not bool(r["ok"]):
				if int(r["error"]) != ERR_FILE_NOT_FOUND:
					unread.append(path)
					if before.has(path):
						kept.append(before[path])
				continue
			var entry := _entry_of(path, str(r["text"]), false, before.get(path, {}))
			if str(r["text"]).strip_edges().is_empty():
				kept.append(entry)
				continue
			var id := str(entry["id"])
			if _index.has(id) and str(_index[id]["path"]) != path:
				# Two files share one dmc_id (Finder duplicate, cloud conflict copy): the newer file
				# becomes a note of its own with a fresh id so both stay visible.
				var other: Dictionary = _index[id]
				# the file named after the id (<slug>-<id6>.md) keeps it; otherwise the older one does
				var this_named := path.get_file().get_basename().ends_with("-" + id.right(6))
				var other_named := str(other["path"]).get_file().get_basename().ends_with("-" + id.right(6))
				var newer_is_this := other_named and not this_named
				if this_named == other_named:
					newer_is_this = int(entry["mtime"]) > int(other["mtime"]) or \
						(int(entry["mtime"]) == int(other["mtime"]) and path > str(other["path"]))
				var victim := path if newer_is_this else str(other["path"])
				var fresh := _reassign_id(victim)
				if fresh.is_empty():
					continue
				if newer_is_this:
					entry = fresh
				else:
					_index[id] = entry
					entry = fresh
			_index[str(entry["id"])] = entry
	for entry in kept:                   # after the others: a note that was moved here keeps its id in the new file
		if _index.has(str(entry["id"])):
			if unread.has(str(entry["path"])):
				continue
			entry["id"] = Store.new_id()
		_index[str(entry["id"])] = entry
	for path in unread:
		if not _unread.has(path):
			App.toast(I18n.t("%d note files could not be read. They stay as they are.") % unread.size(), "warning")
			break
	_unread = unread
	_index_changed()
	_warm_names(roots)
	changed.emit("")


## Note files (absolute paths) the last rescan() found but could not read, e.g. cloud files that are not on this Mac.
func unreadable_files() -> PackedStringArray:
	return _unread


## notesimg-fix: builds the picture-name maps of the notes roots on a worker thread, so the first lookup of a
## picture by name (handouts, Obsidian embeds) does not walk the folders on the main thread.
func _warm_names(roots: Array[String]) -> void:
	var list := roots.duplicate()
	Store.spawn(func() -> void:
		for root: String in list:
			if not DirAccess.dir_exists_absolute(root):
				continue
			var map := image_names(root)
			_name_mutex.lock()
			if not _name_cache.has(root):
				# counts as old: the first lookup that misses still re-walks once (files added since the warm-up)
				_name_cache[root] = {"t": -1000000, "map": map}
			_name_mutex.unlock(), "warm picture names")


## Gives the note file at `path` a new dmc_id (rewrites its frontmatter) and returns its light entry.
func _reassign_id(path: String) -> Dictionary:
	var r := Store.read_text_checked(path)
	if not bool(r["ok"]) or str(r["text"]).strip_edges().is_empty():
		return {}                        # never write back what was not read
	var n := parse(str(r["text"]), path.get_file().get_basename())
	n["id"] = Store.new_id()
	if not Store.write_text(path, compose(n), false):
		return {}
	push_warning("Notes: %s shared its dmc_id with another file and got the new id %s" % [path, n["id"]])
	return _read_entry(path, false)


## Light entries sorted by title ("*" = of all campaigns, "" = the general notes). The array is the caller's own copy.
func list_notes(campaign_id: String = "*") -> Array[Dictionary]:
	if campaign_id == "*":
		return _sorted_notes().duplicate()
	var out: Array[Dictionary] = []
	for e in _sorted_notes():
		if e["campaign"] == campaign_id:
			out.append(e)
	return out


## The kept sorted list: read only, never hand it out.
func _sorted_notes() -> Array[Dictionary]:
	if not _sorted_ok or _sorted.size() != _index.size():
		_sorted.assign(_index.values())
		_sorted.sort_custom(_by_title)
		_sorted_ok = true
	return _sorted


static func _by_title(a: Dictionary, b: Dictionary) -> bool:
	var c := str(a["title"]).naturalnocasecmp_to(str(b["title"]))
	return c < 0 if c != 0 else str(a["id"]) < str(b["id"])


## The index changed in a way _index_put / _index_erase do not cover.
func _index_changed() -> void:
	_sorted_ok = false
	revision += 1


func _index_put(e: Dictionary) -> void:
	var id := str(e["id"])
	_unsort(id)
	_index[id] = e
	if _sorted_ok:
		_sorted.insert(_sorted.bsearch_custom(e, _by_title), e)
	revision += 1


func _index_erase(id: String) -> void:
	_unsort(id)
	_index.erase(id)
	revision += 1


## Takes the entry of `id` out of the sorted list; not where it belongs: the list is sorted again on the next use.
func _unsort(id: String) -> void:
	if not _sorted_ok or not _index.has(id):
		return
	var i := _sorted.bsearch_custom(_index[id], _by_title)
	if i < _sorted.size() and is_same(_sorted[i], _index[id]):
		_sorted.remove_at(i)
	else:
		_sorted_ok = false


func notes_for_session(session_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in _sorted_notes():
		if e["session"] == session_id and e["scene"] == "":
			out.append(e)
	return out


func notes_for_scene(scene_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in _sorted_notes():
		if e["scene"] == scene_id:
			out.append(e)
	return out


func has_note(id: String) -> bool:
	return _index.has(id)


## What the index knows about a note: everything but the "body", without a look at the disk. For lists, titles and fields; belongs
## to the index, so only to be read. {} if unknown.
func entry(id: String) -> Dictionary:
	return _index.get(id, {})


## Full note including "body" (read fresh from disk). {} if unknown or if the file cannot be read now (its entry stays).
func get_note(id: String) -> Dictionary:
	if not _index.has(id):
		return {}
	var n := _read_entry(_index[id]["path"], true, _index[id])
	if n.is_empty():
		return {}
	var e := _light(n)
	if e != _index[id] or str(e["id"]) != id:      # changed outside
		if str(e["id"]) == id:
			_index_put(e)
		else:
			_index[id] = e
			_index_changed()
	if str(n.get("body", "")).contains("!["):
		_recent_reads.append({"path": str(n["path"]), "body": str(n["body"])})
		if _recent_reads.size() > 32:
			_recent_reads.pop_front()
	return n


## Translated display label of a note type.
func type_label(type: String) -> String:
	return I18n.t(str(TYPE_LABELS.get(type, type)))


## opts: type, session, scene, tags, body, player_visible, folder, from_path (file of the note the body was copied from)
## notesimg-fix: a body copied from another note (duplicate campaign / session / scene) keeps its pictures: when its
## image links do not work from the new place, they are re-pointed relative to the new file and pictures of another
## notes root are copied into this root's attachments. The source is `from_path`, or else the note whose identical
## body was read last through get_note() (that is how copies are made).
func create_note(campaign_id: String, title: String, opts: Dictionary = {}) -> Dictionary:
	var id := Store.new_id()
	var n := {
		"id": id, "title": title, "type": str(opts.get("type", "note")),
		"campaign": campaign_id, "session": str(opts.get("session", "")), "scene": str(opts.get("scene", "")),
		"tags": opts.get("tags", []), "player_visible": bool(opts.get("player_visible", false)),
		"body": str(opts.get("body", "")), "extra": {}, "mtime": 0,
	}
	n["folder"] = clean_folder(str(opts.get("folder", "")))
	n["path"] = folder_path(campaign_id, n["folder"]).path_join("%s-%s.md" % [Store.slugify(title), id.right(6)])
	if str(n["body"]).contains("!["):
		n["body"] = adopt_copied_body(str(n["body"]), str(n["path"]), str(opts.get("from_path", "")))
	save_note(n)
	return n


## Body of a note copied to `new_path` with its pictures working there (see create_note). Unchanged when every
## local image link already works from `new_path` or the source is unknown.
func adopt_copied_body(body: String, new_path: String, from_path: String = "") -> String:
	if not has_broken_image_links(body, new_path):
		return body
	var src := from_path
	if src.is_empty():
		for k in range(_recent_reads.size() - 1, -1, -1):
			var r: Dictionary = _recent_reads[k]
			if str(r["body"]) == body and str(r["path"]) != new_path:
				src = str(r["path"])
				break
	if src.is_empty() or src == new_path:
		return body
	return relocate_attachments(body, src, new_path)


## True when a local image link of `body` does not reach its file from a note at `path` the way other apps read
## it (Markdown links literally relative to the note; embeds by Obsidian's rules inside the note's root).
func has_broken_image_links(body: String, path: String) -> bool:
	var dir := path.get_base_dir()
	var root := root_of_path(path)
	for ref in parse_image_refs(body):
		if bool(ref["remote"]):
			continue
		var p := str(ref["path"])
		if str(ref["kind"]) == "wiki":
			if resolve_target(dir, root, str(ref["target"]), true, _names_for(root, false)).is_empty():
				return true
			continue
		if p.begins_with("file://"):
			p = p.substr(7)
		if p.is_absolute_path():
			continue
		if not FileAccess.file_exists(dir.path_join(p).simplify_path()):
			return true
	return false


## Writes frontmatter + body to note.path (creates the file if needed). -> true when it is on disk. false: not saved yet –
## Store tells the user and tries again by itself; get_note() already gives the new text.
func save_note(n: Dictionary) -> bool:
	if str(n.get("path", "")).is_empty():
		n["path"] = folder_path(str(n.get("campaign", "")), clean_folder(str(n.get("folder", "")))).path_join("%s-%s.md" % [Store.slugify(n["title"]), str(n["id"]).right(6)])
	Store.ensure_dir(str(n["path"]).get_base_dir())
	var ok := Store.write_text(n["path"], compose(n))
	if ok:
		n["mtime"] = FileAccess.get_modified_time(n["path"])
	n["folder"] = _folder_of(n["path"], str(n.get("campaign", "")))
	n.erase("blank")
	_index_put(_light(n))
	changed.emit(n["id"])
	return ok


func delete_note(id: String) -> void:
	if not _index.has(id):
		return
	Store.trash(_index[id]["path"])
	_index_erase(id)
	changed.emit(id)


# ---------------------------------------------------------------- folders

## Normalised folder path: forward slashes, no leading/trailing slash, no "."/".." parts,
## each part a safe file name. "" = notes root.
func clean_folder(folder: String) -> String:
	var parts := PackedStringArray()
	for part in folder.replace("\\", "/").split("/", false):
		var s := Store.safe_filename(part.strip_edges())
		if s.is_empty() or s == "." or s == ".." or s.begins_with("."):
			continue
		parts.append(s)
	return "/".join(parts)


## Absolute directory of a folder inside the notes root of `campaign_id` ("" = global notes).
func folder_path(campaign_id: String, folder: String = "") -> String:
	var root := _dir_for(campaign_id)
	return root if folder.is_empty() else root.path_join(folder)


## All folders (relative paths, nested ones included, also empty ones) of a notes root, sorted.
func list_folders(campaign_id: String = "") -> PackedStringArray:
	var out := PackedStringArray()
	_collect_folders(_dir_for(campaign_id), "", out)
	return out


## Notes directly inside `folder` (not in sub-folders) of a campaign's notes root.
func notes_in_folder(campaign_id: String, folder: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in _sorted_notes():
		if e["campaign"] == campaign_id and str(e.get("folder", "")) == folder:
			out.append(e)
	return out


## Creates the folder (and parents). Returns the cleaned relative path ("" if the name is invalid).
func create_folder(campaign_id: String, folder: String) -> String:
	var f := clean_folder(folder)
	if f.is_empty():
		return ""
	Store.ensure_dir(folder_path(campaign_id, f))
	folders_changed.emit(campaign_id)
	return f


## Rename or move a folder (with all notes and sub-folders). Returns the new path, "" on failure
## (invalid name, target exists, moving into itself).
func rename_folder(campaign_id: String, folder: String, new_folder: String) -> String:
	var from := clean_folder(folder)
	var to := clean_folder(new_folder)
	if from.is_empty() or to.is_empty() or from == to or (to + "/").begins_with(from + "/"):
		return ""
	var a := folder_path(campaign_id, from)
	var b := folder_path(campaign_id, to)
	if not DirAccess.dir_exists_absolute(a) or DirAccess.dir_exists_absolute(b):
		return ""
	Store.ensure_dir(b.get_base_dir())
	if DirAccess.rename_absolute(a, b) != OK:
		return ""
	Store.move_pending(a, b)
	for id in _index:
		var e: Dictionary = _index[id]
		if str(e["campaign"]) == campaign_id and (str(e["folder"]) == from or str(e["folder"]).begins_with(from + "/")):
			var old_dir := str(e["path"]).get_base_dir()
			e["folder"] = to + str(e["folder"]).substr(from.length())
			e["path"] = folder_path(campaign_id, e["folder"]).path_join(str(e["path"]).get_file())
			# notesimg: relative image links of the moved notes (files inside the folder moved along)
			if _rewrite_file_links(str(e["path"]), old_dir, str(e["path"]).get_base_dir(), a, b):
				e["mtime"] = FileAccess.get_modified_time(str(e["path"]))
	_index_changed()
	folders_changed.emit(campaign_id)
	changed.emit("")
	return to


## Delete a folder. Its notes (also those of sub-folders) are moved to the parent folder unless
## `delete_notes` is true (then they go to the trash with the folder).
func delete_folder(campaign_id: String, folder: String, delete_notes: bool = false) -> void:
	var f := clean_folder(folder)
	if f.is_empty():
		return
	var parent := f.get_base_dir() if f.contains("/") else ""
	for id in _index.keys():
		var e: Dictionary = _index[id]
		if str(e["campaign"]) != campaign_id or not (str(e["folder"]) == f or str(e["folder"]).begins_with(f + "/")):
			continue
		if delete_notes:
			_index_erase(id)
		else:
			move_note(id, parent)
	var dir := folder_path(campaign_id, f)
	if delete_notes:
		Store.trash(dir)
	elif Store.walk(dir).is_empty():
		Store.remove_recursive(dir)
	folders_changed.emit(campaign_id)
	changed.emit("")


## Move a note into another folder of the same notes root. Returns false if unknown / failed.
func move_note(id: String, folder: String) -> bool:
	if not _index.has(id):
		return false
	var e: Dictionary = _index[id]
	var f := clean_folder(folder)
	if str(e.get("folder", "")) == f:
		return true
	var dir := folder_path(str(e["campaign"]), f)
	Store.ensure_dir(dir)
	var old_path := str(e["path"])
	var target := dir.path_join(old_path.get_file())
	if FileAccess.file_exists(target) or DirAccess.rename_absolute(old_path, target) != OK:
		return false
	Store.move_pending(old_path, target)
	e["path"] = target
	e["folder"] = f
	_index_changed()
	_rewrite_file_links(target, old_path.get_base_dir(), dir)       # notesimg: image links follow the note
	changed.emit(id)
	return true


## Wiki merge E1 ("applies to"): move a note into ANOTHER notes root (a campaign's or the global one) and folder. The
## id (dmc_id) stays, so every typed link keeps working; pictures follow (relocate_attachments). False if the target
## file exists or the note is unknown.
func move_note_root(id: String, campaign_id: String, folder: String) -> bool:
	if not _index.has(id):
		return false
	var n := get_note(id)
	if n.is_empty():
		return false
	var f := clean_folder(folder)
	if str(n.get("campaign", "")) == campaign_id:
		return move_note(id, f)
	var old_path := str(n["path"])
	var dir := folder_path(campaign_id, f)
	var target := dir.path_join(old_path.get_file())
	if FileAccess.file_exists(target):
		return false
	Store.ensure_dir(dir)
	n["body"] = relocate_attachments(str(n.get("body", "")), old_path, target)
	n["campaign"] = campaign_id
	n["folder"] = f
	n["path"] = target
	n.erase("blank")
	n["session"] = ""                     # sessions and scenes belong to the old campaign
	n["scene"] = ""
	if not Store.write_text(target, compose(n), false):          # no retry: the note stays at its old place
		return false
	n["mtime"] = FileAccess.get_modified_time(target)
	_index_put(_light(n))
	Store.trash(old_path)
	changed.emit(id)
	return true


func _collect_folders(dir: String, rel: String, out: PackedStringArray) -> void:
	var names := Store.list_dirs(dir)
	names.sort()
	for d in names:
		if d.begins_with("."):
			continue
		if rel.is_empty() and d == ATTACH_DIR:          # notesimg (wave 9): the attachment store is no note folder
			continue
		var r := d if rel.is_empty() else rel + "/" + d
		out.append(r)
		_collect_folders(dir.path_join(d), r, out)


func _folder_of(path: String, campaign_id: String) -> String:
	var root := _dir_for(campaign_id).replace("\\", "/").trim_suffix("/")
	var dir := path.replace("\\", "/").get_base_dir()
	if dir == root or not dir.begins_with(root + "/"):
		return ""
	return dir.substr(root.length() + 1)


# ================================================================ attachments (wave 9, notesimg)
#
# Images of notes live in ONE shared folder per notes root:
#   campaign notes -> <ws>/campaigns/<cid>/notes/attachments/      global notes -> <ws>/notes/attachments/
# A note references them with a standard RELATIVE Markdown link from the note file, URL-encoded:
#   ![Caption](../attachments/goblin-cave-1a2b3c4d5e.png)      ![Caption|300](attachments/x.png "title")
# (works in Obsidian with relative links and in ordinary Markdown viewers). Obsidian embeds found in notes
# (`![[file.png]]`, `![[file.png|300]]`, `![[file.png|Caption|300]]`) are displayed and kept as written.
# Width = Obsidian's pipe syntax (`|300` or `|300x200`, CSS px) after the caption / file name.
# New files: `<slug>-<first 10 hex of SHA-256>.<ext>`; identical content is stored once per notes root.
# The attachments folder is no note folder (hidden from list_folders). Nothing here deletes an attachment
# implicitly: deleting a note keeps its images; only trash_attachments() (user confirmed) removes files.

const ATTACH_DIR := "attachments"
## Formats shown in notes (GIF: first frame; SVG: rasterised after LibImport.svg_is_sane).
const IMAGE_EXTS := ["png", "jpg", "jpeg", "webp", "gif", "svg", "bmp", "tga"]
## Refused above this size.
const ATTACH_MAX_BYTES := 100 * 1024 * 1024
## Above these limits the editor offers to shrink the picture (the user may keep the original).
const ATTACH_WARN_BYTES := 20 * 1024 * 1024
const ATTACH_WARN_SIDE := 8192
## "Shrink" re-encodes so that the longer side is at most this many px.
const ATTACH_SHRINK_SIDE := 4096
const ATTACH_HASH_LEN := 10

var _name_cache: Dictionary = {}           # notes root -> {"t": msec, "map": {lower-case file name: abs path}}
var _name_mutex := Mutex.new()
## notesimg-fix: picture names find_image_by_name() did not find (lower-case name -> msec); no re-walk for MISS_TTL_MS.
var _missing_names: Dictionary = {}
## notesimg-fix: bodies with pictures recently read through get_note() ([{path, body}], newest last) — the source
## of a copied body in create_note().
var _recent_reads: Array = []
const MISS_TTL_MS := 30000


## Notes root (absolute directory) the note's FILE lies in; for a note without a path the root of its campaign.
func notes_root_of(note: Dictionary) -> String:
	var r := root_of_path(str(note.get("path", "")))
	return r if not r.is_empty() else _dir_for(str(note.get("campaign", "")))


## Notes root that contains the absolute `path` ("" when it lies in none).
func root_of_path(path: String) -> String:
	var p := path.replace("\\", "/")
	if p.is_empty():
		return ""
	var g := App.ws("notes").replace("\\", "/").trim_suffix("/")
	if p.begins_with(g + "/"):
		return g
	var c := App.ws("campaigns").replace("\\", "/").trim_suffix("/")
	if p.begins_with(c + "/"):
		var parts := p.substr(c.length() + 1).split("/")
		if parts.size() >= 3 and parts[1] == "notes":
			return c.path_join(parts[0]).path_join("notes")
	return ""


## Attachment folder of the note's notes root (absolute; may not exist yet).
func attachments_dir(note: Dictionary) -> String:
	return notes_root_of(note).path_join(ATTACH_DIR)


## Attachment folder of a campaign's notes root ("" = global notes).
func attachments_dir_for(campaign_id: String) -> String:
	return _dir_for(campaign_id).path_join(ATTACH_DIR)


## Directory relative links of the note start from (its file's folder).
func note_dir(note: Dictionary) -> String:
	var p := str(note.get("path", ""))
	if not p.is_empty():
		return p.get_base_dir()
	return folder_path(str(note.get("campaign", "")), clean_folder(str(note.get("folder", ""))))


## True for a file inside the attachment folder of some notes root.
func is_attachment_path(path: String) -> bool:
	var root := root_of_path(path)
	return not root.is_empty() and path.replace("\\", "/").begins_with(root.path_join(ATTACH_DIR) + "/")


## Store an image in the note's attachment folder. source: absolute file path | Image (saved as PNG) |
## PackedByteArray (format sniffed). -> relative Markdown link target from the note file, e.g.
## "../attachments/goblin-cave-1a2b3c4d5e.png" ("" on failure; add_attachment_ex() tells why).
func add_attachment(note: Dictionary, source: Variant, suggested_name: String = "") -> String:
	return str(add_attachment_ex(note, source, suggested_name).get("link", ""))


## add_attachment() with details. opts: shrink (bool) — re-encode so that the longer side is at most
## ATTACH_SHRINK_SIDE px (PNG / JPEG / WebP / BMP / TGA; GIF and SVG are kept as they are).
## -> {ok, link, path (absolute), file, reused (identical content was already stored), error (English source)}
## Thread-safe (file IO only) — the editor calls it on a worker thread.
func add_attachment_ex(note: Dictionary, source: Variant, suggested_name: String = "", opts: Dictionary = {}) -> Dictionary:
	var info := image_source_info(source, suggested_name)
	if not bool(info["ok"]):
		return {"ok": false, "link": "", "path": "", "file": "", "reused": false, "error": info["error"]}
	var bytes: PackedByteArray = info["bytes"]
	var ext := str(info["ext"])
	if bool(opts.get("shrink", false)):
		var sh := shrink_image_bytes(bytes, ext, ATTACH_SHRINK_SIDE)
		if not sh.is_empty():
			bytes = sh["bytes"]
			ext = str(sh["ext"])
	var name := suggested_name
	if name.is_empty() and source is String:
		name = (source as String).get_file()
	var slug := Store.slugify(name.get_basename() if not name.is_empty() else "image", 40)
	if slug == "untitled":
		slug = "image"
	var hash := attachment_hash(bytes)
	var r := _store_attachment(attachments_dir(note), bytes, hash, "%s-%s.%s" % [slug, hash.left(ATTACH_HASH_LEN), ext], false)
	if bool(r["ok"]):
		r["link"] = relative_link(note_dir(note), str(r["path"]))
	return r


## Import a downloaded image (sync): keeps `name` (made filesystem-safe) when it is free or holds identical
## content; another file of the same name gets "-<hash>" appended; identical content stored under another
## name is reused. -> relative Markdown link target from the note file ("" on failure).
func import_attachment(note: Dictionary, bytes: PackedByteArray, name: String) -> String:
	return str(import_attachment_ex(note, bytes, name).get("link", ""))


## import_attachment() with details: {ok, link, path, file, reused, error}.
func import_attachment_ex(note: Dictionary, bytes: PackedByteArray, name: String) -> Dictionary:
	var info := image_source_info(bytes, name)
	if not bool(info["ok"]):
		return {"ok": false, "link": "", "path": "", "file": "", "reused": false, "error": info["error"]}
	var file := Store.safe_filename(name.get_file().uri_file_decode()).replace("%", "")
	var ext := str(info["ext"])
	if file.get_extension().to_lower() != ext and not (ext == "jpg" and file.get_extension().to_lower() == "jpeg"):
		file = (file.get_basename() if IMAGE_EXTS.has(file.get_extension().to_lower()) else file) + "." + ext
	var r := _store_attachment(attachments_dir(note), bytes, attachment_hash(bytes), file, true)
	if bool(r["ok"]):
		r["link"] = relative_link(note_dir(note), str(r["path"]))
	return r


## SHA-256 (hex) of attachment content — the hash in file names is its first ATTACH_HASH_LEN characters.
static func attachment_hash(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish().hex_encode()


## Checks an image source without storing it. -> {ok, error (English source text), bytes, ext, size (bytes),
## w, h (0 = unknown, e.g. SVG), large (above ATTACH_WARN_BYTES / ATTACH_WARN_SIDE: offer to shrink)}
static func image_source_info(source: Variant, suggested_name: String = "") -> Dictionary:
	var out := {"ok": false, "error": "", "bytes": PackedByteArray(), "ext": "", "size": 0, "w": 0, "h": 0, "large": false}
	var bytes := PackedByteArray()
	var ext := ""
	var name_ext := suggested_name.get_extension().to_lower()
	if source is Image:
		var img := source as Image
		if img == null or img.is_empty():
			out["error"] = "The clipboard holds no picture."
			return out
		bytes = img.save_png_to_buffer()
		ext = "png"
	elif source is PackedByteArray:
		bytes = source
	elif source is String:
		var path := str(source)
		if not FileAccess.file_exists(path):
			out["error"] = "The file does not exist."
			return out
		var fa := FileAccess.open(path, FileAccess.READ)
		if fa == null:
			out["error"] = "The file could not be read."
			return out
		if fa.get_length() > ATTACH_MAX_BYTES:
			out["error"] = "The picture is larger than 100 MB."
			return out
		bytes = fa.get_buffer(fa.get_length())
		fa.close()
		if name_ext.is_empty():
			name_ext = path.get_extension().to_lower()
	if bytes.is_empty():
		out["error"] = "The file could not be read."
		return out
	if bytes.size() > ATTACH_MAX_BYTES:
		out["error"] = "The picture is larger than 100 MB."
		return out
	if ext.is_empty():
		var sniffed := sniff_image_ext(bytes)
		ext = sniffed if not sniffed.is_empty() else name_ext
		# keep the original spelling of JPEG files
		if ext == "jpg" and name_ext == "jpeg":
			ext = "jpeg"
	if not IMAGE_EXTS.has(ext):
		out["error"] = "Not a supported picture (PNG, JPEG, WebP, GIF, SVG, BMP, TGA)."
		return out
	if ext == "svg" and not LibImport.svg_is_sane(bytes):
		out["error"] = "The SVG file is damaged or too large."
		return out
	var dim := image_size_of(bytes, ext)
	out["ok"] = true
	out["bytes"] = bytes
	out["ext"] = ext
	out["size"] = bytes.size()
	out["w"] = dim.x
	out["h"] = dim.y
	out["large"] = bytes.size() > ATTACH_WARN_BYTES or maxi(dim.x, dim.y) > ATTACH_WARN_SIDE
	return out


## Image format by content: png | jpg | webp | gif | bmp | svg | "" (unknown).
static func sniff_image_ext(b: PackedByteArray) -> String:
	var s := LibImport.sniff_image_ext(b)
	if not s.is_empty():
		return s
	if b.size() >= 6 and b[0] == 0x47 and b[1] == 0x49 and b[2] == 0x46 and b[3] == 0x38:
		return "gif"
	if b.size() >= 26 and b[0] == 0x42 and b[1] == 0x4d:
		return "bmp"
	var head := b.slice(0, mini(b.size(), 1024)).get_string_from_utf8().to_lower()
	if head.contains("<svg"):
		return "svg"
	return ""


## Pixel size from the file header (no decoding); Vector2i.ZERO when unknown (SVG, damaged files).
static func image_size_of(b: PackedByteArray, ext: String) -> Vector2i:
	var n := b.size()
	match ext:
		"png":
			if n >= 24:
				return Vector2i((b[16] << 24) | (b[17] << 16) | (b[18] << 8) | b[19], (b[20] << 24) | (b[21] << 16) | (b[22] << 8) | b[23])
		"gif":
			if n >= 10:
				return Vector2i(b[6] | (b[7] << 8), b[8] | (b[9] << 8))
		"bmp":
			if n >= 26:
				return Vector2i(absi(b.decode_s32(18)), absi(b.decode_s32(22)))
		"tga":
			if n >= 18:
				return Vector2i(b[12] | (b[13] << 8), b[14] | (b[15] << 8))
		"webp":
			if n >= 30:
				var tag := b.slice(12, 16).get_string_from_ascii()
				if tag == "VP8 ":
					return Vector2i((b[26] | (b[27] << 8)) & 0x3fff, (b[28] | (b[29] << 8)) & 0x3fff)
				if tag == "VP8L":
					return Vector2i(1 + (((b[22] & 0x3f) << 8) | b[21]), 1 + (((b[24] & 0x0f) << 10) | (b[23] << 2) | ((b[22] & 0xc0) >> 6)))
				if tag == "VP8X":
					return Vector2i(1 + (b[24] | (b[25] << 8) | (b[26] << 16)), 1 + (b[27] | (b[28] << 8) | (b[29] << 16)))
		"jpg", "jpeg":
			var i := 2
			while i + 9 < n:
				if b[i] != 0xff:
					i += 1
					continue
				var m := b[i + 1]
				if m == 0xff or m == 0x01 or (m >= 0xd0 and m <= 0xd8):
					i += 1 if m == 0xff else 2
					continue
				if m >= 0xc0 and m <= 0xcf and m != 0xc4 and m != 0xc8 and m != 0xcc:
					return Vector2i((b[i + 7] << 8) | b[i + 8], (b[i + 5] << 8) | b[i + 6])
				i += 2 + ((b[i + 2] << 8) | b[i + 3])
	return Vector2i.ZERO


## Re-encode so that the longer side is at most `max_side` px. -> {bytes, ext} or {} (not needed / GIF / SVG / failed).
static func shrink_image_bytes(bytes: PackedByteArray, ext: String, max_side: int) -> Dictionary:
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	match sniff_image_ext(bytes):
		"png": err = img.load_png_from_buffer(bytes)
		"jpg": err = img.load_jpg_from_buffer(bytes)
		"webp": err = img.load_webp_from_buffer(bytes)
		"bmp": err = img.load_bmp_from_buffer(bytes)
		_:
			if ext == "tga":
				err = img.load_tga_from_buffer(bytes)
	if err != OK or img.is_empty() or maxi(img.get_width(), img.get_height()) <= max_side:
		return {}
	LibImport.fit_image(img, max_side, true)
	match ext:
		"jpg", "jpeg":
			return {"bytes": img.save_jpg_to_buffer(0.9), "ext": ext}
		"webp":
			return {"bytes": img.save_webp_to_buffer(true, 0.9), "ext": "webp"}
	return {"bytes": img.save_png_to_buffer(), "ext": "png"}


## Writes `bytes` into `dir` as `want` unless identical content is already there (then that file is reused).
## keep_name: a different file of the same name gets "-<hash>" (import); otherwise "-2", "-3" … (new files).
func _store_attachment(dir: String, bytes: PackedByteArray, hash: String, want: String, keep_name: bool) -> Dictionary:
	var out := {"ok": false, "link": "", "path": "", "file": "", "reused": false, "error": ""}
	Store.ensure_dir(dir)
	if not DirAccess.dir_exists_absolute(dir):
		out["error"] = "The attachment folder could not be created."
		return out
	var same := _same_content(dir, bytes, hash, want)
	if not same.is_empty():
		out["ok"] = true
		out["path"] = same
		out["file"] = same.get_file()
		out["reused"] = true
		return out
	var file := want
	if FileAccess.file_exists(dir.path_join(file)) and keep_name:
		file = "%s-%s.%s" % [want.get_basename(), hash.left(ATTACH_HASH_LEN), want.get_extension()]
	var k := 2
	while FileAccess.file_exists(dir.path_join(file)):
		file = "%s-%d.%s" % [want.get_basename(), k, want.get_extension()]
		k += 1
	var path := dir.path_join(file)
	if not Store.write_bytes(path, bytes):
		out["error"] = "The picture could not be saved."
		return out
	_name_mutex.lock()
	var root := dir.get_base_dir()
	if _name_cache.has(root):
		(_name_cache[root]["map"] as Dictionary)[file.to_lower()] = path
	_name_mutex.unlock()
	out["ok"] = true
	out["path"] = path
	out["file"] = file
	return out


## A file below `dir` with exactly this content ("" if none). Candidates: the wanted name, names carrying
## the short hash, then files of the same size.
static func _same_content(dir: String, bytes: PackedByteArray, hash: String, want: String) -> String:
	var short := hash.left(ATTACH_HASH_LEN)
	var by_size: Array[String] = []
	for path in Store.walk(dir):
		var fn := path.get_file()
		var fa := FileAccess.open(path, FileAccess.READ)
		if fa == null:
			continue
		var len := fa.get_length()
		fa.close()
		if len != bytes.size():
			continue
		if fn == want or fn.contains(short):
			by_size.push_front(path)
		else:
			by_size.append(path)
	for path in by_size:
		if attachment_hash(FileAccess.get_file_as_bytes(path)) == hash:
			return path
	return ""


## Percent-encodes a link path for Markdown: space % ( ) < > # ? [ ] and control characters; "/" and
## non-ASCII letters stay (Obsidian, GitHub and CommonMark viewers decode them).
static func encode_link_path(path: String) -> String:
	var out := ""
	for ch in path:
		var c := ch.unicode_at(0)
		if c < 33 or c == 127 or ch in ["%", "(", ")", "<", ">", "#", "?", "[", "]", "\\", "|", "^", "`", "\"", "{", "}"]:
			for byte in ch.to_utf8_buffer():
				out += "%%%02X" % byte
		else:
			out += ch
	return out


## Relative, URL-encoded link from directory `from_dir` to the file `abs_path` ("../attachments/a%20b.png").
static func relative_link(from_dir: String, abs_path: String) -> String:
	var a := from_dir.replace("\\", "/").simplify_path().split("/", false)
	var b := abs_path.replace("\\", "/").simplify_path().split("/", false)
	var i := 0
	while i < a.size() and i < b.size() - 1 and a[i] == b[i]:
		i += 1
	var parts := PackedStringArray()
	for k in range(i, a.size()):
		parts.append("..")
	for k in range(i, b.size()):
		parts.append(encode_link_path(b[k]))
	return "/".join(parts)


static var _rx_cache: Dictionary = {}


static func _rx(key: String, pattern: String) -> RegEx:
	var r: RegEx = _rx_cache.get(key)
	if r == null:
		r = RegEx.new()
		r.compile(pattern)
		_rx_cache[key] = r
	return r


## Image references of a Markdown text, in document order (fenced code blocks and inline code are skipped).
## Each: {raw, kind "md"|"wiki", target (as written, without <>), path (decoded target; wiki: the file part),
## alt (caption without the width), width, height (0 = not given), title, start, end (character offsets of
## raw in `markdown`), target_start, target_end (offsets of the written target incl. <>), remote (bool)}.
## Pure and thread-safe; attachment_refs() adds the resolved files.
static func parse_image_refs(markdown: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not markdown.contains("!["):
		return out
	var md_rx := _rx("md_img", "!\\[((?:\\\\.|[^\\]\\\\\\n])*)\\]\\(\\s*(<[^>\\n]*>|(?:[^()\\s]|\\([^()\\s]*\\))+)(?:\\s+(?:\"([^\"\\n]*)\"|'([^'\\n]*)'))?\\s*\\)")
	var wiki_rx := _rx("wiki_img", "!\\[\\[([^\\]\\n]+)\\]\\]")
	var fence_rx := _rx("fence", "^ {0,3}(`{3,}|~{3,})")
	var lines := markdown.split("\n")
	var off := 0
	var fence := ""
	for line in lines:
		var start := off
		off += line.length() + 1
		var fm := fence_rx.search(line)
		if not fence.is_empty():
			if fm != null and fm.get_string(1)[0] == fence[0] and fm.get_string(1).length() >= fence.length() and line.strip_edges().trim_prefix(fm.get_string(1)).strip_edges().is_empty():
				fence = ""
			continue
		if fm != null:
			fence = fm.get_string(1)
			continue
		if not line.contains("!["):
			continue
		var masked := _mask_code_spans(line)
		for m in md_rx.search_all(masked):
			var alt_raw := m.get_string(1)
			var written := line.substr(m.get_start(2), m.get_end(2) - m.get_start(2))
			var target := written.trim_prefix("<").trim_suffix(">") if written.begins_with("<") else written
			var ref := {"raw": line.substr(m.get_start(), m.get_end() - m.get_start()), "kind": "md", "target": target,
				"path": target.uri_file_decode(), "title": m.get_string(3) if not m.get_string(3).is_empty() else m.get_string(4),
				"start": start + m.get_start(), "end": start + m.get_end(), "target_start": start + m.get_start(2),
				"target_end": start + m.get_end(2), "remote": is_remote_target(target)}
			_split_size(ref, alt_raw.split("|"))
			out.append(ref)
		for m in wiki_rx.search_all(masked):
			var inner := line.substr(m.get_start(1), m.get_end(1) - m.get_start(1))
			var parts := inner.split("|")
			var file := parts[0].strip_edges()
			var hash_i := file.find("#")
			if hash_i >= 0:
				file = file.substr(0, hash_i)
			if not IMAGE_EXTS.has(file.get_extension().to_lower()):
				continue                    # ![[Note]] = note transclusion, not an image
			var ref := {"raw": line.substr(m.get_start(), m.get_end() - m.get_start()), "kind": "wiki", "target": file,
				"path": file, "title": "", "start": start + m.get_start(), "end": start + m.get_end(),
				"target_start": start + m.get_start(1), "target_end": start + m.get_start(1) + parts[0].length(), "remote": false}
			var rest := parts.slice(1)
			_split_size(ref, rest)
			out.append(ref)
	out.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return int(x["start"]) < int(y["start"]))
	return out


## alt / width / height from pipe parts: the last part "300" or "300x200" is the size, the rest the caption.
static func _split_size(ref: Dictionary, parts: PackedStringArray) -> void:
	ref["width"] = 0
	ref["height"] = 0
	var list := Array(parts)
	if not list.is_empty():
		var sm := _rx("size", "^\\s*(\\d{1,5})(?:x(\\d{1,5}))?\\s*$").search(str(list[list.size() - 1]))
		if sm != null:
			ref["width"] = int(sm.get_string(1))
			ref["height"] = int(sm.get_string(2)) if not sm.get_string(2).is_empty() else 0
			list.pop_back()
	ref["alt"] = "|".join(PackedStringArray(list))


## `text` with the content of inline code spans replaced by spaces (same length, so offsets stay valid).
static func _mask_code_spans(text: String) -> String:
	if not text.contains("`"):
		return text
	var out := text
	var i := 0
	var n := text.length()
	while i < n:
		if text[i] != "`":
			i += 1
			continue
		var j := i
		while j < n and text[j] == "`":
			j += 1
		var ticks := text.substr(i, j - i)
		var close := text.find(ticks, j)
		while close >= 0 and close + ticks.length() < n and text[close + ticks.length()] == "`":
			close = text.find(ticks, close + ticks.length() + 1)
		if close < 0:
			i = j
			continue
		for k in range(i, close + ticks.length()):
			out[k] = " "
		i = close + ticks.length()
	return out


## True for web / data / other-scheme link targets (not a local file).
static func is_remote_target(target: String) -> bool:
	var t := target.strip_edges()
	if t.begins_with("file:"):
		return false
	var m := _rx("scheme", "^([A-Za-z][A-Za-z0-9+.-]*):").search(t)
	return m != null and m.get_string(1).length() > 1      # "C:" is a Windows drive, not a scheme


## parse_image_refs() + the resolved file of every reference: abs_path ("" for remote / not found),
## exists (bool). `note` needs "path" (or campaign + folder) to resolve relative links and embeds.
func attachment_refs(markdown: String, note: Dictionary = {}) -> Array[Dictionary]:
	var refs := parse_image_refs(markdown)
	var root := notes_root_of(note) if not note.is_empty() else ""
	var dir := note_dir(note) if not note.is_empty() else ""
	for ref in refs:
		var p := ""
		if not bool(ref["remote"]) and not note.is_empty():
			p = resolve_target(dir, root, str(ref["target"]), str(ref["kind"]) == "wiki", _names_for(root, false))
			if p.is_empty() and not root.is_empty():
				p = resolve_target(dir, root, str(ref["target"]), str(ref["kind"]) == "wiki", _names_for(root, true))
		ref["abs_path"] = p
		ref["exists"] = not p.is_empty()
	return refs


## Absolute file of an image link written in `note` ("" when remote or not found).
func resolve_attachment(note: Dictionary, target: String, wiki: bool = false) -> String:
	var root := notes_root_of(note)
	var p := resolve_target(note_dir(note), root, target, wiki, _names_for(root, false))
	if p.is_empty():
		p = resolve_target(note_dir(note), root, target, wiki, _names_for(root, true))
	return p


## Resolution rules (pure): Markdown links relative to the note's folder (URL-decoded), absolute paths and
## file:// URLs as they are; Obsidian embeds relative to the note's folder, the notes root and attachments/;
## finally (both kinds) by file name anywhere in the notes root (Obsidian's "shortest path"; `names` =
## {lower-case file name: abs path}).
static func resolve_target(dir: String, root: String, target: String, wiki: bool, names: Dictionary = {}) -> String:
	var p := target.strip_edges()
	if p.begins_with("<") and p.ends_with(">"):
		p = p.substr(1, p.length() - 2)
	if p.is_empty() or is_remote_target(p):
		return ""
	var decoded := p.uri_file_decode()
	if decoded.begins_with("file://"):
		decoded = decoded.substr(7)
	if decoded.is_absolute_path():
		return decoded if FileAccess.file_exists(decoded) else ""
	var cands: Array[String] = []
	for q: String in ([p, decoded] if wiki and p != decoded else [decoded]):
		if not dir.is_empty():
			cands.append(dir.path_join(q))
		if wiki and not root.is_empty():
			cands.append(root.path_join(q))
			cands.append(root.path_join(ATTACH_DIR).path_join(q))
	if not root.is_empty():
		cands.append(root.path_join(ATTACH_DIR).path_join(decoded.get_file()))
	for c in cands:
		var s := c.simplify_path()
		if FileAccess.file_exists(s):
			return s
	return str(names.get(decoded.get_file().to_lower(), ""))


## An image file of this name in any notes root (attachment folders first) — for Markdown shown without its
## note (handouts). "" when there is none.
func find_image_by_name(file_name: String) -> String:
	if file_name.is_empty():
		return ""
	var roots: Array[String] = [App.ws("notes")]
	for cid in Store.list_dirs(App.ws("campaigns")):
		roots.append(App.ws("campaigns", cid, "notes"))
	var key := file_name.to_lower()
	# notesimg-fix: a name that was missing a moment ago is not searched by re-walking every notes root again
	# (106-140 ms on the main thread for 10 000 files); the cached name maps and the direct paths still are
	var missed := Time.get_ticks_msec() - int(_missing_names.get(key, -MISS_TTL_MS)) < MISS_TTL_MS
	for refresh in ([false] if missed else [false, true]):
		for root in roots:
			var direct := root.path_join(ATTACH_DIR).path_join(file_name)
			if FileAccess.file_exists(direct):
				_missing_names.erase(key)
				return direct
			var p := str(_names_for(root, refresh).get(key, ""))
			if not p.is_empty():
				_missing_names.erase(key)
				return p
	if not missed:
		if _missing_names.size() > 2000:
			_missing_names.clear()
		_missing_names[key] = Time.get_ticks_msec()
	return ""


## {lower-case file name: abs path} of the images in a notes root (cached; `refresh` re-walks when the
## cache is older than 5 s).
func _names_for(root: String, refresh: bool) -> Dictionary:
	if root.is_empty():
		return {}
	_name_mutex.lock()
	var e: Dictionary = _name_cache.get(root, {})
	_name_mutex.unlock()
	if e.is_empty() or (refresh and Time.get_ticks_msec() - int(e["t"]) > 5000):
		e = {"t": Time.get_ticks_msec(), "map": image_names(root)}
		_name_mutex.lock()
		_name_cache[root] = e
		_name_mutex.unlock()
	return e["map"]


## {lower-case file name: abs path} of every image below `root` (dot folders skipped). Pure.
static func image_names(root: String) -> Dictionary:
	var map := {}
	for path in Store.walk(root, PackedStringArray(IMAGE_EXTS)):
		var k := path.get_file().to_lower()
		# the attachment folder wins over other places
		if not map.has(k) or path.contains("/" + ATTACH_DIR + "/"):
			map[k] = path
	return map


## Markdown with every RELATIVE Markdown image link re-written for a note that moves from `old_dir` to
## `new_dir`. Targets below `moved_from` moved to `moved_to` as well (a renamed folder). Embeds, absolute
## and remote links stay. Unchanged text when nothing has to change. Pure.
static func rewrite_links(markdown: String, old_dir: String, new_dir: String, moved_from: String = "", moved_to: String = "") -> String:
	if old_dir.simplify_path() == new_dir.simplify_path() and moved_from.is_empty():
		return markdown
	var refs := parse_image_refs(markdown)
	var out := markdown
	for k in range(refs.size() - 1, -1, -1):
		var ref: Dictionary = refs[k]
		var path := str(ref["path"])
		if str(ref["kind"]) != "md" or bool(ref["remote"]) or path.is_empty() or path.is_absolute_path() or path.begins_with("file:"):
			continue
		var abs_old := old_dir.path_join(path).simplify_path()
		var abs_new := abs_old
		if not moved_from.is_empty() and (abs_old + "/").begins_with(moved_from.simplify_path() + "/"):
			abs_new = moved_to.simplify_path() + abs_old.substr(moved_from.simplify_path().length())
		var rel := relative_link(new_dir, abs_new)
		if rel.uri_file_decode() == path:
			continue
		out = out.substr(0, int(ref["target_start"])) + rel + out.substr(int(ref["target_end"]))
	return out


## Rewrites the image links inside the note file at `path` (see rewrite_links). -> true when the file changed.
func _rewrite_file_links(path: String, old_dir: String, new_dir: String, moved_from: String = "", moved_to: String = "") -> bool:
	var r := Store.read_text_checked(path)
	var text := str(r["text"])                 # "" when it cannot be read: nothing is written
	if not text.contains("!["):
		return false
	var fixed := rewrite_links(text, old_dir, new_dir, moved_from, moved_to)
	if fixed == text:
		return false
	return Store.write_text(path, fixed)


## For a note that moves into ANOTHER notes root (other campaign / global notes): images of the old root are
## copied into the new root's attachments (identical content reused, names kept) and the links re-pointed;
## Markdown links to files elsewhere are re-written relative to the new place. -> the new Markdown.
func relocate_attachments(markdown: String, old_path: String, new_path: String) -> String:
	var old_note := {"path": old_path}
	var new_note := {"path": new_path}
	var old_root := notes_root_of(old_note)
	var new_root := notes_root_of(new_note)
	var refs := attachment_refs(markdown, old_note)
	var out := markdown
	for k in range(refs.size() - 1, -1, -1):
		var ref: Dictionary = refs[k]
		if bool(ref["remote"]):
			continue
		var src := str(ref["abs_path"])
		var dest := ""
		if not src.is_empty() and old_root != new_root and src.begins_with(old_root + "/"):
			var bytes := FileAccess.get_file_as_bytes(src)
			if not bytes.is_empty():
				var r := _store_attachment(new_root.path_join(ATTACH_DIR), bytes, attachment_hash(bytes), src.get_file(), true)
				if bool(r["ok"]):
					dest = str(r["path"])
		if str(ref["kind"]) == "wiki":
			if not dest.is_empty() and dest.get_file() != str(ref["path"]).get_file():
				var ts := int(ref["target_start"])
				out = out.substr(0, ts) + dest.get_file() + out.substr(int(ref["target_end"]))
			continue
		var path := str(ref["path"])
		var target_abs := dest
		if target_abs.is_empty():
			if path.is_absolute_path() or path.begins_with("file:"):
				continue
			# notesimg-fix: the file the link really shows (also one found by name), else the literal place
			target_abs = src if not src.is_empty() else old_path.get_base_dir().path_join(path).simplify_path()
		var rel := relative_link(new_path.get_base_dir(), target_abs)
		if rel.uri_file_decode() != path:
			out = out.substr(0, int(ref["target_start"])) + rel + out.substr(int(ref["target_end"]))
	return out


## Picture files of a campaign's notes root that no note refers to. Every note of EVERY notes root is checked,
## so a file used anywhere is kept. Conservative (notesimg-fix): only picture files are ever listed (PDFs and other
## files in attachments/ stay), paths compare case-insensitively (APFS shows "Goblin.PNG" for goblin.png), and a
## picture whose file name appears anywhere in a note or Obsidian canvas of the SAME notes root (plain links,
## [[file]], <img src>, reference links, %-encoded or not) — or whose absolute path appears in any other note —
## counts as used. Sorted absolute paths.
func unused_attachments(campaign_id: String) -> PackedStringArray:
	return find_unused_attachments(unused_scan_input(campaign_id))


## Main-thread snapshot for find_unused_attachments() (which may run on a worker thread).
func unused_scan_input(campaign_id: String) -> Dictionary:
	var notes := PackedStringArray()
	for e in _index.values():
		notes.append(str(e["path"]))
	var roots := PackedStringArray([App.ws("notes")])
	for cid in Store.list_dirs(App.ws("campaigns")):
		roots.append(App.ws("campaigns", cid, "notes"))
	return {"dir": attachments_dir_for(campaign_id), "notes": notes, "roots": roots}


## Pure / thread-safe part of unused_attachments().
static func find_unused_attachments(input: Dictionary) -> PackedStringArray:
	var files := Store.walk(str(input["dir"]), PackedStringArray(IMAGE_EXTS))
	if files.is_empty():
		return PackedStringArray()
	var roots: PackedStringArray = input["roots"]
	# every note the index knows plus every Markdown / canvas file below the roots (unindexed or foreign files too)
	var texts := {}
	for path: String in input["notes"]:
		texts[path] = true
	for r in roots:
		for path in Store.walk(r, PackedStringArray(["md", "canvas"])):
			texts[path] = true
	var names := {}
	var used := {}
	var own_root := str(input["dir"]).simplify_path().get_base_dir()
	var own_text := PackedStringArray()      # notes of the attachment folder's own root: any mention of the name
	var other_text := PackedStringArray()    # notes elsewhere: only the absolute path can reach these files
	for path: String in texts:
		var text := FileAccess.get_file_as_string(path)
		if text.is_empty():
			continue
		if path.begins_with(own_root + "/"):
			own_text.append(text.to_lower())
		elif text.contains("/"):
			other_text.append(text.to_lower())
		if not text.contains("!["):
			continue
		var root := ""
		for r in roots:
			if path.begins_with(r.trim_suffix("/") + "/"):
				root = r
		if not root.is_empty() and not names.has(root):
			names[root] = image_names(root)
		for ref in parse_image_refs(text):
			if bool(ref["remote"]):
				continue
			var p := resolve_target(path.get_base_dir(), root, str(ref["target"]), str(ref["kind"]) == "wiki", names.get(root, {}))
			if not p.is_empty():
				used[p.simplify_path().to_lower()] = true
	var joined := "\n".join(own_text)
	var decoded := joined.uri_file_decode() if joined.contains("%") else joined
	var others := "\n".join(other_text)
	var others_dec := others.uri_file_decode() if others.contains("%") else others
	var out := PackedStringArray()
	for f in files:
		var abs := f.simplify_path().to_lower()
		if used.has(abs):
			continue
		var fn := f.get_file().to_lower()
		if joined.contains(fn) or decoded.contains(fn) or joined.contains(encode_link_path(fn).to_lower()):
			continue                                 # named in a note of its own root: keep it
		if not others.is_empty() and (others.contains(abs) or others_dec.contains(abs)):
			continue                                 # absolute path in a note elsewhere: keep it
		out.append(f)
	out.sort()
	return out


## Moves attachment files to the trash (only files inside an attachment folder; anything else is ignored).
## -> number of files trashed.
func trash_attachments(paths: PackedStringArray) -> int:
	var n := 0
	for p in paths:
		if is_attachment_path(p) and FileAccess.file_exists(p):
			Store.trash(p)
			if not FileAccess.file_exists(p):
				n += 1
	_name_mutex.lock()
	_name_cache.clear()
	_name_mutex.unlock()
	return n


## Serialize a note dict to the on-disk markdown text (frontmatter + body).
func compose(n: Dictionary) -> String:
	var meta := {
		"dmc_id": n["id"], "dmc_type": n.get("type", "note"), "title": n.get("title", ""),
	}
	if str(n.get("campaign", "")) != "":
		meta["dmc_campaign"] = n["campaign"]
	if str(n.get("session", "")) != "":
		meta["dmc_session"] = n["session"]
	if str(n.get("scene", "")) != "":
		meta["dmc_scene"] = n["scene"]
	meta["tags"] = n.get("tags", [])
	if n.get("player_visible", false):
		meta["dmc_player_visible"] = true
	for k in n.get("extra", {}):
		meta[k] = n["extra"][k]
	return Frontmatter.compose(meta, str(n.get("body", "")))


## Parse markdown text into a note dict (without path/mtime). Missing dmc_id -> id "".
func parse(text: String, fallback_title: String = "") -> Dictionary:
	var parsed := Frontmatter.parse(text)
	var meta: Dictionary = parsed["meta"]
	var tags: Variant = meta.get("tags", [])
	if tags is String:
		tags = [tags] if not (tags as String).is_empty() else []
	var extra := {}
	for k in meta:
		if not _KNOWN.has(k):
			extra[k] = meta[k]
	var title := str(meta.get("title", ""))
	if title.is_empty():
		title = fallback_title
	return {
		"id": str(meta.get("dmc_id", "")), "title": title, "type": str(meta.get("dmc_type", "note")),
		"campaign": str(meta.get("dmc_campaign", "")), "session": str(meta.get("dmc_session", "")),
		"scene": str(meta.get("dmc_scene", "")), "tags": tags,
		"player_visible": bool(meta.get("dmc_player_visible", false)),
		"body": parsed["body"], "extra": extra,
	}


func _dir_for(campaign_id: String) -> String:
	if campaign_id.is_empty():
		return App.ws("notes")
	return App.ws("campaigns", campaign_id, "notes")


## known: the entry the index has for this file.
func _read_entry(path: String, with_body: bool, known: Dictionary = {}) -> Dictionary:
	var r := Store.read_text_checked(path)
	if not bool(r["ok"]):
		return {}
	return _entry_of(path, str(r["text"]), with_body, known)


## Entry of a note file that was read. An empty file keeps what `known` says about it and is not written: it may be cut off or
## still be written by a sync.
func _entry_of(path: String, text: String, with_body: bool, known: Dictionary) -> Dictionary:
	var empty := text.strip_edges().is_empty()
	var n := known.duplicate(true) if empty and not known.is_empty() else parse(text, path.get_file().get_basename())
	n["body"] = str(n.get("body", ""))
	n["path"] = path
	if empty:
		n["blank"] = true
	n["mtime"] = FileAccess.get_modified_time(path) if FileAccess.file_exists(path) else 0
	if str(n["id"]).is_empty():
		n["id"] = Store.new_id()
		var parts := path.replace("\\", "/").split("/")
		var ci := parts.find("campaigns")
		if n["campaign"] == "" and ci >= 0 and ci + 2 < parts.size() and parts[ci + 2] == "notes":
			n["campaign"] = parts[ci + 1]
		if not empty:
			# foreign file dropped into the notes folder: adopt it
			Store.write_text(path, compose(n), false)
			n["mtime"] = FileAccess.get_modified_time(path)
	n["folder"] = _folder_of(path, str(n["campaign"]))
	return n if with_body else _light(n)


func _light(n: Dictionary) -> Dictionary:
	var e := n.duplicate()
	e.erase("body")
	return e.duplicate(true)             # tags and extra too: the note's owner may go on changing his
