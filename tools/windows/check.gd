extends Node
## What only a real Windows can show: programs of the system, the clipboard, files in use, the picture of every view.
## The workflow .github/workflows/windows.yml runs it with the Godot of Windows on the data of the finished app:
##   Godot.exe --main-pack "Table Imp.pck" -s C:\…\tools\test.gd -- C:\…\tools\windows\check.gd
## CHECK_OUT = folder for the pictures, CHECK_APP = folder of the unpacked app, CHECK_ZIP = its ZIP, CHECK_PART = system | views | dice | update.
## Runs on other systems too (the parts for Windows are left out): a way to try the script itself.

var failures := 0
var out := OS.get_environment("CHECK_OUT")
var _n := 0


func ok(v: bool, what: String, got: Variant = "") -> void:
	_n += 1
	if v:
		print("ok    ", what)
	else:
		failures += 1
		print("TEST FAIL: ", what, " | ", got)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	print("system ", OS.get_name(), " ", OS.get_version(), " ", Engine.get_architecture_name(), " · ", RenderingServer.get_current_rendering_driver_name(), " · ", RenderingServer.get_video_adapter_name(),
		" · ", RenderingServer.get_current_rendering_method(), " · screen ", DisplayServer.screen_get_size(), " scale ", DisplayServer.screen_get_scale())
	await Library.wait_idle()
	if OS.get_environment("CHECK_PART") in ["views", "dice"]:
		await _views()
	elif OS.get_environment("CHECK_PART") == "update":
		await _whole_update()
	else:
		_texts()
		_files()
		_places()
		await _archives()
		await _network()
		if OS.get_name() == "Windows":
			_secrets()
			await _clipboard()
			_tasks()
			_update()
	ok(Store.pending_writes() == 0, "every file was saved", Store.pending_writes())
	print("windows check: %d checks, %d failures" % [_n, failures])


# ================================================================ the system

func _texts() -> void:
	ok(Platform.shown == OS.get_name(), "the interface speaks for this system")
	if OS.get_name() == "Windows":
		ok(KeyMap.text("edit/undo") == "Ctrl+Z" and KeyMap.text("edit/redo") == "Ctrl+Y", "keys", KeyMap.text("edit/redo"))
		ok(I18n.t("Show in Finder") == "Show in File Explorer" or I18n.t("Show in Finder") == "Show in Finder", "words", I18n.t("Show in Finder"))


func _files() -> void:
	var dir := App.cache_dir("check äöü")
	var p := dir.path_join("Ein Name mit ß.json")
	for i in 3:
		ok(Store.write_json(p, {"n": i}), "writing over a file, %d" % i)
	ok(int((Store.read_json(p, {}) as Dictionary).get("n", -1)) == 2, "and reading it")
	# beside the cache the reading and replacing of files is more careful (Store._write_file), and workers read along
	var q := App.workspace.path_join("check.json")
	for i in 20:
		Store.spawn(func() -> void: Store.read_json(q, {}))
		ok(Store.write_json(q, {"n": i}), "over a file of the workspace, %d" % i)
	Store.join_tasks()
	ok(int((Store.read_json(q, {}) as Dictionary).get("n", -1)) == 19 and Store.pending_writes() == 0, "the last one is there")
	DirAccess.rename_absolute(q, q + ".tmp")
	ok(int((Store.read_json(q, {}) as Dictionary).get("n", -1)) == 19 and not FileAccess.file_exists(q + ".tmp"), "a replacing that was cut off is finished")
	DirAccess.remove_absolute(q)
	for n: String in ["CON", "nul", "LPT1", "Ende. "]:
		var name := Platform.tidy_name(n)
		ok(DirAccess.make_dir_absolute(dir.path_join(name)) == OK and DirAccess.dir_exists_absolute(dir.path_join(name)), "folder “%s”" % name)
	var deep := dir
	for i in 12:
		deep = deep.path_join("ein ziemlich langer Ordnername %02d" % i)
	ok(Store.write_text(deep.path_join("tief.md"), "x") and FileAccess.file_exists(deep.path_join("tief.md")), "a path of %d characters" % deep.length())
	Store.remove_recursive(dir)
	ok(not DirAccess.dir_exists_absolute(dir), "removed again")


