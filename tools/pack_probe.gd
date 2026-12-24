extends SceneTree
## Runs from the exported pack alone (tools/pack_check.sh starts it): every kind of standard file can be read there.
func _init() -> void:
	_run.call_deferred()
func _run() -> void:
	await process_frame
	var A: Variant = load("res://core/app_assets.gd")
	var failed := [0]
	var P := func(ok: bool, what: String) -> void:
		failed[0] += int(not ok)
		print("PACK ok  " if ok else "PACK FAIL  ", what)
	P.call(FileAccess.file_exists("res://project.binary") and not FileAccess.file_exists("res://tests/look_packs_test.gd") and not FileAccess.file_exists("res://tools/check.gd"), "from the pack, no tests/tools")
	var icons: Variant = load("res://ui/icon_data.gd")
	var names: PackedStringArray = icons.names()
	var bad := 0
	for n in names:
		bad += int(str(icons.svg(n)).is_empty())
	P.call(names.size() > 200 and bad == 0, "icons %d, unreadable %d" % [names.size(), bad])
	P.call(A.files("res://assets/icons/richtext", ["svg"]).size() >= 8, "richtext icons")
	var mt: Variant = load("res://map/map_textures.gd")
	var n2 := 0
	for k: String in mt.defs():
		n2 += int(mt.defs()[k].has("file") and A.image(str(mt.defs()[k]["file"])) != null)
	P.call(n2 == mt.defs().size() and n2 >= 25, "textures from files %d of %d" % [n2, mt.defs().size()])
	P.call(A.image(A.find(A.at("textures/weather"), "clouds", A.IMAGES)) != null, "clouds")
	P.call(A.image(A.at("app/icon.png")) != null and A.image(A.at("app/splash.png")) != null, "icon, splash")
	P.call(load("res://app/app_icon.gd").texture(24) != null, "AppIcon draws")
	var ge: Variant = load("res://gen/gen_engine.gd")
	for d: String in ["item_names_de", "names", "npc", "rumours", "shop", "srd_magic_items", "tavern", "travel", "treasure"]:
		if (ge.data(d) as Dictionary).is_empty(): P.call(false, "data " + d)
	P.call(root.get_node("Compendium").presets().size() > 0, "compendium presets")
	var st: Variant = load("res://sheets/core/sheet_templates.gd")
	P.call(st.list().size() >= 3, "sheet templates")
	var al: Variant = load("res://ui/app_looks.gd")
	print("PACK designs offered: ", al.choices().map(func(c: Array) -> String: return c[1]))
	var ad: Variant = load("res://ui/app_design.gd")
	var plain := 0
	for k: String in ad.parts:
		plain += int(not ad.parts[k].has("_svg"))
	P.call(al.current == "standard" and ad.parts.size() > 30 and plain == 0, "standard design: %d parts, %d without drawing" % [ad.parts.size(), plain])
	var pictures := 0
	var unseen := PackedStringArray()        # also endings in capitals: the pack tells card.PNG from card.png
	for k: String in ad.parts:
		var want: String = A.find(ad.folder, str(ad.parts[k].get("image", "")).get_basename(), A.IMAGES)
		pictures += int(not want.is_empty())
		if ad._bitmap(ad.parts[k], "") != want or (not want.is_empty() and A.image(want) == null):
			unseen.append(k)
	P.call(unseen.is_empty(), "pictures beside the drawings of the design: %d, not used: %s" % [pictures, unseen])
	al.apply("dwarf")
	P.call(al.current == "standard", "a design that is not shipped: standard")
	P.call(A.text(A.at("designs/guide_de.txt")).length() > 500, "design guide")
	var snd := 0
	var all := 0
	for dir: String in ["weather", "ambience", "steps/grass", "steps/leaves"]:
		for f in A.files(A.at("sounds/" + dir), A.AUDIO):
			all += 1
			snd += int(ResourceLoader.exists(f) and load(f) is AudioStream)
	P.call(all > 0 and snd == all, "sounds listed %d, loaded %d" % [all, snd])
	P.call(not FileAccess.file_exists("res://assets/designs/generated.json"), "no manifests")
	print("PACK DONE: %d failed" % failed[0])
	quit(1 if failed[0] > 0 else 0)
