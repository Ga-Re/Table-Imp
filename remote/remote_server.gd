class_name RemoteServer
extends Node
## Non-blocking LAN server: TCPServer + HTTP/1.1 (RemoteHttp) + WebSocket (RemoteWs) on ONE port.
## remotegap (wave 8): connections are ACCEPTED on a dedicated thread. Godot's TCPServer listens with a fixed
## backlog of 8 and has no blocking accept, so the kernel queue overflows (resets) when more than 8 connections
## arrive between two accept polls. The accept thread polls every ACCEPT_HOT_US while "hot" — HOT_MS after a start
## (devices reconnect) and while the GM shows the pairing QR codes (keep_hot()) — and every ACCEPT_IDLE_US (≈ 1.5 ms real
## period) otherwise. remotegap-fix: an accepted connection no longer re-arms the hot rate (a phone that reconnects after
## its screen was locked started 30 s of fast polling before; the cold rate already handles real, spread arrivals — see
## docs/reports/wave8-remotegap-fix.md for the energy and burst measurements). It is the ONLY code that touches the
## TCPServer while it runs (listen() before the thread starts, stop() after it was joined) and hands the accepted
## StreamPeerTCP objects to the main thread through a mutex-protected queue (+ one call_deferred wake-up). Everything
## else — limits, HTTP, WebSocket — stays on the main thread. Together with ≤ 2 connections per page load (the page
## is one bundled document; boot data, strings and images travel over the WebSocket) bursts no longer reset.
## Open connections are serviced by a Timer every SERVICE_MS, or on every tick for BUSY_MS after traffic; the Timer
## runs only while connections exist (the accept thread wakes it) → no main-thread cost while nothing is connected,
## no thread and no socket while the server is off. All socket IO is non-blocking
## (put_partial_data with a per-connection outgoing buffer), every limit is enforced here: connections in
## total / per address, request + frame rate (token bucket, every WebSocket frame is charged, large frames
## cost more), per-poll read budgets, a tiny byte / frame allowance before a WebSocket authenticates, head /
## body / message sizes, slow or idle peers, failed pairing attempts per address. Malformed input closes the
## connection, never the app.
##
## The handler (Remote) implements:
##   http_request(conn: Conn, req: Dictionary) -> Variant   # PackedByteArray response, or null = answer later via respond()
##   host_ok(host: String) -> bool                          # DNS-rebinding guard (HTTP requests AND WebSocket upgrades)
##   ws_opened(conn: Conn, req: Dictionary) -> void
##   ws_message(conn: Conn, text: String) -> void
##   ws_closed(conn: Conn) -> void

signal clients_changed

const MAX_CONNECTIONS := 48
const MAX_PER_ADDRESS := 12
const HTTP_IDLE_MS := 15000          # keep-alive connection without a request
const HTTP_FRESH_IDLE_MS := 5000     # remotegap: a connection that never sent a byte (browsers' speculative sockets)
const HTTP_SLOW_MS := 10000          # started request that does not complete
const WS_AUTH_MS := 10000            # WebSocket that does not authenticate
const WS_PING_MS := 20000
const WS_DEAD_MS := 65000
const MAX_OUT := 8 * 1024 * 1024     # unread output of a peer that does not read → drop it
const RATE := 25.0                   # requests / messages per second (sustained)
const BURST := 60.0
const FAIL_LIMIT := 12               # failed pairing attempts per address …
const FAIL_WINDOW_MS := 60000        # … within this window block the address for BLOCK_MS
const BLOCK_MS := 120000
## remotegap-fix: WebSocket upgrades per address — a token bucket (no lock-out): a device that keeps reconnecting and
## flooding before pairing is slowed down, but never blocked; its paired sockets and page loads are not affected.
const UPGRADE_RATE := 4.0            # upgrades per second and address (sustained) …
const UPGRADE_BURST := 12.0          # … and at once
const ACCEPT_S := 0.01               # main-thread tick while connections exist (accepting runs on the accept thread)
const ACCEPT_HOT_US := 25            # accept-thread poll interval while hot (start / pairing dialog only) …
const ACCEPT_IDLE_US := 1000         # … and otherwise (≈ 1.5 ms real period, ≈ 1.5 % of one core)
const HOT_MS := 30000
const SERVICE_MS := 50               # idle service interval of open connections …
const BUSY_MS := 3000                # … every tick for this long after an accept or received data
const HTTP_READ := RemoteHttp.MAX_HEAD + RemoteHttp.MAX_BODY + 4096   # bytes read per poll and HTTP connection
const WS_READ := 16384               # bytes read per poll and authenticated WebSocket
const PREAUTH_BYTES := 4096          # a WebSocket without a code may send at most this much …
const PREAUTH_FRAMES := 8            # … in at most this many frames (the page sends ONE auth message)
const MAX_FRAMES_POLL := 64          # frames per poll and connection; more = flood → close
const FRAME_COST_BYTES := 4096.0     # every frame costs 1 token + 1 per this many payload bytes


