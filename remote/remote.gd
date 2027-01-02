extends Node
## Autoload `Remote`: tablet remote for the GM (F4) and player phones (F7) over the local network.
## A small web app (remote/web/, no external resources) is served by RemoteServer from inside Table Imp;
## devices pair by scanning a QR code (RemoteQr) that carries a random token (RemoteAuth, kept in the
## keychain store). OFF by default; while off nothing listens and nothing is polled.
##
## Roles: "gm" (full control: initiative, fog, TV view, sound, scenes / levels / handouts, dice, session
## log) · "party" (party link: picks a character) · "player" (link of one character). Player devices only get
## RemoteApi.player_state() (what the TV shows + their own character). Live updates go over one WebSocket per
## device; state snapshots are pushed debounced and only when they changed.
##
## Settings: remote_enabled (start with the app), remote_port (default 8787), remote_allow_hp (players may
## track their own HP), remote_allow_dice (players may show rolls on the TV), remote_phones_without_tv (phones get
## what the TV would show even while the player display is closed; remotegap, default off).
## Character sheets (design 6.2): the state carries only the sheet's revision; phones fetch the sheet snapshot with
## "sheet.get". Ticking slots / resources / hit dice / inspiration is a per-campaign table setting (CampaignRules
## "phone_sheet", Q2, default off), not a device setting; a change of the setting "sheet_view_remote" pushes fresh states.
##
## remotegap (wave 8): a page load opens at most TWO connections — the page itself (index.html with CSS, JS and
## icon inlined, CSP with sha256 hashes; HTTP keep-alive) and the WebSocket, which carries everything else: boot
## data (role, strings, icons, first state) in "hello", strings after a language switch, and images ("media"
## requests answered with binary frames). The old /app.js, /app.css, /icon.svg, /api/boot and /api/media routes stay
## for older pages. A LAN start waits (asynchronously, ≤ NAME_WAIT_S) for this computer's .local name before it
## listens, so the very first request through <name>.local already passes the Host check.

signal status_changed
signal clients_changed

const DEFAULT_PORT := 8787
const SET_ENABLED := "remote_enabled"
const SET_PORT := "remote_port"
const SET_ALLOW_HP := "remote_allow_hp"
const SET_ALLOW_DICE := "remote_allow_dice"
const SET_WITHOUT_TV := RemoteApi.SET_WITHOUT_TV
const WEB_DIR := "res://remote/web/"
const WEB_FILES := ["index.html", "app.js", "app.css", "icon.svg"]
const PUSH_DELAY := 0.12
const FOG_DELAY := 1.2
const NAME_WAIT_S := 1.5            # a LAN start waits at most this long for the .local name
const MEDIA_PENDING_MAX := 6        # image requests per WebSocket worked on at once …
const MEDIA_QUEUE_MAX := 64         # … and waiting behind them (remotegap-fix; more = flood → status 429)

var server: RemoteServer
var auth := RemoteAuth.new()
var media: RemoteMedia
var last_error := ""
var map_rev := 1
var fog_rev := 1

var _push_timer: Timer
var _fog_timer: Timer
var _static: Dictionary = {}     # file -> bytes
var _wired := false
var _view_wired: MapView
var _local_name := ""            # Bonjour name of this computer ("name" of name.local), lower case; "" = unknown
var _name_task := -1
var _name_known := false         # a lookup finished in this session (its answer may be "")
var _pending: Dictionary = {}    # remotegap: LAN start waiting for the .local name {addr, port}
var _pending_timer: Timer
var _page: Dictionary = {}       # bundled page {bytes, script, style} (sha256 sources of the CSP)
## Tests only: treat a loopback start like a LAN start (wait for the .local name before listening).
var wait_name_on_loopback := false
## Tests only: command used instead of scutil / hostname ([path, args]) — e.g. a slow one for the timeout path.
var name_command_override: Array = []
## The .local name was known when listening began (tests / diagnostics).
var name_known_at_listen := false
## Tests / diagnostics: when true, every HTTP request ("GET /path") and WebSocket message type is appended here.
var log_requests := false
var request_log: Array = []


func _ready() -> void:
	server = RemoteServer.new()
	server.name = "Server"
	server.handler = self
	add_child(server)
	server.clients_changed.connect(func() -> void: clients_changed.emit())
	media = RemoteMedia.new()
	media.name = "Media"
	add_child(media)
	_push_timer = Timer.new()
	_push_timer.one_shot = true
	_push_timer.wait_time = PUSH_DELAY
	_push_timer.timeout.connect(_push)
	add_child(_push_timer)
	_fog_timer = Timer.new()
	_fog_timer.one_shot = true
	_fog_timer.wait_time = FOG_DELAY
	_fog_timer.timeout.connect(_bump_fog)
	add_child(_fog_timer)
	_pending_timer = Timer.new()
	_pending_timer.one_shot = true
	_pending_timer.timeout.connect(_listen_pending)
	add_child(_pending_timer)
	App.language_changed.connect(_on_language_changed)
	App.setting_changed.connect(_on_setting_changed)
	# remotegap-fix: death saves end when the character has HP again — also when the GM heals on the desktop (signals
	# only, no polling: idle stays idle)
	Campaigns.changed.connect(_on_campaigns_changed)
	Play.initiative_changed.connect(_on_initiative_hp)
	if bool(App.get_setting(SET_ENABLED, false)) and not App.is_headless() and App.configured:
		start.call_deferred()


