extends Node
## The faster marketplace does the same as before (December 2026): the queue file is written a moment later but never
## forgotten, old finished entries leave the list, waiting browser jobs find their files, preview pictures are limited per
## website and asked for again, the detail pane takes over installed files without being built again.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/market_speed_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s (got %s, expected %s)" % [msg, str(a).left(300), str(b).left(300)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func wait_for(cond: Callable, sec: float = 4.0) -> bool:
	var until := Time.get_ticks_msec() + int(sec * 1000.0)
	while Time.get_ticks_msec() < until and not cond.call():
		await get_tree().process_frame
	return bool(cond.call())


func run() -> void:
	I18n.setup("en")
	MarketListing.offline = true
	Downloads.autostart = false
	Downloads.browser_watch_dirs = PackedStringArray([App.cache_dir("market_speed_dl")])
	await _t_save()
	_t_prune()
	await _t_resume()
	_t_watch()
	await _t_thumbs()
	await _t_detail()
	_t_listings()
	Downloads._jobs.clear()
	Downloads._reindex()


func _job(id: String, state: String, more: Dictionary = {}) -> Dictionary:
	var d := {"id": id, "url": "https://ex.org/%s.png" % id, "filename": id + ".png", "dest": App.cache_dir("market_speed").path_join(id + ".png"), "state": state, "title": id}
	d.merge(more, true)
	return d


func _put(list: Array) -> void:
	Downloads._jobs.clear()
	Downloads._reindex()
	for d: Dictionary in list:
		var j: Dictionary = Downloads._normalize_job(d)
		Downloads._jobs.append(j)
		Downloads._index_add(j)


func _saved(path: String = "") -> Dictionary:
	var out := {}
	for j: Dictionary in (Store.read_json(path if not path.is_empty() else Downloads._queue_path(), {}) as Dictionary).get("jobs", []):
		out[str(j["id"])] = j
	return out


func _t_save() -> void:
	_put([_job("a", "queued"), _job("b", "queued")])
	Downloads._save_now()
	Downloads._set_state(Downloads.get_job("a"), "paused")
	await frames(2)
	eq(str(_saved()["a"]["state"]), "queued", "a change is not written at once")
	check(await wait_for(func() -> bool: return str(_saved()["a"]["state"]) == "paused"), "… but a moment later")
	Downloads.get_job("a")["analysis"] = {"x": 1}
	Downloads._save_now()
	check(not (_saved()["a"] as Dictionary).has("analysis") and Downloads.get_job("a").has("analysis"), "what is in an archive is kept, never saved")
	# leaving the workspace writes what is pending into the old one
	var old_file: String = Downloads._queue_path()
	Downloads._set_state(Downloads.get_job("b"), "paused")
	var before := App.workspace
	var other := before.path_join("other_ws")
	DirAccess.make_dir_recursive_absolute(other)
	App.workspace = other
	Downloads._on_workspace_changed()
	eq(str(_saved(old_file)["b"]["state"]), "paused", "the old workspace knows the last change")
	eq((Downloads._jobs as Array).size(), 0, "the new one has its own list")
	App.workspace = before
	Downloads._on_workspace_changed()
	eq(str(Downloads.get_job("b").get("state", "")), "paused", "back again")


func _ago(days: float) -> String:
	var bias := int(Time.get_time_zone_from_system()["bias"]) * 60
	return Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system() + bias - days * 86400.0))


func _t_prune() -> void:
	_put([_job("new", "done", {"finished": _ago(1)}), _job("old", "done", {"finished": _ago(9)}), _job("gone", "canceled", {"finished": _ago(9)}),
		_job("bad", "failed", {"finished": _ago(30)}), _job("wait", "paused"), _job("undated", "done"),
		_job("g1", "done", {"finished": _ago(20), "group": "g"}), _job("g2", "paused", {"group": "g"}),
		_job("h1", "done", {"finished": _ago(20), "group": "h"}), _job("h2", "done", {"finished": _ago(8), "group": "h"}),
		_job("i1", "done", {"finished": _ago(20), "group": "i"}), _job("i2", "done", {"finished": _ago(2), "group": "i"}),
		_job("shared", "done", {"finished": _ago(20), "also": [{"id": "x"}]})])
	Downloads._prune_finished()
	eq(Downloads._jobs.map(func(j: Dictionary) -> String: return str(j["id"])), ["new", "bad", "wait", "undated", "g1", "g2", "i1", "i2", "shared"],
		"old finished ones go, groups only as a whole, failed ones stay")
	check(Downloads.get_job("old").is_empty(), "… also from the index")
	var many: Array = []
	for i in Downloads.KEEP_JOBS + 20:
		many.append(_job("m%03d" % i, "done", {"finished": _ago(i / 1000.0)}))
	_put(many)
	Downloads._prune_finished()
	eq((Downloads._jobs as Array).size(), Downloads.KEEP_JOBS, "only so many finished ones")
	check(not Downloads.get_job("m000").is_empty() and Downloads.get_job("m%03d" % (Downloads.KEEP_JOBS + 5)).is_empty(), "… the newest")


