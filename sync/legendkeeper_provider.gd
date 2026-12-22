class_name LegendKeeperProvider
extends SyncProvider
## LegendKeeper (www.legendkeeper.com) through its official v3 REST API (docs/superpowers/specs/2026-12-16-legendkeeper-sync-design.md).
##   base   https://www.legendkeeper.com/api/v3/projects/{projectId}/…   Authorization: Bearer <project API key>
##   pages  GET /resources (paged, 100), GET|PATCH|DELETE /resources/{id}, POST /resources, POST /resources/{id}/move
##   tabs   GET|PATCH|DELETE /resources/{id}/docs/{docId}, GET|PUT …/docs/{docId}/blocks (version + if-match)
##   fields GET|POST /resources/{id}/properties, PATCH|DELETE …/properties/{pid}, POST …/rows, PATCH|DELETE …/rows/{rowId}
##   images POST /assets/uploads -> PUT signed URL -> POST /assets/images; GET /assets/{id}
## A key belongs to ONE project and needs the owner's paid plan (402 otherwise) and the role Admin (hidden fields).
##
## REMOTE FORM (capability frontmatter): the complete note with its dmc_* frontmatter, composed by SyncEngine.compose_note.
##   title / tags            the page's name / tags
##   dmc_* and other keys    hidden keyValue property "Table Imp" (LkFields), the fields and relations of a wiki page in
##                           the visible property "Steckbrief"/"Profile"
##   body                    the first text tab (LkMd); every further tab follows as a section
##                           "## <tab name> <!-- lk:tab <doc id> -->" — text tabs with their text (two-way), map / board /
##                           timeline tabs with a note that they cannot be edited here. Removing a section deletes the tab
##                           in LegendKeeper (soft delete), renaming its heading renames the tab.
##   pictures                ![alt](lk-asset:<asset id>) (SyncAttach kind "prefix"); in LegendKeeper the asset's URL.
## FOLDERS: the page tree is the folder tree (SyncLayout paths: Notes/…, <Campaign>/NPCs/…). Folder pages Table Imp creates
## are remembered as folders; a page with sub-pages and text is a note AND a folder of the same name.
## Pages without a text tab (only a map / board / timeline) and the map pages of the world-map sync (LkMaps) are no notes.
## A page of a world's kind folder that carries no Table Imp fields yet becomes a wiki page of that world and kind.
## DELETE: a page without sub-pages is deleted (soft, an admin can restore it); one with sub-pages is emptied and stays
## as a folder (never cascade).

const API := "https://www.legendkeeper.com/api/v3"
const MIN_INTERVAL_MS := 650           # 5,500 requests per hour at most: below the documented 6,000 per key and hour
const MAX_RETRIES := 3
const MAX_BODY := 1_000_000            # the host refuses request bodies over 1 MB (413)
const ASSET_PREFIX := "lk-asset:"
const STATE_FILE := "legendkeeper.json"
const CHUNKS_DIR := "lk_docs"
const TAB_MARK_RE := "^## (.*?) <!-- lk:tab ([A-Za-z0-9_-]+) -->[ \\t]*$"
const UPLOAD_TYPES := {"png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp"}

var _res: Dictionary = {}              # resource id -> list item {id, name, parentId, tags, documents, hasChildren, updatedAt}
var _children: Dictionary = {}         # parent id ("" = root) -> [resource ids]
var _paths: Dictionary = {}            # resource id -> folder path of the page itself ("Notes/Places/Grauenfels")
var _versions: Dictionary = {}         # doc id -> version from the newest read/write of this run
var _state: Dictionary = {}            # persisted: {folders: {rid: 1}, maps: {rid: 1}, assets: {asset id: url}, rows: {rid: {…}}, tabs: {rid: [doc ids]}}
var _state_dir := ""
var _listed := false
var _worlds: Array = []                # wiki snapshot: [{id, folder (lower), kinds: [{key, type, folders: [lower]}]}]
var _notices: Array[String] = []
var _asset_urls_listed := false
var _stats := {"requests": 0}

# ================================================================ static helpers

## A pasted link or the bare id -> project id. Links: …/app/<id>/…, …/projects/<id>/…, or the last path segment.
static func project_id(text: String) -> String:
	var s := text.strip_edges()
	var q := s.find("?")
	if q >= 0:
		s = s.substr(0, q)
	q = s.find("#")
	if q >= 0:
		s = s.substr(0, q)
	if not s.contains("/"):
		return s
	var segs: Array = []
	for p in s.split("/", false):
		segs.append(p)
	for i in segs.size() - 1:
		if str(segs[i]) in ["app", "projects", "project", "p"]:
			return str(segs[i + 1])
	return str(segs[-1]) if not segs.is_empty() and not str(segs[-1]).contains(".") else ""


static func headers(key: String, extra: Array = []) -> Array:
	var h := ["Authorization: Bearer " + key.strip_edges(), "Content-Type: application/json", "Accept: application/json"]
	h.append_array(extra)
	return h


## "2026-12-07T10:15:00.000Z" -> unix seconds (0 if unparsable).
static func parse_time(iso: String) -> int:
	if iso.length() < 19:
		return 0
	return int(Time.get_unix_time_from_datetime_string(iso.substr(0, 19)))


## User-readable message for a failed call.
static func error_message(code: int, data: Variant, net_error: String = "") -> String:
	var detail := ""
	var api_code := ""
	if data is Dictionary:
		detail = str(data.get("message", ""))
		api_code = str(data.get("code", ""))
	match code:
		0:
			return I18n.t("LegendKeeper is not reachable (%s). Are you connected to the internet?") % (net_error if not net_error.is_empty() else I18n.t("network error"))
		400:
			return I18n.t("LegendKeeper rejected the request (400 %s): %s") % [api_code, detail]
		401:
			return I18n.t("The LegendKeeper API key is invalid or was revoked (401).")
		402:
			return I18n.t("The API needs a paid LegendKeeper plan of the project owner (402). A trial does not count.")
		403:
			if api_code == "WRONG_PROJECT":
				return I18n.t("The API key belongs to another LegendKeeper project (403).")
			return I18n.t("The API key may not do this (403). Create the key with the role Admin.")
		404:
			return I18n.t("Not found in LegendKeeper (404). Is the project link correct?")
		409:
			return I18n.t("LegendKeeper reports a conflict (409 %s): %s") % [api_code, detail]
		412:
			return I18n.t("The page was changed in LegendKeeper meanwhile. It is synced again in the next run.")
		413:
			return I18n.t("The page is too large for the LegendKeeper API (over 1 MB).")
		422:
			if api_code == "DOCUMENT_TOO_LARGE":
				return I18n.t("The page is too large for LegendKeeper. It is not synced so that nothing gets lost.")
			return I18n.t("LegendKeeper rejected the request (422 %s): %s") % [api_code, detail]
		429:
			return I18n.t("LegendKeeper limits the requests (429). The rest follows in the next run.")
	if code >= 500:
		return I18n.t("LegendKeeper server error (%d). Try again later.") % code
	return I18n.t("LegendKeeper error %d %s %s") % [code, api_code, detail]


