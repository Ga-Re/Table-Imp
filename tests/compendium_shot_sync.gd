extends Node
## One-off NETWORK helper for the compendium screenshot drivers: installs and syncs the recommended
## SRD 5.2 preset into the workspace given by DMC_WORKSPACE (about 15 polite requests). Skips when the
## source is already installed, so the workspace can be reused across screenshot runs:
##
##   DMC_WORKSPACE=/tmp/dmc-comp-ws tools/godot.sh -s res://tools/test.gd -- res://tests/compendium_shot_sync.gd

var failures := 0


func run() -> void:
	# a cache written in another UI language / schema is rebuilt from its raw data first (no network)
	for i in 5:
		await get_tree().process_frame
	while Compendium.is_syncing():
		await get_tree().process_frame
	var src := Compendium.get_source("open5e-srd-2024")
	if not src.is_empty() and bool(src["installed"]) and int(src["count"]) > 1500:
		print("SYNC skip: already installed (%d entries)" % int(src["count"]))
		return
	if src.is_empty():
		var r := Compendium.add_preset("open5e-srd-2024")
		if not bool(r["ok"]):
			failures += 1
			print("TEST FAIL: add_preset: ", r["error"])
			return
	var ok: bool = await Compendium.sync("open5e-srd-2024")
	src = Compendium.get_source("open5e-srd-2024")
	print("SYNC ok=%s count=%d error=%s" % [ok, int(src["count"]), src["error"]])
	if not ok:
		failures += 1
		print("TEST FAIL: sync failed")
