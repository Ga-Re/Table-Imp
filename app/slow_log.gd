class_name SlowLog
extends Node
## Developer mode: notes every reaction that takes longer than LIMIT_MS in a text file next to the settings, to find out
## what is slow on this computer. One line: when, how long, the view, the input before it and how long the app had rested
## before that input (long rest = the system may have swapped the app out), what the code was doing (mark(), each with the
## ms since the last frame), memory.
## The time is split: code (the app's work in a frame), drawing (engine and graphics driver, also waiting for the screen),
## input and waiting (what the app does on a click or key, and the pause between frames).
## A stall longer than STALL_MS is also looked at while it lasts (macOS): a thread has the system's "sample" tool write what
## the app is waiting for (slow_reactions_sample_1 … _5.txt, the oldest is replaced), with the load and the swap of the computer.
## Only names of controls and code, never typed text or titles. Nothing is sent anywhere.

const LIMIT_MS := 150.0
const SLEEP_MS := 120000.0               # longer: the computer slept
const MAX_BYTES := 200000
const FILE := "slow_reactions.log"
const STALL_MS := 400
const SAMPLES := 5
const SAMPLE_PAUSE_MS := 3000            # at most one sample in this time

static var start_wait_ms := 8000         # the start of the app is left out of the samples (tests: 0)
static var _node: SlowLog = null
var _last := 0
var _last_input := "-"
var _input_at := 0
var _rest := 0.0
var _marks: PackedStringArray = []
var _pre := 0                            # when the drawing of this frame began / ended (µs, 0 = nothing was drawn)
var _post := 0
var _tick := 0                           # when this frame began, after its input (µs)
var _watch: Thread = null
var _stop := false


## Switch it on or off with the developer mode. host: the window's main scene.
static func sync(host: Node) -> void:
	var on := bool(App.get_setting("developer_mode", false))
	var there := _node != null and is_instance_valid(_node) and not _node.is_queued_for_deletion()
	if on and not there:
		_node = SlowLog.new()
		_node.name = "SlowLog"
		host.add_child(_node)
	elif not on and there:
		_node.queue_free()
		_node = null


static func path() -> String:
	return ProjectSettings.globalize_path(App.settings_dir()).path_join(FILE)


## The code says what it is about to do ("wiki: open an entry"); shown in the line of a slow frame.
static func mark(what: String) -> void:
	if _node != null and is_instance_valid(_node) and _node._marks.size() < 8:
		_node._marks.append("%s (at %d ms)" % [what, (Time.get_ticks_usec() - _node._last) / 1000])


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_last = Time.get_ticks_usec()
	_input_at = Time.get_ticks_msec()
	get_tree().process_frame.connect(_on_tick)
	# dialogs and menus are windows of their own: their input does not come to _input
	get_tree().node_added.connect(_watch_window)
	for w: Node in get_tree().root.find_children("*", "Window", true, false):
		_watch_window(w)
	RenderingServer.frame_pre_draw.connect(_on_pre_draw)
	RenderingServer.frame_post_draw.connect(_on_post_draw)
	if OS.get_name() == "macOS":
		_watch = Thread.new()
		_watch.start(_watch_loop.bind(path().get_base_dir(), OS.get_process_id()))


func _exit_tree() -> void:
	_stop = true
	if _watch != null and _watch.is_started():
		_watch.wait_to_finish()
	if _node == self:
		_node = null


static func sample_path(dir: String, i: int) -> String:
	return dir.path_join("slow_reactions_sample_%d.txt" % i)


