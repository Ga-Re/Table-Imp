class_name DesignPreview
extends RefCounted
## A picture of a design without switching the app to it: a small sample interface (card, buttons, tabs, list, toggle,
## input) is built in that design, the design in use is applied again at once, and the sample is drawn into an off-screen
## SubViewport. Pictures are kept in the settings folder (user://design_preview/, per design, accent colour and folder stamp):
## also before a workspace exists (first start).
## Requests are drawn one after the other.

const W := 560
const H := 340

static var _queue: Array = []            # [[owner, look, cb]]
static var _busy := false
static var _textures: Dictionary = {}    # key -> Texture2D
static var _trials: Array = []           # keys of pictures with choices that are not in use (memory only)
const TRIALS_MAX := 40


static func _dir() -> String:
	var iso := OS.get_environment("DMC_WORKSPACE")            # checks and tests: never the real settings folder
	var d := (iso.path_join("design_preview") if not iso.is_empty() else OS.get_user_data_dir().path_join("design_preview"))
	Store.ensure_dir(d)
	return d


## What the picture depends on: design, accent, its files (own folder stamp / design.json of a package), ornament level,
## language (the sample has texts) and the icons in use.
## opts: choices that are not in use yet (see request()).
static func key_of(look: String, opts: Dictionary = {}) -> String:
	var acc := str((App.settings.get("accents", {}) as Dictionary).get(look, "")) if App.settings.get("accents") is Dictionary else ""
	if opts.has("accent"):
		acc = str(opts["accent"])
	var b := AppLooks._builtin(look)
	var stamp := DesignFolder.stamp(look) if look.contains(":") else (_shipped(str(b[1])) + App.VERSION.hash() if b.size() == 2 else 0)      # the exported app knows no file times
	var version := AppLooks.wanted("", str(opts.get("mode", AppLooks.mode_setting())))       # "" = as the design was made
	return "%s%s-%d-%s-%s-%x" % [_stem(look, version), acc.trim_prefix("#"), stamp, str(opts.get("ornament", AppDesign.level)), I18n.language,
		str(opts.get("icons", IconPacks.chosen())).hash()]


static var _stamps := {}                 # folder of a design of the app -> its stamp


## Designs of the app do not change while it runs: their folders are looked at once (every picture asks two or three times).
static func _shipped(folder: String) -> int:
	if not _stamps.has(folder):
		_stamps[folder] = DesignFolder.stamp_of(folder)
	return _stamps[folder]


## The beginning of all file names of one version of a design ("" = as it was made).
static func _stem(look: String, version: String) -> String:
	return "%s.%s-" % [_name_of(look), version]


static func _name_of(look: String) -> String:
	return Store.safe_filename(look.replace(":", "_"))


## cb(texture: Texture2D or null). owner: the node that asks (nothing is drawn for it once it is gone).
## opts: the design with choices that are NOT in use yet – {accent: "#rrggbb" | "", ornament: "full" | "light" | "off",
## icons: icon set id, mode: "light" | "dark" | "system" | ""}. Left out = as saved. Such a picture is kept in memory only.
static func request(owner: Node, look: String, cb: Callable, opts: Dictionary = {}) -> void:
	var k := key_of(look, opts)
	if _textures.has(k):
		cb.call(_textures[k])
		return
	var trial := k != key_of(look, {"mode": opts["mode"]} if opts.has("mode") else {})
	opts = opts.duplicate() if trial else {"mode": opts["mode"]} if opts.has("mode") else {}
	if trial:
		opts["trial"] = true
	var file := _dir().path_join(k + ".png")
	if not trial and FileAccess.file_exists(file):
		var img := Image.load_from_file(file)
		if img != null and not img.is_empty():
			img.convert(Image.FORMAT_RGBA8)
			_keep(look, k, ImageTexture.create_from_image(img))
			cb.call(_textures[k])
			return
	_queue.append([owner, look, cb, opts])
	if not _busy:
		_next()


## Only the newest picture of each version of a design is kept (in memory and as a file): an accent or ornament change makes new ones.
static func _keep(look: String, k: String, tex: Texture2D) -> void:
	var prefix := ""                                           # the light and the dark picture are kept side by side
	for v: String in ["", AppLooks.LIGHT, AppLooks.DARK]:
		if k.begins_with(_stem(look, v)):
			prefix = _stem(look, v)
	for old: String in _textures.keys():
		if old != k and old.begins_with(prefix):
			_textures.erase(old)
	for f in DirAccess.get_files_at(_dir()):
		if (f.begins_with(prefix) or f.begins_with(_name_of(look) + "-")) and f.get_basename() != k:
			DirAccess.remove_absolute(_dir().path_join(f))
	_textures[k] = tex


static func _next() -> void:
	while not _queue.is_empty():
		var job: Array = _queue.pop_front()
		if is_instance_valid(job[0]) and (job[0] as Node).is_inside_tree() and DisplayServer.get_name() != "headless":
			_busy = true
			# the picture needs frames: the app saves power while nothing moves and would draw it only with the next
			# mouse movement
			App.set_continuous("design_preview", true)
			_draw.call_deferred(str(job[1]), job[2], job[3])
			return
		if (job[2] as Callable).is_valid():
			(job[2] as Callable).call(null)
	_busy = false
	App.set_continuous("design_preview", false)


