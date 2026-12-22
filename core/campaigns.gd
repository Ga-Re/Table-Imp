extends Node
## Autoload `Campaigns`: persistence + cache for campaigns, sessions, scenes, players, characters.
##
## Files (inside the workspace):
##   campaigns/<cid>/campaign.json
##   campaigns/<cid>/sessions/<sid>/session.json
##   campaigns/<cid>/sessions/<sid>/scenes/<scid>/scene.json   (+ fog.png, state.json written by Play)
##   people/players.json                 [player, ...]
##   people/characters/<id>.json
##
## Documents are Dictionaries created by Model.*; mutate them and call save_*().
## save_*() return true when the file is on disk. false: it is not saved yet – Store tells the user and tries again by itself;
## do not show a success message.
## Returned dictionaries are the cached instances (shared) — duplicate(true) before speculative edits.

## kind: "campaign" | "session" | "scene" | "player" | "character"; id may be "" for bulk changes.
signal changed(kind: String, id: String)

var _campaigns: Dictionary = {}          # id -> doc
var _sessions: Dictionary = {}           # campaign_id -> {id -> doc}
var _scenes: Dictionary = {}             # session_id -> {id -> doc}
var _players: Dictionary = {}            # id -> doc
var _characters: Dictionary = {}         # id -> doc


func _ready() -> void:
	App.workspace_changed.connect(reload)
	reload()


var _players_broken := false


func reload() -> void:
	_campaigns.clear(); _sessions.clear(); _scenes.clear(); _players.clear(); _characters.clear()
	for cid in Store.list_dirs(App.ws("campaigns")):
		var c: Variant = Store.read_json(App.ws("campaigns", cid, "campaign.json"))
		if c is Dictionary:
			Model.fill(c, Model.campaign())
			c["id"] = cid
			_campaigns[cid] = c
	var pl: Variant = Store.read_json_guarded(App.ws("people", "players.json"), [])
	_players_broken = Store.read_failed(App.ws("people", "players.json"))
	if _players_broken:
		_offer_restore_players()
	else:
		App.clear_notice("broken:players")
	if pl is Array:
		for p in pl:
			if p is Dictionary and p.has("id"):
				_players[p["id"]] = Model.fill(p, Model.player())
	for f in Store.list_files(App.ws("people", "characters"), "json"):
		var ch: Variant = Store.read_json(App.ws("people", "characters", f))
		if ch is Dictionary and ch.has("id"):
			_characters[ch["id"]] = Model.fill(ch, Model.character())
	changed.emit("campaign", "")
	changed.emit("player", "")
	changed.emit("character", "")

# ================================================================ paths

func campaign_dir(campaign_id: String) -> String:
	return App.ws("campaigns", campaign_id)


func session_dir(campaign_id: String, session_id: String) -> String:
	return App.ws("campaigns", campaign_id, "sessions", session_id)


## Folder of a scene doc (holds scene.json, fog.png, state.json, local handout files).
func scene_dir(scene: Dictionary) -> String:
	return session_dir(scene["campaign_id"], scene["session_id"]).path_join("scenes").path_join(scene["id"])

# ================================================================ campaigns

func list_campaigns() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in _campaigns.values():
		out.append(c)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


func get_campaign(id: String) -> Dictionary:
	return _campaigns.get(id, {})


## world_id: the world it plays in ("" or unknown = a new world named after the campaign, Wiki.world_of).
func create_campaign(name: String, world_id: String = "") -> Dictionary:
	var c := Model.campaign(name)
	if not Wiki.get_world(world_id).is_empty():
		c["world_id"] = world_id
	_campaigns[c["id"]] = c
	save_campaign(c)
	if str(c.get("world_id", "")).is_empty():
		Wiki.world_of(str(c["id"]))
	return c


func save_campaign(c: Dictionary) -> bool:
	c["updated"] = Store.now_iso()
	_campaigns[c["id"]] = c
	var ok := Store.write_json(App.ws("campaigns", c["id"], "campaign.json"), c)
	changed.emit("campaign", c["id"])
	return ok


func delete_campaign(id: String) -> void:
	if not _campaigns.has(id):
		return
	for s in list_sessions(id):
		_scenes.erase(s["id"])
	_sessions.erase(id)
	_campaigns.erase(id)
	Store.trash(campaign_dir(id))
	changed.emit("campaign", id)

# ================================================================ sessions

