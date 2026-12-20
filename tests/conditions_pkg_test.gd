extends Node
## Token art B2 – condition sets in packages (area "conditions"), condition pictures in world packages, NPC token
## pictures, blends and animated pictures across a package round trip (built in one workspace, imported in another).
##   DMC_WORKSPACE=$(mktemp -d) tools/godot.sh -s res://tools/test.gd -- res://tests/conditions_pkg_test.gd

const AnimTest := preload("res://tests/anim_test.gd")
const KEY_BLEND := {"mode": "key", "color": "#00ff00", "tolerance": 0.2, "softness": 0.1}

var failures := 0
var checks := 0
var home := ""
var other := ""
var out_dir := ""


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s (got %s, expected %s)" % [msg, str(a), str(b)])


func frames(n: int = 1) -> void:
	for i in n:
		await get_tree().process_frame


func _wait(cond: Callable, sec: float = 20.0) -> bool:
	var until := Time.get_ticks_msec() + int(sec * 1000.0)
	while Time.get_ticks_msec() < until:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func run() -> void:
	I18n.setup("en")
	await Library.wait_idle()
	home = App.workspace
	other = home + "-b2pkg"
	out_dir = App.cache_dir("conditions_pkg_test")
	_test_area_lists()
	var src := _make_source()
	var paths := _build(src)
	paths.merge(_build_review(src))
	App.set_workspace(other)
	await Library.wait_idle()
	await _test_import_global(src, paths)
	_test_update(src, paths)
	_test_import_world(src, paths)
	await _test_world_package(src, paths)
	_test_npc(src, paths)
	await _test_gate(paths)
	await _test_review_b(paths)
	App.set_workspace(home)
	await Library.wait_idle()
	_remove_tree(other)
	print("conditions_pkg_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])


func _test_area_lists() -> void:
	check(PkgAreas.AREAS.any(func(a: Array) -> bool: return str(a[0]) == "conditions"), "area conditions")
	check(Packages.ORDER.has("conditions") and DmcPack.FOLDERS.has("conditions"), "import order + package folder")
	eq(PkgAreas.label("conditions"), "Conditions", "area label")
	check(DmcPack.safe_path("conditions/-Prone.json") and DmcPack.safe_path("conditions/-customAb12.json"), "condition entry files are safe paths")


## Pictures, conditions (global + a world), an NPC with a token picture, in the first workspace.
func _make_source() -> Dictionary:
	var img := Image.create(48, 48, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 1, 0))
	for y in range(16, 32):
		for x in range(16, 32):
			img.set_pixel(x, y, Color(1, 0.5, 0))
	img.save_png(out_dir.path_join("glow.png"))
	var pic := str(Library.import_file(out_dir.path_join("glow.png"), {"category": "effect"})["id"])
	Library.set_blend(pic, KEY_BLEND)
	var pal := [Color.BLACK, Color.RED, Color.YELLOW, Color.BLUE]
	var fr: Array = []
	for i in 4:
		var idx := PackedByteArray()
		idx.resize(40 * 40)
		idx.fill(0)
		for y in range(10, 30):
			for x in range(10, 30):
				idx[y * 40 + x] = i % 3 + 1
		fr.append({"x": 0, "y": 0, "w": 40, "h": 40, "idx": idx, "cs": 7})
	Store.write_bytes(out_dir.path_join("fire.gif"), AnimTest.gif_bytes(40, 40, pal, fr, 0))
	var anim := str(Library.import_file(out_dir.path_join("fire.gif"), {"category": "effect"})["id"])
	Library.set_blend(anim, {"mode": "screen"})
	var timg := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	timg.fill(Color(0.2, 0.3, 0.9))
	timg.save_png(out_dir.path_join("mara token.png"))
	var tok := str(Library.import_file(out_dir.path_join("mara token.png"), {"category": "token"})["id"])
	check(not pic.is_empty() and Library.is_animated(anim) and not tok.is_empty(), "source pictures")
	# global: a rule condition with a picture, an own condition with an animated picture
	ConditionStore.set_def("", "Prone", {"art": {"asset_id": pic, "placement": "under", "scale": 1.5}, "picture": {"asset_id": tok}, "players": false})
	var burn := ConditionStore.add_custom("", "Burning")
	ConditionStore.set_def("", burn, {"art": {"asset_id": anim, "opacity": 0.8}, "implies": ["Restrained"]})
	# a world: an own condition + a changed rule condition
	var w := str(Wiki.create_world("Frostland")["id"])
	var frozen := ConditionStore.add_custom(w, "Frozen")
	ConditionStore.set_def(w, frozen, {"art": {"asset_id": pic, "placement": "badge"}, "picture": {"asset_id": anim}})
	ConditionStore.set_def(w, "Stunned", {"art": {"asset_id": anim, "placement": "over"}})
	var npc := NpcStore.create("Mara", {"world_id": w})
	var n := NpcStore.get_npc(str(npc["id"]))
	n["token_asset"] = tok
	n["token_crop"] = {"x": 0.5, "y": 0.3, "zoom": 1.5}
	NpcStore.save(n)
	var ids := (PkgAreas.items("conditions") as Array).map(func(i: Dictionary) -> String: return str(i["id"]))
	check(ids.has("-/Prone") and ids.has("-/" + burn) and ids.has("%s/%s" % [w, frozen]) and ids.has("%s/Stunned" % w), "items: global and world conditions: %s" % str(ids))
	check(not ids.has("-/Blinded"), "unchanged rule conditions are not listed")
	return {"pic": pic, "anim": anim, "tok": tok, "burn": burn, "frozen": frozen, "world": w, "npc": str(npc["id"])}


