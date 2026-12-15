extends Node
## LIVE check of the built-in marketplace sources against the real endpoints (one polite request
## per source through the Http autoload). Not part of the normal test run:
##   DMC_MARKET_LIVE=1 tools/godot.sh -s res://tools/test.gd -- res://tests/market_live.gd
## Optional: DMC_MARKET_ONLY=tabletop-audio,itch-battlemaps  DMC_MARKET_QUERY=dragon

var failures := 0


func run() -> void:
	if OS.get_environment("DMC_MARKET_LIVE") != "1":
		print("market_live: skipped (set DMC_MARKET_LIVE=1)")
		return
	MarketListing.offline = false
	var only := OS.get_environment("DMC_MARKET_ONLY").split(",", false)
	var query := OS.get_environment("DMC_MARKET_QUERY")
	for src in MarketSources.defaults():
		var sid := str(src["id"])
		if not only.is_empty() and not only.has(sid):
			continue
		if str(src["type"]) == "manual" and only.is_empty():
			continue
		if bool(src.get("needs_key", false)) and MarketSources.api_key(sid).is_empty():
			var r0: Dictionary = await MarketListing.fetch_page(src)
			print("LIVE %-20s needs key -> %s" % [sid, r0["error"]])
			continue
		var res: Dictionary = await MarketListing.fetch_page(src, query, 1, "", {"force": true})
		var pkgs: Array = res["packages"]
		print("LIVE %-20s packages=%d has_more=%s error=%s" % [sid, pkgs.size(), res["has_more"], res["error"]])
		if pkgs.is_empty():
			print("TEST FAIL: %s returned no packages (%s)" % [sid, res["error"]])
			failures += 1
			continue
		var thumbs := 0
		var direct := 0
		var licensed := 0
		for p: Dictionary in pkgs:
			if not str(p["thumbnail_url"]).is_empty():
				thumbs += 1
			if not MarketPkg.direct_downloads(p).is_empty():
				direct += 1
			if not str(p["license"]["name"]).is_empty():
				licensed += 1
		print("     thumbs=%d direct=%d licensed=%d" % [thumbs, direct, licensed])
		for i in mini(2, pkgs.size()):
			var p: Dictionary = pkgs[i]
			print("     [%d] %s | by %s | %s | types=%s | price=%s | lic=%s | tags=%s" % [i, p["title"], p["author"], p["page_url"], p["content_types"], MarketPkg.price_text(p), p["license"]["name"], str(p["tags"]).substr(0, 80)])
			print("         thumb=%s" % p["thumbnail_url"])
			print("         dl=%s audio=%s" % [str(p["download_urls"]).substr(0, 260), p["audio_preview_url"]])
			print("         desc=%s" % str(p["description"]).substr(0, 140).replace("\n", " "))
		if pkgs.size() > 0 and not str(pkgs[0].get("detail_url", "")).is_empty() and str(src["type"]) == "rss":
			var d: Dictionary = await MarketListing.detail(src, pkgs[0])
			print("     detail: author=%s tags=%s previews=%d" % [d["author"], str(d["tags"]).substr(0, 100), (d["preview_urls"] as Array).size()])
		if bool(res["has_more"]) and str(src["type"]) != "html_opengraph":
			var r2: Dictionary = await MarketListing.fetch_page(src, query, 2, str(res["next"]), {"force": true})
			var fresh := 0
			var known := {}
			for p: Dictionary in pkgs:
				known[p["id"]] = true
			for p: Dictionary in r2["packages"]:
				if not known.has(p["id"]):
					fresh += 1
			print("     page2: packages=%d new=%d error=%s" % [(r2["packages"] as Array).size(), fresh, r2["error"]])
			if fresh == 0:
				print("TEST FAIL: %s page 2 brought nothing new" % sid)
				failures += 1
	if only.is_empty() or only.has("transfer"):
		await _live_transfer()


func _wait(cond: Callable, seconds: float) -> bool:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		if cond.call():
			return true
		await get_tree().process_frame
	return bool(cond.call())


func _run_engine(spec: Dictionary, env: Dictionary) -> Dictionary:
	var holder := {"r": {}}
	var t := Thread.new()
	t.start(func() -> void: holder["r"] = MarketDlEngine.run(spec, env))
	while t.is_alive():
		await get_tree().process_frame
	t.wait_to_finish()
	return holder["r"]


