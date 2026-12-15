extends Node
## Marketplace rebuild M1: one file per source, entries / defaults / rules, migration, GitHub repositories (offline).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/market_sources_test.gd

var failures := 0
var _net: Dictionary = {}                # url -> text
var _asked: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func _fetch(url: String, _opts: Dictionary) -> Dictionary:
	_asked.append(url)
	await get_tree().process_frame
	if _net.has(url):
		return {"ok": true, "code": 200, "headers": {}, "body": str(_net[url]).to_utf8_buffer(), "error": ""}
	return {"ok": false, "code": 404, "headers": {}, "body": PackedByteArray(), "error": "HTTP 404"}


func reset() -> void:
	Store.remove_recursive(MarketSources.dir())
	if FileAccess.file_exists(MarketSources.path()):
		DirAccess.remove_absolute(MarketSources.path())


func run() -> void:
	MarketListing.http_fetch = _fetch
	MarketListing.offline = false
	test_round_trip()
	test_migration()
	test_files()
	test_examples()
	await test_entries()
	test_rules()
	test_repo_address()
	await test_repo()
	reset()
	MarketListing.http_fetch = Callable()
	MarketListing.offline = true
	print("market_sources_test: %d failure(s)" % failures)


## Every built-in source survives being written to its file and read again.
func test_round_trip() -> void:
	for d in MarketSources.defaults():
		var doc: Variant = JSON.parse_string(JSON.stringify(MarketSourceFile.to_doc(d)))
		var back := MarketSources.normalize(MarketSourceFile.from_doc(doc))
		var want: Dictionary = JSON.parse_string(JSON.stringify(MarketSources._compact(d)))
		var got: Dictionary = JSON.parse_string(JSON.stringify(MarketSources._compact(back)))
		want.erase("enabled")
		got.erase("enabled")
		if str(d["type"]) == "manual":
			want.erase("homepage")           # a bookmark's link is its address
			got.erase("homepage")
		for k: String in want:
			if want[k] != got.get(k):
				check(false, "round trip %s.%s: %s → %s" % [d["id"], k, str(want[k]).left(90), str(got.get(k)).left(90)])
		for k: String in got:
			check(want.has(k), "round trip %s: new field %s" % [d["id"], k])


func test_migration() -> void:
	reset()
	var mine := {"id": "mine", "name": "Mine", "type": "rss", "url": "https://x.org/feed", "license": {"name": "CC0"}, "content_types": ["map"], "enabled": false}
	Store.write_json(MarketSources.path(), {"version": 1, "seeded": MarketSources.defaults().map(func(d: Dictionary) -> String: return d["id"]), "sources": [mine]})
	var list := MarketSources.load_all()
	eq(list.map(func(s: Dictionary) -> String: return s["id"]), ["mine"], "migration: only the user's sources")
	check(FileAccess.file_exists(MarketSources.file_path("mine")), "migration: own file")
	check(FileAccess.file_exists(App.ws("market", "sources-v1.json")), "migration: the old list is kept")
	var again := MarketSources.load_all()
	eq([again.size(), again[0]["url"], again[0]["enabled"], again[0]["license"]["name"], again[0]["content_types"]], [1, "https://x.org/feed", false, "CC0", ["map"]], "migration: same source afterwards")
	var doc: Dictionary = Store.read_json(MarketSources.file_path("mine"), {})
	eq([doc["fetch"], doc["defaults"]], [{"type": "rss", "url": "https://x.org/feed"}, {"type": ["map"]}], "file: readable form")


