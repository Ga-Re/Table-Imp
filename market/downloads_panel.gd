class_name MarketDownloadsPanel
extends VBoxContainer
## "Downloads" tab of the marketplace: the queue of the `Downloads` autoload with progress bars,
## speed / ETA, pause / resume / cancel / retry, reveal in Finder and "clear finished".
## The files of a multi-file package (jobs sharing `group`) are shown as one foldable entry with
## the overall progress and group actions; every file row keeps its own pause / resume / retry.

const MAX_ROWS := 300
## File rows shown inside one package (an album download can hold thousands of files: the group
## head shows the totals, the rows show problems and running files first).
const GROUP_ROWS := 60
## Order of the file rows inside a package.
const ROW_ORDER := {"failed": 0, "review": 0, "browser": 1, "downloading": 1, "verifying": 1, "importing": 1, "paused": 2, "queued": 3, "canceled": 4, "done": 5}
## English labels, translated in status_text()
const STATE_LABELS := {
	"queued": "Queued", "downloading": "Downloading", "paused": "Paused", "verifying": "Verifying checksum …",
	"importing": "Importing …", "done": "Done", "failed": "Failed", "canceled": "Canceled",
	"browser": "Waiting for the browser download …",
	"review": "Downloaded – please say what is in it",
}
const STATE_ICONS := {
	"queued": "clock", "downloading": "download", "paused": "circle-pause", "verifying": "shield",
	"importing": "library", "done": "circle-check", "failed": "circle-alert", "canceled": "circle-x",
	"browser": "globe",
	"review": "package",
}

var _list: VBoxContainer
var _summary: Label
var _holder: Control
var _pause_all: Button
var _resume_all: Button
var _clear_done: Button
var _rows: Dictionary = {}          # job id -> {root, icon, title, sub, bar, status, buttons, state}
var _groups: Dictionary = {}        # group id -> {root, title, bar, status, buttons, fold, chevron, key}
var _group_open: Dictionary = {}    # group id -> expanded (kept across rebuilds)
var _rebuild_pending := false
var _dirty_groups: Dictionary = {}  # group id -> true (applied once per frame)
var _flush_pending := false


func _ready() -> void:
	add_theme_constant_override("separation", UI.s(10))
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_summary = UI.muted("")
	_summary.clip_text = true
	_summary.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pause_all = UI.button(tr("Pause all"), "pause", func() -> void: Downloads.pause_all())
	_resume_all = UI.button(tr("Resume all"), "play", func() -> void: Downloads.resume_all())
	_clear_done = UI.button(tr("Clear finished"), "eraser", func() -> void: Downloads.clear_finished(), "", tr("Remove finished, failed and canceled entries from the list (the files are kept)"))
	add_child(UI.hbox([
		_summary,
		_pause_all, _resume_all, _clear_done,
		UI.button(tr("Open folder"), "folder-open", _open_folder, "", tr("Show the downloads folder in Finder")),
	]))
	_holder = Control.new()
	_holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_holder)
	Downloads.job_added.connect(_on_job_added)       # methods: disconnected when the panel is freed
	Downloads.jobs_changed.connect(_rebuild_soon)
	Downloads.job_updated.connect(_on_job_updated)
	Downloads.job_finished.connect(_on_job_updated)
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree():
			_rebuild_soon())
	_rebuild()


func _on_job_added(_j: Dictionary) -> void:
	_rebuild_soon()


func _open_folder() -> void:
	var dir: String = Downloads.default_dir()
	Store.ensure_dir(dir)
	OS.shell_show_in_file_manager(dir)


func _rebuild_soon() -> void:
	if _rebuild_pending:
		return
	_rebuild_pending = true
	_rebuild.call_deferred()


