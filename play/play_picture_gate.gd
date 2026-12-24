class_name PlayPictureGate
extends RefCounted
## When is the players' map picture rendered? PlayWindow asks once for every frame the app draws (decide) and renders the
## map only in the frames this says so: a large display costs more than the whole GM view, and most frames of the app are
## the GM's alone (a menu, a hovered button, a pan of the GM's own camera).
##
## The reasons, strongest first:
##   CHANGE   something on the picture was told to have changed (touch): every frame for HOT_MS and at least HOT_FRAMES
##            frames, so a glide, a mask or a shadow that follows a moment later is caught as well. Never held back.
##            A brief change (touch with brief: a side effect of the GM's own camera that one picture shows in full)
##            is not rendered at once but with the next picture, which comes after net_ms at the latest.
##   MOTION   something moves on the picture that tells nobody (a drag, a walking figure, a fast video): every frame, and
##            when it ends the picture stays hot like after a change (a cancelled drag snaps back without a signal).
##   AMBIENT  only decoration moves in the players' part of the map (flicker, water, animated pictures): at most every
##            ambient_ms, the rate the whole app draws decoration at while nobody touches it (App.AMBIENT_FPS). While
##            the app itself draws no faster than that (own_pace), every frame carries the picture: its frames do not
##            come evenly, and holding back the early ones would only lose pictures.
##   NET      nothing known. The safety net: after net_ms at the latest the picture is rendered again when the app drew
##            anything, so a change nobody announced shows up too. While the app keeps drawing frame after frame for the
##            GM alone and nothing was told for SETTLE_MS, the net is wide_ms; once the app goes quiet the owner makes up
##            for it (wait_ms, owe), and a frame that comes after such a pause carries its picture itself.
##   REST     the picture rests in this frame.
## `blocked` (frozen, or behind blackout, pause or calibration screen) beats everything: the picture rests completely.
##
## No node, no clock and no knowledge of Play or the map: the owner passes the time and the facts, so the rules can be
## tested alone (tests/play_picture_test.gd). The counters are the exact number of rendered pictures (stats).

enum Why { REST, CHANGE, MOTION, AMBIENT, NET }
const NAMES: PackedStringArray = ["rest", "change", "motion", "ambient", "net"]

const HOT_MS := 500
const HOT_FRAMES := 4
const NET_MS := 250
const WIDE_MS := 1000
const SETTLE_MS := 2000
const AMBIENT_MS := 29               # a little under 1000 / App.AMBIENT_FPS: every second frame at 60 Hz

## The safety net while changes may still follow one another. 0 = no net at all (tests and drivers that prove the coverage).
var net_ms := NET_MS
## The safety net while nothing was told for SETTLE_MS and nothing is loading. 0 = always net_ms.
var wide_ms := WIDE_MS
## Least time between two pictures that only decoration asks for. 0 = every frame the app draws.
var ambient_ms := AMBIENT_MS

var _hot_until := 0
var _hot_frames := HOT_FRAMES
var _brief := false
var _drawn_at := -1000000
var _touched_at := -1000000
var _asked_at := -1000000
var _moving := false
var _ambient := false
var _owed := false
var _wait := 0
var _frames := 0
var _counts: PackedInt64Array = [0, 0, 0, 0, 0]
var _last := Why.REST


## Something on the picture changed, or may have. brief: one picture shows all of it, nothing follows by itself, and it
## is a side effect of the GM's own camera, not something that happened in the game (the culling gave or took a light
## or a shadow in the players' part). It can come many times a second while the GM pans, so it does not make the picture
## hot: it is shown with the next picture, which comes net_ms after the last one at the latest (at once when that time
## has passed or the net is off). That is the pace the safety net alone showed these changes at before they were told.
func touch(now: int, brief: bool = false) -> void:
	if brief:
		_brief = true
		return
	_hot_until = now + HOT_MS
	_hot_frames = HOT_FRAMES
	_touched_at = now


## The app is about to draw a frame: does the players' picture take part, and why?
##   blocked  nobody can see the map picture (frozen or covered)
##   motion   something moves on it without telling
##   ambient  decoration is animated in the players' part of the map
##   loading  pictures may still arrive (the net stays tight)
##   own_pace the app itself draws no faster than decoration needs right now: no frame of decoration is held back
func decide(now: int, blocked: bool = false, motion: bool = false, ambient: bool = false, loading: bool = false,
		own_pace: bool = false) -> Why:
	_frames += 1
	_wait = 0
	var quiet := now - _asked_at >= net_ms       # no frame for a while: this one may stay alone
	_asked_at = now
	if blocked:
		return _count(Why.REST)
	if _moving and not motion:
		touch(now)
	elif _ambient and not ambient:
		_hot_frames = maxi(_hot_frames, HOT_FRAMES)       # the still picture an animation ends on
	_moving = motion
	_ambient = ambient
	var why := Why.REST
	if now < _hot_until or _hot_frames > 0:
		why = Why.CHANGE
	elif motion:
		why = Why.MOTION
	elif _brief and now - _drawn_at >= net_ms:
		why = Why.CHANGE
	elif _owed:
		why = Why.NET
	elif ambient:
		if own_pace or now - _drawn_at >= ambient_ms:
			why = Why.AMBIENT
		else:
			_wait = ambient_ms - (now - _drawn_at)
	elif _brief:
		_wait = net_ms - (now - _drawn_at)
	elif net_ms > 0:
		if now - _drawn_at >= _net(now, loading, quiet):
			why = Why.NET
		else:
			_wait = net_ms
	if why != Why.REST:
		_hot_frames = maxi(0, _hot_frames - 1)
		_drawn_at = now
		_owed = false
		_brief = false
	return _count(why)


## After a resting frame: in how many ms the owner should call owe() unless the app draws another frame first (it then asks
## again). 0 = nothing is owed. For the net this is the make-up once the app has gone quiet: it never waits for wide_ms.
func wait_ms() -> int:
	return _wait


## The time of wait_ms() has passed without another frame: the next frame carries a picture.
func owe() -> void:
	_owed = true


## Is the picture hot (a change was told and has not run out, or a brief one waits for its picture)?
func is_hot(now: int) -> bool:
	return now < _hot_until or _hot_frames > 0 or _brief


## Everything that was told has run out and a picture was just rendered: the next frame rests (tests).
func cool(now: int) -> void:
	_hot_until = 0
	_hot_frames = 0
	_brief = false
	_drawn_at = now
	_touched_at = -1000000
	_asked_at = now
	_moving = false
	_ambient = false
	_owed = false
	_wait = 0


## {frames, rendered, rest, change, motion, ambient, net, last}: frames asked for, pictures rendered among them, and why.
func stats() -> Dictionary:
	var out := {"frames": _frames, "rendered": _frames - _counts[Why.REST], "last": NAMES[_last]}
	for i in NAMES.size():
		out[NAMES[i]] = _counts[i]
	return out


func reset_stats() -> void:
	_frames = 0
	_counts.fill(0)


## The wide net is for frames that follow one another. A frame after a pause gets the tight one: under the wide net it
## would rest and the make-up would force a second frame of the whole app for the same picture (a blinking caret, a
## clock: twice the frames, not one picture saved).
func _net(now: int, loading: bool, quiet: bool) -> int:
	if wide_ms > net_ms and not loading and not quiet and now - _touched_at >= SETTLE_MS:
		return wide_ms
	return net_ms


func _count(why: Why) -> Why:
	_counts[why] += 1
	_last = why
	return why