## Real HTTPClient transport: TLS, Range resume (pause after the first chunk), redirect, queue.
func _live_transfer() -> void:
	var dir := App.cache_dir("market_live")
	var url := "https://images.tabletopaudio.com/battle-cleric.jpg"
	var factory := func() -> Variant: return MarketHttpTransport.new()
	# 1) full download
	var full := dir.path_join("full.jpg")
	var r: Dictionary = await _run_engine({"url": url, "dest": full}, {"make_transport": factory})
	print("LIVE transfer full: state=%s bytes=%s total=%s sha=%s err=%s" % [r["state"], r["bytes"], r["total"], str(r["sha256"]).substr(0, 12), r["error"]])
	if r["state"] != "done":
		print("TEST FAIL: live download failed")
		failures += 1
		return
	# 2) pause after the first data, then resume with Range / If-Range
	var part := dir.path_join("resumed.jpg")
	var flag := {"stop": ""}
	var stop_cb := func() -> String: return flag["stop"]
	var prog := func(b: int, _t: int) -> void:
		if b > 0:
			flag["stop"] = "pause"
	var r1: Dictionary = await _run_engine({"url": url, "dest": part}, {"make_transport": factory, "stop": stop_cb, "progress": prog})
	var r2: Dictionary = await _run_engine({"url": url, "dest": part}, {"make_transport": factory})
	print("LIVE transfer resume: first=%s at %s bytes, second=%s resumed_from=%s restarted=%s sha_equal=%s" % [r1["state"], r1["bytes"], r2["state"], r2["resumed_from"], r2["restarted"], r2["sha256"] == r["sha256"]])
	if r2["state"] != "done" or r2["sha256"] != r["sha256"]:
		print("TEST FAIL: live resume produced a different file")
		failures += 1
	if r1["state"] == "paused" and int(r1["bytes"]) < int(r["total"]) and (int(r2["resumed_from"]) != int(r1["bytes"]) or bool(r2["restarted"])):
		print("TEST FAIL: live resume did not continue with Range (resumed_from=%s restarted=%s)" % [r2["resumed_from"], r2["restarted"]])
		failures += 1
	# 3) redirect (http -> https) + checksum through the Downloads queue
	var done := {"job": {}}
	var on_done := func(j: Dictionary) -> void: done["job"] = j
	Downloads.job_finished.connect(on_done)
	var id: String = Downloads.enqueue("http://images.tabletopaudio.com/battle-cleric.jpg", {"dest_dir": dir, "sha256": r["sha256"], "title": "Live-Test"})
	await _wait(func() -> bool: return not (done["job"] as Dictionary).is_empty(), 60.0)
	Downloads.job_finished.disconnect(on_done)
	var job: Dictionary = Downloads.get_job(id)
	print("LIVE transfer queue: state=%s bytes=%s error=%s file=%s" % [job.get("state"), job.get("bytes"), job.get("error"), str(job.get("dest", "")).get_file()])
	if job.get("state") != "done":
		print("TEST FAIL: live queue download failed")
		failures += 1
	# 4) thumbnail fetcher
	var got := {"done": false, "tex": null}
	MarketThumbs.request(url, func(tex: Texture2D) -> void:
		got["done"] = true
		got["tex"] = tex)
	await _wait(func() -> bool: return got["done"], 30.0)
	var tex: Texture2D = got["tex"]
	print("LIVE thumb: %s cached_file=%s" % [str(tex.get_size()) if tex != null else "null", FileAccess.file_exists(MarketThumbs.cache_path(url))])
	if tex == null:
		print("TEST FAIL: live thumbnail failed")
		failures += 1
	# 5) audio preview starts playing while the file is still loading
	var prev := MarketAudioPreview.new()
	add_child(prev)
	prev.play("https://sounds.tabletopaudio.com/536_Battle_Cleric.mp3")
	await _wait(func() -> bool: return prev.state == "playing" or prev.state == "error", 60.0)
	print("LIVE audio preview: state=%s fraction=%.2f error=%s" % [prev.state, prev.fraction, prev.error])
	if prev.state != "playing":
		print("TEST FAIL: live audio preview did not start")
		failures += 1
	prev.stop()
	prev.queue_free()
	await get_tree().process_frame
	# 6) Range resume on a large file: pause, resume, pause again; the bytes must match the
	#    independently fetched preview copy of the same file (proves the offsets are right).
	var mp3 := "https://sounds.tabletopaudio.com/536_Battle_Cleric.mp3"
	var big := dir.path_join("big.mp3")
	MarketDlEngine._discard(big)
	var f2 := {"stop": "", "at": 1}
	var stop2 := func() -> String: return f2["stop"]
	var prog2 := func(b: int, _t: int) -> void:
		if b >= int(f2["at"]):
			f2["stop"] = "pause"
	var a: Dictionary = await _run_engine({"url": mp3, "dest": big}, {"make_transport": factory, "stop": stop2, "progress": prog2})
	f2["stop"] = ""
	f2["at"] = int(a["bytes"]) + 300000
	var b2: Dictionary = await _run_engine({"url": mp3, "dest": big}, {"make_transport": factory, "stop": stop2, "progress": prog2})
	var mine := FileAccess.get_file_as_bytes(MarketDlEngine.part_path(big))
	var ref_path := MarketAudioPreview.cache_path(mp3)
	var ref := FileAccess.get_file_as_bytes(ref_path if FileAccess.file_exists(ref_path) else MarketDlEngine.part_path(ref_path))
	var n := mini(mine.size(), ref.size())
	print("LIVE range resume: first=%s at %s, second=%s resumed_from=%s restarted=%s bytes=%s total=%s compare=%d bytes equal=%s" % [
		a["state"], a["bytes"], b2["state"], b2["resumed_from"], b2["restarted"], b2["bytes"], b2["total"], n, mine.slice(0, n) == ref.slice(0, n)])
	if a["state"] != "paused" or b2["state"] != "paused" or int(b2["resumed_from"]) != int(a["bytes"]) or bool(b2["restarted"]) or int(b2["bytes"]) <= int(a["bytes"]) or mine.size() != int(b2["bytes"]):
		print("TEST FAIL: live Range resume did not continue the partial file")
		failures += 1
	if n < int(a["bytes"]) + 1000 or mine.slice(0, n) != ref.slice(0, n):
		print("TEST FAIL: resumed bytes differ from the reference copy")
		failures += 1
	MarketDlEngine._discard(big)
