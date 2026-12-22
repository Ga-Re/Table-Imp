class_name MarketDlEngine
extends RefCounted
## Download state machine for ONE job. Synchronous / blocking: run it on a worker thread.
## All side effects besides the files go through `env`, so tests drive it with a fake transport.
##
## Files:  <dest>.part        partial payload (appended on resume)
##         <dest>.part.json   sidecar {url, etag, last_modified, total}
##         <dest>             final file (renamed after length + checksum verification)
##
## env (all optional except make_transport):
##   make_transport: Callable() -> transport (see MarketHttpTransport)
##   stop:      Callable() -> String   "" | "pause" | "cancel"   (polled between chunks / sleeps and while connecting)
##   sleep:     Callable(ms: int)      default OS.delay_msec
##   progress:  Callable(bytes: int, total: int)   total -1 = unknown
##   phase:     Callable(name: String, info: String)   "downloading" | "waiting" | "verifying"
##   now_unix:  Callable() -> float
##   max_attempts: int (default 5), backoff_base_ms: int (default 1000), max_wait_s: int (default 600)
##
## Result: {state: "done"|"failed"|"paused"|"canceled", error, bytes, total, sha256, attempts,
##          redirects, final_url, suggested_filename, waited_ms, restarted, resumed_from}

const _HASH_CHUNK := 1048576


static func part_path(dest: String) -> String:
	return dest + ".part"


static func sidecar_path(dest: String) -> String:
	return dest + ".part.json"


static func run(job: Dictionary, env: Dictionary) -> Dictionary:
	var dest: String = str(job.get("dest", ""))
	var out := {
		"state": "failed", "error": "", "bytes": 0, "total": -1, "sha256": "", "attempts": 0,
		"redirects": 0, "final_url": str(job.get("url", "")), "suggested_filename": "",
		"waited_ms": 0, "restarted": false, "resumed_from": 0,
	}
	if dest.is_empty() or not MarketDlProto.parse_url(str(job.get("url", "")))["ok"]:
		out["error"] = I18n.t("Invalid URL")
		return out
	if not env.has("make_transport"):
		out["error"] = I18n.t("No transport")
		return out
	Store.ensure_dir(dest.get_base_dir())
	var max_attempts := int(env.get("max_attempts", 5))
	var failures := 0
	while true:
		var stop := _stop(env)
		if not stop.is_empty():
			return _stopped(out, stop, dest)
		out["attempts"] = int(out["attempts"]) + 1
		var before := int(out["bytes"])
		var r := _attempt(job, env, out)
		match str(r["result"]):
			"complete":
				break
			"stopped":
				return _stopped(out, str(r["stop"]), dest)
			"fatal":
				out["error"] = str(r["error"])
				return out
			"restart":
				# stale partial file was discarded; try again right away without penalty
				continue
		# retryable failure
		if int(out["bytes"]) > before:
			failures = 0          # progress was made: a flaky link must not exhaust the attempts
		failures += 1
		if failures >= max_attempts:
			out["error"] = str(r["error"])
			return out
		var wait_ms := MarketDlProto.backoff_ms(failures - 1, int(env.get("backoff_base_ms", 1000)))
		var ra := float(r.get("retry_after", -1.0))
		if ra >= 0.0:
			if ra > float(env.get("max_wait_s", 600)):
				out["error"] = I18n.t("%s – the server asks to wait %d s") % [r["error"], int(ra)]
				return out
			wait_ms = int(ra * 1000.0)
		_phase(env, "waiting", I18n.t("%s – retrying in %d s") % [r["error"], int(ceil(wait_ms / 1000.0))])
		out["waited_ms"] = int(out["waited_ms"]) + wait_ms
		var stop2 := _sleep(env, wait_ms)
		if not stop2.is_empty():
			return _stopped(out, stop2, dest)

	# ---- verify + finalize
	_phase(env, "verifying", "")
	var part := part_path(dest)
	var h := _hash_file(part, env)
	if h.has("stop"):
		return _stopped(out, str(h["stop"]), dest)
	if not str(h["error"]).is_empty():
		out["error"] = str(h["error"])
		return out
	out["sha256"] = str(h["sha256"])
	var expected := str(job.get("sha256", "")).strip_edges().to_lower().trim_prefix("sha256:")
	if not expected.is_empty() and expected != out["sha256"]:
		DirAccess.remove_absolute(part)
		DirAccess.remove_absolute(sidecar_path(dest))
		out["bytes"] = 0
		out["error"] = I18n.t("Checksum mismatch (file damaged or modified)")
		return out
	if FileAccess.file_exists(dest):
		DirAccess.remove_absolute(dest)
	var err := DirAccess.rename_absolute(part, dest)
	if err != OK:
		out["error"] = I18n.t("The file could not be saved (%s)") % error_string(err)
		return out
	DirAccess.remove_absolute(sidecar_path(dest))
	out["state"] = "done"
	return out


