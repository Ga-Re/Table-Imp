class_name FolderProvider
extends SyncProvider
## Plain folder of .md files: Obsidian vaults (also in iCloud), iCloud Drive, Dropbox, Google Drive,
## OneDrive, Box (File Provider mounts), Syncthing, Nextcloud desktop client, Logseq OG (see CloudFolders). remote_id == path relative to the root folder.
##
## config: {path: String}

const TRASH_DIR := ".trash"

var root := ""
## Directories (lower-case, relative) this instance removed because moving/deleting a note left
## them empty — the engine must not read that as "the user deleted the folder in the target".
var pruned: Dictionary = {}
## Directories renamed during this run (case-only folder renames): old relative path -> new relative path
var _alias: Dictionary = {}


func _init(cfg: Dictionary = {}) -> void:
	super(cfg)
	root = str(cfg.get("path", "")).strip_edges()
	while root.length() > 1 and root.ends_with("/"):
		root = root.substr(0, root.length() - 1)


func capabilities() -> Dictionary:
	return {"frontmatter": true, "folders": true, "note_folders": true, "delete": true, "rename": true, "two_way": true, "lossy": false, "threaded": true}


func check() -> Dictionary:
	if root.is_empty():
		return fail(I18n.t("No folder chosen."))
	if not DirAccess.dir_exists_absolute(root):
		return fail(I18n.t("Folder not reachable: %s") % root)
	# write / read check with a hidden probe file (a cloud folder that is offline-only or read-only fails here)
	var probe := root.path_join(".dmc-write-test")
	var token := "Table Imp write test %d" % randi()
	var fa := FileAccess.open(probe, FileAccess.WRITE)
	if fa == null:
		return fail(I18n.t("Folder is not writable: %s") % root)
	fa.store_string(token)
	fa.close()
	var back := FileAccess.get_file_as_string(probe)
	DirAccess.remove_absolute(probe)
	if back != token:
		return fail(I18n.t("Writing works, but reading the file back failed."))
	var count := 0
	var listing := list_remote()
	if listing["ok"]:
		count = (listing["entries"] as Array).size()
	return {"ok": true, "error": "", "info": (I18n.t("Write and read check passed, %d Markdown file found.") if count == 1 else I18n.t("Write and read check passed, %d Markdown files found.")) % count}


func list_remote() -> Dictionary:
	if root.is_empty() or not DirAccess.dir_exists_absolute(root):
		return {"ok": false, "error": I18n.t("Folder not reachable (drive not connected?): %s") % root, "entries": [], "warnings": []}
	var entries: Array[Dictionary] = []
	var warnings: Array[String] = []
	var stack: Array[String] = [""]
	while not stack.is_empty():
		var rel: String = stack.pop_back()
		var dir := root.path_join(rel) if not rel.is_empty() else root
		for d in DirAccess.get_directories_at(dir):
			if d.begins_with("."):                      # .obsidian, .trash, .git, .stfolder …
				continue
			stack.append(rel.path_join(d) if not rel.is_empty() else d)
		for fn in _files_with_hidden(dir):
			var lower := fn.to_lower()
			if fn.begins_with("."):
				# iCloud placeholder of a file that is not downloaded: ".<name>.icloud"
				if lower.ends_with(".icloud"):
					var real := fn.substr(1, fn.length() - 8)
					if real.to_lower().ends_with(".md"):
						var rp := rel.path_join(real) if not rel.is_empty() else real
						entries.append({"remote_id": rp, "path": rp, "mtime": 0, "placeholder": true})
						warnings.append(I18n.t("Not downloaded from iCloud, skipped: %s") % rp)
				continue
			if not lower.ends_with(".md"):
				continue
			var p := rel.path_join(fn) if not rel.is_empty() else fn
			if is_conflict_copy(fn):
				warnings.append(I18n.t("Ignored the conflict copy of another sync service: %s") % p)
				continue
			entries.append({"remote_id": p, "path": p, "mtime": FileAccess.get_modified_time(root.path_join(p))})
	return {"ok": true, "error": "", "entries": entries, "warnings": warnings}