func _rebuild() -> void:
	_rebuild_pending = false
	UI.clear(_holder)
	_rows.clear()
	_groups.clear()
	var jobs: Array[Dictionary] = Downloads.jobs()
	if jobs.is_empty():
		_summary.text = tr("No downloads")
		_pause_all.disabled = true
		_resume_all.disabled = true
		_clear_done.disabled = true
		_holder.add_child(UI.full_rect(UI.empty_state("cloud-download", tr("No downloads yet"),
			tr("Packages you download in the marketplace or the compendium appear here – with progress, pause and resume. Interrupted downloads continue after a restart."))))
		return
	_list = UI.vbox([], 8)
	var shown := 0
	var by_group := {}
	for j in jobs:
		var g := str(j.get("group", ""))
		if not g.is_empty():
			if not by_group.has(g):
				by_group[g] = []
			(by_group[g] as Array).append(j)
	var done_groups := {}
	for i in range(jobs.size() - 1, -1, -1):          # newest first
		if shown >= MAX_ROWS:
			break
		var g := str(jobs[i].get("group", ""))
		if g.is_empty() or (by_group[g] as Array).size() < 2:
			_list.add_child(_make_row(jobs[i]))
			shown += 1
		elif not done_groups.has(g):
			done_groups[g] = true
			_list.add_child(_make_group(g, by_group[g]))
			shown += mini((by_group[g] as Array).size(), GROUP_ROWS)
	_holder.add_child(UI.full_rect(UI.scroll(_list)))
	_update_summary()


func _update_summary() -> void:
	var jobs: Array[Dictionary] = Downloads.jobs()
	var active := 0
	var pausable := 0
	var speed := 0.0
	var paused := 0
	var final := 0
	for j in jobs:
		if j["state"] == "paused":
			paused += 1
		if str(j["state"]) in Downloads.FINAL_STATES:
			final += 1
		if str(j["state"]) in Downloads.ACTIVE_STATES:
			active += 1
		if j["state"] == "queued" or j["state"] == "downloading":
			pausable += 1          # jobs waiting for a browser download cannot be paused
		if j["state"] == "downloading":
			speed += float(j.get("speed", 0.0))
	var parts := PackedStringArray([tr("%d download(s)") % jobs.size()])
	if active > 0:
		parts.append(tr("%d active") % active)
		if speed > 1.0:
			parts.append("%s/s" % Store.human_size(speed))
	if paused > 0:
		parts.append(tr("%d paused") % paused)
	_summary.text = " · ".join(parts)
	_pause_all.disabled = pausable == 0
	_resume_all.disabled = paused == 0
	_clear_done.disabled = final == 0


func _make_row(job: Dictionary, in_group: bool = false) -> Control:
	var id := str(job["id"])
	var icon := UI.icon_rect("download", 22 if not in_group else 18, AppTheme.MUTED)
	icon.custom_minimum_size = UI.sv(30, 30) if not in_group else UI.sv(24, 24)
	var title := UI.label(str(job.get("title", job.get("filename", ""))), "H3" if not in_group else "")
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED        # file / package name
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sub := UI.label("", "Small")
	sub.clip_text = true
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.step = 0.001
	bar.show_percentage = false
	bar.custom_minimum_size.y = UI.s(6)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var status := UI.label("", "Small")
	# two lines at most: long reasons (browser-only site, error texts) stay readable in narrow windows
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.max_lines_visible = 2
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var mid := UI.vbox([title, sub, bar, status], 4)
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var buttons := UI.hbox([], 2)
	buttons.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var root: Control = UI.panel(UI.hbox([icon, mid, buttons], 12), "Card" if not in_group else "Inset")
	_rows[id] = {"root": root, "icon": icon, "title": title, "sub": sub, "bar": bar, "status": status, "buttons": buttons, "state": ""}
	_apply(job)
	return root


