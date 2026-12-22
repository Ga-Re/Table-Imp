extends Node
## Package 3, task 2: the marketplace draws cheaply (no per-card clipping: the preview images come with rounded corners),
## rebuilds its grid at most once per frame and keeps cards by package id, and reads large catalogues off the main thread.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/market_perf_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _wait_for(cond: Callable, sec: float) -> bool:
	var until := Time.get_ticks_msec() + int(sec * 1000.0)
	while Time.get_ticks_msec() < until:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func run() -> void:
	I18n.setup("en")
	_round_corners()
	await _catalogue()
	await _view()
	await _stale_cards()
	I18n.setup(I18n.DEFAULT)


func _round_corners() -> void:
	var img := Image.create(400, 300, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.3, 0.6, 0.9, 1.0))
	var aspect := MarketCard.W / MarketCard.THUMB_H
	var out := MarketThumbs.round_corners(img, aspect, 0.05)
	check(absf(float(out.get_width()) / out.get_height() - aspect) <= 1.0 / out.get_height() + 0.01, "cropped to the card's aspect (%d × %d)" % [out.get_width(), out.get_height()])
	var w := out.get_width()
	var h := out.get_height()
	check(out.get_pixel(0, 0).a < 0.05 and out.get_pixel(w - 1, 0).a < 0.05, "top corners are see-through")
	check(out.get_pixel(w / 2, h / 2).a > 0.99, "the middle stays solid")
	check(out.get_pixel(0, h - 1).a > 0.99 and out.get_pixel(w - 1, h - 1).a > 0.99, "bottom corners stay (the card continues below)")


func _catalogue() -> void:
	var pkgs: Array = []
	for i in 600:
		pkgs.append({"id": "p%d" % i, "title": "Package %d" % i, "type": "map", "url": "https://example.org/p%d.zip" % i, "license": "CC-BY-4.0", "author": "Someone"})
	var text := JSON.stringify({"packages": pkgs})
	var src := MarketSources.normalize({"id": "big", "name": "Big", "type": "dmc_index", "url": "https://example.org/index.json"})
	var t0 := Time.get_ticks_usec()
	MarketListing.parse_text(src, text, {"url": "https://example.org/index.json"})      # runs until its first wait
	var call_ms := (Time.get_ticks_usec() - t0) / 1000.0
	check(call_ms <= 15.0, "a 600-package catalogue costs the main thread ≤ 15 ms (%.1f ms)" % call_ms)
	var res: Dictionary = await MarketListing.parse_text(src, text, {"url": "https://example.org/index.json"})
	check((res.get("packages", []) as Array).size() == 600, "all 600 packages read (%d)" % (res.get("packages", []) as Array).size())
	await _frames(3)


