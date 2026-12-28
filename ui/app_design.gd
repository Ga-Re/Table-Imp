class_name AppDesign
extends RefCounted
## Frames, buttons, bars and ornaments of a design (see assets/designs/README.md). A design is a folder with a design.json and one
## picture per part; the "parts" section says how each picture is cut into 9 fields so that it fits any size. Without a part
## the plain style of AppTheme stays. Colours of an SVG picture that are listed in "palette" stand for names: the colours of the
## scheme (accent, surface2 …) and the design's own inks (line, line_hi, dark, fill, fill_hi, title); a "+" / "-" / "--" behind
## the name makes it lighter / darker. Names are written {line} once a picture is loaded (part key "_svg").
## No part may reach out of its control: neighbours stand close and scroll areas cut everything off at their edge.
##
## Ornament level (setting "ornament"): "full", "light" (thin frames, no title plates or corners – always used where the
## map needs the room) or "off" (only the colours).

const LEVELS := [["Full", "full"], ["Subtle", "light"], ["None", "off"]]
const BITMAPS := ["png", "webp", "jpg", "jpeg"]
const MAX_SIDE := 1024.0                 # logical px of one part
const CALM_VIEWS := ["play", "map_editor", "scene_editor", "asset_editor"]

static var parts: Dictionary = {}
static var inks: Dictionary = {}
static var heading: Dictionary = {}
static var tight := false                # "tight": true: narrow margins and gaps, more room for the content (room())
static var icon_style: Dictionary = {}   # how the design draws the built-in icons (IconPacks.styled)
static var folder := ""                  # pictures of a design package
static var level := "full"
static var radius := -1.0                # corners of the plain boxes next to the drawn ones (-1 = as asked)
static var turned := false               # the light version of a design whose states were chosen for dark grounds (color())
static var _files: Dictionary = {}       # folder -> AppAssets.listing of it
static var _cache: Dictionary = {}
static var _calm: Theme


static func clear() -> void:
	parts = {}
	inks = {}
	heading = {}
	tight = false
	icon_style = {}
	folder = ""
	radius = -1.0
	_files.clear()
	_cache.clear()
	_calm = null


## Use the parts of a look document ({} = none).
static func use(doc: Dictionary, p_folder: String = "") -> void:
	clear()
	folder = p_folder
	parts = (doc["parts"] as Dictionary).duplicate(true) if doc.get("parts") is Dictionary else {}
	_load_drawings(doc.get("palette"))
	radius = Store.f(doc.get("radius", -1.0), -1.0) if not parts.is_empty() else -1.0
	tight = bool(doc.get("tight", false))
	heading = doc["heading"] if doc.get("heading") is Dictionary else {}
	icon_style = doc["icons"] if doc.get("icons") is Dictionary else {}
	for k: String in ["line", "line_hi", "dark", "fill", "fill_hi", "title"]:
		var v := str((doc.get("inks", {}) as Dictionary).get(k, "")) if doc.get("inks") is Dictionary else ""
		inks[k] = Color.html(v) if Color.html_is_valid(v) else _own_ink(k)


## Inks of a scheme that only brings colours.
static func _own_ink(k: String) -> Color:
	match k:
		"line":
			return AppTheme.MUTED.lerp(AppTheme.ACCENT, 0.35)
		"line_hi":
			return AppTheme.TEXT.lerp(AppTheme.ACCENT, 0.25)
		"dark":
			return AppTheme.BG.darkened(0.55)
		"fill":
			return AppTheme.SURFACE2
		"title":
			return AppTheme.TEXT
	return AppTheme.SURFACE2.lightened(0.05)


static func active(lv: String = "") -> bool:
	return not parts.is_empty() and (level if lv.is_empty() else lv) != "off"


static func has(part: String, lv: String = "") -> bool:
	return active(lv) and parts.get(part) is Dictionary


