class_name NotesOps
extends RefCounted
## Note operations the `Notes` autoload does not offer: saving with relocation (a note's file lives
## in its campaign's notes folder, so changing the campaign moves the file), moving notes and
## folders between notes roots, assignment of inbox notes, duplication, wikilink lookup and time
## formatting.


## Notes root a note with this campaign id belongs to.
static func dir_for(campaign_id: String) -> String:
	if campaign_id.is_empty() or Campaigns.get_campaign(campaign_id).is_empty():
		return App.ws("notes")
	return App.ws("campaigns", campaign_id, "notes")


## Save a full note dict. If its campaign changed, the file is written to the root of the new
## campaign's notes folder, the old file is removed and Notes is rescanned. A note that already
## lies inside the right notes root keeps its folder. Returns true when the file was moved.
static func save(n: Dictionary) -> bool:
	var old_path := str(n.get("path", ""))
	var want_dir := dir_for(str(n.get("campaign", "")))
	if old_path.is_empty() or old_path.get_base_dir() == want_dir or old_path.begins_with(want_dir + "/"):
		Notes.save_note(n)
		return false
	_relocate(n, want_dir)
	Notes.rescan()
	return true


## Write `n` into `dir` (keeping its file name when free) and remove its old file. No rescan.
static func _relocate(n: Dictionary, dir: String) -> void:
	var old_path := str(n.get("path", ""))
	var new_path := dir.path_join(old_path.get_file())
	if FileAccess.file_exists(new_path):
		new_path = dir.path_join("%s-%s.md" % [Store.slugify(str(n.get("title", ""))), Store.new_id().right(6)])
	# notesimg (wave 9): images of the old notes root come along (copied into the new root's attachments)
	if not old_path.is_empty() and str(n.get("body", "")).contains("!["):
		n["body"] = Notes.relocate_attachments(str(n["body"]), old_path, new_path)
	n["path"] = new_path
	Notes.save_note(n)
	if FileAccess.file_exists(new_path) and FileAccess.file_exists(old_path) and new_path != old_path:
		DirAccess.remove_absolute(old_path)


## Move notes into `folder` of the notes root of `campaign_id` ("" = global notes). Notes of
## another campaign change their campaign (session/scene links are dropped). Returns the number of
## notes that were moved.
static func move_notes(ids: Array, campaign_id: String, folder: String) -> int:
	var target := Notes.clean_folder(folder)
	var moved := 0
	var crossed := false
	for id_v in ids:
		var id := str(id_v)
		var n: Dictionary = Notes.get_note(id)
		if n.is_empty():
			continue
		if str(n["campaign"]) == campaign_id:
			if str(n.get("folder", "")) != target and Notes.move_note(id, target):
				moved += 1
			continue
		n["campaign"] = campaign_id
		n["session"] = ""
		n["scene"] = ""
		_relocate(n, Notes.folder_path(campaign_id, target))
		crossed = true
		moved += 1
	if crossed:
		Notes.rescan()
	return moved


## Rename / move a folder inside one notes root, also when only the CASE changes ("goblins" -> "Goblins"):
## on a case-insensitive disk (the macOS default) the new name "already exists" (it is the same folder), so
## Notes.rename_folder refuses it. A case-only rename goes through a temporary name in the same parent folder;
## when the second step fails the folder gets its old name back. -> the new folder path, "" when nothing changed.
static func rename_folder(campaign_id: String, folder: String, target: String) -> String:
	var from := Notes.clean_folder(folder)
	var to := Notes.clean_folder(target)
	if from.is_empty() or to.is_empty() or from == to:
		return ""
	if from.to_lower() != to.to_lower():
		return Notes.rename_folder(campaign_id, from, to)
	var tmp := "%s~rename-%d" % [from, Time.get_ticks_usec()]
	if Notes.rename_folder(campaign_id, from, tmp).is_empty():
		return ""
	var res := Notes.rename_folder(campaign_id, tmp, to)
	if res.is_empty():
		Notes.rename_folder(campaign_id, tmp, from)          # roll back
	return res


