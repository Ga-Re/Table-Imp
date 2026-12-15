class_name JoplinProvider
extends SyncProvider
## Joplin desktop via its local Web Clipper REST API (http://localhost:41184, token from
## Joplin → Einstellungen → Web Clipper). Joplin must be running.
##
## config: {token, notebook (default "Table Imp"), port? (0 = auto: scan 41184–41194)}
## Notes live in one notebook; remote form is "# <Titel>\n\n<Markdown body>".
## Note folders are mirrored as SUB-NOTEBOOKS of that notebook (Joplin notebooks nest): the entry
## path is "<Sub/Notebook>/<Titel>.md". Joplin has one tree for everything, so equally named folders
## of different campaigns share one sub-notebook; empty folders are not created.

const PORT_FIRST := 41184
const PORT_LAST := 41194
const DEFAULT_NOTEBOOK := "Table Imp"
## English source; returned through I18n.t(NOT_RUNNING).
const NOT_RUNNING := "Joplin is not running (or the Web Clipper service is disabled). Start Joplin and enable the service under Settings → Web Clipper."

var _port := 0
var _folder_id := ""
var _paths: Dictionary = {}              # notebook id -> path relative to the target notebook ("" = itself)
var _ids: Dictionary = {}                # lower-case relative path -> notebook id
var _parents: Dictionary = {}            # note id -> notebook id (from the last listing / writes)

# ================================================================ static

static func base_url(port: int) -> String:
	return "http://127.0.0.1:%d" % port


static func url(port: int, path: String, token: String, params: Dictionary = {}) -> String:
	var q := "token=" + token.strip_edges().uri_encode()
	for k in params:
		q += "&%s=%s" % [k, str(params[k]).uri_encode()]
	return "%s%s?%s" % [base_url(port), path, q]


static func req_list(port: int, token: String, folder_id: String, page: int) -> Dictionary:
	return {"url": url(port, "/folders/%s/notes" % folder_id, token, {"fields": "id,title,updated_time", "limit": 100, "page": page}), "method": HTTPClient.METHOD_GET, "body": ""}


static func req_read(port: int, token: String, note_id: String) -> Dictionary:
	return {"url": url(port, "/notes/" + note_id, token, {"fields": "id,title,body,updated_time"}), "method": HTTPClient.METHOD_GET, "body": ""}


static func req_create(port: int, token: String, folder_id: String, title: String, body: String) -> Dictionary:
	return {"url": url(port, "/notes", token), "method": HTTPClient.METHOD_POST, "body": JSON.stringify({"title": title, "body": body, "parent_id": folder_id})}


static func req_update(port: int, token: String, note_id: String, title: String, body: String) -> Dictionary:
	return {"url": url(port, "/notes/" + note_id, token), "method": HTTPClient.METHOD_PUT, "body": JSON.stringify({"title": title, "body": body})}


static func req_delete(port: int, token: String, note_id: String) -> Dictionary:
	return {"url": url(port, "/notes/" + note_id, token), "method": HTTPClient.METHOD_DELETE, "body": ""}


static func req_folders(port: int, token: String, page: int) -> Dictionary:
	return {"url": url(port, "/folders", token, {"fields": "id,title,parent_id", "limit": 100, "page": page}), "method": HTTPClient.METHOD_GET, "body": ""}


static func req_create_folder(port: int, token: String, title: String, parent_id: String = "") -> Dictionary:
	var body := {"title": title}
	if not parent_id.is_empty():
		body["parent_id"] = parent_id
	return {"url": url(port, "/folders", token), "method": HTTPClient.METHOD_POST, "body": JSON.stringify(body)}


## Move a note into another notebook.
## Rename a notebook (used for case-only folder renames).
static func req_rename_folder(port: int, token: String, folder_id: String, title: String) -> Dictionary:
	return {"url": url(port, "/folders/" + folder_id, token), "method": HTTPClient.METHOD_PUT, "body": JSON.stringify({"title": title})}


static func req_move(port: int, token: String, note_id: String, folder_id: String) -> Dictionary:
	return {"url": url(port, "/notes/" + note_id, token), "method": HTTPClient.METHOD_PUT, "body": JSON.stringify({"parent_id": folder_id})}


