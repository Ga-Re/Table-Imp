class_name MarketSourcesPage
extends VBoxContainer
## "Sources" tab of the marketplace: the list of sources (rows are made by the view), GitHub repositories and files that
## could not be read. Adding: website / feed, GitHub repository, source file, or a file put into the folder.

signal changed                            # files or repositories changed: the view reloads the sources

var view: Control                         # market_view.gd
var list: VBoxContainer                   # filled by the view (_build_source_rows)
var add_btn: Button

var _repo_box: VBoxContainer
var _problem_box: VBoxContainer
var _busy := {}                           # repo id -> true while updating


func _init(p_view: Control) -> void:
	view = p_view
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", UI.s(10))


func build() -> void:
	add_btn = UI.primary(tr("Add source …"), "plus", func() -> void: UI.context_menu(self, [
		[tr("Website, feed or JSON API …"), "globe", func() -> void: view.call("_add_source")],
		[tr("GitHub repository …"), "folder-open", add_repo_dialog],
		[tr("Find package repositories on GitHub …"), "search", find_repos_dialog],
		[tr("Source file (.json) …"), "file-text", _pick_files],
	]))
	add_btn.tooltip_text = tr("Add a website, feed, JSON API, GitHub repository or package index as a source")
	var text := UI.muted(tr("What you add here appears in the marketplace. Every source is a small file that you can edit, share and collect in a GitHub repository."), true)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(UI.hbox([text, UI.button(tr("Open folder"), "folder", func() -> void:
		Store.ensure_dir(MarketSources.dir())
		OS.shell_open(MarketSources.dir()), "Flat", tr("Folder with the source files")), UI.icon_button("refresh-cw", tr("Read the folder again"), func() -> void: changed.emit(), 16), add_btn], 8))
	list = UI.vbox([], 4)
	_repo_box = UI.vbox([], 6)
	_problem_box = UI.vbox([], 4)
	add_child(UI.scroll(UI.margin(UI.vbox([_problem_box, _repo_box, UI.label(tr("SOURCES"), "Small"), list], 10), 0, 0, 4)))
	refresh()


func refresh() -> void:
	if _repo_box == null:
		return
	UI.clear(_problem_box)
	for p: Array in MarketSources.problems:
		_problem_box.add_child(UI.hbox([UI.icon_rect("triangle-alert", 16, AppTheme.WARNING), UI.muted(tr("“%s” cannot be used: %s") % p, true)], 8))
	UI.clear(_repo_box)
	var repos := MarketSources.repos()
	if not repos.is_empty():
		_repo_box.add_child(UI.label(tr("GITHUB REPOSITORIES"), "Small"))
	for r: Dictionary in repos:
		_repo_box.add_child(_repo_row(r))


func _repo_row(r: Dictionary) -> Control:
	var id := str(r["id"])
	var name := UI.label(str(r["name"]))
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	CampaignUi.ellipsis(name)
	var n := (r.get("files", {}) as Dictionary).size()
	var when := Store.i(r.get("updated", 0))
	var status := UI.muted(tr("Updating …") if _busy.has(id) else tr("%d files · updated %s") % [n, Time.get_datetime_string_from_unix_time(when + int(Time.get_time_zone_from_system()["bias"]) * 60, true).left(16)])
	var texts := UI.vbox([name, status], 0)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var upd := UI.button(tr("Update"), "refresh-cw", func() -> void: update_repo(r))
	upd.disabled = _busy.has(id)
	return UI.panel(UI.hbox([UI.icon_rect("folder-open", 18, AppTheme.ACCENT), texts, upd,
		UI.icon_button("external-link", tr("Open website"), func() -> void: OS.shell_open("https://github.com/%s/%s" % [r["owner"], r["repo"]]), 16),
		UI.icon_button("trash-2", tr("Remove"), func() -> void:
			UI.confirm(self, tr("Remove repository"), tr("Remove “%s” and all its sources? Content you have already downloaded stays in the library.") % r["name"], func() -> void:
				MarketSources.remove_repo(id)
				changed.emit(), tr("Remove")), 16)], 8), "Inset")

# ================================================================ add

func add_repo_dialog() -> void:
	var e := UI.line_edit("owner/repository")
	var content := UI.vbox([
		UI.paragraph(tr("Address of a public GitHub repository, or of a folder in it. Every .json file in it is read: source files become sources, single entries are collected in one source."), "Muted"), e], 10)
	var d := UI.dialog(self, tr("Add GitHub repository"), UI.margin(content, 4), func() -> void: add_repo(e.text), tr("Add"), 500)
	d.register_text_enter(e)
	e.grab_focus.call_deferred()