## File names in `dir` including hidden ones (iCloud placeholders are dot files).
static func _files_with_hidden(dir: String) -> PackedStringArray:
	var da := DirAccess.open(dir)
	if da == null:
		return PackedStringArray()
	da.include_hidden = true
	return da.get_files()


## Conflict copies written by Syncthing / Dropbox / iCloud are never synced.
static func is_conflict_copy(file_name: String) -> bool:
	var l := file_name.to_lower()
	return l.contains(".sync-conflict-") or l.contains("conflicted copy") or l.contains("in konflikt stehende kopie")


func read(remote_id: String) -> Dictionary:
	var p := root.path_join(_resolve(remote_id))
	if not FileAccess.file_exists(p):
		return fail(I18n.t("File is missing: %s") % remote_id)
	var r := Store.read_text_checked(p)
	if not r["ok"]:
		return fail(I18n.t("File is not readable: %s") % remote_id)
	return {"ok": true, "error": "", "markdown": str(r["text"]), "mtime": FileAccess.get_modified_time(p)}


func write(remote_id: String, path: String, markdown: String, _meta: Dictionary = {}) -> Dictionary:
	var rel := _resolve(remote_id) if not remote_id.is_empty() else path
	if rel.is_empty():
		return fail(I18n.t("No target path."))
	if not DirAccess.dir_exists_absolute(root):
		return fail(I18n.t("Folder not reachable: %s") % root)
	var p := root.path_join(rel)
	if not atomic_write(p, markdown):
		return fail(I18n.t("Writing failed: %s") % rel)
	return {"ok": true, "error": "", "remote_id": rel, "path": rel, "mtime": FileAccess.get_modified_time(p)}


func delete(remote_id: String) -> Dictionary:
	remote_id = _resolve(remote_id)
	var p := root.path_join(remote_id)
	if not FileAccess.file_exists(p):
		return {"ok": true, "error": ""}
	var dest := root.path_join(TRASH_DIR).path_join(remote_id)
	if FileAccess.file_exists(dest):
		dest = dest.get_basename() + " " + str(int(Time.get_unix_time_from_system())) + ".md"
	Store.ensure_dir(dest.get_base_dir())
	if DirAccess.rename_absolute(p, dest) != OK:
		return fail(I18n.t("Could not move to the trash: %s") % remote_id)
	_prune_empty_dirs(p.get_base_dir())
	return {"ok": true, "error": ""}


## Path of `rel` after the case-only folder renames of this run.
func _resolve(rel: String) -> String:
	return resolve_alias(_alias, rel)


## Applies {old dir: new dir} renames to a relative path (repeatedly, for nested renames).
static func resolve_alias(alias: Dictionary, rel: String) -> String:
	var out := rel
	for _i in 8:
		var changed := false
		for old: String in alias:
			if out == old or out.begins_with(old + "/"):
				out = str(alias[old]) + out.substr(old.length())
				changed = true
		if not changed:
			break
	return out