## Flat notebook list [{id, title, parent_id}] -> {notebook id: path relative to `root_id`} for the
## root ("") and all notebooks nested below it.
static func folder_tree(items: Array, root_id: String) -> Dictionary:
	var children := {}
	for it in items:
		if it is Dictionary:
			var parent := str(it.get("parent_id", ""))
			if not children.has(parent):
				children[parent] = []
			(children[parent] as Array).append(it)
	var out := {root_id: ""}
	var stack: Array = [root_id]
	while not stack.is_empty():
		var id: String = stack.pop_back()
		for it: Dictionary in children.get(id, []):
			var cid := str(it.get("id", ""))
			if cid.is_empty() or out.has(cid):
				continue
			var part := SyncLayout.clean_folder(str(it.get("title", "")))
			if part.is_empty():
				part = SyncLayout.clean(str(it.get("title", "")))
			out[cid] = part if str(out[id]).is_empty() else str(out[id]) + "/" + part
			stack.append(cid)
	return out


## Paged list response -> {ok, error, entries, has_more}. `folder` = path of the notebook the
## notes were listed from (relative to the target notebook).
static func parse_list(data: Variant, folder: String = "") -> Dictionary:
	if not (data is Dictionary) or not ((data as Dictionary).get("items") is Array):
		return {"ok": false, "error": I18n.t("Unexpected response from Joplin."), "entries": [], "has_more": false}
	var entries: Array[Dictionary] = []
	for it in data["items"]:
		if not (it is Dictionary):
			continue
		var title := str(it.get("title", ""))
		if title.is_empty():
			title = I18n.t("Untitled")
		var file := SyncLayout.clean(title) + ".md"
		entries.append({"remote_id": str(it.get("id", "")), "path": file if folder.is_empty() else folder + "/" + file, "title": title,
			"folder": folder, "mtime": int(float(it.get("updated_time", 0)) / 1000.0)})
	return {"ok": true, "error": "", "entries": entries, "has_more": bool(data.get("has_more", false))}


static func error_message(code: int, data: Variant, net_error: String = "") -> String:
	if code == 0:
		return I18n.t(NOT_RUNNING)
	if code == 403:
		return I18n.t("Joplin rejects the token (403). Copy the token from Settings → Web Clipper → Advanced options.")
	if code == 404:
		return I18n.t("Not found in Joplin (404).")
	var detail := str(data.get("error", "")) if data is Dictionary else net_error
	return I18n.t("Joplin error %d %s") % [code, detail]

# ================================================================ provider

func capabilities() -> Dictionary:
	return {"frontmatter": false, "folders": false, "note_folders": true, "delete": true, "rename": true, "two_way": true, "lossy": false, "threaded": false}


func _token() -> String:
	return str(config.get("token", "")).strip_edges()


func _http() -> Node:
	return (Engine.get_main_loop() as SceneTree).root.get_node("Http")


## Find the port Joplin listens on (GET /ping answers "JoplinClipperServer").
func _find_port() -> int:
	if _port > 0:
		return _port
	var fixed := int(config.get("port", 0))
	var ports: Array = [fixed] if fixed > 0 else range(PORT_FIRST, PORT_LAST + 1)
	var http := _http()
	for p: int in ports:
		var res: Dictionary = await http.fetch(base_url(p) + "/ping", {"timeout": 2, "min_interval_ms": 0})
		if res.get("ok", false) and str(http.text(res)).contains("JoplinClipperServer"):
			_port = p
			return p
	return 0


## -> {ok, code, data, error}
func _call(req: Dictionary) -> Dictionary:
	var http := _http()
	var opts := {"method": req["method"], "body": req.get("body", ""), "min_interval_ms": 0, "timeout": 20}
	if not str(req.get("body", "")).is_empty():
		opts["headers"] = ["Content-Type: application/json"]
	var res: Dictionary = await http.fetch(str(req["url"]), opts)
	var data: Variant = http.json(res)
	var code := int(res.get("code", 0))
	if not res.get("ok", false):
		return {"ok": false, "code": code, "data": data, "error": error_message(code, data, str(res.get("error", "")))}
	return {"ok": true, "code": code, "data": data, "error": ""}


