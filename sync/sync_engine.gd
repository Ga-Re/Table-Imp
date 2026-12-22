class_name SyncEngine
extends RefCounted
## Three-way base-hash sync of the local notes with ONE provider (see docs/research/notes-sync.md).
##
## The engine never touches autoloads or the scene tree, so `run()` can execute on a worker thread
## (blocking providers) or as a coroutine on the main thread (network providers).
##
## State per target (state_dir = <workspace>/cache/sync/<target>/):
##   state.json   {version, notes: {note_id: {remote_id, remote_path, canon, title,
##                  base_hash, rbase_hash,            # our form / the remote's form when last in sync
##                  l_hash, l_mtime, l_checked,       # cheap pre-filter for the local file
##                  r_hash, r_mtime, r_checked,       # cheap pre-filter for the remote note
##                  r_rev,                            # provider revision (WebDAV ETag) of the remote note
##                  conflict?: {detected, title}, resolve?: "mine"|"theirs"}},
##                 folders: {"<campaign>|<folder>": 1}}   # note folders known on both sides
##
## Note folders (capability `note_folders`): `canon` contains the note's own folder, so moving a
## note into a folder locally moves it remotely (provider.move). A note whose remote path changed
## its directory is moved into the matching local folder. When both sides moved, local wins.
## Empty folders are mirrored for providers that implement list_dirs/make_dir/remove_dir.
##   base/<id>.md       last synced text (remote form) for diff3
##   journal.jsonl      the entries that changed since state.json was written, one line each: {id, e: entry or null}.
##                      state.json itself is only written at the start and the end of a run, so without the journal a run
##                      that is cut off (quit, crash) forgets which remote notes it made and the next one doubles them
##                      (Notion, Joplin). read_state() puts both together; not used by batched providers.
##
## FORM VERSION: a provider may implement form_version() / repair_form(form) / repair_note(title, body)
## (Notion). When the version stored in state.json differs, the tracked notes are repaired ONCE before the
## run: local files are cleaned (backup in <workspace>/notes/.backup/<date>/) and the base copies are
## re-written in the new form, so a changed converter neither re-sends everything nor causes conflicts.
##   conflicts/<id>.md  the remote version of an unresolved conflict
##
## Per note: L = local hash, R = remote hash, B = base.
##   L=B R=B nothing | L≠B R=B push | L=B R≠B pull | both changed, identical: new base |
##   both changed: diff3 auto-merge when clean, otherwise both sides are kept and a conflict is recorded.
##   RE-READ (provider hooks reread_token/reread_base, Notion: person names now known): when the remote was not edited
##   since its last read, its new text differs only by rendering; a local edit is then merged word by word onto it
##   (SyncDiff3.merge_words), the base becomes the new rendering and the edit is pushed — no conflict for an edit
##   nobody made. A remote that WAS edited meanwhile takes the normal path.
##
## PICTURES (wave 9, syncimg): providers with attachment_caps() sync the pictures notes refer to (SyncAttach): the
## remote form carries the target's picture references, pictures are uploaded right before their note is written and
## downloaded into the local attachments/ folder when a note comes in. Per-note state: att_retry (a download failed for
## a moment: the note is read again next run), att_push (an upload failed for a moment: the note is sent again),
## imgs (the note shows pictures: its form depends on the picture index, so the mtime shortcut is not used).
##
## BATCHED providers (method commit_changes(), GitHub: one commit per run) only stage write/move/delete and send
## everything at the end of the run. Before the first remote change of a note its state entry and its base/conflict
## copies are remembered; when the commit fails, exactly those notes are rolled back (a note whose local text already
## equals its base is marked to be sent again), folder bookkeeping too — nothing is lost, the next run repeats it.

const KNOWN_KEYS := ["dmc_id", "dmc_type", "dmc_campaign", "dmc_session", "dmc_scene", "title", "tags", "dmc_player_visible"]
const TRASH_DAYS := 30
const LOCAL_TRASH := ".trash"
const JOURNAL := "journal.jsonl"

## SyncProvider (untyped on purpose: its methods may or may not be coroutines)
var provider
var layout: SyncLayout = SyncLayout.new()
## note_id -> {id, path, title, type, campaign, session, scene, folder}  (snapshot of Notes, already scoped)
var locals: Dictionary = {}
var workspace := ""
var state_dir := ""
## Skip the mass-delete guard (user confirmed).
var force := false
## Campaign for adopted remote notes that carry no campaign information ("" = global).
var default_campaign := ""
## Notes roots ("" = global notes, campaign ids) whose EMPTY folders are mirrored too.
var folder_scopes: Array = []
## Some local note files could not be read and are missing in `locals`: a note that is not there is not taken for deleted.
var locals_incomplete := false
## Stop after the current note (set by NotesSync; quitting the app does the same). The state is saved.
var cancelled := false

## Wiki merge (plan §6.1): a thread-safe snapshot of the wiki entries for the link conversion, from wiki_links_snapshot():
## {pages: {id: {title, kind, world, campaign}}}. Typed links [Name](dmc:<type>/<id>) go out as [[Title|Name]] and come
## back as typed links when the title names exactly one entry of the note's world. Empty = no conversion.
var wiki_links: Dictionary = {}

var _caps: Dictionary = {}
var _notes: Dictionary = {}
var _folders: Dictionary = {}
var _res: Dictionary = {}
var _used: Dictionary = {}
var _now := 0
var _form := 0
var _batched := false
var _pre: Dictionary = {}                # id -> state entry before its first staged remote change (null = none)
var _remote_unread := false              # an unknown remote note could not be read: it may be a tracked one that was renamed
var _undo_files: Dictionary = {}         # state file path -> text before the first staged change (null = missing)
var _att: SyncAttach = null              # pictures (null: the provider syncs text only)

# ================================================================ static helpers

static func new_result() -> Dictionary:
	return {"ok": true, "pushed": 0, "pulled": 0, "merged": 0, "conflicts": 0, "deleted": 0, "adopted": 0, "renamed": 0,
		"moved": 0, "repaired": 0, "errors": [], "warnings": [], "log": [], "guard": false, "new_notes": [], "notices": [],
		"img_sent": 0, "img_received": 0, "img_bytes": 0, "img_problems": []}


static func norm(text: String) -> String:
	return text.replace("\r\n", "\n").replace("\r", "\n")


## SHA-256 over the text with normalized line endings and without trailing whitespace.
static func hash_text(text: String) -> String:
	return norm(text).strip_edges(false, true).sha256_text()


## Same semantics as Notes.parse (kept here so worker threads never call into an autoload).
static func parse_note(text: String, fallback_title: String = "") -> Dictionary:
	var parsed := Frontmatter.parse(text)
	var meta: Dictionary = parsed["meta"]
	var tags: Variant = meta.get("tags", [])
	if tags is String:
		tags = [tags] if not (tags as String).is_empty() else []
	elif not (tags is Array):
		tags = [str(tags)]
	var extra := {}
	for k in meta:
		if not KNOWN_KEYS.has(k):
			extra[k] = meta[k]
	var title := str(meta.get("title", ""))
	if title.is_empty():
		title = fallback_title
	return {
		"id": str(meta.get("dmc_id", "")), "title": title, "type": str(meta.get("dmc_type", "note")),
		"campaign": str(meta.get("dmc_campaign", "")), "session": str(meta.get("dmc_session", "")),
		"scene": str(meta.get("dmc_scene", "")), "tags": tags,
		"player_visible": bool(meta.get("dmc_player_visible", false)),
		"body": parsed["body"], "extra": extra, "has_meta": not meta.is_empty(), "has_type": meta.has("dmc_type"),
	}


## Same output as Notes.compose.
static func compose_note(n: Dictionary) -> String:
	var meta := {"dmc_id": n["id"], "dmc_type": n.get("type", "note"), "title": n.get("title", "")}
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


## "" also when the file cannot be read: use Store.read_text_checked() where the text is sent or written back.
static func read_file(path: String) -> String:
	return str(Store.read_text_checked(path)["text"])


## Mass-delete guard: more than 20 % of the tracked notes missing on one side (or that side empty).
static func guard_trips(tracked: int, missing: int, side_empty: bool) -> bool:
	if missing <= 0:
		return false
	if side_empty and tracked >= 2:
		return true
	return missing >= 3 and missing * 5 > tracked


# ================================================================ wiki links (wiki merge)

## Thread-safe data for links_out / links_in (call on the main thread).
static func wiki_links_snapshot() -> Dictionary:
	var pages := {}
	for e: Dictionary in Notes.list_notes("*"):
		var extra: Dictionary = e.get("extra", {}) if e.get("extra") is Dictionary else {}
		var wid := str(extra.get("dmc_world", ""))
		if wid.is_empty():
			continue
		pages[str(e["id"])] = {"title": str(e.get("title", "")), "kind": Wiki.kind_of(e), "world": wid, "campaign": str(e.get("campaign", ""))}
	return {"pages": pages}


## [frontmatter (with its fences, "" = none), body]
static func _split_front(text: String) -> Array:
	if not text.begins_with("---\n"):
		return ["", text]
	var end := text.find("\n---", 4)
	if end < 0:
		return ["", text]
	var after := text.find("\n", end + 4)
	if after < 0:
		return [text, ""]
	return [text.substr(0, after + 1), text.substr(after + 1)]