func _places() -> void:
	print("home ", Platform.home(), " · user ", OS.get_user_data_dir(), " · documents ", App.default_workspace())
	ok(DirAccess.dir_exists_absolute(Platform.home()), "the home folder")
	print("clouds ", CloudFolders.detect().map(func(d: Dictionary) -> String: return "%s: %s" % [d["label"], d["root"]]))
	print("vaults ", ObsidianVault.vaults())
	print("ffmpeg ", VideoTools.ffmpeg_path())
	print("drives ", CloudFolders._drives())
	ok(not OS.get_system_font_path("Segoe UI" if OS.get_name() == "Windows" else "Helvetica").is_empty(), "the system font")


## RAR and 7z are unpacked by a program of the system (CHECK_7Z = an archive with "a b.txt" and "ä/c.txt").
func _archives() -> void:
	var p := OS.get_environment("CHECK_7Z").replace("\\", "/")
	if p.is_empty():
		return
	var base := App.cache_dir("import_tmp")
	var a: LibArchive = await Store.run_async(func() -> LibArchive: return LibArchive.open(p, base))
	ok(a.error.is_empty() and a.get_files().size() == 2, "7z archive", [a.error, a.get_files()])
	if a.error.is_empty():
		for f in a.get_files():
			ok(a.read_file(f).size() > 0, "“%s” out of it" % f)


func _network() -> void:
	for i: Dictionary in IP.get_local_interfaces():
		print("card ", i.get("friendly", ""), " ", i.get("name", ""), " ", i.get("addresses", []))
	print("address ", Remote.lan_address())
	var res: Dictionary = await Http.fetch("https://api.github.com/repos/Ga-Re/Table-Imp/releases?per_page=1", {"timeout": 20})
	ok(bool(res.get("ok", false)) or int(res.get("code", 0)) in [403, 429], "https", res.get("error", res.get("code", 0)))


func _secrets() -> void:
	ok(SyncSecrets.backend() == "login", "the encryption of the login is used (DMC_TEST_KEYCHAIN=1)", SyncSecrets.backend())
	var long := "x".repeat(20000)
	var t := Time.get_ticks_msec()
	SyncSecrets.put("check", "token", "geheim äöü ✓ \"x\"")
	SyncSecrets.put("check2", "token", long)
	print("put returns after %d ms" % (Time.get_ticks_msec() - t))
	Store.join_tasks()
	SyncSecrets.settle()
	print("encrypted after %d ms" % (Time.get_ticks_msec() - t))
	var kept: Dictionary = App.get_setting(SyncSecrets.SETTING, {})
	ok(str(kept.get("check:token", "")).begins_with(SyncSecrets.SEALED) and not JSON.stringify(kept).contains("geheim"), "nothing readable in the settings")
	SyncSecrets._open.clear()
	SyncSecrets._opened = false
	t = Time.get_ticks_msec()
	ok(SyncSecrets.fetch("check", "token") == "geheim äöü ✓ \"x\"", "read by a new start of the app", SyncSecrets.fetch("check", "token"))
	ok(SyncSecrets.fetch("check2", "token") == long, "a long one too")
	print("read after %d ms" % (Time.get_ticks_msec() - t))
	SyncSecrets.remove("check", "token")
	SyncSecrets.remove("check2", "token")
	ok(SyncSecrets.fetch("check", "token").is_empty(), "removed")
	ok(SyncSecrets.seal(PackedStringArray(["AAAA", "AAAA"]), false) == PackedStringArray(["", ""]), "foreign data is refused, one answer each")


func _clipboard() -> void:
	var img := Image.create(40, 30, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.2, 0.6, 1.0, 1.0))
	img.fill_rect(Rect2i(0, 0, 10, 10), Color(1, 0, 0, 0))
	var p := App.cache_dir("check").path_join("Bild ä.png")
	img.save_png(p)
	var worked: bool = await Store.run_async(NoteImages.copy_windows.bind(p, "![x](Bild ä.png)", p + ".tmp.png"))
	ok(worked, "a picture onto the clipboard")
	await frames(5)
	ok(DisplayServer.clipboard_has_image(), "it is there as a picture")
	var back := DisplayServer.clipboard_get_image()
	ok(back != null and back.get_size() == Vector2i(40, 30), "in its size", back.get_size() if back != null else "none")
	ok(DisplayServer.clipboard_get() == "![x](Bild ä.png)", "and as text", DisplayServer.clipboard_get())
	var set := Platform.powershell("Load-Part 'System.Windows.Forms'\n$l = [Collections.Specialized.StringCollection]::new()\n[void]$l.Add(%s)\n[Windows.Forms.Clipboard]::SetFileDropList($l)" % Platform.ps_text(p.replace("/", "\\")))
	ok(bool(set["ok"]), "a file onto the clipboard", set)
	var files: PackedStringArray = await Store.run_async(NoteImages.files_windows)
	ok(files == PackedStringArray([p]), "copied files are found", files)
	print("text beside a copied file: “", DisplayServer.clipboard_get(), "” picture: ", DisplayServer.clipboard_has_image())


