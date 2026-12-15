extends GitHubProvider
## Wave 9 (syncimg): BINARY-safe copy of tests/notesgap_github_fake.gd (pictures): blobs and files are PackedByteArray,
## blob SHAs are real git SHAs (GitHubProvider.blob_sha). Original header:
## Wave 8 (notesgap): GitHubProvider whose _call() is answered by an in-memory git repository with the REST
## endpoints the provider uses: repos, git/ref, git/trees (recursive listing, create with base_tree, sha null =
## delete), git/blobs (read / create), git/commits (create / read), PATCH git/refs (non-forced: "not a fast forward"
## when the branch moved), contents GET/PUT (empty repository bootstrap). Used by notesgap_test and
## notesync_github_test.
##
## `files` is the live branch content (full repo path -> text). A test may change it directly to simulate a push
## from elsewhere (github.dev, a phone): the next API call turns that into a commit, so the branch head moves.

var files := {}               # full repo path -> PackedByteArray (branch head)
var calls: Array[String] = []
var commits := 0              # commits that reached the branch (ours + simulated pushes from elsewhere)
var our_commits := 0          # commits made by the provider
var messages: Array[String] = []
var private := true
var empty_repo := false
var big_reads := 0            # blob reads of contents above 1 MB
var fail_next_ref := false    # refuse the next ref update as if someone pushed meanwhile

var _blobs := {}              # sha -> PackedByteArray
var _trees := {}              # tree sha -> {path: blob sha}
var _commit_db := {}          # commit sha -> {tree, parents, message}
var _head_commit := ""
var _head_files := {}         # path -> bytes at _head_commit
var blob_posts := 0           # POST /git/blobs (uploads)
var blob_reads := 0           # GET /git/blobs (downloads)
var _n := 0


func _init(cfg: Dictionary = {}) -> void:
	var c := {"repo": "https://github.com/gm/notizen.git", "token": "github_pat_x", "dir": "Kampagne"}
	c.merge(cfg, true)
	super(c)


static func sha(data: PackedByteArray) -> String:
	return GitHubProvider.blob_sha(data)


func text_of(path: String) -> String:
	return (files.get(path, PackedByteArray()) as PackedByteArray).get_string_from_utf8()


func set_text(path: String, text: String) -> void:
	files[path] = text.to_utf8_buffer()


func _tree_of(map: Dictionary) -> String:
	var keys := map.keys()
	keys.sort()
	var parts := PackedStringArray()
	for k in keys:
		parts.append("%s=%s" % [k, sha(map[k])])
	var t := ("tree:" + "\n".join(parts)).sha1_text()
	var entry := {}
	for k in map:
		entry[k] = sha(map[k])
		_blobs[entry[k]] = map[k]
	_trees[t] = entry
	return t


func _new_commit(tree: String, parents: Array, message: String) -> String:
	_n += 1
	var c := ("commit:%s:%s:%d" % [tree, ",".join(PackedStringArray(parents)), _n]).sha1_text()
	_commit_db[c] = {"tree": tree, "parents": parents, "message": message}
	return c


## A direct change of `files` by the test = a push from elsewhere.
func _sync_external() -> void:
	if empty_repo:
		if files.is_empty():
			return
		empty_repo = false
	if _head_commit.is_empty() or _fp(files) != _fp(_head_files):
		_head_commit = _new_commit(_tree_of(files), [_head_commit] if not _head_commit.is_empty() else [], "edit elsewhere")
		_head_files = files.duplicate()
		commits += 1


static func _fp(map: Dictionary) -> String:
	var keys := map.keys()
	keys.sort()
	var parts := PackedStringArray()
	for k in keys:
		parts.append("%s=%s" % [k, sha(map[k])])
	return "\n".join(parts)


func _files_of_tree(t: String) -> Dictionary:
	var out := {}
	var entry: Dictionary = _trees.get(t, {})
	for p in entry:
		out[p] = _blobs[entry[p]]
	return out


func ok(data: Variant, code: int = 200) -> Dictionary:
	return {"ok": true, "code": code, "data": data, "error": ""}


func err(code: int, message: String) -> Dictionary:
	return {"ok": false, "code": code, "data": {"message": message}, "error": GitHubProvider.error_message(code, {"message": message})}