## Resolve (and create if missing) the notebook. -> "" on failure, error in `err` holder.
func _prepare(err: Dictionary) -> bool:
	if _token().is_empty():
		err["error"] = I18n.t("Please enter the Joplin token.")
		return false
	var port: int = await _find_port()
	if port == 0:
		err["error"] = I18n.t(NOT_RUNNING)
		return false
	if not _folder_id.is_empty():
		return true
	var want := str(config.get("notebook", DEFAULT_NOTEBOOK)).strip_edges()
	if want.is_empty():
		want = DEFAULT_NOTEBOOK
	var all: Array = []
	var page := 1
	while true:
		var r := await _call(req_folders(_port, _token(), page))
		if not r["ok"]:
			err["error"] = r["error"]
			return false
		if not (r["data"] is Dictionary) or not (r["data"].get("items") is Array):
			err["error"] = I18n.t("Unexpected response from Joplin.")
			return false
		all.append_array(r["data"]["items"])
		if not r["data"].get("has_more", false):
			break
		page += 1
	# a top-level notebook with that name wins over a nested one
	for top_only: bool in [true, false]:
		for it in all:
			if it is Dictionary and str(it.get("title", "")) == want and (not top_only or str(it.get("parent_id", "")).is_empty()):
				_folder_id = str(it.get("id", ""))
				break
		if not _folder_id.is_empty():
			break
	if _folder_id.is_empty():
		var c := await _call(req_create_folder(_port, _token(), want))
		if not c["ok"] or not (c["data"] is Dictionary):
			err["error"] = c["error"] if not c["ok"] else I18n.t("The notebook could not be created.")
			return false
		_folder_id = str(c["data"].get("id", ""))
	if _folder_id.is_empty():
		return false
	_set_tree(folder_tree(all, _folder_id))
	return true


func _set_tree(tree: Dictionary) -> void:
	_paths = tree
	_ids.clear()
	for id in tree:
		_ids[str(tree[id]).to_lower()] = id


## Notebook id for a path below the target notebook; missing sub-notebooks are created. "" on failure.
func _ensure_folder(rel: String) -> String:
	var path := SyncLayout.clean_folder(rel)
	if _ids.has(path.to_lower()):
		return str(_ids[path.to_lower()])
	var parent := _folder_id
	var cur := ""
	for part in path.split("/", false):
		cur = part if cur.is_empty() else cur + "/" + part
		if _ids.has(cur.to_lower()):
			parent = str(_ids[cur.to_lower()])
			continue
		var c := await _call(req_create_folder(_port, _token(), part, parent))
		if not c["ok"] or not (c["data"] is Dictionary) or str(c["data"].get("id", "")).is_empty():
			return ""
		parent = str(c["data"]["id"])
		_paths[parent] = cur
		_ids[cur.to_lower()] = parent
	return parent


func check() -> Dictionary:
	var err := {}
	var ready: bool = await _prepare(err)
	if not ready:
		return fail(str(err.get("error", I18n.t(NOT_RUNNING))))
	var l := await list_remote()
	if not l["ok"]:
		return fail(l["error"])
	return {"ok": true, "error": "", "info": I18n.t("Joplin connected (port %d) – %d note(s) in the notebook.") % [_port, (l["entries"] as Array).size()]}


func list_remote() -> Dictionary:
	var err := {}
	var ready: bool = await _prepare(err)
	if not ready:
		return {"ok": false, "error": str(err.get("error", I18n.t(NOT_RUNNING))), "entries": [], "warnings": []}
	var entries: Array[Dictionary] = []
	_parents.clear()
	for fid: String in _paths.keys():
		var page := 1
		while true:
			var r := await _call(req_list(_port, _token(), fid, page))
			if not r["ok"]:
				return {"ok": false, "error": r["error"], "entries": [], "warnings": []}
			var parsed := parse_list(r["data"], str(_paths[fid]))
			if not parsed["ok"]:
				return {"ok": false, "error": parsed["error"], "entries": [], "warnings": []}
			for e: Dictionary in parsed["entries"]:
				_parents[e["remote_id"]] = fid
				entries.append(e)
			if not parsed["has_more"]:
				break
			page += 1
	return {"ok": true, "error": "", "entries": entries, "warnings": []}