func _tasks() -> void:
	ok(Platform.task_runs(OS.get_process_id()), "this process is running")
	ok(not Platform.task_runs(4), "another one is no Table Imp")
	ok(not Platform.task_runs("Obsidian.exe"), "Obsidian is not")


## The update with a copy of the app that is running while its files are swapped.
func _update() -> void:
	var zip := OS.get_environment("CHECK_ZIP").replace("\\", "/")
	var app := OS.get_environment("CHECK_APP").replace("\\", "/")
	if zip.is_empty() or app.is_empty():
		return
	var exe := app.path_join(AppUpdate.WIN_EXE)
	OS.set_environment("DMC_WORKSPACE", App.cache_dir("other app"))
	var pid := OS.create_process(exe, [])
	OS.delay_msec(8000)
	ok(OS.is_process_running(pid), "the app runs")
	var t := Time.get_ticks_msec()
	var s := AppUpdate.unpack(zip, app.path_join(AppUpdate.STAGE_DIR), AppUpdate.WIN_EXE)
	ok(bool(s["ok"]), "the new version is unpacked", s)
	print("unpacked in %d ms" % (Time.get_ticks_msec() - t))
	FileAccess.open(app.path_join("old.txt"), FileAccess.WRITE).store_string("x")
	var err := AppUpdate.swap_files(app.path_join(AppUpdate.STAGE_DIR), app)
	ok(err.is_empty(), "the files of a running app are swapped", err)
	ok(FileAccess.file_exists(app.path_join(AppUpdate.OLD_DIR).path_join(AppUpdate.WIN_EXE)) and FileAccess.file_exists(exe), "old and new one are there")
	ok(OS.is_process_running(pid), "and it still runs")
	OS.kill(pid)
	OS.delay_msec(1500)
	AppUpdate._clean_windows(app)
	ok(not DirAccess.dir_exists_absolute(app.path_join(AppUpdate.OLD_DIR)), "the old version is gone")
	pid = OS.create_process(exe, [])
	OS.delay_msec(6000)
	ok(OS.is_process_running(pid), "the new one starts")
	OS.kill(pid)


## The whole way: this program – the Godot of the check under the name of the app, beside its data – is the old version. It puts the
## app of CHECK_ZIP in its own place and starts it; the workflow looks at what runs afterwards.
func _whole_update() -> void:
	var s: Dictionary = await AppUpdate.stage(OS.get_environment("CHECK_ZIP").replace("\\", "/"), AppUpdate.bundle_path())
	ok(bool(s["ok"]), "the new version lies ready", s)
	AppUpdate.finish(str(s["staged"]), App.VERSION)


# ================================================================ pictures

func snap(name: String) -> void:
	await frames(4)
	await RenderingServer.frame_post_draw
	get_window().get_texture().get_image().save_webp(out.path_join(name + ".webp"), true, 0.85)
	print("picture ", name)


