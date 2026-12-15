extends Node
## Reviewer driver (pipeline lens): real Tabletop Audio download through the queue.
## Phase A (DMC_REVIEW_PHASE=a): listing -> enqueue_package -> pause/resume -> SIGKILL mid-download.
## Phase B (=b): restart with the same workspace -> job continues -> auto-import -> provenance -> credits.
var failures := 0


func note(msg: String) -> void:
	print("R: " + msg)


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func _job_line(j: Dictionary) -> String:
	var part := MarketDlEngine.part_path(str(j["dest"]))
	var psize := FileAccess.get_file_as_bytes(part).size() if FileAccess.file_exists(part) else -1
	return "state=%s bytes=%s total=%s part=%d dest_exists=%s err=%s info=%s" % [j["state"], str(j["bytes"]), str(j["total"]), psize, str(FileAccess.file_exists(str(j["dest"]))), j["error"], j["info"]]


func _wait(cond: Callable, secs: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < secs * 1000.0:
		if cond.call():
			return true
		await get_tree().create_timer(0.1).timeout
	return false


func run() -> void:
	await Library.wait_idle()
	var phase := OS.get_environment("DMC_REVIEW_PHASE")
	if phase == "a":
		var src := MarketSources.find(MarketSources.load_all(), OS.get_environment("DMC_REVIEW_SRC"))
		var page: Dictionary = await MarketListing.fetch_page(src, str(src.get("default_query", "")))
		note("listing: %d packages error='%s'" % [(page["packages"] as Array).size(), page["error"]])
		if (page["packages"] as Array).is_empty():
			return
		var pkg: Dictionary = page["packages"][0]
		for p: Dictionary in page["packages"]:
			if int(p.get("size", 0)) > int(pkg.get("size", 0)) and int(p.get("size", 0)) < 60000000:
				pkg = p
		note("size=%s author=%s" % [str(pkg.get("size")), str(pkg.get("author")).left(80)])
		note("package: %s | dl=%s | license=%s" % [pkg["title"], str(pkg["download_urls"]), str(pkg["license"])])
		var ids := Downloads.enqueue_package(pkg)
		note("job ids: %s" % str(ids))
		var id := ids[0]
		await _wait(func() -> bool: return int(Downloads.get_job(id)["bytes"]) > 200000, 40)
		note("running: " + _job_line(Downloads.get_job(id)))
		Downloads.pause(id)
		await _wait(func() -> bool: return Downloads.get_job(id)["state"] == "paused", 15)
		note("paused: " + _job_line(Downloads.get_job(id)))
		var b0 := int(Downloads.get_job(id)["bytes"])
		await get_tree().create_timer(1.5).timeout
		note("still paused after 1.5 s: " + _job_line(Downloads.get_job(id)))
		Downloads.resume(id)
		await _wait(func() -> bool: return int(Downloads.get_job(id)["bytes"]) > b0 + 300000 or Downloads.get_job(id)["state"] == "done", 40)
		note("resumed: " + _job_line(Downloads.get_job(id)))
		note("queue file: " + Store.read_text(App.ws("market", "downloads.json")).left(300).replace("\n", " "))
		note("KILL -9 now")
		OS.kill(OS.get_process_id())
		await get_tree().create_timer(5).timeout
	else:
		var js := Downloads.jobs()
		note("after restart: %d jobs" % js.size())
		if js.is_empty():
			return
		var id := str(js[0]["id"])
		note("restart state: " + _job_line(js[0]))
		var start_bytes := int(js[0]["bytes"])
		await get_tree().create_timer(0.6).timeout
		note("0.6 s later: " + _job_line(Downloads.get_job(id)))
		var ok := await _wait(func() -> bool: return str(Downloads.get_job(id)["state"]) in ["done", "failed", "canceled"], 180)
		note("final (%s, started from %d): %s" % [str(ok), start_bytes, _job_line(Downloads.get_job(id))])
		await frames(4)
		await Library.wait_idle()
		await frames(4)
		var j := Downloads.get_job(id)
		note("file size on disk=%d sha256_actual=%s" % [FileAccess.get_file_as_bytes(str(j["dest"])).size(), str(j["sha256_actual"]).left(16)])
		note("import result: %s" % str(Library.last_import_result()).left(400))
		for it in Library.all_items():
			if str(it["collection"]) != "starter" and not (it["source"] as Dictionary).is_empty():
				note("library item: %s cat=%s col=%s meta=%s" % [it["name"], it["category"], it["collection"], str(it["meta"]).left(120)])
				note("  source: %s" % str(it["source"]))
		note("installed: %s" % str(Downloads.is_installed(str((j["package"] as Dictionary).get("id", "")))))
		var out := App.ws("credits_review.md")
		note("credits export -> %d" % MarketCredits.export_to(out))
		print(Store.read_text(out))