## Seconds to wait before a retry (Retry-After, default 2, capped at 30).
static func retry_after(headers_lc: Dictionary) -> float:
	var v := str(headers_lc.get("retry-after", ""))
	return clampf(v.to_float(), 1.0, 30.0) if v.is_valid_float() else 2.0


## The first text tab of a page's documents ({} = none): the first "page", else the first "blank" tab.
static func first_text_doc(docs: Array) -> Dictionary:
	for t: String in ["page", "blank"]:
		for d: Variant in docs:
			if d is Dictionary and str(d.get("type", "")) == t:
				return d
	return {}


## Body of a note -> {main: first tab text, sections: [{doc, name, text}]} (sections in their order).
static func split_tabs(body: String) -> Dictionary:
	var re := RegEx.create_from_string(TAB_MARK_RE)
	var lines := body.replace("\r\n", "\n").split("\n")
	var main := PackedStringArray()
	var sections: Array = []
	var cur: Dictionary = {}
	var fence := ""
	for line: String in lines:
		var t := line.strip_edges(true, false)
		if t.begins_with("```") or t.begins_with("~~~"):
			var f := t.left(3)
			fence = "" if fence == f else (f if fence.is_empty() else fence)
		var m := re.search(line) if fence.is_empty() else null
		if m != null:
			cur = {"doc": m.get_string(2), "name": m.get_string(1).strip_edges(), "lines": []}
			sections.append(cur)
			continue
		if cur.is_empty():
			main.append(line)
		else:
			(cur["lines"] as Array).append(line)
	var out: Array = []
	for s: Dictionary in sections:
		out.append({"doc": s["doc"], "name": s["name"], "text": SyncProvider._trim_newlines("\n".join(PackedStringArray(s["lines"])))})
	return {"main": SyncProvider._trim_newlines("\n".join(main)), "sections": out}


## Section of a further tab: its marked heading and text.
static func tab_section(doc: Dictionary, text: String) -> String:
	var name := str(doc.get("name", "")).replace("\n", " ").strip_edges()
	if name.is_empty():
		name = I18n.t("Tab")
	var head := "## %s <!-- lk:tab %s -->" % [name, str(doc.get("id", ""))]
	return head + ("\n\n" + text if not text.strip_edges().is_empty() else "")


## The note shown for a tab Table Imp cannot edit (map, board, timeline).
static func tab_note(doc_type: String) -> String:
	var what := I18n.t("Tab")
	match doc_type:
		"map":
			what = I18n.t("Map")
		"board":
			what = I18n.t("Board")
		"time":
			what = I18n.t("Timeline")
	return "*" + I18n.t("%s in LegendKeeper – can only be edited there. Delete this section to delete the tab.") % what + "*"


## Markdown picture targets: lk-asset:<id> -> URL (to LegendKeeper) or URL -> lk-asset:<id> (from it).
static func swap_pictures(md: String, map: Dictionary) -> String:
	if map.is_empty() or not md.contains("]("):
		return md
	var re := RegEx.create_from_string("(!\\[[^\\]\\n]*\\]\\()([^)\\s]+)(\\))")
	var out := ""
	var last := 0
	for m in re.search_all(md):
		var t := m.get_string(2)
		if map.has(t):
			out += md.substr(last, m.get_start(2) - last) + str(map[t])
			last = m.get_end(2)
	return out + md.substr(last)

# ================================================================ state

func set_state_dir(dir: String) -> void:
	_state_dir = dir
	_load_state()


func _load_state() -> void:
	_state = {}
	if not _state_dir.is_empty():
		var p := _state_dir.path_join(STATE_FILE)
		if FileAccess.file_exists(p):
			var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
			if d is Dictionary:
				_state = d
	for k: String in ["folders", "maps", "assets", "rows", "tabs"]:
		if not (_state.get(k) is Dictionary):
			_state[k] = {}


func _save_state() -> void:
	if _state_dir.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(_state_dir)
	FolderProvider.atomic_write(_state_dir.path_join(STATE_FILE), JSON.stringify(_state, "\t"))


## Chunks (LkMd.from_blocks) of a text tab as last read / written: they keep unchanged blocks lossless.
func _chunks(doc_id: String) -> Array:
	if _state_dir.is_empty():
		return []
	var p := _state_dir.path_join(CHUNKS_DIR).path_join(Store.safe_filename(doc_id) + ".json")
	if not FileAccess.file_exists(p):
		return []
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
	return d if d is Array else []


func _save_chunks(doc_id: String, chunks: Array) -> void:
	if _state_dir.is_empty():
		return
	var dir := _state_dir.path_join(CHUNKS_DIR)
	DirAccess.make_dir_recursive_absolute(dir)
	FolderProvider.atomic_write(dir.path_join(Store.safe_filename(doc_id) + ".json"), JSON.stringify(chunks))


## Resource ids of the map pages of the world-map sync (never notes). Kept in the same state file.
func map_pages() -> Dictionary:
	return _state["maps"]


func mark_map_page(rid: String, on: bool = true) -> void:
	if on:
		_state["maps"][rid] = 1
	else:
		(_state["maps"] as Dictionary).erase(rid)
	_save_state()

# ================================================================ HTTP

func _key() -> String:
	return str(config.get("token", "")).strip_edges()


func _project() -> String:
	return project_id(str(config.get("project", "")))


## -> {ok, code, data, error, headers}. path is relative to the project ("/resources").
## Overridden by tests.
func _call(method: int, path: String, body: Variant = null, extra_headers: Array = []) -> Dictionary:
	if _key().is_empty():
		return {"ok": false, "code": 0, "data": null, "headers": {}, "error": I18n.t("No LegendKeeper API key set.")}
	var url := "%s/projects/%s%s" % [API, _project(), path]
	var text := "" if body == null else JSON.stringify(body)
	if text.to_utf8_buffer().size() > MAX_BODY:
		return {"ok": false, "code": 413, "data": null, "headers": {}, "error": error_message(413, null)}
	var hdrs := headers(_key(), extra_headers)
	if method == HTTPClient.METHOD_POST:
		hdrs.append("Idempotency-Key: dmc-" + Store.new_id())        # a retried POST never creates twice
	var tree := Engine.get_main_loop() as SceneTree
	var http: Node = tree.root.get_node("Http")
	var res := {}
	for attempt in MAX_RETRIES + 1:
		_stats["requests"] = int(_stats["requests"]) + 1
		res = await http.fetch(url, {"method": method, "body": text, "headers": hdrs, "min_interval_ms": MIN_INTERVAL_MS, "timeout": 40})
		var code := int(res.get("code", 0))
		if (code == 429 or code == 503) and attempt < MAX_RETRIES:
			await tree.create_timer(retry_after(res.get("headers", {}))).timeout
			continue
		break
	var data: Variant = http.json(res)
	var c := int(res.get("code", 0))
	if not res.get("ok", false) or c >= 400:
		return {"ok": false, "code": c, "data": data, "headers": res.get("headers", {}), "error": error_message(c, data, str(res.get("error", "")))}
	return {"ok": true, "code": c, "data": data, "headers": res.get("headers", {}), "error": ""}