func _build(src: Dictionary) -> Dictionary:
	var p1 := out_dir.path_join("conds.timp")
	var picks := [["conditions", "-/Prone"], ["conditions", "-/" + str(src["burn"])]]
	var b := Packages.build(p1, {"title": "Fire and ice", "author": "Tester", "version": "1.0", "license": {"spdx": "CC0-1.0"}, "id": "condpack0001"}, picks)
	check(bool(b["ok"]) and int(b["entries"]) == 2, "condition package built: %s" % str(b))
	var r := DmcPack.read(p1)
	var m: Dictionary = r["manifest"]
	var media: Dictionary = m["media"]
	eq(media.size(), 3, "three pictures in the package (Prone's token and Compendium pictures, Burning's)")
	var with_blend := media.values().filter(func(i: Dictionary) -> bool: return i.has("blend"))
	eq(with_blend.size(), 2, "both pictures carry their blend")
	check(media.keys().any(func(k: String) -> bool: return k.ends_with(".gif")), "the animated picture goes as its original GIF")
	var entry := {}
	for e: Dictionary in m["entries"]:
		if str(e["id"]) == "-/Prone":
			entry = DmcPack.json_of(r["files"], str(e["file"]))
	var patch: Dictionary = entry.get("data", {}).get("patch", {})
	check(str(patch.get("art", {}).get("asset_id", "")).begins_with("media/") and str(patch["art"]["placement"]) == "under" and not bool(patch.get("players", true)), "entry: only the changes, picture as a package file: %s" % str(patch))
	check(not (patch["art"] as Dictionary).has("opacity"), "defaults are not written")
	check(str(patch.get("picture", {}).get("asset_id", "")).begins_with("media/"), "entry: the Compendium picture as a package file")
	# a second version (the size changed) for the update test
	ConditionStore.set_def("", "Prone", {"art": {"scale": 2.0}})
	var p1b := out_dir.path_join("conds-1.1.timp")
	Packages.build(p1b, {"title": "Fire and ice", "author": "Tester", "version": "1.1", "license": {"spdx": "CC0-1.0"}, "id": "condpack0001"}, picks)
	# world package
	var p2 := out_dir.path_join("world.timp")
	var b2 := Packages.build(p2, {"title": "Frostland", "author": "Tester", "version": "1.0", "license": {"spdx": "CC0-1.0"}}, [["world", str(src["world"])]])
	check(bool(b2["ok"]), "world package built")
	var r2 := DmcPack.read(p2)
	var wentry := {}
	for e: Dictionary in r2["manifest"]["entries"]:
		if str(e["area"]) == "world":
			wentry = DmcPack.json_of(r2["files"], str(e["file"]))
	var wc: Dictionary = wentry.get("data", {}).get("settings", {}).get("conditions", {})
	var fz: Dictionary = (wc.get("custom", []) as Array)[0] if not (wc.get("custom", []) as Array).is_empty() else {}
	check(str(fz.get("art", {}).get("asset_id", "")).begins_with("media/") and str(wc.get("defs", {}).get("Stunned", {}).get("art", {}).get("asset_id", "")).begins_with("media/"),
		"world package: condition picture ids become package files: %s" % str(wc))
	check(str((Wiki.get_world(str(src["world"]))["settings"]["conditions"]["custom"] as Array)[0]["art"]["asset_id"]) == str(src["pic"]), "the world itself keeps its ids")
	# NPC package
	var p3 := out_dir.path_join("npc.timp")
	Packages.build(p3, {"title": "Mara", "author": "Tester", "version": "1.0", "license": {"spdx": "CC0-1.0"}}, [["npcs", str(src["npc"])]])
	var r3 := DmcPack.read(p3)
	var nentry := {}
	for e: Dictionary in r3["manifest"]["entries"]:
		if str(e["area"]) == "npcs":
			nentry = DmcPack.json_of(r3["files"], str(e["file"]))
	check(str(nentry.get("data", {}).get("token_asset", "")).begins_with("media/") and nentry["data"].get("token_crop") is Dictionary, "NPC package carries token_asset and token_crop")
	return {"conds": p1, "conds2": p1b, "world": p2, "npc": p3}