func test_files() -> void:
	reset()
	var list := MarketSources.load_all()
	var n := MarketSources.defaults().size()
	eq(list.size(), n, "first start: built-in sources")
	# a file dropped into the folder by hand
	Store.write_text(MarketSources.dir().path_join("My shop.json"), "{\"name\": \"My shop\", \"link\": \"https://shop.example/\", \"license\": \"CC BY 4.0\", \"entries\": [{\"title\": \"Forest road\", \"type\": \"map\", \"download\": \"https://shop.example/a.zip\"}]}")
	Store.write_text(MarketSources.dir().path_join("broken.json"), "{ \"name\": ")
	list = MarketSources.load_all()
	var s := MarketSources.find(list, "My shop")
	eq([list.size(), s.get("type"), bool(s.get("enabled", false)), (s.get("license", {}) as Dictionary).get("spdx", "")], [n + 1, "entries", true, "CC-BY-4.0"], "a file put there by hand is a source")
	eq(MarketSources.problems.map(func(p: Array) -> String: return p[0]), ["broken.json"], "a broken file is reported")
	var time := FileAccess.get_modified_time(MarketSources.file_path("tabletop-audio"))
	# order and removal
	list.reverse()
	MarketSources.save_all(list)
	eq(MarketSources.load_all()[0]["id"], list[0]["id"], "order is kept")
	list.erase(MarketSources.find(list, "My shop"))
	list.erase(MarketSources.find(list, "kenney"))
	MarketSources.save_all(list)
	list = MarketSources.load_all()
	eq(list.size(), n - 1, "removed sources stay removed")
	check(FileAccess.file_exists(MarketSources.dir().path_join("broken.json")), "an unreadable file is never deleted")
	eq(FileAccess.get_modified_time(MarketSources.file_path("tabletop-audio")), time, "unchanged files are not rewritten")
	# import with a name that exists
	var tmp := App.cache_dir("market_sources_test").path_join("kenney.json")
	Store.write_json(tmp, {"id": "czepeku", "name": "Other", "link": "https://x.org"})
	eq(MarketSources.import_files([tmp, "/nowhere.json"]), {"added": ["Other"], "errors": ["nowhere.json: not valid JSON (line 1)"]}, "import: result")
	list = MarketSources.load_all()
	check(not MarketSources.find(list, "czepeku-2").is_empty() and str(MarketSources.find(list, "czepeku")["name"]) == "Czepeku", "import: never replaces another source")


## The example files of market/README.md are correct.
func test_examples() -> void:
	var s := MarketSources.read_file("res://market/examples/source.example.json")
	var p := MarketSourceFile.entry_packages(s)
	eq([s.get("type"), p.size(), p[1]["download_urls"].size(), p[1]["download_urls"][1]["requires_login"]], ["rss", 2, 2, true], "example: source")
	check(MarketSourceFile.is_entry(Store.read_json("res://market/examples/entry.example.json", {})), "example: entry")
	check(not AppLooks.read("res://market/examples/theme.example.json").has("error"), "example: colour scheme")
	check(not MarketSources.read_file("res://market/examples/dmc_index.example.json").has("error"), "example: package index as a source")


func test_entries() -> void:
	var s := MarketSources.normalize(MarketSourceFile.from_doc({"dmc_source": 1, "id": "e", "name": "Entries", "link": "https://x.org/", "license": "CC0", "author": "Me",
		"defaults": {"type": "map", "biome": "forest", "tags": ["hand-drawn"]},
		"unpack": [{"files": "*", "as": "map"}],
		"entries": [
			{"title": "Old road", "download": "files/road.zip", "image": "img/road.jpg"},
			{"title": "Deep cave", "type": "Karte", "link": "https://x.org/cave", "download": [{"url": "https://x.org/a.zip", "size": 5}, "https://x.org/b.zip"], "price": 3.5, "unpack": [{"files": "x/*", "as": "skip"}]},
			{"title": "Heroes", "type": ["token", "rubbish"], "biome": "Wüste", "tags": "a, b"},
			"nonsense", {"no": "title"}]}, {"file_url": "https://host.example/dir/me.json"}))
	var res := await MarketListing.fetch_page(s)
	var p: Array = res["packages"]
	eq(p.size(), 4, "entries: usable ones")
	eq([p[0]["download_urls"][0]["url"], p[0]["thumbnail_url"]], ["https://host.example/dir/files/road.zip", "https://host.example/dir/img/road.jpg"], "entries: links relative to the file")
	eq([p[0]["content_types"], p[0]["biome"], p[0]["tags"], p[0]["author"], p[0]["license"]["name"]], [["map"], ["forest"], ["hand-drawn"], "Me", "CC0"], "entries: defaults")
	eq([p[1]["biome"], p[1]["download_urls"].size(), p[1]["price"]["amount"], p[1]["unpack"]], [["cave"], 2, 3.5, [{"files": "x/*", "as": "skip"}]], "entries: biome from the title, own unpack rule")
	eq([p[2]["content_types"], p[2]["biome"], p[2]["tags"]], [["token"], ["desert"], ["a", "b", "hand-drawn"]], "entries: own values win")
	eq(MarketRules.categories_of(p[2]), ["characters"], "entries: category")