## Raw (binary) request for picture up/downloads. Overridden by tests.
func _raw(method: int, full_url: String, hdrs: Array = [], body: PackedByteArray = PackedByteArray()) -> Dictionary:
	return await SyncHttp.fetch_raw(full_url, method, hdrs, body, 120.0)


## True once list_remote() succeeded in this run (the map step needs the page tree).
func listed() -> bool:
	return _listed


func request_stats() -> String:
	return I18n.t("LegendKeeper: %d requests") % int(_stats["requests"]) if int(_stats["requests"]) > 0 else ""


func run_notices() -> Array[String]:
	return _notices

# ================================================================ provider basics

func capabilities() -> Dictionary:
	return {"frontmatter": true, "folders": true, "note_folders": true, "delete": true, "rename": true, "two_way": true,
		"lossy": true, "threaded": false, "mtime_granularity": 1}


func form_version() -> int:
	return LkMd.VERSION


func check() -> Dictionary:
	if _key().is_empty():
		return fail(I18n.t("Please enter the API key."))
	if _project().is_empty():
		return fail(I18n.t("Please enter the link or the ID of the LegendKeeper project."))
	var r := await _call(HTTPClient.METHOD_GET, "/resources?limit=100")
	if not r["ok"]:
		return fail(r["error"])
	var count := (r["data"].get("data", []) as Array).size() if r["data"] is Dictionary and r["data"].get("data") is Array else 0
	var more: bool = r["data"] is Dictionary and bool(r["data"].get("hasMore", false))
	# the hidden Table Imp fields and creating pages at the top need the role Admin: /tags answers only admins
	var adm := await _call(HTTPClient.METHOD_GET, "/tags")
	if not adm["ok"] and int(adm["code"]) == 403:
		return fail(I18n.t("The API key has the role Member. Create a key with the role Admin (Project settings → Developers → API keys)."))
	return {"ok": true, "error": "", "info": I18n.t("Connected – %s page(s).") % ("%d%s" % [count, "+" if more else ""])}

# ================================================================ listing

func list_remote() -> Dictionary:
	_notices.clear()
	var all: Array = []
	var cursor := ""
	while true:
		var q := "/resources?limit=100" + ("&cursor=" + cursor.uri_encode() if not cursor.is_empty() else "")
		var r := await _call(HTTPClient.METHOD_GET, q)
		if not r["ok"]:
			return {"ok": false, "error": r["error"], "entries": [], "warnings": []}
		var d: Variant = r["data"]
		if not (d is Dictionary) or not (d.get("data") is Array):
			return {"ok": false, "error": I18n.t("Unexpected response from LegendKeeper (no page list)."), "entries": [], "warnings": []}
		all.append_array(d["data"])
		cursor = str(d.get("nextCursor", "")) if d.get("nextCursor") != null else ""
		if not bool(d.get("hasMore", false)) or cursor.is_empty():
			break
	_index(all)
	_worlds = _wiki_worlds()
	var entries: Array[Dictionary] = []
	for rid: String in _res:
		var e := _entry_of(rid)
		if not e.is_empty():
			entries.append(e)
	_listed = true
	return {"ok": true, "error": "", "entries": entries, "warnings": []}


## Build the tree of the listed resources.
func _index(items: Array) -> void:
	_res.clear()
	_children.clear()
	_paths.clear()
	for it: Variant in items:
		if it is Dictionary and not str(it.get("id", "")).is_empty():
			_res[str(it["id"])] = it
	for rid: String in _res:
		var p := _parent(rid)
		if not _children.has(p):
			_children[p] = []
		(_children[p] as Array).append(rid)
	# forget folders / map pages that no longer exist
	for k: String in ["folders", "maps"]:
		for rid: String in (_state[k] as Dictionary).keys():
			if not _res.has(rid):
				(_state[k] as Dictionary).erase(rid)


func _parent(rid: String) -> String:
	var p: Variant = (_res.get(rid, {}) as Dictionary).get("parentId")
	return str(p) if p != null and _res.has(str(p)) else ""


## Folder path of a page: the cleaned names of its ancestors and itself ("Notes/Places/Grauenfels").
func _path_of(rid: String) -> String:
	if _paths.has(rid):
		return _paths[rid]
	var segs := PackedStringArray()
	var cur := rid
	var guard := 0
	while not cur.is_empty() and guard < 64:
		segs.insert(0, SyncLayout.clean(str((_res.get(cur, {}) as Dictionary).get("name", ""))))
		cur = _parent(cur)
		guard += 1
	var p := "/".join(segs)
	_paths[rid] = p
	return p


func _has_children(rid: String) -> bool:
	return not (_children.get(rid, []) as Array).is_empty()


## The listing entry of a page that is a note ({} = no note: folder, map page, no text tab).
func _entry_of(rid: String) -> Dictionary:
	if (_state["folders"] as Dictionary).has(rid) or (_state["maps"] as Dictionary).has(rid):
		return {}
	var it: Dictionary = _res[rid]
	if first_text_doc(it.get("documents", [])).is_empty():
		return {}
	var name := str(it.get("name", ""))
	var path := _path_of(rid) + ".md"
	return {"remote_id": rid, "path": path, "title": name, "mtime": parse_time(str(it.get("updatedAt", "")))}


## Folders of the target for SyncEngine's folder mirror: every page with sub-pages and every folder page.
func list_dirs() -> Dictionary:
	var dirs := PackedStringArray()
	var empty := {}
	for rid: String in _res:
		var folder := (_state["folders"] as Dictionary).has(rid)
		if (_state["maps"] as Dictionary).has(rid):
			continue
		if folder or _has_children(rid):
			var p := _path_of(rid)
			dirs.append(p)
			if folder and not _has_children(rid):
				empty[p] = true
	return {"ok": true, "dirs": dirs, "empty": empty}


