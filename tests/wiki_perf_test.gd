extends Node
## The wiki's caches and batch paths show what a fresh build would show (audit December 2026, wiki area).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_perf_test.gd

var failures := 0
var _n := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func until(cond: Callable, max_frames: int = 600) -> bool:
	for i in max_frames:
		if cond.call():
			return true
		await get_tree().process_frame
		await get_tree().create_timer(0.005).timeout
	return false


func png(w: int = 40, h: int = 30, color: Color = Color.RED) -> String:
	_n += 1
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(color)
	img.set_pixel(0, 0, Color8(_n % 256, 7, 9))
	var p := App.ws("pic %d.png" % _n)
	img.save_png(p)
	return p


func run() -> void:
	get_window().size = Vector2i(1500, 1000)
	await until(Library.is_loaded)            # it reports changes then
	await frames(10)
	test_autolink()
	await test_rich_image()
	var cid := str(Campaigns.create_campaign("Perf")["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	test_used_in(wid)
	test_rename(wid)
	test_quick(wid)
	test_places(wid, cid)
	await test_page_current(wid, cid)
	await test_view(wid, cid)
	await test_gallery(wid)
	await test_world_view(wid)
	await test_pictures(wid)
	await test_graph(wid)
	print("wiki_perf_test: %d failure(s)" % failures)

# ================================================================ links in texts

## autolink as it was before it skipped titles that are not in the text (ties of equal length in a fixed order).
func _old_autolink(md: String, titles: Array, own_title: String) -> String:
	var wanted: Array = []
	var own := own_title.strip_edges().to_lower()
	for t: Variant in titles:
		var s := str(t).strip_edges()
		if s.length() >= 3 and s.to_lower() != own and not s.contains("]") and not s.contains("|") and not s.contains("["):
			wanted.append(s)
	wanted.sort_custom(func(a: String, b: String) -> bool: return a.length() > b.length() if a.length() != b.length() else a < b)
	var done := {}
	for t: String in wanted:
		if NotesOps.links_to(md, t):
			done[t.to_lower()] = true
	var lines := md.split("\n")
	var fence := false
	for i in lines.size():
		var line := lines[i]
		var st := line.strip_edges()
		if st.begins_with("```") or st.begins_with("~~~"):
			fence = not fence
			continue
		if fence or st.begins_with("#") or st.is_empty():
			continue
		var keep: Array = []
		var masked := WikiText._mask(line, keep)
		for t: String in wanted:
			if done.has(t.to_lower()):
				continue
			var at := WikiText._word_at(masked.to_lower(), t.to_lower())
			if at < 0:
				continue
			keep.append("[[%s|%s]]" % [t, masked.substr(at, t.length())])
			masked = masked.substr(0, at) + "\u0001%d\u0002" % (keep.size() - 1) + masked.substr(at + t.length())
			done[t.to_lower()] = true
		lines[i] = WikiText._unmask(masked, keep)
	return "\n".join(lines)


func test_autolink() -> void:
	var titles := ["Grauenfels", "Mara", "Mara Eisenhut", "Eisenhut Mara", "Die Ödnis", "Große Straße", "GRAUENFELS", "Ab", "Turm", "Alter Turm", "Bad [x]", "Nie Da", " Rand "]
	var bits := ["Mara Eisenhut Mara", "grauenfels", "GRAUENFELS", "der alte Turm", "alter turm", "die ödnis", "GROSSE STRASSE", "große straße", "[[Mara]]", "[[mara eisenhut|die Händlerin]]",
		"`Turm`", "[Turm](dmc:location/1)", "https://x.de/Mara", "**Mara:** Text", "Maras", "Turm.", "(Turm)", "rand", "xTurm", "<b>Mara</b>", "Rand"]
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for round in 400:
		var lines := PackedStringArray()
		for i in rng.randi_range(1, 6):
			match rng.randi_range(0, 9):
				0:
					lines.append("```")
				1:
					lines.append("# " + bits[rng.randi() % bits.size()])
				_:
					var w := PackedStringArray()
					for k in rng.randi_range(0, 6):
						w.append(bits[rng.randi() % bits.size()])
					lines.append(" ".join(w))
		var md := "\n".join(lines)
		var own: String = titles[rng.randi() % titles.size()]
		var got := WikiText.autolink(md, titles, own)
		if got != _old_autolink(md, titles, own):
			check(false, "autolink differs for: " + md)
			return
	eq(WikiText.autolink("Mara goes to GRAUENFELS.", ["Mara", "Grauenfels"]), "[[Mara|Mara]] goes to [[Grauenfels|GRAUENFELS]].", "first mentions become links")

# ================================================================ pictures

func test_rich_image() -> void:
	var p := png(1600, 1200)
	var small := RichImage.texture_async(p, true)
	check(small != null, "a placeholder at once")
	var big := RichImage.texture_async(p)
	check(small != big, "two versions")
	check(await until(func() -> bool: return small.get_width() > 1 and big.get_width() > 1), "both are decoded")
	eq(small.get_size(), Vector2(512, 384), "the small one")
	eq(big.get_size(), Vector2(1600, 1200), "the large one")
	check(RichImage.texture_async(p, true) == small, "kept")
	eq(RichImage.original_size(p), Vector2i(1600, 1200), "original size")
	RichImage.forget(p)
	check(RichImage.texture_async(p, true) != small, "forgotten: both versions")
	# the limit: what is shown stays, the rest goes
	await until(func() -> bool: return RichImage.original_size(p).x > 0)
	var held := RichImage.texture_now(p)
	var sum := RichImage.bytes()
	check(sum >= 1600 * 1200 * 4, "bytes are counted")
	var fake := png(8, 8)
	RichImage.texture_now(fake)
	for k: String in RichImage._cache:
		RichImage._cache[k]["ms"] = -100000
	RichImage._cache[fake]["bytes"] = RichImage.MAX_BYTES
	RichImage._trim()
	check(not RichImage._cache.has(fake), "over the limit: a picture nobody shows is dropped")
	RichImage._cache[p]["bytes"] = RichImage.MAX_BYTES * 2
	RichImage._cache[p]["used"] = 0
	RichImage._trim()
	check(RichImage._cache.has(p) and RichImage.texture_now(p) == held, "one on the screen is kept")
	held = null
	RichImage._cache[p]["ms"] = -100000
	RichImage._trim()
	check(not RichImage._cache.has(p), "…until it is not shown any more")

# ================================================================ where the Compendium is used

func test_used_in(wid: String) -> void:
	var a := Wiki.new_entry(wid, "enemy", "Boss goblin")
	var b := Wiki.new_entry(wid, "location", "Cave")
	var ids := func(id: String) -> Array: return WikiCmp.used_in(wid, "monster", id).map(func(r: Dictionary) -> String: return "%s:%s" % [r["title"], r["how"]])
	eq(ids.call("srd-goblin"), [], "nothing yet")
	var n := Notes.get_note(str(a["id"]))
	n["extra"]["basis"] = "Goblin"
	n["extra"]["dmc_ref_basis"] = "monster/srd-goblin"
	n["body"] = "[Goblin](dmc:monster/srd-goblin)"
	Notes.save_note(n)
	var how := str(ids.call("srd-goblin")[0]) if ids.call("srd-goblin").size() == 1 else ""
	check(how.begins_with("Boss goblin:") and not how.ends_with(I18n.t("Link")), "the field counts before the link")
	n = Notes.get_note(str(b["id"]))
	n["body"] = "[Goblins](dmc:monster/srd-goblin), [Owl](dmc:cmp/srd-owlbear), [x](dmc:monster/srd-x) [y](dmc:monster/a%20b)"
	Notes.save_note(n)
	eq(ids.call("srd-goblin").size(), 2, "after a save")
	eq(ids.call("srd-owlbear"), ["Cave:" + I18n.t("Link")], "old links")
	eq(ids.call("a b").size(), 1, "an id with a space")
	n = Notes.get_note(str(b["id"]))
	n["title"] = "Deep cave"
	Notes.save_note(n)
	eq(ids.call("srd-x"), ["Deep cave:" + I18n.t("Link")], "the new title")
	# changed outside the app
	var path := str(Notes.get_note(str(b["id"]))["path"])
	var text := FileAccess.get_file_as_string(path).replace("srd-x", "srd-z")
	OS.delay_msec(1100)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	eq(ids.call("srd-z").size(), 1, "a file changed outside is noticed")
	eq(ids.call("srd-x"), [], "…the old link is gone")
	Notes.delete_note(str(b["id"]))
	eq(ids.call("srd-owlbear"), [], "deleted")


func test_rename(wid: String) -> void:
	var town := Wiki.new_entry(wid, "location", "Oldtown")
	var by := {}
	for k: String in ["text", "field", "typed", "none"]:
		by[k] = str(Wiki.new_entry(wid, "location", "R " + k)["id"])
	var n := Notes.get_note(by["text"])
	n["body"] = "See [[Oldtown|the town]]."
	Notes.save_note(n)
	n = Notes.get_note(by["field"])
	n["extra"]["located_in"] = ["[[oldtown]]"]
	Notes.save_note(n)
	n = Notes.get_note(by["typed"])
	n["body"] = "See [Oldtown](dmc:location/%s)." % town["id"]
	Notes.save_note(n)
	n = Notes.get_note(str(town["id"]))
	n["title"] = "Newtown"
	Notes.save_note(n)
	eq(str(Notes.get_note(by["text"])["body"]).strip_edges(), "See [[Newtown|the town]].", "a link in the text follows")
	eq(Notes.get_note(by["field"])["extra"]["located_in"], ["[[Newtown]]"], "a field follows")
	check(str(Notes.get_note(by["typed"])["body"]).contains("[Newtown](dmc:location/"), "a typed link shows the new title")


func test_quick(wid: String) -> void:
	var id := str(Wiki.create_page(wid, "location", "Quick one", "The Harbour is foggy.")["id"])
	var hits := func(q: String) -> Array: return WikiQuick.results(q, wid, "").filter(func(r: Dictionary) -> bool: return r["kind"] == "page").map(func(r: Dictionary) -> String: return r["id"])
	eq(hits.call("harbour"), [id], "a word of the text")
	var n := Notes.get_note(id)
	n["body"] = "The mill is foggy."
	n["tags"] = ["Damp"]
	Notes.save_note(n)
	eq(hits.call("harbour"), [], "the text changed within the same second")
	eq(hits.call("mill #damp"), [id], "…the new text and tag are found")
	eq(str(WikiQuick.results("mill", wid, "")[0]["snippet"]).contains("The mill is foggy"), true, "with its snippet")


func test_places(wid: String, cid: String) -> void:
	for i in 4:
		var n := Wiki.new_entry(wid, ["npc", "location", "faction", "item"][i], "Place %d" % i, cid if i % 2 == 1 else "")
		if i == 2:
			n = Notes.get_note(str(n["id"]))
			n["folder"] = str(n["folder"]) + "/Guilds/Old"
			Notes.save_note(n)
	var keep := {}
	for p: Dictionary in Wiki.pages(wid):
		eq(WikiFolders.rel_of(p, keep), WikiFolders.rel_of(p), "the folder of “%s” with shared lookups" % p["title"])

# ================================================================ entry

func _page_stale(page: WikiPage, id: String, cid: String, why: String) -> void:
	check(not page.is_current(id, "", cid), why + ": built again")
	page.show_page(Notes.get_note(id), "", cid)
	check(page.is_current(id, "", cid), why + ": then it is current")


func test_page_current(wid: String, cid: String) -> void:
	var town := Wiki.new_entry(wid, "location", "Current")
	var id := str(town["id"])
	var npc := Wiki.new_entry(wid, "npc", "Current NPC")
	var page := WikiPage.new()
	page.size = Vector2(900, 800)
	add_child(page)
	await get_tree().create_timer(0.5).timeout          # what making the entries still reports later
	page.show_page(Notes.get_note(id), "", cid)
	await frames(6)
	check(page.is_current(id, "", cid), "nothing changed")
	check(not page.is_current(id, cid, cid), "another view")
	check(not page.is_current(id, "", ""), "another campaign")
	check(not page.is_current(str(npc["id"]), "", cid), "another entry")
	App.set_setting("last_view", "wiki")
	check(page.is_current(id, "", cid), "a setting that only remembers a place")
	var n := Notes.get_note(id)
	n["body"] = "Text"
	Notes.save_note(n)
	_page_stale(page, id, cid, "the entry saved")
	n = Notes.get_note(str(npc["id"]))
	n["tags"] = ["x"]
	Notes.save_note(n)
	_page_stale(page, id, cid, "another entry saved")
	Wiki.set_known(cid, id, "rumour")
	_page_stale(page, id, cid, "knowledge")
	Wiki.save_world(Wiki.get_world(wid), true)
	_page_stale(page, id, cid, "the world file")
	var s := CampaignOps.create_session(cid)
	_page_stale(page, id, cid, "a session")
	s["summary"] = "Current"
	Campaigns.save_session(s)
	_page_stale(page, id, cid, "a session's text")
	NpcStore.save(NpcStore.get_npc(str(Wiki.field(Notes.get_note(str(npc["id"])), "dmc_npc"))))
	_page_stale(page, id, cid, "an NPC")
	Atlas.save(cid)
	_page_stale(page, id, cid, "a map")
	App.set_setting("wiki_neighbours", 2)
	_page_stale(page, id, cid, "a setting")
	Library.changed.emit()
	_page_stale(page, id, cid, "the library")
	Compendium.changed.emit()
	_page_stale(page, id, cid, "the Compendium")
	# outside the app
	var path := str(Notes.get_note(id)["path"])
	var text := FileAccess.get_file_as_string(path).replace("Text", "Other")
	OS.delay_msec(1100)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	_page_stale(page, id, cid, "the file changed outside")
	WikiImages.attach(id, [str(Notes.add_attachment_ex(Notes.get_note(id), png())["path"])])
	_page_stale(page, id, cid, "a picture")
	var pic := Wiki.image_path(Notes.get_note(id))
	OS.delay_msec(1100)
	DirAccess.copy_absolute(png(50, 50, Color.GREEN), pic)
	_page_stale(page, id, cid, "the picture file replaced")
	DirAccess.remove_absolute(pic)
	check(not page.is_current(id, "", cid), "the picture file is gone")
	page.show_page(Notes.get_note(id), "", cid)
	DirAccess.copy_absolute(png(50, 50, Color.BLUE), pic)
	check(not page.is_current(id, "", cid), "…and there again")
	page.queue_free()


func test_view(wid: String, cid: String) -> void:
	var a := str(Wiki.new_entry(wid, "location", "View A")["id"])
	var b := str(Wiki.new_entry(wid, "location", "View B")["id"])
	var pc := Wiki.new_entry(wid, "pc", "Ilka", cid)
	var ch_id := str(Wiki.field(Notes.get_note(str(pc["id"])), TypeLinks.CHARACTER_KEY))
	var other := str(Wiki.create_world("Elsewhere")["id"])
	var far := Wiki.new_entry(other, "location", "Far")
	WorldContext.set_campaign(cid)
	var view: Control = (load("res://wiki/wiki_view.gd") as GDScript).new()
	view.size = Vector2(1500, 1000)
	add_child(view)
	await frames(6)
	var page: WikiPage = view.get("_page")
	var body := func() -> int: return page._body_box.get_instance_id() if page._body_box != null and is_instance_valid(page._body_box) else 0
	view.call("open", {"page_id": a})
	var first: int = body.call()
	await frames(6)
	check(first != 0 and body.call() == first, "opening an entry builds it once")
	view.visible = false
	await frames(3)
	view.visible = true
	await frames(6)
	eq(body.call(), first, "shown again: the entry stays")
	# hit points in play
	var ch := Campaigns.get_character(ch_id)
	ch["hp"] = 3
	Campaigns.save_character(ch)
	await frames(4)
	eq(body.call(), first, "hit points of a character do not rebuild it")
	ch["name"] = "Ilka the Red"
	Campaigns.save_character(ch)
	await frames(4)
	check(body.call() != first, "its name does")
	first = body.call()
	# another world
	var n := Notes.get_note(str(far["id"]))
	n["body"] = "far away"
	Notes.save_note(n)
	await frames(4)
	eq(body.call(), first, "an entry of another world does not rebuild it")
	n = Notes.get_note(b)
	n["body"] = "[[View A]]"
	Notes.save_note(n)
	await frames(4)
	check(body.call() != first, "one of this world does (it is mentioned there)")
	view.call("_open_page", b)
	await frames(4)
	eq(str(page.note["id"]), b, "another entry")
	# the start page
	view.call("_open_page", "")
	await frames(4)
	var home: WikiHome = view.get("_home")
	var top := home.get_child(0).get_instance_id()
	view.call("_show_current")
	eq(home.get_child(0).get_instance_id(), top, "the start page stays")
	n = Notes.get_note(b)
	n["title"] = "View C"
	Notes.save_note(n)
	await frames(4)
	check(home.find_children("*", "Button", true, false).any(func(x: Button) -> bool: return x.text == "View C"), "…and follows a new title")
	view.queue_free()
	await frames(2)


func test_world_view(wid: String) -> void:
	WorldContext.set_world(wid)
	var v := WorldView.new()
	v.size = Vector2(1400, 900)
	add_child(v)
	await get_tree().create_timer(0.5).timeout
	v.refresh()
	var card := func() -> int: return v.overview.get_child(1).get_instance_id()
	var was: int = card.call()
	v.visible = false
	v.visible = true
	eq(card.call(), was, "back on the world view: it stays")
	v.visible = false
	Wiki.create_page(wid, "location", "Made meanwhile")
	v.visible = true
	check(card.call() != was, "…unless something changed meanwhile")
	was = card.call()
	v.visible = false
	WorldContext.set_campaign(str(Campaigns.create_campaign("Other")["id"]))
	v.visible = true
	check(card.call() != was, "another current campaign")
	v.queue_free()


func test_gallery(wid: String) -> void:
	for i in 70:
		Wiki.create_page(wid, "location", "Card %03d" % i)
	var g := WikiGallery.new()
	g.size = Vector2(900, 700)
	add_child(g)
	var pages := Wiki.pages(wid)
	g.show_pages(wid, pages)
	eq(g.cards().size(), mini(WikiGallery.CHUNK, pages.size()), "the first cards at once")
	check(await until(func() -> bool: return g.cards().size() == pages.size()), "the rest follows")
	var names := func() -> Array: return g.cards().map(func(c: Node) -> String: return str(c.name).trim_prefix("Card_"))
	var want := func() -> Array:
		var s := Wiki.pages(wid)
		s.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
		return s.map(func(p: Dictionary) -> String: return str(p["id"]))
	eq(names.call(), want.call(), "in order")
	var before := g.cards()
	g.show_pages(wid, Wiki.pages(wid))
	eq(g.cards(), before, "nothing changed: the same cards")
	# one renamed (to the front), one deleted, one new
	var id := Wiki.find(wid, "Card 050")
	var n := Notes.get_note(id)
	n["title"] = "AAA"
	Notes.save_note(n)
	Notes.delete_note(Wiki.find(wid, "Card 010"))
	Wiki.create_page(wid, "location", "Card 005b")
	g.show_pages(wid, Wiki.pages(wid))
	await until(func() -> bool: return g._made >= g._todo.size())
	eq(names.call(), want.call(), "changed entries: the right cards in the right order")
	check(g.cards().filter(func(c: Node) -> bool: return before.has(c)).size() >= 60, "the unchanged cards were kept")
	# a picture
	id = Wiki.find(wid, "Card 020")
	WikiImages.attach(id, [str(Notes.add_attachment_ex(Notes.get_note(id), png())["path"])])
	g.show_pages(wid, Wiki.pages(wid))
	await until(func() -> bool: return g._made >= g._todo.size())
	var card: Node = g.cards()[(names.call() as Array).find(id)]
	check(card.find_children("*", "TextureRect", true, false).any(func(t: TextureRect) -> bool: return t.stretch_mode == TextureRect.STRETCH_KEEP_ASPECT_COVERED), "a new picture shows")
	# a Library picture that is changed keeps its id
	var file := App.cache_dir("wiki_perf").path_join("blend.png")
	var pic := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	pic.fill(Color.GREEN)
	pic.save_png(file)
	var asset := str(Library.import_file(file)["id"])
	id = NpcStore.ensure_page(str(NpcStore.create("Portrait", {"world_id": wid, "portrait_asset": asset})["id"]))
	eq(WikiImages.cover(Notes.get_note(id)), {"asset": asset}, "an NPC with a Library picture")
	g.show_pages(wid, Wiki.pages(wid))
	await until(func() -> bool: return g._made >= g._todo.size())
	var old_card: Node = g.cards()[(names.call() as Array).find(id)]
	Library.set_blend(asset, {"mode": "key", "color": "#00ff00", "tolerance": 0.1, "softness": 0.1})
	g.show_pages(wid, Wiki.pages(wid))
	await until(func() -> bool: return g._made >= g._todo.size())
	check(g.cards()[(names.call() as Array).find(id)] != old_card, "a changed Library picture: a new card")
	g.show_pages(wid, [])
	eq(g.cards().size(), 0, "no entries, no cards")
	g.queue_free()


func test_pictures(wid: String) -> void:
	var id := str(Wiki.create_page(wid, "location", "Pictures")["id"])
	var got := [-1]
	WikiImages.take_files(id, PackedStringArray([png(10, 10), png(20, 10), "/nowhere/x.png", png(30, 10), "/tmp/x.pdf"]), Callable(), func(n: int) -> void: got[0] = n)
	eq(WikiImages.list(Notes.get_note(id)).size(), 0, "read in the background")
	check(await until(func() -> bool: return got[0] >= 0), "…and stored")
	eq(got[0], 3, "three of them")
	eq(WikiImages.list(Notes.get_note(id)).map(func(it: Dictionary) -> int: return RichImage.header_size(str(it["file"])).x), [10, 20, 30], "in the order given")
	# the page writes while they are read, then closes
	var page := WikiPage.new()
	add_child(page)
	page.show_page(Notes.get_note(id), "", "", true)
	check(page.drop_pictures(PackedStringArray([png(40, 10)])), "the page takes a picture")
	var n := Notes.get_note(id)
	n["tags"] = ["meanwhile"]
	Notes.save_note(n)
	page.free()
	check(await until(func() -> bool: return WikiImages.list(Notes.get_note(id)).size() == 4), "a closed page: the picture still arrives")
	eq(Notes.get_note(id)["tags"], ["meanwhile"], "and nothing written meanwhile is lost")


func test_graph(wid: String) -> void:
	var a := str(Wiki.create_page(wid, "location", "Graph A")["id"])
	var b := str(Wiki.create_page(wid, "location", "Graph B")["id"])
	Wiki.add_link(Notes.get_note(a), "located_in", b)
	var g := WikiGraphView.new()
	g.size = Vector2(600, 400)
	add_child(g)
	g.set_data(WikiGraphData.build(wid, {}), {})
	g.settle()
	g.fit()
	g.set_process(false)
	var pos := g.positions()
	g.set_data(WikiGraphData.build(wid, {}), {})
	check(not g.is_processing(), "the same graph rests")
	eq(g.positions(), pos, "…where it was")
	g.set_data(WikiGraphData.build(wid, {}), {a: Vector2(500, 500)})
	check(g.is_processing() and g.positions()[a] == Vector2(500, 500), "a kept position counts")
	g.settle()
	g.set_process(false)
	Wiki.create_page(wid, "location", "Graph C")
	g.set_data(WikiGraphData.build(wid, {}), {a: Vector2(500, 500)})
	check(g.is_processing(), "a new entry starts it again")
	g.queue_free()
