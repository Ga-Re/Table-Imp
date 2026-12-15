extends Node
## Offline replay of a live check (wave 5): parses an itch.io store page and an itch RSS feed that
## were fetched once with curl. Paths via env DMC_LIVE_DIR (feed.xml, page.html); skipped when unset.
##   DMC_LIVE_DIR=/path tools/godot.sh -s res://tools/test.gd -- res://tests/market_live_w5.gd

var failures := 0


func run() -> void:
	var dir := OS.get_environment("DMC_LIVE_DIR")
	if dir.is_empty() or not FileAccess.file_exists(dir.path_join("page.html")):
		print("market_live_w5: DMC_LIVE_DIR not set – skipped")
		return
	var src: Dictionary = {}
	for d: Dictionary in MarketSources.defaults():
		if str(d["id"]) == "itch-battlemaps":
			src = d
	var feed: Dictionary = MarketAdapters.parse(src, FileAccess.get_file_as_string(dir.path_join("feed.xml")))
	print("LIVE feed packages: %d error=%s" % [(feed["packages"] as Array).size(), feed.get("error", "")])
	if (feed["packages"] as Array).is_empty():
		failures += 1
		print("TEST FAIL: live itch feed parsed to 0 packages")
	var ups: Array = MarketAdapters.parse_itch_uploads(FileAccess.get_file_as_string(dir.path_join("page.html")), OS.get_environment("DMC_LIVE_PAGE"))
	for u: Dictionary in ups:
		print("LIVE upload: %s | %s | %d bytes | login=%s | %s" % [MarketPkg.file_name(u), u["type"], int(u["size"]), u["requires_login"], u["description"]])
	if ups.is_empty():
		failures += 1
		print("TEST FAIL: live itch page has no parsed uploads")
	print("market_live_w5: %s" % ("ok" if failures == 0 else "FAILED"))
