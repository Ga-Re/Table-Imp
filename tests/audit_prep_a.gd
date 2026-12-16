extends "res://tests/atlas_land_shot.gd"
## UI audit driver A: dashboard + campaigns (empty states, campaign / session / scene pages).
##   AUDIT_TAG=x C1_OUT=<dir> C1_SIZE=1100x680 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/audit_prep_a.gd

var tag := OS.get_environment("AUDIT_TAG")


func sh(n: String, vp: Viewport = null) -> void:
	await snap(tag + "_" + n, vp)


func run() -> void:
	App.set_continuous("audit_a", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(UI.s(int(sz.get_slice("x", 0))), UI.s(int(sz.get_slice("x", 1))))
	await get_tree().create_timer(0.6).timeout
	await Library.wait_idle()
	await sh("a01_dashboard_empty")
	App.navigate("campaigns")
	await get_tree().create_timer(0.5).timeout
	await sh("a02_campaigns_empty")
	var data: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	var sc: Dictionary = (data["scenes"] as Array)[0]
	var cid := str(sc["campaign_id"])
	var sid := str((data["session"] as Dictionary)["id"])
	App.navigate("dashboard")
	await get_tree().create_timer(0.6).timeout
	await sh("a03_dashboard_seeded")
	App.navigate("campaigns", {"campaign_id": cid})
	await get_tree().create_timer(0.6).timeout
	var view: CampaignView = get_tree().root.find_children("*", "CampaignView", true, false)[0]
	for t: String in ["overview", "sessions", "atlas", "party", "calendar", "notes", "settings"]:
		view.open({"campaign_id": cid, "tab": t})
		await get_tree().create_timer(0.3).timeout
		await sh("a04_campaign_" + t)
	view.open({"campaign_id": cid, "session_id": sid})
	await get_tree().create_timer(0.4).timeout
	for t: String in ["overview", "scenes", "prep", "recap", "notes"]:
		view.open({"campaign_id": cid, "session_id": sid, "tab": t})
		await get_tree().create_timer(0.3).timeout
		await sh("a05_session_" + t)
	view.open({"campaign_id": cid, "session_id": sid, "scene_id": str(sc["id"])})
	await get_tree().create_timer(0.5).timeout
	var panel: Node = view.detail_panel()
	var tabs: AppTabPages = panel.get("_tabs")
	for i in tabs.keys().size():
		tabs.select(tabs.keys()[i])
		await get_tree().create_timer(0.2).timeout
		await sh("a06_scene_tab%d" % i)
	# the "new campaign" wizard (a dialog window)
	view.new_campaign()
	await get_tree().create_timer(0.5).timeout
	var ws := get_tree().root.find_children("*", "CampaignWizard", true, false)
	if not ws.is_empty():
		var w: Control = ws[0]
		await sh("a07_wizard", w.get_window())
		await sh("a07_wizard_main")
		w.call("_close")
	App.set_continuous("audit_a", false)