func _load_sessions(campaign_id: String) -> Dictionary:
	if _sessions.has(campaign_id):
		return _sessions[campaign_id]
	var map := {}
	var base := App.ws("campaigns", campaign_id, "sessions")
	for sid in Store.list_dirs(base):
		var s: Variant = Store.read_json(base.path_join(sid).path_join("session.json"))
		if s is Dictionary:
			Model.fill(s, Model.session(campaign_id))
			s["id"] = sid
			s["campaign_id"] = campaign_id
			map[sid] = s
	_sessions[campaign_id] = map
	return map


## Sorted by session number.
func list_sessions(campaign_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not _campaigns.has(campaign_id):
		return out
	for s in _load_sessions(campaign_id).values():
		out.append(s)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Store.i(a["number"]) < Store.i(b["number"]))
	return out


func get_session(campaign_id: String, session_id: String) -> Dictionary:
	if not _campaigns.has(campaign_id):
		return {}
	return _load_sessions(campaign_id).get(session_id, {})


func create_session(campaign_id: String, title: String = "") -> Dictionary:
	var number := 1
	for s in list_sessions(campaign_id):
		number = maxi(number, Store.i(s["number"]) + 1)
	var s := Model.session(campaign_id, number, title)
	save_session(s)
	return s


func save_session(s: Dictionary) -> bool:
	s["updated"] = Store.now_iso()
	_load_sessions(s["campaign_id"])[s["id"]] = s
	var ok := Store.write_json(session_dir(s["campaign_id"], s["id"]).path_join("session.json"), s)
	changed.emit("session", s["id"])
	return ok


func delete_session(campaign_id: String, session_id: String) -> void:
	_load_sessions(campaign_id).erase(session_id)
	_scenes.erase(session_id)
	Store.trash(session_dir(campaign_id, session_id))
	changed.emit("session", session_id)

# ================================================================ scenes

func _load_scenes(campaign_id: String, session_id: String) -> Dictionary:
	if _scenes.has(session_id):
		return _scenes[session_id]
	var map := {}
	var base := session_dir(campaign_id, session_id).path_join("scenes")
	for scid in Store.list_dirs(base):
		var sc: Variant = Store.read_json(base.path_join(scid).path_join("scene.json"))
		if sc is Dictionary:
			Model.fill(sc, Model.scene(campaign_id, session_id))
			sc["id"] = scid
			sc["campaign_id"] = campaign_id
			sc["session_id"] = session_id
			map[scid] = sc
	_scenes[session_id] = map
	return map


## Sorted by `order`.
func list_scenes(campaign_id: String, session_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if get_session(campaign_id, session_id).is_empty():
		return out
	for sc in _load_scenes(campaign_id, session_id).values():
		out.append(sc)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Store.i(a["order"]) < Store.i(b["order"]))
	return out


func get_scene(campaign_id: String, session_id: String, scene_id: String) -> Dictionary:
	if get_session(campaign_id, session_id).is_empty():
		return {}
	return _load_scenes(campaign_id, session_id).get(scene_id, {})


## Find a scene by id anywhere (loads sessions lazily). {} if unknown.
func find_scene(scene_id: String) -> Dictionary:
	for cid in _campaigns:
		for s in list_sessions(cid):
			var sc: Dictionary = _load_scenes(cid, s["id"]).get(scene_id, {})
			if not sc.is_empty():
				return sc
	return {}


func create_scene(campaign_id: String, session_id: String, title: String = I18n.t("New scene")) -> Dictionary:
	var order := 0
	for sc in list_scenes(campaign_id, session_id):
		order = maxi(order, Store.i(sc["order"]) + 1)
	var sc := Model.scene(campaign_id, session_id, title, order)
	save_scene(sc)
	return sc


func save_scene(sc: Dictionary) -> bool:
	sc["updated"] = Store.now_iso()
	_load_scenes(sc["campaign_id"], sc["session_id"])[sc["id"]] = sc
	var ok := Store.write_json(scene_dir(sc).path_join("scene.json"), sc)
	changed.emit("scene", sc["id"])
	return ok


func delete_scene(sc: Dictionary) -> void:
	_load_scenes(sc["campaign_id"], sc["session_id"]).erase(sc["id"])
	Store.trash(scene_dir(sc))
	changed.emit("scene", sc["id"])