## Move a folder (with notes and sub-folders) below `to_parent` of the notes root of `to_campaign`.
## Returns the new folder path, "" when nothing was moved (same place, into itself, name taken).
static func move_folder(campaign_id: String, folder: String, to_campaign: String, to_parent: String) -> String:
	var from := Notes.clean_folder(folder)
	if from.is_empty():
		return ""
	var parent := Notes.clean_folder(to_parent)
	var target := from.get_file() if parent.is_empty() else parent + "/" + from.get_file()
	if campaign_id == to_campaign:
		return rename_folder(campaign_id, from, target)
	if DirAccess.dir_exists_absolute(Notes.folder_path(to_campaign, target)):
		return ""
	Notes.create_folder(to_campaign, target)
	for sub in Notes.list_folders(campaign_id):
		if sub.begins_with(from + "/"):
			Notes.create_folder(to_campaign, target + sub.substr(from.length()))
	var by_folder := {}
	for e in Notes.list_notes(campaign_id):
		var f := str(e.get("folder", ""))
		if f == from or f.begins_with(from + "/"):
			if not by_folder.has(f):
				by_folder[f] = []
			(by_folder[f] as Array).append(e["id"])
	for f: String in by_folder:
		move_notes(by_folder[f], to_campaign, target + f.substr(from.length()))
	Notes.delete_folder(campaign_id, from, false)
	return target


## A folder path below `parent` that does not exist yet ("Name", "Name 2", …).
static func unique_folder(campaign_id: String, parent: String, name: String) -> String:
	var base := Notes.clean_folder(name)
	if base.is_empty():
		return ""
	var p := Notes.clean_folder(parent)
	var path := base if p.is_empty() else p + "/" + base
	var k := 2
	while DirAccess.dir_exists_absolute(Notes.folder_path(campaign_id, path)):
		path = ("%s %d" % [base, k]) if p.is_empty() else "%s/%s %d" % [p, base, k]
		k += 1
	return path


## Assign a note (typically from the inbox) to a campaign / session / scene. Moves the file.
## Returns the saved full note ({} if unknown).
static func assign(note_id: String, campaign_id: String, session_id: String = "", scene_id: String = "", type: String = "") -> Dictionary:
	var n: Dictionary = Notes.get_note(note_id)
	if n.is_empty():
		return {}
	n["campaign"] = campaign_id
	n["session"] = session_id if not campaign_id.is_empty() else ""
	n["scene"] = scene_id if not str(n["session"]).is_empty() else ""
	if not type.is_empty():
		n["type"] = type
	elif str(n["type"]) == "inbox":
		n["type"] = "scene" if not str(n["scene"]).is_empty() else ("session" if not str(n["session"]).is_empty() else "note")
	save(n)
	return n


## Export notes as Markdown files into `dir` (same files as NotesSync.export_markdown: "<Title>.md" starting
## with "# Title") WITH their pictures (notesimg, wave 9): every local image a note shows is copied into
## `dir/attachments/` (identical content once) and its link points there ("attachments/<file>"; Obsidian embeds
## keep their form). -> {notes: int, images: int}
static func export_markdown(note_ids: Array, dir: String) -> Dictionary:
	var res := {"notes": 0, "images": 0}
	if dir.is_empty():
		return res
	Store.ensure_dir(dir)
	var used := {}
	var copied := {}                                  # source abs path -> exported file name
	var att := dir.path_join(Notes.ATTACH_DIR)
	for id in note_ids:
		var n: Dictionary = Notes.get_note(str(id))
		if n.is_empty():
			continue
		var body := str(n["body"])
		var refs := Notes.attachment_refs(body, n)
		for k in range(refs.size() - 1, -1, -1):
			var ref: Dictionary = refs[k]
			var src := str(ref.get("abs_path", ""))
			if src.is_empty():
				continue
			if not copied.has(src):
				var bytes := FileAccess.get_file_as_bytes(src)
				var name := src.get_file()
				var target := att.path_join(name)
				if FileAccess.file_exists(target) and Notes.attachment_hash(FileAccess.get_file_as_bytes(target)) != Notes.attachment_hash(bytes):
					name = "%s-%s.%s" % [name.get_basename(), Notes.attachment_hash(bytes).left(Notes.ATTACH_HASH_LEN), name.get_extension()]
					target = att.path_join(name)
				if not FileAccess.file_exists(target):
					if bytes.is_empty() or not Store.write_bytes(target, bytes):
						continue
					res["images"] += 1
				copied[src] = name
			var file := str(copied[src])
			var link := file if str(ref["kind"]) == "wiki" else Notes.ATTACH_DIR + "/" + Notes.encode_link_path(file)
			body = body.substr(0, int(ref["target_start"])) + link + body.substr(int(ref["target_end"]))
		var base := SyncLayout.clean(str(n["title"]))
		var file_name := base + ".md"
		var c := 2
		while used.has(file_name.to_lower()):
			file_name = "%s (%d).md" % [base, c]
			c += 1
		used[file_name.to_lower()] = true
		if FolderProvider.atomic_write(dir.path_join(file_name), SyncProvider.join_title(str(n["title"]), body) + "\n"):
			res["notes"] += 1
	return res


