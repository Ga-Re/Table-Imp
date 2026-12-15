class_name SyncLayout
extends RefCounted
## Human-readable folder layout on the remote side of a sync target, derived from a snapshot of
## Campaigns (so it can be used on a worker thread):
##
##   Inbox/<Titel>.md                                         global inbox (captured on mobile)
##   Notes/<Titel>.md                                       global notes
##   <Kampagne>/Inbox/<Titel>.md                              campaign inbox
##   <Kampagne>/Notes|NSCs|Orte|Handouts|Journal/<Titel>.md
##   <Kampagne>/Sessions/S03 - <Titel>/<Titel>.md             session notes
##   <Kampagne>/Sessions/S03 - <Titel>/Scenes/02 - <Szene>/<Titel>.md
##
## NOTE FOLDERS (Notes.list_folders): the user's own folder of a note ("NPCs/Villains") is mirrored as
## sub-folders BELOW the layout directory of the note:
##   Notes/<folder>/<Titel>.md        <Kampagne>/NPCs/<folder>/<Titel>.md
##   <Kampagne>/Sessions/S03 - <Titel>/<folder>/<Titel>.md
## Providers without the layout but with nestable containers (Joplin notebooks, a Notion "Folder"
## property, Apple Notes folders) use "<folder>/<Titel>.md".
##
## data: {campaign_id: {name, sessions: {session_id: {number, title, scenes: {scene_id: {order, title}}}}}}

const INBOX := "Inbox"
const NOTES := "Notes"
const SESSIONS := "Sessions"
const SCENES := "Scenes"
const TYPE_FOLDERS := {"npc": "NPCs", "location": "Locations", "handout": "Handouts", "journal": "Journal"}
const FOLDER_TYPES := {"nscs": "npc", "npcs": "npc", "orte": "location", "locations": "location", "handouts": "handout", "tagebuch": "journal", "journal": "journal"}

var data: Dictionary = {}


func _init(snapshot: Dictionary = {}) -> void:
	data = snapshot


## File-system safe, readable name (keeps umlauts and spaces).
static func clean(name: String) -> String:
	var s := Store.safe_filename(name.replace("\n", " ").replace("\t", " "))
	while s.begins_with("."):
		s = s.substr(1)
	s = s.strip_edges()
	while s.ends_with("."):
		s = s.substr(0, s.length() - 1).strip_edges()
	if s.length() > 80:
		s = s.substr(0, 80).strip_edges()
	return s if not s.is_empty() else "Untitled"


static func session_folder(number: int, title: String) -> String:
	return "S%02d - %s" % [number, clean(title)]


static func scene_folder(order: int, title: String) -> String:
	return "%02d - %s" % [order + 1, clean(title)]


## Same normalisation as Notes.clean_folder (kept here so worker threads never call an autoload).
static func clean_folder(folder: String) -> String:
	var parts := PackedStringArray()
	for part in folder.replace("\\", "/").split("/", false):
		var p := part.strip_edges()
		if p.is_empty():
			continue
		var s := Store.safe_filename(p)
		if s.is_empty() or s == "." or s == ".." or s.begins_with("."):
			continue
		parts.append(s)
	return "/".join(parts)


## Layout directory of a note entry {type, campaign, session, scene} WITHOUT its own note folder.
func base_dir(n: Dictionary) -> String:
	var type := str(n.get("type", "note"))
	var c: Dictionary = data.get(str(n.get("campaign", "")), {})
	if c.is_empty():
		return INBOX if type == "inbox" else NOTES
	var base := clean(str(c.get("name", "")))
	if type == "inbox":
		return base.path_join(INBOX)
	var sessions: Dictionary = c.get("sessions", {})
	var sid := str(n.get("session", ""))
	var scid := str(n.get("scene", ""))
	if not sessions.has(sid) and not scid.is_empty():
		for other in sessions:
			if (sessions[other].get("scenes", {}) as Dictionary).has(scid):
				sid = other
				break
	if sessions.has(sid):
		var s: Dictionary = sessions[sid]
		var p := base.path_join(SESSIONS).path_join(session_folder(int(s.get("number", 0)), str(s.get("title", ""))))
		var scenes: Dictionary = s.get("scenes", {})
		if scenes.has(scid):
			var sc: Dictionary = scenes[scid]
			p = p.path_join(SCENES).path_join(scene_folder(int(sc.get("order", 0)), str(sc.get("title", ""))))
		return p
	return base.path_join(str(TYPE_FOLDERS.get(type, NOTES)))


## Canonical relative path for a note entry {title, type, campaign, session, scene, folder}.
## `folders` false (Notion, Joplin, Apple Notes): no layout directories.
## `note_folders` false: the note's own folder is left out ("<Titel>.md" when both are false).
func canonical_path(n: Dictionary, folders: bool = true, note_folders: bool = true) -> String:
	var path := clean(str(n.get("title", ""))) + ".md"
	if note_folders:
		var sub := clean_folder(str(n.get("folder", "")))
		if not sub.is_empty():
			path = sub.path_join(path)
	if folders:
		path = base_dir(n).path_join(path)
	return path