## Are titles on plates and loose ornaments drawn?
static func rich() -> bool:
	return active() and level == "full"


## Builds something in the design's colours only, without its drawn parts (the settings window). -> what `build` returns.
static func plainly(build: Callable) -> Variant:
	var was := level
	level = "off"
	var out: Variant = build.call()
	level = was
	return out


## Names with "+" / "-" / "--" are lighter / darker. In the light version of a dark design (turned) they do what they are
## for there: grounds stand out by a shade, dark tints of a colour become light ones, so that dark text reads on them.
## solid: a part that is filled with the colour itself (the main button) keeps the plain meaning.
static func color(name: String, solid: bool = false) -> Color:
	var n := name.rstrip("+-")
	var c: Color
	if inks.has(n):
		c = inks[n]
	else:
		match n:
			"bg": c = AppTheme.BG
			"surface": c = AppTheme.SURFACE
			"surface2": c = AppTheme.SURFACE2
			"surface3": c = AppTheme.SURFACE3
			"border": c = AppTheme.BORDER
			"text": c = AppTheme.TEXT
			"muted": c = AppTheme.MUTED
			"faint": c = AppTheme.FAINT
			"accent", "bar": c = AppTheme.ACCENT
			"bar_hi": c = AppTheme.ACCENT.lightened(0.3)
			"accent_dim": c = AppTheme.ACCENT_DIM
			"on_accent": c = AppTheme.ON_ACCENT
			"danger": c = AppTheme.DANGER
			"success": c = AppTheme.SUCCESS
			"warning": c = AppTheme.WARNING
			"info": c = AppTheme.INFO
			_: c = AppTheme.TEXT
	if turned and not solid and name != n:
		if n in ["bg", "surface", "surface2", "surface3", "fill", "fill_hi"]:
			return c.darkened(0.05) if name.ends_with("+") else c.lerp(Color.WHITE, 0.6)
		if n in ["accent", "accent_dim", "danger", "success"] and name.ends_with("-"):
			return AppTheme.SURFACE.lerp(c, 0.22 if name.ends_with("--") else 0.36)
	if name.ends_with("+"):
		c = c.lightened(0.12)
	elif name.ends_with("--"):
		c = c.darkened(0.6)
	elif name.ends_with("-"):
		c = c.darkened(0.3)
	return c


static var _names: RegEx
static var _hex: RegEx
static var _width: RegEx

## Put the colours into a drawing. vars: placeholder -> colour name, "#hex" or [name, strength] (the rest is the surface).
static func paint(svg: String, vars: Dictionary, solid: bool = false) -> String:
	if _names == null:
		_names = RegEx.create_from_string("\\{([a-z_0-9]+[+-]*)\\}")
	var out := ""
	var at := 0
	for m in _names.search_all(svg):
		var v: Variant = vars.get(m.get_string(1), m.get_string(1))
		var strength := 1.0
		if v is Array and (v as Array).size() == 2:
			strength = clampf(Store.f(v[1], 1.0), 0.0, 1.0)
			v = v[0]
		var c := Color.html(str(v)) if str(v).begins_with("#") and Color.html_is_valid(str(v)) else color(str(v), solid)
		out += svg.substr(at, m.get_start() - at) + "#" + AppTheme.SURFACE2.lerp(c, strength).to_html(false)
		at = m.get_end()
	return out + svg.substr(at)


## The picture of a part (null = none or damaged). k = px per logical px, 0 = UI.scale (the player display has its own).
static func tex(part: String, state: String = "", vars: Dictionary = {}, k: float = 0.0) -> Texture2D:
	if k <= 0.0:
		k = UI.scale
	var key := "%s|%s|%s|%s" % [part, state, "" if vars.is_empty() else str(vars), k]
	if _cache.has(key):
		return _cache[key]
	var t: Texture2D = null
	if parts.get(part) is Dictionary:
		var size := _size(parts[part])
		var img := image(part, state, vars, maxi(1, roundi(size.x * k)), maxi(1, roundi(size.y * k)))
		if img != null:
			t = ImageTexture.create_from_image(img)
	_cache[key] = t
	return t