func _view() -> void:
	var path := ProjectSettings.globalize_path("res://market/examples/dmc_index.example.json")
	var fixture := MarketSources.normalize({"id": "fixture", "name": "Fixture-Index", "type": "dmc_index", "url": path})
	var bookmark := MarketSources.normalize({"id": "bm", "name": "Bookmark", "type": "manual", "url": "https://example.org/", "content_types": ["map"]})
	MarketSources.save_all([fixture, bookmark])
	var host := Control.new()
	host.theme = AppTheme.build()
	host.size = Vector2(1500, 900)
	add_child(host)
	var view: Control = (load("res://market/market_view.gd") as GDScript).new()
	view.size = Vector2(1500, 900)
	host.add_child(view)
	check(await _wait_for(func() -> bool: return (view.get("_cards") as Dictionary).size() >= 4, 5.0), "cards are there (%d)" % (view.get("_cards") as Dictionary).size())
	await _frames(3)
	# no clipping per card
	for c: Node in view.find_children("*", "MarketCard", true, false):
		check((c as CanvasItem).clip_children == CanvasItem.CLIP_CHILDREN_DISABLED, "card %s draws without clipping" % c.name)
	# several sources finishing in the same frame: one rebuild
	var before: int = view.get("grid_builds")
	view.call("_refresh_grid")
	view.call("_refresh_grid")
	view.call("_refresh_grid")
	await _frames(1)
	var after: int = view.get("grid_builds")
	check(after - before <= 1, "three refreshes in one frame build the grid once (%d)" % (after - before))
	await _frames(10)
	check(int(view.get("grid_builds")) == after, "no further rebuilds without changes")
	# cards are kept by package id
	var cards: Dictionary = view.get("_cards")
	var keep_id := ""
	var change_id := ""
	for id: String in cards:
		if id.begins_with("fixture:"):
			if keep_id.is_empty():
				keep_id = id
			elif change_id.is_empty():
				change_id = id
	var keep_card: Object = cards[keep_id]
	var state: Dictionary = (view.get("_state") as Dictionary)["fixture"]
	var pk: Array = state["packages"]
	var removed_id := ""
	for i in pk.size():
		var p: Dictionary = pk[i]
		if str(p["id"]) == change_id:
			var p2 := p.duplicate(true)
			p2["title"] = "Renamed package"
			pk[i] = p2
	for i in range(pk.size() - 1, -1, -1):
		var pid := str((pk[i] as Dictionary)["id"])
		if pid != keep_id and pid != change_id:
			removed_id = pid
			pk.remove_at(i)
			break
	view.call("_refresh_grid")
	await _frames(2)
	cards = view.get("_cards")
	check(cards.get(keep_id) == keep_card, "an unchanged package keeps its card")
	check(cards.has(change_id) and str((cards[change_id] as MarketCard).pkg.get("title", "")) == "Renamed package", "a changed package shows its new data")
	check(not removed_id.is_empty() and not cards.has(removed_id), "a removed package has no card")
	var seen := {}
	var dup := false
	for c: Node in view.find_children("*", "MarketCard", true, false):
		var cid := str((c as MarketCard).pkg.get("id", ""))
		dup = dup or seen.has(cid)
		seen[cid] = true
	check(not dup, "no package shows twice")
	check(seen.size() == cards.size(), "one card per entry (%d cards, %d entries)" % [seen.size(), cards.size()])
	# review I1: two entries with the same id (e.g. two feed items with the same title) – no card is left behind
	var twin: Dictionary = (pk[0] as Dictionary).duplicate(true)
	twin["title"] = "Twin with the same id"
	pk.append(twin)
	var fresh: Dictionary = (pk[0] as Dictionary).duplicate(true)
	fresh["id"] = "fixture:brand-new"
	fresh["title"] = "Brand new package"
	pk.append(fresh)
	var counts: Array = []
	for round_i in 4:
		view.call("_refresh_grid")
		await _frames(2)
		var live := 0
		for c: Node in view.find_children("*", "MarketCard", true, false):
			if not c.is_queued_for_deletion():
				live += 1
		counts.append(live)
	cards = view.get("_cards")
	check(counts[0] == counts[3], "rebuilding with a doubled id does not add cards (%s)" % str(counts))
	check(int(counts[3]) == cards.size(), "every card in the grid is a known card (%d in the grid, %d known)" % [counts[3], cards.size()])
	check(cards.has("fixture:brand-new"), "a new package gets a card")
	host.queue_free()
	await _frames(2)


## review: card pictures of cards that are gone (search / filter changed) are not downloaded any more – drop_stale()
## removes them from the queue, so the pictures of the new cards do not wait behind them.
class Holder extends Node:
	func on_tex(_t: Texture2D) -> void:
		pass


func _stale_cards() -> void:
	var old_fetch: Callable = MarketListing.http_fetch
	var old_offline: bool = MarketListing.offline
	MarketListing.offline = false
	MarketListing.http_fetch = func(_url: String, _opts: Dictionary) -> Dictionary:
		await get_tree().create_timer(0.5).timeout
		return {"ok": false}
	var inst: MarketThumbs = MarketThumbs._i()
	var holders: Array[Node] = []
	for i in MarketThumbs.MAX_PER_HOST + 4:
		var n := Holder.new()
		holders.append(n)
		MarketThumbs.request_card("https://example.org/stale-%d.png" % i, 1.5, 0.05, n.on_tex)
	check(inst._queue.size() == 4, "4 card pictures wait in the queue (%d)" % inst._queue.size())
	for n in holders:
		n.free()
	MarketThumbs.drop_stale()
	check(inst._queue.is_empty(), "pictures of freed cards leave the queue (%d left)" % inst._queue.size())
	var wants := 0
	for u: String in inst._card_want:
		if u.contains("/stale-"):
			wants += 1
	check(wants <= MarketThumbs.MAX_PER_HOST, "only the pictures already loading keep their card wishes (%d)" % wants)
	await get_tree().create_timer(0.8).timeout
	MarketListing.http_fetch = old_fetch
	MarketListing.offline = old_offline
