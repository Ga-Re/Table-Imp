extends Node
## Wiki merge, step F: the hidden view "Players & characters" (people/people_view.gd) and what only it used are gone.
##   * the files are deleted; "people" is only a retired id (Views.ROUTES) and resolve() maps every old link:
##     character / NPC → its wiki page (made when missing), player → start screen's Players tab, party tab → the
##     campaign's party page (made once), Enemies tab → the compendium's monsters, the rest → the wiki
##   * NpcStore.ensure_page and the wiki's {character_id} / {npc_id} make a missing page
##   * links go to the new places (AppLinks: character, NPC, enemy; Generators → Encounters "Open monsters")
##   * the wiki: a "Player" value is a chip that opens the PlayerWindow; a players source offers "+ New player"
##   tools/godot.sh -s res://tools/test.gd -- res://tests/people_retire_test.gd

var failures := 0
var checks := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("en")
	get_tree().root.theme = AppTheme.build()
	get_window().size = Vector2i(1400, 900)
	var c := Campaigns.create_campaign("Retire campaign")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var p := Model.player("Lena")
	Campaigns.save_player(p)
	var ada := Model.character("Ada")
	ada["player_id"] = str(p["id"])
	Campaigns.save_character(ada)
	var camp := Campaigns.get_campaign(cid)
	PeopleUtil.set_membership(camp, str(ada["id"]), true)
	Campaigns.save_campaign(camp)
	var d := {"cid": cid, "wid": wid, "pid": str(p["id"]), "ada": str(ada["id"])}
	_t_files()
	_t_resolve(d)
	_t_npc_page(d)
	await _t_wiki_open(d)
	_t_links(d)
	await _t_gen_button()
	await _t_player_chip(d)
	await _t_new_player(d)
	print("people_retire_test: %d checks, %d failures" % [checks, failures])


func _capture() -> Dictionary:
	var got := {"calls": []}
	var cb := func(view: String, args: Dictionary) -> void: (got["calls"] as Array).append([view, args])
	App.navigate_requested.connect(cb)
	got["cb"] = cb
	return got


func _release(got: Dictionary) -> void:
	App.navigate_requested.disconnect(got["cb"] as Callable)

# ---------------------------------------------------------------- files and routes

func _t_files() -> void:
	for gone: String in ["res://people/people_view.gd", "res://people/party_panel.gd", "res://enemies/bestiary_panel.gd", "res://enemies/enemies_route.gd"]:
		check(not ResourceLoader.exists(gone), "deleted: %s" % gone)
	for kept: String in ["res://people/player_panel.gd", "res://people/player_window.gd", "res://people/npc_panel.gd", "res://people/character_sheet.gd",
			"res://people/npc_store.gd", "res://people/people_util.gd", "res://people/npc_picker.gd", "res://people/token_art.gd"]:
		check(ResourceLoader.exists(kept), "kept: %s" % kept)
	check(not Views.LIST.any(func(v: Dictionary) -> bool: return str(v["id"]) == "people"), "no sidebar entry 'people'")
	check(Views.is_route("people") and Views.is_route("enemies") and Views.is_route("notes"), "people, enemies and notes are retired ids")


func _t_resolve(d: Dictionary) -> void:
	# a character without a page: the page is made once (in the world of its campaign), then found again
	check(TypeLinks.page_of_character(d["ada"]).is_empty(), "Ada has no page yet")
	var r := Views.resolve("people", {"character_id": d["ada"]})
	var page := TypeLinks.page_of_character(d["ada"])
	check(str(r["view"]) == "wiki" and not page.is_empty() and str(r["args"].get("page_id", "")) == page, "character -> its new wiki page: %s" % [r])
	eq(Wiki.world_id_of(Notes.get_note(page)), d["wid"], "… in the world of the character's campaign")
	eq(str(Views.resolve("people", {"tab": "characters", "character_id": d["ada"]})["args"].get("page_id", "")), page, "… and the same page again")
	eq(Views.resolve("people", {"character_id": "nope"}), {"view": "wiki", "args": {}}, "an unknown character -> the wiki")
	# players
	eq(Views.resolve("people", {"player_id": d["pid"]}), {"view": "dashboard", "args": {"tab": "players", "player_id": d["pid"]}}, "player -> start screen, Players tab")
	eq(Views.resolve("people", {"tab": "players"}), {"view": "dashboard", "args": {"tab": "players"}}, "players tab -> start screen, Players tab")
	# the party tab: the campaign's party page, made once
	var r1 := Views.resolve("people", {"tab": "party", "campaign_id": d["cid"]})
	var party := WikiMerge.party_page(d["cid"])
	check(str(r1["view"]) == "wiki" and not party.is_empty() and str(r1["args"].get("page_id", "")) == str(party["id"]), "party tab -> the party page: %s" % [r1])
	eq(Views.resolve("people", {"tab": "party", "campaign_id": d["cid"]}), r1, "… the same page again (made only once)")
	eq(Views.resolve("people", {"tab": "party"}), {"view": "wiki", "args": {}}, "party tab without a campaign -> the wiki")
	# the rest
	eq(Views.resolve("people", {}), {"view": "wiki", "args": {}}, "plain people -> the wiki")
	eq(Views.resolve("people", {"tab": "npcs", "campaign_id": d["cid"]}), {"view": "wiki", "args": {"campaign_id": d["cid"]}}, "NPC tab of a campaign -> its wiki")
	eq(Views.resolve("people", {"tab": "enemies", "item_id": "x"}), {"view": "compendium", "args": {"type": "monster", "item_id": "x"}}, "Enemies tab -> compendium monsters")
	eq(Views.resolve("enemies", {}), {"view": "compendium", "args": {"type": "monster"}}, "the retired bestiary view -> compendium monsters")
	for id: String in ["people", "enemies", "notes"]:
		for a: Dictionary in [{}, {"tab": "party"}, {"tab": "npcs"}, {"tab": "enemies"}, {"player_id": "x"}, {"npc_id": "x"}, {"character_id": "x"}]:
			check(not Views.is_route(str(Views.resolve(id, a)["view"])), "resolve(%s, %s) never gives a retired id" % [id, a])


