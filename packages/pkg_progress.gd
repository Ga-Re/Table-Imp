class_name PkgProgress
extends RefCounted
## Reads and imports packages without freezing the window: a package is read on a worker, its entries are made some per frame
## behind a modal progress window (nobody can change the world in between). Short ones are done before a window would show.

const READ_AT_ONCE_BYTES := 4 * 1024 * 1024      # smaller packages are read directly
const QUIET_MS := 250                            # reading shorter than this gets no window
const FIRST_SLICE_MS := 120                      # an import that is done in this time gets none either

static var _busy := false


## Packages.inspect() for a dialog (await).
static func inspect(owner: Node, path: String) -> Dictionary:
	var fa := FileAccess.open(path, FileAccess.READ)
	var size := fa.get_length() if fa != null else 0
	fa = null
	if size <= READ_AT_ONCE_BYTES and not _busy:
		return Packages.inspect(path)
	var tree := Engine.get_main_loop() as SceneTree
	while _busy:                                 # several packages dropped: one after the other
		await tree.process_frame
	_busy = true
	var box := {}
	(func() -> void: box["r"] = await Packages.inspect_async(path)).call()
	var busy: LibBusy = null
	var from := Time.get_ticks_msec()
	while not box.has("r"):
		if busy == null and Time.get_ticks_msec() - from > QUIET_MS:
			busy = LibBusy.open(owner, I18n.t("Import package"), I18n.t("Reading “%s” …") % path.get_file())
		await tree.process_frame
	if busy != null:
		busy.close()
		await tree.process_frame             # a window has one exclusive child: the preview comes after this one is gone
	_busy = false
	return box["r"]


## Run the job over several frames (await). Call it from a dialog's OK: that dialog closes first. -> job.result
static func run(owner: Node, title: String, text: String, job: PkgJob) -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	while _busy:
		await tree.process_frame
	_busy = true
	tree.root.close_requested.connect(job.stop)
	await tree.process_frame
	var busy: LibBusy = null
	var slice := FIRST_SLICE_MS
	while not job.finished:
		var end := Time.get_ticks_msec() + slice
		while job.step() and Time.get_ticks_msec() < end:
			pass
		if job.finished:
			break
		if busy == null:
			busy = LibBusy.open(owner, title, text)
			slice = PkgJob.SLICE_MS
		busy.set_fraction(job.fraction())
		App.keep_smooth()
		await tree.process_frame
	tree.root.close_requested.disconnect(job.stop)
	if busy != null:
		busy.close()
	_busy = false
	if job.files != null and not job.files.failed.is_empty():
		App.toast(I18n.t("%d files of the package could not be read (was it moved or changed?).") % job.files.failed.size(), "error")
	return job.result