func _exit_tree() -> void:
	if server != null:
		server.stop()
	if _name_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_name_task)
		_name_task = -1

# ================================================================ lifecycle

## Start listening on the local network address (address "" = LAN address of this Mac; tests pass
## "127.0.0.1"). port -1 = setting remote_port. Returns false (last_error set) on failure.
## remotegap: a LAN start whose .local name is not known yet returns true at once and listens as soon as the name
## lookup answered (usually a few ms) or after NAME_WAIT_S — is_starting() meanwhile, status_changed when it listens
## (or last_error + a warning toast when the port is taken).
func start(address: String = "", port: int = -1) -> bool:
	last_error = ""
	_cancel_pending()
	var addr := address if not address.is_empty() else lan_address()
	if addr.is_empty():
		last_error = I18n.t("No local network found. Connect this computer to the same Wi-Fi as the tablet / phones.")
		status_changed.emit()
		return false
	var p := port if port >= 0 else get_port()
	auth.load_tokens()
	var loopback := addr.begins_with("127.")
	if not _name_known and name_lookup_supported() and (not loopback or wait_name_on_loopback):
		if server.is_listening():
			server.stop()
		_pending = {"addr": addr, "port": p}
		_lookup_local_name()
		_pending_timer.start(NAME_WAIT_S)
		status_changed.emit()
		return true
	_lookup_local_name()   # refresh in the background (renamed computer); loopback never serves .local requests
	return _listen(addr, p)


func _listen(addr: String, p: int) -> bool:
	var err := server.start(addr, p)
	if err != OK:
		last_error = I18n.t("Port %d is not available (in use by another program?). Choose another port.") % p
		status_changed.emit()
		return false
	name_known_at_listen = _name_known
	_wire()
	map_rev += 1
	fog_rev += 1
	status_changed.emit()
	return true


## The name lookup answered or NAME_WAIT_S passed: listen now.
func _listen_pending() -> void:
	if _pending.is_empty():
		return
	var addr := str(_pending["addr"])
	var p := int(_pending["port"])
	_pending = {}
	_pending_timer.stop()
	if not _listen(addr, p) and not App.is_headless():
		App.toast(last_error, "warning")


func _cancel_pending() -> void:
	_pending = {}
	if _pending_timer != null:
		_pending_timer.stop()


## Waiting for the .local name before listening (a LAN start; at most NAME_WAIT_S).
func is_starting() -> bool:
	return not _pending.is_empty()


func stop() -> void:
	_cancel_pending()
	server.stop()
	media.clear()
	_unwire()
	status_changed.emit()


func is_running() -> bool:
	return server != null and server.is_listening()


## remotegap: phones get what the TV would show even while the player display is closed (blackout still hides it).
func phones_without_tv() -> bool:
	return RemoteApi.without_tv()


func set_phones_without_tv(on: bool) -> void:
	App.set_setting(SET_WITHOUT_TV, on)
	mark_dirty()
	status_changed.emit()


## Switch on / off and remember it (Settings: start with the app).
func set_enabled(on: bool) -> bool:
	App.set_setting(SET_ENABLED, on)
	if on:
		return start()
	stop()
	return true


func is_enabled() -> bool:
	return bool(App.get_setting(SET_ENABLED, false))


func get_port() -> int:
	return clampi(Store.i(App.get_setting(SET_PORT, DEFAULT_PORT), DEFAULT_PORT), 1024, 65535)


func set_port(p: int) -> void:
	App.set_setting(SET_PORT, clampi(p, 1024, 65535))
	if is_running():
		stop()
		start()


func allow() -> Dictionary:
	return {"hp": bool(App.get_setting(SET_ALLOW_HP, false)), "dice": bool(App.get_setting(SET_ALLOW_DICE, true))}


func set_allow(key: String, on: bool) -> void:
	if key == "hp":
		App.set_setting(SET_ALLOW_HP, on)
	elif key == "dice":
		App.set_setting(SET_ALLOW_DICE, on)
	mark_dirty()
	status_changed.emit()


## Private IPv4 address of this computer in the local network ("" if none). Prefers en0 (Wi-Fi / Ethernet).
static func lan_address() -> String:
	var best := ""
	var best_rank := 99
	for iface: Dictionary in IP.get_local_interfaces():
		var name := str(iface.get("name", ""))
		for a: String in iface.get("addresses", []):
			if not is_private_ipv4(a):
				continue
			var rank := 0 if name == "en0" else (1 if name.begins_with("en") else 2)
			if OS.get_name() == "Windows":
				rank = windows_rank(str(iface.get("friendly", "")), a)
			if a.begins_with("169.254."):
				rank += 10
			if rank < best_rank:
				best_rank = rank
				best = a
	return best