func test_rules() -> void:
	var src := {"rules": [{"if": "draft", "hide": true}, {"if": "\\btoken", "in": "title", "type": "token"}, {"if": "cave|höhle", "biome": "cave", "tags": ["dark"]}, {"if": "(broken", "type": "map"}], "defaults": {"biome": "city"}}
	var pkg := func(title: String) -> Dictionary:
		var p := MarketPkg.make("s", title)
		p["title"] = title
		p["content_types"] = ["object"]
		return p
	var a: Dictionary = pkg.call("Token set: cave bears")
	check(MarketRules.apply(src, a), "rules: shown")
	eq([a["content_types"], a["biome"], a["tags"]], [["token"], ["cave"], ["dark"]], "rules: type and biome from two rules")
	check(not MarketRules.apply(src, pkg.call("Draft 3")), "rules: hidden")
	var b: Dictionary = pkg.call("Something")
	MarketRules.apply(src, b)
	eq([b["content_types"], b["biome"]], [["object"], ["city"]], "rules: defaults last")
	eq(MarketRules.guess_biomes({"title": "Seele", "tags": []}), [], "biome: whole words only")
	for c: Array in MarketRules.CATEGORIES:
		check(UI.has_icon(str(c[2])), "icon %s" % c[2])


func test_repo_address() -> void:
	for a: Array in [["me/packs", "me", "packs", "", ""], ["https://github.com/me/packs.git", "me", "packs", "", ""], ["github.com/me/packs/tree/main/dnd/maps", "me", "packs", "main", "dnd/maps"],
			["https://github.com/me/packs/blob/dev/one.json", "me", "packs", "dev", "one.json"], ["me/packs/sub", "me", "packs", "", "sub"]]:
		var r := MarketRepo.parse_address(a[0])
		eq([r.get("owner"), r.get("repo"), r.get("branch"), r.get("path")], [a[1], a[2], a[3], a[4]], "address %s" % a[0])
	for bad: String in ["", "me", "https://example.org/me/packs", "me/pa cks", "../x"]:
		eq(MarketRepo.parse_address(bad), {}, "address refused: “%s”" % bad)


