class_name MapDrawNode
extends Node2D
## Tiny helper: a Node2D whose drawing is delegated to a Callable `draw_fn(node: MapDrawNode)`.
## Used for fog stamps, gizmo layers, token labels and tool overlays:
##     var n := MapDrawNode.new(); n.draw_fn = func(ci: MapDrawNode) -> void: ci.draw_circle(...)
##     n.queue_redraw() whenever the content changes.

var draw_fn: Callable


func _draw() -> void:
	if draw_fn.is_valid():
		draw_fn.call(self)