## One foldable card for the files of a package: title, "n of m files", overall progress bar,
## group actions; the file rows fold out below (animated).
func _make_group(group: String, jobs: Array) -> Control:
	var icon := UI.icon_rect("package", 22, AppTheme.MUTED)
	icon.custom_minimum_size = UI.sv(30, 30)
	var title := UI.label(str(jobs[0].get("group_title", "")), "H3")
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED        # package title
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.step = 0.001
	bar.show_percentage = false
	bar.custom_minimum_size.y = UI.s(6)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var status := UI.label("", "Small")
	status.clip_text = true
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var mid := UI.vbox([title, bar, status], 4)
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var buttons := UI.hbox([], 2)
	buttons.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var files := UI.vbox([], 6)
	var shown_jobs := group_rows(jobs)
	for j: Dictionary in shown_jobs:
		files.add_child(_make_row(j, true))
	if shown_jobs.size() < jobs.size():
		var more := UI.muted(tr("… and %d more files – the line above sums up all of them.") % (jobs.size() - shown_jobs.size()))
		more.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		files.add_child(more)
	var any_problem := false
	for j: Dictionary in jobs:
		if j["state"] == "failed":
			any_problem = true
	var open := bool(_group_open.get(group, jobs.size() <= 4 or any_problem))
	var fold := UI.collapsible(files, open)
	var chevron := UI.icon_button("chevron-down" if open else "chevron-right", tr("Show / hide the files"), func() -> void: _toggle_group(group), 16)
	chevron.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var head := UI.hbox([chevron, icon, mid, buttons], 10)
	var root := UI.panel(UI.vbox([head, fold], 8), "Card")
	_groups[group] = {"root": root, "title": title, "bar": bar, "status": status, "buttons": buttons, "fold": fold, "chevron": chevron, "key": ""}
	_apply_group(group)
	return root


## The file rows of a package that are built: at most GROUP_ROWS, problems and running files first.
static func group_rows(jobs: Array) -> Array:
	if jobs.size() <= GROUP_ROWS:
		return jobs
	var order: Array = []
	for i in jobs.size():
		order.append([int(ROW_ORDER.get(str((jobs[i] as Dictionary).get("state", "")), 3)), i])
	order.sort()
	var out: Array = []
	for k in GROUP_ROWS:
		out.append(jobs[int(order[k][1])])
	return out


func _toggle_group(group: String) -> void:
	if not _groups.has(group):
		return
	var g: Dictionary = _groups[group]
	var fold: Collapsible = g["fold"]
	fold.expanded = not fold.is_expanded()
	_group_open[group] = fold.is_expanded()
	(g["chevron"] as Button).icon = UI.icon("chevron-down" if fold.is_expanded() else "chevron-right", 16)


## "3 of 5 files · 12 MB of 40 MB · 1 failed"
static func group_status_text(sum: Dictionary) -> String:
	var counted: int = int(sum["files"]) - int(sum["canceled"])
	if int(sum.get("browser", 0)) > 0:
		# browser hand-off: the files arrive one by one in the Downloads folder
		var bparts := PackedStringArray([I18n.t("%d/%d received") % [int(sum["done"]), counted],
			I18n.t("waiting for the browser download")])
		if int(sum["failed"]) > 0:
			bparts.append(I18n.t("%d failed") % int(sum["failed"]))
		return " · ".join(bparts)
	var parts := PackedStringArray([I18n.t("%d of %d files") % [int(sum["done"]), counted]])
	if int(sum["total"]) > 0:
		parts.append(I18n.t("%s of %s") % [Store.human_size(int(sum["bytes"])), Store.human_size(int(sum["total"]))])
	elif int(sum["bytes"]) > 0:
		parts.append(Store.human_size(int(sum["bytes"])))
	if float(sum["speed"]) > 1.0:
		parts.append("%s/s" % Store.human_size(float(sum["speed"])))
	if int(sum["active"]) > 0 and int(sum["done"]) < counted:
		parts.append(I18n.t("%d running or queued") % int(sum["active"]))
	if int(sum["paused"]) > 0:
		parts.append(I18n.t("%d paused") % int(sum["paused"]))
	if int(sum["failed"]) > 0:
		parts.append(I18n.t("%d failed") % int(sum["failed"]))
	return " · ".join(parts)


## Which group buttons are needed ("1|0|1|0": active, paused, failed or canceled, finished);
## the buttons are only rebuilt when this changes.
static func group_button_key(sum: Dictionary) -> String:
	var finished: bool = int(sum["active"]) == 0 and int(sum["paused"]) == 0
	var key := "%d|%d|%d|%d" % [int(int(sum["active"]) > 0), int(int(sum["paused"]) > 0),
		int(int(sum["failed"]) + int(sum["canceled"]) > 0), int(finished)]
	if int(sum.get("browser", 0)) > 0:
		key += "|b"
	return key


