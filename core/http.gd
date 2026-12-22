extends Node
## Autoload `Http`: small awaitable HTTP client with per-host politeness delay.
##
##   var res := await Http.fetch("https://api.open5e.com/v2/spells/?limit=5")
##   if res.ok: var data = Http.json(res)
##
## Result: {ok: bool, code: int, headers: Dictionary (lower-case keys), body: PackedByteArray, error: String, url: String}
## For large / resumable file downloads use the `Downloads` autoload instead.

const USER_AGENT := "TableImp/0.1 (+https://github.com/Ga-Re/Table-Imp)"

const INTERVAL_MS := 250                 # default between two calls of one host
const PICTURE_INTERVAL_MS := 40          # default for opts.picture
const BUSY_MS := 5000                    # pictures of a host that answered 429 wait this long when it names no time

var _host_next_ms: Dictionary = {}       # host -> ticks_msec of its next free call; "<host> pictures" for pictures


## opts: method (HTTPClient.Method, default GET), headers (Array of "Key: Value"), body (String),
##       timeout (sec, default 30), max_bytes (a larger answer is broken off: ok = false, too_large = true), min_interval_ms (per host, default 250), max_redirects (default 8),
##       picture (bool): a picture file, not an API call: a queue of its own per host with PICTURE_INTERVAL_MS, so pictures
##       and API calls do not wait for each other. After a 429 the pictures of that host pause (Retry-After, else BUSY_MS).
func fetch(url: String, opts: Dictionary = {}) -> Dictionary:
	var host := _host_of(url)
	var picture := bool(opts.get("picture", false))
	var lane := host + " pictures" if picture else host
	var interval: int = int(opts.get("min_interval_ms", PICTURE_INTERVAL_MS if picture else INTERVAL_MS))
	var now := Time.get_ticks_msec()
	var next_ok: int = int(_host_next_ms.get(lane, 0))
	_host_next_ms[lane] = maxi(now, next_ok) + interval
	if next_ok > now:
		await get_tree().create_timer((next_ok - now) / 1000.0).timeout

	var req := HTTPRequest.new()
	req.timeout = float(opts.get("timeout", 30.0))
	req.max_redirects = int(opts.get("max_redirects", 8))
	req.body_size_limit = int(opts.get("max_bytes", -1))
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
	if code == 429:
		var after := str(hdrs.get("retry-after", ""))
		var wait_ms := clampi(int(after), BUSY_MS / 1000, 60) * 1000 if after.is_valid_int() else BUSY_MS
		var pics := host + " pictures"
		_host_next_ms[pics] = maxi(int(_host_next_ms.get(pics, 0)), Time.get_ticks_msec() + wait_ms)
	var ok: bool = r[0] == HTTPRequest.RESULT_SUCCESS and code >= 200 and code < 400
	var error := ""
	if r[0] != HTTPRequest.RESULT_SUCCESS:
		error = I18n.t("Network error (%d)") % r[0]
	elif not ok:
		error = "HTTP %d" % code
	return {"ok": ok, "code": code, "headers": hdrs, "body": r[3], "error": error, "url": url,
		"too_large": r[0] == HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED}


## How long a picture of this host would wait now (ms); 0 = at once. For queues that prefer a free host.
func picture_wait_ms(url: String) -> int:
	return maxi(0, int(_host_next_ms.get(_host_of(url) + " pictures", 0)) - Time.get_ticks_msec())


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