## One request (following redirects) + body transfer.
## -> {result: "complete"|"retry"|"fatal"|"stopped"|"restart", error, retry_after, stop}
static func _attempt(job: Dictionary, env: Dictionary, out: Dictionary) -> Dictionary:
	var url := str(job["url"])
	var dest := str(job["dest"])
	var part := part_path(dest)
	var side_path := sidecar_path(dest)

	# ---- resume state
	var offset := 0
	var validator := ""
	var known_total := -1
	var side: Variant = Store.read_json(side_path, {})
	if FileAccess.file_exists(part) and side is Dictionary and str((side as Dictionary).get("url", "")) == url:
		offset = _file_size(part)
		validator = MarketDlProto.validator_of(str(side.get("etag", "")), str(side.get("last_modified", "")))
		known_total = int(side.get("total", -1))
	elif FileAccess.file_exists(part):
		DirAccess.remove_absolute(part)
	out["bytes"] = offset
	out["resumed_from"] = offset
	if offset > 0 and known_total > 0 and offset == known_total:
		out["total"] = known_total
		return {"result": "complete"}         # interrupted during verification: nothing left to fetch

	# ---- request, following redirects manually
	var extra: Array = job.get("headers", [])
	var cur := url
	var transport: Variant = null
	var resp := {}
	var hops := 0
	while true:
		transport = (env["make_transport"] as Callable).call()
		if transport is MarketHttpTransport and env.has("stop"):
			(transport as MarketHttpTransport).stop = env["stop"]
		resp = transport.request(cur, MarketDlProto.build_headers(extra, offset, validator))
		if not bool(resp.get("ok", false)):
			transport.close()
			var asked := _stop(env)
			if not asked.is_empty():
				return {"result": "stopped", "stop": asked}
			return {"result": "retry", "error": str(resp.get("error", I18n.t("Network error")))}
		var code0 := int(resp["code"])
		if not MarketDlProto.is_redirect(code0):
			break
		transport.close()
		var loc := str((resp["headers"] as Dictionary).get("location", ""))
		var next := MarketDlProto.resolve_redirect(cur, loc)
		if next.is_empty():
			return {"result": "fatal", "error": I18n.t("Redirect without a target (HTTP %d)") % code0}
		if not MarketDlProto.redirect_allowed(cur, next):
			return {"result": "fatal", "error": I18n.t("Insecure redirect (https → http) refused")}
		hops += 1
		out["redirects"] = int(out["redirects"]) + 1
		if hops > MarketDlProto.MAX_REDIRECTS:
			return {"result": "fatal", "error": I18n.t("Too many redirects")}
		if MarketDlProto.host_of(next) != MarketDlProto.host_of(cur):
			extra = []            # never leak API keys / auth headers to another host
		cur = next
	out["final_url"] = cur

	var code := int(resp["code"])
	var headers: Dictionary = resp["headers"]
	var etag := str(headers.get("etag", ""))
	var last_mod := str(headers.get("last-modified", ""))
	var content_length := -1
	if str(headers.get("content-length", "")).is_valid_int():
		content_length = str(headers["content-length"]).to_int()
	var total := -1
	var append := false

	if code == 206:
		var cr := MarketDlProto.parse_content_range(str(headers.get("content-range", "")))
		if offset > 0 and cr["ok"] and int(cr["start"]) == offset:
			append = true
			total = int(cr["total"])
			if total < 0 and content_length >= 0:
				total = offset + content_length
		else:
			# server ignored / mangled our range: the partial file cannot be trusted
			transport.close()
			_discard(dest)
			out["bytes"] = 0
			out["restarted"] = true
			return {"result": "restart", "error": I18n.t("Invalid partial response")}
	elif code == 200:
		if offset > 0:
			out["restarted"] = true     # no range support or file changed (If-Range) -> from zero
		offset = 0
		total = content_length
	elif code == 416:
		transport.close()
		var cr2 := MarketDlProto.parse_content_range(str(headers.get("content-range", "")))
		var server_total := int(cr2["total"]) if cr2["ok"] else known_total
		if offset > 0 and server_total == offset:
			out["total"] = offset
			return {"result": "complete"}      # partial file already holds everything
		_discard(dest)
		out["bytes"] = 0
		if offset > 0:
			out["restarted"] = true
			return {"result": "restart", "error": I18n.t("Partial download invalid")}
		return {"result": "fatal", "error": "HTTP 416"}
	else:
		transport.close()
		var msg := "HTTP %d" % code
		if MarketDlProto.is_browser_only(code, headers):
			out["browser_only"] = true
			return {"result": "fatal", "error": I18n.t("The website only allows downloads in a browser (HTTP %d)") % code}
		if MarketDlProto.is_retryable(code):
			var now: float = (env["now_unix"] as Callable).call() if env.has("now_unix") else Time.get_unix_time_from_system()
			return {"result": "retry", "error": _http_error(code),
				"retry_after": MarketDlProto.parse_retry_after(str(headers.get("retry-after", "")), now)}
		if code == 401 or code == 403:
			msg = I18n.t("Access denied (HTTP %d) – sign-in in the browser required?") % code
		elif code == 404 or code == 410:
			msg = I18n.t("File not found (HTTP %d)") % code
		return {"result": "fatal", "error": msg}

	out["suggested_filename"] = MarketDlProto.filename_from_disposition(str(headers.get("content-disposition", "")))
	out["total"] = total
	out["bytes"] = offset

	# ---- body
	var fa: FileAccess
	if append:
		fa = FileAccess.open(part, FileAccess.READ_WRITE)
		if fa != null:
			fa.seek_end()
	else:
		fa = FileAccess.open(part, FileAccess.WRITE)
	if fa == null:
		transport.close()
		return {"result": "fatal", "error": I18n.t("Target file not writable (%s)") % error_string(FileAccess.get_open_error())}
	Store.write_json(side_path, {"url": url, "etag": etag, "last_modified": last_mod, "total": total})
	_phase(env, "downloading", "")
	_progress(env, offset, total)

	var bytes := offset
	var failure := ""
	var stop := ""
	while true:
		stop = _stop(env)
		if not stop.is_empty():
			break
		var chunk: Dictionary = transport.read()
		var data: PackedByteArray = chunk.get("data", PackedByteArray())
		if not data.is_empty():
			fa.store_buffer(data)
			if fa.get_error() != OK:
				failure = I18n.t("Write error (disk full?)")
				fa.close()
				transport.close()
				out["bytes"] = bytes
				return {"result": "fatal", "error": failure}
			bytes += data.size()
			out["bytes"] = bytes
			_progress(env, bytes, total)
		if not str(chunk.get("error", "")).is_empty():
			failure = str(chunk["error"])
			break
		if bool(chunk.get("done", false)):
			break
	fa.close()
	transport.close()
	out["bytes"] = bytes
	if not stop.is_empty():
		return {"result": "stopped", "stop": stop}
	if failure.is_empty() and total >= 0 and bytes < total:
		failure = I18n.t("Connection closed prematurely")
	if total >= 0 and bytes > total:
		_discard(dest)
		out["bytes"] = 0
		return {"result": "retry", "error": I18n.t("Unexpected file size")}
	if not failure.is_empty():
		return {"result": "retry", "error": failure}
	if total < 0:
		out["total"] = bytes
	return {"result": "complete"}