## A part drawn at w × h px.
static func image(part: String, state: String, vars: Dictionary, w: int, h: int) -> Image:
	var p: Dictionary = parts[part]
	var bitmap := _bitmap(p, state)
	if not bitmap.is_empty():
		var img := LibImport.load_image(bitmap)
		if img == null:
			return null
		img.convert(Image.FORMAT_RGBA8)
		img.resize(w, h, Image.INTERPOLATE_LANCZOS)
		if not state.is_empty() and not bitmap.get_file().get_basename().ends_with("." + state):
			# no picture of its own for this state
			match state:
				"hover": img.adjust_bcs(1.15, 1.0, 1.0)
				"pressed": img.adjust_bcs(0.85, 1.0, 1.0)
				"disabled": img.adjust_bcs(0.6, 0.9, 0.4)
		return img
	if not p.has("_svg"):
		return null
	var look: Dictionary = (p["states"] as Dictionary).get(state, {}) if p.get("states") is Dictionary and (p["states"] as Dictionary).get(state) is Dictionary else {}
	look = look.duplicate()
	look.merge(vars, true)
	return _raster(paint(str(p["_svg"]), look, part == "primary"), w, h)


## Pixel picture of a part ("" = it is an SVG drawing): "button.hover.png" for a state, else "button.png". A picture beside the
## SVG of the same name wins, so that one only has to put it there.
static func _bitmap(p: Dictionary, state: String) -> String:
	var name := str(p.get("image", ""))
	if name.is_empty() or folder.is_empty() or LibImport.safe_rel(name) != name:
		return ""
	for base: String in ([name.get_basename() + "." + state] if not state.is_empty() else []) + [name.get_basename()]:
		var found := _file(base, BITMAPS)
		if not found.is_empty():
			return found
	return ""


## A file of the design as it is spelled (card.PNG for "card"), "" = none.
static func _file(stem: String, extensions: Array) -> String:
	var dir := folder.path_join(stem).get_base_dir()
	if not _files.has(dir):
		_files[dir] = AppAssets.listing(dir)
	return AppAssets.pick(_files[dir], stem.get_file(), extensions)


## Loads the drawing of every part as text in which names stand for the colours of the palette.
static func _load_drawings(palette: Variant) -> void:
	for k: String in parts:
		if not (parts[k] is Dictionary):
			continue
		var p: Dictionary = parts[k]
		var name := str(p.get("image", ""))
		if p.has("svg"):
			var size := _size(p)
			p["_svg"] = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"%s\" height=\"%s\" viewBox=\"0 0 %s %s\">%s</svg>" % [size.x, size.y, size.x, size.y, str(p["svg"])]
		elif name.get_extension().to_lower() == "svg" and LibImport.safe_rel(name) == name and not folder.is_empty():
			var drawing := _file(name.get_basename(), ["svg"])
			var text := FileAccess.get_file_as_string(drawing) if not drawing.is_empty() else ""
			if not text.is_empty() and AppLooks.drawing_is_safe(text):
				p["_svg"] = with_names(text, palette if palette is Dictionary else {})
			elif folder.begins_with(AppAssets.root):
				AppAssets.warn(folder.path_join(name))      # this part stays plain


## "#a2abb1" -> "{line}" for every colour of the palette.
static func with_names(svg: String, palette: Dictionary) -> String:
	var low := {}
	for h: Variant in palette:
		low[str(h).to_lower()] = str(palette[h])
	if _hex == null:
		_hex = RegEx.create_from_string("#[0-9a-fA-F]{6}\\b")
	var out := ""
	var at := 0
	for m in _hex.search_all(svg):
		var name := str(low.get(m.get_string().to_lower(), ""))
		if name.is_empty():
			continue
		out += svg.substr(at, m.get_start() - at) + "{" + name + "}"
		at = m.get_end()
	return out + svg.substr(at)