## Typed links of wiki entries → [[Title]] / [[Title|Name]] (code and pictures untouched).
static func links_out(text: String, idx: Dictionary) -> String:
	var pages: Dictionary = idx.get("pages", {})
	if pages.is_empty() or not text.contains("(dmc:"):
		return text
	var parts := _split_front(text)
	var rx := RegEx.create_from_string("(?<!!)\\[([^\\]\\n]*)\\]\\(dmc:([a-z_0-9]+)/([^)\\s]+)\\)")
	var out := PackedStringArray()
	var fence := false
	for line in str(parts[1]).split("\n"):
		var t := line.strip_edges()
		if t.begins_with("```") or t.begins_with("~~~"):
			fence = not fence
		if fence or not line.contains("(dmc:"):
			out.append(line)
			continue
		var res := line
		var ms := rx.search_all(line)
		for i in range(ms.size() - 1, -1, -1):
			var m: RegExMatch = ms[i]
			var p: Variant = pages.get(m.get_string(3).uri_decode())
			if not (p is Dictionary):
				continue
			var title := str(p["title"])
			var name := m.get_string(1).strip_edges()
			var link := "[[%s]]" % title if name.is_empty() or name == title else "[[%s|%s]]" % [title, name]
			res = res.substr(0, m.get_start()) + link + res.substr(m.get_end())
		out.append(res)
	return str(parts[0]) + "\n".join(out)


## [[Title]] / [[Title|Shown]] → typed links when the title names exactly one entry of the note's world (and of its
## campaign or the world level). The frontmatter (link fields), pictures, [[Title#part]] and code stay.
static func links_in(text: String, idx: Dictionary, fallback_world: String = "") -> String:
	var pages: Dictionary = idx.get("pages", {})
	if pages.is_empty() or not text.contains("[["):
		return text
	var parts := _split_front(text)
	var front := str(parts[0])
	var wid := fallback_world
	var cid := ""
	var wm := RegEx.create_from_string("(?m)^dmc_world:\\s*\"?([^\"\\n]+?)\"?\\s*$").search(front)
	if wm != null:
		wid = wm.get_string(1)
	var cm := RegEx.create_from_string("(?m)^dmc_campaign:\\s*\"?([^\"\\n]*?)\"?\\s*$").search(front)
	if cm != null:
		cid = cm.get_string(1)
	if wid.is_empty():
		return text
	var titles := {}
	for id: String in pages:
		var p: Dictionary = pages[id]
		if str(p["world"]) != wid or (not str(p["campaign"]).is_empty() and str(p["campaign"]) != cid):
			continue
		var key := str(p["title"]).strip_edges().to_lower()
		titles[key] = titles.get(key, []) + [id]
	var rx := RegEx.create_from_string("(!?)\\[\\[([^\\]\\n]+)\\]\\]")
	var out := PackedStringArray()
	var fence := false
	for line in str(parts[1]).split("\n"):
		var t := line.strip_edges()
		if t.begins_with("```") or t.begins_with("~~~"):
			fence = not fence
		if fence or not line.contains("[["):
			out.append(line)
			continue
		var res := line
		var ms := rx.search_all(line)
		for i in range(ms.size() - 1, -1, -1):
			var m: RegExMatch = ms[i]
			if m.get_string(1) == "!" or m.get_string(2).contains("#"):
				continue
			var inner := m.get_string(2)
			var title := inner.get_slice("|", 0).strip_edges()
			var shown := inner.get_slice("|", 1).strip_edges() if inner.contains("|") else title
			var hits: Array = titles.get(title.to_lower(), [])
			if hits.size() != 1:
				continue
			var id := str(hits[0])
			var name := shown.replace("[", "(").replace("]", ")")
			res = res.substr(0, m.get_start()) + "[%s](dmc:%s/%s)" % [name, pages[id]["kind"], id.uri_encode()] + res.substr(m.get_end())
		out.append(res)
	return front + "\n".join(out)


## Of two remote files with the same dmc_id: is `a` the original rather than `b`? Closer to the last synced text, then older.
func _closer(nid: String, a: Dictionary, b: Dictionary) -> bool:
	var bp := state_dir.path_join("base").path_join(nid + ".md")
	if FileAccess.file_exists(bp):
		var base := read_file(bp)
		var sa := _likeness(base, str(a.get("_text", "")))
		var sb := _likeness(base, str(b.get("_text", "")))
		if not is_equal_approx(sa, sb):
			return sa > sb
	return int(a.get("mtime", 0)) < int(b.get("mtime", 0))


## Share of the lines of `base` that `text` still has (0..1).
static func _likeness(base: String, text: String) -> float:
	var lines := {}
	for l in norm(text).split("\n"):
		lines[l.strip_edges()] = true
	var all := 0
	var same := 0
	for l in norm(base).split("\n"):
		var t := l.strip_edges()
		if t.is_empty():
			continue
		all += 1
		if lines.has(t):
			same += 1
	return float(same) / float(all) if all > 0 else 0.0


## The text a note has on the remote side for a provider with/without frontmatter support.
static func remote_form(local_text: String, frontmatter: bool, fallback_title: String = "") -> String:
	if frontmatter:
		return norm(local_text)
	var n := parse_note(local_text, fallback_title)
	return SyncProvider.join_title(str(n["title"]), str(n["body"]))

# ================================================================ run

func run() -> Dictionary:
	_res = new_result()
	_now = int(Time.get_unix_time_from_system())
	_caps = provider.capabilities()
	if not _load_state():
		return _abort(I18n.t("The sync state of this target cannot be read. Nothing was synced."), false)
	if provider.has_method("set_state_dir"):
		provider.set_state_dir(state_dir)          # e.g. Notion caches person names per target there
	_purge_local_trash()
	_migrate_forms()
	if provider.has_method("set_tracked_count"):
		provider.set_tracked_count(_notes.size())          # e.g. WebDAV creates a missing folder only on the first run
	var listing: Dictionary = await provider.list_remote()
	if not listing.get("ok", false):
		return _abort(str(listing.get("error", I18n.t("Target not reachable."))), false)
	_caps = provider.capabilities()          # a provider may learn its abilities while listing
	_att = SyncAttach.new(provider, workspace, state_dir, layout) if SyncAttach.supports(provider) else null
	if _att != null and _att.kind == "path" and provider.has_method("list_attachments"):
		var la: Dictionary = await provider.list_attachments()
		if la.get("ok", false):
			_att.set_remote_files(la.get("files", {}))
	if _att != null:
		await _att.prewarm()                       # hashes of changed local pictures, off the main thread
		if _att.has_limit_problems() and provider.has_method("attachment_limit"):
			_att.limit_now = int(await provider.attachment_limit())      # "too large" problems: did the limit grow?
	for w in listing.get("warnings", []):
		_res["warnings"].append(str(w))
	var entries: Array = listing.get("entries", [])
	var two_way: bool = _caps.get("two_way", false)
	_batched = provider.has_method("commit_changes")
	_pre = {}
	_undo_files = {}

	# ---- match remote entries with the sync state
	var by_rid := {}
	for id in _notes:
		by_rid[str(_notes[id].get("remote_id", ""))] = id
	var r_of := {}
	var unknown: Array = []
	for e: Dictionary in entries:
		_used[str(e.get("path", "")).to_lower()] = true
		var rid := str(e.get("remote_id", ""))
		if by_rid.has(rid):
			r_of[by_rid[rid]] = e
		else:
			unknown.append(e)

	# ---- unknown remote notes: renamed (same dmc_id), paired with a local note, or new
	if two_way:
		var read_ok: Array = []
		for e: Dictionary in unknown:
			if e.get("placeholder", false):
				continue
			if _stopping():
				break
			var nid := ""
			if _caps.get("frontmatter", false):
				var r: Dictionary = await provider.read(str(e["remote_id"]))
				if not r.get("ok", false):
					_problem(r, str(e.get("path", "")))
					_remote_unread = true
					continue
				e["_text"] = str(r.get("markdown", ""))
				if int(r.get("mtime", 0)) > 0:
					e["mtime"] = int(r["mtime"])
				nid = str(parse_note(e["_text"])["id"])
			e["_nid"] = nid
			read_ok.append(e)
		# wiki merge (plan §6.1): renamed AND copied in the same run – the file closest to the last synced text keeps the
		# id (then the older one), the others are copies
		var keeper := {}
		for e: Dictionary in read_ok:
			var nid := str(e["_nid"])
			if nid.is_empty() or r_of.has(nid):
				continue
			if not keeper.has(nid) or _closer(nid, e, keeper[nid]):
				keeper[nid] = e
		for e: Dictionary in read_ok:
			var nid := str(e["_nid"])
			if not nid.is_empty() and keeper.has(nid) and str((keeper[nid] as Dictionary).get("remote_id", "")) != str(e.get("remote_id", "")):
				e["_fresh"] = true          # duplicated file: same dmc_id twice -> gets its own id
				r_of[Store.new_id()] = e
				continue
			if not nid.is_empty() and not r_of.has(nid):
				if _notes.has(nid):
					var st: Dictionary = _notes[nid]
					_log(I18n.t("Renamed in the target: %s → %s") % [st.get("remote_path", ""), e.get("path", "")])
					st["remote_id"] = e["remote_id"]          # remote_path follows in _follow_remote
					st["r_mtime"] = -1
					_res["renamed"] += 1
				r_of[nid] = e
			else:
				if not nid.is_empty():
					e["_fresh"] = true          # duplicated file: same dmc_id twice -> gets its own id
				r_of[Store.new_id()] = e

	if _stopping():
		return _stopped()          # the picture of both sides may be incomplete: nothing is decided on it

	# ---- mass-delete guard
	var tracked := _notes.size()
	var miss_r := 0
	var miss_l := 0
	for id in _notes:
		if not r_of.has(id):
			miss_r += 1
		if not locals.has(id):
			miss_l += 1
	if not force:
		if two_way and guard_trips(tracked, miss_r, entries.is_empty()):
			return _abort(I18n.t("Safety stop: %d of %d synced notes are missing in the target. Nothing was deleted. Check that the folder or service is fully available.") % [miss_r, tracked], true)
		if guard_trips(tracked, miss_l, locals.is_empty()):
			return _abort(I18n.t("Safety stop: %d of %d synced notes are missing locally. Nothing was deleted in the target.") % [miss_l, tracked], true)

	# ---- per note
	if _att != null and _att.first_run:
		for id in _notes:
			_notes[id]["att_migrate"] = true       # the index is written before the last note was looked at
	if not _batched:
		_save_state()              # the journal starts empty and builds on a complete state.json
	var ids := {}
	for id in locals:
		ids[id] = true
	for id in _notes:
		ids[id] = true
	for id in r_of:
		ids[id] = true
	for id: String in ids.keys():
		var re: Variant = r_of.get(id)
		if re is Dictionary and (re as Dictionary).get("placeholder", false):
			continue
		if _stopping():
			break
		var before := (_notes.get(id, {}) as Dictionary).hash()
		await _sync_one(id, locals.get(id), re)
		if not _batched and (_notes.get(id, {}) as Dictionary).hash() != before:
			_journal(id)
	var folders_before: Dictionary = _folders.duplicate(true)
	if not _stopping():
		await _mirror_folders()
		if _att != null:
			await _att.refresh_from_remote()
	if _batched:
		var c: Dictionary = await provider.commit_changes()
		if not c.get("ok", false):
			_rollback(str(c.get("error", "")), folders_before)
		elif not str(c.get("commit", "")).is_empty():
			_log(I18n.t("✓ sent as one commit (%s)") % str(c["commit"]).left(7))
	_finish_att()
	_finish_provider()
	_save_state()
	if provider.has_method("keep_decor"):
		provider.keep_decor()
	_res["stopped"] = _stopping()
	_res["ok"] = (_res["errors"] as Array).is_empty()
	return _res


