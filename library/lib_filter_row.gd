class_name LibFilterRow
extends HFlowContainer
## Quick filters above an AssetBrowser: campaign, collection and "has light / sound / walls …" chips, with one button that
## clears everything including search text, tags and favourites. The browser keeps its own search, sort and tag tools.
##
##   var row := LibFilterRow.new()
##   row.setup(browser, {"kind": "map"}, {"campaigns": true, "parts": [["lights", "With lights", "lightbulb"]]})
##   row.set_base(f)                       # another base filter (tabs), the user's choices stay

const UNUSED := "-"                      # campaign value "in no campaign"

var browser: AssetBrowser

var _base: Dictionary = {}
var _parts: Array = []                   # keys that must be there (Library.query "has")
var _collection := ""
var _campaign := ""
var _col_opt: OptionButton
var _camp_opt: OptionButton
var _chips: Dictionary = {}              # part key -> Button
var _reset: Button


## opts: campaigns (bool), parts [[key, English label, icon], …], tags (bool: the browser's tag button moves here, for narrow docks)
func setup(p_browser: AssetBrowser, base: Dictionary, opts: Dictionary = {}) -> void:
	browser = p_browser
	_base = base
	add_theme_constant_override("h_separation", UI.s(6))
	add_theme_constant_override("v_separation", UI.s(6))
	if opts.get("tags", false) == true:
		opt_width = 150.0
	if opts.get("campaigns", false) == true:
		_camp_opt = _option(tr("Only maps of this campaign"), func(v: String) -> void: _campaign = v)
	_col_opt = _option(tr("Only entries of this collection"), func(v: String) -> void: _collection = v)
	for part: Array in opts.get("parts", []):
		var key := str(part[0])
		var chip := UI.chip(I18n.t(str(part[1])), false, func(on: bool) -> void:
			_parts.erase(key)
			if on:
				_parts.append(key)
			apply())
		chip.icon = UI.icon(str(part[2]), 14)
		_chips[key] = chip
		add_child(chip)
	if opts.get("tags", false) == true:
		add_child(browser.take_tag_button())
	_reset = UI.button(tr("Reset filters"), "x", reset, "Flat")
	_reset.visible = false
	add_child(_reset)
	browser.filter_changed.connect(_show_reset)
	visibility_changed.connect(_on_shown)
	Library.loaded.connect(_fill_options)
	_fill_options()
	apply()


var opt_width := 200.0

func _option(tip: String, pick: Callable) -> OptionButton:
	var o := UI.option([], null, func(v: Variant) -> void:
		pick.call(str(v))
		apply())
	o.tooltip_text = tip
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	o.fit_to_longest_item = false
	o.clip_text = true
	o.custom_minimum_size.x = UI.s(opt_width)
	add_child(o)
	return o


func set_base(base: Dictionary) -> void:
	_base = base
	_fill_options()
	apply()


## The maps of a campaign may have changed while another view was open.
func _on_shown() -> void:
	if is_visible_in_tree():
		_fill_options()
		if not _campaign.is_empty():
			apply()


func _fill_options() -> void:
	var cols: Array = [[tr("All collections"), ""]]
	for c in Library.collections():
		var id := str(c["id"])
		var f := _base.duplicate()
		f["collection"] = id
		if id == _collection or (int(c["count"]) > 0 if _base.has("any") else Library.count(f) > 0):      # ("any" is slow to count)
			cols.append([str(c["name"]), id])
	UI.option_set_items(_col_opt, cols, _collection)
	_col_opt.visible = cols.size() > 2
	if _camp_opt != null:
		var camps: Array = [[tr("All campaigns"), ""]]
		for c in Campaigns.list_campaigns():
			camps.append([str(c["name"]), str(c["id"])])
		camps.append([tr("In no campaign"), UNUSED])
		UI.option_set_items(_camp_opt, camps, _campaign)
		_camp_opt.visible = camps.size() > 2


## Maps of the scenes and world maps of a campaign: {library id: true}.
static func maps_of(cid: String) -> Dictionary:
	var out := {}
	for s in Campaigns.list_sessions(cid):
		for sc in Campaigns.list_scenes(cid, str(s["id"])):
			out[str(sc.get("map_id", ""))] = true
	for m: Dictionary in Atlas.maps(cid):
		out[str(m["asset_id"])] = true
	out.erase("")
	return out


func filter() -> Dictionary:
	var f := _base.duplicate(true)
	if not _collection.is_empty():
		f["collection"] = _collection
	if not _parts.is_empty():
		f["has"] = _parts.duplicate()
	if _campaign == UNUSED:
		var used := {}
		for c in Campaigns.list_campaigns():
			used.merge(maps_of(str(c["id"])))
		f["not_ids"] = used.keys()
	elif not _campaign.is_empty():
		f["ids"] = maps_of(_campaign).keys()
	return f


func apply() -> void:
	browser.filter = filter()
	_show_reset()


func is_active() -> bool:
	return not (_collection.is_empty() and _campaign.is_empty() and _parts.is_empty() and browser.get_text().is_empty() and browser.get_tags().is_empty() and browser.get_folder().is_empty() and not browser.is_favorites_only())


func _show_reset() -> void:
	_reset.visible = is_active()


func reset() -> void:
	_collection = ""
	_campaign = ""
	_parts.clear()
	for k: String in _chips:
		(_chips[k] as Button).set_pressed_no_signal(false)
	browser.set_text("")
	browser.set_tags([])
	browser.set_folder("")
	browser.set_favorites_only(false)
	_fill_options()
	apply()