func _apply_group(group: String) -> void:
	if not _groups.has(group):
		return
	var g: Dictionary = _groups[group]
	var jobs: Array[Dictionary] = Downloads.group_jobs(group)
	var sum: Dictionary = Downloads.summarize(jobs)
	var bar: ProgressBar = g["bar"]
	bar.value = float(sum["fraction"])
	var finished: bool = int(sum["active"]) == 0 and int(sum["paused"]) == 0
	bar.visible = not finished or int(sum["failed"]) > 0
	bar.modulate = Color(1, 1, 1, 0.35) if int(sum["active"]) == 0 else Color.WHITE
	var status: Label = g["status"]
	status.text = group_status_text(sum)
	status.tooltip_text = status.text
	status.add_theme_color_override("font_color", AppTheme.DANGER if int(sum["failed"]) > 0 else (AppTheme.SUCCESS if finished and int(sum["done"]) > 0 else AppTheme.MUTED))
	var key := group_button_key(sum)
	if g["key"] == key:
		return
	g["key"] = key
	var buttons: HBoxContainer = g["buttons"]
	UI.clear(buttons)
	if int(sum.get("browser", 0)) > 0:
		buttons.add_child(UI.icon_button("globe", tr("Open the website again"), func() -> void:
			for j: Dictionary in Downloads.group_jobs(group):
				if j["state"] == "browser":
					Downloads.open_in_browser(str(j["id"]))
					if not str(j.get("browser_page", "")).is_empty():
						break))
	if int(sum["active"]) > int(sum.get("browser", 0)):
		buttons.add_child(UI.icon_button("pause", tr("Pause all files of this package"), func() -> void: Downloads.pause_group(group)))
	if int(sum["paused"]) > 0:
		buttons.add_child(UI.icon_button("play", tr("Resume all files of this package"), func() -> void: Downloads.resume_group(group)))
	if int(sum["failed"]) + int(sum["canceled"]) > 0:
		buttons.add_child(UI.icon_button("rotate-cw", tr("Retry the failed files"), func() -> void: Downloads.retry_group(group)))
	if int(sum["active"]) > 0 or int(sum["paused"]) > 0:
		buttons.add_child(UI.icon_button("x", tr("Cancel all files of this package"), func() -> void: Downloads.cancel_group(group)))
	buttons.add_child(UI.icon_button("trash-2", tr("Remove the package from the list (the files are kept)"), func() -> void: Downloads.remove_group(group)))


func _on_job_updated(job: Dictionary) -> void:
	if not is_visible_in_tree():
		return
	var groups: Array = [str(job.get("group", ""))]
	for a: Variant in job.get("also", []):
		if a is Dictionary:
			groups.append(str((a as Dictionary).get("group", "")))
	var in_group := false
	for g: String in groups:
		if _groups.has(g):
			_dirty_groups[g] = true
			in_group = true
	if _rows.has(str(job.get("id", ""))):
		_apply(job)
	elif not in_group:
		_rebuild_soon()
		return
	# group heads and the summary walk many jobs: once per frame, not once per job update
	if not _flush_pending:
		_flush_pending = true
		_flush.call_deferred()


func _flush() -> void:
	_flush_pending = false
	if not is_inside_tree():
		return
	for g: String in _dirty_groups:
		_apply_group(g)
	_dirty_groups.clear()
	_update_summary()


static func status_text(job: Dictionary) -> String:
	var state := str(job.get("state", ""))
	var bytes := int(job.get("bytes", 0))
	var total := int(job.get("total", -1))
	var parts := PackedStringArray()
	var label: String = I18n.t(str(STATE_LABELS[state])) if STATE_LABELS.has(state) else state
	if state == "failed" and not str(job.get("error", "")).is_empty():
		label += ": " + str(job["error"])
	parts.append(label)
	if state == "done":
		if total > 0 or bytes > 0:
			parts.append(Store.human_size(maxi(total, bytes)))
		if bool(job.get("kept", false)):
			parts.append(I18n.t("kept in the downloads folder"))
		elif bool(job.get("auto_import", false)):
			parts.append(I18n.t("imported into the library"))
	elif state == "browser":
		parts.append(I18n.t("browser-only website – imported automatically from your Downloads folder"))
	elif state != "canceled":
		if total > 0:
			parts.append(I18n.t("%s of %s") % [Store.human_size(bytes), Store.human_size(total)])
		elif bytes > 0:
			parts.append(Store.human_size(bytes))
	if state == "downloading":
		var speed := float(job.get("speed", 0.0))
		if speed > 1.0:
			parts.append("%s/s" % Store.human_size(speed))
		var eta := float(job.get("eta", -1.0))
		if eta >= 0.0:
			parts.append(I18n.t("%s left") % format_eta(eta))
	var info := str(job.get("info", ""))
	if not info.is_empty():
		parts.append(info)
	return " · ".join(parts)