## Windows: network cards by the name they have in its settings. Virtual ones (other systems in a window, VPN) come last:
## no phone reaches this computer through them.
static func windows_rank(friendly: String, a: String) -> int:
	var n := friendly.to_lower()
	for v: String in ["vethernet", "virtual", "vmware", "wsl", "hyper-v", "docker", "bluetooth", "loopback", "tap", "vpn", "tailscale", "zerotier", "hamachi", "wireguard", "nord"]:
		if n.contains(v):
			return 6
	if a.begins_with("192.168.56."):              # VirtualBox, its card is called "Ethernet 2"
		return 6
	return 0 if n.begins_with("wi-fi") or n.begins_with("wlan") or n.begins_with("wifi") else 1 if n.begins_with("ethernet") else 2


static func is_private_ipv4(a: String) -> bool:
	if not a.is_valid_ip_address() or a.contains(":"):
		return false
	var p := a.split(".")
	var x := p[0].to_int()
	var y := p[1].to_int()
	return x == 10 or (x == 172 and y >= 16 and y <= 31) or (x == 192 and y == 168) or (x == 169 and y == 254)


func base_url() -> String:
	return "http://%s:%d/" % [server.bind_address, server.port] if is_running() else ""


## Links carry the token in the fragment (#k=…): browsers never send it in requests or Referer headers.
func gm_link() -> String:
	auth.load_tokens()
	return base_url() + "#k=" + auth.gm if is_running() else ""


func party_link() -> String:
	auth.load_tokens()
	return base_url() + "#k=" + auth.party if is_running() else ""


func character_link(character_id: String) -> String:
	return base_url() + "#k=" + auth.character_token(character_id) if is_running() else ""


## New GM token; paired GM remotes are disconnected and must scan the new QR code.
func revoke_gm() -> void:
	auth.revoke_gm()
	for c in server.connections():
		if c.role == "gm":
			server.send_text(c.id, JSON.stringify({"type": "revoked"}))
			server.kick(c.id, 4003)
	status_changed.emit()


## New party and character tokens; every player device is disconnected.
func revoke_players() -> void:
	auth.revoke_players()
	for c in server.connections():
		if c.role == "party" or c.role == "player":
			server.send_text(c.id, JSON.stringify({"type": "revoked"}))
			server.kick(c.id, 4003)
	status_changed.emit()


## Connected, paired devices: [{id, role, character, device, address}]
func clients() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in server.connections():
		if c.mode != "ws" or c.role.is_empty() or c.closed:
			continue
		var ch: Dictionary = Campaigns.get_character(c.character_id) if not c.character_id.is_empty() else {}
		out.append({"id": c.id, "role": c.role, "character": str(ch.get("name", "")), "device": c.device, "address": c.address})
	return out


## Is a phone connected that shows this character?
func has_phone(character_id: String) -> bool:
	return server.connections().any(func(c: RemoteServer.Conn) -> bool:
		return c.mode == "ws" and not c.role.is_empty() and not c.closed and c.character_id == character_id)


func kick(conn_id: int) -> void:
	server.kick(conn_id, 4002)

# ================================================================ death saves (remotegap-fix)

func _on_campaigns_changed(kind: String, id: String) -> void:
	if kind == "character" and Campaigns.get_character(id).has(RemoteApi.DEATH_KEY):
		RemoteApi.clear_death_saves.call_deferred(id)


func _on_initiative_hp() -> void:
	for c in Play.initiative.combatants:
		var chid := str(c.get("character_id", ""))
		if not chid.is_empty() and Store.i(c.get("hp", 0)) > 0 and Campaigns.get_character(chid).has(RemoteApi.DEATH_KEY):
			RemoteApi.clear_death_saves.call_deferred(chid)

# ================================================================ change tracking

func _wire() -> void:
	if _wired:
		return
	_wired = true
	for s: Signal in [Play.state_changed, Play.initiative_changed, Play.tv_changed, Play.tv_view_changed, Play.tokens_changed,
			Play.handout_shown, Play.handout_cleared, Play.item_state_changed, Play.audio.changed, Play.audio.layers_changed,
			Play.audio.pads_changed, Play.audio.map_sounds_changed, Campaigns.changed, SessionLog.log_changed,
			Play.presentation.changed,          # another scene presented, or only opened by the GM
			Play.calibration_screen_changed]:   # remotegap-fix: the calibration screen covers the TV
		if not s.is_connected(_on_any):
			s.connect(_on_any)
	for s: Signal in [Atlas.bus().changed, Atlas.bus().walking, Wiki.bus().changed]:      # released world maps, "What we know"
		if not s.is_connected(_on_any):
			s.connect(_on_any)
	Play.scene_changed.connect(_on_scene_changed)
	Play.fog_edited.connect(_on_fog_edit)
	Play.item_state_changed.connect(_on_item_state)
	if not Play.map_picture_changed.is_connected(_on_map_picture):   # fitplay (wave 11): alignment / grid switches
		Play.map_picture_changed.connect(_on_map_picture)
	_wire_view()