func _test_import_global(src: Dictionary, paths: Dictionary) -> void:
	check(not Conditions.menu_keys("-").has(str(src["burn"])) and not Library.has_item(str(src["pic"])), "the other workspace starts without them")
	var worlds_before := Wiki.worlds().size()
	var pre := Packages.inspect(str(paths["conds"]))
	check(bool(pre["ok"]) and (pre["entries"] as Array).size() == 2, "inspect")
	check((pre["entries"] as Array).all(func(e: Dictionary) -> bool: return str(e["existing"]).is_empty()), "nothing there yet")
	var r := Packages.install(pre, {"conditions_target": ""})
	eq(int(r["made"]), 2, "two conditions made")
	eq(Wiki.worlds().size(), worlds_before, "a condition set makes no world")
	var prone := Conditions.def("Prone", "-")
	var pid := str(prone["art"]["asset_id"])
	check(Library.has_item(pid) and pid != str(src["pic"]), "Prone's picture was imported with a new id")
	check(str(prone["art"]["placement"]) == "under" and is_equal_approx(float(prone["art"]["scale"]), 1.5) and not bool(prone["players"]), "Prone's settings")
	eq(Library.blend_of(pid), ImageBlend.normalized(KEY_BLEND), "the picture's blend came along")
	check(Library.has_item(Conditions.picture_of("Prone", "-")), "Prone's Compendium picture was imported")
	var burn := str(src["burn"])
	check(Conditions.menu_keys("-").has(burn), "the own condition keeps its key")
	var bd := Conditions.def(burn, "-")
	check(str(bd["name"]) == "Burning" and bd["implies"] == ["Restrained"] and is_equal_approx(float(bd["art"]["opacity"]), 0.8), "own condition settings: %s" % str(bd))
	var aid := str(bd["art"]["asset_id"])
	check(Library.has_item(aid) and Library.is_animated(aid), "the animated picture is animated here too")
	eq(Library.blend_of(aid), {"mode": "screen"}, "its blend too")
	check(await _wait(func() -> bool: return not Library._anim_path(Library.get_item(aid)).is_empty()), "its canonical file was made again")
	var got: Array = []
	var f := Library.request_anim(aid, 128, func(x: AnimFrames) -> void: got.append(x))
	if f != null:
		got.append(f)
	check(await _wait(func() -> bool: return not got.is_empty()) and got[0] != null and (got[0] as AnimFrames).frame_count() == 4, "its frames load")
	var again := Packages.inspect(str(paths["conds"]))
	var be: Array = (again["entries"] as Array).filter(func(e: Dictionary) -> bool: return str(e["id"]) == "-/" + burn)
	check(not be.is_empty() and str(be[0]["existing"]) == "-/" + burn, "a second import sees the own condition as already there")
	check(not Packages.installed_of("condpack0001").is_empty(), "recorded as installed")


func _test_import_world(src: Dictionary, paths: Dictionary) -> void:
	var x := str(Wiki.create_world("Islands")["id"])
	var pre := Packages.inspect(str(paths["conds"]))
	var burn := str(src["burn"])
	Packages.install(pre, {"conditions_target": x, "copy": {"-/" + burn: true}})
	var wd := ConditionStore.world_data(x)
	check((wd["defs"] as Dictionary).has("Prone") and Library.has_item(str(wd["defs"]["Prone"]["art"]["asset_id"])), "into a world: Prone's change goes to the world")
	check((wd["custom"] as Array).any(func(e: Dictionary) -> bool: return str(e["name"]) == "Burning"), "into a world: the own condition goes to the world")
	eq(str(Conditions.def(burn, x)["scope"]), "world", "the world's copy")
	# importing the same own condition into the same target again: a new key (the copy)
	var pre2 := Packages.inspect(str(paths["conds"]))
	Packages.install(pre2, {"conditions_target": x, "copy": {"-/" + burn: true}})
	var burns := (ConditionStore.world_data(x)["custom"] as Array).filter(func(e: Dictionary) -> bool: return str(e["name"]) == "Burning")
	check(burns.size() == 2 and str(burns[0]["key"]) != str(burns[1]["key"]), "a second copy gets its own key")
	# a target world that is gone: global
	var im := Packages.new_import(pre2, {"conditions_target": "no-such-world"})
	check(PkgConditions.import_entry({"key": "Deafened", "builtin": true, "patch": {"hidden": true}}, im) == "-/Deafened" and bool(Conditions.def("Deafened", "-")["hidden"]), "unknown target world: global")
	ConditionStore.reset_def("", "Deafened")