## Draw an SVG at exactly w × h px, whatever size it names itself.
static func _raster(svg: String, w: int, h: int) -> Image:
	if _width == null:
		_width = RegEx.create_from_string("<svg[^>]*?\\swidth=[\"']([0-9.]+)(px)?[\"']")
	var m := _width.search(svg)
	var s := w / maxf(0.5, m.get_string(1).to_float()) if m != null else 1.0
	var img := Image.new()
	if img.load_svg_from_string(svg, s) != OK or img.is_empty():
		return null
	if absf(img.get_width() - w) > 2.0:
		s *= float(w) / img.get_width()      # another unit (mm, %): now the real size is known
		if img.load_svg_from_string(svg, s) != OK or img.is_empty():
			return null
	if img.get_width() != w or img.get_height() != h:
		img.resize(w, h, Image.INTERPOLATE_BILINEAR)
	return img


## A part as a picture of w × h logical px (check marks; null = the design has none).
static func icon(part: String, w: float, h: float, alpha: float = 1.0) -> Texture2D:
	if not has(part):
		return null
	var key := "icon|%s|%s|%s|%s|%s" % [part, w, h, alpha, UI.scale]
	if not _cache.has(key):
		var img := image(part, "", {}, maxi(1, UI.s(w)), maxi(1, UI.s(h)))
		if img != null and alpha < 1.0:
			for y in img.get_height():
				for x in img.get_width():
					var c := img.get_pixel(x, y)
					img.set_pixel(x, y, Color(c, c.a * alpha))
		_cache[key] = ImageTexture.create_from_image(img) if img != null else null
	return _cache[key]


static func _size(p: Dictionary) -> Vector2:
	return Store.v2(p.get("size", [32, 32]), Vector2(32, 32)).clamp(Vector2(4, 4), Vector2(MAX_SIDE, MAX_SIDE))


static func part_size(part: String) -> Vector2:
	return _size(parts[part]) if parts.get(part) is Dictionary else Vector2.ZERO


static func _four(p: Dictionary, key: String) -> Array:
	var v: Variant = p.get(key)
	return [0, 0, 0, 0] if not (v is Array) or (v as Array).size() != 4 else (v as Array).map(func(x: Variant) -> float: return Store.f(x))


## Width of the drawn edge of a part (logical px): content may go up to it, not under it.
static func edge(part: String) -> float:
	return Store.f((parts[part] as Dictionary).get("edge", 0.0)) if parts.get(part) is Dictionary else 0.0


## The part as a style box. Inner margins: those of `like` (the plain style it replaces) unless the part has its own.
static func box(part: String, state: String = "", like: StyleBox = null, vars: Dictionary = {}, k: float = 0.0) -> StyleBoxTexture:
	if k <= 0.0:
		k = UI.scale
	var t := tex(part, state, vars, k)
	if t == null:
		return null
	var p: Dictionary = parts[part]
	var s := StyleBoxTexture.new()
	s.texture = t
	var cut := _four(p, "slice")
	var out := _four(p, "out")
	var pad := _four(p, "pad")
	for i in 4:
		s.set_texture_margin(i, roundf(cut[i] * k))
		s.set_expand_margin(i, roundf(out[i] * k))
		s.set_content_margin(i, roundf(pad[i] * k) if p.has("pad") else (like.get_margin(i) if like != null else roundf(cut[i] * k)))
	if bool(p.get("tile", false)):
		s.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE
		s.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE
	return s

# ================================================================ theme

