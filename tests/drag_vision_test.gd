extends "res://tests/door_vision_test.gd"
## Sight follows a token while it is dragged (a look ahead for the GM): shown at once, nothing explored, nobody told
## until the drop; a drag that is taken back shows the sight from before again.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/drag_vision_test.gd


func run() -> void:
	var doc := build_doc("square")
	# a sound in the far room (8,2): heard only near it
	var snd := Model.sound()
	snd["pos"] = [8.5 * W / COLS, 2.5 * H / ROWS]
	snd["radius"] = 3.0
	snd["trigger"] = "proximity"
	doc["sounds"] = [snd]
	var view: MapView = await make_view(doc)
	view.drag_look_interval = 0.0      # every step at once: the checks do not wait for the pacing
	var sound_node: MapSound = (view.get("_all_sounds") as Array)[0]
	var cw := W / COLS
	var rh := H / ROWS
	var id := str((doc["tokens"] as Array)[0]["id"])
	var home := Vector2(1.5 * cw, 1.5 * rh)           # room (1,1)
	var far := Vector2(8.5 * cw, 2.5 * rh)            # room (8,2): nobody stands there
	check(view.vision.is_visible(home) and not view.vision.is_visible(far), "before: the own room is seen, the far one is not")
	check(float(sound_node.get("_gain")) <= 0.001, "before: the far sound is silent")
	var told := [0]
	view.vision_changed.connect(func() -> void: told[0] += 1)
	var explored_before: int = _explored(view, far)
	check(view.begin_token_drag(id), "drag begins")
	view.drag_token(id, far, false)
	await _frames(2)
	view.flush_updates()
	check(view.vision.is_visible(far), "during the drag the room under the token is seen")
	check(not view.vision.is_visible(home), "and the room it left is not")
	check(told[0] == 0, "nobody is told during the drag (%d)" % told[0])
	check(float(sound_node.get("_gain")) > 0.0, "the sound of that room is heard during the drag (%s)" % str(sound_node.get("_gain")))
	await _frames(3)
	check(_explored(view, far) == explored_before, "nothing is explored during the drag")
	# taken back: the sight from before
	view.end_token_drag(id, false)
	await _frames(2)
	view.flush_updates()
	check(view.vision.is_visible(home) and not view.vision.is_visible(far), "drag taken back: the sight from before")
	check(float(sound_node.get("_gain")) <= 0.001, "and the far sound is silent again (%s)" % str(sound_node.get("_gain")))
	check(told[0] >= 1, "the players' picture is confirmed after the drag")
	# dropped: seen, told and explored
	told[0] = 0
	view.begin_token_drag(id)
	view.drag_token(id, far, false)
	await _frames(2)
	view.end_token_drag(id, true)
	await _frames(2)
	view.flush_updates()
	await _frames(4)
	check(view.vision.is_visible(far) and told[0] >= 1, "dropped: the new room is seen and passed on")
	check(_explored(view, far) > explored_before, "dropped: the new room is explored (%d → %d)" % [explored_before, _explored(view, far)])
	# switched off: nothing follows the drag
	view.live_drag_vision = false
	view.begin_token_drag(id)
	view.drag_token(id, home, false)
	await _frames(2)
	view.flush_updates()
	check(view.vision.is_visible(far) and not view.vision.is_visible(home), "switched off: sight waits for the drop")
	view.end_token_drag(id, false)
	view.queue_free()
	await _frames(2)
	print("drag_vision_test: %d failure(s)" % failures)


## How often something was burnt into the explored fog (the mask itself is not drawn without a window).
func _explored(view: MapView, _pos: Vector2) -> int:
	return view.fog.explore_stamps
