class_name TerrainTicker
extends Node
## Per-frame clock of the terrain brush while the mouse button is held: the airbrush keeps
## building up paint even when the mouse does not move. Lives as a child
## of the map editor; runs after the editor's own _process (which delivers the mouse motion first)
## and only while a stroke is active.

var on_tick: Callable


func _init() -> void:
	name = "TerrainTicker"
	process_priority = 1000
	set_process(false)


func run(on: bool) -> void:
	set_process(on and on_tick.is_valid())


func _process(delta: float) -> void:
	if not on_tick.is_valid():
		set_process(false)
		return
	on_tick.call(delta)