## Case-only rename of the directory chain `from_rel` -> `to_rel` below `root` ("goblins/orcs" -> "Goblins/Orcs").
## Each differing segment is renamed in two steps through a temporary name in the same parent folder, because on a
## case-insensitive volume (macOS default, iCloud Drive) the new name "exists" already. A failed second step is
## rolled back. `alias` receives {old: new} for every renamed directory. -> "" or an error text.
static func rename_dir_case(base: String, from_rel: String, to_rel: String, alias: Dictionary = {}) -> String:
	var fs := from_rel.split("/", false)
	var ts := to_rel.split("/", false)
	if fs.size() != ts.size() or from_rel.to_lower() != to_rel.to_lower():
		return I18n.t("Moving failed: %s") % from_rel
	for i in fs.size():
		var parent := "/".join(ts.slice(0, i))
		var old := resolve_alias(alias, fs[i] if parent.is_empty() else parent + "/" + fs[i])
		var new := ts[i] if parent.is_empty() else parent + "/" + ts[i]
		if old == new:
			continue
		var a := base.path_join(old)
		if not DirAccess.dir_exists_absolute(a):
			return I18n.t("Folder not reachable: %s") % old
		var tmp := "%s~dmc-rename-%d" % [a, Time.get_ticks_usec()]
		if DirAccess.rename_absolute(a, tmp) != OK:
			return I18n.t("The folder “%s” could not be renamed.") % old
		if DirAccess.rename_absolute(tmp, base.path_join(new)) != OK:
			if DirAccess.rename_absolute(tmp, a) != OK:
				return I18n.t("The folder “%s” could not be renamed and is now named “%s”.") % [old, tmp.get_file()]
			return I18n.t("The folder “%s” could not be renamed.") % old
		alias[old] = new
	return ""


func move(remote_id: String, new_path: String) -> Dictionary:
	remote_id = _resolve(remote_id)
	if remote_id == new_path:
		return {"ok": true, "error": "", "remote_id": remote_id, "path": remote_id}
	var fd := remote_id.get_base_dir()
	var td := new_path.get_base_dir()
	if fd != td and fd.to_lower() == td.to_lower() and _real_dir_name(td) != td:
		# a folder renamed only in its case: rename the folder itself (moving the file would keep the old folder name)
		var err := rename_dir_case(root, fd, td, _alias)
		if not err.is_empty():
			return fail(err)
		remote_id = _resolve(remote_id)
		if remote_id == new_path:
			return {"ok": true, "error": "", "remote_id": new_path, "path": new_path}
	var from := root.path_join(remote_id)
	var to := root.path_join(new_path)
	if not FileAccess.file_exists(from):
		return fail(I18n.t("File is missing: %s") % remote_id)
	# a pure case change is the same file on case-insensitive volumes
	if FileAccess.file_exists(to) and remote_id.to_lower() != new_path.to_lower():
		return fail(I18n.t("Target already exists: %s") % new_path)
	Store.ensure_dir(to.get_base_dir())
	if DirAccess.rename_absolute(from, to) != OK:
		return fail(I18n.t("Moving failed: %s") % remote_id)
	_prune_empty_dirs(from.get_base_dir())
	return {"ok": true, "error": "", "remote_id": new_path, "path": new_path}


## The relative directory with the case of the names on disk ("" when it does not exist).
func _real_dir_name(rel: String) -> String:
	var acc := ""
	for seg in rel.split("/", false):
		var dir := root if acc.is_empty() else root.path_join(acc)
		var found := ""
		for d in DirAccess.get_directories_at(dir):
			if d == seg:
				found = d
				break
			if d.to_lower() == seg.to_lower() and found.is_empty():
				found = d
		if found.is_empty():
			return ""
		acc = found if acc.is_empty() else acc + "/" + found
	return acc


# ---------------------------------------------------------------- pictures (wave 9, syncimg; see SyncAttach)

## Pictures are plain files next to the notes: "attachments/" (global notes) and "<Campaign>/attachments/" — the
## layout an Obsidian vault uses with "Files and links → Default location: In the folder specified below / same
## structure". Pictures the vault keeps elsewhere are found by their relative link or by name (embeds). Only picture
## files are ever read or written (SyncAttach.IMAGE_EXTS), never other binaries.
func attachment_caps() -> Dictionary:
	return {"kind": "path", "shared": true}


## Every picture below the root (hidden folders skipped). -> {ok, files: {rel path: "mtime:size"}}
func list_attachments() -> Dictionary:
	if root.is_empty() or not DirAccess.dir_exists_absolute(root):
		return {"ok": false, "files": {}}
	var out := {}
	for p in Store.walk(root, PackedStringArray(SyncAttach.IMAGE_EXTS)):
		out[p.substr(root.length() + 1)] = _rev_of(p)
	return {"ok": true, "files": out}