func read(remote_id: String) -> Dictionary:
	var r := await _call(req_read(_port, _token(), remote_id))
	if not r["ok"] or not (r["data"] is Dictionary):
		return fail(r["error"] if not r["ok"] else I18n.t("Unexpected response from Joplin."))
	var d: Dictionary = r["data"]
	return {"ok": true, "error": "", "markdown": join_title(str(d.get("title", "")), str(d.get("body", ""))), "mtime": int(float(d.get("updated_time", 0)) / 1000.0)}


func write(remote_id: String, path: String, markdown: String, meta: Dictionary = {}) -> Dictionary:
	var sp := split_title(markdown)
	var title := str(sp["title"]) if not str(sp["title"]).is_empty() else str(meta.get("title", I18n.t("Untitled")))
	var r: Dictionary
	var fid := str(_parents.get(remote_id, _folder_id))
	if remote_id.is_empty():
		fid = await _ensure_folder(path.get_base_dir())
		if fid.is_empty():
			return fail(I18n.t("Joplin: the sub-notebook “%s” could not be created.") % path.get_base_dir())
		r = await _call(req_create(_port, _token(), fid, title, str(sp["body"])))
	else:
		r = await _call(req_update(_port, _token(), remote_id, title, str(sp["body"])))
	if not r["ok"] or not (r["data"] is Dictionary):
		return fail(r["error"] if not r["ok"] else I18n.t("Unexpected response from Joplin."))
	var d: Dictionary = r["data"]
	var id := str(d.get("id", remote_id))
	_parents[id] = fid
	var folder := str(_paths.get(fid, ""))
	var file := SyncLayout.clean(title) + ".md"
	return {"ok": true, "error": "", "remote_id": id, "path": file if folder.is_empty() else folder + "/" + file, "mtime": int(float(d.get("updated_time", 0)) / 1000.0)}


## Moves the note into the sub-notebook named by the directory of `new_path` (the title is set by write()).
func move(remote_id: String, new_path: String) -> Dictionary:
	var fid: String = await _ensure_folder(new_path.get_base_dir())
	if fid.is_empty():
		return fail(I18n.t("Joplin: the sub-notebook “%s” could not be created.") % new_path.get_base_dir())
	var want := SyncLayout.clean_folder(new_path.get_base_dir())
	var have := str(_paths.get(fid, ""))
	if have != want and have.to_lower() == want.to_lower():
		# the folder was renamed only in its case: notebooks are found case-insensitively, so rename them
		var err: String = await _rename_case(have, want)
		if not err.is_empty():
			return fail(err)
	if str(_parents.get(remote_id, "")) != fid:
		var r := await _call(req_move(_port, _token(), remote_id, fid))
		if not r["ok"]:
			return fail(r["error"])
		_parents[remote_id] = fid
	return {"ok": true, "error": "", "remote_id": remote_id, "path": new_path}


## Renames the sub-notebooks along `have` whose names differ from `want` only in case. -> "" or an error.
func _rename_case(have: String, want: String) -> String:
	var hs := have.split("/", false)
	var ws := want.split("/", false)
	for i in mini(hs.size(), ws.size()):
		if hs[i] == ws[i]:
			continue
		var old_path := ("/".join(ws.slice(0, i)) + "/" + hs[i]) if i > 0 else hs[i]
		var id := str(_ids.get(old_path.to_lower(), ""))
		if id.is_empty():
			return I18n.t("Joplin: the sub-notebook “%s” could not be created.") % want
		var r := await _call(req_rename_folder(_port, _token(), id, ws[i]))
		if not r["ok"]:
			return str(r["error"])
		var new_path := "/".join(ws.slice(0, i + 1))
		for nid in _paths.keys():
			var p := str(_paths[nid])
			if p.to_lower() == old_path.to_lower() or p.to_lower().begins_with(old_path.to_lower() + "/"):
				_paths[nid] = new_path + p.substr(old_path.length())
		_set_tree(_paths)
	return ""