## The app quits or the workspace changes: finish the current note only.
func _stopping() -> bool:
	return cancelled or Store.quitting()


## Stopped before the first note was handled.
func _stopped() -> Dictionary:
	_save_state()
	_finish_provider()
	_res["stopped"] = true
	return _res


## End of a run: picture statistics, log lines and the problems that are still open (target status).
func _finish_att() -> void:
	if _att == null:
		return
	_att.prune_problems(locals)
	if provider.has_method("attachment_stats"):
		# pictures the provider sent by itself (Notion: a picture re-uploaded to replace an external copy)
		var ps: Dictionary = provider.attachment_stats()
		_att.stats["sent"] += int(ps.get("sent", 0))
		_att.stats["bytes_sent"] += int(ps.get("bytes", 0))
		for n in ps.get("names", []):
			_att.log.append(I18n.t("↑ picture %s") % str(n))
	_res["img_sent"] = int(_att.stats["sent"])
	_res["img_received"] = int(_att.stats["received"])
	_res["img_bytes"] = int(_att.stats["bytes_sent"]) + int(_att.stats["bytes_received"])
	_res["img_problems"] = _att.problem_list()
	for line in _att.log:
		_log(line)
	for w in _att.warnings:
		if not (_res["warnings"] as Array).has(w):
			_res["warnings"].append(w)
	_att.save_index()


## End of a run: the provider's notices for the target status (once per run) and its request statistics.
func _finish_provider() -> void:
	if provider.has_method("run_notices"):
		for n in provider.run_notices():
			if not (_res["notices"] as Array).has(str(n)):
				_res["notices"].append(str(n))
				_res["warnings"].append(str(n))
	if provider.has_method("request_stats"):
		var line := str(provider.request_stats())
		if not line.is_empty():
			_log(line)


## Batched provider: remember the state of note `id` before its first remote change in this run.
func _before_remote(id: String) -> void:
	if not _batched or _pre.has(id):
		return
	_pre[id] = (_notes[id] as Dictionary).duplicate(true) if _notes.has(id) else null
	for sub in ["base", "conflicts"]:
		var p := state_dir.path_join(sub).path_join(id + ".md")
		if not _undo_files.has(p):
			_undo_files[p] = read_file(p) if FileAccess.file_exists(p) else null


## The batched commit failed: nothing changed in the target. Put the notes that had remote changes back to their
## state before them (base copies included) and the folder bookkeeping before the folder mirror.
func _rollback(error: String, folders_before: Dictionary) -> void:
	for id: String in _pre:
		var pre: Variant = _pre[id]
		if pre == null:
			_notes.erase(id)                        # never in the target: sent again as a new note
			continue
		var st: Dictionary = pre
		var loc: Variant = locals.get(id)
		if loc is Dictionary and FileAccess.file_exists(str(loc["path"])) and hash_text(_local_form(loc)) == str(st.get("base_hash", "")):
			st["base_hash"] = ""                    # e.g. a dmc_id written back after a pull: send it again
		_notes[id] = st
	for p: String in _undo_files:
		var old: Variant = _undo_files[p]
		if old == null:
			if FileAccess.file_exists(p):
				DirAccess.remove_absolute(p)
		else:
			FolderProvider.atomic_write(p, str(old))
	_folders = folders_before
	if _att != null:
		_att.rollback()
	_res["pushed"] = 0
	var msg := I18n.t("Nothing was changed in the target (%s). The changes follow in the next run.") % error.strip_edges().trim_suffix(".")
	_res["errors"].append(msg)
	_log("! " + msg)


func _abort(message: String, guard: bool) -> Dictionary:
	_res["ok"] = false
	_res["guard"] = guard
	_res["errors"].append(message)
	_log(message)
	_finish_provider()
	return _res


