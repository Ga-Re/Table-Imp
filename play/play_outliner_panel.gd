class_name PlayOutlinerPanel
extends PanelContainer
## wave 9 (KEY layersplay): the GM's outliner in Play — a side pane left of the map (folds in / out, animated, in
## the play view's layout, so it never covers the map or the TV frame). Top: the drop layer (where pictures dropped on
## the map land); middle: MapOutliner with PlayOutlinerSource (fixed layers of the shown level, search); bottom: a
## foldable library palette to drag pictures from.

const WIDTH := 280.0
const LIB_FILTER := {"kind": ["image", "composite"]}

var outliner: MapOutliner
var source: PlayOutlinerSource
var browser: AssetBrowser
## Called by the close button (the play view folds the pane).
var on_close := Callable()

var _drop_opt: OptionButton
var _lib: VBoxContainer


func _init() -> void:
	custom_minimum_size.x = UI.s(WIDTH)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 0, Color.TRANSPARENT, 0, 10, 8))
	var title := UI.label(tr("Outliner"), "H3")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	var close := UI.icon_button("x", tr("Close the outliner (O)"), func() -> void:
		if on_close.is_valid():
			on_close.call(), 14)
	close.focus_mode = Control.FOCUS_NONE
	var head := UI.hbox([UI.icon_rect("layers", 16, AppTheme.ACCENT), title, close], 6)
	var items: Array = []
	for f: String in PlayItems.FRAMES:
		items.append([MapLayers.label(f), f])
	_drop_opt = UI.option(items, Play.items.active_frame(), func(v: Variant) -> void: Play.items.set_active_frame(str(v)))
	for i in PlayItems.FRAMES.size():
		_drop_opt.set_item_icon(i, UI.icon(MapLayers.icon(PlayItems.FRAMES[i]), 14))
	_drop_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# wave 10 (assets, D5): every drop asks on the layer wheel (this layer preselected); ⇧ while dropping skips the
	# wheel and uses this layer
	_drop_opt.tooltip_text = tr("Every picture you drop onto the map asks for its layer on a wheel, with this layer preselected. Hold ⇧ while dropping to skip the wheel and use this layer.")
	var drop_lbl := UI.label(tr("⇧ drop onto"), "Small")
	drop_lbl.tooltip_text = _drop_opt.tooltip_text
	drop_lbl.mouse_filter = Control.MOUSE_FILTER_PASS
	var drop_row := UI.hbox([drop_lbl, _drop_opt], 6)
	source = PlayOutlinerSource.new()
	outliner = PlayOutliner.new()
	outliner.set_source(source)
	browser = AssetBrowser.new()
	browser.icon_size = 56.0
	browser.show_import = false
	browser.show_tags = false
	browser.show_view_toggle = false
	browser.filter = LIB_FILTER
	browser.custom_minimum_size.y = UI.s(210)
	browser.item_activated.connect(_place_in_view)
	var lib_hint := UI.label(tr("Drag onto the map · double click: place in the middle"), "Small")
	lib_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lib_hint.add_theme_color_override("font_color", AppTheme.MUTED)
	_lib = UI.fold(tr("Library"), UI.vbox([browser, lib_hint], 4), bool(App.get_setting("play_outliner_library", false)),
		func(on: bool) -> void: App.set_setting("play_outliner_library", on))
	add_child(UI.vbox([head, drop_row, outliner, _lib], 8))
	Play.items.changed.connect(_sync_drop)


func _sync_drop() -> void:
	UI.option_select(_drop_opt, Play.items.active_frame())


## The drop layer picker (tests / drivers).
func drop_picker() -> OptionButton:
	return _drop_opt


## The foldable library section (VBox from UI.fold; meta "collapsible").
func library_section() -> VBoxContainer:
	return _lib


func _place_in_view(item: Dictionary) -> void:
	if not Play.has_map():
		return
	var e := Play.items.place(str(item.get("id", "")), Play.get_view().get_center(), Play.items.active_frame(), LibDrop.remembered_char("play"))
	if e.is_empty():
		App.toast(tr("Only pictures and assets can be placed on the map."), "info")