func _test_world_package(src: Dictionary, paths: Dictionary) -> void:
	var pre := Packages.inspect(str(paths["world"]))
	var r := Packages.install(pre, {"world_id": "new"})
	check(bool(r["ok"]), "world package imported")
	var nw := ""
	for w: Dictionary in Wiki.worlds():
		if str(w["name"]) == "Frostland":
			nw = str(w["id"])
	check(not nw.is_empty(), "the world was made")
	var frozen := str(src["frozen"])
	var fd := Conditions.def(frozen, nw)
	check(str(fd["name"]) == "Frozen" and Conditions.effect_asset(fd).is_empty(), "the world's own condition, its picture is the symbol at the edge: %s" % str(fd))
	check(Library.has_item(Conditions.badge_asset(fd)), "its picture id was remapped to this workspace")
	check(Library.has_item(str(fd["picture"]["asset_id"])) and Library.is_animated(str(fd["picture"]["asset_id"])), "its Compendium picture came along")
	var sd := Conditions.def("Stunned", nw)
	check(Library.has_item(str(sd["art"]["asset_id"])) and Library.is_animated(str(sd["art"]["asset_id"])), "the world's change of Stunned: animated picture remapped")
	check(Conditions.menu_keys(nw).has(frozen), "menus of the world list it")
	# into an existing world that has conditions of its own: what it lacks comes along, its own stay
	var y := str(Wiki.create_world("Mainland")["id"])
	var mine := ConditionStore.add_custom(y, "Mine")
	ConditionStore.set_def(y, "Stunned", {"art": {"placement": "badge"}})
	var pre2 := Packages.inspect(str(paths["world"]))
	Packages.install(pre2, {"world_id": y, "copy": {str(src["world"]): true}})   # the world came in before: take it again
	var yd := ConditionStore.world_data(y)
	check((yd["custom"] as Array).any(func(e: Dictionary) -> bool: return str(e["key"]) == frozen) and Conditions.menu_keys(y).has(mine), "existing world: Frozen added, own kept")
	check(str(yd["defs"]["Stunned"]["art"].get("asset_id", "")).is_empty() and str(yd["defs"]["Stunned"]["art"]["placement"]) == "badge", "existing world: its own change of Stunned stays")
	await frames()


func _test_npc(src: Dictionary, paths: Dictionary) -> void:
	var pre := Packages.inspect(str(paths["npc"]))
	Packages.install(pre, {"world_id": str(Wiki.worlds()[0]["id"])})
	var mara := {}
	for n: Dictionary in NpcStore.list():
		if str(n["name"]) == "Mara":
			mara = n
	var tok := str(mara.get("token_asset", ""))
	check(not tok.is_empty() and Library.has_item(tok) and tok != str(src["tok"]), "the NPC's token picture travels (new id here)")
	eq(mara.get("token_crop"), {"x": 0.5, "y": 0.3, "zoom": 1.5}, "and its crop")
	eq(str(TokenArt.of_npc(mara).get("asset_id", "")), tok, "the NPC's token art uses it")


func _test_update(src: Dictionary, paths: Dictionary) -> void:
	var pre := Packages.inspect(str(paths["conds2"]))
	var plan := PkgUpdate.plan(pre)
	var by := {}
	for r: Dictionary in plan:
		by[str(r["entry"])] = str(r["status"])
	eq(str(by.get("-/Prone", "")), "update", "version 1.1: Prone changed in the package")
	eq(str(by.get("-/" + str(src["burn"]), "")), "same", "the own condition is unchanged")
	var res := PkgUpdate.apply(pre, plan)
	eq(int(res["updated"]), 1, "one updated")
	check(is_equal_approx(float(Conditions.def("Prone", "-")["art"]["scale"]), 2.0) and str(Conditions.def("Prone", "-")["art"]["placement"]) == "under", "Prone has the new size")
	# a local change makes it a conflict next time
	ConditionStore.set_def("", "Prone", {"art": {"opacity": 0.3}})
	var plan2 := PkgUpdate.plan(Packages.inspect(str(paths["conds"])))
	var st := ""
	for r: Dictionary in plan2:
		if str(r["entry"]) == "-/Prone":
			st = str(r["status"])
	eq(st, "conflict", "changed here and in the package: conflict")


