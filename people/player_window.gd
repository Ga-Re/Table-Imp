class_name PlayerWindow
extends VBoxContainer
## The window of one player. Players are global (one player can play in campaigns of several worlds): the window opens
## from the start screen's players tab and from the party tab of a campaign page.
## Above: the campaigns the player is in (read only – who plays in a campaign is changed in its party tab; a click opens
## that tab). Below: the player form (people/player_panel.gd: name, contact, colour, notes, active, the characters as
## cards, delete). A character card opens the character's wiki page (made when missing) and closes the window.
##   PlayerWindow.open(owner, player_id) -> Window   player_id "" creates a new player first; the window's meta
##   "player_id" names the player it shows (also the new one).

const PlayerPanel := preload("res://people/player_panel.gd")
## Colours of new players: the first one no other player uses yet.
const PALETTE := ["#e0a84a", "#5b9dff", "#46a758", "#e5484d", "#b77bff", "#3fc8c0", "#f2777a", "#f5d04a", "#ff8f3f", "#9aa1b0"]

var _id := ""
var _new := false
var _closing := false
var _camps: HFlowContainer
var _panel: PlayerPanel


## Opens the window of a player; "" creates a new player first. null = the player does not exist (any more).
static func open(owner: Node, player_id: String = "") -> Window:
	var id := player_id
	var made := false
	if id.is_empty():
		id = str(create_player()["id"])
		made = true
	if Campaigns.get_player(id).is_empty():
		App.toast(I18n.t("This player no longer exists."), "warning")
		return null
	var box := PlayerWindow.new()
	box._id = id
	box._new = made
	var win := UI.dialog(owner, I18n.t("Player"), box, Callable(), I18n.t("Close"), 660, 580)
	win.name = "PlayerWindow"
	win.set_meta("player_id", id)
	return win


## A new player with the next free colour (saved at once).
static func create_player(name: String = "") -> Dictionary:
	var p := Model.player(name.strip_edges() if not name.strip_edges().is_empty() else I18n.t("New player"))
	p["color"] = next_color()
	Campaigns.save_player(p)
	return p


static func next_color() -> String:
	var used := {}
	for p: Dictionary in Campaigns.list_players():
		used[str(p.get("color", "")).to_lower()] = true
	for c: String in PALETTE:
		if not used.has(c):
			return c
	return PALETTE[Campaigns.list_players().size() % PALETTE.size()]


## The campaigns a player plays in: the ones that list the player or one of the player's characters.
static func campaigns_of(player_id: String) -> Array:
	var chars: Array = Campaigns.characters_of_player(player_id).map(func(ch: Dictionary) -> String: return str(ch["id"]))
	var out: Array = []
	for c: Dictionary in Campaigns.list_campaigns():
		if (c.get("player_ids", []) as Array).has(player_id) \
				or (c.get("character_ids", []) as Array).any(func(x: Variant) -> bool: return chars.has(str(x))):
			out.append(c)
	return out


## The wiki page of a character; without one it is made (WikiMerge.pc_page) in the world of a campaign the character
## plays in – `campaign_id` first –, else (world-wide) in the world of a campaign of its player, else in the general
## world. "" = no such character.
static func character_page(char_id: String, campaign_id: String = "") -> String:
	var ch := Campaigns.get_character(char_id)
	if ch.is_empty():
		return ""
	var pid := TypeLinks.page_of_character(char_id)
	if not pid.is_empty():
		return pid
	var cid := ""
	if not campaign_id.is_empty() and (Campaigns.get_campaign(campaign_id).get("character_ids", []) as Array).has(char_id):
		cid = campaign_id
	if cid.is_empty():
		for c: Dictionary in Campaigns.list_campaigns():
			if (c.get("character_ids", []) as Array).has(char_id):
				cid = str(c["id"])
				break
	var wid := str(Wiki.world_of(cid).get("id", "")) if not cid.is_empty() else ""
	if wid.is_empty():
		cid = ""
		var pl := str(ch.get("player_id", ""))
		var theirs: Array = campaigns_of(pl) if not pl.is_empty() else []
		for c: Dictionary in theirs:
			wid = str(Wiki.world_of(str(c["id"])).get("id", ""))
			if not wid.is_empty():
				break
	if wid.is_empty():
		wid = str(Wiki.general_world().get("id", ""))
	return str(WikiMerge.pc_page(wid, cid, ch).get("id", ""))


## Opens the wiki page of a character (made when missing). false = no such character.
static func open_character(char_id: String, campaign_id: String = "") -> bool:
	var pid := character_page(char_id, campaign_id)
	if pid.is_empty():
		return false
	App.navigate("wiki", {"page_id": pid})
	return true


func player_id() -> String:
	return _id


func panel() -> Control:
	return _panel


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	custom_minimum_size = UI.sv(600, 480)
	add_theme_constant_override("separation", UI.s(12))
	_camps = UI.flow([], 6)
	_camps.name = "PlayerCampaigns"
	add_child(UI.section(tr("Plays in"), _camps))
	_panel = PlayerPanel.new()
	_panel.character_requested.connect(_open_character)
	add_child(_panel)
	_panel.edit(_id)
	_fill_campaigns()
	Campaigns.changed.connect(_on_changed)
	Library.changed.connect(_on_library)
	Library.loaded.connect(_on_library)
	if _new:
		_focus_name.call_deferred()


func _exit_tree() -> void:
	_closing = true
	if _panel != null:
		_panel.flush()          # edits still waiting for the autosave


## Closes the window (pending edits are saved).
func close() -> void:
	if _closing:
		return
	var w := get_parent() as Window
	if w != null:
		w.queue_free()


func _focus_name() -> void:
	var edits := _panel.find_children("*", "LineEdit", true, false)
	if not edits.is_empty():
		var e := edits[0] as LineEdit
		e.grab_focus()
		e.select_all()


func _fill_campaigns() -> void:
	if not is_instance_valid(_camps):
		return
	UI.clear(_camps)
	var camps := campaigns_of(_id)
	if camps.is_empty():
		_camps.add_child(UI.muted(tr("In no campaign yet. Who plays in a campaign is set in the party tab of the campaign page."), true))
		return
	for c: Dictionary in camps:
		var cid := str(c["id"])
		var world := str(Wiki.world_of(cid).get("name", ""))
		var b := UI.button("%s · %s" % [c.get("name", ""), world] if not world.is_empty() else str(c.get("name", "")), "scroll",
			_open_campaign.bind(cid), "Chip", tr("Open the party tab of this campaign – who plays in it is set there"))
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_camps.add_child(b)


func _open_campaign(cid: String) -> void:
	App.navigate("campaigns", {"campaign_id": cid, "tab": "party"})
	close()


func _open_character(char_id: String) -> void:
	if not open_character(char_id):
		return
	close()


func _on_changed(kind: String, changed_id: String) -> void:
	if _closing or kind == "session" or kind == "scene":
		return
	if Campaigns.get_player(_id).is_empty():
		close()                 # deleted (here or elsewhere)
		return
	_panel.sync(kind, changed_id)
	if kind in ["campaign", "character", "player"]:
		_fill_campaigns()


func _on_library() -> void:
	if not _closing:
		_panel.library_changed()
