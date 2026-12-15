class_name LibHover
extends Control
## Enlarged picture next to the pointer: the tooltip of a thumbnail shows the picture big, with the usual text below it.
## Assets that move or glow (flames, light) are shown alive by the map engine, without sound.
##
##   LibHover.attach(list, func(at: Vector2) -> Variant: return asset_id_at(at))     # any plain ItemList, Tree, Button, TextureRect …
##   func _make_custom_tooltip(t: String) -> Object: return LibHover.card(t, id)      # a control with its own script
##
## The picture is a library id, a Texture2D, or [library id, Texture2D shown until the sharp one is there]. "" / null = the
## plain tooltip. The control still needs a tooltip text: without one Godot asks for no tooltip.

const SIDE := 320.0                      # longest edge of the picture, logical px
const SHARP := 512                       # thumbnail size that is asked for

var picture_at := Callable()


## Gives a control WITHOUT a script of its own the enlarged tooltip.
static func attach(node: Control, p_picture_at: Callable) -> void:
	if node.get_script() == null:
		node.set_script(load("res://library/lib_hover.gd"))
	node.set("picture_at", p_picture_at)


func _make_custom_tooltip(for_text: String) -> Object:
	return card(for_text, picture_at.call(get_local_mouse_position())) if picture_at.is_valid() else null


## Is there anything to enlarge? (sounds only have a symbol)
static func has_picture(it: Dictionary) -> bool:
	if it.is_empty():
		return false
	match str(it["kind"]):
		"sound": return false
		"light", "map": return true
	var ref := str((it["meta"] as Dictionary).get("thumb_asset", ""))
	return not Library.thumb_cache_path(str(it["id"])).is_empty() or (not ref.is_empty() and Library.has_item(ref)) or is_alive(it)


## An asset that moves or glows on the map.
static func is_alive(it: Dictionary) -> bool:
	if str(it.get("kind", "")) != "composite":
		return false
	var parts: Variant = (it["meta"] as Dictionary).get("components", {})
	return parts is Dictionary and (Store.i((parts as Dictionary).get("light", 0)) > 0 or Store.i((parts as Dictionary).get("particles", 0)) > 0)


## The tooltip content, null = nothing to enlarge (Godot then shows its plain text).
static func card(text: String, picture: Variant) -> Control:
	var tex: Texture2D = null
	var id := ""
	if picture is Array:
		id = str((picture as Array)[0])
		tex = (picture as Array)[1] as Texture2D
	elif picture is Texture2D:
		tex = picture
	elif picture is String:
		id = picture
	var it := Library.get_item(id)
	if not it.is_empty() and not has_picture(it) or it.is_empty() and tex == null:
		return null
	var big := _alive(id) if is_alive(it) else _still(it, tex)
	var box := UI.vbox([big], 6)
	var lines := text.split("\n", false)
	for i in lines.size():
		var l := UI.label(lines[i], "" if i == 0 else "Small")
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.clip_text = true
		box.add_child(l)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return box


static func _still(it: Dictionary, tex: Texture2D) -> Control:
	var rect := TextureRect.new()
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	rect.texture = tex
	# the size of the box is settled before the sharp picture is there: the tooltip never jumps
	var meta: Dictionary = it.get("meta", {}) if it.get("meta") is Dictionary else {}
	var size := Vector2(Store.f(meta.get("w", 0)), Store.f(meta.get("h", 0)))
	if (size.x < 1.0 or size.y < 1.0) and tex != null:
		size = tex.get_size()
	if size.x < 1.0 or size.y < 1.0:
		size = Vector2.ONE
	var fit := size * (SIDE / maxf(size.x, size.y))
	rect.custom_minimum_size = UI.sv(maxf(fit.x, SIDE * 0.5), maxf(fit.y, SIDE * 0.25))
	if not it.is_empty():
		var symbol := Library.kind_icon(it)
		Library.request_thumbnail(str(it["id"]), _sharp.bind(weakref(rect), symbol), SHARP)
	return rect


static func _sharp(tex: Variant, rect: WeakRef, symbol: Texture2D) -> void:
	var r := rect.get_ref() as TextureRect
	if r != null and tex is Texture2D and (tex != symbol or r.texture == null):
		r.texture = tex


static func _alive(id: String) -> Control:
	var live := LibLivePreview.new(SIDE * 0.75, true)
	live.custom_minimum_size.x = UI.s(SIDE)
	live.ready.connect(live.show_asset.bind(id))
	return live
