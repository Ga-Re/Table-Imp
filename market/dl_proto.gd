class_name MarketDlProto
extends RefCounted
## Pure HTTP helper functions for the download manager (no IO, fully unit-testable):
## URL parsing, redirect resolution, Range / Content-Range, Retry-After, backoff, file names.

const USER_AGENT := "TableImp/0.1 (+https://github.com/Ga-Re/Table-Imp)"
const MAX_REDIRECTS := 8
const _MONTHS := ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]


## {ok, scheme, host, port, path (with query), tls}
static func parse_url(url: String) -> Dictionary:
	var out := {"ok": false, "scheme": "", "host": "", "port": 0, "path": "/", "tls": false}
	var i := url.find("://")
	if i <= 0:
		return out
	var scheme := url.substr(0, i).to_lower()
	if scheme != "http" and scheme != "https":
		return out
	var rest := url.substr(i + 3)
	var frag := rest.find("#")
	if frag >= 0:
		rest = rest.substr(0, frag)
	var cut := rest.length()
	for ch in ["/", "?"]:
		var p := rest.find(ch)
		if p >= 0 and p < cut:
			cut = p
	var authority := rest.substr(0, cut)
	var path := rest.substr(cut)
	if path.is_empty():
		path = "/"
	elif path.begins_with("?"):
		path = "/" + path
	var at := authority.rfind("@")
	if at >= 0:
		authority = authority.substr(at + 1)
	var host := authority
	var port := 443 if scheme == "https" else 80
	if authority.begins_with("["):
		var close := authority.find("]")
		if close < 0:
			return out
		host = authority.substr(0, close + 1)
		var tail := authority.substr(close + 1)
		if tail.begins_with(":") and tail.substr(1).is_valid_int():
			port = tail.substr(1).to_int()
	else:
		var colon := authority.rfind(":")
		if colon >= 0:
			var ps := authority.substr(colon + 1)
			if not ps.is_valid_int():
				return out
			port = ps.to_int()
			host = authority.substr(0, colon)
	if host.is_empty():
		return out
	out["ok"] = true
	out["scheme"] = scheme
	out["host"] = host.to_lower()
	out["port"] = port
	out["path"] = path.replace(" ", "%20")
	out["tls"] = scheme == "https"
	return out


static func host_of(url: String) -> String:
	return str(parse_url(url)["host"])


static func origin_of(url: String) -> String:
	var u := parse_url(url)
	if not u["ok"]:
		return ""
	var default_port := 443 if u["tls"] else 80
	var o := "%s://%s" % [u["scheme"], u["host"]]
	if int(u["port"]) != default_port:
		o += ":%d" % int(u["port"])
	return o


static func is_redirect(code: int) -> bool:
	return code == 301 or code == 302 or code == 303 or code == 307 or code == 308


## Absolute URL for a Location header relative to the URL that produced it.
## Handles absolute, protocol-relative (//host/x), root-relative (/x), query-only (?x) and
## path-relative (x, ../x) locations.
static func resolve_redirect(base: String, location: String) -> String:
	var loc := location.strip_edges()
	if loc.is_empty():
		return ""
	if loc.begins_with("http://") or loc.begins_with("https://"):
		return loc
	var u := parse_url(base)
	if not u["ok"]:
		return ""
	if loc.begins_with("//"):
		return "%s:%s" % [u["scheme"], loc]
	var origin := origin_of(base)
	if loc.begins_with("/"):
		return origin + loc
	var path := str(u["path"])
	var q := path.find("?")
	var path_only := path if q < 0 else path.substr(0, q)
	if loc.begins_with("?"):
		return origin + path_only + loc
	var dir := path_only.substr(0, path_only.rfind("/") + 1)
	var loc_q := ""
	var lq := loc.find("?")
	if lq >= 0:
		loc_q = loc.substr(lq)
		loc = loc.substr(0, lq)
	var segs: Array[String] = []
	for s in (dir + loc).split("/"):
		if s == "..":
			if not segs.is_empty():
				segs.pop_back()
		elif s != "." and not s.is_empty():
			segs.append(s)
	var joined := "/" + "/".join(PackedStringArray(segs))
	if loc.ends_with("/") and not joined.ends_with("/"):
		joined += "/"
	return origin + joined + loc_q


## Never follow a downgrade from https to plain http.
static func redirect_allowed(from_url: String, to_url: String) -> bool:
	var a := parse_url(from_url)
	var b := parse_url(to_url)
	if not b["ok"]:
		return false
	return not (a["tls"] and not b["tls"])


## "bytes 100-999/1000" -> {ok, start, end, total}; "bytes */1000" -> start = -1; unknown total = -1.
static func parse_content_range(value: String) -> Dictionary:
	var out := {"ok": false, "start": -1, "end": -1, "total": -1}
	var v := value.strip_edges().to_lower()
	if not v.begins_with("bytes"):
		return out
	v = v.substr(5).strip_edges().trim_prefix("=").strip_edges()
	var slash := v.find("/")
	if slash < 0:
		return out
	var range_s := v.substr(0, slash).strip_edges()
	var total_s := v.substr(slash + 1).strip_edges()
	if total_s.is_valid_int():
		out["total"] = total_s.to_int()
	elif total_s != "*":
		return out
	if range_s == "*":
		out["ok"] = true
		return out
	var dash := range_s.find("-")
	if dash <= 0:
		return out
	var a := range_s.substr(0, dash)
	var b := range_s.substr(dash + 1)
	if not a.is_valid_int() or not b.is_valid_int():
		return out
	out["start"] = a.to_int()
	out["end"] = b.to_int()
	out["ok"] = out["end"] >= out["start"]
	return out