func _sync_one(id: String, loc_v: Variant, re_v: Variant) -> void:
	var has_l: bool = loc_v is Dictionary and FileAccess.file_exists(str(loc_v["path"]))
	var has_r: bool = re_v is Dictionary
	var has_s: bool = _notes.has(id)
	var two_way: bool = _caps.get("two_way", false)
	if not has_l and not has_r:
		if has_s:
			_forget(id)
		return
	if has_l and not _readable(loc_v, has_s):
		return
	if not has_l and locals_incomplete and (has_s or str((re_v as Dictionary).get("_nid", "")) == id):
		var note := I18n.t("Some note files cannot be read. Notes that are missing here were therefore not deleted in the target.")
		if not (_res["warnings"] as Array).has(note):
			_res["warnings"].append(note)
			_log("! " + note)
		return
	if has_l and not has_r:
		var loc: Dictionary = loc_v
		if not has_s:
			await _push(id, loc)
			return
		if two_way and _remote_unread:
			return
		var st: Dictionary = _notes[id]
		if not two_way or _local_hash(loc, st) != str(st.get("base_hash", "")) or st.has("conflict"):
			# deleted remotely but changed locally (or one-way target): restore it
			st["remote_id"] = ""
			if two_way:
				_log(I18n.t("Deleted in the target, changed locally – restoring: %s") % loc["title"])
			await _push(id, loc)
			_clear_conflict(id, st)
		else:
			_trash_local(str(loc["path"]))
			_forget(id)
			_res["deleted"] += 1
			_log(I18n.t("✕ moved to the local trash (deleted in the target): %s") % loc["title"])
		return
	var re: Dictionary = re_v
	if not has_l:
		if not has_s:
			if two_way:
				await _adopt(id, re)
			return
		var st2: Dictionary = _notes[id]
		if two_way:
			var rt := await _remote_text(re)
			if not rt["ok"]:
				return
			if hash_text(rt["text"]) != str(st2.get("rbase_hash", "")):
				_forget(id)
				await _adopt(id, re)
				_log(I18n.t("Deleted locally, changed in the target – restored: %s") % st2.get("title", ""))
				return
		_before_remote(id)
		var d: Dictionary = await provider.delete(str(st2.get("remote_id", "")))
		if d.get("ok", false):
			_log(I18n.t("✕ moved to the trash in the target (deleted locally): %s") % st2.get("title", st2.get("remote_path", "")))
			_forget(id)
			_res["deleted"] += 1
		else:
			_problem(d, str(st2.get("title", "")))
		return

	# ---- both sides exist
	var loc2: Dictionary = loc_v
	if not has_s:
		var rt2 := await _remote_text(re)
		if not rt2["ok"]:
			return
		var mine0 := _local_form(loc2)
		var stn := {"remote_id": re["remote_id"], "remote_path": re.get("path", ""), "canon": _canon(loc2),
			"base_hash": "", "rbase_hash": ""}
		_notes[id] = stn
		if hash_text(mine0) == hash_text(rt2["text"]):
			_set_base(id, stn, loc2, mine0, hash_text(rt2["text"]), int(re.get("mtime", 0)), str(re.get("rev", "")))
		else:
			_conflict(id, stn, loc2, rt2["text"])
		return
	var s: Dictionary = _notes[id]
	_follow_remote(loc2, s, re)
	var resolve := str(s.get("resolve", ""))
	if resolve == "mine":
		if await _push(id, loc2, true):
			_clear_conflict(id, s)
			_log(I18n.t("Conflict resolved (my version): %s") % loc2["title"])
		return
	if resolve == "theirs":
		var rt3 := await _remote_text(re)
		if rt3["ok"] and await _pull(id, loc2, s, re, rt3["text"]):
			_clear_conflict(id, s)
			_log(I18n.t("Conflict resolved (other version): %s") % loc2["title"])
		return
	if _att != null and (_att.first_run or s.get("att_migrate", false)):
		await _migrate_pictures(id, loc2, s, re)    # picture links copied by a text-only version (before wave 9)
	var lc := _local_hash(loc2, s) != str(s.get("base_hash", ""))
	if not lc and _att != null and _att_unsent(loc2):
		lc = true                                  # pictures the target does not have yet (e.g. synced before wave 9)
	var rc := false
	if two_way:
		var rh := await _remote_hash(re, s, id)
		if not rh["ok"]:
			return
		rc = rh["hash"] != str(s.get("rbase_hash", ""))
	if not lc and not rc:
		_clear_conflict(id, s)
		await _maybe_move(loc2, s)
		if _att != null and s.get("att_push", false):
			await _push(id, loc2, true)                # a picture could not be sent last time: try again
		elif _att != null and s.get("att_retry", false):
			var rt0 := await _remote_text(re)          # a picture could not be fetched last time: read the note again
			if rt0["ok"]:
				await _pull(id, loc2, s, re, rt0["text"])
	elif lc and not rc:
		if await _push(id, loc2):
			_clear_conflict(id, s)
	elif rc and not lc:
		var rt4 := await _remote_text(re)
		if rt4["ok"] and _emptied(rt4["text"]):
			_conflict(id, s, loc2, rt4["text"])
		elif rt4["ok"] and await _pull(id, loc2, s, re, rt4["text"]):
			_clear_conflict(id, s)
	else:
		var rt5 := await _remote_text(re)
		if not rt5["ok"]:
			return
		var mine := _local_form(loc2)
		var theirs: String = rt5["text"]
		var lossy: bool = _caps.get("lossy", false)
		if hash_text(mine) == hash_text(theirs):
			_set_base(id, s, loc2, mine, hash_text(theirs), int(re.get("mtime", 0)), str(re.get("rev", "")))
			_clear_conflict(id, s)
			_log(I18n.t("= changed identically on both sides: %s") % loc2["title"])
			return
		if _emptied(theirs):
			_conflict(id, s, loc2, theirs)
			return
		var base := Store.read_text_checked(state_dir.path_join("base").path_join(id + ".md"))
		if re.get("_rr_same", false) and base["ok"]:
			# only the rendering of the unchanged remote changed (provider re-read, e.g. person names now known)
			var mw := SyncDiff3.merge_words(str(base["text"]), mine, norm(theirs))
			if mw["clean"] and await _rebase_push(id, loc2, s, re, theirs, mw["text"]):
				_clear_conflict(id, s)
				return
		if not lossy and not str(s.get("base_hash", "")).is_empty() and base["ok"]:
			var m := SyncDiff3.merge(str(base["text"]), mine, norm(theirs))
			if m["clean"] and await _apply_merge(id, loc2, s, m["text"]):
				_clear_conflict(id, s)
				_res["merged"] += 1
				_log(I18n.t("⇄ merged automatically: %s") % loc2["title"])
				return
			if m["clean"]:
				return
		_conflict(id, s, loc2, theirs)

## False (with a problem line) when the local note cannot be read or its file is empty: a note of ours always has its
## frontmatter, so an empty file was cut off. Such a text is never sent, merged or taken as the base.
func _readable(loc: Dictionary, tracked: bool) -> bool:
	var r := Store.read_text_checked(str(loc["path"]))
	if not r["ok"]:
		_problem({"error": I18n.t("The note file cannot be read. It is left alone on both sides.")}, str(loc["title"]))
		return false
	if str(r["text"]).strip_edges().is_empty():
		if tracked:
			_problem({"error": I18n.t("The note file is empty. It is left alone on both sides.")}, str(loc["title"]))
		return false
	loc["_raw"] = str(r["text"])
	return true


## A synced file that is suddenly empty in the target (it lost its frontmatter too) is no edit to take over silently: it
## becomes a conflict.
func _emptied(theirs: String) -> bool:
	return bool(_caps.get("frontmatter", false)) and theirs.strip_edges().is_empty()

# ================================================================ operations

func _push(id: String, loc: Dictionary, quiet: bool = false) -> bool:
	var form := _local_form(loc)
	var canon := _canon(loc)
	_before_remote(id)
	var st: Dictionary = _notes.get(id, {})
	var att_retry_push := false
	if _att != null and not (loc.get("_att_pending", []) as Array).is_empty():
		var up: Dictionary = await _att.upload(loc["_att_pending"], id, str(loc["title"]), str(loc["path"]))
		att_retry_push = bool(up.get("transient", false))
		loc.erase("_form")
		form = _local_form(loc)
	var rid := str(st.get("remote_id", ""))
	var path := str(st.get("remote_path", ""))
	if rid.is_empty():
		path = _unique(canon, id, "")
	elif _caps.get("rename", false) and str(st.get("canon", "")) != canon and not str(st.get("canon", "")).is_empty():
		var np := _unique(canon, id, path)
		var mv: Dictionary = await provider.move(rid, np)
		if mv.get("ok", false):
			_used.erase(path.to_lower())
			rid = str(mv.get("remote_id", rid))
			path = str(mv.get("path", np))
		else:
			_res["warnings"].append("%s: %s" % [loc["title"], mv.get("error", I18n.t("Moving failed"))])
			if mv.get("stop", false):
				return false                       # notesgap-fix: the note is not at its path now (the next run restores it)
	var meta := {"id": id, "title": loc["title"]}
	if rid.is_empty() and not _batched:
		# a provider that needs further requests after creating the page tells its id at once
		meta["on_id"] = func(new_id: String) -> void: _created(id, st, new_id, path, canon, str(loc["title"]))
	if _att != null:
		meta["att"] = loc.get("_att_map", {})
	var w: Dictionary = await provider.write(rid, path, form, meta)
	if not w.get("ok", false):
		_problem(w, str(loc["title"]))
		if _att != null:
			_att.drop_ephemeral()
		return false
	if _att != null:
		var remapped: Dictionary = w.get("att_remap", {})
		_att.remap(remapped, id)
		if _att.drop_ephemeral() > 0:
			att_retry_push = true
		for ref in w.get("att_inline", []):
			_att.forget_ref(str(ref))              # placed as a stand-in on purpose (table, list item): not retried
		for f in w.get("att_failed", []):
			if f is Dictionary:
				_att.write_failed(f, id, str(loc["title"]))
				att_retry_push = true              # e.g. an expiring external copy that could not be replaced yet
		if not remapped.is_empty() or att_retry_push:
			loc.erase("_form")
			form = _local_form(loc)
		if att_retry_push:
			st["att_push"] = true
		else:
			st.erase("att_push")
	st["remote_id"] = str(w.get("remote_id", rid))
	st["remote_path"] = str(w.get("path", path))
	st["canon"] = canon
	_notes[id] = st
	_used[str(st["remote_path"]).to_lower()] = true
	var rhash := hash_text(form)
	var rmtime := int(w.get("mtime", 0))
	var rev := str(w.get("rev", ""))
	if _caps.get("lossy", false):
		if rid.is_empty() and not _batched:
			_created(id, st, str(st["remote_id"]), str(st["remote_path"]), canon, str(loc["title"]))
		var rb: Dictionary = await provider.read(str(st["remote_id"]))
		if rb.get("ok", false):
			rhash = hash_text(str(rb.get("markdown", "")))
			rmtime = int(rb.get("mtime", 0))
			rev = str(rb.get("rev", ""))
	_set_base(id, st, loc, form, rhash, rmtime, rev)
	if not quiet:
		_res["pushed"] += 1
		_log("↑ %s" % loc["title"])
	return true


## A new remote note exists but is not finished yet (its fields, pictures, the reading back follow). When the run is cut off
## here, the next one finds the note by its id; without a base, differing texts become a conflict instead of a second note.
func _created(id: String, st: Dictionary, rid: String, path: String, canon: String, title: String) -> void:
	st["remote_id"] = rid
	st["remote_path"] = path
	st["canon"] = canon
	st["title"] = title
	st["base_hash"] = ""
	st["rbase_hash"] = ""
	_notes[id] = st
	_journal(id)


