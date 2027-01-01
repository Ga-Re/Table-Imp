class_name SePanel
extends PanelContainer
## The right panel of the scene editor (approved previews Se*): ONE panel that shows the details of the active tool —
## with "Select" the properties of the selection. Header row: icon + title ("Enemies" / "Selection: Mira") + an
## optional badge on the right, one muted line that explains it, then the content in a scroll.
##
##   panel.set_head(icon, title, info, badge := "", badge_color := Color())
##   panel.body           VBoxContainer the tool / properties build into (cleared by clear())
##   panel.clear()        empties the body and the footer (keeps the scroll position when keep_scroll is true)
##   panel.set_footer(c)  a box that stays below the scroll (package P4: "what a click on the map places"); null = none
## Node names for tests: PanelHead, PanelIcon, PanelTitle, PanelBadge, PanelInfo, PanelScroll, PanelBody, PanelFooter.

var body: VBoxContainer
var _icon: TextureRect
var _title: Label
var _badge_box: HBoxContainer
var _info: Label
var _scroll: ScrollContainer
var _footer: VBoxContainer


func _init() -> void:
	name = "ScenePanel"
	theme_type_variation = "Sidebar"
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_icon = UI.icon_rect("mouse-pointer-2", 20, AppTheme.ACCENT)
	_icon.name = "PanelIcon"
	_title = UI.h3("")
	_title.name = "PanelTitle"
	_title.clip_text = true
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_badge_box = UI.hbox([], 4)
	_badge_box.name = "PanelBadge"
	var head := UI.hbox([_icon, _title, _badge_box], 8)
	head.name = "PanelHead"
	_info = UI.muted("", true)
	_info.name = "PanelInfo"
	_info.theme_type_variation = "Small"
	_info.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var top := UI.margin(UI.vbox([head, _info], 4), 12, 14, 10)
	body = UI.vbox([], 10)
	body.name = "PanelBody"
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll = UI.scroll(UI.margin(body, 12, 14, 12))
	_scroll.name = "PanelScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	(_scroll.get_child(0) as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	(_scroll.get_child(0) as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL   # a list in it may take the whole height
	_footer = UI.vbox([], 0)
	_footer.name = "PanelFooter"
	_footer.visible = false
	add_child(UI.vbox([top, UI.sep(), _scroll, _footer], 0))


## Header: icon (lucide), title, one explanation line; badge = a small pill on the right ("" = none).
func set_head(icon: String, title: String, info: String, badge: String = "", badge_color: Color = Color()) -> void:
	_icon.texture = UI.icon(icon, 20, AppTheme.ACCENT)
	_title.text = title
	_title.tooltip_text = title
	_info.text = info
	_info.visible = not info.is_empty()
	UI.clear(_badge_box)
	if not badge.is_empty():
		_badge_box.add_child(EdScene.badge(badge, badge_color if badge_color.a > 0.0 else AppTheme.MUTED))


func title_text() -> String:
	return _title.text


func info_text() -> String:
	return _info.text


## Empty the body for a new content (scrolls back up unless keep_scroll).
func clear(keep_scroll: bool = false) -> void:
	UI.clear(body)
	set_footer(null)
	if not keep_scroll:
		_scroll.scroll_vertical = 0


func scroll_to(c: Control) -> void:
	if c != null and is_inside_tree():
		# (deferred: the panel may be rebuilt meanwhile — a control that left it is skipped)
		(func() -> void:
			if is_instance_valid(c) and _scroll.is_ancestor_of(c):
				_scroll.ensure_control_visible(c)).call_deferred()


## A box below the scroll (always in view); null removes it.
func set_footer(c: Control) -> void:
	UI.clear(_footer)
	_footer.visible = c != null
	if c != null:
		_footer.add_child(UI.sep())
		_footer.add_child(UI.margin(c, 0, 14, 10))


func footer() -> VBoxContainer:
	return _footer