static func _rev_of(abs_path: String) -> String:
	var fa := FileAccess.open(abs_path, FileAccess.READ)
	var size := fa.get_length() if fa != null else 0
	if fa != null:
		fa.close()
	return "%d:%d" % [FileAccess.get_modified_time(abs_path), size]


## Write a picture at `want`. An existing file with the same content counts as sent (same); with other content it is
## only replaced when opts.overwrite (the picture changed locally) and, when opts.rev is given, only while the file is
## still that revision (else a transient error: SyncAttach keeps the target's version first), otherwise {exists: true}.
func put_attachment(want: String, bytes: PackedByteArray, _name: String, opts: Dictionary = {}) -> Dictionary:
	if want.is_empty() or not SyncAttach.is_image_name(want):
		return fail(I18n.t("Not a supported picture – only pictures are synced."), {"skip": true})
	if not DirAccess.dir_exists_absolute(root):
		return fail(I18n.t("Folder not reachable: %s") % root)
	var p := root.path_join(want)
	if FileAccess.file_exists(p):
		var cur := FileAccess.get_file_as_bytes(p)
		if cur == bytes:
			return {"ok": true, "error": "", "ref": want, "rev": _rev_of(p), "same": true}
		if not bool(opts.get("overwrite", false)):
			return fail(I18n.t("Target already exists: %s") % want, {"exists": true})
		# syncimg-fix: only the version the caller knows is replaced (like WebDAV's If-Match)
		var rev := str(opts.get("rev", ""))
		if not rev.is_empty() and _rev_of(p) != rev:
			return fail(I18n.t("The picture was changed in the target meanwhile – it follows in the next run."))
	if not Store.write_bytes(p, bytes):
		return fail(I18n.t("Writing failed: %s") % want)
	return {"ok": true, "error": "", "ref": want, "rev": _rev_of(p)}


func get_attachment(ref: String) -> Dictionary:
	if not SyncAttach.is_image_name(ref):
		return fail(I18n.t("Not a supported picture – only pictures are synced."), {"missing": true})
	var p := root.path_join(ref)
	if not FileAccess.file_exists(p):
		if FileAccess.file_exists(p.get_base_dir().path_join("." + p.get_file() + ".icloud")):
			return fail(I18n.t("Not downloaded from iCloud, skipped: %s") % ref)
		return fail(I18n.t("File is missing: %s") % ref, {"missing": true})
	var bytes := FileAccess.get_file_as_bytes(p)
	if bytes.is_empty():
		return fail(I18n.t("File is not readable: %s") % ref)
	return {"ok": true, "error": "", "bytes": bytes, "name": ref.get_file(), "rev": _rev_of(p)}


func move_attachment(ref: String, new_path: String) -> Dictionary:
	var from := root.path_join(ref)
	var to := root.path_join(new_path)
	if not FileAccess.file_exists(from):
		return fail(I18n.t("File is missing: %s") % ref)
	if FileAccess.file_exists(to) and ref.to_lower() != new_path.to_lower():
		return fail(I18n.t("Target already exists: %s") % new_path)
	Store.ensure_dir(to.get_base_dir())
	if DirAccess.rename_absolute(from, to) != OK:
		return fail(I18n.t("Moving failed: %s") % ref)
	return {"ok": true, "error": "", "ref": new_path, "rev": _rev_of(to)}

# ---------------------------------------------------------------- directories (note folders)

## All non-hidden directories below the root. -> {ok, dirs: PackedStringArray, empty: {dir: true}}
## `empty` marks directories without any non-hidden file in their whole subtree.
func list_dirs() -> Dictionary:
	if root.is_empty() or not DirAccess.dir_exists_absolute(root):
		return {"ok": false, "dirs": PackedStringArray(), "empty": {}}
	var dirs := PackedStringArray()
	var empty := {}
	_scan_dirs("", dirs, empty)
	return {"ok": true, "dirs": dirs, "empty": empty}