## Copy of a note in the same folder.
static func duplicate_note(note_id: String) -> Dictionary:
	var n: Dictionary = Notes.get_note(note_id)
	if n.is_empty():
		return {}
	return Notes.create_note(str(n["campaign"]), I18n.t("%s (copy)") % n["title"], {
		"type": n["type"], "session": n["session"], "scene": n["scene"], "tags": (n["tags"] as Array).duplicate(),
		"player_visible": n["player_visible"], "body": n["body"], "folder": str(n.get("folder", ""))})


## "Clean up formatting" of one note: literal inline HTML (b strong i em s del u code br span mark …, entities,
## Notion's <p />) becomes Markdown, a first "# heading" that repeats the title (or replaces a placeholder title
## such as "Untitled" / "Unbenannt") becomes the title. Code blocks / spans are never touched.
## -> {title, body, changed}
static func cleaned(title: String, body: String) -> Dictionary:
	var b := body.replace("\r\n", "\n")
	var clean := NotionMd.clean_html(b) if NotionMd.has_html(b) else b
	var r := NotionMd.repair_title(title, clean)
	var new_title := str(r["title"])
	var new_body := str(r["body"])
	r["changed"] = new_title != title or new_body.strip_edges(false, true) != b.strip_edges(false, true)
	return r


## The notes of `ids` whose formatting clean_formatting() would change.
static func formatting_candidates(ids: Array) -> Array:
	var out: Array = []
	for id_v in ids:
		var n: Dictionary = Notes.get_note(str(id_v))
		if not n.is_empty() and cleaned(str(n["title"]), str(n["body"]))["changed"]:
			out.append(str(id_v))
	return out


## Clean up the formatting of the given notes. Every changed note is first copied to
## <workspace>/notes/.backup/<date>/ (nothing is changed when that copy cannot be written).
## -> {changed: int, skipped: int, backups: Array[String]}
static func clean_formatting(ids: Array) -> Dictionary:
	var res := {"changed": 0, "skipped": 0, "backups": []}
	for id_v in ids:
		var n: Dictionary = Notes.get_note(str(id_v))
		if n.is_empty():
			continue
		var r := cleaned(str(n["title"]), str(n["body"]))
		if not r["changed"]:
			continue
		var path := str(n.get("path", ""))
		var backup := SyncEngine.backup_copy(App.workspace, path, Store.read_text(path))
		if backup.is_empty():
			res["skipped"] += 1
			continue
		(res["backups"] as Array).append(backup)
		n["title"] = str(r["title"])
		n["body"] = str(r["body"]) + "\n"
		save(n)
		res["changed"] += 1
	return res


## Resolve a [[wikilink]] target ("Title", "Title#Section", "Title|Alias") to a note id.
## Notes of `prefer_campaign` win over others. "" if there is no such note.
static func find_by_title(target: String, prefer_campaign: String = "") -> String:
	var want := link_title(target).to_lower()
	if want.is_empty():
		return ""
	var found := ""
	for e in Notes.list_notes():
		if str(e["title"]).strip_edges().to_lower() == want:
			if str(e["campaign"]) == prefer_campaign:
				return str(e["id"])
			if found.is_empty():
				found = str(e["id"])
	return found


static func link_title(target: String) -> String:
	var t := target
	for sep in ["|", "#"]:
		var i := t.find(sep)
		if i >= 0:
			t = t.substr(0, i)
	return t.strip_edges()


## True if `body` contains a wikilink to `title`.
static func links_to(body: String, title: String) -> bool:
	var t := title.strip_edges()
	if t.is_empty() or not body.contains("[["):
		return false
	return body.containsn("[[" + t + "]]") or body.containsn("[[" + t + "|") or body.containsn("[[" + t + "#")


## "14:32" today, "Yesterday", otherwise "07.12.26".
static func fmt_time(unix: int) -> String:
	if unix <= 0:
		return ""
	var bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var local := unix + bias
	var now := int(Time.get_unix_time_from_system()) + bias
	var day := Time.get_date_string_from_unix_time(local)
	if day == Time.get_date_string_from_unix_time(now):
		return Time.get_time_string_from_unix_time(local).substr(0, 5)
	if day == Time.get_date_string_from_unix_time(now - 86400):
		return I18n.t("Yesterday")
	return "%s.%s.%s" % [day.substr(8, 2), day.substr(5, 2), day.substr(2, 2)]
