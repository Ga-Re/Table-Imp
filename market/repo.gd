class_name MarketRepo
extends RefCounted
## A GitHub repository (or a folder of one) full of source files: every .json in it becomes a source, loose entries are
## collected in one source named after the repository. One request to the GitHub API lists all files, the files come from
## raw.githubusercontent.com. Read-only copies in <workspace>/market/sources/<repo id>/; "Update" fetches changed files.
##
## Record in sources.json: {id, name, owner, repo, branch ("" = default), path ("" = everything), updated (unix), files: {path: sha}}

const MAX_FILES := 300
const MAX_BYTES := 1024 * 1024
const AUTO_UPDATE := 86400
const LOOSE := "entries"                 # file name of the collected loose entries


## "owner/repo", "https://github.com/owner/repo", "…/tree/branch/folder", "…/blob/branch/file.json" -> record or {}.
static func parse_address(text: String) -> Dictionary:
	var t := text.strip_edges().trim_suffix("/")
	t = t.get_slice("?", 0).get_slice("#", 0)
	for p: String in ["https://", "http://", "www."]:
		t = t.trim_prefix(p)
	if t.begins_with("github.com/"):
		t = t.trim_prefix("github.com/")
	elif t.contains(".") and t.get_slice("/", 0).contains("."):
		return {}                          # another website
	var parts := t.split("/", false)
	if parts.size() < 2:
		return {}
	var ok := RegEx.create_from_string("^[A-Za-z0-9_.-]+$")
	var owner := parts[0]
	var repo := parts[1].trim_suffix(".git")
	if ok.search(owner) == null or ok.search(repo) == null or repo in [".", ".."] or owner in [".", ".."]:
		return {}
	var rec := {"owner": owner, "repo": repo, "branch": "", "path": "", "updated": 0, "files": {}}
	if parts.size() > 3 and parts[2] in ["tree", "blob"]:
		rec["branch"] = parts[3].uri_decode()
		rec["path"] = "/".join(parts.slice(4)).uri_decode()
	elif parts.size() > 2:
		rec["path"] = "/".join(parts.slice(2)).uri_decode()
	rec["name"] = "%s/%s" % [owner, repo] + ("" if str(rec["path"]).is_empty() else "/" + str(rec["path"]))
	rec["id"] = "gh-" + Store.slugify(str(rec["name"]), 60)
	return rec


static func ref(rec: Dictionary) -> String:
	return str(rec.get("branch", "")) if not str(rec.get("branch", "")).is_empty() else "HEAD"


static func list_url(rec: Dictionary) -> String:
	return "https://api.github.com/repos/%s/%s/git/trees/%s?recursive=1" % [rec["owner"], rec["repo"], ref(rec).uri_encode()]


static func raw_url(rec: Dictionary, path: String) -> String:
	var p := PackedStringArray()
	for part in path.split("/"):
		p.append(part.uri_encode())
	return "https://raw.githubusercontent.com/%s/%s/%s/%s" % [rec["owner"], rec["repo"], ref(rec).uri_encode(), "/".join(p)]


## {path: sha} of the JSON files below the record's folder. `truncated` tells when GitHub or the limit cut the list.
static func parse_tree(rec: Dictionary, data: Variant) -> Dictionary:
	var out := {"files": {}, "truncated": false, "error": ""}
	if not (data is Dictionary) or not ((data as Dictionary).get("tree") is Array):
		out["error"] = I18n.t("GitHub sent no file list.")
		return out
	out["truncated"] = bool((data as Dictionary).get("truncated", false))
	var base := str(rec.get("path", ""))
	for f: Variant in data["tree"]:
		if not (f is Dictionary) or str(f.get("type", "")) != "blob":
			continue
		var p := str(f.get("path", ""))
		if p.get_extension().to_lower() != "json" or Store.i(f.get("size", 0)) > MAX_BYTES or p.get_file().begins_with("."):
			continue
		if p.get_file() in ["package.json", "package-lock.json", "tsconfig.json"]:
			continue
		if not base.is_empty() and p != base and not p.begins_with(base + "/"):
			continue
		if (out["files"] as Dictionary).size() >= MAX_FILES:
			out["truncated"] = true
			break
		out["files"][p] = str(f.get("sha", ""))
	return out


