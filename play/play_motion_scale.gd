class_name PlayMotionScale
extends Node
## "Coarser while moving" for the player display (performance package 6, Settings → "Graphics & performance"): while
## the players' camera moves, their map is rendered in `share` of the pixels it has at rest, and in all of them again
## shortly after the camera stopped. A child of its PlayWindow (PlayWindow.moving); PlayWindow._fit_scale asks factor().
##
## A change of the inner resolution creates the render target anew and costs one long frame (33 to 38 ms at
## 6880 x 2880, package 1), so the rule changes it as rarely as it can:
##   coarse   with the SECOND move of the camera in a row (two moves PAIR_MIN to PAIR_MAX apart). One move alone is a
##            jump (a view sent without a glide) and changes nothing. The zoom step of a resolution change is no move
##            at all (quiet).
##   full     HOLD_MS after the last move, through a one-shot timer every move starts anew. A pan with short stops,
##            or wheel steps one after the other, stay coarse throughout.
## So one phase of movement changes the render target once at its start and once after its end, and the picture at
## rest is always the full one. `changes` counts them.
##
## Never while nobody can see the map picture (frozen, or behind blackout, pause or calibration screen): the frozen
## picture is a copy of the picture as it stood, and a covered one is not rendered at all. The GM's own Freeze ends a
## coarse phase first (settle), so the picture the players look at during a freeze always has all its pixels. Only a
## tool's hold (Play.set_tv_hold) freezes the picture exactly as it stands; a coarse one then stays coarse until the
## hold ends, and the full one follows (cover_changed).
##
## The rule only watches the camera it is told of (moved). It writes no setting, runs no process, and its timer runs
## only while the picture is coarse, so it never keeps the app or the display from resting.

const HOLD_MS := 700
const PAIR_MIN_USEC := 3000                  # the same turn of the main loop is one move
const PAIR_MAX_USEC := 120000

## Share of the resting resolution while the map moves (per axis): 1 = off. Set by GfxSettings ("tv.moving").
var share := 1.0: set = set_share
## How often this rule changed the size of the render target.
var changes := 0
## > 0: the camera is being set for another reason than a movement (PlayWindow._fit_scale: the zoom step that belongs
## to a new resolution). moved() does nothing meanwhile.
var quiet := 0

var _w: PlayWindow
var _coarse := false
var _moved_at := -1000000000
var _timer: Timer


func _init(w: PlayWindow = null) -> void:
	_w = w
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.timeout.connect(rest)
	add_child(_timer)
	if w != null:
		w.cover_changed.connect(_on_cover)


## The factor PlayWindow multiplies the display's own with.
func factor() -> float:
	return share if _coarse else 1.0


func is_coarse() -> bool:
	return _coarse


func set_share(v: float) -> void:
	v = clampf(v, PlayRenderScale.MIN, 1.0)
	if is_equal_approx(v, share):
		return
	share = v
	if _coarse:
		if share >= 1.0:
			_timer.stop()
			_coarse = false
		_fit()


## The players' camera moved (PlayWindow connects MapCamera.moved). now_usec: tests pass their own time.
func moved(now_usec: int = -1) -> void:
	if quiet > 0 or share >= 1.0 or _w == null:
		return
	if now_usec < 0:
		now_usec = Time.get_ticks_usec()
	var gap := now_usec - _moved_at
	if gap < PAIR_MIN_USEC and gap >= 0:
		return
	_moved_at = now_usec
	if _coarse:
		_hold()
		return
	if gap > PAIR_MAX_USEC or _w._blocked():
		return
	_coarse = true
	_fit()
	_hold()


## HOLD_MS passed without a move (or a test says so): back to the full picture, unless nobody can see it right now.
func rest() -> void:
	if not _coarse or _w == null or _w._blocked():
		return
	_timer.stop()
	_coarse = false
	_fit()


## The GM freezes the picture: a frozen picture is a picture at rest, so the coarse phase ends now, whoever can see it.
## PlayWindow.set_frozen calls this before it freezes, and makes its copy from the picture in full size.
func settle() -> void:
	if not _coarse or _w == null:
		return
	_timer.stop()
	_coarse = false
	_fit()


func _hold() -> void:
	if _timer.is_inside_tree():
		_timer.start(HOLD_MS / 1000.0)


## Thawed or uncovered: a coarse picture whose hold time ran out meanwhile becomes the full one now.
func _on_cover() -> void:
	if _coarse and _timer.is_stopped():
		rest.call_deferred()


func _fit() -> void:
	var before := _w.render_size()
	_w._fit_scale()
	if _w.render_size() != before:
		changes += 1
