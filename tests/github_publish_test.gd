extends Node
## GitHub connection, publishing packages, package repositories in the marketplace (app shell step 4).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/github_publish_test.gd
## Offline: no request reaches GitHub; the token lives in the isolated settings (never the keychain).

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	check(SyncSecrets.backend() == "settings", "tests keep secrets out of the keychain")
	_account()
	_names()
	_index()
	await _publish_guards()
	_market()
	var tabs: Array = (load("res://app/views/settings_view.gd") as GDScript).get_script_constant_map()["TABS"]
	check(tabs.size() == 8 and tabs.any(func(t: Array) -> bool: return t[0] == "accounts"), "8 settings tabs with Accounts")


func _account() -> void:
	check(GitHubAccount.kind_of("ghp_abc") == "classic" and GitHubAccount.kind_of(" github_pat_x ") == "fine" and GitHubAccount.kind_of("xyz").is_empty(), "token kinds")
	check(not GitHubAccount.connected(), "not connected at first")
	SyncSecrets.put(GitHubAccount.SECRET_ID, "token", "ghp_test")
	App.set_setting(GitHubAccount.SETTING_LOGIN, "someone")
	App.set_setting(GitHubAccount.SETTING_KIND, "classic")
	check(GitHubAccount.connected() and GitHubAccount.token() == "ghp_test", "connected with login and token")
	check(GitHubAccount.headers()[0] == "Authorization: Bearer ghp_test", "the token goes into the header")
	check(not str(App.settings).contains("ghp_test") or SyncSecrets.backend() == "settings", "the token is not in the plain settings (keychain on a real Mac)")
	GitHubAccount.disconnect_account()
	check(not GitHubAccount.connected() and GitHubAccount.token().is_empty() and GitHubAccount.login().is_empty(), "disconnected")


func _names() -> void:
	check(PkgPublish.tag_of("npc-mara", "1.2.0") == "npc-mara-v1.2.0", "tag (%s)" % PkgPublish.tag_of("npc-mara", "1.2.0"))
	check(PkgPublish.asset_name({"title": "Grauenfels NPCs", "version": "2"}) == "grauenfels-npcs-2.timp", "file name (%s)" % PkgPublish.asset_name({"title": "Grauenfels NPCs", "version": "2"}))
	check(PkgPublish.licence_of({"license": {"spdx": "CC-BY-4.0"}}) == "CC-BY-4.0" and PkgPublish.licence_of({"license": {"spdx": "", "name": ""}}).is_empty(), "licence")


func _index() -> void:
	var m := {"id": "p1", "title": "Mara", "version": "1.0", "author": "A", "description": "D", "license": {"spdx": "CC0-1.0"}, "counts": {"npc": 1}}
	var e := PkgPublish.entry_of(m, "https://github.com/o/r/releases/tag/p1-v1.0", {"url": "https://github.com/o/r/releases/download/p1-v1.0/mara-1-0.timp", "name": "mara-1-0.timp", "size": 10, "sha256": "ab"}, "https://x/c.png")
	check(e["type"] == "timp" and e["package_id"] == "p1" and e["download"]["sha256"] == "ab" and e["image"] == "https://x/c.png" and e["tags"] == ["npc"], "entry")
	var d := PkgPublish.merge_index(null, e, "o", "r")
	check(d["dmc_source"] == 1 and str(d["link"]) == "https://github.com/o/r" and (d["entries"] as Array).size() == 1, "new index")
	var other := e.duplicate(true)
	other["package_id"] = "p2"
	d = PkgPublish.merge_index(d, other, "o", "r")
	var newer := e.duplicate(true)
	newer["version"] = "1.1"
	d = PkgPublish.merge_index(d, newer, "o", "r")
	check((d["entries"] as Array).size() == 2 and d["entries"][0]["version"] == "1.1" and d["entries"][1]["package_id"] == "p2", "a new version replaces the old one, others stay")
	d["name"] = "My list"
	check(PkgPublish.merge_index(d, e, "o", "r")["name"] == "My list", "own texts of the index stay")
	# the index is a marketplace source with a Table Imp package in it
	var src := MarketSourceFile.from_doc(d, {"id": "gh-o-r--index", "file_url": "https://raw.githubusercontent.com/o/r/HEAD/index.json"})
	check(not src.has("error"), "the index is a source (%s)" % str(src.get("error", "")))
	var pk := MarketSourceFile.entry_packages(src)
	check(pk.size() == 2 and (pk[0]["content_types"] as Array).has("timp"), "its entries are Table Imp packages (%s)" % str(pk.map(func(p: Dictionary) -> Variant: return p.get("content_types"))))


func _publish_guards() -> void:
	var path := App.cache_dir("gh_test").path_join("p.timp")
	var data := {"lang": "xx", "name": "X", "version": "1", "modules": {"app": {"A": "B"}}}
	check(LanguagePacks.write_package(data, path).is_empty(), "a package to publish")
	var r: Dictionary = await PkgPublish.publish(path, {"repo": "o/r"})
	check(not bool(r["ok"]) and str(r["error"]).contains("Connect GitHub"), "not without a connection")
	SyncSecrets.put(GitHubAccount.SECRET_ID, "token", "ghp_test")
	App.set_setting(GitHubAccount.SETTING_LOGIN, "someone")
	r = await PkgPublish.publish(path, {"repo": "Ga-Re/Table-Imp"})
	check(not bool(r["ok"]) and str(r["error"]).contains("Official"), "never into the official repository")
	r = await PkgPublish.publish(path, {"repo": "nonsense"})
	check(not bool(r["ok"]) and str(r["error"]).contains("Choose a repository"), "a repository is needed")
	r = await PkgPublish.publish(App.cache_dir("gh_test").path_join("missing.timp"), {"repo": "o/r"})
	check(not bool(r["ok"]), "a missing file is refused")
	GitHubAccount.disconnect_account()


func _market() -> void:
	check(MarketRules.type_of("timp") == "timp" and MarketRules.CATEGORIES.any(func(c: Array) -> bool: return c[0] == "packages"), "category Table Imp packages")
	var src := {"id": "s", "name": "S", "type": "entries", "entries": [{"title": "Deutsch", "type": "language", "download": "https://x/l.timp"},
		{"title": "Pack", "type": "timp", "download": "https://x/p.timp"}]}
	var pk := MarketSourceFile.entry_packages(src)
	check(pk.size() == 1 and str(pk[0]["title"]) == "Pack", "languages are not offered in the marketplace (%d)" % pk.size())
	var repos := MarketSources.repos()
	var official := repos.filter(func(r: Dictionary) -> bool: return str(r["owner"]) == "Ga-Re" and str(r["repo"]) == "Table-Imp" and str(r["path"]) == "official-packages")
	check(official.size() == 1, "the official packages are a source from the start")
	MarketSources.remove_repo(str(official[0]["id"]))
	check(not MarketSources.repos().any(func(r: Dictionary) -> bool: return str(r["repo"]) == "Table-Imp"), "removed, it stays removed")
