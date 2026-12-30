class_name StartChecks
extends RefCounted
## What the app looks at once after it started, one question after the other (never two dialogs at once):
##   0. the rules package chosen on the first-start page is downloaded (FirstRules, once, toasts only)
##   1. how the last app update went ("updated to X" or "could not be installed"); a copy left by an interrupted one goes
##   2. the chosen language is not installed (an update moved it into a package): download it, or stay with English
##   3. the chosen design is not installed: download it, or use the standard design
##   4. official language packages made for an older app version are fetched again (right after an app update, also when
##      the daily check already ran that day: LanguagePacks.refresh_due)
##   5. a newer app version (at most once a day)
## New versions of the extensions only show in the marketplace and on its sidebar entry (ExtUpdates), without a question.
## Static: it runs on after a scene reload (a language or design switch rebuilds the window).
## Before all of that, migrate_data() (main.gd, right after WikiMigrate, before the first view opens a document) brings the
## workspace's data up to date: the scene editor's one-time move (SceneMigration), again after a workspace switch.

static var _done := false
static var _migrate_hooked := false


## Data migrations that must run before a view opens a map or scene: SceneMigration (map tokens / areas become the start
## setup of the scenes using the map; scene overlays keep only states), once per workspace with a backup. Synchronous.
## Not in headless runs (tests call SceneMigration themselves; the smoke run starts with an empty workspace).
static func migrate_data() -> void:
	if App.is_headless():
		return
	SceneMigration.run_once()
	if not _migrate_hooked:
		_migrate_hooked = true
		# deferred: Library / Campaigns react to the switch first (Library._reload clears is_loaded(), so run_once()
		# then waits for Library.loaded itself) — independent of the order the handlers were connected in
		App.workspace_changed.connect(func() -> void: (func() -> void: SceneMigration.run_once()).call_deferred())


static func run() -> void:
	if _done or App.is_headless():
		return
	_done = true
	var tree := Engine.get_main_loop() as SceneTree
	await tree.process_frame
	ExtUpdates.start()
	await FirstRules.install_pending()
	await AppUpdate.clean_leftovers()
	var upd := AppUpdate.just_updated()
	if not upd.is_empty():
		if bool(upd["ok"]):
			App.toast(I18n.t("Table Imp was updated to version %s.") % str(upd["version"]), "success")
		else:
			App.toast(I18n.t("The update to %s could not be installed. Download it from the project page.") % str(upd["version"]), "error")
	await _missing_language()
	await _missing_design()
	var done: Array = await LanguagePacks.refresh_outdated()
	if I18n.language in done:
		App.toast(I18n.t("The language was updated."), "success")
	var u: Dictionary = await AppUpdate.check_at_start()
	if not u.is_empty():
		await _quiet(tree)
		UpdateDialog.open(tree.root, u)


static func _missing_language() -> void:
	var want := str(App.get_setting("language", I18n.DEFAULT))
	if want == I18n.DEFAULT or I18n.available(want):
		return
	var name := str(LanguagePacks.NAMES.get(want, want))
	if not await ask(I18n.t("Language missing"), I18n.t("The language “%s” is not installed, so the app shows English. Download it now?") % name, I18n.t("Download")):
		App.set_setting("language", I18n.DEFAULT)          # no: English from now on, without asking at every start
		return
	for e: Dictionary in await LanguagePacks.available():
		if str(e["lang"]) == want:
			var err: String = await LanguagePacks.download(e)
			if err.is_empty():
				App.set_language(want)
			else:
				App.toast(I18n.t(err), "error")
			return
	App.toast(I18n.t("This language is not offered right now. Check the internet connection or install it from a file."), "error")


static func _missing_design() -> void:
	var want := AppLooks.missing()
	if want.is_empty():
		return
	var offered: Array = await LookPacks.available()
	var entry: Dictionary = {}
	for e: Dictionary in offered:
		if str(e["id"]) == want:
			entry = e
	var name := str(entry.get("name", want.capitalize()))
	if not await ask(I18n.t("Design missing"), I18n.t("The design “%s” is no longer part of the app; it is a design package now. Download it?") % name, I18n.t("Download")):
		App.set_setting("look", "standard")                # no: the standard design from now on
		return
	if entry.is_empty():
		App.toast(I18n.t("This design is not offered right now. Check the internet connection."), "error")
		return
	var r: Dictionary = await LookPacks.download(entry)
	if bool(r["ok"]):
		AppLooks.choose(want)
	else:
		App.toast(I18n.t(str(r["error"])), "error")


## A yes/no question (await). -> true for the OK button. Without an owner it goes on the main window once no other dialog is
## open there; with one it goes on the owner's window (e.g. over an open dialog).
static func ask(title: String, text: String, ok_text: String, owner: Node = null) -> bool:
	var tree := Engine.get_main_loop() as SceneTree
	var host: Node = UI._host(owner) if owner != null and is_instance_valid(owner) else tree.root
	if host == tree.root:
		await _quiet(tree)
	var d := ConfirmationDialog.new()
	d.title = title
	d.ok_button_text = ok_text
	d.cancel_button_text = I18n.t("Cancel")
	var l := UI.muted(text, true)
	l.custom_minimum_size.x = UI.s(440)
	d.add_child(l)
	var answer := [false]
	d.confirmed.connect(func() -> void:
		answer[0] = true
		d.queue_free())
	d.canceled.connect(d.queue_free)
	d.close_requested.connect(d.queue_free)
	host.add_child(d)
	d.popup_centered()
	await d.tree_exited
	return answer[0]


## Until no dialog is open on the main window.
static func _quiet(tree: SceneTree) -> void:
	while tree.root.get_children().any(func(c: Node) -> bool: return c is Window and (c as Window).visible and (c as Window).exclusive):
		await tree.create_timer(0.5).timeout