func _pull(id: String, loc: Dictionary, st: Dictionary, re: Dictionary, theirs: String) -> bool:
	_local_form(loc)
	var raw: String = loc["_raw"]
	var conv := await _att_local(theirs, id, str(loc["title"]), str(loc["path"]), str(re.get("path", st.get("remote_path", ""))), raw, st)
	if read_file(str(loc["path"])) != raw:
		_res["warnings"].append(I18n.t("%s was edited during the sync – it follows in the next run.") % loc["title"])
		return false
	var new_text := _to_local(conv, id, raw, {}, str(loc["title"]), false)
	if not FolderProvider.atomic_write(str(loc["path"]), new_text):
		_res["errors"].append(I18n.t("%s: local file is not writable.") % loc["title"])
		return false
	_refresh_local(loc, new_text)
	var form := _local_form(loc)
	st["canon"] = _canon(loc)
	_set_base(id, st, loc, form, hash_text(theirs), int(re.get("mtime", 0)), str(re.get("rev", "")))
	_res["pulled"] += 1
	_log("↓ %s" % loc["title"])
	if _caps.get("frontmatter", false) and hash_text(form) != hash_text(theirs):
		await _push(id, loc, true)          # write repaired frontmatter (dmc_id) back
	return true


## Create a local note from a remote one (new on the remote side, or restored).
func _adopt(id: String, re: Dictionary) -> bool:
	var rt := await _remote_text(re)
	if not rt["ok"]:
		return false
	var theirs: String = rt["text"]
	var folders: bool = _caps.get("folders", false)
	var rpath := str(re.get("path", ""))
	var defaults := layout.locate(rpath) if folders else {"campaign": "", "session": "", "scene": "", "type": "inbox"}
	# a wiki page of a world (dmc_world) is a general note: it never takes the campaign of the target
	if str(defaults["campaign"]).is_empty() and not default_campaign.is_empty() \
			and str((parse_note(theirs)["extra"] as Dictionary).get("dmc_world", "")).is_empty():
		defaults["campaign"] = default_campaign
	var fallback := str(re.get("title", ""))
	if fallback.is_empty():
		fallback = rpath.get_file().get_basename()
	var new_text := _to_local(theirs, id, "", defaults, fallback, bool(re.get("_fresh", false)))
	var n := parse_note(new_text, fallback)
	var dir := workspace.path_join("notes")
	if layout.data.has(n["campaign"]):
		dir = workspace.path_join("campaigns").path_join(n["campaign"]).path_join("notes")
	var folder := ""
	if _caps.get("note_folders", false):
		var rf: Variant = layout.folder_from_remote(n, rpath, folders)
		folder = str(rf) if rf != null else str(defaults.get("folder", ""))
		if not folder.is_empty():
			dir = dir.path_join(folder)
	var path := dir.path_join("%s-%s.md" % [Store.slugify(n["title"]), id.right(6)])
	var st := {"remote_id": re["remote_id"], "remote_path": rpath}
	if _att != null and SyncAttach.has_pictures(theirs):
		var conv := await _att_local(theirs, id, str(n["title"]), path, rpath, "", st)
		if conv != theirs:
			new_text = _to_local(conv, id, "", defaults, fallback, bool(re.get("_fresh", false)))
	if not FolderProvider.atomic_write(path, new_text):
		_res["errors"].append(I18n.t("%s: local file is not writable.") % n["title"])
		return false
	var loc := {"id": id, "path": path, "title": n["title"], "type": n["type"], "campaign": n["campaign"], "session": n["session"], "scene": n["scene"], "folder": folder}
	loc["_raw"] = new_text
	locals[id] = loc
	st["canon"] = _canon(loc)
	_notes[id] = st
	var form := _local_form(loc)
	_set_base(id, st, loc, form, hash_text(theirs), int(re.get("mtime", 0)), str(re.get("rev", "")))
	_res["adopted"] += 1
	_res["pulled"] += 1
	_res["new_notes"].append({"id": id, "type": str(n["type"]), "title": str(n["title"])})
	_log(I18n.t("↓ new: %s") % n["title"])
	if _caps.get("frontmatter", false) and hash_text(form) != hash_text(theirs):
		await _push(id, loc, true)          # write the assigned dmc_id back
	return true


func _apply_merge(id: String, loc: Dictionary, st: Dictionary, merged: String) -> bool:
	var raw: String = loc["_raw"]
	var conv := await _att_local(merged, id, str(loc["title"]), str(loc["path"]), str(st.get("remote_path", "")), raw, st)
	if read_file(str(loc["path"])) != raw:
		_res["warnings"].append(I18n.t("%s was edited during the sync – it follows in the next run.") % loc["title"])
		return false
	var new_text := _to_local(conv, id, raw, {}, str(loc["title"]), false)
	if not FolderProvider.atomic_write(str(loc["path"]), new_text):
		_res["errors"].append(I18n.t("%s: local file is not writable.") % loc["title"])
		return false
	_refresh_local(loc, new_text)
	return await _push(id, loc, true)


## The remote text `theirs` is the unchanged remote, only rendered anew; `merged` = the local edit applied to it.
## Re-baseline on `theirs` (so a failed push is simply repeated by the next run), then send the local edit.
func _rebase_push(id: String, loc: Dictionary, st: Dictionary, re: Dictionary, theirs: String, merged: String) -> bool:
	var raw: String = loc["_raw"]
	var conv := await _att_local(merged, id, str(loc["title"]), str(loc["path"]), str(re.get("path", st.get("remote_path", ""))), raw, st)
	if read_file(str(loc["path"])) != raw:
		_res["warnings"].append(I18n.t("%s was edited during the sync – it follows in the next run.") % loc["title"])
		return false
	var new_text := _to_local(conv, id, raw, {}, str(loc["title"]), false)
	if new_text != raw and not FolderProvider.atomic_write(str(loc["path"]), new_text):
		_res["errors"].append(I18n.t("%s: local file is not writable.") % loc["title"])
		return false
	_refresh_local(loc, new_text)
	_set_base(id, st, loc, norm(theirs), hash_text(theirs), int(re.get("mtime", 0)), str(re.get("rev", "")))
	st["l_hash"] = ""                          # the local file is NOT at the base: it carries the local edit
	if hash_text(_local_form(loc)) == hash_text(theirs):
		st["l_hash"] = st["base_hash"]
		_res["pulled"] += 1
		_log("↓ %s" % loc["title"])
		return true
	await _push(id, loc)
	return true


func _maybe_move(loc: Dictionary, st: Dictionary) -> void:
	var canon := _canon(loc)
	var old := str(st.get("canon", ""))
	if old == canon:
		return
	if _caps.get("rename", false) and not old.is_empty():
		var path := str(st.get("remote_path", ""))
		var np := _unique(canon, str(loc["id"]), path)
		_before_remote(str(loc["id"]))
		var mv: Dictionary = await provider.move(str(st.get("remote_id", "")), np)
		if not mv.get("ok", false):
			_res["warnings"].append("%s: %s" % [loc["title"], mv.get("error", I18n.t("Moving failed"))])
			return
		_used.erase(path.to_lower())
		st["remote_id"] = str(mv.get("remote_id", st.get("remote_id", "")))
		st["remote_path"] = str(mv.get("path", np))
		_used[str(st["remote_path"]).to_lower()] = true
		if old.get_base_dir() != canon.get_base_dir():
			_res["moved"] += 1
		_log(I18n.t("→ moved in the target: %s") % st["remote_path"])
	st["canon"] = canon


func _conflict(id: String, st: Dictionary, loc: Dictionary, theirs: String) -> void:
	FolderProvider.atomic_write(state_dir.path_join("conflicts").path_join(id + ".md"), theirs)
	if not st.has("conflict"):
		st["conflict"] = {"detected": Time.get_datetime_string_from_system(false, true), "title": loc["title"]}
		_log(I18n.t("⚠ Conflict: %s") % loc["title"])
	st["title"] = loc["title"]
	_res["conflicts"] += 1


func _clear_conflict(id: String, st: Dictionary) -> void:
	if st.has("conflict") or st.has("resolve"):
		st.erase("conflict")
		st.erase("resolve")
	var p := state_dir.path_join("conflicts").path_join(id + ".md")
	if FileAccess.file_exists(p):
		DirAccess.remove_absolute(p)


func _forget(id: String) -> void:
	_notes.erase(id)
	for sub in ["base", "conflicts"]:
		var p := state_dir.path_join(sub).path_join(id + ".md")
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)


## rev: the provider's revision of the remote note (ETag) when it is known to match `rhash` ("" = unknown).
func _set_base(id: String, st: Dictionary, loc: Dictionary, form: String, rhash: String, rmtime: int, rev: String = "") -> void:
	if rev.is_empty():
		st.erase("r_rev")
	else:
		st["r_rev"] = rev
	st["base_hash"] = hash_text(form)
	st["rbase_hash"] = rhash
	if provider.has_method("reread_token"):
		st["rr"] = str(provider.reread_token())   # this base is in the current form: no re-read for it
	st["r_hash"] = rhash
	st["r_mtime"] = rmtime
	st["r_checked"] = _now
	st["l_hash"] = st["base_hash"]
	st["l_mtime"] = FileAccess.get_modified_time(str(loc["path"]))
	st["l_checked"] = _now
	st["title"] = loc["title"]
	if bool(loc.get("_imgs", false)) or SyncAttach.has_pictures(form):
		st["imgs"] = true
	else:
		st.erase("imgs")
	_write_base(id, form)


