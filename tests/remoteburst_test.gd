extends "res://tests/remotegap_test.gd"
## remoteburst (wave 8): the 20-phone burst of remotegap_test, repeated, with the accept thread's statistics per burst
## (connections accepted, largest accept batch, longest OS pause of the accept thread beyond its own sleep).
##   DMC_RB_RUNS=30 DMC_RB_MODE=hot|cold|legacy|idle DMC_RB_SPREAD=2 [DMC_RB_HOT_US=250000] \
##     tools/godot.sh -s res://tools/test.gd -- res://tests/remoteburst_test.gd
## DMC_RB_SPREAD: phone i starts i × this many ms after one barrier (default BURST_SPREAD_MS = the asserted burst;
## 0 = the old 0-ms barrier). DMC_RB_HOT_US: hot accept poll in µs (250000 = the wave-7 counter-check).
## Prints one "BURST" line per burst and a summary; in hot mode with the normal poll it FAILS if any burst lost a phone.

func run() -> void:
	await Library.wait_idle()
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	App.set_setting(RemoteApi.SET_WITHOUT_TV, false)
	await _seed()
	var n := _env_int("DMC_RB_RUNS", 30)
	var mode := OS.get_environment("DMC_RB_MODE") if not OS.get_environment("DMC_RB_MODE").is_empty() else "hot"
	var spread := float(OS.get_environment("DMC_RB_SPREAD")) if not OS.get_environment("DMC_RB_SPREAD").is_empty() else BURST_SPREAD_MS
	Remote.server.accept_hot_us = _env_int("DMC_RB_HOT_US", RemoteServer.ACCEPT_HOT_US)
	check(Remote.start("127.0.0.1", 0), "server starts")
	port = Remote.server.port
	Play.start_scene(fx["scene"])
	await frames(2)
	Remote.server.max_per_address = 200   # every simulated phone has the address 127.0.0.1
	var qr: RemoteQrView = null
	if mode != "cold":
		qr = RemoteQrView.new()            # pairing dialog open → hot
		add_child(qr)
		await frames(2)
	if mode == "idle":
		for k in 6:
			Remote.server.reset_gap_stats()
			await wait_s(2.0)
			print("IDLE %d: max_pause %d us, pauses > 1 ms %d, hot %s" % [k, Remote.server.max_pause_us, Remote.server.pauses_over_1ms, Remote.server.is_hot()])
		n = 0
	var good := 0
	for k in n:
		Remote.server._upgrades.clear()   # the loopback phones share ONE upgrade bucket (a real table has 20)
		if mode == "cold":
			Remote.server.cool_down()
		Remote.server.reset_gap_stats()
		var acc0 := Remote.server.accepted_total
		var ref0 := Remote.server.refused_total
		var res := await _burst(PHONES, 1, mode == "legacy", spread)
		await _pump(3)
		var runs: Array = res.get("runs", [])
		var r: Dictionary = runs[0] if not runs.is_empty() else {"ok": 0, "phones": PHONES, "errors": ["no result"], "max_s": 0}
		var acc := Remote.server.accepted_total - acc0
		var ok := int(r["ok"]) == PHONES and (mode == "legacy" or acc == 2 * PHONES)
		if ok:
			good += 1
		print("BURST %s %2d: %s %d/%d accepted %d batch %d max_pause %d us pauses>1ms %d refused %d %s" % [mode, k, "ok  " if ok else "FAIL",
			int(r["ok"]), PHONES, acc, Remote.server.max_batch, Remote.server.max_pause_us, Remote.server.pauses_over_1ms,
			Remote.server.refused_total - ref0, str(r["errors"])])
	print("BURST SUMMARY %s spread %s ms hot_us %d: %d / %d bursts with every phone ok" % [mode, spread, Remote.server.accept_hot_us, good, n])
	if mode == "hot" and Remote.server.accept_hot_us == RemoteServer.ACCEPT_HOT_US:
		check(good == n, "(burst) %d / %d hot bursts without a reset" % [good, n])
	if qr != null:
		qr.queue_free()
	Remote.server.accept_hot_us = RemoteServer.ACCEPT_HOT_US
	Remote.server.max_per_address = RemoteServer.MAX_PER_ADDRESS
	Remote.stop()
	Play.stop()
	await frames(2)
	print("remoteburst_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])


static func _env_int(key: String, def: int) -> int:
	var v := OS.get_environment(key)
	return int(v) if not v.is_empty() else def