func _t_npc_page(d: Dictionary) -> void:
	var npc := NpcStore.create("Retire Berta", {"world_id": d["wid"]})
	var nid := str(npc["id"])
	var pid := str(npc["page_id"])
	check(not pid.is_empty(), "a new NPC has its page")
	eq(NpcStore.ensure_page(nid), pid, "ensure_page: the existing page")
	eq(Views.resolve("people", {"tab": "npcs", "npc_id": nid}), {"view": "wiki", "args": {"page_id": pid}}, "NPC -> its page")
	Notes.delete_note(pid)
	var again := NpcStore.ensure_page(nid)
	check(not again.is_empty() and again != pid and Notes.has_note(again) and TypeLinks.page_of_npc(nid) == again, "ensure_page: a deleted page is made again (%s)" % again)
	eq(str(Notes.get_note(again).get("title", "")), "Retire Berta", "… with the NPC's name")
	eq(NpcStore.ensure_page("nope"), "", "unknown NPC: no page")
	eq(Views.resolve("people", {"npc_id": "nope"}), {"view": "wiki", "args": {}}, "an unknown NPC -> the wiki")
	d["npc"] = nid


## The wiki itself makes a missing page for {character_id} / {npc_id}.
func _t_wiki_open(d: Dictionary) -> void:
	var bo := Model.character("Bo")
	Campaigns.save_character(bo)
	var camp := Campaigns.get_campaign(d["cid"])
	PeopleUtil.set_membership(camp, str(bo["id"]), true)
	Campaigns.save_campaign(camp)
	var host := Control.new()
	host.size = Vector2(1300, 800)
	add_child(host)
	var wv: Control = (load("res://wiki/wiki_view.gd") as GDScript).new()
	host.add_child(wv)
	wv.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(2)
	wv.call("open", {"character_id": str(bo["id"])})
	await frames(3)
	var page := TypeLinks.page_of_character(str(bo["id"]))
	check(not page.is_empty() and str(wv.get("_page_id")) == page, "wiki {character_id}: the page is made and shown (%s)" % wv.get("_page_id"))
	Notes.delete_note(TypeLinks.page_of_npc(d["npc"]))
	wv.call("open", {"npc_id": d["npc"]})
	await frames(3)
	var npage := TypeLinks.page_of_npc(d["npc"])
	check(not npage.is_empty() and str(wv.get("_page_id")) == npage, "wiki {npc_id}: the page is made and shown (%s)" % wv.get("_page_id"))
	host.queue_free()
	await frames(2)

# ---------------------------------------------------------------- links to the new places

func _t_links(d: Dictionary) -> void:
	var got := _capture()
	(AppLinks.resolve(AppLinks.href("character", d["ada"]))["go"] as Callable).call()
	(AppLinks.resolve(AppLinks.href("npc", d["npc"]))["go"] as Callable).call()
	var orc := EnemyDB.create_custom("Retire Orc")
	var ref := "lib:" + str(orc["id"])
	var er := AppLinks.resolve(AppLinks.href("enemy", ref))
	check(bool(er["exists"]), "enemy link resolves")
	(er["go"] as Callable).call()
	_release(got)
	var calls: Array = got["calls"]
	eq(calls.size(), 3, "three link actions")
	if calls.size() == 3:
		eq(calls[0], ["wiki", {"character_id": d["ada"]}], "character link -> the wiki")
		eq(calls[1], ["wiki", {"npc_id": d["npc"]}], "NPC link -> the wiki")
		eq(calls[2], ["compendium", {"type": "monster", "ref": ref}], "enemy link -> the compendium's monsters")