func make_dir(rel: String) -> Dictionary:
	var r := await _ensure_folder(rel)
	return {"ok": r["ok"], "error": r["error"]}


## Removes a folder page only when it has no sub-pages and is a folder page of Table Imp.
func remove_dir(rel: String) -> Dictionary:
	var rid := _find_path(rel)
	if rid.is_empty():
		return {"ok": true, "error": ""}
	if _has_children(rid) or not (_state["folders"] as Dictionary).has(rid):
		return fail(I18n.t("The folder is not empty."))
	var r := await _call(HTTPClient.METHOD_DELETE, "/resources/%s" % rid)
	if not r["ok"] and int(r["code"]) != 404:
		return fail(r["error"])
	_drop(rid)
	_save_state()
	return {"ok": true, "error": ""}


## Resource id of a folder path ("" = none). Folder pages are preferred over notes of the same name.
func _find_path(rel: String) -> String:
	var parent := ""
	for seg in SyncLayout.clean_folder(rel).split("/", false):
		var found := _child_named(parent, seg)
		if found.is_empty():
			return ""
		parent = found
	return parent


func _child_named(parent: String, name: String) -> String:
	var want := SyncLayout.clean(name).to_lower()
	var hit := ""
	for rid: String in _children.get(parent, []):
		if SyncLayout.clean(str(_res[rid].get("name", ""))).to_lower() != want:
			continue
		if (_state["folders"] as Dictionary).has(rid):
			return rid
		if hit.is_empty() and not (_state["maps"] as Dictionary).has(rid):
			hit = rid
	return hit


## Make sure every page of a folder path exists (folder pages are created as needed). -> {ok, error, id}
func _ensure_folder(rel: String) -> Dictionary:
	var parent := ""
	for seg in SyncLayout.clean_folder(rel).split("/", false):
		var found := _child_named(parent, seg)
		if found.is_empty():
			var body := {"name": seg}
			if not parent.is_empty():
				body["parentId"] = parent
			var r := await _call(HTTPClient.METHOD_POST, "/resources", body)
			if not r["ok"] or not (r["data"] is Dictionary):
				return {"ok": false, "error": r["error"], "id": ""}
			found = str(r["data"].get("id", ""))
			_add_listed(r["data"], parent)
			_state["folders"][found] = 1
			_save_state()
		parent = found
	return {"ok": true, "error": "", "id": parent}


func _add_listed(resource: Dictionary, parent: String) -> void:
	var rid := str(resource.get("id", ""))
	var docs: Array = []
	for d: Variant in resource.get("documents", []):
		if d is Dictionary:
			docs.append({"id": str(d.get("id", "")), "name": str(d.get("name", "")), "type": str(d.get("type", ""))})
	_res[rid] = {"id": rid, "name": str(resource.get("name", "")), "parentId": parent if not parent.is_empty() else null,
		"tags": resource.get("tags", []), "documents": docs, "updatedAt": str(resource.get("updatedAt", ""))}
	if not _children.has(parent):
		_children[parent] = []
	if not (_children[parent] as Array).has(rid):
		(_children[parent] as Array).append(rid)
	_paths.erase(rid)


func _drop(rid: String) -> void:
	var p := _parent(rid)
	(_children.get(p, []) as Array).erase(rid)
	_res.erase(rid)
	_paths.clear()
	for k: String in ["folders", "maps", "rows", "tabs"]:
		(_state[k] as Dictionary).erase(rid)

# ================================================================ wiki snapshot

## Worlds with their kind folders (overridden by tests). -> [{id, folder, kinds: [{key, type, folders: [lower]}]}]
func _wiki_worlds() -> Array:
	var out: Array = []
	for w: Dictionary in Wiki.worlds():
		var kinds: Array = []
		for k: Array in Wiki.kinds(str(w["id"])):
			var own := k.size() > 6
			var names: Array = []
			for n: String in [str(k[4]) if own else I18n.t(str(k[4])), LkFields.plain(str(k[4]))]:
				var c := SyncLayout.clean(n).to_lower()
				if not names.has(c):
					names.append(c)
			kinds.append({"key": str(k[0]), "type": str(k[3]), "folders": names})
		out.append({"id": str(w["id"]), "folder": SyncLayout.clean_folder(str(w["folder"])).to_lower(), "kinds": kinds})
	return out


## Kind entry of a world (Wiki.kinds format) — overridden by tests.
func _kind(wid: String, key: String) -> Array:
	if wid.is_empty() or key.is_empty():
		return []
	return Wiki.kind(wid, key)


## World / kind of a page by its folder path: "Notes/<world folder>/<kind folder>/…/<page>". {} = none.
func wiki_place(page_path: String) -> Dictionary:
	var notes := SyncLayout.NOTES.to_lower() + "/"
	var p := page_path.to_lower()
	if not p.begins_with(notes):
		return {}
	var rest := p.substr(notes.length())
	for w: Dictionary in _worlds:
		var wf := str(w["folder"])
		if wf.is_empty() or not rest.begins_with(wf + "/"):
			continue
		var inner := rest.substr(wf.length() + 1)
		var seg := inner.get_slice("/", 0)
		if not inner.contains("/"):
			return {}                                     # directly in the world folder: no kind
		for k: Dictionary in w["kinds"]:
			if (k["folders"] as Array).has(seg):
				return {"world": str(w["id"]), "kind": str(k["key"]), "type": str(k["type"])}
	return {}

# ================================================================ read

func read(remote_id: String) -> Dictionary:
	var r := await _call(HTTPClient.METHOD_GET, "/resources/%s" % remote_id)
	if not r["ok"]:
		return fail(r["error"], {"missing": int(r["code"]) == 404})
	var res: Dictionary = r["data"] if r["data"] is Dictionary else {}
	var docs: Array = res.get("documents", [])
	var first := first_text_doc(docs)
	if first.is_empty():
		return fail(I18n.t("This LegendKeeper page has no text tab."), {"skip": true})
	var names := _names()
	var main := await _read_doc(remote_id, str(first["id"]), names)
	if not main["ok"]:
		return main
	var parts := PackedStringArray([str(main["markdown"])])
	var seen: Array = [str(first["id"])]
	for d: Variant in docs:
		if not (d is Dictionary) or str(d.get("id", "")) == str(first["id"]) or d.get("deletedAt") != null:
			continue
		seen.append(str(d["id"]))
		if str(d.get("type", "")) in ["page", "blank"]:
			var sub := await _read_doc(remote_id, str(d["id"]), names)
			if not sub["ok"]:
				return sub
			parts.append(tab_section(d, str(sub["markdown"])))
		else:
			parts.append(tab_section(d, tab_note(str(d.get("type", "")))))
	_state["tabs"][remote_id] = seen
	var body := "\n\n".join(parts).strip_edges()
	var note := _note_of(res, body)
	_save_state()
	return {"ok": true, "error": "", "markdown": form_of(note), "mtime": parse_time(str(res.get("updatedAt", "")))}


