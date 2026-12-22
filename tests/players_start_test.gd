extends Node
## Players above worlds and campaigns (wiki merge, task E): the start screen's tab "Players" (one tile per player with
## their campaigns and characters, the search, navigate args), the player window (create, edit, delete, a character card
## opens the character's wiki page) and the party tab of the campaign page (open player, "+ Player", party page).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/players_start_test.gd

var failures := 0
var _nav: Array = []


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
	get_window().size = Vector2i(1400, 900)
	App.navigate_requested.connect(_on_nav)
	await test_empty_party()
	var w := Wiki.create_world("Nordmark")
	var wid := str(w["id"])
	var c := Campaigns.create_campaign("Eisenpfad", wid)
	var cid := str(c["id"])
	var anna := Model.player("Anna")
	Campaigns.save_player(anna)
	var bert := Model.player("Bert")
	bert["active"] = false
	Campaigns.save_player(bert)
	var lia := Model.character("Lia")
	lia["player_id"] = anna["id"]
	Campaigns.save_character(lia)
	c = Campaigns.get_campaign(cid)
	(c["player_ids"] as Array).append(str(anna["id"]))
	(c["character_ids"] as Array).append(str(lia["id"]))
	Campaigns.save_campaign(c)
	test_data(str(anna["id"]), str(bert["id"]), cid)
	await test_tab(str(anna["id"]), str(bert["id"]))
	await test_window(str(anna["id"]), str(bert["id"]), str(lia["id"]), wid, cid)
	await test_party_tab(cid, str(anna["id"]))
	App.navigate_requested.disconnect(_on_nav)
	print("players_start_test: %d failure(s)" % failures)


func _on_nav(view: String, args: Dictionary) -> void:
	_nav.append([view, args])


func _windows() -> Array:
	return get_tree().root.find_children("*", "PlayerWindow", true, false)


func _close_windows() -> void:
	for b: Node in _windows():
		(b as PlayerWindow).close()
	await frames(2)


func _texts(n: Node) -> Array:
	return n.find_children("*", "Label", true, false).map(func(l: Node) -> String: return (l as Label).text)


# ---------------------------------------------------------------- data

func test_data(anna: String, bert: String, cid: String) -> void:
	var ps := StartData.players()
	var ids: Array = ps.map(func(p: Dictionary) -> String: return str(p["id"]))
	check(ids.has(anna) and ids.has(bert), "every player is a tile")
	check(ids.find(anna) < ids.find(bert), "active players before inactive ones")
	var a: Dictionary = ps[ids.find(anna)]
	eq((a["campaigns"] as Array).map(func(x: Dictionary) -> String: return str(x["id"])), [cid], "Anna plays in Eisenpfad")
	eq(str(a["campaign_text"]), "Eisenpfad (Nordmark)", "with the world's name")
	eq(a["characters"], ["Lia"], "her characters")
	eq(str(a["initial"]), "A", "initial")
	check(not bool(ps[ids.find(bert)]["active"]), "Bert is inactive")
	eq(PlayerWindow.campaigns_of(bert).size(), 0, "Bert is in no campaign")

# ---------------------------------------------------------------- start screen

func test_tab(anna: String, bert: String) -> void:
	var view: Control = (load("res://app/views/dashboard_view.gd") as GDScript).new()
	view.size = Vector2(1440, 900)
	add_child(view)
	view.call("open", {"tab": "players"})
	await frames(2)
	eq(str(view.get("_tab")), "p", "navigate {tab: players} shows the players tab")
	var row: StartRow = view.get("_cards_box")
	row.motion = false
	var keys := row.keys()
	check(keys.has("p:" + anna) and keys.has("p:" + bert) and keys.has("new"), "player tiles and New player (%s)" % [keys])
	var card: StartCard = (view.get("_cards") as Array).filter(func(k: Variant) -> bool: return is_instance_valid(k) and (k as StartCard).key == "p:" + anna)[0]
	var texts := _texts(card)
	check(texts.has("Eisenpfad (Nordmark)"), "the tile names the campaign with its world (%s)" % [texts])
	check(texts.has(tr("Plays %s") % "Lia"), "and the characters")
	check(card.find_child("Initial", true, false) != null, "a big initial while there is no portrait")
	check(not str(view.get("_hero_key")).is_empty(), "the title area keeps showing a campaign")
	var tab_texts: Array = (view.get("_tab_row") as Node).get_children().map(func(b: Node) -> String: return (b as Button).text)
	check(tab_texts.has(tr("Players")), "a tab Players (%s)" % [tab_texts])
	# search: names, characters, campaigns
	var search: LineEdit = view.get("_search")
	search.text = "lia"
	view.call("_apply_filter")
	check(row.shown_keys().has("p:" + anna) and not row.shown_keys().has("p:" + bert), "search finds a player by character (%s)" % [row.shown_keys()])
	search.text = "bert"
	view.call("_apply_filter")
	check(row.shown_keys().has("p:" + bert) and not row.shown_keys().has("p:" + anna), "search by name")
	search.text = "zzz-nothing"
	view.call("_apply_filter")
	eq(row.shown_keys(), ["none", "new"], "nothing matches")
	search.text = ""
	view.call("_apply_filter")
	# the tile opens the player window; navigate args open it too
	card.activated.emit()
	await frames(2)
	var wins := _windows()
	check(wins.size() == 1 and (wins[0] as PlayerWindow).player_id() == anna, "a click on the tile opens the player window")
	await _close_windows()
	view.call("open", {"tab": "players", "player_id": bert})
	await frames(2)
	wins = _windows()
	check(wins.size() == 1 and (wins[0] as PlayerWindow).player_id() == bert, "{tab: players, player_id} opens that player's window")
	await _close_windows()
	# New player tile
	var n := Campaigns.list_players().size()
	var win: Window = view.call("new_player")
	await frames(2)
	eq(Campaigns.list_players().size(), n + 1, "New player makes a player")
	var new_id := str(win.get_meta("player_id", ""))
	check(row.keys().has("p:" + new_id), "its tile appears")
	await _close_windows()
	Campaigns.delete_player(new_id)
	view.call("open", {"tab": "campaigns"})
	await frames(2)
	eq(str(view.get("_tab")), "c", "{tab: campaigns} goes back to the campaigns")
	view.queue_free()
	await frames(2)