## Put the parts into a theme built by AppTheme.
static func dress(t: Theme, lv: String) -> void:
	if not active(lv):
		return
	var put := func(part: String, state: String, name: String, type: String) -> void:
		var old := t.get_stylebox(name, type) if t.has_stylebox(name, type) else null
		var b := box(part, state, old)
		if b != null:
			t.set_stylebox(name, type, b)
	var card := "card" if lv == "full" or not parts.has("card.light") else "card.light"
	for p: Array in [[card, "Card"], ["inset", "Inset"], ["popup", "Toast"], ["popup", "Overlay"], ["sidebar", "Sidebar"]]:
		put.call(p[0], "", "panel", p[1])
	for c: String in ["PopupPanel", "PopupMenu", "TooltipPanel"]:
		put.call("popup", "", "panel", c)
	for type: String in ["Button", "OptionButton", "Primary", "Danger", "Chip"]:
		var part := "button" if type in ["Button", "OptionButton"] else type.to_lower()
		for st: String in ["normal", "hover", "pressed", "disabled"]:
			put.call(part, st, st, type)
		put.call(part, "pressed", "hover_pressed", type)
	# texts stand on the pictures, which need not have the accent colour: use the colour that reads well on them
	for type: String in ["Nav", "Chip", "Tool"]:
		if has(type.to_lower(), lv) and _contrast_on(type.to_lower(), "pressed", AppTheme.ACCENT) < 4.5 and _contrast_on(type.to_lower(), "pressed", AppTheme.TEXT) > _contrast_on(type.to_lower(), "pressed", AppTheme.ACCENT):
			for c: String in ["font_pressed_color", "font_hover_pressed_color", "icon_pressed_color", "icon_hover_pressed_color"]:
				t.set_color(c, type, AppTheme.TEXT)
	if has("primary", lv) and tex("primary", "normal") != null:
		for st: Array in [["normal", ["font_color", "font_focus_color", "icon_normal_color", "icon_focus_color"]], ["hover", ["font_hover_color", "icon_hover_color"]],
				["pressed", ["font_pressed_color", "font_hover_pressed_color", "icon_pressed_color", "icon_hover_pressed_color"]]]:
			var on := AppTheme.ON_ACCENT if _contrast_on("primary", st[0], AppTheme.ON_ACCENT) >= _contrast_on("primary", st[0], AppTheme.TEXT) else AppTheme.TEXT
			for c: String in st[1]:
				t.set_color(c, "Primary", on)
	for type: String in ["Tool", "Nav"]:
		for st: String in ["pressed", "hover_pressed"]:
			put.call(type.to_lower(), "pressed", st, type)
	for c: String in ["LineEdit", "TextEdit", "CodeEdit"]:
		for st: String in ["normal", "focus", "read_only"]:
			put.call("input", st, st, c)
	for c: String in ["TabContainer", "TabBar"]:
		put.call("tab", "", "tab_selected", c)
	if parts.has("backdrop"):
		# the pattern behind everything shows through
		t.set_stylebox("panel", "TabContainer", StyleBoxEmpty.new())
		t.set_stylebox("tabbar_background", "TabContainer", StyleBoxEmpty.new())
	put.call("progress", "", "background", "ProgressBar")
	put.call("progress_fill", "", "fill", "ProgressBar")
	for c: String in ["HSlider"]:
		put.call("slider", "", "slider", c)
		put.call("slider_fill", "", "grabber_area", c)
		put.call("slider_fill", "", "grabber_area_highlight", c)
	if has("knob", lv):
		for c: String in ["HSlider", "VSlider"]:
			t.set_icon("grabber", c, tex("knob"))
			t.set_icon("grabber_highlight", c, tex("knob", "", {"line": "line_hi"}))
			t.set_icon("grabber_disabled", c, tex("knob", "", {"line": "faint", "line_hi": "muted"}))
	for v: Array in [["VScrollBar", "scroll_v", "grabber"], ["HScrollBar", "scroll_h", "grabber_h"]]:
		if lv == "full":
			put.call(v[1], "", "scroll", v[0])
			put.call(v[1], "", "scroll_focus", v[0])
		put.call(v[2], "normal", "grabber", v[0])
		put.call(v[2], "hover", "grabber_highlight", v[0])
		put.call(v[2], "pressed", "grabber_pressed", v[0])
	put.call("sep", "", "separator", "HSeparator")
	t.set_constant("rich", "Design", 1 if lv == "full" else 0)      # asked by things that draw ornaments themselves
	if lv == "full":
		t.set_color("font_color", "H1", color("title"))
	if has("arrow", lv):
		t.set_icon("arrow", "OptionButton", tex("arrow"))
	var font := heading_font(t.default_font)
	if font != null:
		# "small": the face is also good for small headings and numbers (a Copperplate 0 looks like an O)
		for v: String in ["H1", "H2", "H3"] if bool(heading.get("small", false)) else ["H1"]:
			t.set_font("font", v, font)


