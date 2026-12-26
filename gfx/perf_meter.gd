class_name PerfMeter
extends RefCounted
## Pictures per second and the time of one picture, for something that is drawn only on change (performance package 6).
##
## The app idles in low-processor mode: it draws a frame only when something changed, and the player display's map only
## in the frames in which it can have changed. A rate that divides frames by wall time, or the engine's own counter
## (it counts turns of the main loop), would show a made-up number there. This counts the pictures it is told of
## (add) and measures the time between two of them only while they follow one another:
##
##   time of a picture   the gap between two consecutive counted pictures, including long frames and the wait for the
##                       screen. That is what a viewer sees as smoothness, and what every table of
##                       docs/PLAN-performance.md reports. Time on the graphics card alone is not available.
##                       Only while the app drew in every turn of its main loop between the two (frame): after a
##                       movement single pictures still follow 50 to 200 ms apart (a late redraw, the other box's
##                       text), and the app rested between them. Booked as times they read "longest 126 ms" after a
##                       pan whose longest frame took 18.6 ms (measured). A long frame is two turns in a row that
##                       are far apart; a pause is turns without a frame.
##                       And only between pictures the owner did not hold back longer than it does on purpose
##                       (pace_usec): the player window is drawn now and then while the GM pans his own map, 80 to
##                       200 ms apart, and those gaps read "20 pictures/s · 84.2 ms" although nothing was slow.
##   pictures a second   1 / the mean gap of the last second of drawing: the rate WHILE pictures are drawn
##   at rest             no measured time for REST_USEC: there is no rate; the numbers of the last run stay readable.
##                       Pictures that come one by one, further apart than PAUSE_USEC (a safety-net picture now and
##                       then, a blinking caret), measure nothing and leave the box at rest: a text that followed
##                       every single picture would itself ask for pictures, and two boxes (main view and player
##                       display) would keep each other drawing.
##
## No node and no clock: the owner passes the time (PerfOverlay), so the rules can be tested alone.

## Without main-loop information this is the fallback to distinguish a pause from a long frame. Shorter than
## REST_USEC on purpose: the picture that a box's own "At rest" text asks for comes REST_USEC after the last one, and
## the other box (main view / player display) must not read that gap as the longest picture of the run.
const PAUSE_USEC := 200000
## No picture for this long: at rest.
const REST_USEC := 250000
## The gaps that count: those of the last second of drawing.
const WINDOW_USEC := 1000000

var _last := -1                              # time of the last counted picture
var _cut := true                             # the next picture starts a new run
var _at := PackedInt64Array()                # end time of each gap
var _gap := PackedInt64Array()               # the gaps in usec
var _count := 0                              # pictures counted in all
var _turn := -1                              # the last turn of the main loop in which the app drew a frame (frame)
var _frame_at := -1                          # … and its time, where the owner told it
var _step := 0                               # the time of the app's last frame (two turns in a row), 0 = not known
var _skipped := 0                            # frames of the app since the last counted picture, this one included

## The longest time the owner holds this picture back on purpose while the app draws on (the player display's map is
## paced: PlayPictureGate.ambient_ms). A gap with frames of the app in between is a time of a picture only up to this
## pace plus one frame of the app; beyond it the picture rested. 0 = every frame of the app carries the picture.
var pace_usec := 0


## Consecutive main-loop turns distinguish a genuine hitch from a redraw after idle.
func consecutive() -> bool:
	return _turn >= 0 and not _cut and _skipped == 1


## A picture was drawn (or is about to be) at this time.
func add(now_usec: int) -> void:
	_count += 1
	var gap := now_usec - _last
	var run := _last >= 0 and not _cut and (gap <= PAUSE_USEC or consecutive()) and gap >= 0
	if run and _turn >= 0 and _skipped > 1 and gap > pace_usec + _step:
		run = false                          # frames of the app lay between, more than the pace explains: it rested
	_skipped = 0
	if run:
		_at.append(now_usec)
		_gap.append(now_usec - _last)
		while _at.size() > 0 and _at[0] < now_usec - WINDOW_USEC:
			_at.remove_at(0)
			_gap.remove_at(0)
	_last = now_usec
	_cut = false


## The app draws a frame in this turn of its main loop (Engine.get_process_frames()), with this picture in it or
## without (the player display's map is drawn in every second frame of a pan on purpose: still one run). A turn
## without a frame since the last call means the app rested: the next picture starts a new run. An owner that never
## calls this (tests) gets the times by PAUSE_USEC alone. now_usec: the time of the frame, for the pace rule.
func frame(turn: int, now_usec: int = -1) -> void:
	if _turn >= 0 and (turn > _turn + 1 or turn < _turn):
		_cut = true
	if turn != _turn:
		_skipped += 1
		_step = now_usec - _frame_at if now_usec >= 0 and _frame_at >= 0 and turn == _turn + 1 else 0
		_frame_at = now_usec
	_turn = turn


## The next picture starts a new run: no time is measured from the one before it (a picture that does not count stood
## between them).
func cut() -> void:
	_cut = true


## Time of the last counted picture (-1 = none yet).
func last_usec() -> int:
	return _last


## The last measured gap in usec (0 = none).
func last_gap_usec() -> int:
	return _gap[_gap.size() - 1] if _gap.size() > 0 else 0


func count() -> int:
	return _count


func resting(now_usec: int) -> bool:
	return _last < 0 or now_usec - _last >= REST_USEC


## {rest, rate, ms, worst, n}: at rest now; pictures a second while drawing; the usual (median) and the longest time
## of a picture in ms, over the last second of drawing; the number of gaps behind them (0 = nothing measured yet).
func read(now_usec: int) -> Dictionary:
	# the last second of DRAWING: counted back from the last measured gap, so one picture alone after a pause leaves
	# the numbers of the run before it standing
	var from := (_at[_at.size() - 1] if _at.size() > 0 else 0) - WINDOW_USEC
	var list: Array[int] = []
	var sum := 0
	for i in _at.size():
		if _at[i] >= from:
			list.append(_gap[i])
			sum += _gap[i]
	# at rest unless a time was measured lately: single pictures that measure nothing must not bring the rate of the
	# last run back as if it were running
	var quiet := _at.size() == 0 or now_usec - _at[_at.size() - 1] >= REST_USEC
	var out := {"rest": quiet, "rate": 0.0, "ms": 0.0, "worst": 0.0, "n": list.size()}
	if list.is_empty():
		return out
	list.sort()
	out["rate"] = 1000000.0 * list.size() / maxf(1.0, float(sum))
	out["ms"] = list[list.size() / 2] / 1000.0
	out["worst"] = list[list.size() - 1] / 1000.0
	return out


## "16.7" / "16,7": one decimal in the app's language.
static func num(v: float) -> String:
	var s := "%.1f" % v
	return s.replace(".", ",") if I18n.language == "de" else s


## The line of one meter: "60 pictures/s · 16.7 ms (longest 18.2 ms)", "At rest · last 16.7 ms (longest 18.2 ms)" or
## "At rest" (nothing measured: no picture yet, or only single ones). Numbers, units and these few words only.
static func line(d: Dictionary) -> String:
	if int(d.get("n", 0)) <= 0:
		return I18n.t("At rest##meter")
	var times := I18n.t("%s ms (longest %s ms)") % [num(float(d["ms"])), num(float(d["worst"]))]
	if bool(d["rest"]):
		return "%s · %s" % [I18n.t("At rest##meter"), I18n.t("last %s") % times]
	return "%s · %s" % [I18n.t("%d pictures/s") % roundi(float(d["rate"])), times]
