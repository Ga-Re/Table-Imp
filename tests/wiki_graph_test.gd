extends Node
## Wiki stage 5: the graph (data, filters, layout, dragging, wiki view, neighbours, card in Play) and "What we know" on the
## players' phones (switch, list, page without GM parts and revealing fields, links only to known pages, picture, command).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_graph_test.gd

var failures := 0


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


func run() -> void:
	get_window().size = Vector2i(1500, 900)
	var c := Campaigns.create_campaign("Graph world")
	var cid := str(c["id"])
	var wid := str(c["world_id"])
	var town := Wiki.create_page(wid, "place", "Grauenfels", "A grey town.")
	var region := Wiki.create_page(wid, "place", "Brebisch")
	var guild := Wiki.create_page(wid, "faction", "Ferry Guild", "They know [[Old Mill]].")
	var mill := Wiki.create_page(wid, "place", "Old Mill")
	var lonely := Wiki.create_page(wid, "item", "Lonely Ring")
	var npc := NpcStore.create("Mara", {"world_id": wid, "attitude": "hostile", "occupation": "Ferrywoman", "secret": "Smuggles salt."})
	var mara := Notes.get_note(str(NpcStore.get_npc(str(npc["id"]))["page_id"]))
	Wiki.add_link(Notes.get_note(str(town["id"])), "located_in", str(region["id"]))
	Wiki.add_link(mara, "lives_in", str(town["id"]))
	Wiki.add_link(Notes.get_note(str(guild["id"])), "seat", str(town["id"]))
	var ids := {"town": str(town["id"]), "region": str(region["id"]), "guild": str(guild["id"]), "mill": str(mill["id"]), "lonely": str(lonely["id"]), "mara": str(mara["id"])}
	test_data(wid, cid, ids)
	await test_view(wid, ids)
	await test_wiki(cid, wid, ids)
	test_phones(c, cid, wid, ids, str(npc["id"]))
	print("wiki_graph_test: %d failure(s)" % failures)


func _edge(g: Dictionary, a: String, b: String) -> Dictionary:
	for e: Dictionary in g["edges"]:
		if str(e["a"]) == a and str(e["b"]) == b or str(e["a"]) == b and str(e["b"]) == a:
			return e
	return {}


func test_data(wid: String, cid: String, ids: Dictionary) -> void:
	var g := WikiGraphData.build(wid)
	eq((g["nodes"] as Array).size(), 6, "every page a node")
	eq(str(_edge(g, ids["mara"], ids["town"]).get("rel", "")), "lives_in", "a typed connection")
	check(_edge(g, ids["mara"], ids["town"]).get("label", "") == I18n.t("Lives in"), "with its label")
	check(bool(_edge(g, ids["guild"], ids["mill"]).get("link", false)), "a [[link]] in the text is a line too")
	check(_edge(WikiGraphData.build(wid, {"links": false}), ids["guild"], ids["mill"]).is_empty(), "links can be switched off")
	var places := WikiGraphData.build(wid, {"kinds": ["place"]})
	check((places["nodes"] as Array).all(func(n: Dictionary) -> bool: return WikiTplStd.PLACES.has(n["kind"])), "filter: kinds")
	check(not _edge(places, ids["town"], ids["region"]).is_empty(), "connections between the kept pages stay")
	var only_seat := WikiGraphData.build(wid, {"rels": ["seat"]})
	eq((only_seat["edges"] as Array).size(), 1, "filter: connection types")
	var near := WikiGraphData.build(wid, {"center": ids["mara"], "radius": 1})
	eq((near["nodes"] as Array).map(func(n: Dictionary) -> String: return n["id"]).size(), 2, "radius 1: the page and its neighbour")
	var near2 := WikiGraphData.build(wid, {"center": ids["mara"], "radius": 2})
	check((near2["nodes"] as Array).any(func(n: Dictionary) -> bool: return n["id"] == ids["region"]) and not (near2["nodes"] as Array).any(func(n: Dictionary) -> bool: return n["id"] == ids["lonely"]), "radius 2")
	Wiki.set_known(cid, ids["town"], "known")
	Wiki.set_known(cid, ids["mara"], "rumour")
	var seen := WikiGraphData.build(wid, {"cid": cid})
	eq((seen["nodes"] as Array).size(), 2, "what the campaign knows")
	check((seen["nodes"] as Array).any(func(n: Dictionary) -> bool: return n["id"] == ids["mara"] and n["state"] == "rumour"), "rumours marked")
	# positions are kept quietly
	var fired := [0]
	var cb := func(_w: String) -> void: fired[0] += 1
	Wiki.bus().changed.connect(cb)
	WikiGraphData.save_positions(wid, {ids["town"]: Vector2(10, 20)})
	Wiki.bus().changed.disconnect(cb)
	eq(fired[0], 0, "saving positions changes nothing anyone shows")
	eq(WikiGraphData.positions(wid).get(ids["town"]), Vector2(10, 20), "positions kept in the world")


