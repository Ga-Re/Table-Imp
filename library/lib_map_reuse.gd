class_name LibMapReuse
extends VBoxContainer
## wave 12 (KEY library, user decision N7): picking a picture that a map FILE already uses as its background (scene map
## picker, library "New map from image / video", CampaignOps.map_for_asset) ASKS before another map is made:
##   ( ) Use the existing map “X”      ← default (several maps: a list to choose which)
##   ( ) Create another map
## A map file can serve several scenes (each scene keeps its own changes on top of it), so reusing is the safe default
## and stops the same-named duplicate maps. No map uses the picture → no question, the map is created right away.
##
##   LibMapReuse.ask(owner, asset_id, func(map_id: String): …, func(): …)   # on_use / on_create; Cancel = neither
##
## Which maps use a picture comes from the library index (Library.maps_using → meta.image_assets, no doc reads).

const USE := "use"
const CREATE := "create"

var asset_id := ""
var maps := PackedStringArray()
## USE (default) or CREATE.
var choice := USE

var use_box: CheckBox
var create_box: CheckBox
var map_opt: OptionButton


## Build the form for a picture. Returns false when no map file uses it (nothing to ask).
func setup(p_asset_id: String) -> bool:
	asset_id = p_asset_id
	maps = Library.maps_using(asset_id)
	if maps.is_empty():
		return false
	add_theme_constant_override("separation", UI.s(10))
	var pic := Library.get_item(asset_id)
	var several := maps.size() > 1
	var intro := UI.muted((tr("“%s” is already the background of %d map files.") % [str(pic.get("name", "")), maps.size()]) if several
		else (tr("“%s” is already the background of a map file.") % str(pic.get("name", ""))), true)
	intro.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(intro)
	var group := ButtonGroup.new()
	use_box = CheckBox.new()
	use_box.name = "UseExisting"
	use_box.button_group = group
	use_box.text = tr("Use an existing map") if several else tr("Use the existing map “%s”") % str(Library.get_item(maps[0]).get("name", ""))
	use_box.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	create_box = CheckBox.new()
	create_box.name = "CreateAnother"
	create_box.button_group = group
	create_box.text = tr("Create another map")
	for c: CheckBox in [use_box, create_box]:
		# no autowrap on a CheckBox: in a width-constrained dialog it can loop the container layout (LibReplace)
		c.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		c.clip_text = true
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		c.focus_mode = Control.FOCUS_NONE
	use_box.button_pressed = true
	use_box.toggled.connect(func(on: bool) -> void:
		if on:
			set_choice(USE))
	create_box.toggled.connect(func(on: bool) -> void:
		if on:
			set_choice(CREATE))
	add_child(use_box)
	if several:
		var items: Array = []
		for mid in maps:
			items.append([str(Library.get_item(mid).get("name", "")), mid])
		map_opt = UI.option(items, maps[0], func(_v: Variant) -> void: set_choice(USE))
		map_opt.name = "MapChoice"
		map_opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED   # map names are user data
		map_opt.fit_to_longest_item = false
		map_opt.clip_text = true
		map_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var indent := MarginContainer.new()     # under the radio's text
		indent.add_theme_constant_override("margin_left", UI.s(26))
		indent.add_child(map_opt)
		add_child(indent)
	add_child(create_box)
	var note := UI.label(tr("A map file can serve several scenes – each scene keeps its own changes on top of it."), "Small")
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_color_override("font_color", AppTheme.MUTED)
	add_child(note)
	return true


func set_choice(c: String) -> void:
	choice = CREATE if c == CREATE else USE
	if use_box != null:
		use_box.set_pressed_no_signal(choice == USE)
		create_box.set_pressed_no_signal(choice == CREATE)


## The map that "Use" picks ("" while the choice is "Create another map").
func chosen_map_id() -> String:
	if choice != USE or maps.is_empty():
		return ""
	if map_opt != null:
		var v := str(UI.option_value(map_opt))
		if maps.has(v):
			return v
	return maps[0]


## Run the chosen branch: on_use.call(map_id) or on_create.call().
func resolve(on_use: Callable, on_create: Callable) -> void:
	_run(chosen_map_id(), on_use, on_create)


static func _run(mid: String, on_use: Callable, on_create: Callable) -> void:
	if not mid.is_empty() and Library.has_item(mid):
		if on_use.is_valid():
			on_use.call(mid)
	elif on_create.is_valid():
		on_create.call()


## Ask (dialog) when a map file already uses the picture, else call on_create at once. Returns the panel of the open
## dialog (null when nothing was asked). Cancel / close = neither callback.
static func ask(owner: Node, p_asset_id: String, on_use: Callable, on_create: Callable) -> LibMapReuse:
	var panel := LibMapReuse.new()
	if not panel.setup(p_asset_id):
		panel.free()
		if on_create.is_valid():
			on_create.call()
		return null
	# deferred: the next step may open its own dialog ("New map from image") once this one is gone (one exclusive child)
	UI.dialog(owner, I18n.t("This picture is already a map"), panel, func() -> void:
		LibMapReuse._run.call_deferred(panel.chosen_map_id(), on_use, on_create), I18n.t("Continue"), 520)
	return panel