## A base that does not fit the state would merge wrongly: without one, both changed sides become a conflict.
func _write_base(id: String, form: String) -> void:
	var p := state_dir.path_join("base").path_join(id + ".md")
	if not FolderProvider.atomic_write(p, form):
		DirAccess.remove_absolute(p)

# ================================================================ note folders

func _canon(loc: Dictionary) -> String:
	return layout.canonical_path(loc, _caps.get("folders", false), _caps.get("note_folders", false))


## Notes root of a campaign inside the workspace ("" = global notes).
func _root_of(campaign_id: String) -> String:
	if campaign_id.is_empty():
		return workspace.path_join("notes")
	return workspace.path_join("campaigns").path_join(campaign_id).path_join("notes")


## Adopt the remote location of a tracked note: remember its path and, when the note was moved to
## another folder on the remote side (and not locally), move the local file into that folder.
func _follow_remote(loc: Dictionary, st: Dictionary, re: Dictionary) -> void:
	var rp := str(re.get("path", ""))
	if rp.is_empty():
		return
	st["remote_path"] = rp
	if not _caps.get("note_folders", false):
		return
	var old_canon := str(st.get("canon", ""))
	if old_canon.is_empty():
		return
	if _canon(loc).get_base_dir() != old_canon.get_base_dir():
		return                                   # moved (or renamed, also only in case) locally: the remote note follows
	var rf: Variant = layout.folder_from_remote(loc, rp, _caps.get("folders", false))
	if rf == null or str(rf) == str(loc.get("folder", "")):
		return
	if str(rf).to_lower() == str(loc.get("folder", "")).to_lower():
		# the folder was renamed only in its case in the target ("goblins" -> "Goblins"): rename the local folder
		if _rename_local_case(loc, str(rf)):
			st["canon"] = _canon(loc)
			_res["moved"] += 1
			_log(I18n.t("→ folder renamed locally: “%s”") % str(rf))
		return
	if _move_local(loc, str(rf)):
		st["canon"] = _canon(loc)
		_res["moved"] += 1
		_log(I18n.t("→ moved locally into folder “%s”: %s") % [str(rf) if not str(rf).is_empty() else "/", loc["title"]])


## Move the local file of `loc` into `folder` of its notes root. Updates loc.path / loc.folder.
func _move_local(loc: Dictionary, folder: String) -> bool:
	var cur_dir := str(loc["path"]).get_base_dir()
	var cur_folder := str(loc.get("folder", ""))
	var root := cur_dir
	if not cur_folder.is_empty():
		if not cur_dir.to_lower().ends_with("/" + cur_folder.to_lower()):
			return false                         # the snapshot does not match the disk any more
		root = cur_dir.substr(0, cur_dir.length() - cur_folder.length() - 1)
	var dir := root if folder.is_empty() else root.path_join(folder)
	var target := dir.path_join(str(loc["path"]).get_file())
	if FileAccess.file_exists(target):
		_res["warnings"].append(I18n.t("%s: cannot move into folder “%s” — a file with that name already exists there.") % [loc["title"], folder])
		return false
	Store.ensure_dir(dir)
	if DirAccess.rename_absolute(str(loc["path"]), target) != OK:
		_res["warnings"].append(I18n.t("%s: could not be moved into folder “%s”.") % [loc["title"], folder])
		return false
	# syncimg: relative picture links start from the note's folder — keep them pointing at the same files
	var text := read_file(target)
	if text.contains("!["):
		var fixed := SyncAttach.NotesScript.rewrite_links(text, cur_dir, dir)
		if fixed != text and FolderProvider.atomic_write(target, fixed):
			loc.erase("_form")
			loc["_raw"] = fixed
	loc["path"] = target
	loc["folder"] = folder
	return true


## Case-only rename of the local folder of `loc` to `folder` (two steps through a temporary name, see
## FolderProvider.rename_dir_case). All local notes inside that folder follow (paths, folders, sync canon).
func _rename_local_case(loc: Dictionary, folder: String) -> bool:
	var cur_dir := str(loc["path"]).get_base_dir()
	var cur_folder := str(loc.get("folder", ""))
	if cur_folder.is_empty() or not cur_dir.to_lower().ends_with("/" + cur_folder.to_lower()):
		return false
	var root := cur_dir.substr(0, cur_dir.length() - cur_folder.length() - 1)
	# only the folder segments of this note that differ; deeper folders of other notes keep their names
	var err := FolderProvider.rename_dir_case(root, cur_folder, folder)
	if not err.is_empty():
		_res["warnings"].append("%s: %s" % [loc["title"], err])
		return false
	var old_prefix := root.path_join(cur_folder)
	var new_prefix := root.path_join(folder)
	for id: String in locals:
		var other: Dictionary = locals[id]
		var p := str(other.get("path", ""))
		if not p.begins_with(old_prefix + "/"):
			continue
		var was_canon := _canon(other)
		other["path"] = new_prefix + p.substr(old_prefix.length())
		var of := str(other.get("folder", ""))
		other["folder"] = folder + of.substr(cur_folder.length()) if of.begins_with(cur_folder) else of
		if _notes.has(id) and str(_notes[id].get("canon", "")) == was_canon and not is_same(other, loc):
			_notes[id]["canon"] = _canon(other)
	return true


## All folders (relative, nested) below a local notes root.
static func local_folders(root: String) -> PackedStringArray:
	var out := PackedStringArray()
	var stack: Array[String] = [""]
	while not stack.is_empty():
		var rel: String = stack.pop_back()
		var dir := root if rel.is_empty() else root.path_join(rel)
		for d in DirAccess.get_directories_at(dir):
			if d.begins_with(".") or (rel.is_empty() and d == SyncAttach.NotesScript.ATTACH_DIR):
				continue                         # the attachments/ folder of a notes root is no note folder
			var r := d if rel.is_empty() else rel + "/" + d
			out.append(r)
			stack.append(r)
	return out


## True when the provider itself removed the remote directory of this folder during this run
## (it became empty because its last note was moved away or deleted).
func _pruned_by_us(cid: String, folder: String) -> bool:
	var pruned: Variant = provider.get("pruned")
	if not (pruned is Dictionary):
		return false
	for base in layout.folder_bases(cid):
		if (pruned as Dictionary).has(base.path_join(folder).to_lower()):
			return true
	return false


## Mirror EMPTY note folders in both directions (folders with notes travel with their notes).
## Only empty directories are ever created or removed here.
func _mirror_folders() -> void:
	if folder_scopes.is_empty() or not _caps.get("note_folders", false) or not provider.has_method("list_dirs"):
		return
	var listing: Dictionary = await provider.list_dirs()
	if not listing.get("ok", false):
		return
	var remote_empty: Dictionary = listing.get("empty", {})
	# key "<cid>|<folder lower>" -> {cid, folder, local: bool, remote: Array of remote dirs}
	var items := {}
	for cid: String in folder_scopes:
		if layout.folder_bases(cid).is_empty():
			continue
		for f in local_folders(_root_of(cid)):
			items["%s|%s" % [cid, f.to_lower()]] = {"cid": cid, "folder": f, "local": true, "remote": []}
	for d in listing.get("dirs", []):
		var where := layout.locate_dir(str(d))
		if not where["ok"] or not folder_scopes.has(str(where["campaign"])):
			continue
		var key := "%s|%s" % [where["campaign"], str(where["folder"]).to_lower()]
		if not items.has(key):
			items[key] = {"cid": str(where["campaign"]), "folder": str(where["folder"]), "local": false, "remote": []}
		(items[key]["remote"] as Array).append(str(d))
	var keys: Array = items.keys()
	keys.sort_custom(func(a: String, b: String) -> bool: return a.count("/") > b.count("/"))     # deepest first
	for key: String in keys:
		var it: Dictionary = items[key]
		var cid := str(it["cid"])
		var folder := str(it["folder"])
		var ldir := _root_of(cid).path_join(folder)
		var rdirs: Array = it["remote"]
		var known := _folders.has(key)
		if it["local"] and not rdirs.is_empty():
			_folders[key] = 1
		elif it["local"]:
			if not FolderProvider.tree_is_empty(ldir):
				_folders.erase(key)              # its notes are synced (or out of scope) on their own
			elif known and _pruned_by_us(cid, folder):
				await provider.make_dir(layout.folder_bases(cid)[0].path_join(folder))
			elif known:
				if FolderProvider.remove_empty_tree(ldir):
					_log(I18n.t("✕ empty folder removed locally (deleted in the target): %s") % folder)
				_folders.erase(key)
			else:
				var mk: Dictionary = await provider.make_dir(layout.folder_bases(cid)[0].path_join(folder))
				if mk.get("ok", false):
					_folders[key] = 1
					_log(I18n.t("+ folder created in the target: %s") % folder)
		else:
			var all_empty := true
			for rd: String in rdirs:
				if not remote_empty.has(rd):
					all_empty = false
			if not all_empty:
				_folders.erase(key)              # holds files that are not ours to mirror
			elif known:
				for rd: String in rdirs:
					await provider.remove_dir(rd)
				_folders.erase(key)
				_log(I18n.t("✕ empty folder removed in the target (deleted locally): %s") % folder)
			else:
				Store.ensure_dir(ldir)
				_folders[key] = 1
				_log(I18n.t("+ folder created locally: %s") % folder)
	for key: String in _folders.keys():
		if not items.has(key) and folder_scopes.has(key.get_slice("|", 0)):
			_folders.erase(key)

