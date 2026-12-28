class_name PeopleUtil
extends RefCounted
## Pure helpers for players & characters (D&D 5e maths, unit conversion, campaign membership,
## filtering/sorting, carried-light presets). No UI state — safe to use from every module.

## Feet per grid cell used for character senses (Model: darkvision / vision_range / light in CELLS).
const FT_PER_CELL := 5.0

const ABILITIES: Array[String] = ["str", "dex", "con", "int", "wis", "cha"]
## English source labels — display through ability_label() / ability_name().
## "##ability" context: other catalogs translate the bare abbreviations differently (I18n.t strips it in English).
const ABILITY_LABELS := {"str": "STR##ability", "dex": "DEX##ability", "con": "CON##ability", "int": "INT##ability", "wis": "WIS##ability", "cha": "CHA##ability"}
const ABILITY_NAMES := {"str": "Strength", "dex": "Dexterity", "con": "Constitution", "int": "Intelligence", "wis": "Wisdom", "cha": "Charisma"}

const STATUSES: Array[String] = ["active", "retired", "dead"]
## English source labels — display through status_label().
const STATUS_LABELS := {"active": "Active", "retired": "Retired", "dead": "Dead"}

## Model.CONDITIONS are English keys AND the English source labels; condition_label() translates
## them through the people catalog (stored values stay the English keys).

## Token footprints (cells) by 5e size category. English source labels — use token_sizes() for display.
const TOKEN_SIZES := [["Tiny (½ cell)", 0.5], ["Small / Medium (1 cell)", 1.0], ["Large (2 × 2)", 2.0], ["Huge (3 × 3)", 3.0], ["Gargantuan (4 × 4)", 4.0]]

## Standard 5e light sources (English source names, translated where shown / when applied). bright/dim are RADII IN FEET here; `light_from_preset` converts to cells.
const BUILTIN_LIGHTS := [
	{"key": "candle", "name": "Candle", "bright_ft": 5, "dim_ft": 10, "color": "#ffc779", "anim": "candle"},
	{"key": "torch", "name": "Torch", "bright_ft": 20, "dim_ft": 40, "color": "#ffb561", "anim": "torch"},
	{"key": "lantern", "name": "Lantern", "bright_ft": 30, "dim_ft": 60, "color": "#ffd9a0", "anim": "flicker"},
	{"key": "light_spell", "name": "Light (spell)", "bright_ft": 20, "dim_ft": 40, "color": "#f2f6ff", "anim": "none"},
	{"key": "daylight", "name": "Daylight (spell)", "bright_ft": 60, "dim_ft": 120, "color": "#fff8e0", "anim": "none"},
]

# ================================================================ 5e maths

## Ability modifier: floor((score - 10) / 2). 10 → 0, 9 → -1, 1 → -5, 20 → +5.
static func ability_mod(score: Variant) -> int:
	return floori((Store.i(score, 10) - 10) / 2.0)


## Signed display text: 2 → "+2", 0 → "+0", -1 → "−1" (typographic minus).
static func mod_text(mod: int) -> String:
	return ("+%d" % mod) if mod >= 0 else ("−%d" % -mod)


## Proficiency bonus by character level (1–4: +2, 5–8: +3, …).
static func proficiency_bonus(level: Variant) -> int:
	return 2 + (clampi(Store.i(level, 1), 1, 20) - 1) / 4


# ================================================================ units

## Feet → grid cells (60 ft → 12.0). Never negative.
static func ft_to_cells(ft: float, ft_per_cell: float = FT_PER_CELL) -> float:
	if ft_per_cell <= 0.0:
		return 0.0
	return maxf(0.0, ft) / ft_per_cell


## Grid cells → whole feet (12.0 → 60).
static func cells_to_ft(cells: Variant, ft_per_cell: float = FT_PER_CELL) -> int:
	return roundi(maxf(0.0, Store.f(cells)) * ft_per_cell)


## "12 cells" / "1 cell" / "2.5 cells" (decimal separator of the active language)
static func cells_text(cells: float) -> String:
	return I18n.t("%s cell" if is_equal_approx(cells, 1.0) else "%s cells") % num_text(cells)