class Conn:
	extends RefCounted
	var id := 0
	var peer: StreamPeerTCP
	var address := ""
	var inbuf := PackedByteArray()
	var outbuf := PackedByteArray()
	var mode := "http"               # http | ws
	var created := 0
	var last_in := 0
	var last_ping := 0
	var ws_since := 0                # upgrade time
	var req_started := 0             # first byte of an incomplete HTTP request (0 = none)
	var waiting := false             # deferred HTTP answer pending
	var close_after_answer := false  # the pending request asked for Connection: close
	var wait_since := 0
	var close_after_flush := false
	var closed := false
	var bucket := BURST
	var bucket_ms := 0
	var dropped := 0
	var frag := PackedByteArray()
	var frag_op := -1
	var preauth_frames := 0          # frames received before the WebSocket authenticated
	var got_data := false            # remotegap: the peer sent at least one byte
	## Set by the handler after authentication.
	var role := ""
	var character_id := ""
	var device := ""
	var data: Dictionary = {}


var handler: Object
var bind_address := ""
var port := 0
## Connections per client address (tests on loopback raise it: every simulated phone has the address 127.0.0.1).
var max_per_address := MAX_PER_ADDRESS
## false = the server never starts its own Timer (tests that drive poll() by hand and time every poll).
var auto_timer := true
## Connections accepted since start() (tests / diagnostics: connections per page load).
var accepted_total := 0
## Connections refused by the limits since start() (diagnostics).
var refused_total := 0
## Largest number of connections the accept thread found queued at once (8 = the kernel queue was full).
var max_batch := 0
## Diagnostics (tests): when true, accepted connections are listed in accept_log.
var accept_log_on := false
var accept_log: Array = []
## Accept-thread poll interval while hot, µs (tests / measurements may change it before start()).
var accept_hot_us := ACCEPT_HOT_US
## remoteburst diagnostics (since start() / reset_gap_stats()): the longest time the OS kept the accept thread from
## running beyond its own sleep (µs) and how often that exceeded 1 ms. While it is paused only the kernel's listen
## queue (Godot's fixed backlog 8, ≈ 8–12 connections on macOS) holds new connections.
var max_pause_us := 0
var pauses_over_1ms := 0
var _tcp: TCPServer
var _listening := false
var _conns: Array[Conn] = []
var _timer: Timer
var _next_id := 0
var _fails: Dictionary = {}          # address -> [msec of failures]
var _blocked: Dictionary = {}        # address -> unblock msec
var _upgrades: Dictionary = {}       # remotegap-fix: address -> [tokens, msec] (WebSocket upgrade bucket)
## WebSockets closed for flooding before they paired (diagnostics / tests; they no longer block the address).
var preauth_floods := 0
var _last_service := 0
var _busy_until := 0
# remotegap: accept thread (only it touches _tcp while it runs) → mutex-protected hand-over queue
var _accept_thread: Thread
var _accept_mutex := Mutex.new()
var _accept_run := false
var _accept_queue: Array = []        # StreamPeerTCP taken by the thread, not yet seen by the main thread
var _accept_wake := false            # a deferred wake-up is pending
var _accept_hot_until := 0           # read by the thread (under the mutex)


func _ready() -> void:
	_timer = Timer.new()
	_timer.wait_time = ACCEPT_S
	_timer.timeout.connect(poll)
	add_child(_timer)


func _exit_tree() -> void:
	stop()


