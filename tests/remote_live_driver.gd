extends Node
## Keeps a real app instance with the remote running for ~30 s so it can be checked from outside (curl):
##   tools/shot.sh play /tmp/dmc-remote-live/last.png 2 '{}' res://tests/remote_live_driver.gd &
##   then: curl http://127.0.0.1:8799/api/ping … (tokens of this throw-away test workspace are written to
##   /tmp/dmc-remote-live/tokens.json — test data only, never the user's workspace).

const DIR := "/tmp/dmc-remote-live/"


func run() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	await Library.wait_idle()
	var d: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	Play.start_scene((d["scenes"] as Array)[0])
	Play.add_party_to_initiative(true)
	Play.set_tv_option("show_initiative", true)
	if not Remote.start("127.0.0.1", 8799):
		print("LIVE start failed: ", Remote.last_error)
		return
	var f := FileAccess.open(DIR + "tokens.json", FileAccess.WRITE)
	f.store_string(JSON.stringify({"gm": Remote.auth.gm, "party": Remote.auth.party, "char": Remote.auth.character_token(str((d["characters"] as Array)[0]["id"]))}))
	f.close()
	print("LIVE ready on ", Remote.base_url())
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 30000 and not FileAccess.file_exists(DIR + "done"):
		await get_tree().create_timer(0.25).timeout
	Remote.stop()
