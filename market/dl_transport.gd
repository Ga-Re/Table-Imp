class_name MarketHttpTransport
extends RefCounted
## Blocking HTTP(S) transport on top of HTTPClient. One instance = one request. Meant to be used
## from a worker thread by MarketDlEngine (never on the main thread).
##
## Transport contract (the engine only relies on this; tests plug in a fake):
##   request(url, headers: PackedStringArray) -> {ok, error, code, headers (lower-case keys)}
##   read() -> {data: PackedByteArray, done: bool, error: String}   (may return empty data while waiting)
##   close()

var connect_timeout_ms := 20000
var idle_timeout_ms := 45000
## Callable() -> String, optional (set by the engine): not empty = give up connecting / waiting for the answer at once, so that
## pause, cancel and quitting do not wait for a silent server. The body is read in short steps, there the engine asks itself.
var stop := Callable()

var _client: HTTPClient
var _last_data_ms := 0


func request(url: String, headers: PackedStringArray) -> Dictionary:
	var u := MarketDlProto.parse_url(url)
	if not u["ok"]:
		return _fail(I18n.t("Invalid URL"))
	_client = HTTPClient.new()
	_client.read_chunk_size = 262144
	var tls: TLSOptions = TLSOptions.client() if u["tls"] else null
	var err := _client.connect_to_host(str(u["host"]), int(u["port"]), tls)
	if err != OK:
		return _fail(I18n.t("Connection failed (%s)") % error_string(err))
	var start := Time.get_ticks_msec()
	while true:
		_client.poll()
		var st := _client.get_status()
		if st == HTTPClient.STATUS_CONNECTED:
			break
		if st != HTTPClient.STATUS_CONNECTING and st != HTTPClient.STATUS_RESOLVING:
			return _fail(_status_error(st))
		if Time.get_ticks_msec() - start > connect_timeout_ms:
			return _fail(I18n.t("Timed out while connecting"))
		if _stopped():
			return _fail("stopped")
		OS.delay_msec(8)
	err = _client.request(HTTPClient.METHOD_GET, str(u["path"]), headers)
	if err != OK:
		return _fail(I18n.t("Request failed (%s)") % error_string(err))
	start = Time.get_ticks_msec()
	while _client.get_status() == HTTPClient.STATUS_REQUESTING:
		_client.poll()
		if Time.get_ticks_msec() - start > idle_timeout_ms:
			return _fail(I18n.t("Timed out (no response)"))
		if _stopped():
			return _fail("stopped")
		OS.delay_msec(8)
	var st2 := _client.get_status()
	if st2 != HTTPClient.STATUS_BODY and st2 != HTTPClient.STATUS_CONNECTED:
		return _fail(_status_error(st2))
	if not _client.has_response():
		return _fail(I18n.t("No response from the server"))
	_last_data_ms = Time.get_ticks_msec()
	return {
		"ok": true, "error": "", "code": _client.get_response_code(),
		"headers": MarketDlProto.lower_headers(_client.get_response_headers_as_dictionary()),
	}


func read() -> Dictionary:
	if _client == null:
		return {"data": PackedByteArray(), "done": true, "error": I18n.t("Not connected")}
	var st := _client.get_status()
	if st != HTTPClient.STATUS_BODY:
		if st == HTTPClient.STATUS_CONNECTION_ERROR or st == HTTPClient.STATUS_TLS_HANDSHAKE_ERROR:
			return {"data": PackedByteArray(), "done": true, "error": I18n.t("Connection interrupted")}
		return {"data": PackedByteArray(), "done": true, "error": ""}
	_client.poll()
	var chunk := _client.read_response_body_chunk()
	var now := Time.get_ticks_msec()
	if chunk.is_empty():
		if now - _last_data_ms > idle_timeout_ms:
			return {"data": chunk, "done": true, "error": I18n.t("Timed out (no data)")}
		OS.delay_msec(4)
	else:
		_last_data_ms = now
	return {"data": chunk, "done": false, "error": ""}


func close() -> void:
	if _client != null:
		_client.close()
		_client = null


func _stopped() -> bool:
	return stop.is_valid() and not str(stop.call()).is_empty()


func _fail(msg: String) -> Dictionary:
	close()
	return {"ok": false, "error": msg, "code": 0, "headers": {}}


func _status_error(st: int) -> String:
	match st:
		HTTPClient.STATUS_CANT_RESOLVE:
			return I18n.t("Server not found")
		HTTPClient.STATUS_CANT_CONNECT:
			return I18n.t("Server unreachable")
		HTTPClient.STATUS_TLS_HANDSHAKE_ERROR:
			return I18n.t("TLS error (certificate)")
		HTTPClient.STATUS_CONNECTION_ERROR:
			return I18n.t("Connection error")
	return I18n.t("Connection lost")