## The design is applied only while the sample is BUILT (the theme and every picture of the sample are taken from it then),
## and the design in use is back before the next frame: nothing else in the app ever sees the previewed design.
## The SubViewport hangs under the tree root, so a scene reload while it renders does not break the queue.
static func _draw(look: String, cb: Callable, opts: Dictionary = {}) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var before := AppLooks.current
	var k := key_of(look, opts)
	# choices that are not in use yet stand in the settings only while the sample is built (never written to the file)
	var saved := {}
	if not opts.is_empty():
		for key: String in ["accents", "ornament", IconPacks.SETTING, AppLooks.MODE_SETTING]:
			saved[key] = [App.settings.has(key), App.settings.get(key)]
		if opts.has("accent"):
			var all: Dictionary = (App.settings.get("accents", {}) as Dictionary).duplicate() if App.settings.get("accents") is Dictionary else {}
			if str(opts["accent"]).is_empty():
				all.erase(look)
			else:
				all[look] = str(opts["accent"])
			App.settings["accents"] = all
		if opts.has("ornament"):
			App.settings["ornament"] = str(opts["ornament"])
		if opts.has("mode"):
			App.settings[AppLooks.MODE_SETTING] = str(opts["mode"])
		if opts.has("icons"):
			App.settings[IconPacks.SETTING] = str(opts["icons"])
	# the pictures of the design in use stay alive: what is drawn with them (window frame, marks) is not drawn again
	# after the switch back, and a freed picture would show as a white area
	var held := [AppDesign._cache.duplicate(), UI._svg_cache.duplicate()]
	AppLooks.apply(look)
	var vp := SubViewport.new()
	vp.size = Vector2i(UI.s(W), UI.s(H))
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var root := Control.new()
	root.theme = AppTheme.build()
	root.size = Vector2(vp.size)
	vp.add_child(root)
	_sample(root)
	for key: String in saved:
		if bool(saved[key][0]):
			App.settings[key] = saved[key][1]
		else:
			App.settings.erase(key)
	AppLooks.apply(before)                   # back to the design in use before anything else runs
	AppDesign._cache.merge(held[0], true)    # the very same pictures again (same design, same keys)
	UI._svg_cache.merge(held[1], true)
	tree.root.add_child(vp)
	await tree.process_frame
	await RenderingServer.frame_post_draw
	var img: Image = vp.get_texture().get_image() if is_instance_valid(vp) else null
	if is_instance_valid(vp):
		vp.queue_free()
	var tex: Texture2D = null
	if img != null and not img.is_empty():
		img.convert(Image.FORMAT_RGBA8)     # the renderer wants RGBA (an RGB picture is converted with a warning)
		tex = ImageTexture.create_from_image(img)
		if not opts.has("trial"):
			img.save_png(_dir().path_join(k + ".png"))
			_keep(look, k, tex)
		else:
			# a trial picture: in memory only, a handful at most
			if _trials.size() >= TRIALS_MAX:
				_textures.erase(_trials.pop_front())
			_trials.append(k)
			_textures[k] = tex
	if cb.is_valid():
		cb.call(tex)
	_next()


## The sample interface in the design that is applied right now.
static func _sample(root: Control) -> void:
	var bg := ColorRect.new()
	bg.color = AppTheme.BG
	root.add_child(UI.full_rect(bg))
	if AppDesign.rich():
		var b := AppDesign.backdrop()
		if b != null:
			root.add_child(UI.full_rect(b))
	var tabs := AppTabs.new()
	for t: Array in [["overview", I18n.t("Overview"), "layout-dashboard"], ["wiki", I18n.t("Wiki"), "book-open"], ["settings", I18n.t("Settings"), "settings"]]:
		tabs.add_tab(str(t[0]), str(t[1]), str(t[2]))
	var list := UI.vbox([], 4)
	for r: Array in [["map-pin", "Grauenfels", I18n.t("Town")], ["user", "Mara", I18n.t("NPC")]]:
		list.add_child(UI.hbox([UI.icon_rect(str(r[0]), 16, AppTheme.ACCENT), UI.label(str(r[1])), UI.spacer(), UI.muted(str(r[2]))], 8))
	var body := UI.vbox([
		UI.muted(I18n.t("A fortress town above the ferry."), true),
		list,
		UI.hbox([UI.toggle(I18n.t("On the phones"), true), UI.spacer(), UI.chip(I18n.t("Rumour"), true)], 8),
		UI.line_edit(I18n.t("Search …")),
		UI.hbox([UI.primary(I18n.t("Start"), "play"), UI.button(I18n.t("Edit"), "pencil"), UI.icon_button("ellipsis", "")], 8),
	], 10)
	var card := UI.card("Grauenfels", body, [], "map-pin")
	var col := UI.vbox([UI.hbox([UI.h1("TABLE IMP")], 8), tabs, card], 10)
	root.add_child(UI.full_rect(UI.margin(col, 18)))