## Number with at most one decimal and the decimal separator of the active language: 12 / 2.5 (de: 2,5).
static func num_text(value: float) -> String:
	if is_equal_approx(value, roundf(value)):
		return str(int(roundf(value)))
	return ("%.1f" % value).replace(".", I18n.t(".##decimal separator"))


static func ability_label(key: Variant) -> String:
	return I18n.t(str(ABILITY_LABELS.get(str(key), str(key))))


static func ability_name(key: Variant) -> String:
	return I18n.t(str(ABILITY_NAMES.get(str(key), str(key))))


## TOKEN_SIZES with translated labels: [[label, cells], …]
static func token_sizes() -> Array:
	var out: Array = []
	for s: Array in TOKEN_SIZES:
		out.append([I18n.t(str(s[0])), s[1]])
	return out

# ================================================================ hit points

## Apply damage: temporary HP absorb first, HP never drop below 0. Mutates `ch`.
static func apply_damage(ch: Dictionary, amount: int) -> void:
	var left := maxi(0, amount)
	var temp := maxi(0, Store.i(ch.get("hp_temp", 0)))
	var absorbed := mini(temp, left)
	ch["hp_temp"] = temp - absorbed
	left -= absorbed
	ch["hp"] = maxi(0, Store.i(ch.get("hp", 0)) - left)


## Heal up to hp_max (temporary HP are untouched). Mutates `ch`.
static func apply_heal(ch: Dictionary, amount: int) -> void:
	var hp_max := maxi(0, Store.i(ch.get("hp_max", 0)))
	var hp := Store.i(ch.get("hp", 0))
	ch["hp"] = maxi(hp, mini(hp_max, hp + maxi(0, amount)))


## 0..1 share of current HP.
static func hp_fraction(ch: Dictionary) -> float:
	var hp_max := Store.i(ch.get("hp_max", 0))
	if hp_max <= 0:
		return 0.0
	return clampf(float(Store.i(ch.get("hp", 0))) / float(hp_max), 0.0, 1.0)


## Text on a hit point bar: readable on the bar's colour when the bar is mostly full (on the empty track otherwise).
static func hp_text_color(fraction: float) -> Color:
	return AppTheme.readable_on(hp_color(fraction).darkened(0.15)) if fraction >= 0.5 else AppTheme.TEXT


## The empty part of a hit point bar (the ProgressBar track of the app theme).
static func hp_track_color() -> Color:
	return AppTheme.SURFACE3


## Text and outline colour for a hit point bar: the text runs across the filled part and the empty track, so it has to read
## on both – the design's own colours when one pair does (4.5), else light text with a dark outline.
static func hp_text_colors(track: Color, fill: Color) -> Array:
	var best: Array = [Color.WHITE, Color.BLACK]
	var best_k := 0.0
	for text: Color in [AppTheme.TEXT, AppTheme.readable_on(fill), AppTheme.BG, Color.WHITE, Color.BLACK]:
		var outline := Color.BLACK if text.get_luminance() > 0.5 else Color.WHITE
		var k := 100.0
		for g: Color in [track, fill]:
			k = minf(k, maxf(AppLooks.contrast(text, g), AppLooks.contrast(outline, g)))
		if k > best_k + 0.01:
			best_k = k
			best = [text, outline]
		if k >= 4.5 and text != Color.WHITE and text != Color.BLACK:
			return [text, outline]
	return best


## Average level as shown everywhere (one decimal, "–" without characters).
static func avg_level_text(levels: Array) -> String:
	if levels.is_empty():
		return "–"
	var sum := 0.0
	for l: Variant in levels:
		sum += float(l)
	return num_text(snappedf(sum / levels.size(), 0.1))


## Traffic-light color for an HP share.
static func hp_color(fraction: float) -> Color:
	if fraction > 0.5:
		return AppTheme.SUCCESS
	if fraction > 0.25:
		return AppTheme.WARNING
	return AppTheme.DANGER


## "23 / 31" or "23 / 31  (+5)" with temporary HP.
static func hp_text(ch: Dictionary) -> String:
	var t := "%d / %d" % [Store.i(ch.get("hp", 0)), Store.i(ch.get("hp_max", 0))]
	var temp := Store.i(ch.get("hp_temp", 0))
	if temp > 0:
		t += "  (+%d)" % temp
	return t

