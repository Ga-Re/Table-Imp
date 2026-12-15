extends Node
## Polite live smoke check of the wave-6 sources (honest User-Agent, about 8 requests, at most one
## per second and host through MarketListing / Http). Skipped unless DMC_LIVE_W6=1:
##   DMC_LIVE_W6=1 tools/godot.sh -s res://tools/test.gd -- res://tests/market_live_w6.gd
## 1. FA Live Gallery: root albums + 5 images of "Campfires and Firepits", then ONE real download
##    (the site's own public download button) imported into the temporary library.
## 2. FA mapmaking packs: robots.txt, one Store API page (3 products), the downloadGroups page.
## 3. Tabletop Audio: the track list (ids unique). No mp3 request (the file host blocks apps).

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	if OS.get_environment("DMC_LIVE_W6") != "1":
		print("market_live_w6: skipped (set DMC_LIVE_W6=1)")
		return
	MarketListing.offline = false
	var g := MarketSources.find(MarketSources.defaults(), "fa-gallery")
	var al: Dictionary = await MarketListing.piwigo_call(g, "albums", {"cat_id": 0}, 60)
	var roots := MarketPiwigo.parse_albums(al["data"])
	print("LIVE gallery roots: ", roots.map(func(a: Dictionary) -> String: return "%s (%d)" % [a["name"], a["count"]]), " ", al["error"])
	check(roots.size() >= 2, "live gallery: root albums")
	var im: Dictionary = await MarketListing.piwigo_call(g, "images", {"cat_id": 1047, "page": 1, "per_page": 5}, 60)
	var pr := MarketPiwigo.parse_images(g, str(im["text"]), {"album": {"id": 1047, "name": "Campfires and Firepits", "path_ids": PackedStringArray(["775", "1044", "1047"]), "path_names": ["Lightsources", "Campfires and Firepits"]}})
	var pk: Array = pr["packages"]
	print("LIVE gallery images: total=%d first=%s" % [pr["total"], (pk[0]["download_urls"][0] as Dictionary).get("filename", "") if not pk.is_empty() else "-"])
	check(not pk.is_empty(), "live gallery: images of an album")
	if not pk.is_empty():
		var ap := MarketPiwigo.album_package(g, "album:1047", "Campfires and Firepits", [pk[0]])
		var ids: PackedStringArray = Downloads.enqueue_package(ap)
		var until := Time.get_ticks_msec() + 30000
		while Time.get_ticks_msec() < until and Downloads.get_job(ids[0]).get("state") in ["queued", "downloading", "verifying", "importing"]:
			await get_tree().process_frame
		var j: Dictionary = Downloads.get_job(ids[0])
		print("LIVE gallery download: state=%s file=%s bytes=%d error=%s" % [j.get("state"), j.get("filename"), int(j.get("bytes", 0)), j.get("error", "")])
		check(j.get("state") == "done", "live gallery: one image downloaded directly")
	var shop := MarketSources.find(MarketSources.defaults(), "fa-mapmaking")
	shop = shop.duplicate(true)
	(shop["paging"] as Dictionary)["per_page"] = 3
	var res: Dictionary = await MarketListing.fetch_page(shop, "", 1, "", {"force": true})
	var names := PackedStringArray()
	for p: Dictionary in res["packages"]:
		names.append("%s [%d files, v%s]" % [p["title"], (p["download_urls"] as Array).size(), p["version"]])
	print("LIVE fa shop: ", names, " error=", res["error"])
	check((res["packages"] as Array).size() >= 3, "live fa shop: products listed")
	var groups := await MarketListing.fa_groups(shop)
	print("LIVE fa groups: ", groups.keys())
	check(groups.has("assets_png"), "live fa shop: downloadGroups parsed")
	var tta := MarketSources.find(MarketSources.defaults(), "tabletop-audio")
	var tr_: Dictionary = await MarketListing.fetch_page(tta, "", 1, "", {"force": true})
	var seen := {}
	var dup := 0
	for p: Dictionary in tr_["packages"]:
		if seen.has(p["id"]):
			dup += 1
		seen[p["id"]] = true
	print("LIVE tta: %d tracks, %d duplicate ids, error=%s" % [(tr_["packages"] as Array).size(), dup, tr_["error"]])
	check(dup == 0 and seen.size() > 500, "live tta: unique ids")
	MarketListing.offline = true
