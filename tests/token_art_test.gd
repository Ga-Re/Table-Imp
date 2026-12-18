extends Node
## Token art (package A3): TokenArt, CropDialog, the source keys and every token-creation path — headless:
##   DMC_WORKSPACE=$(mktemp -d) tools/godot.sh -s res://tools/test.gd -- res://tests/token_art_test.gd
## A  resolution rules: character / NPC (own, portrait crop, stat block type) / enemy (library doc, compendium overlay)
## B  crop helpers: default crop, normalize (clamps), uv_rect (inside the picture)
## C  apply / art_own / set_own / use_source / follows / resolve_token
## D  source keys: NPC save keeps token_asset + token_crop with and without a wiki page; enemy overlay + library doc keep
##    token_crop (set_field, records, creature_doc); character token_crop is a sheet state key; app_links picture key
## E  creation paths: Play.token_from_character, SceneFigures.enemy_token / npc_token, apply_type (keeps an own picture),
##    map editor token tool templates, Play.spawn_entry
## F  scene editor: figures follow a source change live; "Picture" sets art_own, "Use the type's picture" clears it;
##    Set type keeps an own picture; re-resolved when the scene is opened again
## G  Play: party + spawned tokens, live follow (enemy type, character), own picture stays, re-resolved on load
## H  CropDialog headless smoke (drag, zoom, reset, result) + the round preview
## I  review fix D: no data loss — art_src, old tokens with a hand-picked picture keep it (resolve, follows, Set type,
##    scene open, Play load), old tokens with their source's picture follow; a monster figure without a type keeps its
##    Picture through Set type; the scene / map editor make the scene's world the conditions' world (and give it back)