func _t_resume() -> void:
	var dir := App.cache_dir("market_speed_dl")
	for n: String in ["Castle.zip", "Tower (1).zip", "tower.txt", "Old.zip", "Zed.png"]:
		Store.write_text(dir.path_join(n), "data")
	var now := Time.get_unix_time_from_system()
	_put([_job("c", "browser", {"filename": "castle.zip", "browser_since": now - 60}), _job("t", "browser", {"filename": "Tower.zip", "browser_since": now - 60}),
		_job("o", "browser", {"filename": "Old.zip", "browser_since": now + 600}), _job("n", "browser", {"filename": "Nothing.zip", "browser_since": now - 60}),
		_job("u", "browser", {"filename": "Zed.png", "name_unknown": true, "browser_since": now - 60})])
	var taken: Array = []
	for id: String in ["c", "t", "o", "n", "u"]:
		var job: Dictionary = Downloads.get_job(id)
		var names := {}
		for n: String in MarketFolderWatch.list_dir(dir):
			(names.get_or_add(n.to_lower(), []) as Array).append(n)
		var sorted := PackedStringArray(names.keys())
		sorted.sort()
		taken.append(str(Downloads._find_expected(dir, names, sorted, job)).get_file())
	eq(taken.slice(0, 4), ["Castle.zip", "Tower (1).zip", "", ""], "found by name (any case, with a number), not from before the wait")
	Downloads._resume_browser()
	await frames(2)
	eq(["c", "t", "o", "n", "u"].map(func(id: String) -> bool: return str(Downloads.get_job(id).get("state", "")) == "browser"), [false, false, true, true, true],
		"after a start: the found ones are taken, the others keep waiting")


func _t_watch() -> void:
	var w := MarketFolderWatch.new()
	var size := func(_n: String) -> int: return 5
	w.begin(PackedStringArray(["old.zip"]))
	eq(w.update(PackedStringArray(["old.zip"]), size).size(), 0, "nothing new")
	var ready := PackedStringArray()
	for i in 5:
		ready.append_array(w.update(PackedStringArray(["old.zip", "new.zip"]), size))
	eq(ready, PackedStringArray(["new.zip"]), "a new file is reported once, although the folder stands still meanwhile")
	w.update(PackedStringArray(["old.zip", "new.zip", "x.zip", "x.zip.part"]), size)
	for i in 3:
		eq(w.update(PackedStringArray(["old.zip", "new.zip", "x.zip", "x.zip.part"]), size).size(), 0, "a file with its .part waits")
	ready = PackedStringArray()
	for i in 4:
		ready.append_array(w.update(PackedStringArray(["old.zip", "new.zip", "x.zip"]), size))
	eq(ready, PackedStringArray(["x.zip"]), "… until that is gone")


class Holder extends Node:
	var got: Array = []
	func on_tex(t: Texture2D) -> void:
		got.append(t)