func start(address: String, p_port: int) -> Error:
	stop()
	_tcp = TCPServer.new()
	var err := _tcp.listen(p_port, address)
	if err != OK:
		_tcp = null
		return err
	bind_address = address
	port = _tcp.get_local_port()
	_listening = true
	_upgrades.clear()
	_busy_until = 0
	_last_service = 0
	accepted_total = 0
	refused_total = 0
	max_batch = 0
	max_pause_us = 0
	pauses_over_1ms = 0
	_accept_queue.clear()
	_accept_wake = false
	_accept_run = true
	_accept_hot_until = Time.get_ticks_msec() + HOT_MS   # devices reconnect right after a (re)start
	_accept_thread = Thread.new()
	_accept_thread.start(_accept_loop.bind(_tcp), Thread.PRIORITY_HIGH)
	return OK


func stop() -> void:
	_stop_accepting()
	for c: Conn in _conns.duplicate():
		_close(c, true)
	_conns.clear()
	if _tcp != null:
		_tcp.stop()
		_tcp = null
	_listening = false
	if _timer != null:
		_timer.stop()
	clients_changed.emit()


## Join the accept thread (≤ one poll interval) and drop what it accepted but the main thread never saw.
func _stop_accepting() -> void:
	if _accept_thread == null:
		return
	_accept_mutex.lock()
	_accept_run = false
	_accept_mutex.unlock()
	_accept_thread.wait_to_finish()
	_accept_thread = null
	_accept_mutex.lock()
	var left := _accept_queue
	_accept_queue = []
	_accept_wake = false
	_accept_mutex.unlock()
	for p: StreamPeerTCP in left:
		p.disconnect_from_host()


## Runs on the accept thread: drain the kernel's listen queue into _accept_queue. TCPServer has no blocking
## accept, so it polls — fast while hot (after a start, while the pairing dialog is open), slower otherwise.
func _accept_loop(tcp: TCPServer) -> void:
	_accept_mutex.lock()
	var hot_us := maxi(1, accept_hot_us)
	_accept_mutex.unlock()
	var last_us := Time.get_ticks_usec()
	var slept_us := 0
	while true:
		var t_us := Time.get_ticks_usec()
		var pause := t_us - last_us - slept_us     # remoteburst: time the OS did not run this thread beyond its sleep
		_accept_mutex.lock()
		var run := _accept_run
		var hot_until := _accept_hot_until
		if pause > max_pause_us:
			max_pause_us = pause
		if pause > 1000:
			pauses_over_1ms += 1
		_accept_mutex.unlock()
		if not run:
			break
		var got: Array = []
		if tcp.is_connection_available():
			while tcp.is_connection_available():
				var peer := tcp.take_connection()
				if peer == null:
					break
				got.append(peer)
		if not got.is_empty():
			var wake := false
			_accept_mutex.lock()
			if got.size() > max_batch:
				max_batch = got.size()
			_accept_queue.append_array(got)
			if not _accept_wake:
				_accept_wake = true
				wake = true
			_accept_mutex.unlock()
			if wake:
				_on_accept_wake.call_deferred()
		last_us = Time.get_ticks_usec()
		slept_us = hot_us if last_us / 1000 < hot_until else ACCEPT_IDLE_US
		OS.delay_usec(slept_us)


## Main thread, deferred by the accept thread: take the new connections now and keep the Timer running.
func _on_accept_wake() -> void:
	poll()


func is_listening() -> bool:
	return _listening and _tcp != null


## Poll fast for the next `ms` milliseconds (the pairing dialog is open: phones are about to scan the codes).
func keep_hot(ms: int = HOT_MS) -> void:
	_accept_mutex.lock()
	_accept_hot_until = maxi(_accept_hot_until, Time.get_ticks_msec() + ms)
	_accept_mutex.unlock()


## Poll slowly from now on (tests: measure the cold path; the pairing dialog closed).
func cool_down() -> void:
	_accept_mutex.lock()
	_accept_hot_until = 0
	_accept_mutex.unlock()


func is_hot() -> bool:
	_accept_mutex.lock()
	var h := Time.get_ticks_msec() < _accept_hot_until
	_accept_mutex.unlock()
	return h


## remoteburst: forget the accept-poll pause statistics (tests measure one burst at a time).
func reset_gap_stats() -> void:
	_accept_mutex.lock()
	max_pause_us = 0
	pauses_over_1ms = 0
	max_batch = 0
	_accept_mutex.unlock()


## The accept thread is alive (tests).
func is_accepting() -> bool:
	return _accept_thread != null and _accept_thread.is_alive()


func connections() -> Array[Conn]:
	return _conns.duplicate()