# ---------------------------------------------------------------- player window

func test_window(anna: String, bert: String, lia: String, wid: String, cid: String) -> void:
	# a new player: made first, its name field is ready, edits are saved when the window closes
	var n := Campaigns.list_players().size()
	var win := PlayerWindow.open(self, "")
	await frames(2)
	eq(Campaigns.list_players().size(), n + 1, "open(owner, \"\") creates a player")
	var pid := str(win.get_meta("player_id", ""))
	eq(str(Campaigns.get_player(pid).get("name", "")), tr("New player"), "named New player")
	var box: PlayerWindow = _windows()[0]
	var edits := box.panel().find_children("*", "LineEdit", true, false)
	var name_e := edits[0] as LineEdit
	check(name_e.has_focus(), "the name field has the focus")
	name_e.text = "Carla"
	name_e.text_changed.emit("Carla")
	box.close()
	await frames(2)
	check(not is_instance_valid(win), "Close closes the window")
	eq(str(Campaigns.get_player(pid).get("name", "")), "Carla", "the edit is saved when the window closes")
	Campaigns.delete_player(pid)
	# Anna: her campaigns (read only), a click opens the campaign's party tab
	win = PlayerWindow.open(self, anna)
	await frames(2)
	box = _windows()[0]
	var camp_btns := box.find_child("PlayerCampaigns", true, false).find_children("*", "Button", true, false)
	check(camp_btns.size() == 1 and (camp_btns[0] as Button).text == "Eisenpfad · Nordmark", "the campaigns she plays in")
	_nav.clear()
	(camp_btns[0] as Button).pressed.emit()
	await frames(2)
	check(not _nav.is_empty() and str(_nav[0][0]) == "campaigns" and str(_nav[0][1].get("tab", "")) == "party", "a campaign opens its party tab (%s)" % [_nav])
	check(not is_instance_valid(win), "and the window closes")
	# a character card opens the character's wiki page (made in the campaign's world) and closes the window
	check(TypeLinks.page_of_character(lia).is_empty(), "Lia has no page yet")
	win = PlayerWindow.open(self, anna)
	await frames(2)
	box = _windows()[0]
	_nav.clear()
	(box.panel() as Object).emit_signal("character_requested", lia)
	await frames(2)
	var page_id := TypeLinks.page_of_character(lia)
	check(not page_id.is_empty(), "the character got a page")
	eq(Wiki.world_id_of(Notes.get_note(page_id)), wid, "in the world of its campaign")
	check(not _nav.is_empty() and str(_nav[0][0]) == "wiki" and str(_nav[0][1].get("page_id", "")) == page_id, "the card opens the page (%s)" % [_nav])
	check(not is_instance_valid(win), "and the window closes")
	eq(PlayerWindow.character_page(lia, cid), page_id, "the next time the same page")
	# a character in no campaign: its page goes to the world its player plays in
	var rok := Model.character("Rok")
	rok["player_id"] = anna
	Campaigns.save_character(rok)
	var rok_page := PlayerWindow.character_page(str(rok["id"]))
	eq(Wiki.world_id_of(Notes.get_note(rok_page)), wid, "a character in no campaign: the world of its player's campaign")
	Campaigns.delete_character(str(rok["id"]))
	# delete with confirmation
	win = PlayerWindow.open(self, bert)
	await frames(2)
	box = _windows()[0]
	box.panel().call("_delete")
	await frames(1)
	var confirms := win.find_children("*", "ConfirmationDialog", true, false)
	check(confirms.size() == 1, "deleting asks first")
	check(not Campaigns.get_player(bert).is_empty(), "nothing deleted before the answer")
	if not confirms.is_empty():
		(confirms[0] as ConfirmationDialog).confirmed.emit()
	await frames(2)
	check(Campaigns.get_player(bert).is_empty(), "the player is deleted")
	check(not is_instance_valid(win), "the window closes with it")
	check(PlayerWindow.open(self, "missing-id") == null, "an unknown player opens no window")