## Repositories that people marked for Table Imp (GitHub topic), to add with one click.
func find_repos_dialog() -> void:
	var rows := UI.vbox([], 6)
	var status := UI.muted(tr("Looking on GitHub …"), true)
	var box := UI.vbox([UI.paragraph(tr("Repositories in which people publish Table Imp packages. Adding one makes its packages appear in the marketplace. Look at what you add: the packages come from their authors, not from Table Imp."), "Muted"),
		status, UI.scroll(rows)], 10)
	box.custom_minimum_size = UI.sv(620, 420)
	(box.get_child(2) as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	UI.dialog(self, tr("Package repositories on GitHub"), box, Callable(), tr("Close"), 660, 480)
	var found: Array = await PkgPublish.find_repositories()
	if not is_instance_valid(rows):
		return
	status.text = tr("No package repositories found (or GitHub is not reachable).") if found.is_empty() else ""
	var have := {}
	for r: Dictionary in MarketSources.repos():
		have["%s/%s" % [r["owner"], r["repo"]]] = true
	for f: Dictionary in found:
		var title := UI.label(str(f["repo"]), "Bold")
		var sub := UI.muted("%s%s★ %d · %s" % [str(f["description"]), " · " if not str(f["description"]).is_empty() else "", int(f["stars"]), str(f["updated"])], true)
		for l: Label in [title, sub]:
			l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var col := UI.vbox([title, sub], 2)
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var add := UI.button(tr("Add"), "plus")
		var repo := str(f["repo"])
		if have.has(repo.to_lower()) or have.has(repo):
			add.text = tr("Added")
			add.disabled = true
		add.pressed.connect(func() -> void:
			add.disabled = true
			var r: Dictionary = await add_repo(repo)
			if is_instance_valid(add):
				add.text = tr("Added") if bool(r.get("ok", false)) else tr("Add")
				add.disabled = bool(r.get("ok", false)))
		rows.add_child(UI.hbox([col, UI.icon_button("external-link", tr("Open website"), func() -> void: OS.shell_open("https://github.com/" + repo), 16), add], 8))


func add_repo(address: String) -> Dictionary:
	var rec := MarketRepo.parse_address(address)
	if rec.is_empty():
		App.toast(tr("This is not the address of a GitHub repository. Example: owner/repository"), "warning")
		return {}
	for r: Dictionary in MarketSources.repos():
		if str(r["id"]) == str(rec["id"]):
			rec = r
	return await update_repo(rec)


## Fetch the repository and report. quiet: only changes are reported, no errors (daily update).
func update_repo(rec: Dictionary, quiet: bool = false) -> Dictionary:
	var id := str(rec["id"])
	if _busy.has(id):
		return {}
	_busy[id] = true
	refresh()
	if not quiet:
		App.toast(tr("Reading “%s” …") % rec["name"], "info")
	var r := await MarketRepo.update(rec)
	_busy.erase(id)
	if not is_instance_valid(self):
		return r
	if bool(r["ok"]):
		MarketSources.save_repo(rec)
		changed.emit()
		if not quiet:
			var text := tr("“%s”: %d sources and %d single entries.") % [rec["name"], r["sources"], r["entries"]]
			if bool(r["truncated"]):
				text += " " + tr("Only the first %d files were read.") % MarketRepo.MAX_FILES
			App.toast(text, "success")
			if not (r["skipped"] as Array).is_empty():
				UI.alert(self, tr("Some files were left out"), "\n".join(PackedStringArray((r["skipped"] as Array).slice(0, 12))))
	else:
		refresh()
		if not quiet:
			UI.alert(self, tr("The repository could not be added") if (rec.get("files", {}) as Dictionary).is_empty() else tr("The repository could not be updated"), str(r["error"]))
	return r


## Once a day, when the marketplace is opened.
func auto_update() -> void:
	if MarketListing.offline:
		return
	for r: Dictionary in MarketSources.repos():
		if Time.get_unix_time_from_system() - float(Store.i(r.get("updated", 0))) > MarketRepo.AUTO_UPDATE:
			r["updated"] = int(Time.get_unix_time_from_system())     # one try per day, also when it fails
			MarketSources.save_repo(r)
			await update_repo(r, true)
			if not is_instance_valid(self):
				return


func _pick_files() -> void:
	UI.pick_file(self, import_files, "open_many", ["*.json;" + tr("Source files")], tr("Add source files"))


func import_files(paths: PackedStringArray) -> void:
	var r := MarketSources.import_files(paths)
	if not (r["added"] as Array).is_empty():
		App.toast(tr("Added: %s") % ", ".join(PackedStringArray(r["added"])), "success")
		changed.emit()
	if not (r["errors"] as Array).is_empty():
		UI.alert(self, tr("Some files could not be used"), "\n".join(PackedStringArray(r["errors"])))
