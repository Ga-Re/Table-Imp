class_name EdMoveFollow
extends RefCounted
## Performance package 2 (drag without visible jumps): what follows a step of the editor's shared move
## (MapEditorView.begin_move / update_move / end_move), and when. `ed.follow`.
##
## RULE: the moved items take the newest position of the pointer in EVERY step — their place is never spaced out.
## (Before, one step dearer than 3 ms suspended the next ones for five times its cost: a dragged player character, whose
## sight was worked out with every step, stood still in two frames out of three.) Only what FOLLOWS from the place may
## wait, each thing on its own:
##   * Sight. The view holds it from the first step to the end of the move (MapView.hold_sight) and look() asks for it
##     after each step as a look ahead: shown, nothing explored, nobody told, switch MapView.live_drag_vision. A look
##     dearer than SIGHT_DEAR_MS is followed by a pause of SIGHT_PAUSE times its cost; the figures go on following
##     meanwhile. Performance package 4: two and more moved figures with sight are worked out on worker threads
##     (MapVision, MapSightJobs) — such a look costs 2 to 4 ms and is never paused, in darkness with carried lights
##     the figures that stand still go with them; the pause is left for what is still worked out in the frame (one
##     figure on a map with far more walls or in darkness with many lights, a wall dragged next to figures).
##     end() lets go: the real sight is worked out once, where the items stand then — a move that was taken back
##     explores nothing, a finished one only its end.
##   * A step whose place alone is dearer than DEAR_MS is spaced out as before, PAUSE times its cost. The frame of
##     MapEditorView.move_outline() follows the pointer in the frames between, so something follows in every frame.
##     Only the step itself is measured, not what the frame draws after it. A wall in the selection is not such a step:
##     since performance package 4 a moved wall works only its own pieces out again and draws only its own gizmo node
##     (MapWalls, MapWallGizmos; about 2 ms per step on the stress map of 300 walls, where it was 9 ms plus 9 ms of
##     drawing and the frames took about 24 ms).
## What waited is caught up when the pointer rests (a timer asks MapEditorView.catch_up_move) and on release.
## The link feedback needs no pacing any more: EdLinks collects the possible parents once per move.
## The rotate / scale handle of the select tool holds the sight the same way (begin / hold / look / end); its steps
## keep the pacing of MapEditorView.live_ready, with DEAR_MS as the limit.

## A step that places the items may cost this much before the following ones are spaced out (ms). Above one frame on
## purpose: items that follow at half the frame rate are better than a frame that follows without them.
const DEAR_MS := 25.0
const PAUSE := 5.0
## A look ahead may cost this much before the following ones are spaced out (ms): with the place of the items and the
## drawing it still fits into one frame (measured on the stress map of tests/review_perf_map.gd: one figure with
## sight costs about 7 ms, and 12 ms of work per frame still give 60 frames per second).
const SIGHT_DEAR_MS := 8.0
const SIGHT_PAUSE := 4.0

var ed: MapEditorView
## Counters of the running (or the last) move, for tests and a later performance display: steps with a new position,
## steps whose items took it at once, looks ahead.
var steps := 0
var placed := 0
var looks := 0
var _place_next := 0          # Time.get_ticks_msec() before which a dear step is not repeated
var _sight_next := 0
var _catch := 0               # the newest catch-up timer; older ones do nothing


func _init(p_ed: MapEditorView) -> void:
	ed = p_ed


## The first real step of a move: sight is what it is now, and waits from here on.
func begin() -> void:
	steps = 0
	placed = 0
	looks = 0
	_place_next = 0
	_sight_next = 0
	_catch += 1
	ed.view.flush_updates()
	ed.view.hold_sight(true)


## Before each step: a view that was rebuilt in the middle of the move has let go on its own — hold again.
func hold() -> void:
	if not ed.view.is_sight_held():
		ed.view.hold_sight(true)


## May the items take their place in this step?
func place_ready() -> bool:
	return Time.get_ticks_msec() >= _place_next


## The items took their place; the step began at t0 (Time.get_ticks_usec()).
func placed_since(t0: int) -> void:
	placed += 1
	var cost := (Time.get_ticks_usec() - t0) / 1000.0
	_place_next = Time.get_ticks_msec() + int(cost * PAUSE) if cost > DEAR_MS else 0


## The step waits (see place_ready): come back when it may be taken.
func place_later() -> void:
	_catch_up_at(_place_next)


## Sight follows the step just taken, when it is affordable now; otherwise as soon as it is.
func look() -> void:
	var v := ed.view
	if not v.sight_waits() or not v.live_drag_vision:
		return
	if Time.get_ticks_msec() < _sight_next:
		_catch_up_at(_sight_next)
		return
	var t := Time.get_ticks_usec()
	if v.look_ahead():
		looks += 1
		var cost := (Time.get_ticks_usec() - t) / 1000.0
		_sight_next = Time.get_ticks_msec() + int(cost * SIGHT_PAUSE) if cost > SIGHT_DEAR_MS else 0


## The move is over (finished, taken back or dropped): sight is real again and current.
func end() -> void:
	_catch += 1
	if ed.view != null and ed.view.is_sight_held():
		ed.view.hold_sight(false)
		ed.view.flush_updates()


func _catch_up_at(at: int) -> void:
	if not ed.is_inside_tree():
		return
	_catch += 1
	var mine := _catch
	var wait := maxf(0.001, (at - Time.get_ticks_msec()) / 1000.0)
	ed.get_tree().create_timer(wait).timeout.connect(func() -> void:
		if mine == _catch and is_instance_valid(ed):
			ed.catch_up_move())