## Contrast of a text colour on the middle of a part, where it is worst.
static func _contrast_on(part: String, state: String, c: Color) -> float:
	var t := tex(part, state)
	if t == null:
		return 0.0
	var img := t.get_image()
	var w := 100.0
	for y: float in [0.3, 0.5, 0.7]:
		w = minf(w, AppLooks.contrast(c, img.get_pixel(img.get_width() / 2, int(img.get_height() * y))))
	return w


## The heading face of the design, when this computer has one of them.
static func heading_font(base: Font) -> Font:
	var names: Array = heading.get("fonts", []) if heading.get("fonts") is Array else []
	var file := str(heading.get("file", ""))          # a font in the design's own folder
	if base == null or (names.is_empty() and file.is_empty()):
		return null
	if _cache.has("font"):
		return _cache["font"]
	if not file.is_empty() and not folder.is_empty() and LibImport.safe_rel(file) == file and file.get_extension().to_lower() in ["ttf", "otf"] and not _file(file.get_basename(), [file.get_extension()]).is_empty():
		var own := FontFile.new()
		if own.load_dynamic_font(_file(file.get_basename(), [file.get_extension()])) == OK:
			own.fallbacks = [base]
			_cache["font"] = own
			# a variable font: draw it in the weight the design asks for
			var wght := TextServerManager.get_primary_interface().name_to_tag("wght")
			if heading.has("weight") and own.get_supported_variation_list().has(wght):
				var v := FontVariation.new()
				v.base_font = own
				v.variation_opentype = {wght: clampi(Store.i(heading["weight"], 400), 100, 900)}
				v.fallbacks = [base]
				_cache["font"] = v
			return _cache["font"]
	var have := OS.get_system_fonts()
	var f: SystemFont = null
	for n: Variant in names:
		if have.has(str(n)):
			f = SystemFont.new()
			f.font_names = PackedStringArray([str(n)])
			f.font_weight = clampi(Store.i(heading.get("weight", 700), 700), 100, 900)
			f.fallbacks = [base]
			break
	_cache["font"] = f
	return f


static func upper() -> bool:
	return rich() and bool(heading.get("uppercase", false))


## Theme for views whose content needs the room (map, play): never more than subtle. null = nothing to change.
static func calm_theme() -> Theme:
	if not rich():
		return null
	if _calm == null:
		_calm = AppTheme.build("light")
	return _calm

# ================================================================ loose ornaments

## A picture that is not part of a control's frame (window corners, the gem of a separator).
static func ornament(part: String, alpha: float = 1.0) -> TextureRect:
	var r := TextureRect.new()
	r.texture = tex(part)
	r.modulate.a = alpha
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.stretch_mode = TextureRect.STRETCH_KEEP
	r.size = r.texture.get_size() if r.texture != null else Vector2.ZERO
	return r


## The pattern behind all views.
static func backdrop() -> Control:
	if not has("backdrop"):
		return null
	var r := TextureRect.new()
	r.texture = tex("backdrop")
	r.stretch_mode = TextureRect.STRETCH_TILE
	r.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


