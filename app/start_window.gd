class_name StartWindow
extends RefCounted
## The app start: only the app icon floats on the screen while the app builds itself behind it, then the start screen fades
## in, complete. There is one window all the time: project.godot opens it frameless and see-through in the size of the
## screen (window/size/borderless, transparent; boot_splash/bg_color without alpha), the engine draws the icon into it, and
##   prepare(win)          puts it where the app stood last time and takes over the icon,
##   ready_to_show(view)   waits until the first view has its pictures (at most MAX_WAIT_MS),
##   reveal(win, shell)    turns it into the normal window and fades the shell in.
## Only the first build in an app process does this. Runs of a script (-s: tests, screenshots) and headless runs get the
## normal window at once (App._ready → setup).

const MAX_WAIT_MS := 1000                # a picture that takes longer comes in later
## macOS fades the frameless window out by itself when it gets its frame; the icon is drawn that long.
const FRAME_S := 0.25
const FADE_S := 0.22
## Drawn, but not seen: pictures and shaders are on the graphics card before the shell fades in.
const UNSEEN := 0.004
const CONT_KEY := "start_window"
const SPLASH := "app/splash.png"         # in assets/; the engine shows the same file before (project.godot, boot_splash/image)

const LAST_MAP := "start_last_map"      # setting: the picture the start screen showed last

static var _active := false
static var _icon: TextureRect


## The start picture is up (the window has no frame yet).
static func active() -> bool:
	return _active


## Once, before the main scene: a run of a script has no start picture.
static func setup(win: Window, scripted: bool) -> void:
	_active = win.borderless and not scripted and not App.is_headless()
	if scripted and not App.is_headless():
		_solid(win)


static func _solid(win: Window) -> void:
	if win.borderless:                       # macOS fades the window out and in for every change of its frame
		win.borderless = false
	win.transparent_bg = false
	win.transparent = false


## Where the window belongs: {mode, rect (its frameless place), frame (saved place of a normal window, else empty)}.
## Pure (tests). screens: usable rects; current: the screen the window opened on.
static func target(saved: Dictionary, screens: Array, current: int, min_size: Vector2i) -> Dictionary:
	var mode := str(saved.get("mode", "maximized"))
	var fits := WindowState.fits(saved, screens, min_size)
	var frame := Rect2i(int(saved["x"]), int(saved["y"]), int(saved["w"]), int(saved["h"])) if fits else Rect2i()
	if mode == "windowed" and fits:
		return {"mode": mode, "rect": frame, "frame": frame}
	var at := int(saved.get("screen", current))
	if at < 0 or at >= screens.size():
		at = current
	return {"mode": "fullscreen" if mode == "fullscreen" else "maximized", "rect": screens[at], "frame": frame}


static func _target(win: Window) -> Dictionary:
	var v: Variant = App.get_setting(WindowState.KEY, {})
	return target(v if v is Dictionary else {}, WindowState.screen_rects(), win.current_screen, win.min_size)


## The window to its place, the icon in the middle of it, one picture drawn.
static func prepare(win: Window) -> void:
	App.set_continuous(CONT_KEY, true)
	# a large world map takes about a second to read: begin now (whoever asks for it later joins this request)
	var map := str(App.get_setting(LAST_MAP, ""))
	if not map.is_empty() and Library.is_loaded() and bool(App.get_setting("start_screen", true)) and str(Library.get_item(map).get("kind", "map")) != "map":
		Library.request_texture(map, func(_tex: Variant) -> void: pass, StartMap.map_side(DisplayServer.get_screen_from_rect(_target(win)["rect"])))
	await win.get_tree().process_frame       # the root is busy inside _ready
	_icon = TextureRect.new()
	var splash := AppAssets.image(AppAssets.at(SPLASH))
	if splash != null:
		_icon.texture = ImageTexture.create_from_image(splash)
	_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_icon.z_index = RenderingServer.CANVAS_ITEM_Z_MAX
	win.add_child(_icon)
	_icon.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	var t := _target(win)
	var r: Rect2i = t["rect"]
	if OS.get_name() == "Windows":
		_place_windows(win, t)
	elif Rect2i(win.position, win.size) != r:
		win.position = r.position
		win.size = r.size
	await win.get_tree().process_frame
	await win.get_tree().process_frame


## Windows: a maximized window – it starts as one – keeps its place whatever is set, so it becomes a normal one on the way.
static func _place_windows(win: Window, t: Dictionary) -> void:
	var r: Rect2i = t["rect"]
	if str(t["mode"]) != "windowed" and DisplayServer.screen_get_usable_rect(win.current_screen) == r:
		return
	win.mode = Window.MODE_WINDOWED
	win.position = r.position
	win.size = r.size
	if str(t["mode"]) != "windowed":
		win.mode = Window.MODE_MAXIMIZED


## Waits until the first view is complete (views with is_first_picture_ready()), and two pictures more.
static func ready_to_show(view: Node) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var until := Time.get_ticks_msec() + MAX_WAIT_MS
	await tree.process_frame
	while is_instance_valid(view) and view.has_method("is_first_picture_ready") and not bool(view.call("is_first_picture_ready")) and Time.get_ticks_msec() < until:
		await tree.process_frame
	for i in 2:
		await tree.process_frame


static func reveal(win: Window, shell: CanvasItem) -> void:
	var t := _target(win)
	win.borderless = false
	if OS.get_name() == "Windows" and str(t["mode"]) != "windowed":
		win.mode = Window.MODE_MAXIMIZED         # with its frame now, full screen follows below
	elif str(t["mode"]) == "windowed":
		win.position = (t["frame"] as Rect2i).position
		win.size = (t["frame"] as Rect2i).size
	elif str(t["mode"]) == "fullscreen":
		# a maximized window first goes back to its old place, maybe on another screen: a little smaller it is a normal one
		var r := (t["rect"] as Rect2i).grow(-60)
		win.position = r.position
		win.size = r.size
	var tree := win.get_tree()
	await tree.create_timer(FRAME_S).timeout
	_icon.queue_free()
	_icon = null
	if is_instance_valid(shell):
		var tw := shell.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tw.tween_property(shell, "modulate:a", 1.0, FADE_S)
		await tree.create_timer(FADE_S + 0.03).timeout
	_solid(win)
	if str(t["mode"]) == "fullscreen":
		win.mode = Window.MODE_FULLSCREEN
	_active = false
	App.set_continuous(CONT_KEY, false)
	if str(t["mode"]) != "windowed":
		await tree.create_timer(1.0).timeout      # the changes above still report sizes of their own
		WindowState.keep_frame(t["frame"])