var failures := 0
var checks := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(MapOverlay.same(a, b), "%s (got %s, want %s)" % [msg, str(a), str(b)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _creature(name: String, fields: Dictionary = {}) -> String:
	var it := EnemyDB.create_custom(name)
	var id := str(it.get("id", ""))
	var doc := EnemyDB.creature_doc("lib:" + id)
	doc["name"] = name
	doc["hp"] = 11
	doc["ac"] = 12
	doc.merge(fields, true)
	EnemyDB.save_custom(id, doc)
	return "lib:" + id


func _png(path: String, w: int, h: int, color: Color) -> String:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(color)
	img.set_pixel(1, 1, Color(0.1, 0.9, 0.3))
	Store.ensure_dir(path.get_base_dir())
	img.save_png(path)
	return path


func run() -> void:
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	_test_rules()
	_test_crop_math()
	_test_apply()
	_test_legacy()
	await _test_source_keys()
	_test_creation_paths()
	await _test_scene_editor()
	await _test_play()
	await _test_crop_dialog()
	print("token_art_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ---------------------------------------------------------------- A resolution rules

func _test_rules() -> void:
	var ch := Model.character("Brom")
	eq(TokenArt.of_character(ch), {"asset_id": ""}, "(A) character without pictures: initials disc")
	ch["portrait_asset"] = "por-c"
	var a := TokenArt.of_character(ch)
	eq(str(a["asset_id"]), "por-c", "(A) character portrait only: the portrait")
	eq(a.get("art_crop", {}), TokenArt.DEFAULT_CROP, "(A) … with the default crop")
	ch["token_crop"] = {"x": 0.3, "y": 0.2, "zoom": 2.0}
	eq(TokenArt.of_character(ch).get("art_crop", {}), {"x": 0.3, "y": 0.2, "zoom": 2.0}, "(A) … with the character's crop")
	ch["token_asset"] = "tok-c"
	eq(TokenArt.of_character(ch), {"asset_id": "tok-c"}, "(A) character token picture wins (no crop)")

	var orc := _creature("A Orc", {"token_asset": "tok-orc"})
	var ogre := _creature("A Ogre", {"portrait_asset": "por-ogre", "token_crop": {"x": 0.6, "y": 0.3, "zoom": 1.5}})
	var bare := _creature("A Blob")
	eq(TokenArt.of_ref(orc), {"asset_id": "tok-orc"}, "(A) enemy with a token")
	var og := TokenArt.of_ref(ogre)
	eq(str(og["asset_id"]), "por-ogre", "(A) enemy with a portrait only: the portrait")
	eq(og.get("art_crop", {}), {"x": 0.6, "y": 0.3, "zoom": 1.5}, "(A) … cropped as the creature doc says")
	eq(TokenArt.of_ref(bare), {"asset_id": ""}, "(A) enemy without pictures")
	eq(TokenArt.of_ref("lib:gone"), {"asset_id": ""}, "(A) unknown ref")

	var npc := NpcStore.blank("A Mira")
	eq(TokenArt.of_npc(npc), {"asset_id": ""}, "(A) NPC without anything")
	npc["statblock"] = {"ref": ogre, "name": "Ogre"}
	eq(str(TokenArt.of_npc(npc)["asset_id"]), "por-ogre", "(A) NPC without pictures: its stat block type's art")
	npc["portrait_asset"] = "por-mira"
	var na := TokenArt.of_npc(npc)
	eq([str(na["asset_id"]), na.get("art_crop", {})], ["por-mira", TokenArt.DEFAULT_CROP], "(A) NPC portrait: own portrait, default crop")
	npc["token_crop"] = {"x": 0.5, "y": 0.25, "zoom": 1.2}
	eq(TokenArt.of_npc(npc).get("art_crop", {}), {"x": 0.5, "y": 0.25, "zoom": 1.2}, "(A) NPC crop")
	npc["token_asset"] = "tok-mira"
	eq(TokenArt.of_npc(npc), {"asset_id": "tok-mira"}, "(A) NPC token picture wins")

	# compendium monster: record built from the overlay (token_crop survives the whitelist)
	EnemyDB.set_overlay("a3src:monster:wolf", {"portrait_asset": "por-wolf", "token_crop": {"x": 0.4, "y": 0.5, "zoom": 3.0}})
	EnemyDB.reset_cache()
	EnemyDB._load_overlay()
	var rec := EnemyDB._cmp_record({"id": "a3src:monster:wolf", "name": "Wolf", "source": "a3src", "tags": ["type:beast", "cr:1/4"]}, {})
	eq(rec.get("token_crop", {}), {"x": 0.4, "y": 0.5, "zoom": 3.0}, "(A) compendium record carries the overlay's token_crop")
	var wa := TokenArt.of_enemy(rec)
	eq([str(wa["asset_id"]), wa.get("art_crop", {})], ["por-wolf", {"x": 0.4, "y": 0.5, "zoom": 3.0}], "(A) compendium monster: portrait crop")
	EnemyDB.set_overlay("a3src:monster:wolf", {})

# ---------------------------------------------------------------- B crop math

func _test_crop_math() -> void:
	eq(TokenArt.crop_of({}), TokenArt.DEFAULT_CROP, "(B) no token_crop = the default crop")
	eq(TokenArt.DEFAULT_CROP, {"x": 0.5, "y": 0.4, "zoom": 1.0}, "(B) default crop: centre, a bit high, whole width")
	eq(TokenArt.normalize_crop({"x": 2.0, "y": -1.0, "zoom": 50.0}), {"x": 1.0, "y": 0.0, "zoom": TokenArt.ZOOM_MAX}, "(B) normalize clamps")
	eq(TokenArt.normalize_crop({"zoom": 0.2}), {"x": 0.5, "y": 0.4, "zoom": 1.0}, "(B) normalize fills defaults, zoom >= 1")
	# a tall portrait 200 × 400 at zoom 1: the circle is as wide as the picture
	var r := TokenArt.crop_uv_rect(Vector2(200, 400), TokenArt.DEFAULT_CROP)
	check(is_equal_approx(r.size.x, 1.0) and is_equal_approx(r.size.y, 0.5), "(B) uv square of a tall picture: full width, half height (%s)" % str(r))
	check(is_equal_approx(r.get_center().x, 0.5) and is_equal_approx(r.get_center().y, 0.4), "(B) … centred at the crop")
	var r2 := TokenArt.crop_uv_rect(Vector2(200, 400), {"x": 0.9, "y": 0.0, "zoom": 2.0})
	check(r2.position.x >= -0.0001 and r2.end.x <= 1.0001 and r2.position.y >= -0.0001 and r2.end.y <= 1.0001, "(B) the square stays inside the picture (%s)" % str(r2))
	check(is_equal_approx(r2.size.x, 0.5), "(B) zoom 2 halves the square")

# ---------------------------------------------------------------- C apply / own

func _test_apply() -> void:
	var t := Model.token("X")
	TokenArt.apply(t, {"asset_id": "p", "art_crop": {"x": 0.5, "y": 0.4, "zoom": 1.0}})
	check(str(t["asset_id"]) == "p" and t.has("art_crop"), "(C) apply sets asset_id and art_crop")
	TokenArt.apply(t, {"asset_id": "tok"})
	check(str(t["asset_id"]) == "tok" and not t.has("art_crop"), "(C) apply erases art_crop for a token picture")
	TokenArt.apply(t, {"asset_id": ""})
	check(str(t["asset_id"]).is_empty() and not t.has("art_crop") and not t.has("art_own"), "(C) no art: the disc, no extra keys")
	t["art_own"] = true
	TokenArt.apply(t, {"asset_id": "other"})
	check(str(t["asset_id"]).is_empty(), "(C) apply is a no-op on art_own")
	var plain := Model.token("Picture")
	TokenArt.set_own(plain, "img")
	check(str(plain["asset_id"]) == "img" and not plain.has("art_own"), "(C) set_own on a token without a source writes no art_own")
	var ogre := _creature("C Ogre", {"token_asset": "tok-c-ogre"})
	var f := SceneFigures.enemy_token(ogre)
	eq(TokenArt.source_of(f), {"kind": "enemy", "id": ogre}, "(C) source of an enemy figure")
	eq(str(f["asset_id"]), "tok-c-ogre", "(C) the figure has the type's token")
	TokenArt.set_own(f, "mine")
	check(bool(f.get("art_own", false)) and str(f["asset_id"]) == "mine", "(C) set_own on a figure: art_own")
	check(not TokenArt.resolve_token(f) and str(f["asset_id"]) == "mine", "(C) resolve_token leaves an own picture")
	check(not TokenArt.follows(f, "enemy", ogre), "(C) an own picture follows nothing")
	check(TokenArt.use_source(f) and not f.has("art_own") and str(f["asset_id"]) == "tok-c-ogre", "(C) use_source: back to the type's picture")
	check(TokenArt.follows(f, "enemy", ogre) and TokenArt.follows(f, "enemy", "") and not TokenArt.follows(f, "npc", ""), "(C) follows its type")
	var changed := TokenArt.refresh_tokens([f, Model.token("no source")])
	check(changed.is_empty(), "(C) nothing changed, nothing reported")
	EnemyDB.set_field(ogre, "token_asset", "tok-c-ogre-2")
	eq(TokenArt.refresh_tokens([f]), [str(f["id"])], "(C) refresh_tokens reports the changed id")
	eq(str(f["asset_id"]), "tok-c-ogre-2", "(C) … with the new art")
	var lost := SceneFigures.enemy_token(ogre)
	lost["creature_id"] = "gone"
	check(not TokenArt.resolve_token(lost) and str(lost["asset_id"]) == "tok-c-ogre-2", "(C) a gone source leaves the token as it is")

# ---------------------------------------------------------------- I no data loss (review fix D)

func _test_legacy() -> void:
	var bare := _creature("I Bare")
	var ogre := _creature("I Ogre", {"portrait_asset": "por-i-ogre"})
	var orc := _creature("I Orc", {"token_asset": "tok-i-orc"})
	# apply records the picture it set
	var t := Model.token("I")
	TokenArt.apply(t, {"asset_id": "p", "art_crop": TokenArt.DEFAULT_CROP})
	eq(str(t.get("art_src", "")), "p", "(I) apply records art_src")
	TokenArt.apply(t, {"asset_id": ""})
	check(not t.has("art_src"), "(I) no picture: no art_src")
	# the finding's probe: an old token of a type without art, picture picked by hand before this build
	var old := Model.token("Bare")
	old["kind"] = "monster"
	old["creature_id"] = EnemyDB.ref_id(bare)
	old["asset_id"] = "hand-picked"
	check(TokenArt.resolve_token(old), "(I) old hand-picked token: reported (art_own set, to be saved)")
	check(str(old["asset_id"]) == "hand-picked" and bool(old.get("art_own", false)) and not old.has("art_crop"), "(I) … keeps its picture, not blanked (%s)" % str(old))
	check(not TokenArt.resolve_token(old) and str(old["asset_id"]) == "hand-picked", "(I) … and keeps it on the next resolve")
	# a type WITH art does not replace an old hand-picked picture either (refresh_tokens, the load / open path)
	var old2 := Model.token("Ogre")
	old2["kind"] = "monster"
	old2["creature_id"] = EnemyDB.ref_id(ogre)
	old2["asset_id"] = "hand-ogre"
	eq(TokenArt.refresh_tokens([old2]), [str(old2["id"])], "(I) refresh_tokens reports the old token once")
	check(str(old2["asset_id"]) == "hand-ogre" and not old2.has("art_crop") and bool(old2.get("art_own", false)), "(I) old hand-picked picture survives a type with a portrait")
	check(TokenArt.use_source(old2) and str(old2["asset_id"]) == "por-i-ogre" and old2.has("art_crop") and not old2.has("art_own"), "(I) … “Use the type's picture” still gives the type's art")
	# an old token whose picture IS its type's picture (the old factory rule) follows: portrait -> round crop
	var old3 := Model.token("Ogre")
	old3["kind"] = "monster"
	old3["creature_id"] = EnemyDB.ref_id(ogre)
	old3["asset_id"] = "por-i-ogre"
	check(TokenArt.follows(old3, "enemy", ogre), "(I) old token with its type's portrait follows its type")
	check(TokenArt.resolve_token(old3) and old3.has("art_crop") and not old3.has("art_own") and str(old3.get("art_src", "")) == "por-i-ogre", "(I) … and becomes the portrait's crop (%s)" % str(old3))
	var old4 := Model.token("Orc")
	old4["kind"] = "monster"
	old4["creature_id"] = EnemyDB.ref_id(orc)
	old4["asset_id"] = "tok-i-orc"
	TokenArt.resolve_token(old4)
	check(not old4.has("art_own") and str(old4["asset_id"]) == "tok-i-orc", "(I) old token with its type's token picture keeps following")
	EnemyDB.set_field(orc, "token_asset", "tok-i-orc-2")
	check(TokenArt.resolve_token(old4) and str(old4["asset_id"]) == "tok-i-orc-2", "(I) … and takes the type's new token")
	# old NPC token with the stat block type's picture follows; with another one it is its own
	var npc := NpcStore.create("I Grull", {"statblock": {"ref": orc}})
	var nt := Model.token("Grull")
	nt["kind"] = "npc"
	nt["npc_id"] = str(npc["id"])
	nt["asset_id"] = "tok-i-orc-2"
	check(not TokenArt.is_own_picture(nt), "(I) old NPC token with its stat block type's picture follows")
	nt["asset_id"] = "hand-grull"
	check(TokenArt.is_own_picture(nt) and TokenArt.resolve_token(nt) and str(nt["asset_id"]) == "hand-grull", "(I) old NPC token with another picture keeps it")
	# a picture that differs from art_src (remapped, written by another path) is own; the live hub leaves it
	var moved := SceneFigures.enemy_token(orc)
	eq(str(moved.get("art_src", "")), "tok-i-orc-2", "(I) factory figure records art_src")
	moved["asset_id"] = "remapped-id"
	check(TokenArt.is_own_picture(moved) and not TokenArt.follows(moved, "enemy", orc), "(I) a picture other than art_src is own and follows nothing")
	EnemyDB.set_field(orc, "token_asset", "tok-i-orc-3")
	check(TokenArt.resolve_token(moved) and str(moved["asset_id"]) == "remapped-id" and bool(moved.get("art_own", false)), "(I) … resolve keeps it (art_own)")
	var follower := SceneFigures.enemy_token(orc)
	EnemyDB.set_field(orc, "token_asset", "tok-i-orc-4")
	check(TokenArt.resolve_token(follower) and str(follower["asset_id"]) == "tok-i-orc-4", "(I) a picture == art_src still follows")
	# a manual-entry figure (monster, no type yet): its Picture survives Set type (finding tokenart-settype-sourceless)
	var man := SceneFigures.unknown_token("Thug")
	man.erase("unknown")
	SePropsBase.apply_path(man, "__art", "my-orc")
	check(bool(man.get("art_own", false)), "(I) Picture on a monster figure without a type: art_own")
	check(SePropsBase.apply_type(man, ogre) and str(man["asset_id"]) == "my-orc" and not man.has("art_crop"), "(I) … Set type keeps it (%s)" % str(man))
	check(TokenArt.use_source(man) and str(man["asset_id"]) == "por-i-ogre", "(I) … until “Use the type's picture”")
	# an OLD manual-entry figure with a picture (no art_own, no art_src): Set type keeps it too
	var man2 := SceneFigures.unknown_token("Thug")
	man2.erase("unknown")
	man2["asset_id"] = "old-thug"
	check(SePropsBase.apply_type(man2, ogre) and str(man2["asset_id"]) == "old-thug" and bool(man2.get("art_own", false)), "(I) old manual figure: Set type keeps its picture")
	# Set type on a following figure still takes the new type's art
	var fol := SceneFigures.enemy_token(ogre)
	check(SePropsBase.apply_type(fol, orc) and str(fol["asset_id"]) == "tok-i-orc-4" and not fol.has("art_own"), "(I) Set type on a following figure: the new type's art")

# ---------------------------------------------------------------- D source keys

func _test_source_keys() -> void:
	# NPC without a page: the whole doc is the file
	var n1 := NpcStore.create("D Loner", {"portrait_asset": "por-1", "token_asset": "tok-1", "token_crop": {"x": 0.2, "y": 0.3, "zoom": 1.5}})
	var back := NpcStore.get_npc(str(n1["id"]))
	eq([str(back.get("token_asset", "")), back.get("token_crop", {})], ["tok-1", {"x": 0.2, "y": 0.3, "zoom": 1.5}], "(D) NPC create keeps token_asset + token_crop")
	# NPC with a wiki page: the file keeps only OWN
	var c := Campaigns.create_campaign("D Campaign")
	var world := Wiki.world_of(str(c["id"]))
	var n2 := NpcStore.create("D Paged", {"world_id": str(world.get("id", "")), "portrait_asset": "por-2"})
	check(not str(n2.get("page_id", "")).is_empty(), "(D) fixture: the NPC has a wiki page")
	n2["token_asset"] = "tok-2"
	n2["token_crop"] = {"x": 0.6, "y": 0.35, "zoom": 2.0}
	NpcStore.save(n2)
	var file: Variant = Store.read_json(NpcStore.dir_path().path_join(str(n2["id"]) + ".json"))
	check(file is Dictionary and str((file as Dictionary).get("token_asset", "")) == "tok-2" and (file as Dictionary).get("token_crop", {}) == {"x": 0.6, "y": 0.35, "zoom": 2.0},
		"(D) the paged NPC's file keeps token_asset + token_crop (OWN): %s" % str(file))
	check(not (file as Dictionary).has("appearance"), "(D) … and still only OWN keys")
	var n3 := NpcStore.get_npc(str(n2["id"]))
	eq(str(n3.get("token_asset", "")), "tok-2", "(D) read back")
	# old NPC file without the keys loads as before
	var dup := NpcStore.duplicate_npc(str(n2["id"]))
	eq(str(dup.get("token_asset", "")), "tok-2", "(D) a duplicate keeps the token picture")

	# enemy: library doc + set_field + record + creature_doc
	var ogre := _creature("D Ogre", {"portrait_asset": "por-d-ogre"})
	EnemyDB.set_field(ogre, "token_crop", {"x": 0.7, "y": 0.2, "zoom": 1.8})
	eq(Library.load_doc(EnemyDB.ref_id(ogre)).get("token_crop", {}), {"x": 0.7, "y": 0.2, "zoom": 1.8}, "(D) set_field writes the library doc's token_crop")
	eq(EnemyDB.record(ogre).get("token_crop", {}), {"x": 0.7, "y": 0.2, "zoom": 1.8}, "(D) the library record carries token_crop")
	EnemyDB.set_field(ogre, "token_crop", {})
	check(not Library.load_doc(EnemyDB.ref_id(ogre)).has("token_crop") and (EnemyDB.record(ogre).get("token_crop", {"x": 1}) as Dictionary).is_empty(),
		"(D) an empty crop removes the key")
	EnemyDB.set_overlay("a3src:monster:bat", {"token_crop": {"x": 0.1, "y": 0.2, "zoom": 1.1}})
	EnemyDB.reset_cache()
	eq(EnemyDB.overlay("a3src:monster:bat")["token_crop"], {"x": 0.1, "y": 0.2, "zoom": 1.1}, "(D) the overlay keeps token_crop (file)")
	EnemyDB.set_field("cmp:a3src:monster:bat", "portrait_asset", "por-bat")
	EnemyDB.reset_cache()
	var o := EnemyDB.overlay("a3src:monster:bat")
	check(str(o["portrait_asset"]) == "por-bat" and o["token_crop"] == {"x": 0.1, "y": 0.2, "zoom": 1.1}, "(D) another set_field keeps the crop")
	EnemyDB.set_field("cmp:a3src:monster:bat", "token_crop", {})
	EnemyDB.set_field("cmp:a3src:monster:bat", "portrait_asset", "")
	EnemyDB.reset_cache()
	check(not EnemyDB._overlay.has("a3src:monster:bat"), "(D) an overlay without anything is dropped")
	eq(EnemyDB.overlay("x:none")["token_crop"], {}, "(D) overlay default token_crop {}")

	# characters: token_crop is a sheet state key (the crop dialog on the sheet may write it)
	check("token_crop" in SheetDoc.STATE_KEYS, "(D) token_crop in SheetDoc.STATE_KEYS")
	eq(Model.character("x").get("token_crop", null), {}, "(D) Model.character has token_crop {}")
	var ch := Model.character("D Sheet")
	ch["portrait_asset"] = "por-sheet"
	Campaigns.save_character(ch)
	var ses := SheetSession.open(str(ch["id"]))
	if ses != null:
		var r: Dictionary = ses.set_value("token_crop", {"x": 0.5, "y": 0.3, "zoom": 1.4})
		check(bool(r.get("ok", false)), "(D) the sheet session accepts token_crop: %s" % str(r))
		ses.flush()
		eq(Campaigns.get_character(str(ch["id"])).get("token_crop", {}), {"x": 0.5, "y": 0.3, "zoom": 1.4}, "(D) saved with the character")
		ses.close()
	else:
		check(false, "(D) SheetSession.open")

	# links: an enemy link card shows the portrait (it read a wrong key before)
	EnemyDB.set_field(ogre, "token_asset", "tok-d-ogre")
	var lk := AppLinks.resolve(AppLinks.href("enemy", ogre))
	eq(str(lk.get("picture", "")), "por-d-ogre", "(D) link card picture = the portrait (not the token)")

# ---------------------------------------------------------------- E creation paths

func _test_creation_paths() -> void:
	var ch := Model.character("E Hero")
	ch["portrait_asset"] = "por-hero"
	ch["token_crop"] = {"x": 0.45, "y": 0.3, "zoom": 1.25}
	var t := Play.token_from_character(ch)
	eq([str(t["asset_id"]), t.get("art_crop", {})], ["por-hero", {"x": 0.45, "y": 0.3, "zoom": 1.25}], "(E) Play.token_from_character: portrait crop")
	ch["token_asset"] = "tok-hero"
	t = Play.token_from_character(ch)
	check(str(t["asset_id"]) == "tok-hero" and not t.has("art_crop"), "(E) … token picture, no crop")

	var bandit := _creature("E Bandit", {"portrait_asset": "por-bandit"})
	var et := SceneFigures.enemy_token(bandit)
	eq([str(et["asset_id"]), et.get("art_crop", {})], ["por-bandit", TokenArt.DEFAULT_CROP], "(E) SceneFigures.enemy_token: portrait crop (no token picture)")
	var npc := NpcStore.create("E Joss", {"portrait_asset": "por-joss", "statblock": {"ref": bandit, "name": "Bandit"}})
	var nt := SceneFigures.npc_token(npc)
	eq([str(nt["asset_id"]), nt.get("art_crop", {})], ["por-joss", TokenArt.DEFAULT_CROP], "(E) SceneFigures.npc_token: the NPC's portrait crop")
	var npc2 := NpcStore.create("E Nameless", {"statblock": {"ref": bandit, "name": "Bandit"}})
	eq(str(SceneFigures.npc_token(npc2)["asset_id"]), "por-bandit", "(E) npc_token without pictures: the stat block type's art")
	npc["token_asset"] = "tok-joss"
	var nt2 := SceneFigures.npc_token(npc)
	check(str(nt2["asset_id"]) == "tok-joss" and not nt2.has("art_crop"), "(E) npc_token: the NPC's own token wins over its portrait")

	# Set type: a "?" figure takes the type's art; an own picture stays
	var captain := _creature("E Captain", {"token_asset": "tok-captain"})
	var u := SceneFigures.unknown_token("?")
	check(SePropsBase.apply_type(u, captain) and str(u["asset_id"]) == "tok-captain", "(E) apply_type: the type's token")
	var u2 := SceneFigures.unknown_token("?")
	u2["asset_id"] = "hand-picked"
	u2["art_own"] = true
	check(SePropsBase.apply_type(u2, bandit) and str(u2["asset_id"]) == "hand-picked" and not u2.has("art_crop"), "(E) apply_type keeps an own picture")
	check(SePropsBase.apply_type(et, captain) and str(et["asset_id"]) == "tok-captain" and not et.has("art_crop"), "(E) apply_type replaces the old type's crop")
	# gate: a picture chosen for a "?" figure (no source yet) through the props' Picture row survives Set type
	var u3 := SceneFigures.unknown_token("?")
	SePropsBase.apply_path(u3, "__art", "hand-picked-2")
	check(bool(u3.get("art_own", false)), "(E gate) Picture on a \"?\" figure marks it as its own")
	check(SePropsBase.apply_type(u3, captain) and str(u3["asset_id"]) == "hand-picked-2", "(E gate) … and Set type keeps it")
	check(TokenArt.use_source(u3) and str(u3["asset_id"]) == "tok-captain", "(E gate) … until “Use the type's picture”")
	var plain := Model.token("Plain")
	TokenArt.set_own(plain, "img")
	check(not plain.has("art_own"), "(E gate) a plain token without a source still gets no art_own")

	# map editor token tool templates
	var tt: GDScript = load("res://editor/tools/tool_token.gd")
	var ct: Dictionary = tt.call("character_template", {"id": "c1", "name": "Mira", "portrait_asset": "por-mira"})
	eq([str(ct["asset_id"]), ct.get("art_crop", {})], ["por-mira", TokenArt.DEFAULT_CROP], "(E) map editor character template: portrait crop")
	var cr: Dictionary = tt.call("creature_template", {"id": "g1", "name": "Ogre"}, {"portrait_asset": "por-ogre", "token_crop": {"x": 0.5, "y": 0.5, "zoom": 2.0}})
	eq([str(cr["asset_id"]), cr.get("art_crop", {})], ["por-ogre", {"x": 0.5, "y": 0.5, "zoom": 2.0}], "(E) map editor creature template: portrait crop")
	var cr2: Dictionary = tt.call("creature_template", {"id": "g2", "name": "Orc"}, {"token_asset": "tok-orc"})
	check(str(cr2["asset_id"]) == "tok-orc" and not cr2.has("art_crop"), "(E) creature template with a token")

# ---------------------------------------------------------------- F scene editor

func _test_scene_editor() -> void:
	var doc := Model.map("A3 Crossing", 2400, 1600)
	var mid := str(Library.create_item("map", "A3 Crossing", {"doc": doc})["id"])
	var c := Campaigns.create_campaign("F Curse")
	var cid := str(c["id"])
	var world := Wiki.world_of(cid)
	var wid := str(world.get("id", ""))
	var se := Campaigns.create_session(cid, "Session 1")
	var sc := Campaigns.create_scene(cid, str(se["id"]), "Bridge")
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	var sid := str(sc["id"])
	var wolf := _creature("F Wolf", {"token_asset": "tok-wolf"})
	var bear := _creature("F Bear", {"portrait_asset": "por-bear"})
	var mira := NpcStore.create("F Mira", {"world_id": wid, "campaign_ids": [cid], "portrait_asset": "por-fmira"})
	App.set_setting("campaigns_selection", {"campaign_id": cid})
	var ed := SceneEditorView.new()
	add_child(ed)
	await frames(3)
	ed.open({"scene_id": sid})
	await frames(2)
	check(ed.has_map() and ed.scene.active(), "(F) fixture: the scene is open")
	check(not wid.is_empty(), "(I) fixture: the campaign has a world")
	eq(Conditions.active_world, wid, "(I) scene editor: the scene's world is the conditions' world")
	var frozen := ConditionStore.add_custom(wid, "I Frozen")
	eq(Conditions.label(frozen), "I Frozen", "(I) … so a world-only condition has its name on the scene's tokens")
	var ops := ed.figures
	var wid1 := ops.place_enemies(wolf, [Vector2(500, 500)])
	var wid2 := ops.place_enemies(wolf, [Vector2(600, 500)])
	var bid := ops.place_enemies(bear, [Vector2(700, 500)])
	var mid1 := ops.place_npc(str(mira["id"]), Vector2(800, 500))
	check(wid1.size() == 1 and wid2.size() == 1 and bid.size() == 1 and not mid1.is_empty(), "(F) figures placed")
	eq(str(ed.find("token", wid1[0])["asset_id"]), "tok-wolf", "(F) wolf figure: the type's token")
	var bt := ed.find("token", bid[0])
	eq([str(bt["asset_id"]), bt.get("art_crop", {})], ["por-bear", TokenArt.DEFAULT_CROP], "(F) bear figure: portrait crop")
	eq(str(ed.find("token", mid1)["asset_id"]), "por-fmira", "(F) NPC figure: its portrait")
	# own picture through the props' virtual path, one undo step
	var v0 := ed.hist.ur.get_version()
	ed.edit("Picture", [{"kind": "token", "id": wid2[0]}], func(d: Dictionary) -> void: SePropsBase.apply_path(d, "__art", "own-wolf"))
	var w2 := ed.find("token", wid2[0])
	check(str(w2["asset_id"]) == "own-wolf" and bool(w2.get("art_own", false)), "(F) Picture: own picture + art_own")
	eq(ed.hist.ur.get_version(), v0 + 1, "(F) one undo step")
	# live: the type's art changes
	ed.dirty = false
	EnemyDB.set_field(wolf, "token_asset", "tok-wolf-2")
	await frames(1)
	eq(str(ed.find("token", wid1[0])["asset_id"]), "tok-wolf-2", "(F) live: the wolf follows its type")
	eq(str(ed.find("token", wid2[0])["asset_id"]), "own-wolf", "(F) live: the own picture stays")
	check(ed.dirty, "(F) live change marks the scene for saving")
	var node := ed.view.get_token_node(wid1[0])
	check(node != null and str(node.data.get("asset_id", "")) == "tok-wolf-2", "(F) the map node shows it")
	EnemyDB.set_field(bear, "token_crop", {"x": 0.5, "y": 0.2, "zoom": 2.5})
	eq(ed.find("token", bid[0]).get("art_crop", {}), {"x": 0.5, "y": 0.2, "zoom": 2.5}, "(F) live: the crop follows")
	var m := NpcStore.get_npc(str(mira["id"]))
	m["token_asset"] = "tok-fmira"
	NpcStore.save(m)
	var mt := ed.find("token", mid1)
	check(str(mt["asset_id"]) == "tok-fmira" and not mt.has("art_crop"), "(F) live: the NPC figure follows the NPC")
	# "Use the type's picture" and Set type with an own picture
	ed.edit("Use", [{"kind": "token", "id": wid2[0]}], func(d: Dictionary) -> void: TokenArt.use_source(d))
	w2 = ed.find("token", wid2[0])
	check(str(w2["asset_id"]) == "tok-wolf-2" and not w2.has("art_own"), "(F) Use the type's picture")
	ed.undo()
	check(bool(ed.find("token", wid2[0]).get("art_own", false)), "(F) undo brings the own picture back")
	check(ops.set_type(wid2[0], bear), "(F) Set type on the figure with an own picture")
	w2 = ed.find("token", wid2[0])
	check(str(w2["asset_id"]) == "own-wolf" and str(w2.get("creature_id", "")) == EnemyDB.ref_id(bear), "(F) Set type keeps the own picture")
	check(ops.set_type(wid1[0], bear), "(F) Set type on a following figure")
	eq(str(ed.find("token", wid1[0])["asset_id"]), "por-bear", "(F) … takes the new type's art")
	# props panel: Picture row + the button (only with an own picture)
	ed.select([{"kind": "token", "id": wid2[0]}])
	ed.call("_refresh_panel")
	await frames(2)
	var use_btn := ed.panel.find_child("UseSourcePicture", true, false) as Button
	check(use_btn != null and use_btn.visible, "(F) the props show “Use the type's picture” for an own picture")
	if use_btn != null:
		use_btn.pressed.emit()
		await frames(1)
		check(not ed.find("token", wid2[0]).has("art_own") and str(ed.find("token", wid2[0])["asset_id"]) == "por-bear", "(F) the button gives the type's picture back")
	# gate: "Replace image" (inherited from the map editor) is a hand-picked picture too
	var rep := Library.import_file(_png(App.ws("a3_tmp").path_join("replace_tok.png"), 64, 64, Color(0.2, 0.5, 0.3)), {"category": "token"})
	var rep_id := str(rep.get("id", ""))
	check(not rep_id.is_empty(), "(F gate) fixture: a token picture in the library")
	check(ed.replace_image_with("token", wid1[0], rep_id, LibReplace.FOOTPRINT), "(F gate) Replace image on a following figure")
	var rt := ed.find("token", wid1[0])
	check(str(rt["asset_id"]) == rep_id and bool(rt.get("art_own", false)) and not rt.has("art_crop"), "(F gate) … sets art_own (%s)" % str(rt))
	EnemyDB.set_field(bear, "token_crop", {"x": 0.5, "y": 0.3, "zoom": 2.0})
	eq(str(ed.find("token", wid1[0])["asset_id"]), rep_id, "(F gate) … and the type's art change leaves it alone")
	ed.undo()
	check(not ed.find("token", wid1[0]).has("art_own"), "(F gate) undo takes the own picture back")
	# gate: the token tool's "Image" row on a selected token (and its template) is a hand-picked picture
	var mv := MapEditorView.new()
	add_child(mv)
	mv.size = Vector2(1600, 1000)
	await frames(2)
	mv.create_map("A3 Tool", 12, 8, 100.0)
	await frames(2)
	eq(Conditions.active_world, "", "(I) map editor with a map file: the global condition catalogue")
	var tt: GDScript = load("res://editor/tools/tool_token.gd")
	var wolf_t: Dictionary = tt.call("creature_template", {"id": EnemyDB.ref_id(wolf), "name": "Wolf"}, Library.load_doc(EnemyDB.ref_id(wolf)))
	mv.set_tool("token")
	var ttool: EdTool = mv.tool
	ttool.call("set_template", wolf_t)
	ttool.on_press(Vector2(350, 350), {})
	ttool.on_release(Vector2(350, 350), {})
	var placed_list: Array = mv.arr("token")
	check(placed_list.size() == 1, "(F gate) fixture: a wolf token in the map editor")
	if placed_list.size() == 1:
		var tid := str((placed_list[0] as Dictionary)["id"])
		mv.select([{"kind": "token", "id": tid}])
		var form := EdForm.new()
		form.setter = func(_p: String, _v: Variant) -> void: pass
		ttool.call("own_picture_setter", form)
		form.setter.call("asset_id", rep_id)
		var placed := mv.find("token", tid)
		check(str(placed.get("asset_id", "")) == rep_id and bool(placed.get("art_own", false)), "(F gate) token tool Image: the selected token keeps it as its own (%s)" % str(placed))
		check(bool((ttool.get("template") as Dictionary).get("art_own", false)), "(F gate) … the template too")
		form.free()
	mv.queue_free()
	await frames(1)
	# review fix D: old figures (made before art_src) — a hand-picked picture and one with the type's portrait
	var lb := ops.place_enemies(bear, [Vector2(900, 500)])
	var lb2 := ops.place_enemies(bear, [Vector2(1000, 500)])
	var lbt := ed.find("token", lb[0])
	lbt["asset_id"] = "legacy-hand"
	lbt.erase("art_src")
	lbt.erase("art_crop")
	var lbt2 := ed.find("token", lb2[0])
	lbt2["asset_id"] = "por-bear"
	lbt2.erase("art_src")
	lbt2.erase("art_crop")
	ed.dirty = true
	# on open: the art changed while the scene was closed
	ed.close_map()
	await frames(1)
	var bear_id := EnemyDB.ref_id(bear)
	var bdoc := Library.load_doc(bear_id)
	bdoc["token_asset"] = "tok-bear"
	Library.save_doc(bear_id, bdoc)   # straight to the doc (no EnemyDB notify)
	EnemyDB.reset_cache()
	ed.open({"scene_id": sid})
	await frames(2)
	var reopened := ed.find("token", bid[0])
	check(str(reopened.get("asset_id", "")) == "tok-bear" and not reopened.has("art_crop"), "(F) re-resolved when the scene is opened (%s)" % str(reopened.get("asset_id", "")))
	var lre := ed.find("token", lb[0])
	check(str(lre.get("asset_id", "")) == "legacy-hand" and bool(lre.get("art_own", false)), "(I) scene open: an old hand-picked figure keeps its picture (%s)" % str(lre))
	var lre2 := ed.find("token", lb2[0])
	check(str(lre2.get("asset_id", "")) == "tok-bear" and not lre2.has("art_own"), "(I) scene open: an old figure with its type's picture follows (%s)" % str(lre2))
	eq(Conditions.active_world, wid, "(I) reopened: the scene's world again")
	ed.visible = false
	eq(Conditions.active_world, "", "(I) hidden scene editor: the conditions' world is given back")
	check(Conditions.label(frozen) != "I Frozen", "(I) … the world-only condition is unknown outside it")
	ed.visible = true
	eq(Conditions.active_world, wid, "(I) shown again: the scene's world")
	ed.close_map()
	eq(Conditions.active_world, "", "(I) closing the scene gives the conditions' world back (no Play: none)")
	ed.open({"scene_id": sid})
	await frames(2)
	eq(Conditions.active_world, wid, "(I) fixture: open again")
	ed.close_map()
	ed.queue_free()
	await frames(1)

# ---------------------------------------------------------------- G Play

func _test_play() -> void:
	var doc := Model.map("A3 Hall", 2000, 1400)
	var marker := Model.token("Party")
	marker["kind"] = "marker"
	marker["pos"] = [600.0, 600.0]
	(doc["tokens"] as Array).append(marker)
	var mid := str(Library.create_item("map", "A3 Hall", {"doc": doc})["id"])
	var c := Campaigns.create_campaign("G Hall")
	var cid := str(c["id"])
	var ch := Model.character("G Thalia")
	ch["portrait_asset"] = "por-thalia"
	ch["token_crop"] = {"x": 0.5, "y": 0.3, "zoom": 1.5}
	Campaigns.save_character(ch)
	c = Campaigns.get_campaign(cid)
	c["character_ids"] = [str(ch["id"])]
	Campaigns.save_campaign(c)
	var se := Campaigns.create_session(cid, "S")
	var sc := Campaigns.create_scene(cid, str(se["id"]), "Hall")
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	var orc := _creature("G Orc", {"portrait_asset": "por-orc"})
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(2)
	check(Play.is_running() and Play.has_map(), "(G) fixture: the scene runs")
	var pcs := Play.place_party(Vector2(600, 600))
	if Play.token_of_character(str(ch["id"])).is_empty():
		pcs = Play.place_party(Vector2(600, 600))
	var pc := Play.find_token(Play.token_of_character(str(ch["id"])))
	eq([str(pc.get("asset_id", "")), pc.get("art_crop", {})], ["por-thalia", {"x": 0.5, "y": 0.3, "zoom": 1.5}], "(G) party token: portrait crop")
	Play.spawn_entry(EnemyDB.encounter_entry(orc, 2), true, false, Vector2(900, 900), false)
	var orcs := Play.tokens().filter(func(t: Dictionary) -> bool: return str(t.get("creature_id", "")) == EnemyDB.ref_id(orc))
	eq(orcs.size(), 2, "(G) two orcs spawned")
	eq([str(orcs[0]["asset_id"]), orcs[0].get("art_crop", {})], ["por-orc", TokenArt.DEFAULT_CROP], "(G) spawn_entry: portrait crop")
	TokenArt.set_own(orcs[1], "own-orc")
	# live
	EnemyDB.set_field(orc, "token_asset", "tok-orc")
	check(str(orcs[0]["asset_id"]) == "tok-orc" and not (orcs[0] as Dictionary).has("art_crop"), "(G) live: the spawned orc follows its type")
	eq(str(orcs[1]["asset_id"]), "own-orc", "(G) live: the own picture stays")
	var node := Play.get_view().get_token_node(str(orcs[0]["id"]))
	check(node != null and str(node.data.get("asset_id", "")) == "tok-orc", "(G) the map node got it")
	var ch2 := Campaigns.get_character(str(ch["id"])).duplicate(true)
	ch2["token_asset"] = "tok-thalia"
	Campaigns.save_character(ch2)
	pc = Play.find_token(Play.token_of_character(str(ch["id"])))
	check(str(pc.get("asset_id", "")) == "tok-thalia" and not pc.has("art_crop"), "(G) live: the party token follows the character")
	# review fix D: an old token (no art_src) with a hand-picked picture in the saved state
	Play.spawn_entry(EnemyDB.encounter_entry(orc, 1), true, false, Vector2(1100, 900), false)
	var orcs_all := Play.tokens().filter(func(t: Dictionary) -> bool: return str(t.get("creature_id", "")) == EnemyDB.ref_id(orc))
	var legacy: Dictionary = orcs_all[orcs_all.size() - 1]
	legacy["asset_id"] = "legacy-orc"
	legacy.erase("art_src")
	legacy.erase("art_crop")
	legacy["name"] = "Legacy orc"
	# on load: the type changed while the scene was stopped
	Play.stop()
	var orc_id := EnemyDB.ref_id(orc)
	var odoc := Library.load_doc(orc_id)
	odoc["token_asset"] = ""
	odoc["token_crop"] = {"x": 0.5, "y": 0.6, "zoom": 1.3}
	Library.save_doc(orc_id, odoc)
	EnemyDB.reset_cache()
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(2)
	var orcs2 := Play.tokens().filter(func(t: Dictionary) -> bool: return str(t.get("creature_id", "")) == orc_id)
	eq(orcs2.size(), 3, "(G) the orcs are back from the saved state")
	var follower: Dictionary = {}
	var own: Dictionary = {}
	var legacy2: Dictionary = {}
	for t: Dictionary in orcs2:
		if str(t.get("name", "")) == "Legacy orc":
			legacy2 = t
		elif bool(t.get("art_own", false)):
			own = t
		else:
			follower = t
	check(str(legacy2.get("asset_id", "")) == "legacy-orc" and bool(legacy2.get("art_own", false)), "(I) Play load: an old hand-picked token keeps its picture (%s)" % str(legacy2))
	eq([str(follower.get("asset_id", "")), follower.get("art_crop", {})], ["por-orc", {"x": 0.5, "y": 0.6, "zoom": 1.3}], "(G) re-resolved on load")
	eq(str(own.get("asset_id", "")), "own-orc", "(G) the own picture survived save + load")
	Play.stop()

# ---------------------------------------------------------------- H crop dialog

func _test_crop_dialog() -> void:
	var dir := App.ws("a3_tmp")
	var it := Library.import_file(_png(dir.path_join("portrait_tall.png"), 200, 400, Color(0.6, 0.4, 0.3)), {"category": "portrait"})
	check(not it.is_empty(), "(H) fixture: a portrait in the library")
	var aid := str(it.get("id", ""))
	var cd := CropDialog.new().setup(aid, {})
	add_child(cd)
	await frames(2)
	for i in 20:
		if cd.texture != null:
			break
		await frames(2)
	check(cd.texture != null, "(H) the dialog loads the picture")
	eq(cd.result(), {"x": 0.5, "y": 0.4, "zoom": 1.0}, "(H) starts at the default crop")
	cd.zoom_by(2.0)
	check(is_equal_approx(float(cd.result()["zoom"]), 2.0), "(H) zoom")
	var before := cd.result()
	cd.drag_by(Vector2(0, 40))
	check(float(cd.result()["y"]) < float(before["y"]), "(H) dragging the picture down moves the crop up")
	cd.drag_by(Vector2(-10000, 0))
	var uv := CropDialog.uv_rect(cd.texture.get_size(), cd.result())
	check(uv.end.x <= 1.0001, "(H) the crop stays inside the picture")
	var got: Array = []
	cd.crop_changed.connect(func(c: Dictionary) -> void: got.append(c))
	cd.set_crop(CropDialog.DEFAULT_CROP)
	check(got.size() == 1 and is_equal_approx(float(cd.result()["zoom"]), 1.0), "(H) reset + crop_changed")
	var zoom := cd.find_child("Zoom", true, false) as HSlider
	check(zoom != null and is_equal_approx(zoom.value, 1.0), "(H) the zoom slider follows")
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	cd.call("_stage_input", wheel)
	check(float(cd.result()["zoom"]) > 1.05, "(H) the wheel zooms")
	cd.queue_free()
	# the dialog itself
	var done: Array = []
	var dlg := CropDialog.open(self, aid, {"x": 0.5, "y": 0.5, "zoom": 1.5}, func(c: Dictionary) -> void: done.append(c))
	await frames(2)
	check(dlg != null and dlg.is_inside_tree(), "(H) the dialog opens")
	if dlg != null:
		dlg.get_ok_button().pressed.emit()
		await frames(2)
		check(done.size() == 1 and is_equal_approx(float((done[0] as Dictionary)["zoom"]), 1.5), "(H) Apply hands the crop back: %s" % str(done))
	var dlg2 := CropDialog.open(self, aid, {}, func(c: Dictionary) -> void: done.append(c))
	await frames(1)
	if dlg2 != null:
		dlg2.get_cancel_button().pressed.emit()
		await frames(2)
	eq(done.size(), 1, "(H) cancel hands nothing back")
	# round preview
	var rv := CropDialog.round_view(64)
	add_child(rv)
	rv.show_art(aid, {"x": 0.5, "y": 0.4, "zoom": 1.0}, MapToken.DISPOSITION_COLORS["hostile"])
	await frames(4)
	check(rv.asset == aid and rv.ring == MapToken.DISPOSITION_COLORS["hostile"], "(H) round preview set up")
	rv.queue_free()
