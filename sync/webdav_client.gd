class_name WebDavClient
extends RefCounted
## Minimal blocking HTTP/1.1 client for WebDAV servers (Nextcloud, ownCloud, Synology, Koofr, Apache mod_dav …).
##
## Godot's HTTPClient / HTTPRequest only send the standard methods, but WebDAV needs PROPFIND, MKCOL and MOVE, so
## this client speaks HTTP/1.1 itself over StreamPeerTCP (+ StreamPeerTLS for https, certificate verified).
## One keep-alive connection is reused for all requests of a sync run and re-opened when the server closes it.
## A request whose answer was lost on a reused connection is sent once more; for the non-idempotent MOVE a 404 on that
## second attempt means the first one already moved it (checked with PROPFIND on the destination) -> reported as done.
## Supports Content-Length, chunked transfer encoding and close-delimited bodies; Basic and Digest authentication
## (RFC 7616: MD5, MD5-sess, SHA-256, SHA-256-sess, qop=auth; the challenge is kept for the connection, nonce-count
## incremented, a stale nonce is renewed without a new password). A trusted certificate (PEM) can be set for servers
## with a self-signed certificate: it then is the ONLY trust anchor for this server, the host name is still checked.
##
## BLOCKING: every call waits for the network. Use it on a worker thread only (WebDavProvider is `threaded`).
## Identifies honestly with the app's User-Agent (core/http.gd).