func test_view(wid: String, ids: Dictionary) -> void:
	var v := WikiGraphView.new()
	v.size = Vector2(800, 600)
	add_child(v)
	v.set_data(WikiGraphData.build(wid), {ids["lonely"]: Vector2(300, 200)})
	v.settle()
	var pos := v.positions()
	var min_d := INF
	var keys := pos.keys()
	for i in keys.size():
		for j in range(i + 1, keys.size()):
			min_d = minf(min_d, (pos[keys[i]] as Vector2).distance_to(pos[keys[j]]))
	check(min_d > 20.0, "pages do not lie on each other (%.1f)" % min_d)
	var edge_d := 0.0
	var data := WikiGraphData.build(wid)
	for e: Dictionary in data["edges"]:
		edge_d += (pos[str(e["a"])] as Vector2).distance_to(pos[str(e["b"])])
	edge_d /= maxf(1.0, (data["edges"] as Array).size())
	var all_d := 0.0
	var n := 0
	for i in keys.size():
		for j in range(i + 1, keys.size()):
			all_d += (pos[keys[i]] as Vector2).distance_to(pos[keys[j]])
			n += 1
	check(edge_d < all_d / n, "connected pages are closer on average (%.0f < %.0f)" % [edge_d, all_d / n])
	eq(pos[ids["lonely"]], Vector2(300, 200), "a placed page stays")
	v.fit()
	await frames(2)
	var at := v._to_screen(pos[ids["town"]])
	eq(v.node_at(at), ids["town"], "a page under the mouse")
	var moved: Array = []
	v.node_moved.connect(func(id: String, p: Vector2) -> void: moved.append([id, p]))
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = at
	v._gui_input(press)
	var mm := InputEventMouseMotion.new()
	mm.position = at + Vector2(40, 30)
	v._gui_input(mm)
	var rel := InputEventMouseButton.new()
	rel.button_index = MOUSE_BUTTON_LEFT
	rel.position = at + Vector2(40, 30)
	v._gui_input(rel)
	check(moved.size() == 1 and moved[0][0] == ids["town"], "dragging a page places it")
	check(bool(v.nodes[ids["town"]]["fixed"]), "and it stays there")
	var clicked: Array = []
	v.node_clicked.connect(func(id: String) -> void: clicked.append(id))
	var at2 := v._to_screen(v.nodes[ids["guild"]]["pos"])
	press.position = at2
	rel.position = at2
	v._gui_input(press)
	v._gui_input(rel)
	eq(clicked, [ids["guild"]], "a click selects")
	v.queue_free()


func test_wiki(cid: String, wid: String, ids: Dictionary) -> void:
	var view: Control = (load("res://wiki/wiki_view.gd") as GDScript).new()
	view.size = Vector2(1400, 860)
	add_child(view)
	await frames()
	view.call("open", {"world_id": wid})
	view.call("set_graph", true)
	await frames(4)
	var gp := view.find_children("*", "WikiGraphPanel", true, false).filter(func(n: Node) -> bool: return (n as Control).is_visible_in_tree())
	check(not gp.is_empty(), "the graph of the world in the wiki")
	if not gp.is_empty():
		var panel := gp[0] as WikiGraphPanel
		eq(panel.graph.nodes.size(), 6, "all pages")
		panel.graph.node_activated.emit(ids["mara"])
		await frames(4)
		var reader := view.find_children("*", "WikiPage", true, false)[0] as WikiPage
		check(reader.is_visible_in_tree() and str(reader.note["id"]) == ids["mara"], "double click opens the page")
		check(not panel.is_visible_in_tree(), "and leaves the graph")
		var near := reader.find_children("*", "WikiGraphPanel", true, false)
		check(not near.is_empty() and (near[0] as WikiGraphPanel).graph.nodes.size() == 2, "neighbours under the profile box")
	view.queue_free()
	# a graph card in Play's card layer
	var host := WikiCardHost.new()
	host.size = Vector2(1200, 800)
	add_child(host)
	var card := host.open_graph(ids["town"])
	await frames(3)
	var g := card.find_children("*", "WikiGraphView", true, false)
	check(not g.is_empty() and (g[0] as WikiGraphView).nodes.has(ids["region"]), "a graph card around a page")
	eq(host.open_graph(ids["town"]), card, "the same graph card comes to the front")
	host.queue_free()
	check(cid != "", "")


