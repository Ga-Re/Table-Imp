extends Node
## Autoload `Http`: small awaitable HTTP client with per-host politeness delay.
##
##   var res := await Http.fetch("https://api.open5e.com/v2/spells/?limit=5")
##   if res.ok: var data = Http.json(res)
##
## Result: {ok: bool, code: int, headers: Dictionary (lower-case keys), body: PackedByteArray, error: String, url: String}
## For large / resumable file downloads use the `Downloads` autoload instead.

const USER_AGENT := "TableImp/0.1 (+https://github.com/Ga-Re/Table-Imp)"

var _host_next_ms: Dictionary = {}


## opts: method (HTTPClient.Method, default GET), headers (Array of "Key: Value"), body (String),
##       timeout (sec, default 30), min_interval_ms (per host, default 250), max_redirects (default 8)
func fetch(url: String, opts: Dictionary = {}) -> Dictionary:
	var host := _host_of(url)
	var interval: int = int(opts.get("min_interval_ms", 250))
	var now := Time.get_ticks_msec()
	var next_ok: int = int(_host_next_ms.get(host, 0))
	_host_next_ms[host] = maxi(now, next_ok) + interval
	if next_ok > now:
		await get_tree().create_timer((next_ok - now) / 1000.0).timeout

	var req := HTTPRequest.new()
	req.timeout = float(opts.get("timeout", 30.0))
	req.max_redirects = int(opts.get("max_redirects", 8))
	req.use_threads = true
	add_child(req)
	var headers := PackedStringArray(["User-Agent: " + USER_AGENT])
	for h in opts.get("headers", []):
		headers.append(str(h))
	var err := req.request(url, headers, int(opts.get("method", HTTPClient.METHOD_GET)), str(opts.get("body", "")))
	if err != OK:
		req.queue_free()
		return {"ok": false, "code": 0, "headers": {}, "body": PackedByteArray(), "error": error_string(err), "url": url}
	var r: Array = await req.request_completed
	req.queue_free()
	var hdrs := {}
	for line: String in r[2]:
		var idx := line.find(":")
		if idx > 0:
			hdrs[line.substr(0, idx).strip_edges().to_lower()] = line.substr(idx + 1).strip_edges()
	var code: int = r[1]
	var ok: bool = r[0] == HTTPRequest.RESULT_SUCCESS and code >= 200 and code < 400
	var error := ""
	if r[0] != HTTPRequest.RESULT_SUCCESS:
		error = I18n.t("Network error (%d)") % r[0]
	elif not ok:
		error = "HTTP %d" % code
	return {"ok": ok, "code": code, "headers": hdrs, "body": r[3], "error": error, "url": url}


func text(res: Dictionary) -> String:
	var body: PackedByteArray = res.get("body", PackedByteArray())
	return body.get_string_from_utf8()


## Parsed JSON body or null.
func json(res: Dictionary) -> Variant:
	var t := text(res)
	if t.is_empty():
		return null
	var j := JSON.new()
	if j.parse(t) != OK:
		return null
	return j.data


## Convenience: GET + parse. Returns null on any failure.
func get_json(url: String, opts: Dictionary = {}) -> Variant:
	var res := await fetch(url, opts)
	if not res.ok:
		return null
	return json(res)


func _host_of(url: String) -> String:
	var s := url
	var i := s.find("://")
	if i >= 0:
		s = s.substr(i + 3)
	i = s.find("/")
	if i >= 0:
		s = s.substr(0, i)
	return s.to_lower()