func _t_gen_button() -> void:
	var enc := GenEncounters.new()
	enc.note_campaign = func() -> String: return ""
	enc.size = Vector2(1100, 700)
	add_child(enc)
	await frames(2)
	var btn: Button = null
	for b: Node in enc.find_children("*", "Button", true, false):
		if (b as Button).text == "Open monsters":
			btn = b
	check(btn != null, "Generators → Encounters: 'Open monsters'")
	var got := _capture()
	if btn != null:
		btn.pressed.emit()
	_release(got)
	eq(got["calls"], [["compendium", {"type": "monster"}]], "… opens the compendium's monsters")
	enc.queue_free()
	await frames(1)

# ---------------------------------------------------------------- the wiki's player field

func _windows() -> Array:
	return get_tree().root.find_children("PlayerWindow", "Window", true, false)


func _t_player_chip(d: Dictionary) -> void:
	var pid_page := TypeLinks.page_of_character(d["ada"])
	var n := Notes.get_note(pid_page)
	eq(str(Wiki.field(n, "dmc_ref_player")), "player/" + str(d["pid"]), "Ada's page names her player")
	var page := WikiPage.new()
	page.size = Vector2(1100, 800)
	add_child(page)
	page.show_page(n, "", d["cid"])
	await frames(2)
	var chip := page.find_child("Player_" + str(d["pid"]).validate_node_name(), true, false) as Button
	check(chip != null and chip.text == "Lena", "GM view: the player is a chip")
	var before := _windows().size()
	if chip != null:
		chip.pressed.emit()
	await frames(2)
	var wins := _windows()
	check(wins.size() == before + 1 and str((wins[-1] as Window).get_meta("player_id", "")) == str(d["pid"]), "the chip opens the player's window")
	for w: Node in wins:
		w.queue_free()
	await frames(2)
	# the players' view only reads
	Wiki.set_known(d["cid"], pid_page, "known")
	page.show_page(Notes.get_note(pid_page), d["cid"], d["cid"])
	await frames(2)
	check(page.find_child("Player_" + str(d["pid"]).validate_node_name(), true, false) == null, "players' view: no player chip")
	page.queue_free()
	await frames(1)


func _t_new_player(d: Dictionary) -> void:
	var ctx := WikiSource.Ctx.new(d["wid"], d["cid"])
	var field := {"key": "player", "label": "Player", "type": "select", "multi": false, "max": 0, "add_option": false, "create": true,
		"sources": [{"kind": "players"}]}
	var sel := WikiSelect.new().setup(ctx, field, [])
	add_child(sel)
	var changed: Array = []
	sel.changed.connect(func(r: Array) -> void: changed.append(r))
	sel.open_picker()
	await frames(1)
	var nb := sel.find_child("NewPlayer", true, false) as Button
	check(nb != null and nb.text == "+ New player …", "a players source offers '+ New player …': %s" % (nb.text if nb != null else "-"))
	var search: LineEdit = null
	for le: Node in sel.find_children("*", "LineEdit", true, false):
		search = le
	if search != null:
		search.text = "Mira"
		search.text_changed.emit("Mira")
	await frames(1)
	nb = sel.find_child("NewPlayer", true, false) as Button
	check(nb != null and nb.text == "+ New player “Mira”", "… with the typed name: %s" % (nb.text if nb != null else "-"))
	var count := Campaigns.list_players().size()
	if nb != null:
		nb.pressed.emit()
	await frames(1)
	eq(Campaigns.list_players().size(), count + 1, "a new player is made")
	var mira: Array = Campaigns.list_players().filter(func(x: Dictionary) -> bool: return str(x["name"]) == "Mira")
	check(mira.size() == 1 and sel.refs == ["player/" + str(mira[0]["id"])] and changed.size() == 1, "… and chosen: %s" % [sel.refs])
	# a field with a wiki source only offers no player
	var other := WikiSelect.new().setup(ctx, {"key": "x", "label": "X", "type": "select", "create": true, "sources": [{"kind": "wiki", "templates": ["npc"]}]}, [])
	add_child(other)
	other.open_picker()
	await frames(1)
	check(other.find_child("NewPlayer", true, false) == null, "no '+ New player' without a players source")
	sel.queue_free()
	other.queue_free()
	await frames(1)