# ---------------------------------------------------------------- campaign page, party tab

func _party_view(cid: String) -> CampaignView:
	var view: CampaignView = (load("res://campaign/campaign_view.gd") as GDScript).new()
	view.size = Vector2(1400, 900)
	add_child(view)
	await frames(2)
	view.open({"campaign_id": cid, "tab": "party"})
	await frames(3)
	return view


func test_empty_party() -> void:
	if not Campaigns.list_players().is_empty() or not Campaigns.list_characters().is_empty():
		return                  # run with other tests: the workspace has a group already
	var c := Campaigns.create_campaign("Leer")
	var cid := str(c["id"])
	var view := await _party_view(cid)
	var b := view.detail_panel().find_child("NewPlayer", true, false) as Button
	check(b != null, "empty party: Set up your group")
	if b != null:
		b.pressed.emit()
		await frames(2)
		var wins := _windows()
		check(wins.size() == 1, "it opens the player window on a new player")
		var pid := (wins[0] as PlayerWindow).player_id() if not wins.is_empty() else ""
		check((Campaigns.get_campaign(cid)["player_ids"] as Array).has(pid), "who joins the campaign")
		await _close_windows()
		Campaigns.delete_player(pid)
	view.queue_free()
	Campaigns.delete_campaign(cid)
	await frames(2)


func test_party_tab(cid: String, anna: String) -> void:
	var view := await _party_view(cid)
	var panel := view.detail_panel()
	var opens := panel.find_children("OpenPlayer", "Button", true, false)
	eq(opens.size(), Campaigns.list_players().size(), "an open button next to every player")
	(opens[0] as Button).pressed.emit()
	await frames(2)
	var wins := _windows()
	check(wins.size() == 1 and (wins[0] as PlayerWindow).player_id() == str(Campaigns.list_players()[0]["id"]), "it opens that player's window")
	await _close_windows()
	# + Player: a new player who joins this campaign
	var n := Campaigns.list_players().size()
	(panel.find_child("NewPlayer", true, false) as Button).pressed.emit()
	await frames(2)
	eq(Campaigns.list_players().size(), n + 1, "+ Player makes a player")
	wins = _windows()
	var pid := (wins[0] as PlayerWindow).player_id() if not wins.is_empty() else ""
	check((Campaigns.get_campaign(cid)["player_ids"] as Array).has(pid), "who plays in this campaign")
	await _close_windows()
	await frames(3)
	# Manage players → start screen, players tab
	_nav.clear()
	(panel.find_child("ManagePlayers", true, false) as Button).pressed.emit()
	check(not _nav.is_empty() and str(_nav[0][0]) == "dashboard" and str(_nav[0][1].get("tab", "")) == "players", "Manage players → start screen, players tab (%s)" % [_nav])
	# Party page in the wiki: made when missing
	check(WikiMerge.party_page(cid).is_empty(), "no party page yet")
	_nav.clear()
	(panel.find_child("PartyPage", true, false) as Button).pressed.emit()
	var party := WikiMerge.party_page(cid)
	check(not party.is_empty(), "the party page is made")
	check(not _nav.is_empty() and str(_nav[0][0]) == "wiki" and str(_nav[0][1].get("page_id", "")) == str(party.get("id", "")), "and opened in the wiki (%s)" % [_nav])
	_nav.clear()
	(view.detail_panel().find_child("PartyPage", true, false) as Button).pressed.emit()
	eq(str(WikiMerge.party_page(cid).get("id", "")), str(party.get("id", "")), "the second time the same page")
	# Open character → the character's wiki page
	var opens_c := view.detail_panel().find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.tooltip_text == tr("Open character"))
	check(opens_c.size() == 1, "Open character next to Lia (%d)" % opens_c.size())
	if not opens_c.is_empty():
		_nav.clear()
		(opens_c[0] as Button).pressed.emit()
		var lia := str(Campaigns.characters_of_player(anna)[0]["id"])
		check(not _nav.is_empty() and str(_nav[0][0]) == "wiki" and str(_nav[0][1].get("page_id", "")) == TypeLinks.page_of_character(lia), "Open character → the wiki page (%s)" % [_nav])
	check(not FileAccess.get_file_as_string("res://campaign/campaign_detail.gd").contains("navigate(\"people\""), "the campaign page no longer goes to the people view")
	view.queue_free()
	await frames(2)