# ================================================================ text helpers

## "Fighter (Champion) 5" — class, optional subclass, level. Falls back to "Level 5". A class text that already carries
## levels (multiclass "Kämpfer 3 / Magier 2", written by the character sheet) gets no extra level.  # i18n-ok
static func class_line(ch: Dictionary) -> String:
	var cls := str(ch.get("class_name", "")).strip_edges()
	var sub := str(ch.get("subclass", "")).strip_edges()
	var lvl := Store.i(ch.get("level", 1), 1)
	if cls.is_empty():
		return I18n.t("Level %d") % lvl
	var numbered := RegEx.create_from_string("\\d").search(cls) != null
	if not sub.is_empty() and not numbered:
		cls += " (%s)" % sub
	return cls if numbered else "%s %d" % [cls, lvl]


## "Dwarf · Fighter (Champion) 5"
static func summary_line(ch: Dictionary) -> String:
	var species := str(ch.get("species", "")).strip_edges()
	return class_line(ch) if species.is_empty() else "%s · %s" % [species, class_line(ch)]


static func status_label(status: Variant) -> String:
	return I18n.t(str(STATUS_LABELS.get(str(status), str(status))))


## Built-ins translated ("Exhaustion 3" with its level), own conditions = the user's name (Conditions.label).
static func condition_label(key: Variant, world_id: String = "") -> String:
	var lvl := exhaustion_level([key])
	if lvl > 0 and str(key).strip_edges() != "Exhaustion":
		return I18n.t("Exhaustion %d") % lvl
	return Conditions.label(str(key), world_id)


# ---------------------------------------------------------------- gengap (wave 8): exhaustion level, save proficiencies

## Exhaustion level (0 = none) from a conditions array: "Exhaustion" = 1, "Exhaustion 3" / "Exhaustion:3" = 3
## (the format dice/ SaveBonus reads); several entries → the highest, clamped to 1..6 (SRD 5.2).
static func exhaustion_level(conditions: Variant) -> int:
	var lvl := 0
	if not (conditions is Array):
		return 0
	for c: Variant in conditions:
		var s := str(c).strip_edges()
		if not s.begins_with("Exhaustion"):
			continue
		var digits := RegEx.create_from_string("\\d+").search(s)
		lvl = maxi(lvl, clampi(digits.get_string(0).to_int(), 1, 6) if digits != null else 1)
	return lvl


## Writes the level into the conditions array (in place): every exhaustion entry is replaced by ONE entry —
## "Exhaustion" for level 1 (the plain key Play's condition chips use), "Exhaustion N" for 2..6, none for 0.
static func set_exhaustion(conditions: Array, level: int) -> void:
	var at := -1
	for i in range(conditions.size() - 1, -1, -1):
		if str(conditions[i]).strip_edges().begins_with("Exhaustion"):
			conditions.remove_at(i)
			at = i
	level = clampi(level, 0, 6)
	if level <= 0:
		return
	var entry := "Exhaustion" if level == 1 else "Exhaustion %d" % level
	if at < 0 or at > conditions.size():
		conditions.append(entry)
	else:
		conditions.insert(at, entry)


## Saving throw proficiencies of a class (SRD 5.2 class table through dice/ SaveBonus; [] when unknown).
static func class_save_proficiencies(class_name_text: String) -> Array[String]:
	var out: Array[String] = []
	if class_name_text.strip_edges().is_empty():
		return out
	var key := SaveBonus.class_key(class_name_text)
	var table: Variant = SaveBonus.CLASS_SAVES.get(key)
	if table is Array:
		for a: Variant in table:
			out.append(str(a))
	return out


## Name of the character's player ("" if unassigned / unknown).
static func player_name(ch: Dictionary) -> String:
	var p: Dictionary = Campaigns.get_player(str(ch.get("player_id", "")))
	return str(p.get("name", ""))