## Remote form of a page's note. A page without Table Imp fields (made in LegendKeeper) carries no dmc_id / dmc_type
## (unless its folder makes it a wiki page): SyncEngine gives it a new id and the type of its place in the layout.
static func form_of(note: Dictionary) -> String:
	if not bool(note.get("foreign", false)):
		return SyncEngine.compose_note(note)
	var meta := {"title": str(note["title"])}
	if not (note["tags"] as Array).is_empty():
		meta["tags"] = note["tags"]
	if not str(note.get("type", "")).is_empty() and (note["extra"] as Dictionary).has("dmc_world"):
		meta["dmc_type"] = str(note["type"])
	for k: String in note["extra"]:
		meta[k] = note["extra"][k]
	return Frontmatter.compose(meta, str(note["body"]))


## Markdown of one text tab (pictures as lk-asset refs). -> {ok, error, markdown}
func _read_doc(rid: String, doc_id: String, names: Dictionary) -> Dictionary:
	var r := await _call(HTTPClient.METHOD_GET, "/resources/%s/docs/%s/blocks" % [rid, doc_id])
	if not r["ok"]:
		return fail(r["error"])
	var d: Dictionary = r["data"] if r["data"] is Dictionary else {}
	_versions[doc_id] = str(d.get("version", ""))
	var conv := LkMd.from_blocks(d.get("blocks", []), {"names": names})
	_save_chunks(doc_id, conv["chunks"])
	var md := str(conv["markdown"])
	md = swap_pictures(md, await _url_to_ref(md))
	return {"ok": true, "error": "", "markdown": md}


## Note dict (SyncEngine.compose_note) of a page: name, tags, Table Imp fields, profile, body.
func _note_of(res: Dictionary, body: String) -> Dictionary:
	var rid := str(res.get("id", ""))
	var props := _our_props(res.get("properties", []))
	var rows: Dictionary = _state["rows"].get(rid, {}) if _state["rows"].get(rid) is Dictionary else {}
	rows["meta"] = str(props["meta"].get("id", "")) if not (props["meta"] as Dictionary).is_empty() else ""
	rows["profile"] = str(props["profile"].get("id", "")) if not (props["profile"] as Dictionary).is_empty() else ""
	_state["rows"][rid] = rows
	var meta_rows: Array = []
	for row: Variant in props["meta"].get("rows", []):
		if row is Dictionary:
			meta_rows.append([str(row.get("key", "")), str(row.get("text", "")) if row.get("text") != null else LkFields.row_text(row)])
	var pre := LkFields.from_rows(meta_rows, [], [], [])
	var extra: Dictionary = pre["extra"]
	var base: Dictionary = pre["base"]
	var wid := str(extra.get("dmc_world", ""))
	if base.is_empty() and wid.is_empty():
		var place := wiki_place(_path_of(rid) if _res.has(rid) else "")
		if not place.is_empty():
			wid = str(place["world"])
			extra["dmc_world"] = wid
			extra["dmc_kind"] = str(place["kind"])
			base["dmc_type"] = str(place["type"])
	var kind := _kind(wid, str(extra.get("dmc_kind", ""))) if not wid.is_empty() else []
	if not kind.is_empty():
		var prof: Array = []
		for row: Variant in props["profile"].get("rows", []):
			if row is Dictionary:
				prof.append(row)
		var full := LkFields.from_rows(meta_rows, prof, kind, Wiki.RELATIONS, _names())
		for k: String in full["extra"]:
			extra[k] = full["extra"][k]
		# a profile field / relation the user emptied in LegendKeeper is gone
		for pk: Dictionary in LkFields.profile_keys(kind, Wiki.RELATIONS):
			if not (full["extra"] as Dictionary).has(str(pk["key"])) and _row_present(prof, pk):
				extra.erase(str(pk["key"]))
	var tags: Array = []
	for t: Variant in res.get("tags", []):
		tags.append(str(t))
	return {"foreign": str(base.get("dmc_id", "")).is_empty(), "id": str(base.get("dmc_id", "")), "type": str(base.get("dmc_type", "note")), "title": str(res.get("name", "")),
		"campaign": str(base.get("dmc_campaign", "")), "session": str(base.get("dmc_session", "")), "scene": str(base.get("dmc_scene", "")),
		"tags": tags, "player_visible": bool(base.get("dmc_player_visible", false)), "extra": extra, "body": body}


static func _row_present(rows: Array, pk: Dictionary) -> bool:
	for row: Dictionary in rows:
		if not LkFields.match_key(str(row.get("key", "")), [pk]).is_empty():
			return true
	return false


## The two properties of Table Imp among a page's properties: {meta: {…}, profile: {…}} ({} = missing).
static func _our_props(props: Variant) -> Dictionary:
	var out := {"meta": {}, "profile": {}}
	if not (props is Array):
		return out
	for p: Variant in props:
		if not (p is Dictionary) or str(p.get("kind", "")) != "keyValue":
			continue
		var t := str(p.get("title", ""))
		if t == LkFields.META_TITLE and (out["meta"] as Dictionary).is_empty():
			out["meta"] = p
		elif LkFields.is_profile_title(t) and (out["profile"] as Dictionary).is_empty():
			out["profile"] = p
	return out


## resourceId -> name of every listed page.
func _names() -> Dictionary:
	var out := {}
	for rid: String in _res:
		out[rid] = str(_res[rid].get("name", ""))
	return out


## lower-case name -> resourceId of every listed note page (the first one wins).
func _ids() -> Dictionary:
	var out := {}
	for rid: String in _res:
		if (_state["folders"] as Dictionary).has(rid) or (_state["maps"] as Dictionary).has(rid):
			continue
		var n := str(_res[rid].get("name", "")).to_lower()
		if not n.is_empty() and not out.has(n):
			out[n] = rid
	return out

# ================================================================ write