func test_repo() -> void:
	reset()
	MarketSources.load_all()
	MarketSources.set_api_key("evil", "")
	var rec := MarketRepo.parse_address("me/packs")
	var raw := "https://raw.githubusercontent.com/me/packs/HEAD/"
	var tree := {"tree": [
		{"type": "blob", "path": "maps/forest.json", "sha": "1", "size": 10}, {"type": "blob", "path": "cave.json", "sha": "2", "size": 10}, {"type": "blob", "path": "shop/source.json", "sha": "3", "size": 10},
		{"type": "blob", "path": "readme.md", "sha": "4"}, {"type": "blob", "path": "bad.json", "sha": "5"}, {"type": "tree", "path": "maps"}, {"type": "blob", "path": "huge.json", "sha": "6", "size": 99999999}, {"type": "blob", "path": "package.json", "sha": "7"}]}
	_net[MarketRepo.list_url(rec)] = JSON.stringify(tree)
	_net[raw + "maps/forest.json"] = "{\"title\": \"Forest\", \"type\": \"map\", \"download\": \"forest.zip\"}"
	_net[raw + "cave.json"] = "[{\"title\": \"Cave\", \"download\": \"/Users/me/secret.zip\"}, {\"title\": \"Local\", \"image\": \"file:///etc/passwd\", \"link\": \"https://x.org\"}]"
	_net[raw + "shop/source.json"] = "{\"id\": \"freesound\", \"name\": \"Shop\", \"builtin\": true, \"fetch\": {\"type\": \"json_map\", \"url\": \"/Users/me/x.json\", \"headers\": [\"Cookie: a\"], \"map\": {}}}"
	_net[raw + "bad.json"] = "{"
	var r := await MarketRepo.update(rec)
	eq([r["ok"], r["sources"], r["entries"], (r["skipped"] as Array).size()], [true, 1, 3, 1], "repo: result (%s)" % str(r))
	MarketSources.save_repo(rec)
	var list := MarketSources.load_all()
	var loose := MarketSources.find(list, "gh-me-packs--entries")
	var shop := MarketSources.find(list, "gh-me-packs--shop-source")
	check(not loose.is_empty() and not shop.is_empty(), "repo: both sources are there")
	eq([shop["name"], shop["url"], shop.get("headers", []), shop["builtin"]], ["Shop", "", [], false], "repo: no local address, no headers, not built in")
	check(str(MarketSources.find(list, "freesound")["name"]) == "Freesound", "repo: cannot take the place of another source")
	var pk: Array = (await MarketListing.fetch_page(loose))["packages"]
	var by := {}
	for p: Dictionary in pk:
		by[p["title"]] = p
	eq(by["Forest"]["download_urls"][0]["url"], raw + "maps/forest.zip", "repo: relative link of a loose entry")
	check((by["Cave"]["download_urls"] as Array).all(func(f: Dictionary) -> bool: return MarketSourceFile.is_web(str(f["url"]))) and (str(by["Local"]["thumbnail_url"]).is_empty() or MarketSourceFile.is_web(str(by["Local"]["thumbnail_url"]))), "repo: files of this computer are out of reach")
	# switched off stays off; an update with a removed and a changed file
	loose["enabled"] = false
	MarketSources.save_all(list)
	eq(MarketSources.find(MarketSources.load_all(), "gh-me-packs--entries")["enabled"], false, "repo: switched off")
	tree["tree"] = [{"type": "blob", "path": "maps/forest.json", "sha": "1"}, {"type": "blob", "path": "cave.json", "sha": "22"}]
	_net[MarketRepo.list_url(rec)] = JSON.stringify(tree)
	_net[raw + "cave.json"] = "{\"title\": \"New cave\", \"link\": \"https://x.org\"}"
	_asked.clear()
	r = await MarketRepo.update(rec)
	MarketSources.save_repo(rec)
	eq(_asked, [MarketRepo.list_url(rec), raw + "cave.json"], "update: only the changed file is fetched")
	list = MarketSources.load_all()
	check(MarketSources.find(list, "gh-me-packs--shop-source").is_empty(), "update: a removed file removes its source")
	loose = MarketSources.find(list, "gh-me-packs--entries")
	eq([loose["enabled"], (loose["entries"] as Array).map(func(e: Dictionary) -> String: return e["title"])], [false, ["New cave", "Forest"]], "update: new content, still switched off")
	_net.erase(MarketRepo.list_url(rec))
	MarketListing.clear_cache()
	r = await MarketRepo.update(rec)
	check(not bool(r["ok"]) and str(r["error"]).contains("not found"), "repo gone: error")
	check(not MarketSources.find(MarketSources.load_all(), "gh-me-packs--entries").is_empty(), "repo gone: what is there stays")
	MarketSources.remove_repo(str(rec["id"]))
	check(MarketSources.find(MarketSources.load_all(), "gh-me-packs--entries").is_empty() and not DirAccess.dir_exists_absolute(MarketRepo.dir_of(rec)), "repo removed")