func find(id: int) -> Conn:
	for c: Conn in _conns:
		if c.id == id:
			return c
	return null

# ================================================================ poll

func poll() -> void:
	if not is_listening():
		return
	var now := Time.get_ticks_msec()
	var changed := false
	_accept_mutex.lock()
	var fresh := _accept_queue
	_accept_queue = []
	_accept_wake = false
	_accept_mutex.unlock()
	for peer: StreamPeerTCP in fresh:
		accepted_total += 1
		var addr := peer.get_connected_host()
		if _conns.size() >= MAX_CONNECTIONS:
			_evict_idle_http()          # remotegap: an idle keep-alive connection makes room for a new device
		if _conns.size() >= MAX_CONNECTIONS or _count_address(addr) >= max_per_address or is_blocked(addr):
			refused_total += 1
			peer.disconnect_from_host()
			continue
		peer.set_no_delay(true)
		var c := Conn.new()
		_next_id += 1
		c.id = _next_id
		c.peer = peer
		c.address = addr
		c.created = now
		c.last_in = now
		c.bucket_ms = now
		_conns.append(c)
		if accept_log_on:
			accept_log.append("accept #%d %d ms" % [c.id, now])
		_busy_until = now + BUSY_MS
	_keep_timer()
	if _conns.is_empty() or (now < _last_service + SERVICE_MS and now >= _busy_until):
		return
	_last_service = now
	for c: Conn in _conns.duplicate():
		if c.closed:
			continue
		c.peer.poll()
		if c.peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			changed = _close(c, false) or changed
			continue
		var avail := c.peer.get_available_bytes()
		if avail > 0:
			var budget := _read_budget(c)
			if budget > 0:
				var res: Array = c.peer.get_partial_data(mini(avail, budget))
				if int(res[0]) == OK:
					c.inbuf.append_array(res[1] as PackedByteArray)
					c.last_in = now
					c.got_data = true
					_busy_until = now + BUSY_MS
		if not c.inbuf.is_empty():
			if c.mode == "http":
				_process_http(c, now)
			else:
				_process_ws(c, now)
		_check_timeouts(c, now)
		_flush(c)
	for c: Conn in _conns.duplicate():
		if c.closed:
			_conns.erase(c)
			changed = true
	_keep_timer()
	if changed:
		clients_changed.emit()


## The service Timer runs while connections exist; without any it stops (the accept thread wakes poll()).
func _keep_timer() -> void:
	if _timer == null or not auto_timer:
		return
	if _conns.is_empty():
		if not _timer.is_stopped():
			_timer.stop()
	elif _timer.is_stopped():
		_timer.start(ACCEPT_S)


## Close the longest-idle keep-alive HTTP connection (no request pending, nothing to send) — used when the server
## is full, so idle page connections of earlier visitors never lock out a new device.
func _evict_idle_http() -> void:
	var best: Conn = null
	for c: Conn in _conns:
		if c.closed or c.mode != "http" or c.waiting or not c.inbuf.is_empty() or not c.outbuf.is_empty() or c.req_started > 0:
			continue
		# never-used sockets first (browsers' speculative connections), then the longest idle one
		if best == null or (best.got_data and not c.got_data) or (best.got_data == c.got_data and c.last_in < best.last_in):
			best = c
	if best != null:
		_close(best, true)
		_conns.erase(best)


## Bytes to read from a peer in this poll (TCP flow control slows down a sender that sends more).
func _read_budget(c: Conn) -> int:
	if c.mode == "http":
		return maxi(0, HTTP_READ - c.inbuf.size())
	if c.role.is_empty():
		return maxi(0, PREAUTH_BYTES - c.inbuf.size())
	return WS_READ


func _count_address(addr: String) -> int:
	var n := 0
	for c: Conn in _conns:
		if c.address == addr and not c.closed:
			n += 1
	return n


## Token bucket: false = over the limit (the event is refused).
func _take(c: Conn, now: int, cost: float = 1.0) -> bool:
	c.bucket = minf(BURST, c.bucket + float(now - c.bucket_ms) / 1000.0 * RATE)
	c.bucket_ms = now
	if c.bucket < cost:
		c.dropped += 1
		return false
	c.bucket -= cost
	return true

# ================================================================ HTTP