func write(remote_id: String, path: String, markdown: String, meta: Dictionary = {}) -> Dictionary:
	var n := SyncEngine.parse_note(markdown, str(meta.get("title", "")))
	var title := str(n["title"]).strip_edges()
	if title.is_empty():
		title = I18n.t("Untitled")
	var tags: Array = []
	for t: Variant in n.get("tags", []):
		if not str(t).strip_edges().is_empty() and not tags.has(str(t).strip_edges()):
			tags.append(str(t).strip_edges().left(100))
	var rid := remote_id
	var res: Dictionary = {}
	if rid.is_empty():
		var parent := await _ensure_folder(path.get_base_dir())
		if not parent["ok"]:
			return fail(parent["error"])
		var body := {"name": title.left(500), "tags": tags.slice(0, 50)}
		if not str(parent["id"]).is_empty():
			body["parentId"] = parent["id"]
		var cr := await _call(HTTPClient.METHOD_POST, "/resources", body)
		if not cr["ok"] or not (cr["data"] is Dictionary):
			return fail(cr["error"] if not cr["ok"] else I18n.t("LegendKeeper did not return a page ID."))
		res = cr["data"]
		rid = str(res.get("id", ""))
		_add_listed(res, str(parent["id"]))
		if meta.has("on_id") and not rid.is_empty():
			(meta["on_id"] as Callable).call(rid)
	else:
		var gr := await _call(HTTPClient.METHOD_GET, "/resources/%s" % rid)
		if not gr["ok"]:
			return fail(gr["error"])
		res = gr["data"] if gr["data"] is Dictionary else {}
		var patch := {}
		if str(res.get("name", "")) != title:
			patch["name"] = title.left(500)
		if not _same_tags(res.get("tags", []), tags):
			patch["tags"] = tags.slice(0, 50)
		if not patch.is_empty():
			var pr := await _call(HTTPClient.METHOD_PATCH, "/resources/%s" % rid, patch)
			if not pr["ok"]:
				return fail(pr["error"])
			if _res.has(rid):
				_res[rid]["name"] = title
				_paths.clear()
	var docs: Array = res.get("documents", [])
	var parts := split_tabs(str(n["body"]))
	var first := first_text_doc(docs)
	if first.is_empty():
		var nd := await _call(HTTPClient.METHOD_POST, "/resources/%s/docs" % rid, {"name": "Main", "type": "page"})
		if not nd["ok"] or not (nd["data"] is Dictionary):
			return fail(nd["error"])
		first = nd["data"]
	var w := await _write_doc(rid, str(first["id"]), str(parts["main"]))
	if not w["ok"]:
		return w
	# further tabs: text written back, renamed headings rename, removed sections delete the tab (only tabs read before)
	var by_id := {}
	for d: Variant in docs:
		if d is Dictionary:
			by_id[str(d.get("id", ""))] = d
	var kept := {str(first["id"]): true}
	for s: Dictionary in parts["sections"]:
		var did := str(s["doc"])
		if not by_id.has(did) or kept.has(did):
			continue
		kept[did] = true
		var doc: Dictionary = by_id[did]
		if not str(s["name"]).is_empty() and str(s["name"]) != str(doc.get("name", "")):
			var rn := await _call(HTTPClient.METHOD_PATCH, "/resources/%s/docs/%s" % [rid, did], {"name": str(s["name"]).left(200)})
			if not rn["ok"]:
				return fail(rn["error"])
		if str(doc.get("type", "")) in ["page", "blank"]:
			var ws := await _write_doc(rid, did, str(s["text"]))
			if not ws["ok"]:
				return ws
	var seen: Array = _state["tabs"].get(rid, []) if _state["tabs"].get(rid) is Array else []
	for did: String in by_id:
		if kept.has(did) or not seen.has(did) or by_id[did].get("deletedAt") != null:
			continue
		var del := await _call(HTTPClient.METHOD_DELETE, "/resources/%s/docs/%s" % [rid, did])
		if not del["ok"] and int(del["code"]) != 404:
			return fail(del["error"])
	_state["tabs"][rid] = kept.keys()
	var f := await _write_fields(rid, res.get("properties", []), n)
	_save_state()
	if not f["ok"]:
		return fail(I18n.t("Text sent, but not the fields: %s") % str(f["error"]))
	return {"ok": true, "error": "", "remote_id": rid, "path": (_path_of(rid) + ".md") if _res.has(rid) else path, "mtime": 0}


static func _same_tags(a: Variant, b: Array) -> bool:
	var x: Array = []
	if a is Array:
		for t: Variant in a:
			x.append(str(t))
	return x == b


## Write the Markdown of one text tab (only when its blocks change). -> {ok, error}
func _write_doc(rid: String, doc_id: String, md: String) -> Dictionary:
	var gr := await _call(HTTPClient.METHOD_GET, "/resources/%s/docs/%s/blocks" % [rid, doc_id])
	if not gr["ok"]:
		return fail(gr["error"])
	var cur: Dictionary = gr["data"] if gr["data"] is Dictionary else {}
	var version := str(cur.get("version", ""))
	var known := str(_versions.get(doc_id, ""))
	var chunks := _chunks(doc_id)
	if chunks.is_empty() and not (cur.get("blocks", []) as Array).is_empty():
		chunks = LkMd.from_blocks(cur.get("blocks", []), {"names": _names()})["chunks"]
	var md2 := swap_pictures(md, await _ref_to_url(md))
	var blocks := LkMd.to_blocks(md2, {"ids": _ids(), "chunks": chunks})
	if JSON.stringify(blocks) == JSON.stringify(cur.get("blocks", [])):
		_versions[doc_id] = version
		return {"ok": true, "error": ""}
	if not known.is_empty() and known != version:
		return fail(error_message(412, null))          # changed in LegendKeeper after our read in this run
	var pr := await _call(HTTPClient.METHOD_PUT, "/resources/%s/docs/%s/blocks" % [rid, doc_id], {"blocks": blocks}, ["If-Match: " + version] if not version.is_empty() else [])
	if not pr["ok"]:
		return fail(pr["error"], {"skip": int(pr["code"]) in [413, 422]})
	var d: Dictionary = pr["data"] if pr["data"] is Dictionary else {}
	_versions[doc_id] = str(d.get("version", ""))
	_save_chunks(doc_id, LkMd.from_blocks(d.get("blocks", blocks), {"names": _names()})["chunks"])
	return {"ok": true, "error": ""}

# ---------------------------------------------------------------- fields

## Bring the hidden "Table Imp" property and the profile of a wiki page in line with the note. -> {ok, error}
func _write_fields(rid: String, props: Variant, n: Dictionary) -> Dictionary:
	var extra: Dictionary = n.get("extra", {})
	var wid := str(extra.get("dmc_world", ""))
	var kind := _kind(wid, str(extra.get("dmc_kind", ""))) if not wid.is_empty() else []
	var want := LkFields.to_rows(n, kind, Wiki.RELATIONS)
	var ours := _our_props(props)
	var meta_rows: Array = []
	for m: Array in want["meta"]:
		meta_rows.append({"key": str(m[0]), "text": str(m[1])})
	var r := await _sync_property(rid, ours["meta"], LkFields.META_TITLE, true, meta_rows, true)
	if not r["ok"] or kind.is_empty():
		return r
	var ids := _ids()
	var prof_rows: Array = []
	for p: Dictionary in want["profile"]:
		if (p["links"] as Array).is_empty():
			prof_rows.append({"key": str(p["label"]), "text": str(p["text"])})
		else:
			prof_rows.append({"key": str(p["label"]), "content": LkFields.link_runs(p["links"], ids)})
	return await _sync_property(rid, ours["profile"], LkFields.profile_title(), false, prof_rows, false)