## Display color of the character's player (FAINT if unassigned).
static func player_color(ch: Dictionary) -> Color:
	var p: Dictionary = Campaigns.get_player(str(ch.get("player_id", "")))
	if p.is_empty():
		return AppTheme.FAINT
	return Store.color(p.get("color", ""), AppTheme.ACCENT)

# ================================================================ campaign membership

static func is_member(campaign: Dictionary, character_id: String) -> bool:
	var ids: Variant = campaign.get("character_ids", [])
	return ids is Array and (ids as Array).has(character_id)


## Add/remove a character in campaign.character_ids (in place, NOT saved). Keeps
## campaign.player_ids in step: the character's player is added with it and removed again once
## none of that player's characters is left in the campaign. Returns true if something changed.
static func set_membership(campaign: Dictionary, character_id: String, on: bool) -> bool:
	if campaign.is_empty() or character_id.is_empty():
		return false
	if not (campaign.get("character_ids") is Array):
		campaign["character_ids"] = []
	if not (campaign.get("player_ids") is Array):
		campaign["player_ids"] = []
	var ids: Array = campaign["character_ids"]
	var player_ids: Array = campaign["player_ids"]
	if ids.has(character_id) == on:
		return false
	var pid := str(Campaigns.get_character(character_id).get("player_id", ""))
	if on:
		ids.append(character_id)
		if not pid.is_empty() and not player_ids.has(pid):
			player_ids.append(pid)
	else:
		ids.erase(character_id)
		if not pid.is_empty():
			var still := false
			for other in ids:
				if str(Campaigns.get_character(str(other)).get("player_id", "")) == pid:
					still = true
					break
			if not still:
				player_ids.erase(pid)
	return true


## Toggle membership and persist via Campaigns.save_campaign. Returns the new state
## (true = character is now part of the campaign).
static func toggle_membership(campaign_id: String, character_id: String) -> bool:
	var c: Dictionary = Campaigns.get_campaign(campaign_id)
	if c.is_empty():
		return false
	var on := not is_member(c, character_id)
	if set_membership(c, character_id, on):
		Campaigns.save_campaign(c)
	return is_member(c, character_id)


## Campaigns a character belongs to (sorted by name).
static func campaigns_of_character(character_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in Campaigns.list_campaigns():
		if is_member(c, character_id):
			out.append(c)
	return out

# ================================================================ filter / sort

## filter keys (all optional): text (name, class, species, player; case-insensitive),
## campaign_id ("" = all, "-" = in no campaign), player_id ("" = all, "-" = unassigned), status ("" = all)
static func filter_characters(chars: Array, filter: Dictionary) -> Array[Dictionary]:
	var text := str(filter.get("text", "")).strip_edges().to_lower()
	var campaign_id := str(filter.get("campaign_id", ""))
	var player_id := str(filter.get("player_id", ""))
	var status := str(filter.get("status", ""))
	var member_ids: Array = []
	var any_member := {}
	if campaign_id == "-":
		for c in Campaigns.list_campaigns():
			for id: Variant in c.get("character_ids", []):
				any_member[id] = true
	elif not campaign_id.is_empty():
		member_ids = Campaigns.get_campaign(campaign_id).get("character_ids", [])
	var out: Array[Dictionary] = []
	for ch: Dictionary in chars:
		if not status.is_empty() and str(ch.get("status", "active")) != status:
			continue
		var pid := str(ch.get("player_id", ""))
		if player_id == "-":
			if not Campaigns.get_player(pid).is_empty():
				continue
		elif not player_id.is_empty() and pid != player_id:
			continue
		if campaign_id == "-":
			if any_member.has(ch["id"]):
				continue
		elif not campaign_id.is_empty() and not member_ids.has(ch["id"]):
			continue
		if not text.is_empty():
			var hay := "%s %s %s %s %s" % [ch.get("name", ""), ch.get("class_name", ""), ch.get("subclass", ""), ch.get("species", ""), player_name(ch)]
			var ok := true
			for word in text.split(" ", false):
				if not hay.to_lower().contains(word):
					ok = false
					break
			if not ok:
				continue
		out.append(ch)
	return out


## key: "name" | "class" (class, then level) | "level" | "player" | "status". Stable on name.
static func sort_characters(chars: Array[Dictionary], key: String = "name", ascending: bool = true) -> Array[Dictionary]:
	var out: Array[Dictionary] = chars.duplicate()
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var c := _compare(a, b, key)
		if c == 0 and key != "name":
			return _compare(a, b, "name") < 0
		return c < 0 if ascending else c > 0)
	return out


