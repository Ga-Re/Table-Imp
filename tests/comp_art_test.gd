extends Node
## Pictures of compendium entries (CompArt): id and name records, global and world layers, monsters (portrait + token,
## the bestiary's records and the old overlay file), the picture row of the Compendium view, the picture filter.
##   DMC_WORKSPACE=$(mktemp -d) tools/godot.sh -s res://tools/test.gd -- res://tests/comp_art_test.gd

var failures := 0
var checks := 0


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


func _entry(src: String, type: String, key: String, name: String, en := "") -> Dictionary:
	var e := {"id": "%s:%s:%s" % [src, type, key], "source": src, "system": "dnd5e-2024", "type": type, "name": name, "summary": "", "tags": [],
		"num": 0.0, "data": {}, "body_md": "Text of " + name, "license": "CC-BY-4.0", "url": ""}
	if not en.is_empty():
		e["name_en"] = en
	return e


func _install(id: String, entries: Array) -> void:
	var p := App.cache_dir("comp_art_test").path_join(id + ".json")
	Store.write_json(p, {"format": 1, "kind": "compendium_source", "manifest": {"id": id, "name": "Pack " + id, "system": "dnd5e-2024", "language": "en",
		"license": "CC-BY-4.0", "version": "1.0"}, "entries": entries})
	var r: Dictionary = await Compendium.install_package(p)
	check(bool(r.get("ok", false)), "package %s installed (%s)" % [id, str(r.get("error", ""))])


func _picture(name: String, color: Color) -> String:
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	img.fill(color)
	var p := App.cache_dir("comp_art_test").path_join(name + ".png")
	img.save_png(p)
	return str(Library.import_file(p, {"category": "other"}).get("id", ""))