func _call(method: int, path: String, body: Variant = null) -> Dictionary:
	calls.append("%d %s" % [method, path])
	_sync_external()
	var R := "/repos/gm/notizen"
	if path == R:
		return ok({"default_branch": "main", "private": private, "permissions": {"push": true}})
	if path == R + "/git/ref/heads/main":
		if empty_repo or _head_commit.is_empty():
			return err(409, "Git Repository is empty.")
		return ok({"ref": "refs/heads/main", "object": {"sha": _head_commit, "type": "commit"}})
	if path.begins_with(R + "/git/trees/") and method == HTTPClient.METHOD_GET:
		var id := path.substr((R + "/git/trees/").length()).get_slice("?", 0)
		var t := str(_commit_db[id]["tree"]) if _commit_db.has(id) else id
		if not _trees.has(t):
			return err(404, "Not Found")
		var tree: Array = []
		var dirs := {}
		for p in _trees[t]:
			tree.append({"path": p, "type": "blob", "mode": "100644", "sha": _trees[t][p]})
			var d := str(p).get_base_dir()
			while not d.is_empty():
				dirs[d] = true
				d = d.get_base_dir()
		for d in dirs:
			tree.append({"path": d, "type": "tree", "mode": "040000", "sha": "t"})
		return ok({"sha": t, "tree": tree, "truncated": false})
	if path.begins_with(R + "/git/blobs/") and method == HTTPClient.METHOD_GET:
		var b := path.substr((R + "/git/blobs/").length())
		if not _blobs.has(b):
			return err(404, "Not Found")
		var data: PackedByteArray = _blobs[b]
		blob_reads += 1
		if data.size() > 1_000_000:
			big_reads += 1
		var b64 := Marshalls.raw_to_base64(data)
		return ok({"sha": b, "encoding": "base64", "size": data.size(), "content": b64.substr(0, 60) + "\n" + b64.substr(60)})
	if path == R + "/git/blobs" and method == HTTPClient.METHOD_POST:
		if empty_repo or _head_commit.is_empty():
			return err(409, "Git Repository is empty.")
		var data := Marshalls.base64_to_raw(str(body["content"]))
		blob_posts += 1
		_blobs[sha(data)] = data
		return ok({"sha": sha(data)}, 201)
	if path == R + "/git/trees" and method == HTTPClient.METHOD_POST:
		var base := _files_of_tree(str(body.get("base_tree", "")))
		for e: Dictionary in body["tree"]:
			var p := str(e["path"])
			if e["sha"] == null:
				if not base.has(p):
					return err(422, "GitRPC::BadObjectState")          # like GitHub: deleting a missing path fails
				base.erase(p)
			else:
				if not _blobs.has(str(e["sha"])):
					return err(422, "tree.sha %s is not a valid blob" % e["sha"])
				base[p] = _blobs[str(e["sha"])]
		return ok({"sha": _tree_of(base)}, 201)
	if path == R + "/git/commits" and method == HTTPClient.METHOD_POST:
		if not _trees.has(str(body["tree"])):
			return err(422, "Tree SHA does not exist")
		messages.append(str(body["message"]))
		return ok({"sha": _new_commit(str(body["tree"]), body["parents"], str(body["message"]))}, 201)
	if path.begins_with(R + "/git/commits/") and method == HTTPClient.METHOD_GET:
		var c := path.substr((R + "/git/commits/").length())
		if not _commit_db.has(c):
			return err(404, "Not Found")
		return ok({"sha": c, "tree": {"sha": _commit_db[c]["tree"]}})
	if path == R + "/git/refs/heads/main" and method == HTTPClient.METHOD_PATCH:
		var c := str(body["sha"])
		if fail_next_ref or not _commit_db.has(c) or (not bool(body.get("force", false)) and not (_commit_db[c]["parents"] as Array).has(_head_commit)):
			fail_next_ref = false
			return err(422, "Update is not a fast forward")
		_head_commit = c
		_head_files = _files_of_tree(str(_commit_db[c]["tree"]))
		files = _head_files.duplicate()
		commits += 1
		our_commits += 1
		return ok({"object": {"sha": c}})
	if path.begins_with(R + "/contents/"):
		var p := path.substr((R + "/contents/").length()).get_slice("?", 0).uri_decode()
		if method == HTTPClient.METHOD_GET:
			if not files.has(p):
				return err(404, "Not Found")
			return ok({"encoding": "base64", "sha": sha(files[p]), "content": Marshalls.raw_to_base64(files[p])})
		if method == HTTPClient.METHOD_PUT:
			if files.has(p) and str(body.get("sha", "")) != sha(files[p]):
				return err(409, "sha mismatch")
			files[p] = Marshalls.base64_to_raw(str(body["content"]))
			messages.append(str(body["message"]))
			empty_repo = false
			_head_commit = _new_commit(_tree_of(files), [_head_commit] if not _head_commit.is_empty() else [], str(body["message"]))
			_head_files = files.duplicate()
			commits += 1
			our_commits += 1
			return ok({"content": {"sha": sha(files[p])}}, 201)
	return err(404, "Not Found")