func test_phones(c: Dictionary, cid: String, wid: String, ids: Dictionary, npc_id: String) -> void:
	var ada := Model.character("Ada")
	Campaigns.save_character(ada)
	(c["character_ids"] as Array).append(ada["id"])
	Campaigns.save_campaign(c)
	var aid := str(ada["id"])
	eq(RemoteWiki.state(aid, "player")["on"], false, "off by default")
	Wiki.set_phones(cid, true)
	Wiki.set_known(cid, ids["guild"], "known")
	check(Wiki.phones_on(cid), "the switch stays when knowledge changes")
	var st := RemoteWiki.state(aid, "player")
	var listed := (st["pages"] as Array).map(func(p: Dictionary) -> String: return p["id"])
	check(listed.has(ids["town"]) and listed.has(ids["mara"]) and listed.has(ids["guild"]), "known pages and rumours")
	check(not listed.has(ids["mill"]) and not listed.has(ids["lonely"]), "never unknown pages")
	check(JSON.stringify(RemoteApi.player_state(aid, "player", {})).contains("Grauenfels"), "the list comes with the state")
	var rumour := RemoteWiki.page(aid, "player", ids["mara"])
	check(not rumour.is_empty() and not rumour.has("text") and not rumour.has("fields"), "a rumour: title and kind only")
	Wiki.set_known(cid, ids["mara"], "known")
	var page := RemoteWiki.page(aid, "player", ids["mara"])
	var js := JSON.stringify(page)
	check(not js.contains("Smuggles"), "never the parts only for the GM")
	check(js.contains("Ferrywoman") and not js.contains(I18n.t("Hostile##attitude")), "fields without the revealing ones")
	check((page["links"] as Array).any(func(gr: Dictionary) -> bool: return (gr["pages"] as Array).any(func(p: Dictionary) -> bool: return p["id"] == ids["town"])), "connections to known pages")
	var g := RemoteWiki.page(aid, "player", ids["guild"])
	check(str(g["text"]) == "They know Old Mill.", "a link to an unknown page is plain text (%s)" % g["text"])
	Wiki.set_known(cid, ids["mill"], "rumour")
	g = RemoteWiki.page(aid, "player", ids["guild"])
	check(str(g["text"]).contains("⟦%s|Old Mill⟧" % ids["mill"]), "a link to a page they know becomes a link")
	eq(RemoteWiki.page(aid, "player", ids["lonely"]), {}, "an unknown page is not given out")
	eq(RemoteWiki.page("", "party", ids["town"]), {}, "a party link without a running game gets nothing")
	check(RemoteApi.player_command(aid, "wiki.page", {"id": ids["town"]}, {}, "player")["ok"], "the command")
	check(not RemoteApi.player_command(aid, "wiki.page", {"id": ids["lonely"]}, {}, "player")["ok"], "the command refuses unknown pages")
	# the picture: the page's own
	var img := Image.create(20, 20, false, Image.FORMAT_RGBA8)
	var file := App.ws("graph-pic.png")
	img.save_png(file)
	Wiki.set_image(Notes.get_note(ids["town"]), file)
	check(not RemoteWiki.picture_path(aid, "player", ids["town"]).is_empty(), "the picture of a known page")
	eq(RemoteWiki.picture_path(aid, "player", ids["mill"]), "", "no picture of a rumour")
	Wiki.set_phones(cid, false)
	eq(RemoteWiki.page(aid, "player", ids["town"]), {}, "switched off: nothing")
	check(wid != "" and npc_id != "", "")