func _unwire() -> void:
	if not _wired:
		return
	_wired = false
	for s: Signal in [Play.state_changed, Play.initiative_changed, Play.tv_changed, Play.tv_view_changed, Play.tokens_changed,
			Play.handout_shown, Play.handout_cleared, Play.item_state_changed, Play.audio.changed, Play.audio.layers_changed,
			Play.audio.pads_changed, Play.audio.map_sounds_changed, Campaigns.changed, SessionLog.log_changed,
			Play.presentation.changed,          # another scene presented, or only opened by the GM
			Play.calibration_screen_changed]:   # remotegap-fix: the calibration screen covers the TV
		if s.is_connected(_on_any):
			s.disconnect(_on_any)
	for s: Signal in [Atlas.bus().changed, Atlas.bus().walking, Wiki.bus().changed]:
		if s.is_connected(_on_any):
			s.disconnect(_on_any)
	if Play.scene_changed.is_connected(_on_scene_changed):
		Play.scene_changed.disconnect(_on_scene_changed)
	if Play.map_picture_changed.is_connected(_on_map_picture):   # fitplay (wave 11)
		Play.map_picture_changed.disconnect(_on_map_picture)
	if Play.fog_edited.is_connected(_on_fog_edit):
		Play.fog_edited.disconnect(_on_fog_edit)
	if Play.item_state_changed.is_connected(_on_item_state):
		Play.item_state_changed.disconnect(_on_item_state)
	if _view_wired != null and is_instance_valid(_view_wired):
		if _view_wired.vision_changed.is_connected(_on_fog_edit):
			_view_wired.vision_changed.disconnect(_on_fog_edit)
		if _view_wired.level_changed.is_connected(_on_level_changed):
			_view_wired.level_changed.disconnect(_on_level_changed)
	_view_wired = null


func _wire_view() -> void:
	var v := Play.get_view() if Play.view != null else null
	if v == null or v == _view_wired:
		return
	_view_wired = v
	v.vision_changed.connect(_on_fog_edit)
	v.level_changed.connect(_on_level_changed)


func _on_any(_a: Variant = null, _b: Variant = null) -> void:
	mark_dirty()


func _on_scene_changed() -> void:
	_wire_view()
	map_rev += 1
	fog_rev += 1
	mark_dirty()


func _on_level_changed(_id: String) -> void:
	map_rev += 1
	fog_rev += 1
	mark_dirty()


## fitplay (wave 11): an alignment was committed / undone or the scene's grid switches changed — the phones' map
## preview is rendered again (a new map_rev).
func _on_map_picture() -> void:
	map_rev += 1
	mark_dirty()


func _on_item_state(kind: String, _id: String) -> void:
	if kind == "region":
		_on_fog_edit()


func _on_fog_edit() -> void:
	if _fog_timer.is_stopped():
		_fog_timer.start(FOG_DELAY)


func _bump_fog() -> void:
	fog_rev += 1
	mark_dirty()


## Something the devices show may have changed: push fresh snapshots soon (debounced).
func mark_dirty() -> void:
	if not is_running() or _push_timer == null:
		return
	if _push_timer.is_stopped():
		_push_timer.start(PUSH_DELAY)


func _on_language_changed() -> void:
	if is_running():
		# remotegap: the new texts travel with the push (no extra HTTP request per device)
		server.broadcast(JSON.stringify({"type": "strings", "lang": App.language(), "strings": RemoteStrings.table()}))
		mark_dirty()


## Phones show the sheet compact or full (setting of the sheet settings card).
func _on_setting_changed(key: String) -> void:
	if key == RemoteApi.SET_SHEET_VIEW:
		mark_dirty()


## Send each paired device its snapshot if it differs from the last one it got.
func _push() -> void:
	if not is_running():
		return
	var cache: Dictionary = {}
	for c in server.connections():
		if c.mode != "ws" or c.role.is_empty() or c.closed:
			continue
		_check_party_pick(c)
		var key := c.role + ":" + c.character_id
		if not cache.has(key):
			cache[key] = JSON.stringify({"type": "state", "state": state_for(c.role, c.character_id)})
		var text: String = cache[key]
		if str(c.data.get("last", "")) != text:
			c.data["last"] = text
			server.send_text(c.id, text)


## Snapshot of a role (tests use it directly).
func state_for(role: String, character_id: String) -> Dictionary:
	if role == "gm":
		return RemoteApi.gm_state(allow(), fog_rev, map_rev)
	return RemoteApi.player_state(character_id, role, allow())

# ================================================================ HTTP

func _static_file(name: String) -> PackedByteArray:
	if not _static.has(name):
		var path := WEB_DIR + name
		_static[name] = FileAccess.get_file_as_bytes(path) if FileAccess.file_exists(path) else PackedByteArray()
	return _static[name]


## False in an exported build whose export filter left out remote/web/ (see docs/reports/wave7-remote.md).
func web_files_ok() -> bool:
	for f: String in WEB_FILES:
		if _static_file(f).is_empty():
			return false
	return true