## Make a keyValue property hold `rows` ([{key, text} | {key, content}]). Rows are matched by key (case-insensitive);
## prune: rows of other keys are removed (only for the hidden property — rows a user added to the profile stay).
func _sync_property(rid: String, prop: Dictionary, title: String, hidden: bool, rows: Array, prune: bool) -> Dictionary:
	var base := "/resources/%s/properties" % rid
	if prop.is_empty():
		if rows.is_empty():
			return {"ok": true, "error": ""}
		var body := {"kind": "keyValue", "title": title, "isHidden": hidden, "display": "list"}
		var cr := await _call(HTTPClient.METHOD_POST, base, body)
		if not cr["ok"] or not (cr["data"] is Dictionary):
			return fail(cr["error"])
		prop = cr["data"]
	var pid := str(prop.get("id", ""))
	var have := {}
	for row: Variant in prop.get("rows", []):
		if row is Dictionary:
			have[str(row.get("key", "")).to_lower()] = row
	var wanted := {}
	for row: Dictionary in rows:
		var k := str(row["key"]).to_lower()
		wanted[k] = true
		var cur: Variant = have.get(k)
		if cur == null:
			var add := await _call(HTTPClient.METHOD_POST, "%s/%s/rows" % [base, pid], row)
			if not add["ok"]:
				return fail(add["error"])
			continue
		if _row_same(cur, row):
			continue
		var patch := row.duplicate()
		patch.erase("key")
		if row.has("text") and cur.get("content") is Array and not (cur["content"] as Array).is_empty():
			patch["content"] = null                       # the text replaces rich content
		var pr := await _call(HTTPClient.METHOD_PATCH, "%s/%s/rows/%s" % [base, pid, str(cur.get("id", ""))], patch)
		if not pr["ok"]:
			return fail(pr["error"])
	if prune:
		for k: String in have:
			if not wanted.has(k):
				var del := await _call(HTTPClient.METHOD_DELETE, "%s/%s/rows/%s" % [base, pid, str(have[k].get("id", ""))])
				if not del["ok"] and int(del["code"]) != 404:
					return fail(del["error"])
	return {"ok": true, "error": ""}


static func _row_same(cur: Dictionary, want: Dictionary) -> bool:
	if want.has("content"):
		return JSON.stringify(_plain_runs(cur.get("content", []))) == JSON.stringify(_plain_runs(want["content"]))
	var cur_text := str(cur.get("text", "")) if cur.get("text") != null else LkFields.row_text(cur)
	return cur_text == str(want.get("text", "")) and not (cur.get("content") is Array and (cur["content"] as Array).size() > 1)


## Runs reduced to what Table Imp writes (text / mention resourceId), for comparisons.
static func _plain_runs(runs: Variant) -> Array:
	var out: Array = []
	if runs is Array:
		for r: Variant in runs:
			if r is Dictionary and r.get("mention") is Dictionary:
				out.append({"m": str(r["mention"].get("resourceId", ""))})
			elif r is Dictionary and not str(r.get("text", "")).is_empty():
				out.append({"t": str(r["text"])})
	return out

# ================================================================ move / delete

func move(remote_id: String, new_path: String) -> Dictionary:
	var parent := await _ensure_folder(new_path.get_base_dir())
	if not parent["ok"]:
		return fail(parent["error"])
	var pid := str(parent["id"])
	if _parent(remote_id) != pid:
		var r := await _call(HTTPClient.METHOD_POST, "/resources/%s/move" % remote_id, {"parentId": pid if not pid.is_empty() else null})
		if not r["ok"]:
			return fail(r["error"])
		if _res.has(remote_id):
			(_children.get(_parent(remote_id), []) as Array).erase(remote_id)
			_res[remote_id]["parentId"] = pid if not pid.is_empty() else null
			if not _children.has(pid):
				_children[pid] = []
			(_children[pid] as Array).append(remote_id)
			_paths.clear()
	return {"ok": true, "error": "", "remote_id": remote_id, "path": (_path_of(remote_id) + ".md") if _res.has(remote_id) else new_path}


func delete(remote_id: String) -> Dictionary:
	if not _has_children(remote_id):
		var r := await _call(HTTPClient.METHOD_DELETE, "/resources/%s" % remote_id)
		if r["ok"] or int(r["code"]) == 404:
			_drop(remote_id)
			_save_state()
			return {"ok": true, "error": ""}
		if int(r["code"]) != 409:
			return fail(r["error"])
	# sub-pages (also created meanwhile): empty the page and keep it as a folder
	var gr := await _call(HTTPClient.METHOD_GET, "/resources/%s" % remote_id)
	if not gr["ok"]:
		return fail(gr["error"]) if int(gr["code"]) != 404 else {"ok": true, "error": ""}
	var res: Dictionary = gr["data"] if gr["data"] is Dictionary else {}
	var first := first_text_doc(res.get("documents", []))
	for d: Variant in res.get("documents", []):
		if not (d is Dictionary) or d.get("deletedAt") != null:
			continue
		var did := str(d.get("id", ""))
		if did == str(first.get("id", "")):
			var pr := await _call(HTTPClient.METHOD_PUT, "/resources/%s/docs/%s/blocks" % [remote_id, did], {"blocks": []})
			if not pr["ok"]:
				return fail(pr["error"])
		else:
			var dr := await _call(HTTPClient.METHOD_DELETE, "/resources/%s/docs/%s" % [remote_id, did])
			if not dr["ok"] and int(dr["code"]) != 404:
				return fail(dr["error"])
	for p: Variant in res.get("properties", []):
		if p is Dictionary and str(p.get("kind", "")) == "keyValue" and (str(p.get("title", "")) == LkFields.META_TITLE or LkFields.is_profile_title(str(p.get("title", "")))):
			await _call(HTTPClient.METHOD_DELETE, "/resources/%s/properties/%s" % [remote_id, str(p.get("id", ""))])
	_state["folders"][remote_id] = 1
	(_state["tabs"] as Dictionary).erase(remote_id)
	(_state["rows"] as Dictionary).erase(remote_id)
	_save_state()
	return {"ok": true, "error": ""}

# ================================================================ pictures (SyncAttach kind "prefix")