## Removes the test's second workspace folder (only that one).
func _remove_tree(p: String) -> void:
	if not p.ends_with("-b2pkg") or not DirAccess.dir_exists_absolute(p):
		return
	_remove_any(p)


func _remove_any(p: String) -> void:
	for d in DirAccess.get_directories_at(p):
		_remove_any(p.path_join(d))
	for f in DirAccess.get_files_at(p):
		DirAccess.remove_absolute(p.path_join(f))
	DirAccess.remove_absolute(p)


# ================================================================ gate (B2)

## Odd input, old worlds, the import dialog's conditions row.
func _test_gate(paths: Dictionary) -> void:
	# odd entries never crash and write nothing useless
	var im := PkgAreas.Import.new()
	eq(PkgConditions.import_entry({}, im), "", "gate: an empty entry is refused")
	eq(PkgConditions.import_entry({"key": "custom:", "patch": "x"}, im), "", "gate: a broken own key is refused")
	eq(PkgConditions.import_entry({"key": "Blinded", "patch": {"art": "x", "players": "yes"}}, im), "-/Blinded", "gate: a rule condition with a broken patch")
	check(not (ConditionStore.global_data()["defs"] as Dictionary).has("Blinded"), "gate: … writes nothing")
	check(not PkgConditions.update_entry({"key": "custom:Ab1"}, im, "no-world/custom:Ab1"), "gate: update into a world that is gone")
	check(PkgConditions.export_entry("", PkgAreas.Export.new()).is_empty() and PkgConditions.export_entry("-/custom:none", PkgAreas.Export.new()).is_empty(), "gate: odd export ids")
	# world merges: a damaged section is cleaned, nothing to merge leaves an old world without a section
	var g := str(Wiki.create_world("Damaged")["id"])
	(Wiki.get_world(g)["settings"] as Dictionary)["conditions"] = "junk"
	PkgConditions.merge_world(g, {"custom": [{"key": "custom:Gate1", "name": "A"}, 3, null], "defs": {"Prone": {"players": false}, "Bogus": {}, "Stunned": "x"}})
	var gd := ConditionStore.world_data(g)
	check((gd["custom"] as Array).size() == 1 and (gd["defs"] as Dictionary).has("Prone") and not (gd["defs"] as Dictionary).has("Bogus") and not (gd["defs"] as Dictionary).has("Stunned"), "gate: merge into a damaged section: %s" % str(gd))
	var old := str(Wiki.create_world("Old")["id"])
	(Wiki.get_world(old)["settings"] as Dictionary).erase("conditions")
	PkgConditions.merge_world(old, {"custom": [], "defs": {}})
	PkgConditions.merge_world(old, null)
	check(not (Wiki.get_world(old)["settings"] as Dictionary).has("conditions"), "gate: nothing merged – an old world keeps no section")
	var ex := PkgAreas.Export.new()
	var we := PkgWorld.export_entry("world", old, ex)
	check(not ((we.get("data", {}) as Dictionary).get("settings", {}) as Dictionary).has("conditions"), "gate: a world without conditions exports none")
	# the import dialog: the conditions row with a long world name stays inside the smallest window
	Wiki.create_world("A world with a really very long name that goes on and on and on forever and ever")
	PkgImportDialog.open(self, str(paths["conds"]))
	await frames(3)
	var dlg: AcceptDialog
	for w: Node in get_tree().root.get_children():
		if w is AcceptDialog and not w.find_children("*", "PkgImportDialog", true, false).is_empty():
			dlg = w
	check(dlg != null, "gate: import dialog open")
	if dlg != null:
		var idl := dlg.find_children("*", "PkgImportDialog", true, false)[0] as PkgImportDialog
		check(idl.find_child("ConditionsRow", true, false) != null and idl.choices().has("conditions_target"), "gate: the dialog asks where the conditions go")
		eq(str(idl.choices()["conditions_target"]), "", "gate: global by default")
		var m := dlg.get_contents_minimum_size()
		print("  import dialog (conditions, long world name): %s, size %s" % [str(m), str(dlg.size)])
		check(m.x <= 1044.0 and dlg.size.y <= 640, "gate: import dialog fits 1100 x 680 (%s, %s)" % [str(m), str(dlg.size)])
		dlg.queue_free()
		await frames(2)



# ================================================================ review fix B

class CountingImport extends PkgAreas.Import:
	var asked: Array = []

	func asset(rel: String) -> String:
		asked.append(rel)
		return "lib-" + rel.get_file()