static func _http_error(code: int) -> String:
	match code:
		429:
			return I18n.t("Too many requests (HTTP 429)")
		503:
			return I18n.t("Server overloaded (HTTP 503)")
	return I18n.t("Server error (HTTP %d)") % code


static func _discard(dest: String) -> void:
	DirAccess.remove_absolute(part_path(dest))
	DirAccess.remove_absolute(sidecar_path(dest))


static func _stopped(out: Dictionary, stop: String, dest: String) -> Dictionary:
	if stop == "cancel":
		_discard(dest)
		out["state"] = "canceled"
		out["bytes"] = 0
	else:
		out["state"] = "paused"
	out["error"] = ""
	return out


static func _stop(env: Dictionary) -> String:
	if env.has("stop"):
		return str((env["stop"] as Callable).call())
	return ""


## Sleeps in small slices so pause / cancel stay responsive. Returns the stop reason if interrupted.
static func _sleep(env: Dictionary, ms: int) -> String:
	var left := ms
	while left > 0:
		var stop := _stop(env)
		if not stop.is_empty():
			return stop
		var slice := mini(left, 200)
		if env.has("sleep"):
			(env["sleep"] as Callable).call(slice)
		else:
			OS.delay_msec(slice)
		left -= slice
	return ""


static func _progress(env: Dictionary, bytes: int, total: int) -> void:
	if env.has("progress"):
		(env["progress"] as Callable).call(bytes, total)


static func _phase(env: Dictionary, name: String, info: String) -> void:
	if env.has("phase"):
		(env["phase"] as Callable).call(name, info)


static func _file_size(path: String) -> int:
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return 0
	var n := fa.get_length()
	fa.close()
	return n


## Streaming SHA-256 of a file. -> {sha256, error} or {stop}
static func _hash_file(path: String, env: Dictionary) -> Dictionary:
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return {"sha256": "", "error": I18n.t("File not readable")}
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	var left := fa.get_length()
	while left > 0:
		var stop := _stop(env)
		if not stop.is_empty():
			fa.close()
			return {"stop": stop}
		var n := mini(left, _HASH_CHUNK)
		ctx.update(fa.get_buffer(n))
		left -= n
	fa.close()
	return {"sha256": ctx.finish().hex_encode(), "error": ""}


## SHA-256 of a file on disk ("" on failure). Convenience for callers outside the engine.
static func sha256_file(path: String) -> String:
	var r := _hash_file(path, {})
	return str(r.get("sha256", ""))