func attachment_caps() -> Dictionary:
	return {"kind": "prefix", "prefix": ASSET_PREFIX, "shared": true}


## lk-asset:<id> -> URL for every picture ref of a text (asks LegendKeeper for unknown assets).
func _ref_to_url(md: String) -> Dictionary:
	var out := {}
	if not md.contains(ASSET_PREFIX):
		return out
	var re := RegEx.create_from_string("lk-asset:([A-Za-z0-9_-]+)")
	for m in re.search_all(md):
		var id := m.get_string(1)
		var url := str(_state["assets"].get(id, ""))
		if url.is_empty():
			var r := await _call(HTTPClient.METHOD_GET, "/assets/%s" % id)
			if r["ok"] and r["data"] is Dictionary:
				url = str(r["data"].get("url", ""))
				if not url.is_empty():
					_state["assets"][id] = url
		if not url.is_empty():
			out[ASSET_PREFIX + id] = url
	return out


## URL -> lk-asset:<id> for every picture of a text hosted by this project (lists the assets once when one is unknown).
func _url_to_ref(md: String) -> Dictionary:
	var out := {}
	if not md.contains("]("):
		return out
	var by_url := {}
	for id: String in _state["assets"]:
		by_url[str(_state["assets"][id])] = id
	var re := RegEx.create_from_string("!\\[[^\\]\\n]*\\]\\(([^)\\s]+)\\)")
	var unknown := false
	for m in re.search_all(md):
		var u := m.get_string(1)
		if by_url.has(u):
			out[u] = ASSET_PREFIX + str(by_url[u])
		elif u.begins_with("http"):
			unknown = true
	if unknown and not _asset_urls_listed:
		_asset_urls_listed = true
		await _list_assets()
		for id: String in _state["assets"]:
			by_url[str(_state["assets"][id])] = id
		for m in re.search_all(md):
			var u := m.get_string(1)
			if by_url.has(u):
				out[u] = ASSET_PREFIX + str(by_url[u])
	return out


func _list_assets() -> void:
	var cursor := ""
	var pages := 0
	while pages < 50:
		pages += 1
		var r := await _call(HTTPClient.METHOD_GET, "/assets?limit=100" + ("&cursor=" + cursor.uri_encode() if not cursor.is_empty() else ""))
		if not r["ok"] or not (r["data"] is Dictionary):
			return
		for a: Variant in r["data"].get("data", []):
			if a is Dictionary and str(a.get("type", "")) == "IMAGE" and not str(a.get("url", "")).is_empty():
				_state["assets"][str(a["id"])] = str(a["url"])
		cursor = str(r["data"].get("nextCursor", "")) if r["data"].get("nextCursor") != null else ""
		if not bool(r["data"].get("hasMore", false)) or cursor.is_empty():
			return


func put_attachment(_want: String, bytes: PackedByteArray, name: String, _opts: Dictionary = {}) -> Dictionary:
	var ext := name.get_extension().to_lower()
	var data := bytes
	var file_name := name
	if not UPLOAD_TYPES.has(ext):
		# SVG / BMP / TGA: LegendKeeper takes JPEG, PNG, GIF and WebP only
		var conv: Variant = await SyncAttach.off_main(func() -> Variant: return _to_png(bytes, ext))
		if not (conv is PackedByteArray) or (conv as PackedByteArray).is_empty():
			return fail(I18n.t("This picture format cannot be sent to LegendKeeper."), {"skip": true})
		data = conv
		ext = "png"
		file_name = name.get_basename() + ".png"
	var up := await _call(HTTPClient.METHOD_POST, "/assets/uploads", {"contentType": UPLOAD_TYPES[ext], "contentLength": data.size(),
		"contentHash": _sha256(data)})
	if not up["ok"] or not (up["data"] is Dictionary):
		return fail(up["error"], {"skip": int(up["code"]) in [400, 413, 422]})
	var u: Dictionary = up["data"]
	var hdrs: Array = []
	var hd: Variant = u.get("headers", {})
	if hd is Dictionary:
		for k: Variant in hd:
			hdrs.append("%s: %s" % [str(k), str(hd[k])])
	var put := await _raw(HTTPClient.METHOD_PUT, str(u.get("uploadUrl", "")), hdrs, data)
	if not put.get("ok", false) or int(put.get("code", 0)) >= 400:
		return fail(I18n.t("The picture could not be uploaded to LegendKeeper (%s).") % str(put.get("code", put.get("error", ""))))
	var mk := await _call(HTTPClient.METHOD_POST, "/assets/images", {"uploadKey": str(u.get("uploadKey", "")), "name": file_name.left(200)})
	if not mk["ok"] or not (mk["data"] is Dictionary):
		return fail(mk["error"])
	var id := str(mk["data"].get("id", ""))
	_state["assets"][id] = str(mk["data"].get("url", ""))
	_save_state()
	return {"ok": true, "error": "", "ref": ASSET_PREFIX + id, "rev": ""}


static func _sha256(data: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(data)
	return ctx.finish().hex_encode()


static func _to_png(bytes: PackedByteArray, ext: String) -> PackedByteArray:
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	match ext:
		"svg":
			err = img.load_svg_from_buffer(bytes)
		"bmp":
			err = img.load_bmp_from_buffer(bytes)
		"tga":
			err = img.load_tga_from_buffer(bytes)
	if err != OK:
		return PackedByteArray()
	return img.save_png_to_buffer()


func get_attachment(ref: String) -> Dictionary:
	var id := ref.trim_prefix(ASSET_PREFIX)
	# the asset's name tells the file type; its URL may have changed since the upload
	var r := await _call(HTTPClient.METHOD_GET, "/assets/%s" % id)
	if not r["ok"]:
		return fail(r["error"], {"missing": int(r["code"]) == 404})
	var a: Dictionary = r["data"] if r["data"] is Dictionary else {}
	var url := str(a.get("url", ""))
	var name := str(a.get("name", ""))
	_state["assets"][id] = url
	if url.is_empty():
		return fail(I18n.t("LegendKeeper has no file for this picture."), {"missing": true})
	if not SyncAttach.is_image_name(name):
		var ext := url.get_file().get_extension().to_lower().get_slice("?", 0)
		name = (name if not name.is_empty() else id) + "." + (ext if SyncAttach.IMAGE_EXTS.has(ext) else "png")
	var f := await _raw(HTTPClient.METHOD_GET, url)
	if not f.get("ok", false) or int(f.get("code", 0)) >= 400:
		return fail(I18n.t("The picture could not be downloaded from LegendKeeper."), {"missing": int(f.get("code", 0)) == 404})
	return {"ok": true, "error": "", "bytes": f["body"], "name": name, "rev": ""}