## Packages for the review checks, built in the first workspace: an update pair (a rule condition + own ones), an own
## condition of a world, an NPC whose token picture is removed in version 1.1.
func _build_review(src: Dictionary) -> Dictionary:
	var lic := {"spdx": "CC0-1.0"}
	ConditionStore.set_def("", "Deafened", {"art": {"asset_id": str(src["pic"]), "placement": "over"}})
	var spark := ConditionStore.add_custom("", "Spark")
	var picks := [["conditions", "-/Deafened"], ["conditions", "-/" + spark]]
	var u1 := out_dir.path_join("upd-1.0.timp")
	Packages.build(u1, {"title": "Upd", "author": "Tester", "version": "1.0", "license": lic, "id": "condupd0001"}, picks)
	ConditionStore.set_def("", "Deafened", {"art": {"placement": "under"}})
	var blessed := ConditionStore.add_custom("", "Blessed Two")
	var u2 := out_dir.path_join("upd-1.1.timp")
	Packages.build(u2, {"title": "Upd", "author": "Tester", "version": "1.1", "license": lic, "id": "condupd0001"}, picks + [["conditions", "-/" + blessed]])
	var ash := str(Wiki.create_world("Ash")["id"])
	var embers := ConditionStore.add_custom(ash, "Embers")
	var pa := out_dir.path_join("ash.timp")
	Packages.build(pa, {"title": "Ash", "author": "Tester", "version": "1.0", "license": lic, "id": "condash0001"}, [["conditions", "%s/%s" % [ash, embers]]])
	var n1 := out_dir.path_join("npc-1.0.timp")
	Packages.build(n1, {"title": "Mara", "author": "Tester", "version": "1.0", "license": lic, "id": "npcupd0001"}, [["npcs", str(src["npc"])]])
	var n := NpcStore.get_npc(str(src["npc"]))
	n["token_asset"] = ""
	n["token_crop"] = {}
	NpcStore.save(n)
	var n2 := out_dir.path_join("npc-1.1.timp")
	Packages.build(n2, {"title": "Mara", "author": "Tester", "version": "1.1", "license": lic, "id": "npcupd0001"}, [["npcs", str(src["npc"])]])
	src["spark"] = spark
	src["blessed"] = blessed
	src["embers"] = embers
	return {"upd1": u1, "upd2": u2, "ash": pa, "npc1": n1, "npc2": n2}