func _process_http(c: Conn, now: int) -> void:
	while not c.waiting and not c.closed and c.mode == "http" and not c.inbuf.is_empty() and not c.close_after_flush:
		var req := RemoteHttp.parse(c.inbuf)
		match str(req["status"]):
			"more":
				if c.req_started == 0:
					c.req_started = now
				if c.inbuf.size() >= HTTP_READ:
					_http_fail(c, 413)
				return
			"error":
				_http_fail(c, int(req["code"]))
				return
		c.inbuf = c.inbuf.slice(int(req["consumed"]))
		c.req_started = 0
		if not _take(c, now):
			_http_fail(c, 429)
			return
		var keep := str((req["headers"] as Dictionary).get("connection", "")).to_lower() != "close" and str(req["version"]) == "HTTP/1.1"
		req["keep_alive"] = keep
		if RemoteWs.is_upgrade(req):
			_upgrade(c, req)
			return
		var out: Variant = null
		c.waiting = true                 # respond() may answer synchronously from inside the handler
		c.wait_since = now
		c.close_after_answer = not keep
		if handler != null:
			out = handler.call("http_request", c, req)
		else:
			out = RemoteHttp.text_response(503, "no handler")
		if out == null:
			if c.waiting:
				return                   # answered later through respond()
			continue
		c.waiting = false
		_send(c, out as PackedByteArray)
		if not keep:
			c.close_after_flush = true


## Deferred answer of a request (handler returned null).
func respond(conn_id: int, bytes: PackedByteArray) -> void:
	var c := find(conn_id)
	if c == null or c.closed:
		return
	if not c.waiting:
		return
	c.waiting = false
	_send(c, bytes)
	if c.close_after_answer:
		c.close_after_flush = true
	_flush(c)


func _http_fail(c: Conn, code: int) -> void:
	_send(c, RemoteHttp.text_response(code, RemoteHttp.reason(code), false))
	c.close_after_flush = true
	c.inbuf.clear()


func _upgrade(c: Conn, req: Dictionary) -> void:
	var h: Dictionary = req["headers"]
	# remote-fix: the DNS-rebinding guard covers the upgrade too (a rebound foreign page must not get sockets)
	if handler != null and handler.has_method("host_ok") and not bool(handler.call("host_ok", str(h.get("host", "")))):
		_http_fail(c, 400)
		return
	var why := RemoteWs.check_upgrade(req)
	if not why.is_empty():
		_http_fail(c, 400)
		return
	if h.has("origin") and not _same_origin(str(h["origin"]), str(h.get("host", ""))):
		_http_fail(c, 403)
		return
	if str(req["path"]) != "/ws":
		_http_fail(c, 404)
		return
	if not _take_upgrade(c.address, Time.get_ticks_msec()):
		_http_fail(c, 429)            # remotegap-fix: reconnect loop of one address → slowed down, never locked out
		return
	_send(c, RemoteWs.handshake_response(str(h["sec-websocket-key"])))
	c.mode = "ws"
	c.last_ping = Time.get_ticks_msec()
	c.ws_since = c.last_ping
	c.device = _device_label(str(h.get("user-agent", "")))
	if handler != null:
		handler.call("ws_opened", c, req)
	clients_changed.emit()
	if not c.inbuf.is_empty():
		_process_ws(c, Time.get_ticks_msec())


## Browsers send Origin "http://host:port" — it must name this server (no foreign web page may drive it).
static func _same_origin(origin: String, host: String) -> bool:
	var o := origin.to_lower()
	if o.begins_with("http://"):
		o = o.substr(7)
	elif o.begins_with("https://"):
		o = o.substr(8)
	else:
		return false
	return not host.is_empty() and o.trim_suffix("/") == host.to_lower()


static func _device_label(ua: String) -> String:
	var l := ua.to_lower()
	if l.contains("ipad"):
		return "iPad"
	if l.contains("iphone"):
		return "iPhone"
	if l.contains("android"):
		return "Android"
	if l.contains("macintosh"):
		return "Mac / iPad"
	if l.contains("windows"):
		return "Windows"
	if l.contains("godot"):
		return "Godot"
	return "Browser"

# ================================================================ WebSocket