## Deleting a note never deletes its resources: other notes may still show them (Joplin cleans up resources nobody
## refers to by itself).
func delete(remote_id: String) -> Dictionary:
	var r := await _call(req_delete(_port, _token(), remote_id))
	if not r["ok"] and int(r["code"]) != 404:
		return fail(r["error"])
	return {"ok": true, "error": ""}

# ---------------------------------------------------------------- pictures (wave 9, syncimg; see SyncAttach)

## Pictures are Joplin RESOURCES: uploaded with POST /resources (multipart: the file as "data", properties as "props"),
## referenced in the note as ![caption](:/<resource id>) — what Joplin's own apps write — and fetched with
## GET /resources/:id/file. One resource can be shown by many notes (shared).
func attachment_caps() -> Dictionary:
	return {"kind": "id", "shared": true}


static func req_resource(port: int, token: String, resource_id: String) -> Dictionary:
	return {"url": url(port, "/resources/" + resource_id, token, {"fields": "id,title,filename,file_extension,mime,size,updated_time"}), "method": HTTPClient.METHOD_GET, "body": ""}


## Raw (binary) call. -> {ok, code, body, headers, error}. Overridden by tests.
func _raw(method: int, full_url: String, headers: Array = [], body: PackedByteArray = PackedByteArray()) -> Dictionary:
	return await SyncHttp.fetch_raw(full_url, method, headers, body, 120.0)


func put_attachment(_want: String, bytes: PackedByteArray, name: String, opts: Dictionary = {}) -> Dictionary:
	var err := {}
	var ready: bool = await _prepare(err)
	if not ready:
		return fail(str(err.get("error", I18n.t(NOT_RUNNING))))
	var parts := [
		{"name": "props", "text": JSON.stringify({"title": name, "filename": name})},
		{"name": "data", "filename": name, "content_type": str(opts.get("mime", "application/octet-stream")), "bytes": bytes},
	]
	var mp: Dictionary = await SyncAttach.off_main(func() -> Dictionary: return SyncHttp.multipart(parts))     # copies the bytes off the main thread
	var r: Dictionary = await _raw(HTTPClient.METHOD_POST, url(_port, "/resources", _token()), ["Content-Type: " + str(mp["content_type"])], mp["body"])
	var data: Variant = SyncHttp.json(r)
	if not r.get("ok", false) or not (data is Dictionary) or str(data.get("id", "")).is_empty():
		var code := int(r.get("code", 0))
		return fail(error_message(code, data, str(r.get("error", ""))) if not r.get("ok", false) else I18n.t("Unexpected response from Joplin."), {"skip": code == 413})
	return {"ok": true, "error": "", "ref": str(data["id"]).to_lower(), "rev": str(data.get("updated_time", ""))}


func get_attachment(ref: String) -> Dictionary:
	var err := {}
	var ready: bool = await _prepare(err)
	if not ready:
		return fail(str(err.get("error", I18n.t(NOT_RUNNING))))
	var meta := await _call(req_resource(_port, _token(), ref))
	if not meta["ok"]:
		return fail(meta["error"], {"missing": int(meta["code"]) == 404})
	var d: Dictionary = meta["data"] if meta["data"] is Dictionary else {}
	var name := str(d.get("filename", ""))
	if not SyncAttach.is_image_name(name):
		name = str(d.get("title", ""))
	if not SyncAttach.is_image_name(name):
		var ext := str(d.get("file_extension", "")).to_lower()
		if not SyncAttach.IMAGE_EXTS.has(ext):
			return fail(I18n.t("Not a supported picture – only pictures are synced."), {"missing": true})
		name = (name if not name.is_empty() else ref) + "." + ext
	var f: Dictionary = await _raw(HTTPClient.METHOD_GET, url(_port, "/resources/%s/file" % ref, _token()))
	if not f.get("ok", false):
		return fail(error_message(int(f.get("code", 0)), null, str(f.get("error", ""))), {"missing": int(f.get("code", 0)) == 404})
	return {"ok": true, "error": "", "bytes": f["body"], "name": name, "rev": str(d.get("updated_time", ""))}