## Seconds to wait from a Retry-After header (delta seconds or HTTP date). -1 when absent/invalid.
static func parse_retry_after(value: String, now_unix: float) -> float:
	var v := value.strip_edges()
	if v.is_empty():
		return -1.0
	if v.is_valid_int():
		return maxf(0.0, float(v.to_int()))
	var t := parse_http_date(v)
	if t < 0:
		return -1.0
	return maxf(0.0, float(t) - now_unix)


## "Wed, 21 Oct 2015 07:28:00 GMT" -> unix time, -1 if not parseable.
static func parse_http_date(value: String) -> int:
	var v := value.strip_edges()
	var comma := v.find(",")
	if comma >= 0:
		v = v.substr(comma + 1).strip_edges()
	var parts := v.replace("-", " ").split(" ", false)
	if parts.size() < 4:
		return -1
	if not parts[0].is_valid_int() or not parts[2].is_valid_int():
		return -1
	var month := _MONTHS.find(parts[1].to_lower().substr(0, 3)) + 1
	if month <= 0:
		return -1
	var hms := parts[3].split(":")
	if hms.size() < 2:
		return -1
	var year := parts[2].to_int()
	if year < 100:
		year += 2000 if year < 70 else 1900
	return int(Time.get_unix_time_from_datetime_dict({
		"year": year, "month": month, "day": parts[0].to_int(),
		"hour": hms[0].to_int(), "minute": hms[1].to_int(), "second": hms[2].to_int() if hms.size() > 2 else 0,
	}))


## Exponential backoff: base * 2^attempt, capped. attempt starts at 0.
static func backoff_ms(attempt: int, base_ms: int = 1000, cap_ms: int = 60000) -> int:
	var a := clampi(attempt, 0, 20)
	return mini(cap_ms, base_ms * (1 << a))


## The server refuses non-browser clients (bot / hotlink protection such as Cloudflare): 401 / 403
## answered with an HTML page, or 429 / 503 with a Cloudflare challenge. Such files can only be
## fetched in the user's browser – never work around it (no faked User-Agent / Referer).
static func is_browser_only(code: int, headers: Dictionary) -> bool:
	var ctype := str(headers.get("content-type", "")).to_lower()
	var server := str(headers.get("server", "")).to_lower()
	var challenge := headers.has("cf-mitigated") or headers.has("cf-chl-bypass")
	var html := ctype.begins_with("text/html")
	if code == 401 or code == 403:
		return html or server.find("cloudflare") >= 0 or challenge
	if code == 429 or code == 503:
		return challenge or (html and server.find("cloudflare") >= 0)
	return false


## Transient HTTP status codes worth another attempt.
static func is_retryable(code: int) -> bool:
	return code == 408 or code == 425 or code == 429 or (code >= 500 and code <= 599)


## Request headers for a (possibly resumed) download. `validator` = ETag or Last-Modified of the
## partial file; with it the server answers 206 only when the file is unchanged (If-Range).
static func build_headers(extra: Array, offset: int, validator: String) -> PackedStringArray:
	var h := PackedStringArray(["User-Agent: " + USER_AGENT, "Accept: */*", "Accept-Encoding: identity"])
	for e in extra:
		var line := str(e)
		if line.find(":") > 0 and not line.to_lower().begins_with("range:"):
			h.append(line)
	if offset > 0:
		h.append("Range: bytes=%d-" % offset)
		if not validator.is_empty():
			h.append("If-Range: " + validator)
	return h


## Strong validator for If-Range: strong ETag preferred, else Last-Modified. Weak ETags are not
## allowed in If-Range.
static func validator_of(etag: String, last_modified: String) -> String:
	if not etag.is_empty() and not etag.begins_with("W/"):
		return etag
	return last_modified


static func lower_headers(headers: Dictionary) -> Dictionary:
	var out := {}
	for k in headers:
		out[str(k).to_lower()] = str(headers[k])
	return out


## File name from a Content-Disposition header ("" if none).
static func filename_from_disposition(value: String) -> String:
	if value.is_empty():
		return ""
	var star := ""
	var plain := ""
	for raw in value.split(";"):
		var p := raw.strip_edges()
		var eq := p.find("=")
		if eq < 0:
			continue
		var key := p.substr(0, eq).strip_edges().to_lower()
		var val := p.substr(eq + 1).strip_edges()
		if key == "filename*":
			var q := val.find("''")
			if q >= 0:
				star = val.substr(q + 2).uri_decode()
		elif key == "filename":
			plain = val.trim_prefix("\"").trim_suffix("\"")
	return sanitize_filename(star if not star.is_empty() else plain)


static func filename_from_url(url: String) -> String:
	var u := parse_url(url)
	var path := str(u["path"])
	var q := path.find("?")
	if q >= 0:
		path = path.substr(0, q)
	var name := path.get_file().uri_decode()
	return sanitize_filename(name)


## Strips path separators / control chars; never returns a hidden or empty-looking name.
static func sanitize_filename(name: String) -> String:
	var s := name.strip_edges()
	for ch in ["\\", "/", ":", "*", "?", "\"", "<", ">", "|", "\n", "\r", "\t"]:
		s = s.replace(ch, "_")
	while s.begins_with("."):
		s = s.substr(1)
	s = Platform.tidy_name(s)
	if s.length() > 180:
		var ext := s.get_extension()
		s = s.substr(0, 170) + ("." + ext if not ext.is_empty() and ext.length() < 9 else "")
	return s
