extends Control
## Shown for views whose module is not installed yet.

var title := ""


func _ready() -> void:
	add_child(UI.full_rect(UI.empty_state("hammer", title if not title.is_empty() else tr("View"), tr("This module is not available yet."))))
