class_name WindowState
extends RefCounted
## Remembers the app window between app starts: mode (maximized / windowed / fullscreen), size, position and screen,
## in the setting "window_state". Saved when the window is closed, before an app update restarts it and shortly after
## the window was resized; applied once, on the first build of the shell in an app process (app/main.gd).
## A remembered window that no longer fits any connected screen (monitor unplugged, smaller resolution) is ignored:
## the app then opens maximized as before.
##
##   WindowState.capture(win) -> Dictionary        {mode, x, y, w, h, screen}
##   WindowState.save(win)                          capture + App.set_setting (skipped headless / when unchanged)
##   WindowState.restore(win) -> bool               apply the saved state; false = nothing usable saved
##   WindowState.fits(state, screens, min) -> bool  pure check (tests): does the window lie on one of `screens`?

const KEY := "window_state"
## Part of the window that must lie on a screen so it can still be grabbed and moved (logical px).
const VISIBLE_MIN := Vector2i(160, 120)


static func capture(win: Window) -> Dictionary:
	var mode := "windowed"
	match win.mode:
		Window.MODE_MAXIMIZED:
			mode = "maximized"
		Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN:
			mode = "fullscreen"
		Window.MODE_MINIMIZED:
			mode = "minimized"
	return {"mode": mode, "x": win.position.x, "y": win.position.y, "w": win.size.x, "h": win.size.y,
		"screen": win.current_screen}


static func save(win: Window) -> void:
	if App.is_headless() or win == null or StartWindow.active():
		return
	var s := capture(win)
	if str(s["mode"]) == "minimized":
		# keep the mode and the frame from before the window was minimized
		var old: Variant = App.get_setting(KEY, {})
		if old is Dictionary and not (old as Dictionary).is_empty():
			return
		s["mode"] = "maximized"
	if str(s["mode"]) != "windowed":
		# maximized / fullscreen report the screen's size: keep the last windowed frame for "un-maximize" next time
		var old2: Variant = App.get_setting(KEY, {})
		if old2 is Dictionary and str((old2 as Dictionary).get("mode", "")) == "windowed":
			for k: String in ["x", "y", "w", "h"]:
				s[k] = (old2 as Dictionary).get(k, s[k])
		s["frame_from_windowed"] = true
	if App.get_setting(KEY, {}) == s:
		return
	App.set_setting(KEY, s)


## The usable rectangles of all connected screens.
static func screen_rects() -> Array:
	var out: Array = []
	for i in DisplayServer.get_screen_count():
		out.append(DisplayServer.screen_get_usable_rect(i))
	return out


## Pure: does the saved window `state` lie (at least VISIBLE_MIN of it) on one of the `screens` (Array of Rect2i),
## and is it at least `min_size` big?
static func fits(state: Dictionary, screens: Array, min_size: Vector2i) -> bool:
	if not state.has_all(["x", "y", "w", "h"]):
		return false
	var r := Rect2i(int(state["x"]), int(state["y"]), int(state["w"]), int(state["h"]))
	if r.size.x < min_size.x or r.size.y < min_size.y:
		return false
	for sr: Variant in screens:
		if sr is Rect2i:
			var cut := (sr as Rect2i).intersection(r)
			if cut.size.x >= VISIBLE_MIN.x and cut.size.y >= VISIBLE_MIN.y:
				return true
	return false


## Apply the saved state to `win`. Returns false when nothing usable is saved (the caller maximizes then).
## Deferred like the old maximize call: changing the mode inside _ready made the engine touch the busy root.
static func restore(win: Window) -> bool:
	var v: Variant = App.get_setting(KEY, {})
	if not (v is Dictionary) or (v as Dictionary).is_empty():
		return false
	var s: Dictionary = v
	var mode := str(s.get("mode", ""))
	var on_screen := fits(s, screen_rects(), win.min_size)
	match mode:
		"maximized", "fullscreen":
			# the windowed frame first (so "un-maximize" returns to it), then the mode
			if on_screen:
				_apply_frame.call_deferred(win, s)
			win.set_deferred("mode", Window.MODE_FULLSCREEN if mode == "fullscreen" else Window.MODE_MAXIMIZED)
			return true
		"windowed":
			if not on_screen:
				return false
			win.set_deferred("mode", Window.MODE_WINDOWED)
			_apply_frame.call_deferred(win, s)
			return true
	return false


static var _kept := Rect2i()             # place of the normal window while it is maximized since the app start


## The app opened maximized: the first time it is made smaller, it goes to the remembered place.
static func keep_frame(frame: Rect2i) -> void:
	_kept = frame


## After a change of the window (main.gd).
static func use_kept_frame(win: Window) -> void:
	if not _kept.has_area() or win.mode != Window.MODE_WINDOWED:
		return
	var r := _kept
	_kept = Rect2i()
	_apply_frame.call_deferred(win, {"x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y})


static func _apply_frame(win: Window, s: Dictionary) -> void:
	if not is_instance_valid(win):
		return
	var size := Vector2i(int(s["w"]), int(s["h"]))
	win.size = Vector2i(maxi(size.x, win.min_size.x), maxi(size.y, win.min_size.y))
	win.position = Vector2i(int(s["x"]), int(s["y"]))