## Runs on its own thread: reads only _last (the last frame) and _stop.
func _watch_loop(dir: String, pid: int) -> void:
	var next := Time.get_ticks_msec() + start_wait_ms
	while not _stop:
		OS.delay_msec(50)
		var beat := _last
		var now := Time.get_ticks_usec()
		if now - beat < STALL_MS * 1000 or now / 1000 < next:
			continue
		var oldest := 1
		for i in range(1, SAMPLES + 1):
			var f := sample_path(dir, i)
			if not FileAccess.file_exists(f):
				oldest = i
				break
			if FileAccess.get_modified_time(f) < FileAccess.get_modified_time(sample_path(dir, oldest)):
				oldest = i
		var file := sample_path(dir, oldest)
		var at := Time.get_datetime_string_from_system(false, true)
		var state: Array = []
		OS.execute("/usr/sbin/sysctl", ["vm.loadavg", "vm.swapusage"], state)
		var tool := OS.create_process("/usr/bin/sample", [str(pid), "1", "5", "-file", file])
		while tool > 0 and OS.is_process_running(tool):
			if _stop:                            # quitting does not wait for it
				OS.kill(tool)
				return
			OS.delay_msec(20)
		var fa := FileAccess.open(file, FileAccess.READ_WRITE)
		if fa != null:
			fa.seek_end()
			fa.store_string("\nTable Imp: stall noticed %s, %d ms after the last frame\n%s" % [at, (now - beat) / 1000, "".join(PackedStringArray(state))])
			fa.close()                       # (a local of a loop is let go of only later)
		next = Time.get_ticks_msec() + SAMPLE_PAUSE_MS


func _on_pre_draw() -> void:
	_pre = Time.get_ticks_usec()


func _on_post_draw() -> void:
	_post = Time.get_ticks_usec()


func _on_tick() -> void:
	_tick = Time.get_ticks_usec()


func _watch_window(n: Node) -> void:
	if n is Window and not (n as Window).window_input.is_connected(_note_input):
		(n as Window).window_input.connect(_note_input.bind(n))


func _input(e: InputEvent) -> void:
	_note_input(e, get_viewport())


func _note_input(e: InputEvent, vp: Viewport) -> void:
	var what := ""
	if e is InputEventMouseButton and e.pressed:
		what = "click " + _name_of(vp.gui_get_hovered_control())
	elif e is InputEventKey and e.pressed and not e.echo:
		what = "key in " + _name_of(vp.gui_get_focus_owner())
	if what.is_empty():
		return
	var now := Time.get_ticks_msec()
	_rest = (now - _input_at) / 1000.0
	_input_at = now
	_last_input = what


static func _name_of(c: Control) -> String:
	if c == null:
		return "-"
	var n := c.get_class() if str(c.name).begins_with("@") else "%s %s" % [c.get_class(), c.name]
	var p: Node = c
	while p != null and p.get_script() == null:
		p = p.get_parent()
	return "%s (%s)" % [n, (p.get_script() as Script).resource_path.get_file()] if p != null else n


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	var ms := (now - _last) / 1000.0
	if ms >= LIMIT_MS and ms < SLEEP_MS:
		_write(ms, split_text(_last, _pre, _post, _tick, now))
	_last = now
	_pre = 0
	_post = 0
	_marks.clear()


## One pass from SlowLog._process (last) to the next (now), µs: the rest of the frame, drawing (pre … post, 0 = nothing was
## drawn), input and the pause, the start of the next frame (tick … now: deferred calls and other nodes).
static func split_text(last: int, pre: int, post: int, tick: int, now: int) -> String:
	tick = clampi(tick, last, now)
	if pre >= last and post >= pre:
		return "code %.0f, drawing %.0f, input and waiting %.0f" % [(pre - last + now - tick) / 1000.0, (post - pre) / 1000.0, maxi(0, tick - post) / 1000.0]
	return "nothing drawn, code %.0f, input and waiting %.0f" % [(now - tick) / 1000.0, (tick - last) / 1000.0]


func _write(ms: float, split: String) -> void:
	var line := "%s  %5.0f ms (%s)  view %s  |  %s, %.1f s before; rest before it %.0f s  |  %s  |  memory %d MB, graphics %d MB" % [
		Time.get_datetime_string_from_system(false, true), ms, split, str(App.get_setting("last_view", "")), _last_input,
		(Time.get_ticks_msec() - _input_at) / 1000.0, _rest, ", ".join(_marks) if not _marks.is_empty() else "-",
		OS.get_static_memory_usage() / 1048576, int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)) / 1048576]
	var old := FileAccess.get_file_as_string(path()) if FileAccess.file_exists(path()) else ""
	if old.length() > MAX_BYTES:                 # keep the newer half
		old = old.substr(old.find("\n", old.length() / 2) + 1)
	var f := FileAccess.open(path(), FileAccess.WRITE)
	if f != null:
		f.store_string(old + line + "\n")