## remotegap: the page as ONE document — app.css in a <style>, app.js in a <script> at the end of <body>, the icon
## as a data: URI — so a page load needs one HTTP request. {bytes, script, style} (script / style = the inline
## sources the CSP hashes); {} when the web files are missing or index.html lost its placeholders.
func page() -> Dictionary:
	if not _page.is_empty():
		return _page
	if not web_files_ok():
		return {}
	var html := _static_file("index.html").get_string_from_utf8()
	var css := _static_file("app.css").get_string_from_utf8()
	var js := _static_file("app.js").get_string_from_utf8()
	var link_css := "<link rel=\"stylesheet\" href=\"app.css\">"
	var script_tag := "<script src=\"app.js\" defer></script>"
	if not html.contains(link_css) or not html.contains(script_tag) or not html.contains("</body>") \
			or js.to_lower().contains("</script") or css.to_lower().contains("</style"):
		return {}
	var icon_uri := "data:image/svg+xml;base64," + Marshalls.raw_to_base64(_static_file("icon.svg"))
	html = html.replace(link_css, "<style>" + css + "</style>")
	html = html.replace(script_tag + "\n", "").replace(script_tag, "")
	html = html.replace("href=\"icon.svg\"", "href=\"" + icon_uri + "\"").replace("src=\"icon.svg\"", "src=\"" + icon_uri + "\"")
	html = html.replace("</body>", "<script>" + js + "</script>\n</body>")
	_page = {"bytes": html.to_utf8_buffer(), "script": js, "style": css, "script_hash": _sha256_b64(js), "style_hash": _sha256_b64(css)}
	return _page


static func _sha256_b64(text: String) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(text.to_utf8_buffer())
	return Marshalls.raw_to_base64(ctx.finish())


## DNS-rebinding guard for HTTP requests AND WebSocket upgrades (RemoteServer calls it): the Host header must
## name this server — its address with the port, "localhost" on loopback, or THIS computer's Bonjour name
## (<LocalHostName>.local, looked up once per start; remote-fix: any *.local name used to pass).
func host_ok(host: String) -> bool:
	var h := host.to_lower()
	if h.is_empty() or not is_running():
		return false
	var suffix := ":%d" % server.port
	if h == server.bind_address + suffix:
		return true
	if server.bind_address == "127.0.0.1" and h == "localhost" + suffix:
		return true
	return not _local_name.is_empty() and h == _local_name + ".local" + suffix


## Bonjour name of this Mac ("" until known / on other systems). Looked up off the main thread.
func local_name() -> String:
	return _local_name


## Command that prints this computer's mDNS host name: macOS `scutil --get LocalHostName`; Linux (Avahi) and
## Windows (mDNS since Windows 10) publish `<hostname>.local` → `hostname`. [] = not supported.
func _name_command() -> Array:
	if not name_command_override.is_empty():
		return name_command_override
	match OS.get_name():
		"macOS":
			return ["/usr/sbin/scutil", ["--get", "LocalHostName"]]
		"Linux", "FreeBSD", "NetBSD", "OpenBSD", "BSD":
			return ["hostname", []]
		"Windows":
			return ["hostname", []]
	return []


func name_lookup_supported() -> bool:
	return not _name_command().is_empty()


## Look the name up off the main thread (a process start); the answer arrives through _set_local_name.
func _lookup_local_name() -> void:
	if _name_task >= 0:
		return
	var cmd := _name_command()
	if cmd.is_empty():
		_name_known = true
		return
	var path := str(cmd[0])
	var args: PackedStringArray = PackedStringArray(cmd[1])
	_name_task = WorkerThreadPool.add_task(func() -> void:
		var out: Array = []
		var code := OS.execute(path, args, out, true)
		var name := str(out[0]).strip_edges().to_lower() if code == 0 and not out.is_empty() else ""
		_set_local_name.call_deferred(name))


func _set_local_name(name: String) -> void:
	if _name_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_name_task)
		_name_task = -1
	_local_name = valid_host_label(name)
	_name_known = true
	if not _pending.is_empty():
		_listen_pending()