const USER_AGENT: String = preload("res://core/http.gd").USER_AGENT
const MONTHS := {"jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12}
const MAX_BODY := 64 * 1024 * 1024
const QUIT_MS := 4000                    # what the running requests get when the app quits (quitting waits for them)

var scheme := "https"
var host := ""
var port := 443
## Percent-encoded path of the root collection, always ending with "/".
var base_path := "/"
var user := ""
var password := ""
var timeout_ms := 30000
## Statistics (tests, log): number of TCP connections opened, requests per method.
var connections := 0
var stats: Dictionary = {}
## PEM text of a certificate the user trusts for this server (self-signed / own CA); "" = the system's CAs.
var trusted_pem := ""
## "basic" | "digest" — the scheme used for the last request (tests, log).
var auth_scheme := "basic"

var _digest: Dictionary = {}             # the server's Digest challenge {realm, nonce, opaque, algorithm, qop}
var _nc := 0
var _basic := false                      # the server asked for Basic
## host:port -> "basic" | "digest": what a server asked for earlier in this app session (saves the first 401).
static var _auth_known: Dictionary = {}

var _tcp: StreamPeerTCP
var _tls: StreamPeerTLS
var _peer: StreamPeer
var _url_error := ""
var _quit_at := 0                        # when this client saw that the app quits
var _resent := false                     # the last _send() had to send its request a second time


## url: "https://cloud.example.com/remote.php/dav/files/me/Table Imp" (spaces / umlauts may be unencoded).
func _init(url: String = "", login: String = "", secret: String = "") -> void:
	user = login
	password = secret
	if not url.is_empty():
		var u := parse_url(url)
		if not u["ok"]:
			_url_error = str(u["error"])
			return
		scheme = u["scheme"]
		host = u["host"]
		port = u["port"]
		base_path = u["path"]
		if user.is_empty():
			user = str(u["user"])


func url_error() -> String:
	return _url_error


# ================================================================ URL helpers (static, pure)

## -> {ok, error, scheme, host, port, path (percent-encoded, ends with "/"), user}
static func parse_url(url: String) -> Dictionary:
	var u := url.strip_edges()
	var out := {"ok": false, "error": "", "scheme": "", "host": "", "port": 0, "path": "/", "user": ""}
	var sep := u.find("://")
	if sep < 0:
		out["error"] = I18n.t("The address must start with https://")
		return out
	var sch := u.substr(0, sep).to_lower()
	if sch != "https" and sch != "http":
		out["error"] = I18n.t("The address must start with https://")
		return out
	var sp := split_userinfo(u)                # the same split as the one that cleans the stored address
	out["user"] = sp["user"]
	var rest := str(sp["url"]).substr(sep + 3)
	var slash := rest.find("/")
	var authority := rest if slash < 0 else rest.substr(0, slash)
	var path := "/" if slash < 0 else rest.substr(slash)
	for ch in ["?", "#"]:
		var q := path.find(ch)
		if q >= 0:
			path = path.substr(0, q)
		var qa := authority.find(ch)           # "https://host?x" (no path): the user info is already gone here
		if qa >= 0:
			authority = authority.substr(0, qa)
	var h := authority
	var p := 443 if sch == "https" else 80
	var colon := authority.rfind(":")
	if colon > 0 and not authority.ends_with("]"):
		h = authority.substr(0, colon)
		var ps := authority.substr(colon + 1)
		if not ps.is_valid_int():
			out["error"] = I18n.t("Invalid port in the address.")
			return out
		p = ps.to_int()
	if h.is_empty():
		out["error"] = I18n.t("The address has no server name.")
		return out
	out["ok"] = true
	out["scheme"] = sch
	out["host"] = h.to_lower()
	out["port"] = p
	out["path"] = encode_path(path.uri_file_decode(), true)
	return out


## Percent-encode every segment of a decoded path ("a b/Ü.md" -> "a%20b/%C3%9C.md").
static func encode_path(decoded: String, as_dir: bool = false) -> String:
	var segs := PackedStringArray()
	for s in decoded.split("/", false):
		segs.append(s.uri_encode())
	var lead := "/" if decoded.begins_with("/") else ""
	var p := lead + "/".join(segs)
	if as_dir and not p.ends_with("/"):
		p += "/"
	return p if not p.is_empty() else "/"


## True for loopback / private-network hosts (plain http is tolerated there, e.g. a NAS at home): "localhost",
## mDNS names (*.local), ::1 and REAL IPv4 literals in 127/8, 10/8, 172.16/12, 192.168/16, 169.254/16.
## Names that only look like an address ("10.example.com") are public hosts.
static func is_local_host(h: String) -> bool:
	var host := h.strip_edges().to_lower().trim_suffix(".")
	if host == "localhost" or host == "::1" or host == "[::1]":
		return true
	if host.ends_with(".local") and host.length() > 6:
		return true
	var ip := ipv4(host)
	if ip.is_empty():
		return false
	return ip[0] == 127 or ip[0] == 10 or (ip[0] == 192 and ip[1] == 168) or (ip[0] == 172 and ip[1] >= 16 and ip[1] <= 31) or (ip[0] == 169 and ip[1] == 254)


## "192.168.1.20" -> [192, 168, 1, 20]; [] when the text is not a dotted-quad IPv4 address.
static func ipv4(text: String) -> PackedInt32Array:
	var parts := text.split(".")
	if parts.size() != 4:
		return PackedInt32Array()
	var out := PackedInt32Array()
	for p in parts:
		if p.is_empty() or p.length() > 3 or not p.is_valid_int() or p.contains("+") or p.contains("-"):
			return PackedInt32Array()
		var v := p.to_int()
		if v < 0 or v > 255:
			return PackedInt32Array()
		out.append(v)
	return out


## Splits the user info off an address: "https://anna:pw@host/dav" -> {url: "https://host/dav", user: "anna",
## password: "pw"}. A password must never be stored with the address (it belongs into the keychain).
## parse_url uses the same split, so an address the client reads with user info is always cleaned: the authority
## ends at the first '/' and the user info at its LAST '@' (passwords typed with '#', '?' or '@' stay whole). A
## password with a '/' ("anna:pa/ss@host") leaves no valid "host:port" before the '/': then the first '@' after it ends it.
static func split_userinfo(url: String) -> Dictionary:
	var u := url.strip_edges()
	var out := {"url": u, "user": "", "password": ""}
	var sep := u.find("://")
	if sep < 0:
		return out
	var start := sep + 3
	var end := u.find("/", start)
	if end < 0:
		end = u.length()
	var auth := u.substr(start, end - start)
	var at := auth.rfind("@")
	if at < 0:
		var colon := auth.find(":")
		if colon >= 0 and not auth.begins_with("[") and not auth.substr(colon + 1).is_valid_int():
			var later := u.find("@", end)
			if later > 0:
				at = later - start
	if at < 0:
		return out
	var info := u.substr(start, at)
	var c := info.find(":")
	out["user"] = (info if c < 0 else info.substr(0, c)).uri_file_decode()
	out["password"] = "" if c < 0 else info.substr(c + 1).uri_file_decode()
	out["url"] = u.substr(0, start) + u.substr(start + at + 1)
	return out


## "Tue, 09 Dec 2026 10:15:00 GMT" -> unix seconds (0 if unparsable).
static func parse_http_date(s: String) -> int:
	var parts := s.strip_edges().replace(",", " ").split(" ", false)
	if parts.size() < 5:
		return 0
	var day := parts[1].to_int()
	var mon := int(MONTHS.get(parts[2].to_lower().substr(0, 3), 0))
	var year := parts[3].to_int()
	var time := parts[4]
	if mon == 0 or year < 1970 or time.count(":") != 2:
		return 0
	return int(Time.get_unix_time_from_datetime_string("%04d-%02d-%02dT%s" % [year, mon, day, time]))


## Absolute URL of a percent-encoded path on this server (Destination header of MOVE).
func absolute_url(encoded_path: String) -> String:
	var default_port := (scheme == "https" and port == 443) or (scheme == "http" and port == 80)
	return "%s://%s%s%s" % [scheme, host, "" if default_port else ":%d" % port, encoded_path]


## Full percent-encoded path of a decoded path relative to the root collection.
func path_of(rel: String, as_dir: bool = false) -> String:
	var r := rel.trim_prefix("/")
	if r.is_empty():
		return base_path
	return base_path + encode_path(r, as_dir)

# ================================================================ requests

## Send one request. path: percent-encoded absolute path (use path_of()). headers: {name: value}.
## -> {ok (2xx), code, headers (lower-case keys), body: PackedByteArray, error}
func request(method: String, path: String, headers: Dictionary = {}, body: PackedByteArray = PackedByteArray()) -> Dictionary:
	if not _url_error.is_empty():
		return _fail(_url_error)
	stats[method] = int(stats.get(method, 0)) + 1
	var res := _send(method, path, headers, body)
	# 401: answer the server's challenge — Digest when offered (a stale nonce is renewed without a new password),
	# otherwise Basic (sent without a challenge only over https, so a password never travels readable to a
	# Digest server in the home network)
	for attempt in 3:
		if int(res.get("code", 0)) != 401 or (user.is_empty() and password.is_empty()):
			break
		var www := str((res.get("headers", {}) as Dictionary).get("www-authenticate", ""))
		var ch := digest_challenge(www)
		if not ch.is_empty():
			var stale := str(ch.get("stale", "")).to_lower() == "true"
			if not _digest.is_empty() and not stale and (str(ch["nonce"]) == str(_digest.get("nonce", "")) or attempt > 0):
				break                                # answered once already: the password is wrong
			_digest = ch
			_nc = 0
			_auth_known[_host_key()] = "digest"
			res = _send(method, path, headers, body)
			continue
		if not _basic and _digest.is_empty() and www.to_lower().contains("basic"):
			_basic = true
			_auth_known[_host_key()] = "basic"
			res = _send(method, path, headers, body)
			continue
		break
	return res


## One request on the open (or a new) connection with the current authorization.
func _send(method: String, path: String, headers: Dictionary, body: PackedByteArray) -> Dictionary:
	var head := "%s %s HTTP/1.1\r\n" % [method, path]
	var default_port := (scheme == "https" and port == 443) or (scheme == "http" and port == 80)
	head += "Host: %s\r\n" % (host if default_port else "%s:%d" % [host, port])
	head += "User-Agent: %s\r\n" % USER_AGENT
	if not _digest.is_empty():
		_nc += 1
		auth_scheme = "digest"
		head += "Authorization: %s\r\n" % digest_header(_digest, user, password, method, path, _nc, Crypto.new().generate_random_bytes(12).hex_encode())
	elif (not user.is_empty() or not password.is_empty()) and _send_basic():
		auth_scheme = "basic"
		head += "Authorization: Basic %s\r\n" % Marshalls.utf8_to_base64("%s:%s" % [user, password])
	head += "Connection: keep-alive\r\n"
	if method != "GET" or not body.is_empty():
		head += "Content-Length: %d\r\n" % body.size()
	for k in headers:
		head += "%s: %s\r\n" % [k, headers[k]]
	head += "\r\n"
	var data := head.to_utf8_buffer()
	data.append_array(body)
	_resent = false
	for attempt in 2:
		var reused := _peer != null
		if not reused:
			var c := _connect()
			if not c.is_empty():
				return _fail(c)
		var err := _peer.put_data(data)
		if err != OK:
			close()
			if reused:
				continue                     # the server closed the idle keep-alive connection
			return _fail(I18n.t("Sending failed (%s).") % error_string(err))
		var res := _read_response(method == "HEAD")
		if res.get("_retry", false) and reused:
			close()
			_resent = true                       # the server may have done it already: the answer was lost
			continue
		res.erase("_retry")
		if _resent and method == "MOVE" and int(res.get("code", 0)) == 404:
			res = _moved_already(headers, res)
		return res
	return _fail(I18n.t("The server closed the connection."))


## A MOVE sent twice (lost answer) and answered 404 the second time: when the destination exists now, the first
## attempt did the move -> {ok, code 201}. Otherwise the 404 stands.
func _moved_already(headers: Dictionary, res: Dictionary) -> Dictionary:
	var dest := str(headers.get("Destination", ""))
	var k := dest.find("://")
	var path := dest.substr(dest.find("/", k + 3)) if k >= 0 and dest.find("/", k + 3) > 0 else dest
	if not path.begins_with("/"):
		return res
	var pf := _send("PROPFIND", path, {"Depth": "0", "Content-Type": "application/xml; charset=utf-8"}, PackedByteArray())
	if int(pf.get("code", 0)) == 207:
		return {"ok": true, "code": 201, "headers": {}, "body": PackedByteArray(), "error": "", "resent": true}
	return res

func _host_key() -> String:
	return "%s://%s:%d" % [scheme, host, port]


## Basic credentials without a challenge: over https (saves a round trip), or when this server asked for Basic.
func _send_basic() -> bool:
	if _basic:
		return true
	var known := str(_auth_known.get(_host_key(), ""))
	if known == "digest":
		return false
	return scheme == "https" or known == "basic"

# ---------------------------------------------------------------- Digest authentication (static, pure, testable)

const DIGEST_ALGORITHMS := ["MD5", "MD5-SESS", "SHA-256", "SHA-256-SESS"]


## Parses a (possibly comma-joined) WWW-Authenticate value into challenges [{scheme (lower case), params}].
static func parse_challenges(value: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var i := 0
	var n := value.length()
	var cur: Dictionary = {}
	while i < n:
		while i < n and (value[i] == " " or value[i] == "," or value[i] == "\t"):
			i += 1
		var start := i
		while i < n and not (value[i] in [" ", "=", ",", "\t"]):
			i += 1
		var token := value.substr(start, i - start)
		if token.is_empty():
			i += 1
			continue
		var j := i
		while j < n and value[j] == " ":
			j += 1
		if j < n and value[j] == "=" and not cur.is_empty():
			# auth-param: token = token / quoted-string
			i = j + 1
			while i < n and value[i] == " ":
				i += 1
			var val := ""
			if i < n and value[i] == "\"":
				i += 1
				while i < n and value[i] != "\"":
					if value[i] == "\\" and i + 1 < n:
						i += 1
					val += value[i]
					i += 1
				i += 1
			else:
				var vs := i
				while i < n and value[i] != ",":
					i += 1
				val = value.substr(vs, i - vs).strip_edges()
			(cur["params"] as Dictionary)[token.to_lower()] = val
		else:
			cur = {"scheme": token.to_lower(), "params": {}}
			out.append(cur)
	return out


## The strongest supported Digest challenge of a WWW-Authenticate value as {realm, nonce, opaque, algorithm, qop,
## stale} ({} when the server offers no usable Digest challenge). SHA-256 is preferred over MD5; only qop "auth"
## (or none) is used.
static func digest_challenge(www_authenticate: String) -> Dictionary:
	var best: Dictionary = {}
	for c in parse_challenges(www_authenticate):
		if c["scheme"] != "digest":
			continue
		var p: Dictionary = c["params"]
		var alg := str(p.get("algorithm", "MD5")).to_upper()
		if not DIGEST_ALGORITHMS.has(alg) or str(p.get("nonce", "")).is_empty():
			continue
		var qops := PackedStringArray()
		for q in str(p.get("qop", "")).split(","):
			qops.append(q.strip_edges().to_lower())
		if p.has("qop") and not qops.has("auth"):
			continue                                 # auth-int only: not supported
		var d := {"realm": str(p.get("realm", "")), "nonce": str(p["nonce"]), "opaque": str(p.get("opaque", "")),
			"algorithm": str(p.get("algorithm", "MD5")), "qop": "auth" if p.has("qop") else "", "stale": str(p.get("stale", ""))}
		if best.is_empty() or (alg.begins_with("SHA-256") and not str(best["algorithm"]).to_upper().begins_with("SHA-256")):
			best = d
	return best


static func _h(alg: String, text: String) -> String:
	return text.sha256_text() if alg.to_upper().begins_with("SHA-256") else text.md5_text()


## Authorization header value for one request (RFC 7616 §3.4).
static func digest_header(ch: Dictionary, login: String, secret: String, method: String, uri: String, nc: int, cnonce: String) -> String:
	var alg := str(ch.get("algorithm", "MD5"))
	var nonce := str(ch.get("nonce", ""))
	var ha1 := _h(alg, "%s:%s:%s" % [login, str(ch.get("realm", "")), secret])
	if alg.to_upper().ends_with("-SESS"):
		ha1 = _h(alg, "%s:%s:%s" % [ha1, nonce, cnonce])
	var ha2 := _h(alg, "%s:%s" % [method, uri])
	var ncs := "%08x" % nc
	var qop := str(ch.get("qop", ""))
	var response := _h(alg, "%s:%s:%s:%s:%s:%s" % [ha1, nonce, ncs, cnonce, qop, ha2]) if not qop.is_empty() else _h(alg, "%s:%s:%s" % [ha1, nonce, ha2])
	var q := func(v: String) -> String: return "\"%s\"" % v.replace("\\", "\\\\").replace("\"", "\\\"")
	var parts := PackedStringArray(["username=" + q.call(login), "realm=" + q.call(str(ch.get("realm", ""))), "nonce=" + q.call(nonce),
		"uri=" + q.call(uri), "algorithm=" + alg, "response=" + q.call(response)])
	if not str(ch.get("opaque", "")).is_empty():
		parts.append("opaque=" + q.call(str(ch["opaque"])))
	if not qop.is_empty():
		parts.append_array(PackedStringArray(["qop=" + qop, "nc=" + ncs, "cnonce=" + q.call(cnonce)]))
	return "Digest " + ", ".join(parts)


func close() -> void:
	if _tls != null:
		_tls.disconnect_from_stream()
	if _tcp != null:
		_tcp.disconnect_from_host()
	_tls = null
	_tcp = null
	_peer = null


func _fail(message: String, code: int = 0) -> Dictionary:
	return {"ok": false, "code": code, "headers": {}, "body": PackedByteArray(), "error": message}


## Opens the connection. Returns "" or an error message.
func _connect() -> String:
	close()
	connections += 1
	_tcp = StreamPeerTCP.new()
	var err := _tcp.connect_to_host(host, port)
	if err != OK:
		_tcp = null
		return I18n.t("Server not reachable: %s") % host
	var deadline := Time.get_ticks_msec() + timeout_ms
	while true:
		_tcp.poll()
		var st := _tcp.get_status()
		if st == StreamPeerTCP.STATUS_CONNECTED:
			break
		if st == StreamPeerTCP.STATUS_ERROR or st == StreamPeerTCP.STATUS_NONE or _late(deadline):
			close()
			return I18n.t("Server not reachable: %s") % host
		OS.delay_msec(2)
	if scheme != "https":
		_peer = _tcp
		return ""
	_tls = StreamPeerTLS.new()
	err = _tls.connect_to_stream(_tcp, host, tls_options())
	if err != OK:
		close()
		return I18n.t("Secure connection to %s failed.") % host
	while true:
		_tls.poll()
		var ts := _tls.get_status()
		if ts == StreamPeerTLS.STATUS_CONNECTED:
			break
		if ts == StreamPeerTLS.STATUS_ERROR_HOSTNAME_MISMATCH:
			close()
			return I18n.t("The certificate of %s does not match the server name.") % host
		if ts == StreamPeerTLS.STATUS_ERROR or ts == StreamPeerTLS.STATUS_DISCONNECTED or _late(deadline):
			close()
			if trusted_pem.strip_edges().is_empty():
				return I18n.t("Secure connection to %s failed – the certificate is not trusted. For a self-signed certificate, choose it under “Self-signed certificate” in the target settings.") % host
			return I18n.t("Secure connection to %s failed – the server does not use the trusted certificate of this target.") % host
		OS.delay_msec(2)
	_peer = _tls
	return ""


## TLS options: the system's CAs, or ONLY the trusted certificate of this target (host name still verified).
func tls_options() -> TLSOptions:
	if not trusted_pem.contains("-----BEGIN CERTIFICATE-----"):
		return TLSOptions.client()
	var cert := X509Certificate.new()
	if cert.load_from_string(trusted_pem) != OK:
		return TLSOptions.client()
	return TLSOptions.client(cert)


func _poll() -> void:
	if _tls != null:
		_tls.poll()
	elif _tcp != null:
		_tcp.poll()


func _open() -> bool:
	if _tls != null:
		return _tls.get_status() == StreamPeerTLS.STATUS_CONNECTED
	return _tcp != null and _tcp.get_status() == StreamPeerTCP.STATUS_CONNECTED


## True when `deadline` has passed; when the app quits all requests together have QUIT_MS left.
func _late(deadline: int) -> bool:
	var now := Time.get_ticks_msec()
	if Store.quitting():
		if _quit_at == 0:
			_quit_at = now
		return now > mini(deadline, _quit_at + QUIT_MS)
	return now > deadline


## Reads more bytes into buf. false = connection closed or timed out (nothing appended).
func _fill(buf: PackedByteArray, deadline: int) -> bool:
	while true:
		_poll()
		if not _open():
			return false                         # closed by the server (Godot reports EOF only without pending data)
		var n := _peer.get_available_bytes()
		if n > 0:
			var r: Array = _peer.get_partial_data(n)
			if int(r[0]) != OK:
				return false
			buf.append_array(r[1])
			return true
		if not _open() or _late(deadline):
			return false
		OS.delay_msec(1)
	return false


func _read_response(head_only: bool) -> Dictionary:
	var deadline := Time.get_ticks_msec() + timeout_ms
	var buf := PackedByteArray()
	while true:
		var hend := find_header_end(buf)
		while hend < 0:
			if not _fill(buf, deadline):
				close()
				if buf.is_empty():
					var r := _fail(I18n.t("The server did not answer (timeout)."))
					r["_retry"] = true
					return r
				return _fail(I18n.t("Incomplete answer from the server."))
			hend = find_header_end(buf)
			if hend < 0 and buf.size() > 256 * 1024:
				close()
				return _fail(I18n.t("Invalid answer from the server."))
		var head := parse_head(buf.slice(0, hend).get_string_from_utf8())
		if head.is_empty():
			close()
			return _fail(I18n.t("Invalid answer from the server."))
		var code: int = head["code"]
		if code >= 100 and code < 200:
			buf = buf.slice(hend + 4)              # interim answer ("100 Continue"): the real one follows
			continue
		return _read_body(head, buf.slice(hend + 4), head_only, deadline)
	return _fail(I18n.t("Invalid answer from the server."))


func _read_body(head: Dictionary, body: PackedByteArray, head_only: bool, deadline: int) -> Dictionary:
	var code: int = head["code"]
	var hdrs: Dictionary = head["headers"]
	var keep := not str(hdrs.get("connection", "")).to_lower().contains("close") and str(head["version"]) != "HTTP/1.0"
	if head_only or code == 204 or code == 304:
		body = PackedByteArray()
	elif str(hdrs.get("transfer-encoding", "")).to_lower().contains("chunked"):
		while true:
			if _ends_chunked(body):
				var dec := decode_chunked(body)
				if dec["done"]:
					body = dec["body"]
					break
			if body.size() > MAX_BODY or not _fill(body, deadline):
				close()
				return _fail(I18n.t("Incomplete answer from the server."))
	elif hdrs.has("content-length"):
		var want := str(hdrs["content-length"]).to_int()
		if want > MAX_BODY:
			close()
			return _fail(I18n.t("The answer of the server is too large."))
		while body.size() < want:
			if not _fill(body, deadline):
				close()
				return _fail(I18n.t("Incomplete answer from the server."))
		if body.size() > want:
			body = body.slice(0, want)
	else:
		while body.size() <= MAX_BODY and _fill(body, deadline):
			pass
		keep = false
	if not keep:
		close()
	var ok := code >= 200 and code < 300
	return {"ok": ok, "code": code, "headers": hdrs, "body": body, "error": "" if ok else "HTTP %d" % code}


## Cheap pre-check before decoding a chunked body: it can only be complete when it ends with CRLF CRLF.
static func _ends_chunked(b: PackedByteArray) -> bool:
	var n := b.size()
	return n >= 5 and b[n - 4] == 13 and b[n - 3] == 10 and b[n - 2] == 13 and b[n - 1] == 10

# ================================================================ parsing (static, pure, testable)

## Index of "\r\n\r\n" in buf (-1 if missing).
static func find_header_end(buf: PackedByteArray) -> int:
	var n := buf.size()
	for i in range(0, n - 3):
		if buf[i] == 13 and buf[i + 1] == 10 and buf[i + 2] == 13 and buf[i + 3] == 10:
			return i
	return -1


## "HTTP/1.1 207 Multi-Status\r\nA: b…" -> {version, code, headers} ({} if invalid).
static func parse_head(text: String) -> Dictionary:
	var lines := text.split("\r\n")
	if lines.is_empty():
		return {}
	var status := lines[0].split(" ", false)
	if status.size() < 2 or not status[0].begins_with("HTTP/") or not status[1].is_valid_int():
		return {}
	var hdrs := {}
	for k in range(1, lines.size()):
		var idx := lines[k].find(":")
		if idx > 0:
			var key := lines[k].substr(0, idx).strip_edges().to_lower()
			var value := lines[k].substr(idx + 1).strip_edges()
			hdrs[key] = value if not hdrs.has(key) else "%s, %s" % [hdrs[key], value]
	return {"version": status[0], "code": status[1].to_int(), "headers": hdrs}


## Decode a chunked body. -> {done: bool, body: PackedByteArray}
static func decode_chunked(data: PackedByteArray) -> Dictionary:
	var out := PackedByteArray()
	var i := 0
	var n := data.size()
	while true:
		var le := _find_crlf(data, i)
		if le < 0:
			return {"done": false, "body": out}
		var size_line := data.slice(i, le).get_string_from_ascii().get_slice(";", 0).strip_edges()
		if not size_line.is_valid_hex_number(false):
			return {"done": true, "body": out}           # garbage: give up with what we have
		var size := size_line.hex_to_int()
		i = le + 2
		if size == 0:
			# trailers until an empty line
			while true:
				var te := _find_crlf(data, i)
				if te < 0:
					return {"done": false, "body": out}
				if te == i:
					return {"done": true, "body": out}
				i = te + 2
		if i + size + 2 > n:
			return {"done": false, "body": out}
		out.append_array(data.slice(i, i + size))
		i += size + 2
	return {"done": false, "body": out}


static func _find_crlf(data: PackedByteArray, from: int) -> int:
	for k in range(from, data.size() - 1):
		if data[k] == 13 and data[k + 1] == 10:
			return k
	return -1


## PROPFIND multistatus body -> [{href (decoded path, no scheme/host), collection, etag, mtime, length, status}]
static func parse_multistatus(body: PackedByteArray) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if body.is_empty():
		return out
	var xp := XMLParser.new()
	if xp.open_buffer(body) != OK:
		return out
	var cur: Dictionary = {}
	var field := ""
	var in_rt := false
	var prop_status_ok := true
	var in_propstat := false
	var pending: Dictionary = {}          # properties of the current propstat (applied when its status is 2xx)
	while xp.read() == OK:
		var t := xp.get_node_type()
		if t == XMLParser.NODE_ELEMENT:
			var name := xp.get_node_name().get_slice(":", xp.get_node_name().count(":")).to_lower()
			match name:
				"response":
					cur = {"href": "", "collection": false, "etag": "", "mtime": 0, "length": 0, "status": 200}
				"propstat":
					pending = {}
					prop_status_ok = true
					in_propstat = true
				"resourcetype":
					in_rt = not xp.is_empty()
				"collection":
					if in_rt:
						pending["collection"] = true
				"href", "getetag", "getlastmodified", "getcontentlength", "status":
					field = name if not xp.is_empty() else ""
				_:
					field = ""
		elif t == XMLParser.NODE_ELEMENT_END:
			var ename := xp.get_node_name().get_slice(":", xp.get_node_name().count(":")).to_lower()
			match ename:
				"resourcetype":
					in_rt = false
				"propstat":
					if prop_status_ok and not cur.is_empty():
						cur.merge(pending, true)
					pending = {}
					in_propstat = false
				"response":
					if not cur.is_empty() and not str(cur["href"]).is_empty():
						out.append(cur)
					cur = {}
			field = ""
		elif (t == XMLParser.NODE_TEXT or t == XMLParser.NODE_CDATA) and not field.is_empty() and not cur.is_empty():
			var v := _xml_text(xp.get_node_data()).strip_edges()
			match field:
				"href":
					cur["href"] = _href_path(v)
				"getetag":
					pending["etag"] = v
				"getlastmodified":
					pending["mtime"] = parse_http_date(v)
				"getcontentlength":
					pending["length"] = v.to_int()
				"status":
					# inside <propstat> it qualifies that propstat's properties; directly in <response> the whole entry
					var code := v.get_slice(" ", 1).to_int()
					if in_propstat:
						prop_status_ok = code >= 200 and code < 300
					else:
						cur["status"] = code
			field = ""
	return out


static func _xml_text(s: String) -> String:
	if not s.contains("&"):
		return s
	return s.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&apos;", "'").replace("&#39;", "'").replace("&amp;", "&")


## href (absolute URL or path, percent-encoded) -> decoded path.
static func _href_path(href: String) -> String:
	var h := href
	var sep := h.find("://")
	if sep >= 0:
		var slash := h.find("/", sep + 3)
		h = "/" if slash < 0 else h.substr(slash)
	return h.uri_file_decode()
