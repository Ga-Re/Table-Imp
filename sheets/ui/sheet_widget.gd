class_name SheetWidget
extends VBoxContainer
## Base of every sheet widget (design 5.2). Widgets are app code; templates only pick and parametrise them (4.4).
##
## setup(session, params, place) stores the inputs, builds the controls (_build) and fills them (refresh). place is "edit",
## "play" (compact table variants) or "preview" (read-only, e.g. the assistant summary). Views call refresh() after every
## session change whose keys the widget wants(); a widget with keyboard focus is refreshed when the focus leaves it.
## hook(name) hands the host's test hooks to the control that implements them (5.1); null when not this widget's.
##
## Rules for widget authors: build with UI.* helpers, no fixed pixel sizes (UI.s), containers only (nothing may overlap),
## escape user text before BBCode (esc()).

const PLACES: Array[String] = ["edit", "play", "preview"]

var session: SheetSession
var params: Dictionary = {}
var place := "edit"
var _stale := false


## Store the inputs, build and fill the widget. Returns self for chaining.
func setup(p_session: SheetSession, p_params: Dictionary = {}, p_place: String = "edit") -> SheetWidget:
	session = p_session
	params = p_params
	place = p_place if p_place in PLACES else "edit"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_build()
	refresh()
	return self


## Builds the controls (override).
func _build() -> void:
	pass


## Fills the controls from session.derived / session.doc (override).
func refresh() -> void:
	pass


## A host test hook ("_hp_spins", "_death_box" …) implemented by this widget, else null (override).
func hook(_name: String) -> Object:
	return null


## Does a change of these keys/paths concern this widget? [] = everything (override to skip work).
func wants(_keys: Array) -> bool:
	return true


## May the user change values here (not in previews)?
func editable() -> bool:
	return place != "preview" and session != null and not session.is_closed()


## Refresh now, or once the keyboard focus left the widget (typing is never interrupted).
func refresh_soon() -> void:
	if PeopleUtil.has_focus_inside(self):
		if not _stale:
			_stale = true
			var vp := get_viewport()
			if vp != null and not vp.gui_focus_changed.is_connected(_on_focus_changed):
				vp.gui_focus_changed.connect(_on_focus_changed)
		return
	_stale = false
	refresh()


## Escapes user text for a RichTextLabel with BBCode.
static func esc(text: String) -> String:
	return text.replace("[", "[lb]")


func _on_focus_changed(_c: Control) -> void:
	if not _stale or PeopleUtil.has_focus_inside(self):
		return
	var vp := get_viewport()
	if vp != null and vp.gui_focus_changed.is_connected(_on_focus_changed):
		vp.gui_focus_changed.disconnect(_on_focus_changed)
	_stale = false
	refresh()