## The first DNS label of `name` if it is a valid one (letters, digits, hyphen, ≤ 63), else "" (only the IP
## address is accepted then).
static func valid_host_label(name: String) -> String:
	var n := name.strip_edges().to_lower().get_slice(".", 0)
	var ok := not n.is_empty() and n.length() <= 63 and not n.begins_with("-") and not n.ends_with("-")
	for ch in n:
		if not ((ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch == "-"):
			ok = false
	return n if ok else ""


## Content-Security-Policy header line of the page. Built from this server's own address (remote-fix: never
## from the request's Host header). remotegap: the bundled page's inline script / style are allowed by their
## sha256 hash only (no 'unsafe-inline'); style attributes are set through CSSOM by app.js (allowed by CSP).
func csp() -> String:
	var ws := "ws://%s:%d" % [server.bind_address, server.port]
	if not _local_name.is_empty():
		ws += " ws://%s.local:%d" % [_local_name, server.port]
	var pg := page()
	var script_src := "'sha256-%s'" % str(pg["script_hash"]) if not pg.is_empty() else "'self'"
	var style_src := "'sha256-%s'" % str(pg["style_hash"]) if not pg.is_empty() else "'self'"
	return "Content-Security-Policy: default-src 'none'; script-src %s; style-src %s; img-src 'self' blob: data:; connect-src 'self' %s; manifest-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'" % [script_src, style_src, ws]


func _bearer(req: Dictionary) -> String:
	var a := str((req["headers"] as Dictionary).get("authorization", ""))
	return a.substr(7).strip_edges() if a.to_lower().begins_with("bearer ") else ""


func http_request(c: RemoteServer.Conn, req: Dictionary) -> Variant:
	var keep: bool = req.get("keep_alive", true)
	var method := str(req["method"])
	var path := str(req["path"])
	if log_requests:
		request_log.append("%s %s #%d" % [method, path, c.id])
	if not host_ok(str((req["headers"] as Dictionary).get("host", ""))):
		return RemoteHttp.text_response(400, "Unknown host", false)
	if method != "GET" and method != "HEAD":
		return RemoteHttp.response(405, "text/plain; charset=utf-8", "Method Not Allowed".to_utf8_buffer(), PackedStringArray(["Allow: GET, HEAD"]), keep)
	if path == "/" or path == "/index.html":
		path = "/index.html"
	if not path.begins_with("/api/"):
		var name := path.substr(1)
		if not WEB_FILES.has(name):
			return RemoteHttp.text_response(404, "Not Found", keep)
		var bytes := _static_file(name)
		if bytes.is_empty():
			return RemoteHttp.text_response(500, "The web app files are missing in this build of Table Imp.", keep)
		var extra := PackedStringArray()
		if name == "index.html":
			var pg := page()          # remotegap: one document (CSS, JS, icon inlined)
			if not pg.is_empty():
				bytes = pg["bytes"]
			extra.append(csp())
		return RemoteHttp.response(200, RemoteHttp.mime_for(name), bytes, extra, keep, method == "HEAD")
	# ---- API (Authorization: Bearer <token>)
	if path == "/api/ping":
		return RemoteHttp.json_response(200, {"ok": true, "app": "Table Imp"}, keep)
	var who := auth.resolve(_bearer(req))
	var role := str(who["role"])
	if role.is_empty():
		server.note_auth_failure(c.address)
		return RemoteHttp.json_response(401, {"ok": false, "error": "token"}, keep)
	if path == "/api/boot":
		var boot := {"ok": true, "role": role, "character_id": str(who["character_id"]), "lang": App.language(), "strings": RemoteStrings.table(), "icons": RemoteStrings.icons(), "app": "Table Imp", "version": App.VERSION}
		if role == "party":
			boot["party"] = RemoteApi.party_list()
		# first snapshot right away (the page renders before its WebSocket is open)
		boot["state"] = state_for(role, str(who["character_id"]))
		return RemoteHttp.json_response(200, boot, keep)
	var parts := path.split("/", false)   # ["api", "media", kind, id?]
	if parts.size() >= 3 and parts[1] == "media":
		return _media(c, parts, role, str(who["character_id"]), keep, method == "HEAD")
	return RemoteHttp.json_response(404, {"ok": false, "error": "not found"}, keep)


func _media(c: RemoteServer.Conn, parts: PackedStringArray, role: String, own_char: String, keep: bool, head: bool) -> Variant:
	var conn_id := c.id
	var reply := func(bytes: PackedByteArray, mime: String) -> void:
		if bytes.is_empty():
			server.respond(conn_id, RemoteHttp.json_response(404, {"ok": false, "error": "not available"}, keep))
		else:
			server.respond(conn_id, RemoteHttp.response(200, mime, bytes, PackedStringArray(), keep, head))
	var code := media_request(parts[2], parts[3] if parts.size() > 3 else "", role, own_char, reply)
	if code == 0:
		return null
	return RemoteHttp.json_response(code, {"ok": false}, keep)


## One image for a device (HTTP /api/media/… and remotegap's WebSocket "media" requests share it). Returns 0 when
## `done.call(bytes, mime)` follows (empty bytes = not available), else an HTTP-like status (403 / 404).
func media_request(kind: String, id: String, role: String, own_char: String, done: Callable) -> int:
	match kind:
		"portrait":
			# GM: any character; players: the party (+ their own character)
			if role != "gm" and id != own_char and not RemoteApi.is_party_member(id):
				return 403
			var asset := RemoteApi.portrait_asset(Campaigns.get_character(id))
			if asset.is_empty():
				return 404
			media.get_image(asset, 512, done)
			return 0
		"handout":
			# only the handout the player display shows right now (nothing while it is closed / blacked out)
			var shown := Play.current_handout() if role == "gm" and Play.is_running() else RemoteApi.public_handout(own_char, role)
			var h := RemoteApi.handout_view(shown)
			if h.is_empty() or str(h["kind"]) != "image":
				return 404
			media.get_image(str(shown.get("asset_id", "")), 1600, done)
			return 0
		"note_img":
			# integrate (wave 9): a picture of the note-text handout the player display shows right now
			var shown_n := Play.current_handout() if role == "gm" and Play.is_running() else RemoteApi.public_handout(own_char, role)
			if not id.is_valid_int():
				return 404
			var pic := RemoteApi.handout_picture_path(shown_n, int(id))
			if pic.is_empty():
				return 404
			media.get_file_image(pic, 1600, done)
			return 0
		"atlas":
			var world := RemoteAtlas.allowed_map(id, own_char, role)
			if world.is_empty():
				return 403
			media.get_atlas(RemoteAtlas.campaign_for(own_char, role), world, done)
			return 0
		"wiki_pic":
			# wiki stage 5: the picture of a page the device's campaign knows (its own picture or the NPC's portrait)
			var wpic := RemoteWiki.picture_path(own_char, role, id)
			if wpic.is_empty():
				return 403
			media.get_file_image(wpic, 900, done)
			return 0
		"atlas_pic":
			if not RemoteAtlas.allowed_picture(id, own_char, role):
				return 403
			media.get_image(id, 192, done)
			return 0
		"map":
			if role != "gm":
				return 403
			media.get_map_preview(map_rev, done)
			return 0
		"fog":
			if role != "gm":
				return 403
			media.get_fog(fog_rev, done)
			return 0
	return 404


## remotegap: {"type":"media","id":n,"path":"/api/media/<kind>/<id>?…"} over the WebSocket. The answer is ONE binary
## message [u32 id, big endian][u8 mime length][mime][bytes], or {"type":"media","id":n,"ok":false,"status":…}.
## remotegap-fix: at most MEDIA_PENDING_MAX requests of a socket are worked on at once; more WAIT in a per-socket queue
## (up to MEDIA_QUEUE_MAX — a party picker with many portraits asks for all at once) and start when one finishes. Only
## a socket that floods past the queue gets status 429. The role rules are checked when a request starts.
func _ws_media(c: RemoteServer.Conn, msg: Dictionary) -> void:
	var rid := int(msg.get("id", 0)) if (msg.get("id", 0) is float or msg.get("id", 0) is int) else 0
	rid = clampi(rid, 0, 0x7FFFFFFF)
	var path := str(msg.get("path", "")).left(300)
	var q := path.find("?")
	if q >= 0:
		path = path.substr(0, q)
	var decoded: Variant = RemoteHttp.url_decode(path)
	var parts := PackedStringArray()
	if decoded is String and not RemoteHttp._has_control(decoded):
		parts = (decoded as String).split("/", false)
	if parts.size() < 3 or parts[0] != "api" or parts[1] != "media" or parts.size() > 4 or parts.has(".."):
		_send(c, {"type": "media", "id": rid, "ok": false, "status": 404})
		return
	if int(c.data.get("media_pending", 0)) >= MEDIA_PENDING_MAX:
		var queue: Array = c.data.get("media_queue", [])
		if queue.size() >= MEDIA_QUEUE_MAX:
			_send(c, {"type": "media", "id": rid, "ok": false, "status": 429})
			return
		queue.append([rid, parts])
		c.data["media_queue"] = queue
		return
	_media_start(c, rid, parts)


## Start one WebSocket media request (counts as pending until its answer was sent).
func _media_start(c: RemoteServer.Conn, rid: int, parts: PackedStringArray) -> void:
	var pending := int(c.data.get("media_pending", 0))
	c.data["media_pending"] = pending + 1
	var conn_id := c.id
	var conn := c
	var finished := {"v": false}
	var done := func(bytes: PackedByteArray, mime: String) -> void:
		if finished["v"]:
			return
		finished["v"] = true
		conn.data["media_pending"] = maxi(0, int(conn.data.get("media_pending", 1)) - 1)
		if bytes.is_empty():
			server.send_text(conn_id, JSON.stringify({"type": "media", "id": rid, "ok": false, "status": 404}))
		else:
			server.send_binary(conn_id, media_frame(rid, mime, bytes))
		_media_next.call_deferred(conn)
	var code := media_request(parts[2], parts[3] if parts.size() > 3 else "", c.role, c.character_id, done)
	if code != 0:
		finished["v"] = true
		c.data["media_pending"] = pending
		_send(c, {"type": "media", "id": rid, "ok": false, "status": code})
		_media_next.call_deferred(c)


## A media request of this socket finished: start the next queued one (nothing when the socket closed).
func _media_next(c: RemoteServer.Conn) -> void:
	if c.closed or server.find(c.id) == null:
		c.data.erase("media_queue")
		return
	var queue: Array = c.data.get("media_queue", [])
	while not queue.is_empty() and int(c.data.get("media_pending", 0)) < MEDIA_PENDING_MAX:
		var item: Array = queue.pop_front()
		_media_start(c, int(item[0]), item[1])


## Binary media message: [u32 request id, big endian][u8 mime length][mime ASCII][bytes].
static func media_frame(rid: int, mime: String, bytes: PackedByteArray) -> PackedByteArray:
	var m := mime.to_ascii_buffer().slice(0, 255)
	var out := PackedByteArray([(rid >> 24) & 0xFF, (rid >> 16) & 0xFF, (rid >> 8) & 0xFF, rid & 0xFF, m.size()])
	out.append_array(m)
	out.append_array(bytes)
	return out

# ================================================================ WebSocket

func ws_opened(_c: RemoteServer.Conn, _req: Dictionary) -> void:
	pass


func ws_closed(_c: RemoteServer.Conn) -> void:
	clients_changed.emit.call_deferred()


func _send(c: RemoteServer.Conn, d: Dictionary) -> void:
	server.send_text(c.id, JSON.stringify(d))


func ws_message(c: RemoteServer.Conn, text: String) -> void:
	var j := JSON.new()
	if text.length() > RemoteWs.MAX_MESSAGE or j.parse(text) != OK or not (j.data is Dictionary):
		_send(c, {"type": "error", "error": "json"})
		return
	var msg: Dictionary = j.data
	var type := str(msg.get("type", ""))
	if log_requests:
		request_log.append("WS %s #%d" % [type, c.id])
	if type == "challenge" and c.role.is_empty():
		# remotegap-fix: a fresh random challenge per socket; the page answers with a proof instead of its code
		if not c.data.has("nonce"):
			c.data["nonce"] = RemoteAuth.new_token()
		_send(c, {"type": "challenge", "nonce": str(c.data["nonce"])})
		return
	if type == "auth":
		_ws_auth(c, msg)
		return
	if c.role.is_empty():
		_send(c, {"type": "error", "error": "auth"})
		return
	match type:
		"ping":
			_send(c, {"type": "pong"})
		"media":
			_ws_media(c, msg)
		"pick":
			var cid := str(msg.get("character", "")).left(64)
			if c.role != "party" or (not cid.is_empty() and not RemoteApi.is_party_member(cid)):
				_send(c, {"type": "error", "error": "pick"})
				return
			c.character_id = cid
			c.data["want"] = cid
			c.data.erase("last")
			clients_changed.emit()
			mark_dirty()
		"cmd":
			_check_party_pick(c)
			var cmd := str(msg.get("cmd", "")).left(40)
			var args: Dictionary = msg.get("args", {}) if msg.get("args", {}) is Dictionary else {}
			var res: Dictionary
			if c.role == "gm":
				res = RemoteApi.gm_command(cmd, args)
			else:
				res = RemoteApi.player_command(c.character_id, cmd, args, allow(), c.role)
			res["type"] = "ack"
			res["id"] = msg.get("id", 0) if (msg.get("id", 0) is float or msg.get("id", 0) is int) else 0
			_send(c, res)
			mark_dirty()
		_:
			_send(c, {"type": "error", "error": "type"})


## Party links act only for a character of the RUNNING campaign (remote-fix): a pick that left the party (scene
## of another campaign, nothing running) is dropped; the phone's remembered pick comes back once it is a party
## member again.
func _check_party_pick(c: RemoteServer.Conn) -> void:
	if c.role != "party":
		return
	if not c.character_id.is_empty() and not RemoteApi.is_party_member(c.character_id):
		c.character_id = ""
		clients_changed.emit.call_deferred()
	var want := str(c.data.get("want", ""))
	if c.character_id.is_empty() and not want.is_empty() and RemoteApi.is_party_member(want):
		c.character_id = want
		clients_changed.emit.call_deferred()


func _ws_auth(c: RemoteServer.Conn, msg: Dictionary) -> void:
	# remotegap-fix: "proof" (HMAC over this socket's challenge, single use) — the web app never sends its code; a
	# plain "token" is still accepted from older pages
	var who: Dictionary
	if msg.has("proof"):
		who = auth.resolve_proof(str(c.data.get("nonce", "")), str(msg.get("proof", "")).left(80))
	else:
		who = auth.resolve(str(msg.get("token", "")).left(80))
	c.data.erase("nonce")
	var role := str(who["role"])
	if role.is_empty():
		server.note_auth_failure(c.address)
		_send(c, {"type": "auth_failed"})
		server.kick(c.id, 4001)
		return
	c.role = role
	c.character_id = str(who["character_id"])
	if role == "party":
		var cid := str(msg.get("character", "")).left(64)
		c.data["want"] = cid             # the phone's remembered pick, applied once that character is in the party
		_check_party_pick(c)
	c.data.erase("last")
	# remotegap: the boot data travels in "hello" (no /api/boot request → one connection less per page load)
	var hello := {"type": "hello", "role": role, "character_id": c.character_id, "lang": App.language(),
		"strings": RemoteStrings.table(), "icons": RemoteStrings.icons(), "app": "Table Imp", "version": App.VERSION}
	if role == "party":
		hello["party"] = RemoteApi.party_list()
	_send(c, hello)
	clients_changed.emit()
	_wire_view()
	# first snapshot right away
	var text := JSON.stringify({"type": "state", "state": state_for(c.role, c.character_id)})
	c.data["last"] = text
	server.send_text(c.id, text)