## The frame around a view (part "window", drawn in its own margin so that nothing scrolls over or under it), with an
## ornament in the middle of each side (part "window_mid", drawn for the upper edge). null = the design has none.
static func window_frame() -> Control:
	if not rich() or not has("window"):
		return null
	var c := Control.new()
	c.name = "DesignFrame"
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.draw.connect(func() -> void: draw_window(c, Rect2(Vector2.ZERO, c.size)))
	c.resized.connect(c.queue_redraw)
	return c


## Draw the window frame along the inner side of r. k = px per logical px (0 = UI.scale).
static func draw_window(ci: Control, r: Rect2, k: float = 0.0) -> void:
	if not rich() or not has("window"):
		return
	var frame := box("window", "", null, {}, k)
	frame.draw_center = false
	frame.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
	frame.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
	ci.draw_style_box(frame, r)
	var mid := tex("window_mid", "", {}, k) if has("window_mid") else null
	if mid == null:
		return
	var s := mid.get_size()
	var c := r.get_center()
	for side: Array in [[Vector2(c.x - s.x * 0.5, r.position.y), 0.0, r.size.x], [Vector2(c.x + s.x * 0.5, r.end.y), PI, r.size.x], [Vector2(r.position.x, c.y + s.x * 0.5), -PI * 0.5, r.size.y], [Vector2(r.end.x, c.y - s.x * 0.5), PI * 0.5, r.size.y]]:
		if float(side[2]) > s.x * 4.0:
			ci.draw_set_transform((side[0] as Vector2).round(), side[1])
			ci.draw_texture(mid, Vector2.ZERO)
	ci.draw_set_transform(Vector2.ZERO)


## Inks for a part that is drawn on the paper of the player display.
static func paper_vars() -> Dictionary:
	var p := AppLooks.tv_color("paper")
	var b := AppLooks.tv_color("paper_border")
	return {"fill": "#" + p.to_html(false), "fill_hi": "#" + p.lightened(0.18).to_html(false), "line": "#" + b.to_html(false), "line-": "#" + b.darkened(0.2).to_html(false),
		"line_hi": "#" + b.lightened(0.35).to_html(false), "dark": "#" + b.darkened(0.55).to_html(false), "title": "#" + b.to_html(false), "title-": "#" + b.darkened(0.2).to_html(false), "accent": "#" + b.to_html(false)}


## Room the window frame takes on each side (device px).
static func gutter() -> int:
	return UI.s(_four(parts["window"], "pad")[0]) if rich() and has("window") else 0


## Width of the window frame itself (logical px), whatever the level.
static func edge_of_window() -> float:
	return float(_four(parts["window"], "pad")[0]) if parts.get("window") is Dictionary else 0.0


## A margin or gap (logical px) in the design in use: in a "tight" one everything above a few px shrinks, large ones most.
static func room(px: float) -> float:
	return px if not tight or px <= 6.0 else roundf(6.0 + (px - 6.0) * 0.35)


## Outer margin of a view (logical px): less when the window frame already keeps it off the edge.
static func view_margin(wish: float) -> float:
	return wish if gutter() == 0 else maxf(8.0, wish - 10.0)


## Behind a heading a line with a small gem runs to the right, as far as the label reaches (part "trail": gem left, line).
static func trail(l: Label) -> Label:
	if not rich() or not has("trail"):
		return l
	l.draw.connect(func() -> void:
		if l.get_theme_constant("rich", "Design") != 1:
			return
		var f := l.get_theme_font("font")
		var text := l.text.to_upper() if l.uppercase else l.text
		var x := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x + UI.s(10)
		var h := float(UI.s(part_size("trail").y))
		if l.size.x - x > UI.s(60):
			l.draw_style_box(box("trail"), Rect2(x, roundf((l.size.y - h) * 0.5), l.size.x - x, h)))
	return l