## Fetch the repository and write its sources. -> {ok, error, sources (count), entries (loose), skipped: [texts], truncated}
## Nothing is changed when the list cannot be loaded.
static func update(rec: Dictionary) -> Dictionary:
	var out := {"ok": false, "error": "", "sources": 0, "entries": 0, "skipped": [], "truncated": false}
	var res := await MarketListing.fetch_text(list_url(rec), ["Accept: application/vnd.github+json"], 0, true)
	if not bool(res["ok"]) or bool(res.get("stale", false)):
		var code := Store.i(res.get("code", 0))
		out["error"] = I18n.t("The repository was not found. Is it public?") if code == 404 else (I18n.t("GitHub allows no more requests right now. Please try again in an hour.") if code in [403, 429] else (str(res["error"]) if not str(res["error"]).is_empty() else I18n.t("No connection.")))
		return out
	var json := JSON.new()
	var tree := parse_tree(rec, json.data if json.parse(str(res["text"])) == OK else null)
	if not str(tree["error"]).is_empty():
		out["error"] = tree["error"]
		return out
	out["truncated"] = tree["truncated"]
	var texts := {}
	for p: String in tree["files"]:
		# unchanged files (same sha) come from the cache
		var same := str((rec.get("files", {}) as Dictionary).get(p, "")) == str(tree["files"][p])
		var r := await MarketListing.fetch_text(raw_url(rec, p), [], 10 * 365 * 86400 if same else 0, not same, 150)
		if bool(r["ok"]):
			texts[p] = str(r["text"])
		else:
			(out["skipped"] as Array).append("%s: %s" % [p, r["error"]])
	if texts.is_empty() and not (tree["files"] as Dictionary).is_empty():
		out["error"] = I18n.t("None of the files could be loaded.")
		return out
	var docs := build(rec, texts, out["skipped"])
	if docs.is_empty():
		out["error"] = I18n.t("The repository contains no marketplace files (.json).") if (out["skipped"] as Array).is_empty() else "%s\n%s" % [I18n.t("The repository contains no usable marketplace files."), "\n".join(PackedStringArray((out["skipped"] as Array).slice(0, 5)))]
		return out
	write(rec, docs)
	rec["updated"] = int(Time.get_unix_time_from_system())
	rec["files"] = tree["files"]
	for id: String in docs:
		if id.ends_with("--" + LOOSE):
			out["entries"] = (docs[id]["entries"] as Array).size()
		else:
			out["sources"] = int(out["sources"]) + 1
	out["ok"] = true
	return out


## {source id: file content} from the texts of the repository. Ids carry the repository, so a file can never take the
## place (and the stored API key) of another source.
static func build(rec: Dictionary, texts: Dictionary, skipped: Array = []) -> Dictionary:
	var docs := {}
	var loose: Array = []
	var paths: Array = texts.keys()
	paths.sort()
	for p: String in paths:
		var json := JSON.new()
		if json.parse(str(texts[p])) != OK:
			skipped.append("%s: %s" % [p, I18n.t("not valid JSON (line %d)") % (json.get_error_line() + 1)])
			continue
		var data: Variant = json.data
		var url := raw_url(rec, p)
		if data is Array or (data is Dictionary and MarketSourceFile.is_entry(data)):
			for e: Variant in (data if data is Array else [data]):
				if e is Dictionary and MarketSourceFile.is_entry(e):
					loose.append(_absolute(e, url))
			continue
		var id := "%s--%s" % [rec["id"], Store.slugify(p.trim_suffix(".json").trim_prefix(str(rec.get("path", "")) + "/"), 60)]
		var s := MarketSourceFile.from_doc(data, {"id": id, "name": p.get_file().get_basename(), "file_url": url, "trusted": false})
		if s.has("error"):
			skipped.append("%s: %s" % [p, s["error"]])
			continue
		var doc: Dictionary = (data as Dictionary).duplicate(true)
		doc["id"] = id
		doc["file_url"] = url
		docs[id] = doc
	if not loose.is_empty():
		var id := "%s--%s" % [rec["id"], LOOSE]
		docs[id] = {"dmc_source": 1, "id": id, "name": str(rec["name"]), "link": "https://github.com/%s/%s" % [rec["owner"], rec["repo"]], "entries": loose}
	return docs


## Loose entries of different folders end up in one source: their relative links are resolved now.
static func _absolute(e: Dictionary, base: String) -> Dictionary:
	var p := e.duplicate(true)
	for k: String in ["image", "thumbnail_url", "link", "page_url", "manifest"]:
		if p.get(k) is String and not str(p[k]).is_empty():
			p[k] = MarketAdapters._abs(base, str(p[k]))
	for k: String in ["images", "previews", "preview_urls"]:
		if p.get(k) is Array:
			p[k] = (p[k] as Array).map(func(u: Variant) -> Variant: return MarketAdapters._abs(base, str(u)))
	for k: String in ["download", "downloads"]:
		if p.get(k) is String:
			p[k] = MarketAdapters._abs(base, str(p[k]))
		elif p.get(k) is Dictionary and (p[k] as Dictionary).has("url"):
			p[k]["url"] = MarketAdapters._abs(base, str(p[k]["url"]))
		elif p.get(k) is Array:
			p[k] = (p[k] as Array).map(func(x: Variant) -> Variant:
				if x is Dictionary and (x as Dictionary).has("url"):
					x["url"] = MarketAdapters._abs(base, str(x["url"]))
					return x
				return MarketAdapters._abs(base, x) if x is String else x)
	return p


static func dir_of(rec: Dictionary) -> String:
	return MarketSources.dir().path_join(str(rec["id"]))


static func write(rec: Dictionary, docs: Dictionary) -> void:
	var d := dir_of(rec)
	Store.ensure_dir(d)
	for f in DirAccess.get_files_at(d):
		if f.ends_with(".json") and not docs.has(f.get_basename()):
			DirAccess.remove_absolute(d.path_join(f))      # a copy of a file that is no longer in the repository
	for id: String in docs:
		Store.write_json(d.path_join(id + ".json"), docs[id])