## Parses everything buffered with a moving offset and slices the buffer once (remote-fix). Every frame —
## control and continuation frames too — is charged to the token bucket; floods close the socket.
func _process_ws(c: Conn, now: int) -> void:
	var pos := 0
	var n_frames := 0
	while not c.closed and not c.close_after_flush and pos < c.inbuf.size():
		var f := RemoteWs.parse_frame(c.inbuf, true, pos)
		var st := str(f["status"])
		if st == "more":
			break
		if st == "error":
			_ws_close(c, int(f.get("code", 1002)))
			return
		pos += int(f["consumed"])
		n_frames += 1
		var op := int(f["opcode"])
		var payload: PackedByteArray = f["payload"]
		var authed := not c.role.is_empty()
		if not authed:
			c.preauth_frames += 1
			if c.preauth_frames > PREAUTH_FRAMES:
				_ws_violation(c)
				return
		elif n_frames > MAX_FRAMES_POLL:
			_ws_close(c, 1008)
			return
		if not _take(c, now, 1.0 + float(payload.size()) / FRAME_COST_BYTES):
			# a complete text message of a paired device gets a polite "rate" answer; everything else is a flood
			if authed and op == RemoteWs.OP_TEXT and bool(f["fin"]) and c.frag_op < 0 and c.dropped <= 30:
				send_text(c.id, JSON.stringify({"type": "error", "error": "rate"}))
				continue
			if authed:
				_ws_close(c, 1008)
			else:
				_ws_violation(c)
			return
		match op:
			RemoteWs.OP_PING:
				_send(c, RemoteWs.frame(RemoteWs.OP_PONG, payload))
			RemoteWs.OP_PONG:
				pass
			RemoteWs.OP_CLOSE:
				_send(c, RemoteWs.frame(RemoteWs.OP_CLOSE, payload.slice(0, 2)))
				c.close_after_flush = true
				c.inbuf.clear()
				return
			RemoteWs.OP_TEXT, RemoteWs.OP_BINARY, RemoteWs.OP_CONT:
				if op == RemoteWs.OP_CONT and c.frag_op < 0:
					_ws_close(c, 1002)
					return
				if op != RemoteWs.OP_CONT and c.frag_op >= 0:
					_ws_close(c, 1002)
					return
				if op != RemoteWs.OP_CONT:
					c.frag_op = op
					c.frag = PackedByteArray()
				c.frag.append_array(payload)
				if c.frag.size() > RemoteWs.MAX_MESSAGE:
					_ws_close(c, 1009)
					return
				if not bool(f["fin"]):
					continue
				var msg_op := c.frag_op
				var msg := c.frag
				c.frag_op = -1
				c.frag = PackedByteArray()
				if msg_op != RemoteWs.OP_TEXT:
					_ws_close(c, 1003)
					return
				if not RemoteHttp.valid_utf8(msg):
					_ws_close(c, 1007)
					return
				if handler != null:
					handler.call("ws_message", c, msg.get_string_from_utf8())
	if c.closed or c.close_after_flush:
		return
	if pos > 0:
		c.inbuf = c.inbuf.slice(pos)
	# before pairing only a small auth message makes sense: a socket that fills the allowance is a flood
	if c.role.is_empty() and c.inbuf.size() >= PREAUTH_BYTES:
		_ws_violation(c)


## A WebSocket without a code flooded the server: close it. remotegap-fix: this is no failed pairing attempt any more
## (a flood tests no code) — it never blocks the address; a device that reconnects to flood again is only slowed down
## by the per-address upgrade bucket (_take_upgrade). Wrong codes still count (note_auth_failure: brute-force guard).
func _ws_violation(c: Conn) -> void:
	_ws_close(c, 1008)
	preauth_floods += 1


## Token bucket of WebSocket upgrades per address (UPGRADE_RATE / upgrade_burst()). false = refuse this upgrade (429).
func _take_upgrade(addr: String, now: int) -> bool:
	if _upgrades.size() > 256:
		for a in _upgrades.keys():
			if now - int(_upgrades[a][1]) > 60000:
				_upgrades.erase(a)
	var cap := upgrade_burst()
	var b: Array = _upgrades.get(addr, [cap, now])
	var tokens := minf(cap, float(b[0]) + float(now - int(b[1])) / 1000.0 * UPGRADE_RATE)
	if tokens < 1.0:
		_upgrades[addr] = [tokens, now]
		return false
	_upgrades[addr] = [tokens - 1.0, now]
	return true


## Upgrades one address may make at once: UPGRADE_BURST, or more when the address may hold more connections (tests on
## loopback raise max_per_address because every simulated phone has the address 127.0.0.1).
func upgrade_burst() -> float:
	return maxf(UPGRADE_BURST, float(max_per_address))


