class_name PkgPublish
extends RefCounted
## Publish a package (.timp) in one of the user's public GitHub repositories (Settings → Developer):
##   * every package version is a release (tag "<package id>-v<version>") with the .timp attached (and its cover picture)
##   * index.json in the repository lists all packages with version, download, size and sha256 — a marketplace source:
##     others add the repository by its link, or find it in the list of repositories with the topic TOPIC
##   * a new repository is made public, with a README, and gets the topic
## Official packages (official-packages/ of the app's own repository) are never published from here.

const TOPIC := "table-imp-packages"
const INDEX := "index.json"
const DEFAULT_REPO := "table-imp-packages"
const OFFICIAL_REPO := "ga-re/table-imp"


static func tag_of(id: String, version: String) -> String:
	return "%s-v%s" % [Store.slugify(id, 60), Store.slugify(version, 30).replace("-", ".") if not version.is_empty() else "1"]


static func asset_name(m: Dictionary) -> String:
	var base := Store.slugify(str(m.get("title", m.get("id", "package"))), 60)
	return "%s-%s.%s" % [base if not base.is_empty() else "package", Store.slugify(str(m.get("version", "1")), 30), DmcPack.EXT]


static func licence_of(m: Dictionary) -> String:
	var l: Variant = m.get("license", {})
	if l is Dictionary:
		return str(l.get("spdx", "")) if not str(l.get("spdx", "")).is_empty() else str(l.get("name", ""))
	return str(l)


## The index entry of a published package version.
static func entry_of(m: Dictionary, release_url: String, file: Dictionary, cover_url: String = "") -> Dictionary:
	var tags: Array = []
	for area: Variant in (m.get("counts", {}) as Dictionary).keys() if m.get("counts") is Dictionary else []:
		tags.append(str(area))
	var e := {"title": str(m.get("title", "")), "type": "timp", "package_id": str(m.get("id", "")), "version": str(m.get("version", "")),
		"author": str(m.get("author", "")), "description": str(m.get("description", "")), "license": licence_of(m),
		"attribution": str(m.get("attribution", "")), "tags": tags, "link": release_url, "updated": Time.get_date_string_from_system(),
		"download": {"url": str(file["url"]), "label": str(file["name"]), "size": int(file["size"]), "sha256": str(file["sha256"])}}
	if not cover_url.is_empty():
		e["image"] = cover_url
	return e


## index.json with `entry` in it (an older version of the same package is replaced). `index` = the current file or null.
static func merge_index(index: Variant, entry: Dictionary, owner: String, repo: String) -> Dictionary:
	var d: Dictionary = (index as Dictionary).duplicate(true) if index is Dictionary else {}
	if not d.has("dmc_source"):
		d["dmc_source"] = 1
	if str(d.get("name", "")).is_empty():
		d["name"] = "%s – Table Imp packages" % owner
	if str(d.get("link", "")).is_empty():
		d["link"] = "https://github.com/%s/%s" % [owner, repo]
	if str(d.get("description", "")).is_empty():
		d["description"] = "Packages for Table Imp: monsters, NPCs, characters, tables, worlds and adventures."
	if str(d.get("author", "")).is_empty():
		d["author"] = owner
	d["free"] = true
	var list: Array = (d.get("entries", []) as Array).filter(func(e: Variant) -> bool:
		return not (e is Dictionary and str((e as Dictionary).get("package_id", "")) == str(entry["package_id"])))
	list.insert(0, entry)
	d["entries"] = list
	return d