# ================================================================ text access

## Remote form of the local note; caches "_raw" (file text) and "_form" in the entry.
func _local_form(loc: Dictionary) -> String:
	if loc.has("_form"):
		return loc["_form"]
	var r := Store.read_text_checked(str(loc["path"]))
	var raw := str(r["text"]) if r["ok"] else str(loc.get("_raw", ""))       # _readable() has read it before
	loc["_raw"] = raw
	var form := remote_form(links_out(raw, wiki_links), _caps.get("frontmatter", false), str(loc.get("title", "")))
	if _att != null and SyncAttach.has_pictures(form):
		var conv := _att.to_remote(form, str(loc["path"]), _canon(loc).get_base_dir(), str(loc.get("id", "")))
		form = conv["text"]
		loc["_att_pending"] = conv["pending"]
		loc["_att_map"] = conv["map"]
		loc["_imgs"] = true
	loc["_form"] = form
	return loc["_form"]


## True when the note shows local pictures that are not in the target yet and have no lasting problem (too large …).
func _att_unsent(loc: Dictionary) -> bool:
	_local_form(loc)
	for p: Dictionary in loc.get("_att_pending", []):
		if not _att.blocked(str(p["key"])):
			return true                            # no lasting problem, or its cause changed (smaller file, higher limit)
	return false


## syncimg-fix MIGRATION (first run with pictures for a target synced before wave 9, or a migration that could not
## finish): a text-only version copied the target's picture links into the local note as they were (vault paths relative
## to the remote note, Joplin ":/<id>" / <img> tags, pre-signed Notion links that expire). Those links show nothing in the
## app. The remote note is read once, its pictures are fetched (to_local) and the local links re-pointed to the local
## files; nothing else in the note changes. When the note was at its base, the base follows (no push / conflict).
func _migrate_pictures(id: String, loc: Dictionary, st: Dictionary, re: Dictionary) -> void:
	var path := str(loc["path"])
	var raw := read_file(path)
	var remote_path := str(re.get("path", st.get("remote_path", "")))
	var rdir := remote_path.get_base_dir()
	if not SyncAttach.has_pictures(raw) or _att.foreign_refs(raw, path, rdir).is_empty():
		st.erase("att_migrate")
		return
	var was_base := hash_text(_local_form(loc)) == str(st.get("base_hash", ""))
	var rt := await _remote_text(re)
	if not rt["ok"]:
		st["att_migrate"] = true
		return
	var mt := int(re.get("mtime", 0))
	if mt > 0 and mt == int(st.get("r_mtime", -1)) and int(st.get("r_checked", 0)) - mt > 2 + int(_caps.get("mtime_granularity", 1)):
		# the remote was not edited since its last read: its text differs from the base only by the new picture
		# references (e.g. Notion's signed links now read as stable notion-file refs) — that is no remote change
		st["rbase_hash"] = hash_text(str(rt["text"]))
		st["r_hash"] = st["rbase_hash"]
	var got: Dictionary = await _att.to_local(str(rt["text"]), id, str(loc["title"]), path, remote_path, raw)
	if got.get("retry", false):
		st["att_migrate"] = true                   # a picture could not be fetched for a moment: next run again
	else:
		st.erase("att_migrate")
	var fixed := _att.relink(raw, id, path, rdir)
	if fixed == raw or read_file(path) != raw:
		return
	if not FolderProvider.atomic_write(path, fixed):
		return
	_refresh_local(loc, fixed)
	var form := _local_form(loc)
	if was_base:
		if hash_text(form) == hash_text(str(rt["text"])):
			_set_base(id, st, loc, form, hash_text(str(rt["text"])), int(re.get("mtime", 0)), str(re.get("rev", "")))
		else:
			# only the local side is re-based; a real remote change is still found by the remote hash
			st["base_hash"] = hash_text(form)
			st["l_hash"] = st["base_hash"]
			st["l_mtime"] = FileAccess.get_modified_time(path)
			st["l_checked"] = _now
			st["imgs"] = true
			_write_base(id, form)
	_log(I18n.t("✓ picture links repaired: %s") % loc["title"])


## Remote form `theirs` with the target's picture references turned into local links (pictures fetched as needed).
func _att_local(theirs: String, id: String, title: String, local_path: String, remote_path: String, old_raw: String, st: Dictionary) -> String:
	if _att == null or not SyncAttach.has_pictures(theirs):
		return theirs
	var r: Dictionary = await _att.to_local(theirs, id, title, local_path, remote_path, old_raw)
	if r.get("retry", false):
		st["att_retry"] = true
	else:
		st.erase("att_retry")
	return str(r["text"])


func _refresh_local(loc: Dictionary, new_text: String) -> void:
	var n := parse_note(new_text, str(loc.get("title", "")))
	for k in ["title", "type", "campaign", "session", "scene"]:
		loc[k] = n[k]
	loc["_raw"] = new_text
	loc.erase("_form")


func _local_hash(loc: Dictionary, st: Dictionary) -> String:
	var mtime := int(FileAccess.get_modified_time(str(loc["path"])))
	# a note with pictures: its form also depends on the picture index / the picture files (cheap: stat per picture)
	var pictures := _att != null and (bool(st.get("imgs", false)) or _att.first_run)
	if not pictures and not loc.has("_form") and mtime == int(st.get("l_mtime", -1)) and int(st.get("l_checked", 0)) - mtime > 2 and not str(st.get("l_hash", "")).is_empty():
		return str(st["l_hash"])
	var h := hash_text(_local_form(loc))
	st["l_hash"] = h
	st["l_mtime"] = mtime
	st["l_checked"] = _now
	return h


## -> {ok, text}
func _remote_text(re: Dictionary) -> Dictionary:
	if re.has("_text"):
		return {"ok": true, "text": re["_text"]}
	var r: Dictionary = await provider.read(str(re["remote_id"]))
	if not r.get("ok", false):
		_problem(r, str(re.get("title", re.get("path", ""))))
		return {"ok": false, "text": ""}
	re["_text"] = str(r.get("markdown", ""))
	if int(r.get("mtime", 0)) > 0 and int(re.get("mtime", 0)) == 0:
		re["mtime"] = int(r["mtime"])
	return {"ok": true, "text": re["_text"]}


## -> {ok, hash}; skips reading when the remote mtime proves the note is unchanged.
## Optional provider hooks reread_token() / reread_base(base): a page is read again once per token when its base
## copy shows something the provider can now do better (Notion: "@user" after the user capability was granted).
func _remote_hash(re: Dictionary, st: Dictionary, id: String = "") -> Dictionary:
	var rev := str(re.get("rev", ""))
	if not id.is_empty() and not re.has("_text") and provider.has_method("reread_token"):
		var tok := str(provider.reread_token())
		if str(st.get("rr", "")) != tok:
			var bp := state_dir.path_join("base").path_join(id + ".md")
			var base := Store.read_text_checked(bp)
			if base["ok"] and bool(provider.reread_base(str(base["text"]), str(st.get("rr", "")))):
				# remote not edited since its last read (its edit time is older than that read): the fresh text can
				# only differ by its rendering, so a local edit is merged word by word instead of a conflict (_sync_one)
				var mt := int(re.get("mtime", 0))
				re["_rr_same"] = mt > 0 and mt == int(st.get("r_mtime", -1)) \
					and int(st.get("r_checked", 0)) - mt > 2 + int(_caps.get("mtime_granularity", 1))
				var forced := await _remote_text(re)
				if not forced["ok"]:
					return {"ok": false, "hash": ""}
			st["rr"] = str(provider.reread_token())
	if not re.has("_text") and not rev.is_empty() and rev == str(st.get("r_rev", "")) and not str(st.get("r_hash", "")).is_empty():
		return {"ok": true, "hash": str(st["r_hash"])}          # same ETag: unchanged
	var mtime := int(re.get("mtime", 0))
	var slack := 2 + int(_caps.get("mtime_granularity", 1))
	if not re.has("_text") and mtime > 0 and mtime == int(st.get("r_mtime", -1)) and int(st.get("r_checked", 0)) - mtime > slack and not str(st.get("r_hash", "")).is_empty():
		return {"ok": true, "hash": str(st["r_hash"])}
	var rt := await _remote_text(re)
	if not rt["ok"]:
		return {"ok": false, "hash": ""}
	var h := hash_text(rt["text"])
	st["r_hash"] = h
	if not rev.is_empty():
		st["r_rev"] = rev
	st["r_mtime"] = int(re.get("mtime", 0))
	st["r_checked"] = _now
	return {"ok": true, "hash": h}