## Returns true when the subtree of `rel` holds no visible file.
func _scan_dirs(rel: String, dirs: PackedStringArray, empty: Dictionary) -> bool:
	var dir := root if rel.is_empty() else root.path_join(rel)
	var is_empty := true
	for fn in DirAccess.get_files_at(dir):
		if not fn.begins_with("."):
			is_empty = false
			break
	for d in DirAccess.get_directories_at(dir):
		if d.begins_with("."):
			continue
		var r := d if rel.is_empty() else rel + "/" + d
		dirs.append(r)
		if not _scan_dirs(r, dirs, empty):
			is_empty = false
	if is_empty and not rel.is_empty():
		empty[rel] = true
	return is_empty


func make_dir(rel: String) -> Dictionary:
	if rel.is_empty() or not DirAccess.dir_exists_absolute(root):
		return fail(I18n.t("Folder not reachable: %s") % root)
	Store.ensure_dir(root.path_join(rel))
	return {"ok": DirAccess.dir_exists_absolute(root.path_join(rel)), "error": ""}


## Removes a directory only if its subtree holds no visible file.
func remove_dir(rel: String) -> Dictionary:
	if rel.is_empty():
		return fail("")
	return {"ok": remove_empty_tree(root.path_join(rel)), "error": ""}


## True when `dir` exists and holds no non-hidden file in its whole subtree.
static func tree_is_empty(dir: String) -> bool:
	if not DirAccess.dir_exists_absolute(dir):
		return false
	for fn in DirAccess.get_files_at(dir):
		if not fn.begins_with("."):
			return false
	for d in DirAccess.get_directories_at(dir):
		if d.begins_with(".") or not tree_is_empty(dir.path_join(d)):
			return false
	return true


## Deletes `dir` with its (empty) sub-directories and hidden clutter (.DS_Store). Never deletes a
## tree that contains a visible file or a hidden directory.
static func remove_empty_tree(dir: String) -> bool:
	if not tree_is_empty(dir):
		return false
	for d in DirAccess.get_directories_at(dir):
		remove_empty_tree(dir.path_join(d))
	for fn in _files_with_hidden(dir):
		DirAccess.remove_absolute(dir.path_join(fn))
	return DirAccess.remove_absolute(dir) == OK


## Write via hidden temp file + rename so other apps never see a half-written note. false: the file is as it was before
## (the disk is full, the drive or cloud folder fails …).
static func atomic_write(path: String, text: String) -> bool:
	Store.ensure_dir(path.get_base_dir())
	var tmp := path.get_base_dir().path_join(".dmc-%d-%s.tmp" % [randi() % 1000000, path.get_file().md5_text().substr(0, 8)])
	var fa := FileAccess.open(tmp, FileAccess.WRITE)
	if fa == null:
		return false
	var bytes := text.to_utf8_buffer()
	var ok := fa.store_buffer(bytes)
	fa.flush()
	ok = ok and fa.get_error() == OK
	fa.close()
	if ok:
		var back := FileAccess.open(tmp, FileAccess.READ)       # a full disk may only show here
		ok = back != null and back.get_length() == bytes.size()
	if not ok:
		DirAccess.remove_absolute(tmp)
		return false
	return Store._replace(tmp, path)


func _prune_empty_dirs(dir: String) -> void:
	var d := dir
	while d.length() > root.length() and d.begins_with(root):
		if not DirAccess.get_files_at(d).is_empty() or not DirAccess.get_directories_at(d).is_empty():
			return
		if DirAccess.remove_absolute(d) != OK:
			return
		pruned[d.substr(root.length() + 1).to_lower()] = true
		d = d.get_base_dir()