## Publish the package file `path` (await). target: {repo: "owner/name"} or {create: "name", description}.
## on_step(text) reports progress (English, translated where shown).
## -> {ok, error (English), release_url, repo_url, repo, warnings: [English]}
static func publish(path: String, target: Dictionary, on_step: Callable = Callable()) -> Dictionary:
	var out := {"ok": false, "error": "", "release_url": "", "repo_url": "", "repo": "", "warnings": []}
	var step := func(t: String) -> void:
		if on_step.is_valid():
			on_step.call(t)
	if not GitHubAccount.connected():
		out["error"] = "Connect GitHub first (Settings → Developer)."
		return out
	var pack := DmcPack.open_pack(path)
	if not bool(pack.get("ok", false)):
		out["error"] = str(pack.get("error", "This is not a package."))
		return out
	var m: Dictionary = pack["manifest"]
	var bytes := FileAccess.get_file_as_bytes(path)
	# ---- the repository
	var repo := str(target.get("repo", "")).strip_edges()
	if not str(target.get("create", "")).strip_edges().is_empty():
		step.call("Making the repository …")
		var name := Store.slugify(str(target["create"]), 90)
		var r: Dictionary = await GitHubAccount.call_api(HTTPClient.METHOD_POST, "/user/repos",
			{"name": name, "description": str(target.get("description", "Packages for Table Imp")), "private": false, "auto_init": true, "has_wiki": false})
		if not bool(r["ok"]):
			out["error"] = "A repository with this name exists already. Choose it in the list." if int(r["code"]) == 422 else str(r["error"])
			return out
		repo = str((r["data"] as Dictionary).get("full_name", ""))
		await _readme(repo)
	if repo.to_lower() == OFFICIAL_REPO:
		out["error"] = "Official packages are not published from the app."
		return out
	if repo.count("/") != 1:
		out["error"] = "Choose a repository."
		return out
	out["repo"] = repo
	out["repo_url"] = "https://github.com/" + repo
	var owner := repo.get_slice("/", 0)
	var rname := repo.get_slice("/", 1)
	# ---- the topic (findable in the marketplace); without the right to change it the package is still published
	step.call("Marking the repository for Table Imp …")
	var tp: Dictionary = await GitHubAccount.call_api(HTTPClient.METHOD_GET, "/repos/%s/topics" % repo)
	var names: Array = ((tp["data"] as Dictionary).get("names", []) as Array) if bool(tp["ok"]) and tp["data"] is Dictionary else []
	var topic_ok := bool(tp["ok"]) and names.has(TOPIC)
	if bool(tp["ok"]) and not names.has(TOPIC):        # (a PUT replaces all topics: only with the list GitHub gave)
		topic_ok = bool((await GitHubAccount.call_api(HTTPClient.METHOD_PUT, "/repos/%s/topics" % repo, {"names": names + [TOPIC]}))["ok"])
	if not topic_ok:
		(out["warnings"] as Array).append(I18n.t("The repository could not get the topic “%s”, so it is not in the list of package repositories. Others can still add it by its link.") % TOPIC)
	# ---- the package list: read (and checked) before anything is made, so that a file that is no package list is never replaced
	var cur: Dictionary = await GitHubAccount.call_api(HTTPClient.METHOD_GET, "/repos/%s/contents/%s" % [repo, INDEX])
	var index: Variant = null
	var sha := ""
	if bool(cur["ok"]) and cur["data"] is Dictionary:
		sha = str(cur["data"].get("sha", ""))
		index = JSON.parse_string(Marshalls.base64_to_utf8(str(cur["data"].get("content", "")).replace("\n", "")))
		if not (index is Dictionary) or not ((index as Dictionary).has("dmc_source") or (index as Dictionary).get("entries") is Array):
			out["error"] = "This repository has an index.json that is no Table Imp package list. Choose another repository or a new one."
			return out
	elif int(cur["code"]) != 404:
		out["error"] = str(cur["error"])
		return out
	# ---- the release
	var tag := tag_of(str(m.get("id", "")), str(m.get("version", "")))
	var exists: Dictionary = await GitHubAccount.call_api(HTTPClient.METHOD_GET, "/repos/%s/releases/tags/%s" % [repo, tag.uri_encode()])
	if bool(exists["ok"]):
		out["error"] = "This version is already published. Build a new version of the package first."
		return out
	step.call("Making the release …")
	var notes := str(m.get("changes", "")).strip_edges()
	var body := "%s\n\n%s" % [str(m.get("description", "")).strip_edges(), ("### What's new\n" + notes) if not notes.is_empty() else ""]
	body += "\n\nA package for Table Imp (`.%s`). Add this repository as a marketplace source, or download the file and drop it into the app." % DmcPack.EXT
	var rel: Dictionary = await GitHubAccount.call_api(HTTPClient.METHOD_POST, "/repos/%s/releases" % repo,
		{"tag_name": tag, "name": "%s %s" % [str(m.get("title", "")), str(m.get("version", ""))], "body": body.strip_edges(), "draft": false, "prerelease": false})
	if not bool(rel["ok"]):
		out["error"] = str(rel["error"])
		return out
	var release: Dictionary = rel["data"]
	var upload := str(release.get("upload_url", "")).get_slice("{", 0)
	step.call("Uploading the package …")
	var file_name := asset_name(m)
	var up: Dictionary = await GitHubAccount.call_api(HTTPClient.METHOD_POST, "%s?name=%s" % [upload, file_name.uri_encode()], bytes, "application/octet-stream")
	if not bool(up["ok"]):
		await _undo_release(repo, int(release.get("id", 0)), tag)
		out["error"] = str(up["error"])
		return out
	var cover_url := ""
	var cover := str(m.get("cover", ""))
	if not cover.is_empty() and (pack["files"] as DmcPack.Files).has_file(cover):
		var ext := cover.get_extension().to_lower()
		var mime := "image/png" if ext == "png" else ("image/webp" if ext == "webp" else "image/jpeg")
		var cv: Dictionary = await GitHubAccount.call_api(HTTPClient.METHOD_POST, "%s?name=%s" % [upload, ("%s-cover.%s" % [file_name.get_basename(), ext]).uri_encode()], (pack["files"] as DmcPack.Files).bytes(cover), mime)
		if bool(cv["ok"]) and cv["data"] is Dictionary:
			cover_url = str((cv["data"] as Dictionary).get("browser_download_url", ""))
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	var file := {"url": str((up["data"] as Dictionary).get("browser_download_url", "")), "name": file_name, "size": bytes.size(), "sha256": ctx.finish().hex_encode()}
	# ---- index.json
	step.call("Updating the package list …")
	var doc := merge_index(index, entry_of(m, str(release.get("html_url", "")), file, cover_url), owner, rname)
	var put_body := {"message": "Table Imp: %s %s" % [str(m.get("title", "")), str(m.get("version", ""))],
		"content": Marshalls.utf8_to_base64(JSON.stringify(doc, "\t") + "\n")}
	if not sha.is_empty():
		put_body["sha"] = sha
	var saved: Dictionary = await GitHubAccount.call_api(HTTPClient.METHOD_PUT, "/repos/%s/contents/%s" % [repo, INDEX], put_body)
	if not bool(saved["ok"]):
		await _undo_release(repo, int(release.get("id", 0)), tag)
		out["error"] = str(saved["error"])
		return out
	out["ok"] = true
	out["release_url"] = str(release.get("html_url", ""))
	return out


