extends Node
## Wave 7 (notesync): GitHub target end to end against an in-memory simulation of the GitHub REST API.
## Wave 8 (notesgap): the provider sends one commit per run through the git database API; the expectations that
## encoded the old one-commit-per-note behaviour (commit count, the per-file sha guard) were updated.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/notesync_github_test.gd

const ST := preload("res://tests/sync_test.gd")

var failures := 0
var _tmp := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a).substr(0, 400), str(b).substr(0, 400)])


## GitHubProvider answered by an in-memory git repository (wave 8, notesgap: git database API, one commit per run).
const FakeGitHub := preload("res://tests/notesgap_github_fake.gd")


func run() -> void:
	_tmp = App.workspace.get_base_dir().path_join("dmc-ghtest-%d" % (randi() % 100000000))
	_test_static()
	await _test_engine()
	OS.execute("rm", ["-rf", _tmp])
	print("notesync_github_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))


func _test_static() -> void:
	for pair: Array in [["gm/notizen", "gm/notizen"], ["https://github.com/gm/notizen", "gm/notizen"], ["https://github.com/gm/notizen.git", "gm/notizen"],
			["git@github.com:gm/my-notes.git", "gm/my-notes"], ["github.com/gm/notizen/tree/main/x", "gm/notizen"], ["nur-ein-teil", ""], ["a b/c", ""]]:
		eq(GitHubProvider.normalize_repo(pair[0]), pair[1], "normalize_repo " + str(pair[0]))
	eq(GitHubProvider.encode_path("Notes/Rätsel & Co.md"), "Notes/R%C3%A4tsel%20%26%20Co.md", "path encoding")
	var t := GitHubProvider.parse_tree({"tree": [{"path": "K/Notes/a.md", "type": "blob", "sha": "1"}, {"path": "K/.obsidian/x.md", "type": "blob", "sha": "2"},
		{"path": "K/b.txt", "type": "blob", "sha": "3"}, {"path": "Andere/c.md", "type": "blob", "sha": "4"}, {"path": "K/Notes", "type": "tree", "sha": "5"}]}, "K")
	eq(t["files"], [{"path": "Notes/a.md", "sha": "1"}], "tree: only visible .md files below the folder")
	check(GitHubProvider.error_message(401, null).contains("token"), "401 explained")
	check(GitHubProvider.error_message(403, {"message": "API rate limit exceeded"}).contains("rate limit"), "rate limit explained")
	check(SyncSecrets.uses_secrets("github") and SyncSecrets.uses_secrets("webdav"), "tokens of GitHub / WebDAV go to the secret store")


func _test_engine() -> void:
	var r = ST.Rig.new()
	r.ws = _tmp.path_join("ws")
	r.remote = _tmp.path_join("unused")
	r.state = _tmp.path_join("state")
	r.scopes = []
	for d in [r.ws.path_join("notes"), r.ws.path_join("campaigns/c1/notes"), r.state]:
		Store.ensure_dir(d)
	var gh := FakeGitHub.new()
	var info: Dictionary = await gh.check()
	check(info["ok"] and str(info["info"]).contains("gm/notizen (main)"), "check: " + str(info))
	gh.private = false
	info = await gh.check()
	check(str(info.get("info", "")).contains("PUBLIC"), "public repository warning")

	r.add("gh000001", "Wirt Bodo", "Zeile eins\nZeile zwei\nZeile drei\n", {"type": "npc"})
	r.add_in("Lore", "gh000002", "Götter & Mythen", "Tyr\n")
	var res: Dictionary = await r.sync(false, gh)
	check(res["ok"], "push ok " + str(res["errors"]))
	var keys := gh.files.keys()
	keys.sort()
	eq(keys, ["Kampagne/Notes/Lore/Götter & Mythen.md", "Kampagne/Notes/Wirt Bodo.md"], "files in the repo folder with the readable layout")
	eq(gh.our_commits, 1, "one commit for the whole run (wave 8; was one per note)")
	gh.calls.clear()
	res = await r.sync(false, gh)
	eq([res["pushed"], res["pulled"]], [0, 0], "second run: nothing to do")
	eq(gh.calls.filter(func(c: String) -> bool: return c.contains("/contents/") or c.contains("/git/blobs/")).size(), 0, "unchanged notes are not downloaded (blob SHA)")

	# edit on the go (github.dev) -> pull
	var p := "Kampagne/Notes/Wirt Bodo.md"
	gh.files[p] = str(gh.files[p]).replace("Zeile zwei", "Zeile zwei (Handy)")
	res = await r.sync(false, gh)
	eq(res["pulled"], 1, "remote edit pulled")
	check(r.local_text("gh000001").contains("Zeile zwei (Handy)"), "local has the edit")
	# both sides -> diff3
	var lp: String = r.local_path("gh000001")
	var n := SyncEngine.parse_note(SyncEngine.read_file(lp))
	n["body"] = "Zeile eins LOKAL\nZeile zwei (Handy)\nZeile drei\n"
	Store.write_text(lp, SyncEngine.compose_note(n))
	gh.files[p] = str(gh.files[p]).replace("Zeile drei", "Zeile drei REMOTE")
	res = await r.sync(false, gh)
	eq([res["merged"], res["conflicts"]], [1, 0], "merged")
	check(str(gh.files[p]).contains("LOKAL") and str(gh.files[p]).contains("REMOTE"), "merge committed")
	# a note added on the go into Inbox/
	gh.files["Kampagne/Inbox/Spontane Idee.md"] = "Ein Drache im Brunnen?\n"
	res = await r.sync(false, gh)
	eq(res["adopted"], 1, "inbox note adopted")
	eq((res.get("new_notes", []) as Array).map(func(x: Dictionary) -> String: return x["type"]), ["inbox"], "reported as new inbox note")
	check(str(gh.files["Kampagne/Inbox/Spontane Idee.md"]).contains("dmc_id:"), "id committed back")
	# pushed elsewhere after the listing: the commit is refused, a newer commit is never overwritten
	var list: Dictionary = await gh.list_remote()
	check(list["ok"], "listing")
	gh.files[p] = "jemand anderes\n"
	var w: Dictionary = await gh.write(p.trim_prefix("Kampagne/"), p.trim_prefix("Kampagne/"), "vom Mac\n")
	check(w["ok"], "write is staged")
	var cm: Dictionary = await gh.commit_changes()
	check(not cm["ok"], "the commit on an outdated head is refused")
	eq(gh.files[p], "jemand anderes\n", "newer remote version untouched")
	# rename = new file + delete of the old one
	gh.files[p] = SyncEngine.read_file(r.local_path("gh000001"))
	var lore: String = r.local_path("gh000002")
	var ln := SyncEngine.parse_note(SyncEngine.read_file(lore))
	ln["title"] = "Götter"
	Store.write_text(lore, SyncEngine.compose_note(ln))
	res = await r.sync(false, gh)
	check(gh.files.has("Kampagne/Notes/Lore/Götter.md") and not gh.files.has("Kampagne/Notes/Lore/Götter & Mythen.md"), "renamed in the repo: " + str(gh.files.keys()))
	# local delete -> deleted in the repo (stays in the history)
	DirAccess.remove_absolute(r.local_path("gh000002"))
	res = await r.sync(false, gh)
	eq(res["deleted"], 1, "deleted")
	check(not gh.files.has("Kampagne/Notes/Lore/Götter.md"), "gone from the branch")