func run() -> void:
	I18n.setup("en")
	await Library.wait_idle()
	await _install("arta", [_entry("arta", "monster", "goblin", "Goblin"), _entry("arta", "item", "rope", "Rope"), _entry("arta", "spell", "light", "Light")])
	await _install("artb", [_entry("artb", "monster", "goblin", "Goblin (de)", "Goblin"), _entry("artb", "item", "seil", "Seil", "Rope")])
	for s in Compendium.sources():
		Compendium.set_source_enabled(str(s["id"]), true)
	var wid := str(Wiki.create_world("Artland")["id"])
	var red := _picture("red", Color.RED)
	var blue := _picture("blue", Color.BLUE)
	var green := _picture("green", Color.GREEN)
	check(not red.is_empty() and not blue.is_empty() and not green.is_empty(), "pictures in the library")
	var rope := "arta:item:rope"
	var seil := "artb:item:seil"
	# ---- id and name records
	eq(CompArt.twins(rope), 1, "Rope has a twin in the other source")
	eq(CompArt.twins("arta:spell:light"), 0, "Light has none")
	check(not CompArt.has(rope, "-"), "no picture at first")
	check(CompArt.set_art(rope, {"asset_id": red}), "set for one entry")
	eq(CompArt.picture(rope, "-"), red, "the entry shows it")
	eq(CompArt.picture(seil, "-"), "", "its twin does not")
	CompArt.set_art(rope, {"asset_id": blue}, "", true)
	eq(CompArt.picture(seil, "-"), blue, "a name record applies to the twin")
	eq(CompArt.picture(rope, "-"), blue, "… and replaces the entry's own record")
	eq(str(CompArt.art(seil, "-")["by"]), "name", "origin: by name")
	CompArt.set_art(seil, {"asset_id": green})
	eq([CompArt.picture(seil, "-"), CompArt.picture(rope, "-")], [green, blue], "an id record wins over the name record")
	# ---- world layer
	CompArt.set_art(rope, {"asset_id": red}, wid)
	eq([CompArt.picture(rope, wid), CompArt.picture(rope, "-")], [red, blue], "a world overrides, global stays")
	eq(str(CompArt.art(rope, wid)["from"]), "world", "origin: world")
	Conditions.active_world = wid
	eq(CompArt.picture(rope), red, "no world argument: the active world")
	Conditions.active_world = ""
	eq(CompArt.picture(rope), blue, "no active world: global")
	CompArt.clear(rope, wid, true)
	eq(CompArt.picture(rope, wid), blue, "reset to global")
	check(not CompArt.set_art("nope:item:x", {"asset_id": red}), "an unknown entry is refused")
	check(not CompArt.set_art(rope, {"asset_id": red}, "no-world"), "an unknown world is refused")
	# ---- monsters
	var gob := "arta:monster:goblin"
	EnemyDB.set_overlay(gob, {"environments": ["forest"], "portrait_asset": red, "token_crop": {"x": 0.4, "y": 0.5, "zoom": 2.0}})
	EnemyDB.reset_cache()
	eq(str(EnemyDB.record("cmp:" + gob)["portrait_asset"]), red, "the old overlay's portrait still applies")
	EnemyDB.set_field("cmp:" + gob, "token_asset", blue)
	var a := CompArt.art(gob, "-")
	eq([str(a["portrait_asset"]), str(a["token_asset"])], [red, blue], "first change: the overlay's pictures moved to CompArt")
	check(EnemyDB.legacy_art(gob).is_empty(), "the overlay file forgot the pictures")
	eq(EnemyDB.overlay(gob)["environments"], ["forest"], "… and kept the environments")
	eq(a["token_crop"], {"x": 0.4, "y": 0.5, "zoom": 2.0}, "the crop came along")
	CompArt.set_art(gob, {"token_asset": green}, wid)
	Conditions.active_world = wid
	var rec := EnemyDB.record("cmp:" + gob)
	eq([str(rec["token_asset"]), str(rec["portrait_asset"])], [green, red], "world: its token picture, the global portrait")
	eq(str(TokenArt.of_enemy(rec)["asset_id"]), green, "placed tokens take the world's picture")
	Conditions.active_world = ""
	eq(str(EnemyDB.record("cmp:" + gob)["token_asset"]), blue, "global again")
	# ---- view
	var view: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	view.size = Vector2(1044, 680)
	add_child(view)
	await frames(3)
	view.call("open", {"entry_id": rope})
	await frames(3)
	var bar := view.get("_art_bar") as CompArtBar
	check(bar.visible and bar.entry_id == rope and bar.ctl.has("Well_asset_id"), "an item shows one picture well")
	eq((bar.ctl["Well_asset_id"] as AnimThumb).asset, blue, "the well shows the picture")
	bar.assign("asset_id", red)
	await frames(2)
	var ask := bar.get_node_or_null("ArtScope") as AcceptDialog
	if ask == null:
		for c in get_tree().root.find_children("ArtScope", "AcceptDialog", true, false):
			ask = c
	check(ask != null, "a name with twins asks where the picture applies")
	if ask != null:
		(ask.find_child("AllNamed", true, false) as CheckBox).button_pressed = true
		ask.confirmed.emit()
		ask.hide()
		await frames(2)
	eq([CompArt.picture(rope, "-"), CompArt.picture(seil, "-")], [red, green], "all named: the name record changed, the twin keeps its own")
	bar.assign("asset_id", blue, "id")
	eq(CompArt.picture(rope, "-"), blue, "scope given: no question")
	view.call("_set_world", wid)
	await frames(2)
	eq(bar.target, wid, "world switch reaches the picture row")
	check((bar.ctl["Remove_asset_id"] as Button).disabled, "a world cannot remove a global picture")
	bar.assign("asset_id", green, "id")
	check((bar.ctl["Reset"] as Button).visible and not (bar.ctl["Remove_asset_id"] as Button).disabled, "world picture: reset and remove offered")
	bar.reset()
	eq(CompArt.picture(rope, wid), blue, "reset: global again")
	view.call("_set_world", "")
	view.call("open", {"entry_id": gob})
	await frames(3)
	check(bar.ctl.has("Well_portrait_asset") and bar.ctl.has("Well_token_asset"), "a monster shows portrait and token picture")
	view.call("open", {"entry_id": "arta:spell:light"})
	await frames(3)
	check(bar.drop_file(App.cache_dir("comp_art_test").path_join("red.png")), "a dropped picture file is assigned")
	check(CompArt.has("arta:spell:light", "-"), "… to the shown entry")
	check(not bar.drop_file("/tmp/notes.txt"), "other files are not taken")
	# picture filter
	view.set("_type", "")
	view.set("_pic_filter", "without")
	view.call("_refresh_list")
	var tree := view.get("_tree") as Tree
	var n_without := tree.get_root().get_child_count()
	view.set("_pic_filter", "with")
	view.call("_refresh_list")
	var n_with := tree.get_root().get_child_count()
	view.set("_pic_filter", "")
	view.call("_refresh_list")
	eq(n_with, 4, "with picture: Rope, Seil, Light, Goblin")
	eq(n_with + n_without, tree.get_root().get_child_count(), "with + without = all")
	# ---- cards, info window, sheet thumbnail, TV
	var info := TermLinker.describe(AppLinks.href("cmp", rope))
	eq(str(info.get("picture", "")), CompArt.picture(rope, "-"), "describe() carries the entry's picture")
	var card := TermCard.from_info(info, AppLinks.href("cmp", rope))
	add_child(card)
	check(card.find_child("Picture", true, false) is AnimThumb, "the hover card shows the picture")
	card.queue_free()
	eq(str(AppLinks.resolve(AppLinks.href("cmp", rope))["picture"]), CompArt.picture(rope, "-"), "the info window gets the picture")
	check(SheetGearUI.entry_thumb(null, rope) != null and SheetGearUI.entry_thumb(null, "arta:item:none") == null, "sheet rows: a thumbnail only with a picture")
	check(not view.call("show_on_tv", rope), "no running scene: nothing is shown on the TV")
	# ---- pictures from a folder
	var dir := App.cache_dir("comp_art_test").path_join("bulk")
	Store.ensure_dir(dir.path_join("sub"))
	for fn: String in ["Rope.png", "goblin_token.png", "Goblin-01.png", "sub/light portrait.png", "unknown thing.png", "notes.txt"]:
		if fn.ends_with(".png"):
			var bi := Image.create(8, 8, false, Image.FORMAT_RGBA8)
			bi.fill(Color(randf(), randf(), randf()))
			bi.save_png(dir.path_join(fn))
		else:
			Store.write_text(dir.path_join(fn), "x")
	eq(CompArtBulk.parse_name("/x/Ancient_Red-Dragon token 02.webp"), {"key": "ancient red dragon", "token": true, "cond": ["cond_picture", ""]}, "file names are parsed")
	eq(CompArtBulk.full_key("/x/magic_item/handaxe +1 token.webp"), "handaxe +1", "a name ending in a number is kept as written")
	eq(CompArtBulk.norm("Antipathy/Sympathy"), "antipathy sympathy", "a slash in a name is a separator")
	var found := CompArtBulk.files(dir)
	eq(found.size(), 5, "picture files of the folder and its subfolder")
	var p_all := CompArtBulk.plan(Array(found), [], "-", false)
	eq((p_all["matches"] as Array).size(), 4, "four files match entries")
	eq((p_all["unmatched"] as Array).size(), 1, "one file has no entry")
	var fields := {}
	for m: Dictionary in p_all["matches"]:
		fields[str(m["path"]).get_file()] = str(m["field"])
	eq(fields, {"Rope.png": "asset_id", "goblin_token.png": "token_asset", "Goblin-01.png": "portrait_asset", "light portrait.png": "asset_id"}, "fields by type and file name")
	var p_skip := CompArtBulk.plan(Array(found), [], "-", true)
	eq((p_skip["matches"] as Array).size(), 0, "skip: every matched entry has that picture already")
	CompArt.clear(rope, "", true)
	CompArt.clear(seil, "", true)
	var p_rope := CompArtBulk.plan(Array(found), ["item"], "-", true)
	eq((p_rope["matches"] as Array).size(), 1, "type filter + skip: only Rope is open")
	eq(CompArtBulk.apply(p_rope["matches"], "", true), 1, "one picture assigned")
	check(CompArt.has(rope, "-") and CompArt.has(seil, "-"), "for every entry of the name")
	var bd := CompArtBulk.show_plan(self, dir, "", "")
	check(bd != null and (bd.find_child("Matches", true, false) as Node).get_child_count() == 0, "the dialog lists what is still open (nothing)")
	(bd.find_child("SkipDone", true, false) as CheckBox).button_pressed = false
	await frames(1)
	eq((bd.find_child("Matches", true, false) as Node).get_child_count(), 4, "without skip: all four")
	bd.hide()
	# ---- conditions: a file gives a rule condition or an own one its Compendium picture (not a picture on tokens)
	var cdir := App.cache_dir("comp_art_test").path_join("bulk_cond")
	Store.ensure_dir(cdir)
	var glow := ConditionStore.add_custom("", "Glowing")
	for fn: String in ["prone.png", "Glowing.png"]:
		var ci := Image.create(8, 8, false, Image.FORMAT_RGBA8)
		ci.fill(Color(randf(), randf(), randf()))
		ci.save_png(cdir.path_join(fn))
	var p_cond := CompArtBulk.plan(Array(CompArtBulk.files(cdir)), ["condition"], "-", true)
	var cfields := {}
	for m: Dictionary in p_cond["matches"]:
		cfields[str(m["key"])] = str(m["field"])
	eq(cfields, {"Prone": "cond_picture", glow: "cond_picture"}, "conditions match by name: rule condition and own one")
	eq(CompArtBulk.apply(p_cond["matches"], "", true), 2, "two condition pictures assigned")
	check(Library.has_item(Conditions.picture_of("Prone", "-")) and Library.has_item(Conditions.picture_of(glow, "-")), "… as their Compendium pictures")
	check(str(Conditions.def("Prone", "-")["art"]["asset_id"]).is_empty(), "… not as the picture on tokens")
	# a "… badge" file becomes the condition's symbol at the edge, a "… aura" file its effect below the token – both at once
	for fn: String in ["prone badge.png", "prone aura.png", "Glowing badge.png"]:
		var bi := Image.create(8, 8, false, Image.FORMAT_RGBA8)
		bi.fill(Color(randf(), randf(), randf()))
		bi.save_png(cdir.path_join(fn))
	var p_tok := CompArtBulk.plan(Array(CompArtBulk.files(cdir)), ["condition"], "-", true)
	var tplaces: Array = []
	for m: Dictionary in p_tok["matches"]:
		tplaces.append("%s|%s|%s" % [str(m["key"]), str(m["field"]), str(m["placement"])])
	tplaces.sort()
	var want_places: Array = ["Prone|cond_art|under", "Prone|cond_badge|badge", glow + "|cond_badge|badge"]
	want_places.sort()
	eq(tplaces, want_places, "aura and badge files match, a condition can have both; the Compendium pictures are done")
	eq(CompArtBulk.apply(p_tok["matches"], "", true), 3, "three pictures on tokens assigned")
	var pdef := Conditions.def("Prone", "-")
	check(Library.has_item(str(pdef["art"]["asset_id"])) and str(pdef["art"]["placement"]) == "under", "… the aura lies below the token")
	check(Library.has_item(Conditions.badge_asset(pdef)) and Conditions.badge_asset(pdef) != str(pdef["art"]["asset_id"]), "… and Prone has its symbol next to it")
	check(Library.has_item(Conditions.badge_asset(Conditions.def(glow, "-"))) and Conditions.effect_asset(Conditions.def(glow, "-")).is_empty(), "… the badge is the symbol at the edge")
	# the entry's picture row shows a condition's Compendium picture; a click on the well chooses it
	var cbar := CompArtBar.new()
	add_child(cbar)
	cbar.show_entry(CompConditions.pseudo_id(glow), "")
	check(cbar.visible and cbar.ctl.has("Well_picture") and (cbar.ctl["Choose_picture"] as Button).get_meta("thumb") == cbar.ctl["Well_picture"], "a condition shows its picture well, the well is the button")
	eq((cbar.ctl["Well_picture"] as AnimThumb).asset, Conditions.picture_of(glow, "-"), "… with its Compendium picture")
	cbar.assign("picture", blue)
	eq(Conditions.picture_of(glow, "-"), blue, "assigning from the bar writes the condition's Compendium picture")
	var cw := str(Wiki.create_world("Bar world")["id"])
	cbar.show_entry(CompConditions.pseudo_id(glow), cw)
	check((cbar.ctl["Remove_picture"] as Button).disabled, "a world cannot remove the global picture")
	cbar.assign("picture", red)
	check(Conditions.picture_of(glow, cw) == red and Conditions.picture_of(glow, "-") == blue and not (cbar.ctl["Remove_picture"] as Button).disabled, "a world picture of its own")
	cbar.remove_picture("picture")
	eq(Conditions.picture_of(glow, cw), blue, "removing it falls back to the global picture")
	cbar.queue_free()
	eq(TermLinker.entry_picture({"type": "condition", "name": "Prone", "name_en": "Prone"}), Conditions.picture_of("Prone"), "hover cards show the Compendium picture")
	eq((CompArtBulk.plan(Array(CompArtBulk.files(cdir)), ["condition"], "-", true)["matches"] as Array).size(), 0, "skip: they have one now")
	ConditionStore.reset_def("", "Prone")
	ConditionStore.remove_custom("", glow)
	await frames(2)
	view.queue_free()
	await frames(2)
	print("comp_art_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])