func _test_review_b(paths: Dictionary) -> void:
	# ui-pkg-8: a rule condition's title is its key in the file, shown in the importer's language
	var raw := DmcPack.read(str(paths["conds"]))
	var raw_title := ""
	for e: Dictionary in raw["manifest"]["entries"]:
		var full := DmcPack.json_of(raw["files"], str(e["file"]))
		if str(full.get("id", "")) == "-/Prone":
			raw_title = str(full.get("title", ""))
	eq(raw_title, "Prone", "review B: a rule condition's title in the package is its key")
	I18n.setup("de")
	var pre_de := Packages.inspect(str(paths["conds"]))
	var t_de: Array = (pre_de["entries"] as Array).filter(func(e: Dictionary) -> bool: return str(e["id"]) == "-/Prone").map(func(e: Dictionary) -> String: return str(e["title"]))
	eq(t_de, [I18n.t("Prone")], "review B: … shown in the importer's language")
	check(I18n.t("Prone") != "Prone", "review B: (German has its own word)")
	I18n.setup("en")
	# ui-pkg-2: an own condition that lives in ANOTHER world is new for the chosen target
	var ash2 := str(Wiki.create_world("Ash two")["id"])
	var beta := str(Wiki.create_world("Beta")["id"])
	var embers := ""
	var pre := Packages.inspect(str(paths["ash"]))
	for e: Dictionary in pre["entries"]:
		embers = str(PkgConditions.split(str(e["id"]))[1])
	var r1 := Packages.install(pre, {"conditions_target": ash2})
	eq(int(r1["made"]), 1, "review B: own condition into world Ash two")
	var r2 := Packages.install(Packages.inspect(str(paths["ash"])), {"conditions_target": beta})
	check(int(r2["made"]) == 1 and int(r2["skipped"]) == 0, "review B: into world Beta it is made too, not 'already there' (%s)" % str(r2))
	eq(Conditions.label(embers, beta), "Embers", "review B: Beta's tokens read its name")
	eq(PkgConditions.existing_in("x/" + embers, beta), "%s/%s" % [beta, embers], "review B: existing_in the target world")
	eq(PkgConditions.existing_in("x/" + embers, ""), "", "review B: not there globally")
	var r3 := Packages.install(Packages.inspect(str(paths["ash"])), {"conditions_target": beta})
	check(int(r3["made"]) == 0 and int(r3["skipped"]) == 1, "review B: a second import into Beta: already there")
	# ui-pkg-1: an update goes where the package was installed; "keep both" on a rule condition keeps yours
	var frost := str(Wiki.create_world("Frost review")["id"])
	var ri := Packages.install(Packages.inspect(str(paths["upd1"])), {"conditions_target": frost})
	eq(int(ri["made"]), 2, "review B: update pair 1.0 into world Frost review")
	check(not (ConditionStore.global_data()["defs"] as Dictionary).has("Deafened"), "review B: global Deafened untouched by the install")
	ConditionStore.set_def(frost, "Deafened", {"art": {"opacity": 0.3}})
	var pre2 := Packages.inspect(str(paths["upd2"]))
	var plan := PkgUpdate.plan(pre2)
	var st := {}
	for row: Dictionary in plan:
		st[str(row["entry"])] = str(row["status"])
	eq(str(st.get("-/Deafened", "")), "conflict", "review B: Deafened changed on both sides")
	var res := PkgUpdate.apply(pre2, plan, {"-/Deafened": "both"})
	var blessed := ""
	for e: Dictionary in pre2["entries"]:
		if str(e["title"]) == "Blessed Two":
			blessed = str(PkgConditions.split(str(e["id"]))[1])
	eq(str(Conditions.def(blessed, frost).get("scope", "")), "world", "review B: the update's new own condition went to Frost review")
	check(not Conditions.menu_keys("-").has(blessed), "review B: … not to the global set")
	check(not (ConditionStore.global_data()["defs"] as Dictionary).has("Deafened"), "review B: 'keep both' on a rule condition never writes the global one")
	var fd := Conditions.def("Deafened", frost)
	check(is_equal_approx(float(fd["art"]["opacity"]), 0.3) and str(fd["art"]["placement"]) == "over", "review B: … and keeps yours (%s)" % str(fd["art"]))
	check(int(res["copies"]) == 0 and int(res["kept"]) >= 1 and int(res["failed"]) == 0, "review B: counted as kept (%s)" % str(res))
	var rule_entry := {}
	for e: Dictionary in pre2["entries"]:
		if str(e["id"]) == "-/Deafened":
			rule_entry = e["data"]
	eq(PkgAreas.import_copy(rule_entry, Packages.new_import(pre2, {}), "x"), "", "review B: a rule condition is never copied")
	eq(PkgConditions.target_of_rows([{"area": "conditions", "local": ""}, {"area": "conditions", "local": "%s/Deafened" % frost}]), frost, "review B: target from the recorded rows")
	eq(PkgConditions.target_of_rows([{"area": "conditions", "local": "gone-world/Deafened"}]), "", "review B: a gone world → global")
	# NPC update: version 1.1 without token picture and crop clears them
	var wid0 := str(Wiki.worlds()[0]["id"])
	Packages.install(Packages.inspect(str(paths["npc1"])), {"world_id": wid0})
	var local := ""
	for e: Dictionary in Packages.installed_of("npcupd0001").get("entries", []):
		if str(e["area"]) == "npcs":
			local = str(e["local"])
	var n := NpcStore.get_npc(local)
	check(not str(n.get("token_asset", "")).is_empty() and not (n.get("token_crop", {}) as Dictionary).is_empty(), "review B: NPC 1.0 with token picture and crop")
	var npre := Packages.inspect(str(paths["npc2"]))
	var nplan := PkgUpdate.plan(npre)
	check(nplan.any(func(r: Dictionary) -> bool: return str(r["area"]) == "npcs" and str(r["status"]) == "update"), "review B: NPC 1.1 is an update")
	PkgUpdate.apply(npre, nplan)
	n = NpcStore.get_npc(local)
	check(str(n.get("token_asset", "x")).is_empty() and (n.get("token_crop", {"x": 1}) as Dictionary).is_empty(), "review B: the update removed the token picture and the crop (%s, %s)" % [n.get("token_asset"), n.get("token_crop")])
	# ui-pkg-7: a copy under a new key – the package's map tokens carry the new key
	var ward := ConditionStore.add_custom("", "Ward")
	var doc := Model.map("Warded")
	var tok := Model.token("Guard")
	tok["conditions"] = [ward, "Prone"]
	doc["tokens"] = [tok]
	var mid := str(Library.create_item("map", "Warded", {"doc": doc})["id"])
	var pm := out_dir.path_join("ward.timp")
	var bm := Packages.build(pm, {"title": "Ward", "author": "Tester", "version": "1.0", "license": {"spdx": "CC0-1.0"}, "id": "condmap0001"}, [["conditions", "-/" + ward], ["maps", mid]])
	check(bool(bm["ok"]), "review B: map + condition package built")
	var mpre := Packages.inspect(pm)
	var cond_eid := "-/" + ward
	check((mpre["entries"] as Array).any(func(e: Dictionary) -> bool: return str(e["id"]) == cond_eid and not str(e["existing"]).is_empty()), "review B: Ward is already there")
	Packages.install(mpre, {"conditions_target": "", "copy": {cond_eid: true}})
	var ward2 := ""
	for e: Dictionary in ConditionStore.global_data()["custom"]:
		if str(e.get("name", "")) == "Ward" and str(e["key"]) != ward:
			ward2 = str(e["key"])
	check(not ward2.is_empty(), "review B: the copy got its own key")
	var new_map := ""
	for e: Dictionary in Packages.installed_of("condmap0001").get("entries", []):
		if str(e["area"]) == "maps":
			new_map = str(e["local"])
	var nd := Library.load_doc(new_map)
	var conds: Array = ((nd.get("tokens", []) as Array)[0] as Dictionary).get("conditions", []) if not (nd.get("tokens", []) as Array).is_empty() else []
	eq(conds, [ward2, "Prone"], "review B: the imported map's token carries the copy's key")
	eq(((Library.load_doc(mid)["tokens"] as Array)[0] as Dictionary)["conditions"], [ward, "Prone"], "review B: the local map is untouched")
	var im := PkgAreas.Import.new()
	im.remap["condition:custom:A1"] = "custom:B2"
	var ov := {"levels": {"0": {"add": {"tokens": [{"conditions": ["custom:A1", "Prone", 3]}]}}}, "triggers": [{"conditions": [{"type": "x", "key": "custom:A1"}]}]}
	PkgConditions.remap_keys(ov, im)
	eq(ov["levels"]["0"]["add"]["tokens"][0]["conditions"], ["custom:B2", "Prone", 3], "review B: remap_keys rewrites condition lists")
	eq(ov["triggers"][0]["conditions"][0]["key"], "custom:A1", "review B: … and nothing else")
	# ui-pkg-9: into an existing world only the pictures of what it lacks are imported
	var y := str(Wiki.create_world("Merge review")["id"])
	var have := ConditionStore.add_custom(y, "Have")
	ConditionStore.set_def(y, "Stunned", {"art": {"placement": "badge"}})
	var ci := CountingImport.new()
	PkgConditions.merge_world(y, {"custom": [{"key": have, "name": "Have", "art": {"asset_id": "media/a.png"}}, {"key": "custom:NewOne1", "name": "New", "art": {"asset_id": "media/b.png"}}],
		"defs": {"Stunned": {"art": {"asset_id": "media/c.png"}}, "Blinded": {"art": {"asset_id": "media/d.png"}}}}, ci)
	eq(ci.asked, ["media/b.png", "media/d.png"], "review B: merge imports only the added entries' pictures")
	eq(str(Conditions.def("custom:NewOne1", y)["art"]["asset_id"]), "lib-b.png", "review B: … with their new ids")
	check(str(Conditions.def("Stunned", y)["art"]["asset_id"]).is_empty(), "review B: the world's own Stunned stays")
	# ui-pkg-4: looking at a condition set in an empty workspace makes no world
	var here := App.workspace
	var empty := home + "-rb-b2pkg"
	App.set_workspace(empty)
	await Library.wait_idle()
	eq(Wiki.worlds().size(), 0, "review B: an empty workspace")
	PkgImportDialog.open(self, str(paths["conds"]))
	await frames(3)
	var dlg: AcceptDialog
	for w: Node in get_tree().root.get_children():
		if w is AcceptDialog and not w.find_children("*", "PkgImportDialog", true, false).is_empty():
			dlg = w
	check(dlg != null, "review B: import dialog open")
	eq(Wiki.worlds().size(), 0, "review B: opening the preview of a condition set makes no world")
	if dlg != null:
		var idl := dlg.find_children("*", "PkgImportDialog", true, false)[0] as PkgImportDialog
		eq(str(idl.choices()["world_id"]), "", "review B: no world chosen")
		idl.run()
		eq(Wiki.worlds().size(), 0, "review B: installing it makes none either")
		check(Conditions.menu_keys("-").has(str(PkgConditions.split(str((Packages.inspect(str(paths["conds"]))["entries"] as Array).filter(func(e: Dictionary) -> bool: return not str(e["id"]).ends_with("/Prone"))[0]["id"]))[1])), "review B: the set was installed")
		dlg.queue_free()
		await frames(2)
	App.set_workspace(here)
	await Library.wait_idle()
	_remove_tree(empty)
