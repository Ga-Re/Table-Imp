class_name HttpHops
extends RefCounted
## One HTTP request whose redirects are followed by hand. Godot's HTTPRequest sends every header on to wherever a redirect
## leads, the access key too. Here a key stays with the server it was meant for: another server only gets harmless headers and
## never a request body, and no redirect leads from https back to http. (Files: market/dl_engine.gd has the same rules.)

const PLAIN: Array[String] = ["accept", "accept-language", "user-agent"]


## Main thread only (coroutine). opts: timeout (sec for all hops together, 0 = none), max_redirects (8), max_bytes (-1).
## -> {err (the request could not be started), result (HTTPRequest.Result), code, headers (lower-case keys), body}
static func request(parent: Node, url: String, headers: PackedStringArray, method: int, body: PackedByteArray, opts: Dictionary = {}) -> Dictionary:
	var limit := float(opts.get("timeout", 0.0))
	var ends := Time.get_ticks_msec() + int(limit * 1000.0)
	var hops := int(opts.get("max_redirects", 8))
	while true:
		var req := HTTPRequest.new()
		req.timeout = maxf(0.1, (ends - Time.get_ticks_msec()) / 1000.0) if limit > 0.0 else 0.0
		req.max_redirects = 0
		req.body_size_limit = int(opts.get("max_bytes", -1))
		req.use_threads = true
		parent.add_child(req)
		var err := req.request_raw(url, headers, method, body)
		if err != OK:
			req.queue_free()
			return {"err": err, "result": HTTPRequest.RESULT_REQUEST_FAILED, "code": 0, "headers": {}, "body": PackedByteArray()}
		var r: Array = await req.request_completed
		req.queue_free()
		var got := {}
		for line: String in r[2]:
			var i := line.find(":")
			if i > 0:
				got[line.substr(0, i).strip_edges().to_lower()] = line.substr(i + 1).strip_edges()
		var res := {"err": OK, "result": int(r[0]), "code": int(r[1]), "headers": got, "body": r[3]}
		if not MarketDlProto.is_redirect(int(r[1])) or not got.has("location"):
			return res
		res["result"] = HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED      # stays so when it is not followed
		var next := MarketDlProto.resolve_redirect(url, str(got["location"]))
		hops -= 1
		if hops < 0 or not MarketDlProto.redirect_allowed(url, next):
			return res
		if int(r[1]) == 303 and method != HTTPClient.METHOD_HEAD or int(r[1]) in [301, 302] and method == HTTPClient.METHOD_POST:
			method = HTTPClient.METHOD_GET
			body = PackedByteArray()
			headers = without(headers, ["content-type", "content-length"])
		if not same_server(url, next):
			if not method in [HTTPClient.METHOD_GET, HTTPClient.METHOD_HEAD]:
				return res
			headers = only(headers, PLAIN)
		url = next
	return {}


## May a key go along? The same host and port, or its step up from http to https.
static func same_server(from_url: String, to_url: String) -> bool:
	var a := MarketDlProto.parse_url(from_url)
	var b := MarketDlProto.parse_url(to_url)
	return a["host"] == b["host"] and (a["port"] == b["port"] or int(a["port"]) == 80 and int(b["port"]) == 443)


static func only(headers: PackedStringArray, names: Array) -> PackedStringArray:
	var out := PackedStringArray()
	for h in headers:
		if names.has(h.get_slice(":", 0).strip_edges().to_lower()):
			out.append(h)
	return out


static func without(headers: PackedStringArray, names: Array) -> PackedStringArray:
	var out := PackedStringArray()
	for h in headers:
		if not names.has(h.get_slice(":", 0).strip_edges().to_lower()):
			out.append(h)
	return out