## Convert a remote-form text into the local file text for note `id`.
func _to_local(theirs: String, id: String, old_raw: String, defaults: Dictionary, fallback_title: String, fresh: bool) -> String:
	var t := _to_local_text(theirs, id, old_raw, defaults, fallback_title, fresh)
	var world := ""
	if not old_raw.is_empty():
		var wm := RegEx.create_from_string("(?m)^dmc_world:\\s*\"?([^\"\\n]+?)\"?\\s*$").search(str(_split_front(old_raw)[0]))
		world = wm.get_string(1) if wm != null else ""
	return links_in(t, wiki_links, world)


func _to_local_text(theirs: String, id: String, old_raw: String, defaults: Dictionary, fallback_title: String, fresh: bool) -> String:
	var t := norm(theirs)
	if _caps.get("frontmatter", false):
		var n := parse_note(t, fallback_title)
		if not n["has_meta"]:
			# no frontmatter on the remote side: keep ours (or build one for a new note)
			if not old_raw.is_empty():
				var m := parse_note(old_raw, fallback_title)
				m["id"] = id
				m["body"] = t
				return compose_note(m)
			n["id"] = id
			n["title"] = fallback_title
			n["type"] = str(defaults.get("type", "inbox"))
			for k in ["campaign", "session", "scene"]:
				n[k] = str(defaults.get(k, ""))
			return compose_note(n)
		if n["id"] == id and not fresh:
			return t
		n["id"] = id
		if old_raw.is_empty():
			if not n["has_type"]:
				n["type"] = str(defaults.get("type", "inbox"))
			if str(n["campaign"]).is_empty():
				for k in ["campaign", "session", "scene"]:
					n[k] = str(defaults.get(k, ""))
		return compose_note(n)
	var sp := SyncProvider.split_title(t)
	var note: Dictionary
	if not old_raw.is_empty():
		note = parse_note(old_raw, fallback_title)
	else:
		note = {"title": fallback_title, "type": str(defaults.get("type", "inbox")), "campaign": str(defaults.get("campaign", "")),
			"session": str(defaults.get("session", "")), "scene": str(defaults.get("scene", "")), "tags": [], "player_visible": false, "extra": {}}
	note["id"] = id
	if not str(sp["title"]).is_empty():
		note["title"] = sp["title"]
	note["body"] = sp["body"]
	return compose_note(note)

# ================================================================ form version (one-time repair)

func _migrate_forms() -> void:
	if not provider.has_method("form_version"):
		return
	var ver := int(provider.form_version())
	if ver == _form:
		return
	_form = ver
	if _notes.is_empty():
		return
	var stamp := Time.get_date_string_from_system()
	for id: String in _notes.keys():
		var st: Dictionary = _notes[id]
		var base := Store.read_text_checked(state_dir.path_join("base").path_join(id + ".md"))
		if base["ok"] and not str(st.get("base_hash", "")).is_empty():
			var nb: String = provider.repair_form(str(base["text"]))
			_write_base(id, nb)
			st["base_hash"] = hash_text(nb)
			st["rbase_hash"] = hash_text(nb)          # the remote, read with the new converter
			st["r_hash"] = ""
			st["r_mtime"] = -1
			st["l_hash"] = ""
		var loc: Variant = locals.get(id)
		if not (loc is Dictionary):
			continue
		var raw := read_file(str(loc["path"]))
		if raw.strip_edges().is_empty():
			continue                                  # gone, not readable or cut off: never written back
		var n := parse_note(raw, str(loc.get("title", "")))
		var r: Dictionary = provider.repair_note(str(n["title"]), str(n["body"]))
		if not r.get("changed", false):
			continue
		if backup_copy(workspace, str(loc["path"]), raw, stamp).is_empty():
			_res["warnings"].append(I18n.t("%s: no backup copy could be written – formatting left as it is.") % loc["title"])
			continue
		var title_changed := str(r["title"]) != str(n["title"])
		n["title"] = str(r["title"])
		n["body"] = str(r["body"]) + "\n"
		var text := compose_note(n)
		if not FolderProvider.atomic_write(str(loc["path"]), text):
			continue
		_refresh_local(loc, text)
		if title_changed:
			st["base_hash"] = ""                      # the title must reach the target
		_res["repaired"] += 1
		_log(I18n.t("✓ formatting repaired (backup in notes/.backup): %s") % n["title"])


## Copy `raw` (the old text of the note file at `path`) to <workspace>/notes/.backup/<stamp>/<file>.
## Returns the backup path ("" when it could not be written). Hidden folder: never scanned as notes.
static func backup_copy(ws: String, path: String, raw: String, stamp: String = "") -> String:
	if stamp.is_empty():
		stamp = Time.get_date_string_from_system()
	var dir := ws.path_join("notes").path_join(".backup").path_join(stamp)
	var dest := dir.path_join(path.get_file())
	var k := 2
	while FileAccess.file_exists(dest):
		dest = dir.path_join("%s (%d).md" % [path.get_file().get_basename(), k])
		k += 1
	return dest if FolderProvider.atomic_write(dest, raw) else ""

# ================================================================ misc

func _unique(canon: String, id: String, current: String) -> String:
	if canon.to_lower() == current.to_lower() or not _used.has(canon.to_lower()):
		return canon
	var base := canon.get_basename()
	var cand := "%s (%s).md" % [base, id.right(4)]
	var n := 2
	while _used.has(cand.to_lower()) and cand.to_lower() != current.to_lower():
		cand = "%s (%s %d).md" % [base, id.right(4), n]
		n += 1
	return cand


func _problem(r: Dictionary, label: String) -> void:
	var msg := "%s: %s" % [label, r.get("error", I18n.t("Error"))]
	if r.get("skip", false):
		_res["warnings"].append(msg)
	else:
		_res["errors"].append(msg)
	_log("! " + msg)


func _log(line: String) -> void:
	_res["log"].append(line)


func _trash_local(path: String) -> void:
	var dest := workspace.path_join("notes").path_join(LOCAL_TRASH).path_join("%d-%s" % [_now, path.get_file()])
	Store.ensure_dir(dest.get_base_dir())
	if DirAccess.rename_absolute(path, dest) != OK:
		DirAccess.remove_absolute(path)


## Soft-deleted notes are kept for 30 days in <workspace>/notes/.trash/.
func _purge_local_trash() -> void:
	var dir := workspace.path_join("notes").path_join(LOCAL_TRASH)
	if not DirAccess.dir_exists_absolute(dir):
		return
	for fn in DirAccess.get_files_at(dir):
		var stamp := fn.get_slice("-", 0)
		if stamp.is_valid_int() and _now - stamp.to_int() > TRASH_DAYS * 86400:
			DirAccess.remove_absolute(dir.path_join(fn))


## The stored state of a target: state.json with the journal of a run that was cut off put on top of it.
## -> {version, notes, folders, form} (notes / folders always dictionaries)
static func read_state(dir: String) -> Dictionary:
	var data: Variant = Store.read_json(dir.path_join("state.json"), {})
	var out: Dictionary = data if data is Dictionary else {}
	for k: String in ["notes", "folders"]:
		if not (out.get(k) is Dictionary):
			out[k] = {}
	var notes: Dictionary = out["notes"]
	for line in read_file(dir.path_join(JOURNAL)).split("\n", false):
		var j := JSON.new()
		if j.parse(line) != OK or not (j.data is Dictionary):
			continue                             # the last line of a crash
		var id := str(j.data.get("id", ""))
		if j.data.get("e") is Dictionary:
			notes[id] = j.data["e"]
		else:
			notes.erase(id)
	for id: String in notes.keys():
		if not (notes[id] is Dictionary):
			notes.erase(id)
	return out


## Writes state.json; the journal is part of it then.
static func write_state(dir: String, data: Dictionary) -> bool:
	if not Store.write_json(dir.path_join("state.json"), data):
		return false
	var p := dir.path_join(JOURNAL)
	if FileAccess.file_exists(p):
		DirAccess.remove_absolute(p)
	return true


## False when the state exists but cannot be opened: without it every note would count as new.
func _load_state() -> bool:
	for f: String in ["state.json", JOURNAL]:
		var r := Store.read_text_checked(state_dir.path_join(f))
		if not r["ok"] and int(r["error"]) != ERR_FILE_NOT_FOUND:
			return false
	var data := read_state(state_dir)
	_notes = data["notes"]
	_folders = data["folders"]
	_form = int(data.get("form", 0))
	return true


func _save_state() -> void:
	write_state(state_dir, {"version": 2, "notes": _notes, "folders": _folders, "form": _form})


## Remember the entry of one note right away (its base file is written before).
func _journal(id: String) -> void:
	var e: Variant = _notes.get(id)
	if _att != null and e is Dictionary and bool((e as Dictionary).get("imgs", false)):
		_att.save_index()                        # the picture references in the note's base come from it
	var p := state_dir.path_join(JOURNAL)
	var fa := FileAccess.open(p, FileAccess.READ_WRITE if FileAccess.file_exists(p) else FileAccess.WRITE)
	if fa == null:
		push_warning("SyncEngine: cannot write %s (%s)" % [p, error_string(FileAccess.get_open_error())])
		return
	fa.seek_end()
	fa.store_line(JSON.stringify({"id": id, "e": e}))
	fa.close()