func _t_thumbs() -> void:
	var old_fetch: Callable = MarketListing.http_fetch
	MarketListing.offline = false
	var img := Image.create(40, 40, false, Image.FORMAT_RGB8)
	img.fill(Color.RED)
	var png := img.save_png_to_buffer()
	var st := {"open": {}, "most": {}, "calls": {}, "fail": true}
	MarketListing.http_fetch = func(url: String, _o: Dictionary) -> Dictionary:
		var host := MarketDlProto.host_of(url)
		st["calls"][url] = int(st["calls"].get(url, 0)) + 1
		st["open"][host] = int(st["open"].get(host, 0)) + 1
		st["most"][host] = maxi(int(st["most"].get(host, 0)), int(st["open"][host]))
		await get_tree().create_timer(0.08).timeout
		st["open"][host] = int(st["open"][host]) - 1
		if url.contains("missing"):
			return {"ok": false, "code": 404}
		if url.contains("flaky") and bool(st["fail"]):
			return {"ok": false, "code": 503}
		return {"ok": true, "code": 200, "body": png}
	var h := Holder.new()
	add_child(h)
	var inst: MarketThumbs = MarketThumbs._i()
	for i in 12:
		MarketThumbs.request("https://slow.example/%d.png" % i, h.on_tex)
	MarketThumbs.request("https://other.example/a.png", h.on_tex)
	await frames(1)
	eq(int(st["open"].get("other.example", 0)), 1, "another website does not wait behind a busy one")
	check(await wait_for(func() -> bool: return h.got.size() == 13), "all pictures arrive (%d)" % h.got.size())
	eq(int(st["most"]["slow.example"]), MarketThumbs.MAX_PER_HOST, "at most so many at once from one website")
	check(h.got.all(func(t: Variant) -> bool: return t is Texture2D), "… as pictures")
	check(inst._per_host.is_empty() and inst._hosts.is_empty(), "nothing is left over")
	# a card's picture alone does not keep the plain one
	h.got.clear()
	MarketThumbs.request_card("https://other.example/card.png", 1.5, 0.05, h.on_tex)
	check(await wait_for(func() -> bool: return h.got.size() == 1) and h.got[0] != null, "a card gets its picture")
	check(MarketThumbs.cached("https://other.example/card.png") == null, "the plain picture is not kept for it")
	# failures
	h.got.clear()
	var flaky := "https://other.example/flaky.png"
	var missing := "https://other.example/missing.png"
	for u: String in [flaky, missing]:
		MarketThumbs.request(u, h.on_tex)
	await wait_for(func() -> bool: return h.got.size() == 2)
	eq(h.got, [null, null], "both fail")
	st["fail"] = false
	for u: String in [flaky, missing]:
		MarketThumbs.request(u, h.on_tex)
	await frames(3)
	eq([st["calls"][flaky], st["calls"][missing]], [1, 1], "not asked for again at once")
	inst._failed[flaky] = Time.get_ticks_msec() - 1
	h.got.clear()
	MarketThumbs.request(flaky, h.on_tex)
	check(await wait_for(func() -> bool: return h.got.size() == 1) and h.got[0] != null, "after a while the picture comes")
	check(int(inst._failed[missing]) < 0, "one that does not exist is not tried again")
	MarketThumbs.forget_failures()
	h.got.clear()
	MarketThumbs.request(missing, h.on_tex)
	await wait_for(func() -> bool: return h.got.size() == 1)
	eq(int(st["calls"][missing]), 2, "… only after a refresh")
	# memory: by size, and all of it when the marketplace was left
	var mem := {}
	var order: Array[String] = []
	for i in 5:
		inst._keep(mem, order, "p%d" % i, ImageTexture.create_from_image(Image.create(2048, 1024, false, Image.FORMAT_L8)))
	eq(order, ["p1", "p2", "p3", "p4"] as Array[String], "32 MB of pictures: the oldest goes")
	eq(mem.keys(), ["p1", "p2", "p3", "p4"], "… from both lists")
	MarketThumbs.clear_memory()
	check(inst._mem.is_empty() and inst._order.is_empty() and inst._card_mem.is_empty(), "the memory is free")
	h.got.clear()
	var calls := int(st["calls"][flaky])
	MarketThumbs.request(flaky, h.on_tex)
	check(await wait_for(func() -> bool: return h.got.size() == 1) and h.got[0] != null and int(st["calls"][flaky]) == calls, "back from the disk, without the network")
	h.queue_free()
	MarketListing.http_fetch = old_fetch
	MarketListing.offline = true