## Move a scene to another session (same campaign) keeping its folder contents. false (with a message): the folder could not
## be moved, the scene stays where it is.
func move_scene(sc: Dictionary, new_session_id: String) -> bool:
	if sc["session_id"] == new_session_id:
		return true
	var old_dir := scene_dir(sc)
	var order := 0
	for other in list_scenes(sc["campaign_id"], new_session_id):
		order = maxi(order, Store.i(other["order"]) + 1)
	var new_dir := session_dir(sc["campaign_id"], new_session_id).path_join("scenes").path_join(sc["id"])
	Store.ensure_dir(new_dir.get_base_dir())
	if DirAccess.rename_absolute(old_dir, new_dir) != OK:
		App.toast(I18n.t("The scene could not be moved."), "error")
		return false
	Store.move_pending(old_dir, new_dir)
	_load_scenes(sc["campaign_id"], sc["session_id"]).erase(sc["id"])
	sc["session_id"] = new_session_id
	sc["order"] = order
	save_scene(sc)
	return true

# ================================================================ players

func list_players() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p in _players.values():
		out.append(p)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


func get_player(id: String) -> Dictionary:
	return _players.get(id, {})


func save_player(p: Dictionary) -> bool:
	_players[p["id"]] = p
	var ok := _write_players()
	changed.emit("player", p["id"])
	return ok


func delete_player(id: String) -> void:
	if _players_broken:
		_toast_read_only()              # its characters would lose their player while the list cannot be saved
		return
	_players.erase(id)
	_write_players()
	for ch in _characters.values():
		if ch["player_id"] == id:
			ch["player_id"] = ""
			save_character(ch)
	changed.emit("player", id)


func _write_players() -> bool:
	if _players_broken:
		_toast_read_only()              # the file could not be read: nothing is written until the user decides
		return false
	return Store.write_json_guarded(App.ws("people", "players.json"), _players.values())


## The player list could not be read (e.g. cut off by a cloud sync).
func players_broken() -> bool:
	return _players_broken


func _toast_read_only() -> void:
	App.toast(I18n.t("The player list is read-only until you decide – see the notice at the top."), "warning")


## The user decides: restore the last good version, or – without one – go on and save the list again (the damaged file
## stays as its .corrupt copy).
func _offer_restore_players() -> void:
	var path := App.ws("people", "players.json")
	if not Store.has_backup(path):
		_offer_continue_players("No earlier version was found.")
		return
	App.notice("broken:players", func() -> String: return I18n.t("The player list could not be read; it is not saved until you decide."), func() -> String: return I18n.t("Restore backup"), func() -> void:
		var err := Store.restore_backup(path)
		if err.is_empty():
			reload()
		else:
			_offer_continue_players(err))


## why: an English source text (translated when shown, so the notice follows the app language).
func _offer_continue_players(why: String) -> void:
	var kept := Store.corrupt_backup(App.ws("people", "players.json")).get_file()
	var text := func() -> String:
		if kept.is_empty():                 # it cannot be opened: Store moves it aside before the list is saved again
			return I18n.t(why) + " " + I18n.t("The old file is kept. “Continue without it” saves the player list again from now on.")
		return I18n.t(why) + " " + I18n.t("The damaged file is kept as “%s”. “Continue without it” saves the player list again from now on.") % kept
	App.notice("broken:players", text, func() -> String: return I18n.t("Continue without it"), func() -> void:
		_players_broken = false
		App.clear_notice("broken:players")
		_write_players()
		changed.emit("player", ""))

# ================================================================ characters

func list_characters() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in _characters.values():
		out.append(c)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


func get_character(id: String) -> Dictionary:
	return _characters.get(id, {})


func characters_of_player(player_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in list_characters():
		if c["player_id"] == player_id:
			out.append(c)
	return out


## Characters attached to a campaign (campaign.character_ids), skipping dangling ids.
func characters_of_campaign(campaign_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in get_campaign(campaign_id).get("character_ids", []):
		if _characters.has(id):
			out.append(_characters[id])
	return out


func save_character(c: Dictionary) -> bool:
	c["updated"] = Store.now_iso()
	_characters[c["id"]] = c
	var ok := Store.write_json(App.ws("people", "characters", c["id"] + ".json"), c)
	changed.emit("character", c["id"])
	return ok


func delete_character(id: String) -> void:
	_characters.erase(id)
	Store.trash(App.ws("people", "characters", id + ".json"))
	for c in _campaigns.values():
		if (c["character_ids"] as Array).has(id):
			(c["character_ids"] as Array).erase(id)
			save_campaign(c)
	changed.emit("character", id)