static func _undo_release(repo: String, id: int, tag: String) -> void:
	if id > 0:
		await GitHubAccount.call_api(HTTPClient.METHOD_DELETE, "/repos/%s/releases/%d" % [repo, id])
	await GitHubAccount.call_api(HTTPClient.METHOD_DELETE, "/repos/%s/git/refs/tags/%s" % [repo, tag.uri_encode()])


## A new repository: a README that says what it is and how to use it.
static func _readme(repo: String) -> void:
	var cur: Dictionary = await GitHubAccount.call_api(HTTPClient.METHOD_GET, "/repos/%s/contents/README.md" % repo)
	var text := """# %s

Packages for [Table Imp](https://github.com/Ga-Re/Table-Imp), a desktop tool for Game Masters who play at the table with a TV.

**Use them:** in Table Imp open *Marketplace → Sources → Add source* and enter `%s` – or download a `.timp` file from the
[releases](https://github.com/%s/releases) and drop it into the app.

`index.json` lists every package with its version, licence and download.
""" % [repo.get_slice("/", 1), repo, repo]
	var body := {"message": "Table Imp: README", "content": Marshalls.utf8_to_base64(text)}
	if bool(cur["ok"]) and cur["data"] is Dictionary:
		body["sha"] = str(cur["data"].get("sha", ""))
	await GitHubAccount.call_api(HTTPClient.METHOD_PUT, "/repos/%s/contents/README.md" % repo, body)


## Repositories with the topic, for the marketplace (await, no account needed). -> [{repo, description, stars, updated}]
static func find_repositories() -> Array:
	var res: Dictionary = await SyncHttp.fetch_raw("https://api.github.com/search/repositories?q=topic:%s&sort=updated&per_page=50" % TOPIC,
		HTTPClient.METHOD_GET, ["Accept: application/vnd.github+json", "X-GitHub-Api-Version: " + GitHubAccount.API_VERSION], PackedByteArray(), 30.0)
	var out: Array = []
	var d: Variant = SyncHttp.json(res)
	if bool(res["ok"]) and d is Dictionary:
		for x: Variant in (d as Dictionary).get("items", []):
			if x is Dictionary and str(x.get("full_name", "")).to_lower() != OFFICIAL_REPO:
				out.append({"repo": str(x.get("full_name", "")), "description": str(x.get("description", "")) if x.get("description") != null else "",
					"stars": int(x.get("stargazers_count", 0)), "updated": str(x.get("pushed_at", "")).left(10)})
	return out