## The note folder a remote path means for note `n`: the directories between the note's layout
## directory and the file. null when the file lies outside the layout directory of the note (then
## the remote location says nothing about the folder).
func folder_from_remote(n: Dictionary, remote_path: String, folders: bool = true) -> Variant:
	var dir := remote_path.replace("\\", "/").get_base_dir()
	if not folders:
		return clean_folder(dir)
	var base := base_dir(n)
	if dir.to_lower() == base.to_lower():
		return ""
	if not dir.to_lower().begins_with(base.to_lower() + "/"):
		return null
	var rest := dir.substr(base.length() + 1)
	# a session note moved into "Scenes/<scene>/" is a scene assignment, not a folder
	var in_session := base.get_base_dir().get_file().to_lower() == SESSIONS.to_lower()
	if in_session and (rest.to_lower() == SCENES.to_lower() or rest.to_lower().begins_with(SCENES.to_lower() + "/")):
		return null
	return clean_folder(rest)


## Remote directories that can hold note folders of a notes root ("" = global notes). The first
## one is where empty folders are created.
func folder_bases(campaign_id: String) -> PackedStringArray:
	if campaign_id.is_empty():
		return PackedStringArray([NOTES, INBOX])
	if not data.has(campaign_id):
		return PackedStringArray()
	var base := clean(str(data[campaign_id].get("name", "")))
	var out := PackedStringArray([base.path_join(NOTES), base.path_join(INBOX)])
	for t in TYPE_FOLDERS:
		out.append(base.path_join(str(TYPE_FOLDERS[t])))
	return out


## Which note folder does the remote DIRECTORY `dir` stand for? -> {ok, campaign, folder}
## (ok false: not below one of folder_bases(), e.g. session folders or the layout directories).
func locate_dir(dir: String) -> Dictionary:
	var d := dir.replace("\\", "/").trim_suffix("/")
	var scopes: Array = [""]
	scopes.append_array(data.keys())
	for cid: String in scopes:
		for base in folder_bases(cid):
			if d.to_lower().begins_with(base.to_lower() + "/"):
				var f := clean_folder(d.substr(base.length() + 1))
				if not f.is_empty():
					return {"ok": true, "campaign": cid, "folder": f}
	return {"ok": false, "campaign": "", "folder": ""}


## Reverse mapping for remote files without dmc_id: where does a file at `path` belong?
## -> {campaign, session, scene, type, folder}
func locate(path: String) -> Dictionary:
	var out := {"campaign": "", "session": "", "scene": "", "type": "inbox", "folder": ""}
	var segs := path.replace("\\", "/").split("/", false)
	if segs.size() < 2:
		return out
	var first := segs[0].to_lower()
	var cid := ""
	for id in data:
		if clean(str(data[id].get("name", ""))).to_lower() == first:
			cid = id
			break
	if cid.is_empty():
		var known := first == INBOX.to_lower()
		if first == NOTES.to_lower():
			out["type"] = "note"
			known = true
		elif FOLDER_TYPES.has(first):
			out["type"] = FOLDER_TYPES[first]
			known = true
		out["folder"] = _folder_segs(segs, 1 if known else 0)
		return out
	out["campaign"] = cid
	if segs.size() < 3:
		out["type"] = "note"
		return out
	var second := segs[1].to_lower()
	if second == INBOX.to_lower():
		out["folder"] = _folder_segs(segs, 2)
		return out
	out["type"] = str(FOLDER_TYPES.get(second, "note"))
	if second != SESSIONS.to_lower():
		out["folder"] = _folder_segs(segs, 2 if (second == NOTES.to_lower() or FOLDER_TYPES.has(second)) else 1)
		return out
	if segs.size() < 4:
		return out
	var sessions: Dictionary = data[cid].get("sessions", {})
	var sid := _match_folder(sessions, segs[2], true)
	if sid.is_empty():
		return out
	out["session"] = sid
	if segs.size() >= 6 and segs[3].to_lower() == SCENES.to_lower():
		out["scene"] = _match_folder(sessions[sid].get("scenes", {}), segs[4], false)
		if not str(out["scene"]).is_empty():
			out["folder"] = _folder_segs(segs, 5)
			return out
	out["folder"] = _folder_segs(segs, 3)
	if str(out["folder"]).to_lower().begins_with(SCENES.to_lower()):
		out["folder"] = ""
	return out


## Directory segments from index `from` up to (not including) the file name, as a note folder.
static func _folder_segs(segs: PackedStringArray, from: int) -> String:
	if segs.size() - 1 <= from:
		return ""
	return clean_folder("/".join(segs.slice(from, segs.size() - 1)))


func _match_folder(items: Dictionary, folder: String, is_session: bool) -> String:
	var want := folder.to_lower()
	for id in items:
		var it: Dictionary = items[id]
		var name := session_folder(int(it.get("number", 0)), str(it.get("title", ""))) if is_session else scene_folder(int(it.get("order", 0)), str(it.get("title", "")))
		if name.to_lower() == want:
			return id
	# fall back to the leading number ("S03 - renamed" / "02 - renamed")
	var digits := ""
	for ch in want.trim_prefix("s"):
		if ch >= "0" and ch <= "9":
			digits += ch
		else:
			break
	if digits.is_empty():
		return ""
	var num := digits.to_int()
	var found := ""
	for id in items:
		var it2: Dictionary = items[id]
		var n := int(it2.get("number", 0)) if is_session else int(it2.get("order", 0)) + 1
		if n == num:
			if not found.is_empty():
				return ""            # ambiguous
			found = id
	return found