func _t_detail() -> void:
	var host := Control.new()
	host.theme = AppTheme.build()
	host.size = Vector2(1500, 900)
	add_child(host)
	var view: Control = (load("res://market/market_view.gd") as GDScript).new()
	view.size = host.size
	host.add_child(view)
	await frames(2)
	var files: Array = []
	for i in 6:
		files.append({"url": "https://ex.org/f%d.png" % i, "filename": "f%d.png" % i, "size": 1000, "type": "image", "version": "1.0"})
	var p := MarketPkg.make("spd", "pack")
	p["title"] = "Pack"
	p["download_urls"] = files
	view.set("_selected", p)
	view.call("_show_detail")
	await frames(1)
	var checks: Dictionary = view.get("_dl_checks")
	var urls: Array = files.map(func(f: Dictionary) -> String: return str(f["url"]))
	for u: String in urls:
		(checks[u] as CheckBox).button_pressed = u != urls[5]
	var third: Object = checks[urls[3]]
	var install := func(i: int, version: String) -> void:
		Downloads.mark_file_installed(p, {"file_key": "", "filename": files[i]["filename"], "url": files[i]["url"], "size": 1000, "version": version}, "/x/f%d.png" % i)
	install.call(0, "1.0")
	install.call(1, "0.9")
	check(await wait_for(func() -> bool: return _text(view.get("_rest_box")).contains("2 of 6")), "the count follows (%s)" % _text(view.get("_rest_box")))
	checks = view.get("_dl_checks")
	check(checks[urls[3]] == third, "the pane is not built again")
	eq(urls.map(func(u: String) -> bool: return (checks[u] as CheckBox).button_pressed), [false, false, true, true, true, false], "what arrived is unticked, the other ticks stay")
	var rows: Dictionary = view.get("_file_rows")
	eq(urls.map(func(u: String) -> bool: return _text(rows[u][0]).contains("Installed")), [true, true, false, false, false, false], "the rows say so")
	check((view.get("_updates_btn") as Button).visible and (view.get("_updates_btn") as Button).text.contains("1"), "one file has a newer version")
	check((view.get("_new_only_btn") as Button).visible, "“Not installed” is offered now")
	# the same as a pane built from scratch
	(checks[urls[5]] as CheckBox).button_pressed = true      # built again, everything missing is ticked
	var partial := _text(view.get("_detail_body"))
	view.call("_show_detail")
	await frames(1)
	eq(partial, _text(view.get("_detail_body")), "the pane reads as one built again")
	# hidden: it catches up when it is seen again
	host.visible = false
	await frames(1)
	for i in [2, 3, 4, 5]:
		install.call(i, "1.0")
	install.call(1, "1.0")
	await get_tree().create_timer(0.5).timeout
	check(_text(view.get("_rest_box")).contains("2 of 6"), "hidden: nothing is built")
	host.visible = true
	await frames(2)
	check(not (view.get("_rest_box") as Control).visible, "seen again: everything is installed")
	check(not (view.get("_updates_btn") as Button).visible, "… and up to date")
	partial = _text(view.get("_detail_body"))
	view.call("_show_detail")
	await frames(1)
	eq(partial, _text(view.get("_detail_body")), "… as one built again")
	host.queue_free()
	await frames(2)


## Everything a part of the view says, in order (hidden parts left out).
func _text(n: Node) -> String:
	if n is Control and not (n as Control).visible or n.is_queued_for_deletion():
		return ""
	var out := ""
	if n is Label:
		out = (n as Label).text + "|"
	elif n is Button:
		out = (n as Button).text + "|"
	for c in n.get_children():
		out += _text(c)
	return out


func _t_listings() -> void:
	var dir := App.cache_dir("market_speed_lists")
	for n: String in ["new.json", "repo.json", "other.txt"]:
		Store.write_text(dir.path_join(n), "{}")
	MarketListing.prune_cache(dir, {})
	eq(MarketFolderWatch.list_dir(dir).size(), 3, "young listings stay")
	OS.execute("touch", ["-t", "202001010000", dir.path_join("new.json"), dir.path_join("repo.json"), dir.path_join("other.txt")])
	MarketListing.prune_cache(dir, {"repo.json": true})
	eq([FileAccess.file_exists(dir.path_join("new.json")), FileAccess.file_exists(dir.path_join("repo.json")), FileAccess.file_exists(dir.path_join("other.txt"))],
		[false, true, true], "old ones go, a repository's files and anything else stay")