## Every view once with a small world in it, in CHECK_LANG (CHECK_PACK = its language package).
func _views() -> void:
	App.set_continuous("check", true)
	var lang := OS.get_environment("CHECK_LANG")
	if not lang.is_empty() and lang != "en":
		var r := LanguagePacks.install_file(OS.get_environment("CHECK_PACK").replace("\\", "/"))
		ok(bool(r.get("ok", str(r.get("error", "")).is_empty())), "the language " + lang, r)
		App.set_language(lang)
	App.set_setting("play_ask_attendance", false)
	App.set_setting(Intro.AUTO, false)
	var scene := _world()
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await frames(10)
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(1500, 950)
	await frames(30)
	var dice := OS.get_environment("CHECK_PART") == "dice"
	for v: Array in [] if dice else [["dashboard", {}], ["world", {}], ["campaigns", {"scene_id": scene["id"]}], ["wiki", {}], ["library", {}], ["generators", {"tab": "names"}], ["compendium", {}], ["market", {}],
			["map_editor", {"map_id": scene["map_id"]}], ["scene_editor", {"scene_id": scene["id"]}], ["asset_editor", {"new": true}]]:
		App.navigate(str(v[0]), v[1])
		await frames(50)
		await snap("view-" + str(v[0]))
	App.navigate("play", {"scene_id": scene["id"]})
	await frames(5)
	Play.start_scene(scene)
	await frames(40)
	Play.get_view().fog_reveal_rect(Rect2(300, 300, 2300, 1400))
	Play.mark_fog_dirty()
	Play.add_party_to_initiative()
	for e: Dictionary in Play.active_scene()["encounter"]:
		Play.spawn_entry(e, true, true, Vector2(900, 1500), true)
	Play.initiative.start()
	await frames(60)
	await snap("view-play")
	var t := Time.get_ticks_msec()
	await frames(60)
	print("60 pictures of Play in %d ms" % (Time.get_ticks_msec() - t))
	await _extensions()
	for page: String in PackedStringArray() if dice else PackedStringArray(["general", "keys", "storage", "tv"]):
		SettingsWindow.open({"tab": page})
		await frames(25)
		for w: Node in get_tree().root.find_children("*", "Window", true, false):
			if (w as Window).visible and w is SettingsWindow:
				await RenderingServer.frame_post_draw
				(w as Window).get_texture().get_image().save_webp(out.path_join("settings-%s.webp" % page), true, 0.85)
	ok(true, "every view was shown")


## The dice and the light of the marketplace: written for the Mac so far, the same packages run here.
func _extensions() -> void:
	for id: String in ["dice-3d", "led-light"]:
		var res: Dictionary = await Http.fetch(ExtCatalog.BASE + id + ".timp", {"timeout": 60})
		var p := App.cache_dir("check").path_join(id + ".timp")
		if not bool(res.get("ok", false)) or not Store.write_bytes(p, res["body"]):
			ok(false, "load the extension " + id, res.get("error", ""))
			continue
		var r := Extensions.install(p)
		ok(bool(r["ok"]) and Extensions.is_running(id), "the extension %s runs" % id, r)
	DiceTray.toggle()
	await frames(20)
	print("the dice lie there")
	DiceTray.roll("3d6+2d20")
	await get_tree().create_timer(3.0).timeout
	await snap("dice")
	DiceTray.toggle()
	Extensions.open_setup("led-light")
	await frames(40)
	for w: Node in get_tree().root.find_children("*", "Window", true, false):
		if (w as Window).visible and not w is Popup and (w as Window).get_texture() != null:
			await RenderingServer.frame_post_draw
			(w as Window).get_texture().get_image().save_webp(out.path_join("light-setup.webp"), true, 0.85)
			w.call_deferred("emit_signal", "close_requested")
	await frames(10)


func _world() -> Dictionary:
	var c := Campaigns.create_campaign("Shadows of Greyrock")
	for def: Array in [["Thalia", 29, 36], ["Borin", 17, 44]]:
		var p := Model.player("Player of " + str(def[0]))
		Campaigns.save_player(p)
		var ch := Model.character(str(def[0]))
		ch["player_id"] = str(p["id"])
		ch["hp"] = def[1]
		ch["hp_max"] = def[2]
		Campaigns.save_character(ch)
		(c["character_ids"] as Array).append(ch["id"])
		(c["player_ids"] as Array).append(p["id"])
	Campaigns.save_campaign(c)
	var session := Campaigns.create_session(str(c["id"]), "The third tunnel")
	var doc: Dictionary = (load("res://map/demo/map_demo.gd") as GDScript).call("build_doc")
	doc["tokens"] = (doc["tokens"] as Array).filter(func(t: Dictionary) -> bool: return str(t["kind"]) != "pc")
	var item: Dictionary = Library.create_item("map", "Demo vault", {"doc": doc})
	var s := Campaigns.create_scene(str(c["id"]), str(session["id"]), "The crystal hall")
	s["map_id"] = str(item["id"])
	s["kind"] = "combat"
	var e := Model.encounter_entry("Goblin")
	e["count"] = 2
	e["hp"] = 7
	s["encounter"] = [e]
	Campaigns.save_scene(s)
	return s