static func format_eta(sec: float) -> String:
	var s := int(ceil(sec))
	if s >= 3600:
		return "%d:%02d h" % [s / 3600, (s % 3600) / 60]
	return "%d:%02d min" % [s / 60, s % 60]


func _apply(job: Dictionary) -> void:
	var row: Dictionary = _rows[str(job["id"])]
	var state := str(job["state"])
	var bytes := int(job["bytes"])
	var total := int(job["total"])
	(row["title"] as Label).text = str(job.get("title", job.get("filename", "")))
	var sub := str(job.get("filename", ""))
	var host := str(job.get("host", ""))
	if not host.is_empty():
		sub += "  ·  " + host
	(row["sub"] as Label).text = sub
	var bar: ProgressBar = row["bar"]
	bar.value = 1.0 if state == "done" else (float(bytes) / float(total) if total > 0 else 0.0)
	bar.modulate = Color(1, 1, 1, 0.35) if state in ["paused", "queued", "canceled", "failed"] else Color.WHITE
	bar.visible = not (state in ["failed", "canceled", "done"])
	var status: Label = row["status"]
	status.text = status_text(job)
	status.tooltip_text = status.text
	status.add_theme_color_override("font_color", AppTheme.DANGER if state == "failed" else (AppTheme.SUCCESS if state == "done" else AppTheme.MUTED))
	if row["state"] == state:
		return
	row["state"] = state
	var colors := {"done": AppTheme.SUCCESS, "failed": AppTheme.DANGER, "downloading": AppTheme.ACCENT, "verifying": AppTheme.ACCENT, "importing": AppTheme.ACCENT}
	(row["icon"] as TextureRect).texture = UI.icon(str(STATE_ICONS.get(state, "download")), 22, colors.get(state, AppTheme.MUTED))
	var buttons: HBoxContainer = row["buttons"]
	UI.clear(buttons)
	var id := str(job["id"])
	match state:
		"queued", "downloading":
			buttons.add_child(UI.icon_button("pause", tr("Pause"), func() -> void: Downloads.pause(id)))
			buttons.add_child(UI.icon_button("x", tr("Cancel"), func() -> void: Downloads.cancel(id)))
		"paused":
			buttons.add_child(UI.icon_button("play", tr("Resume"), func() -> void: Downloads.resume(id)))
			buttons.add_child(UI.icon_button("x", tr("Cancel"), func() -> void: Downloads.cancel(id)))
		"browser":
			buttons.add_child(UI.icon_button("globe", tr("Open the file in the browser again"), func() -> void: Downloads.open_in_browser(id)))
			buttons.add_child(UI.icon_button("x", tr("Stop waiting for this download"), func() -> void: Downloads.cancel(id)))
		"review":
			buttons.add_child(UI.button(tr("Sort …"), "package", func() -> void: Downloads.request_review(id), "Primary"))
			buttons.add_child(UI.icon_button("x", tr("Cancel"), func() -> void: Downloads.cancel(id)))
		"failed", "canceled":
			buttons.add_child(UI.icon_button("rotate-cw", tr("Try again"), func() -> void: Downloads.retry(id)))
			buttons.add_child(UI.icon_button("trash-2", tr("Remove from list"), func() -> void: Downloads.remove(id)))
		"done":
			buttons.add_child(UI.icon_button("trash-2", tr("Remove from list (the file is kept)"), func() -> void: Downloads.remove(id)))
	if state != "canceled" and state != "failed" and state != "browser":
		buttons.add_child(UI.icon_button("folder-open", tr("Show in Finder"), func() -> void: Downloads.reveal(id)))
	var page := str((job.get("provenance", {}) as Dictionary).get("page_url", ""))
	if page.begins_with("http"):
		buttons.add_child(UI.icon_button("external-link", tr("Open page in browser"), func() -> void: OS.shell_open(page)))