static func _compare(a: Dictionary, b: Dictionary, key: String) -> int:
	match key:
		"class":
			var c := str(a.get("class_name", "")).naturalnocasecmp_to(str(b.get("class_name", "")))
			return c if c != 0 else signi(Store.i(a.get("level", 1)) - Store.i(b.get("level", 1)))
		"level":
			return signi(Store.i(a.get("level", 1)) - Store.i(b.get("level", 1)))
		"player":
			var pa := player_name(a)
			var pb := player_name(b)
			if pa.is_empty() != pb.is_empty():
				return 1 if pa.is_empty() else -1      # unassigned last
			return pa.naturalnocasecmp_to(pb)
		"status":
			return signi(STATUSES.find(str(a.get("status", "active"))) - STATUSES.find(str(b.get("status", "active"))))
	return str(a.get("name", "")).naturalnocasecmp_to(str(b.get("name", "")))

# ================================================================ carried light

## Selectable light presets: built-in 5e light sources followed by Library "light" items.
## [{value: "builtin:<key>" | "lib:<item id>", name: String}]
static func light_presets() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for b: Dictionary in BUILTIN_LIGHTS:
		out.append({"value": "builtin:" + str(b["key"]), "name": "%s (%d / %d ft)" % [I18n.t(str(b["name"])), b["bright_ft"], b["dim_ft"]]})
	for item in Library.query({"kind": "light"}):
		if item.has("id"):
			out.append({"value": "lib:" + str(item["id"]), "name": str(item.get("name", I18n.t("Light")))})
	return out


## character.light for a preset value from `light_presets()` ({} if unknown).
## Shape: {bright, dim (cells), color, intensity, anim{type, speed, intensity}, preset_id, preset, name}
static func light_from_preset(value: String) -> Dictionary:
	if value.begins_with("builtin:"):
		var key := value.trim_prefix("builtin:")
		for b: Dictionary in BUILTIN_LIGHTS:
			if b["key"] == key:
				return {
					"bright": ft_to_cells(float(b["bright_ft"])), "dim": ft_to_cells(float(b["dim_ft"])),
					"color": b["color"], "intensity": 1.0,
					"anim": {"type": b["anim"], "speed": 1.0, "intensity": 0.5},
					"preset_id": "", "preset": key, "name": I18n.t(str(b["name"])),
				}
	elif value.begins_with("lib:"):
		var id := value.trim_prefix("lib:")
		var item: Dictionary = Library.get_item(id)
		if item.is_empty():
			return {}
		var doc: Dictionary = Library.load_doc(id)
		var l := normalize_light(doc)
		l["preset_id"] = id
		l["preset"] = ""
		l["name"] = str(item.get("name", I18n.t("Light")))
		return l
	return {}


## Fill a (possibly partial) light dictionary with sane defaults; keeps only the carried-light subset.
static func normalize_light(light: Dictionary) -> Dictionary:
	var def := Model.light()
	var anim: Variant = light.get("anim", {})
	var a: Dictionary = anim if anim is Dictionary else {}
	var bright := maxf(0.0, Store.f(light.get("bright", def["bright"])))
	return {
		"bright": bright, "dim": maxf(bright, Store.f(light.get("dim", def["dim"]))),
		"color": str(light.get("color", def["color"])), "intensity": Store.f(light.get("intensity", 1.0), 1.0),
		"anim": {"type": str(a.get("type", "none")), "speed": Store.f(a.get("speed", 1.0), 1.0), "intensity": Store.f(a.get("intensity", 0.5), 0.5)},
		"preset_id": str(light.get("preset_id", "")), "preset": str(light.get("preset", "")), "name": str(light.get("name", "")),
	}


