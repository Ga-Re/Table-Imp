extends Control
## Compatibility route for the retired sidebar view "enemies" (enemiestab, wave 9). The bestiary is the
## "Enemies" tab of the people view now, the random encounter generator and the encounter tables live in
## Generators → Encounters. Old links (App.navigate("enemies", args)) and a saved "last_view" of "enemies"
## still land there: app/main.gd resolves the id through Views.get_def() (hidden def in Views.ROUTES), creates
## this empty control and calls open(), which forwards at once (synchronously, so nothing flashes) to the
## target from Views.resolve(). The control itself never shows anything.


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func open(args: Dictionary) -> void:
	visible = false
	# enemiestab-fix (wave 9): without args (saved last_view) the retired view's last tab decides the target
	var r := Views.resolve("enemies", Views.legacy_args("enemies", args))
	App.navigate(str(r["view"]), r["args"])
