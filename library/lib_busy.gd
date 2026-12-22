class_name LibBusy
extends VBoxContainer
## A small modal window "… is running" with a progress bar and no buttons, for work that has to stay in one piece on the main
## thread (package import: PkgProgress): nothing else can be started meanwhile.
##
##     var busy := LibBusy.open(owner, I18n.t("Import package"), text)
##     busy.set_fraction(0.5)              # without it: no bar
##     busy.close()

var _bar: ProgressBar
var _dialog: AcceptDialog
var _closing := false


## owner is untyped: callers wait before they open this, and a freed node is refused as a Node.
static func open(owner: Variant, title: String, text: String) -> LibBusy:
	var box := LibBusy.new()
	box.add_theme_constant_override("separation", UI.s(10))
	var l := UI.muted(text, true)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.custom_minimum_size.x = UI.s(360)
	box.add_child(l)
	box._bar = ProgressBar.new()
	box._bar.max_value = 1.0
	box._bar.step = 0.0
	box._bar.show_percentage = false
	box._bar.custom_minimum_size.y = UI.s(8)
	box._bar.visible = false
	box.add_child(box._bar)
	var d := AcceptDialog.new()
	box._dialog = d
	d.title = title
	d.dialog_close_on_escape = false
	d.get_ok_button().visible = false
	d.min_size = Vector2i(UI.s(400), 0)
	d.add_child(box)
	d.canceled.connect(func() -> void:                 # its close button: it stays until the work is done
		if not box._closing:
			d.popup_centered.call_deferred())
	UI._host(owner if is_instance_valid(owner) else null).add_child(d)
	d.popup_centered()
	return box


func set_fraction(f: float) -> void:
	_bar.visible = true
	_bar.value = f


func close() -> void:
	_closing = true
	_dialog.queue_free()