## Which option a stored character.light corresponds to: "none" | "builtin:<key>" | "lib:<id>" | "custom".
static func light_value(light: Variant) -> String:
	if not (light is Dictionary) or (light as Dictionary).is_empty():
		return "none"
	var l: Dictionary = light
	var pid := str(l.get("preset_id", ""))
	if not pid.is_empty() and Library.has_item(pid):
		return "lib:" + pid
	var key := str(l.get("preset", ""))
	for b: Dictionary in BUILTIN_LIGHTS:
		if b["key"] == key:
			return "builtin:" + key
	return "custom"


## "Torch · bright 20 ft, dim 40 ft" / "No light"
static func light_summary(light: Variant) -> String:
	if not (light is Dictionary) or (light as Dictionary).is_empty():
		return I18n.t("No light")
	var l: Dictionary = light
	var txt := I18n.t("bright %s, dim %s") % [CampaignUnits.feet(CompUnits.current_campaign(), cells_to_ft(l.get("bright", 0))), CampaignUnits.feet(CompUnits.current_campaign(), cells_to_ft(l.get("dim", 0)))]
	var name := str(l.get("name", ""))
	# built-in presets are identified by their key: show their name in the active language
	for b: Dictionary in BUILTIN_LIGHTS:
		if b["key"] == str(l.get("preset", "")) and str(l.get("preset_id", "")).is_empty():
			name = I18n.t(str(b["name"]))
	return txt if name.is_empty() else "%s · %s" % [name, txt]

# ================================================================ small UI helpers

## (Re)fill an OptionButton with [label, value] pairs, compatible with UI.option_value()/option_select().
## gengap (wave 8): thin wrapper around UI.option_set_items (foundation request). As before, an unknown
## `selected` selects the first entry (not the previous value).
static func set_options(o: OptionButton, items: Array, selected: Variant = null) -> void:
	var values: Array = []
	for it: Array in items:
		values.append(it[1])
	UI.option_set_items(o, items, selected if values.has(selected) else (values[0] if not values.is_empty() else null))


## True if keyboard focus currently sits on `root` or one of its descendants.
static func has_focus_inside(root: Control) -> bool:
	if root == null or not root.is_inside_tree():
		return false
	var f := root.get_viewport().gui_get_focus_owner()
	return f != null and (f == root or root.is_ancestor_of(f))


## Give a CheckBox / CheckButton clearly visible, HiDPI-scaled marks (the stock theme icons are
## tiny dark 16 px bitmaps that vanish on the dark surfaces).
static func style_check(b: Button) -> void:
	var off := UI.icon("circle", 18, AppTheme.MUTED)
	var on := UI.icon("circle-check", 18, AppTheme.SUCCESS)
	for n in ["unchecked", "unchecked_disabled", "unchecked_mirrored", "unchecked_disabled_mirrored"]:
		b.add_theme_icon_override(n, off)
	for n in ["checked", "checked_disabled", "checked_mirrored", "checked_disabled_mirrored"]:
		b.add_theme_icon_override(n, on)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


## "2026-12-07" (de: "07.12.2026") from an ISO date / datetime string ("" if it is not one).
static func date_text(iso: String) -> String:
	var d := iso.substr(0, 10).split("-")
	if d.size() != 3 or d[0].length() != 4:
		return ""
	return I18n.t("{y}-{m}-{d}").format({"y": d[0], "m": d[1], "d": d[2]})


## Library id of the picture of a character or NPC: portrait, else token ("" = none).
static func picture_of(doc: Dictionary) -> String:
	var id := str(doc.get("portrait_asset", ""))
	return id if not id.is_empty() else str(doc.get("token_asset", ""))


## Outline for unselected chips: the stock "Chip" has the same fill as a card and reads as plain text there.
static func style_chip(chip: Button) -> void:
	chip.add_theme_stylebox_override("normal", AppTheme.pill(AppTheme.SURFACE3, 10, AppTheme.BORDER, 1, 12, 2))
	chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


## "2026-12-07, 21:15" (de: "07.12.2026, 21:15") from an ISO datetime ("" if it is not one).
static func datetime_text(iso: String) -> String:
	var d := date_text(iso)
	if d.is_empty() or iso.length() < 16:
		return d
	return "%s, %s" % [d, iso.substr(11, 5)]