func send_text(conn_id: int, text: String) -> void:
	var c := find(conn_id)
	if c == null or c.closed or c.mode != "ws":
		return
	_send(c, RemoteWs.text_frame(text))


## remotegap: binary message (images travel over the WebSocket instead of extra HTTP connections).
func send_binary(conn_id: int, payload: PackedByteArray) -> void:
	var c := find(conn_id)
	if c == null or c.closed or c.mode != "ws":
		return
	_send(c, RemoteWs.frame(RemoteWs.OP_BINARY, payload))
	_flush(c)


## Send to every authenticated WebSocket for which filter.call(conn) is true.
func broadcast(text: String, filter: Callable = Callable()) -> int:
	var frame := RemoteWs.text_frame(text)
	var n := 0
	for c: Conn in _conns:
		if c.closed or c.mode != "ws" or c.role.is_empty():
			continue
		if filter.is_valid() and not bool(filter.call(c)):
			continue
		_send(c, frame)
		n += 1
	return n


func _ws_close(c: Conn, code: int) -> void:
	_send(c, RemoteWs.close_frame(code))
	c.close_after_flush = true
	c.inbuf.clear()


## Close a client (GM UI "disconnect", revoked token).
func kick(conn_id: int, code: int = 4001) -> void:
	var c := find(conn_id)
	if c == null:
		return
	if c.mode == "ws":
		_ws_close(c, code)
		_flush(c)
	else:
		c.close_after_flush = true

# ================================================================ IO

func _send(c: Conn, bytes: PackedByteArray) -> void:
	if c.closed:
		return
	c.outbuf.append_array(bytes)
	if c.outbuf.size() > MAX_OUT:
		_close(c, true)


func _flush(c: Conn) -> void:
	if c.closed:
		return
	if not c.outbuf.is_empty():
		var res: Array = c.peer.put_partial_data(c.outbuf)
		if int(res[0]) != OK and int(res[0]) != ERR_BUSY:
			_close(c, true)
			return
		var sent := int(res[1])
		if sent > 0:
			c.outbuf = c.outbuf.slice(sent)
	if c.outbuf.is_empty() and c.close_after_flush:
		_close(c, true)


func _check_timeouts(c: Conn, now: int) -> void:
	if c.closed:
		return
	if c.mode == "http":
		if c.waiting:
			if now - c.wait_since > 30000:
				c.waiting = false
				_http_fail(c, 503)
			return
		if c.req_started > 0 and now - c.req_started > HTTP_SLOW_MS:
			_http_fail(c, 408)
		elif c.inbuf.is_empty() and c.outbuf.is_empty() and now - c.last_in > (HTTP_IDLE_MS if c.got_data else HTTP_FRESH_IDLE_MS):
			c.close_after_flush = true
		return
	if c.role.is_empty() and now - c.ws_since > WS_AUTH_MS:
		_ws_close(c, 4000)
		return
	if now - c.last_in > WS_DEAD_MS:
		_close(c, true)
		return
	if now - c.last_ping > WS_PING_MS:
		c.last_ping = now
		_send(c, RemoteWs.frame(RemoteWs.OP_PING, PackedByteArray()))


## Returns true if the connection was open.
func _close(c: Conn, _notify: bool = true) -> bool:
	if c.closed:
		return false
	c.closed = true
	if c.peer != null:
		c.peer.disconnect_from_host()
	if c.mode == "ws" and handler != null:
		handler.call("ws_closed", c)
	return true

# ================================================================ failed pairing attempts

func note_auth_failure(addr: String) -> void:
	var now := Time.get_ticks_msec()
	var list: Array = _fails.get(addr, [])
	list = list.filter(func(t: int) -> bool: return now - t < FAIL_WINDOW_MS)
	list.append(now)
	_fails[addr] = list
	if list.size() >= FAIL_LIMIT:
		_blocked[addr] = now + BLOCK_MS
		_fails.erase(addr)
		for c: Conn in _conns:
			if c.address == addr and c.role.is_empty():
				c.close_after_flush = true


func is_blocked(addr: String) -> bool:
	if not _blocked.has(addr):
		return false
	if Time.get_ticks_msec() > int(_blocked[addr]):
		_blocked.erase(addr)
		return false
	return true
