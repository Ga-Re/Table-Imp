class_name GfxSettings
extends RefCounted
## Every value of Settings → "Graphics & performance" in one place: what can be chosen, what is in force, which profile
## that is, and the one place that pushes a value into the running app (performance package 6, gfx/README.md).
##
## Two views are set separately: MAIN (the GM's map in the map editor, the scene editor and Play) and TV (the player
## display). APP holds what cannot differ between them (one engine loop, one shared map world).
##
## Storage. New values live in ONE settings entry, "graphics": {main: {id: value}, tv: {…}, app: {…}}. A missing entry
## is the value in force before this page existed (DEFS "start"), so an old settings file reads exactly as before and
## nothing is written until the user changes something. Values that already had a home keep it and are read and
## written through their owner only, so every place shows the same value:
##   tv.res       Play.tv_render_choice() / set_tv_render_choice()   ("play_render_scale", per display)
##   tv.economy   Play.weather.economy() / set_economy()             ("play_weather_economy")
##   main.anim    "off" = the Animation buttons of the three quick bars ("play_qb_anim", "editor_qb_anim",
##                "scene_qb_anim"); only the rate (full / half) is kept here
##
## Profiles are never stored. profile(view) is the first table of TABLES that equals the values in force, else
## "custom": a value changed here, in the display menu, in a quick bar or in the weather tab turns the profile to
## Custom by itself, and a saved choice that matches no profile reads Custom from the first start.
##
## Applying. Owners hand over what they create (adopt, adopt_window, follow_animations); apply() pushes the values in
## force into all of them. A value is pushed only when it differs from what this class pushed last, so a test or a
## driver that sets a switch by hand keeps it until the user changes that setting. Where each value acts:
##   main.res       MapView.set_inner_scale (MapInnerScale) of the editors' and Play's view, never the display's level view
##   main.anim      "off": the quick bars (above). "half": App.ambient_slow, the rate the app draws flicker and water at
##                  while nothing else moves; only while no player display is open or that one is at half rate too
##   main.shadows   MapView.max_shadow_lights of every adopted view        main.meter   a PerfOverlay on those views
##   tv.anim        PlayWindow.picture.ambient_ms (PlayPictureGate)        tv.moving    PlayWindow.moving (PlayMotionScale)
##   tv.players_first  MapView.players_shadows_first of Play's view        tv.meter     PlayWindow.set_meter
##   app.fps        App.frame_cap                                          app.drag_*   MapView / MapVision of adopted views
##
## Static and headless-safe. No autoload: listeners use bus().changed.

const KEY := "graphics"
const MAIN := "main"
const TV := "tv"
const APP := "app"
const CUSTOM := "custom"

## What an adopted map view is: the editors' view, Play's live view (also drawn for the players), the display's own
## level view (PlayTvLevel, only drawn for the players).
const ROLE_EDITOR := "editor"
const ROLE_PLAY := "play"
const ROLE_LEVEL := "level"

## [id, English label (translated at display)]; "custom" cannot be chosen, it is what the values read as.
const PROFILES: Array = [["auto", "Automatic##profile"], ["max", "Maximum quality"], ["balanced", "Balanced##profile"],
	["performance", "Performance##profile"], ["custom", "Custom##profile"]]

## The Animation switches of the quick bars: [settings key, English name of the view].
const ANIM_KEYS: Array = [["play_qb_anim", "Play"], ["editor_qb_anim", "Map editor"], ["scene_qb_anim", "Scene editor"]]
## The one of them the player display follows (it shows Play's map).
const PLAY_ANIM_KEY := "play_qb_anim"

## The values of each view, in the order of the page. start = the value in force before the page existed.
## choices: [English label, value]; without choices the value is a switch. profile: part of the view's profile.
const DEFS := {
	MAIN: [
		{"id": "res", "label": "Resolution##display", "start": 1.0, "profile": true,
			"choices": [["Automatic##resolution", 0.0], ["100 %", 1.0], ["75 %", 0.75], ["50 %", 0.5]]},
		{"id": "anim", "label": "Map animations", "start": "full", "profile": true,
			"choices": [["Full rate", "full"], ["Half rate", "half"], ["Off##animations", "off"]]},
		{"id": "moving", "label": "Coarser while moving", "start": 1.0, "profile": true,
			"choices": [["Off##moving", 1.0], ["A little (75 %)", 0.75], ["Clearly (50 %)", 0.5]]},
		{"id": "shadows", "label": "Shadow lights", "start": 16, "profile": true,
			"choices": [["16", 16], ["8", 8], ["4", 4]]},
		{"id": "meter", "label": "Performance display", "start": false},
	],
	TV: [
		{"id": "res", "label": "Resolution##display", "start": 0.0, "profile": true,
			"choices": [["Automatic##resolution", 0.0], ["100 %", 1.0], ["75 %", 0.75], ["50 %", 0.5]]},
		{"id": "anim", "label": "Map animations", "start": "full", "profile": true,
			"choices": [["Full rate", "full"], ["Half rate", "half"]]},
		{"id": "moving", "label": "Coarser while moving", "start": 1.0, "profile": true,
			"choices": [["Off##moving", 1.0], ["A little (75 %)", 0.75], ["Clearly (50 %)", 0.5]]},
		{"id": "players_first", "label": "Shadows: players first", "start": false, "profile": true},
		{"id": "economy", "label": "Weather: economy mode", "start": false, "profile": true},
		{"id": "meter", "label": "Performance display", "start": false},
	],
	APP: [
		{"id": "fps", "label": "Frame rate limit", "start": 0,
			"choices": [["As the screen", 0], ["60 pictures a second", 60], ["30 pictures a second", 30]]},
		{"id": "drag_sight", "label": "Sight preview while dragging", "start": true},
		{"id": "drag_single", "label": "A single figure", "start": "exact",
			"choices": [["Exact in every picture", "exact"], ["Smooth, a moment later", "smooth"]]},
	],
}

## The profiles as values. No profile lowers the resolution at rest below "Automatic" (the panel's own pixels): on a
## normal screen beside a Retina screen a fixed 75 % would be MORE pixels than Automatic. "max" is what the main view
## did before the page existed, "auto" what the player display did (performance package 1).
const TABLES := {
	MAIN: {
		"auto": {"res": 0.0, "anim": "full", "moving": 1.0, "shadows": 16},
		"max": {"res": 1.0, "anim": "full", "moving": 1.0, "shadows": 16},
		"balanced": {"res": 0.0, "anim": "full", "moving": 0.75, "shadows": 16},
		"performance": {"res": 0.0, "anim": "half", "moving": 0.5, "shadows": 8},
	},
	TV: {
		"auto": {"res": 0.0, "anim": "full", "moving": 1.0, "players_first": false, "economy": false},
		"max": {"res": 1.0, "anim": "full", "moving": 1.0, "players_first": false, "economy": false},
		"balanced": {"res": 0.0, "anim": "full", "moving": 0.75, "players_first": false, "economy": false},
		"performance": {"res": 0.0, "anim": "half", "moving": 0.5, "players_first": true, "economy": true},
	},
}

## Values that are not offered: "view.id". Such a value reads as its start value, has no row and is left out of the
## profiles (a profile that then equals an earlier one is not listed). For a value whose effect turns out not to be
## worth its row after measuring; nothing else has to change.
## main.moving ("Coarser while moving" for the GM's map): not built. On a cool machine it gains nothing (measured: the
## GM's map is at the screen's rate at 100 % already, and a 6880 x 2756 main window is no faster in a quarter of the
## pixels). On a machine that has run warm, fewer pixels of the GM's map did shorten the frames (main view at 75 % or
## 50 % with an open display: medians 18.7 to 29.5 ms against controls of 23.3 to 32.0 ms), so the row may be worth
## building later: it needs PlayMotionScale's rule on MapInnerScale, a piece of its own and the user's decision
## (docs/PLAN-performance.md, package 6).
const WITHHELD: Array[String] = ["main.moving"]

## Half rate of map animations: the least time between two pictures of decoration on the player display (every fourth
## frame at 60 Hz, every second one of the app's own 30), and the pictures a second the app draws decoration at.
const HALF_MS := 62
const HALF_FPS := 15
## Name of the performance display's node on an adopted map view.
const METER := "GfxMeter"

## MapVision.ahead_from for "A single figure": exact in the frame, or worked out in the background.
const AHEAD_EXACT := 2
const AHEAD_SMOOTH := 1

const _APPLIED := "gfx_applied"


class Bus extends RefCounted:
	## A value of the page changed, here or at its owner (display menu, quick bar, weather tab), or another display was
	## chosen. One signal for all of it: read again what you show.
	signal changed


static var _bus: Bus
static var _started := false
static var _quiet := 0                   # > 0: several writes belong together, `changed` is told once at the end
static var _dirty := false
static var _views: Array = []            # [WeakRef of a MapView, role]
static var _followers: Array = []        # [WeakRef of the owner, settings key, is_on: Callable, set_on: Callable]
static var _window: WeakRef              # the player window that was handed over last (null = none is open)
static var _cap := 0                     # what was pushed last into App.frame_cap …
static var _slow := 0                    # … and into App.ambient_slow
static var _hooked := false
## Tests: the share of the main window's pixels its panel really has (PlayRenderScale.panel_ratio), 0 = ask the screen.
static var panel_ratio_for_tests := 0.0


static func bus() -> Bus:
	if _bus == null:
		_bus = Bus.new()
	_ensure()
	return _bus


## At app start (app/main.gd; harmless when called again after a language change): listen and apply.
static func start() -> void:
	_ensure()
	apply()

# ---------------------------------------------------------------- what can be chosen

## The definition of a value ({} = unknown).
static func def(view: String, id: String) -> Dictionary:
	for d: Dictionary in DEFS.get(view, []):
		if d["id"] == id:
			return d
	return {}


## The ids of a view in the order of the page, without those that are not offered.
static func ids(view: String) -> Array[String]:
	var out: Array[String] = []
	for d: Dictionary in DEFS.get(view, []):
		if available(view, str(d["id"])):
			out.append(str(d["id"]))
	return out


static func available(view: String, id: String) -> bool:
	return not def(view, id).is_empty() and not WITHHELD.has("%s.%s" % [view, id])


## The row is shown now: a value that changes nothing at the moment has no row.
static func shown(view: String, id: String) -> bool:
	if not available(view, id):
		return false
	if view == APP and id == "drag_single":
		return bool(value(APP, "drag_sight"))
	if view == TV and id == "anim":
		# the display takes "animations on" from Play (PlayView.set_animations, PlayTvLevel): while they are off there
		# is nothing whose rate could change
		return bool(App.get_setting(PLAY_ANIM_KEY, true))
	return true


static func is_switch(view: String, id: String) -> bool:
	return not def(view, id).has("choices")


static func label(view: String, id: String) -> String:
	return I18n.t(str(def(view, id).get("label", id)))


## [translated label, value] of an option, only the choices that change something here.
static func choices(view: String, id: String) -> Array:
	var out: Array = []
	var now: Variant = value(view, id)
	for c: Array in def(view, id).get("choices", []):
		if view == APP and id == "fps" and int(c[1]) > 0 and int(c[1]) != int(now) and _screen_rate() > 0.0 and float(c[1]) >= _screen_rate() - 1.0:
			continue                     # a limit at the screen's own rate limits nothing
		out.append([I18n.t(str(c[0])), c[1]])
	return out


## The value as one of the option's choices (a factor from an edited settings file: the nearest one).
static func choice_of(view: String, id: String) -> Variant:
	return clean(view, id, value(view, id))


## One sentence under the row ("" = none).
static func hint(view: String, id: String) -> String:
	match "%s.%s" % [view, id]:
		"main.res":
			var res := I18n.t("Pixels your map is drawn in; “Automatic” means the pixels your screen really has. Panels, texts and menus always stay sharp; lines and names on the map get softer with fewer pixels.")
			if main_panel_ratio() >= 1.0:
				res += " " + I18n.t("On this screen “Automatic” is the same as 100 %.")
			return res
		"tv.res":
			return PlayTvMenu.resolution_hint()
		"main.anim":
			var off := anim_off()
			if not off.is_empty() and off.size() < ANIM_KEYS.size():
				return I18n.t("Switched off in: %s (“Animation” in the quick bar there).") % ", ".join(off)
			var anim := I18n.t("Flickering light, water and animated pictures. “Half rate” draws them 15 instead of 30 times a second while nothing else moves (a movement may then start up to 0.07 s late); videos and weather keep their rate. “Off” also stops them on the player display: both show the same map.")
			if anim_rate(MAIN) == "half" and anim_rate(TV) != "half":
				anim += " " + I18n.t("While a player display is open, half rate counts only when the display is at half rate too.")
			return anim
		"tv.anim":
			return I18n.t("How often the player display draws flickering light, water and animated pictures: “Half rate” is 15 instead of 30 times a second; videos and weather keep their rate. They are switched off together with the main view: both show the same map.")
		"main.moving", "tv.moving":
			return I18n.t("While the players' map moves it is drawn in fewer pixels; shortly after it stops it is sharp again. Helps where the display is drawn in very many pixels (100 % on a large display) and once the computer has run warm.")
		"main.shadows":
			return I18n.t("How many lights cast shadows at once; the nearest come first. Also counts for the player display: both show the same map.")
		"tv.players_first":
			return I18n.t("Where the players see more shadow lights than allowed, theirs come first. Their picture then stays calm while you pan; in your own part of the map shadows may be missing.")
		"tv.economy":
			return I18n.t("Draws the player display a little coarser and with fewer pictures a second while weather moves: for slower computers and large TVs")
		"main.meter":
			return I18n.t("Shows pictures per second and the time of one picture in the top left corner of your map. While nothing changes the app draws nothing: it then says “At rest”.")
		"tv.meter":
			return I18n.t("Shows the same numbers in the bottom left corner of the player display, for its window and for the players' map. Your players see them too.")
		"app.fps":
			return I18n.t("Counts for the whole app, also for the player display. Fewer pictures a second keep the computer cooler and quieter; movements look less smooth.")
		"app.drag_sight":
			return I18n.t("Sight and light follow a figure while you drag it. Off: they follow when you let it go.")
		"app.drag_single":
			return I18n.t("Exact: the sight of one dragged figure is right in every picture. Smooth: it is worked out in the background and follows a moment later; dragging stays smoother on large maps.")
	return ""

# ---------------------------------------------------------------- values

## The value in force, always one that may be stored: a missing, damaged or unknown entry is the start value.
## tv.res alone may lie between two choices (a factor from an edited settings file), see choice_of.
static func value(view: String, id: String) -> Variant:
	var d := def(view, id)
	if d.is_empty():
		return null
	if not available(view, id):
		return d["start"]
	if view == TV and id == "res":
		return Play.tv_render_choice()
	if view == TV and id == "economy":
		return Play.weather.economy()
	if view == MAIN and id == "anim":
		return "off" if anim_off().size() == ANIM_KEYS.size() else anim_rate(MAIN)
	return clean(view, id, _stored(view).get(id))


static func flag(view: String, id: String) -> bool:
	return bool(value(view, id))


static func number(view: String, id: String) -> float:
	return float(value(view, id))


static func text(view: String, id: String) -> String:
	return str(value(view, id))


## "full" | "half": how often map animations are drawn in this view while they run ("off" is not a rate).
static func anim_rate(view: String) -> String:
	return "half" if str(_stored(view).get("anim", "")) == "half" and available(view, "anim") else "full"


## Translated names of the views whose quick bar has animations switched off.
static func anim_off() -> PackedStringArray:
	var out := PackedStringArray()
	for k: Array in ANIM_KEYS:
		if not bool(App.get_setting(str(k[0]), true)):
			out.append(I18n.t(str(k[1])))
	return out


## Set one value. Nothing happens (no write, no signal) when it is in force already.
static func set_value(view: String, id: String, v: Variant) -> void:
	if not available(view, id):
		return
	_ensure()
	_quiet += 1
	_write(view, {id: clean(view, id, v)})
	_quiet -= 1
	_flush()


## A value as it may be stored: one of the choices (numbers: the nearest), a switch as bool, else the start value.
static func clean(view: String, id: String, raw: Variant) -> Variant:
	var d := def(view, id)
	if d.is_empty():
		return null
	var start: Variant = d["start"]
	if not d.has("choices"):
		return raw if raw is bool else start
	var list: Array = d["choices"]
	if raw is String:
		for c: Array in list:
			if c[1] is String and c[1] == raw:
				return c[1]
		return start
	if not (raw is float or raw is int) or start is String or is_nan(float(raw)):
		return start
	var best: Variant = start
	var gap := INF
	for c: Array in list:
		var g := absf(float(c[1]) - float(raw))
		if g < gap:
			gap = g
			best = c[1]
	return best

# ---------------------------------------------------------------- profiles

## "auto" | "max" | "balanced" | "performance" | "custom" ("" for a view without profiles).
static func profile(view: String) -> String:
	if not TABLES.has(view):
		return ""
	# a quick bar with animations off, in one view or in all, is in no profile
	if view == MAIN and available(MAIN, "anim") and not anim_off().is_empty():
		return CUSTOM
	for p: Array in profiles(view):
		if p[1] != CUSTOM and _matches(view, table(view, str(p[1]))):
			return str(p[1])
	return CUSTOM


## Choose a profile: every value of it is set, with one write of "graphics" and one `changed`. "custom" does nothing.
static func set_profile(view: String, p: String) -> void:
	var t := table(view, p)
	if t.is_empty() or profile(view) == p:
		return
	_ensure()
	_quiet += 1
	_write(view, t)
	_quiet -= 1
	_flush()


## The values of a profile that are offered here ({} = no such profile).
static func table(view: String, p: String) -> Dictionary:
	var out := {}
	var t: Dictionary = (TABLES.get(view, {}) as Dictionary).get(p, {})
	for id: String in t:
		if available(view, id):
			out[id] = t[id]
	return out


## [translated label, id] of the profiles of a view, "custom" last. A profile that equals an earlier one (because a
## value is not offered) is left out, so a chosen profile never reads as another one.
static func profiles(view: String) -> Array:
	var out: Array = []
	var seen: Array = []
	for p: Array in PROFILES:
		var id := str(p[0])
		if id != CUSTOM:
			var t := table(view, id)
			if t.is_empty() or seen.has(t):
				continue
			seen.append(t)
		out.append([I18n.t(str(p[1])), id])
	return out


## One sentence about a profile.
static func profile_hint(view: String, p: String) -> String:
	match p:
		"auto":
			return I18n.t("Full quality, but never more pixels than the screen really has.")
		"max":
			if view == TV:               # shadows and "animations off" belong to the main view: not promised here
				return I18n.t("Everything at its best: every pixel of the display, animations at full rate, never coarser.")
			return I18n.t("Everything at its best: every pixel of the window, all animations and shadows.")
		"balanced":
			return I18n.t("Full quality at rest; a little coarser only while the map moves.")
		"performance":
			if view == TV:
				return I18n.t("For large displays and slower computers: coarser while moving, animations at half rate, the players' shadows first, weather in economy mode.")
			return I18n.t("For large maps and slower computers: animations at half rate, fewer shadows.")
	return I18n.t("Your own mix of the values below.")

# ---------------------------------------------------------------- applying

## A map view that is "the GM's map" (or the display's own level view): it gets the values now and with every change.
## Other map views (previews, dialogs, the asset editor) are not handed over and keep the code's own values.
static func adopt(view: MapView, role: String = ROLE_EDITOR) -> void:
	_ensure()
	_prune()
	for e: Array in _views:
		if (e[0] as WeakRef).get_ref() == view:
			e[1] = role
			_apply_view(view, role)
			return
	_views.append([weakref(view), role])
	_apply_view(view, role)


## The player window, before it is shown (Play._open_window): it gets the display's values from its first picture on.
static func adopt_window(w: PlayWindow) -> void:
	_ensure()
	_window = weakref(w)
	var gone := _on_window_gone.bind(w.get_instance_id())
	if not w.tree_exited.is_connected(gone):
		w.tree_exited.connect(gone)
	_apply_window(w)
	_apply_app()                         # an open display decides about the app's half rate


## The owner of a quick bar's Animation button: when its settings key is changed from the page, set_on(on) is called
## unless is_on() says it is so already. set_on is the owner's own switch (it moves the button and may write the key).
## Both must be plain methods of the owner. A lambda (or a bound Callable) kept in a static list outlives the script
## that made it, and the process then aborts at its very end ("recursive_mutex lock failed", exit code 134): measured,
## it happened at every quit once Play or an editor had been built. So such a Callable is refused, and the entry goes
## as soon as its owner leaves the tree (views leave it only to be freed), so the list is empty when the app ends.
static func follow_animations(owner: Node, key: String, is_on: Callable, set_on: Callable) -> void:
	if is_on.is_custom() or set_on.is_custom():
		push_error("GfxSettings.follow_animations: pass plain methods, not lambdas (%s)" % key)
		return
	_ensure()
	_prune()
	var id := owner.get_instance_id()
	_unfollow(id)                        # built again: the newer entry counts
	_followers.append([weakref(owner), key, is_on, set_on])
	var gone := _unfollow.bind(id)
	if not owner.tree_exiting.is_connected(gone):
		owner.tree_exiting.connect(gone)


static func _unfollow(id: int) -> void:
	_followers = _followers.filter(func(f: Array) -> bool:
		var o: Variant = (f[0] as WeakRef).get_ref()
		return o != null and (o as Object).get_instance_id() != id)


## Push the values in force into everything that was handed over. Called by itself whenever "graphics" is written.
static func apply() -> void:
	_prune()
	for e: Array in _views:
		_apply_view((e[0] as WeakRef).get_ref() as MapView, str(e[1]))
	if Play.window != null and is_instance_valid(Play.window):
		_apply_window(Play.window)
	_apply_app()


## The adopted map views with this role that are alive (tests, and the code that applies further values).
static func views_of(role: String) -> Array[MapView]:
	_prune()
	var out: Array[MapView] = []
	for e: Array in _views:
		if e[1] == role:
			out.append((e[0] as WeakRef).get_ref() as MapView)
	return out


static func _apply_view(v: MapView, role: String) -> void:
	var now := {"shadows": int(value(MAIN, "shadows"))}
	if role != ROLE_LEVEL:               # nobody drags on the display's own level view
		now["drag_sight"] = flag(APP, "drag_sight")
		now["drag_single"] = text(APP, "drag_single")
	if role == ROLE_PLAY:
		now["players_first"] = flag(TV, "players_first")
	if role != ROLE_LEVEL:               # the GM's own picture: the display's level view is drawn for the players alone
		now["res"] = _main_res(v)
		now["meter"] = flag(MAIN, "meter")
	var was: Dictionary = v.get_meta(_APPLIED, {})
	for k: String in now:
		if was.has(k) and was[k] == now[k]:
			continue
		match k:
			"shadows":
				if v.max_shadow_lights != int(now[k]):
					v.max_shadow_lights = int(now[k])
					v.refresh_culling()
			"drag_sight":
				v.live_drag_vision = bool(now[k])
			"drag_single":
				v.vision.ahead_from = AHEAD_EXACT if now[k] == "exact" else AHEAD_SMOOTH
			"players_first":
				if v.players_shadows_first != bool(now[k]):
					v.players_shadows_first = bool(now[k])
			"res":
				v.set_inner_scale(float(now[k][0]), bool(now[k][1]))
			"meter":
				_meter(v, bool(now[k]))
	v.set_meta(_APPLIED, now)


## [factor, pixel-exact] of the main view's resolution for this view: "Automatic" is the share of the window's pixels
## the panel under it really has (1 on most screens: nothing changes there).
static func _main_res(v: MapView) -> Array:
	var choice := number(MAIN, "res")
	var ratio := main_panel_ratio(v)
	return [PlayRenderScale.resolve(choice, ratio), choice == PlayRenderScale.AUTO and ratio < 1.0]


## Share of the window's pixels the panel really has, for the window this view (or the main window) stands on.
static func main_panel_ratio(v: MapView = null) -> float:
	if panel_ratio_for_tests > 0.0:
		return panel_ratio_for_tests
	if App.is_headless():
		return 1.0
	var w := v.get_window() if v != null and v.is_inside_tree() else null
	return PlayRenderScale.panel_ratio(w.current_screen if w != null else DisplayServer.window_get_current_screen())


## The performance display of a map view: a child that lies above the map picture, takes no click and never processes.
static func _meter(v: MapView, on: bool) -> void:
	var m := v.get_node_or_null(METER) as PerfOverlay
	if on == (m != null):
		return
	if not on:
		v.remove_child(m)
		m.queue_free()
		return
	m = PerfOverlay.new()
	m.name = METER
	m.font_px = UI.s(12)
	m.margin = UI.s(10)
	m.pixels = v.render_size
	v.add_child(m)
	m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


## The player window's own values. Its resolution goes Play._apply_render_scale, the weather economy PlayWeather. A new
## window is at the start values by itself, so only what differs from them (or from the last push) is written.
static func _apply_window(w: PlayWindow) -> void:
	var now := {"anim": anim_rate(TV), "moving": number(TV, "moving"), "meter": flag(TV, "meter")}
	var was: Dictionary = w.get_meta(_APPLIED, {"anim": "full", "moving": 1.0, "meter": false})
	for k: String in now:
		if was.has(k) and _same(was[k], now[k]):
			continue
		match k:
			"anim":
				w.picture.ambient_ms = HALF_MS if now[k] == "half" else PlayPictureGate.AMBIENT_MS
			"moving":
				w.moving.share = float(now[k])
			"meter":
				w.set_meter(bool(now[k]))
	w.set_meta(_APPLIED, now)


## What counts once for the app: the frame rate limit, and the half rate of decoration. The app has ONE rate, so it
## idles at half only when no open player display wants the full one.
static func _apply_app() -> void:
	var cap := int(value(APP, "fps"))
	if cap != _cap:
		_cap = cap
		App.frame_cap = cap
	var slow := HALF_FPS if anim_rate(MAIN) == "half" and (not display_open() or anim_rate(TV) == "half") else 0
	if slow != _slow:
		_slow = slow
		App.ambient_slow = slow


## Is a player window open (handed over and not closed since)?
static func display_open() -> bool:
	var w: Variant = _window.get_ref() if _window != null else null
	return w != null and is_instance_valid(w) and not (w as Node).is_queued_for_deletion()


static func _on_window_gone(id: int) -> void:
	var w: Variant = _window.get_ref() if _window != null else null
	if w == null or not is_instance_valid(w) or (w as Object).get_instance_id() == id:
		_window = null
		_apply_app()


## The main window came onto another screen or got another size: "Automatic" may mean another factor now.
static func _on_main_window() -> void:
	_prune()
	for e: Array in _views:
		_apply_view((e[0] as WeakRef).get_ref() as MapView, str(e[1]))

# ---------------------------------------------------------------- inside

static func _ensure() -> void:
	if _started:
		return
	_started = true
	App.setting_changed.connect(_on_setting)
	_hook_main()


## Listen to the main window once it exists (tests may start without one).
static func _hook_main() -> void:
	if _hooked or App.is_headless() or not App.is_inside_tree():
		return
	_hooked = true
	var root := App.get_tree().root
	root.dpi_changed.connect(_on_main_window)
	root.size_changed.connect(_on_main_window)


## Any place wrote a setting: a write of "graphics" is applied, an Animation key reaches the open views, and every key
## a row of the page reads is told on.
static func _on_setting(key: String) -> void:
	if key == KEY:
		apply()
	elif ANIM_KEYS.any(func(k: Array) -> bool: return k[0] == key):
		_follow(key)
	elif key != PlayRenderScale.SETTINGS_KEY and key != PlayWeather.SET_ECONOMY and key != "play_screen":
		return
	_dirty = true
	_flush()


static func _flush() -> void:
	if _quiet > 0 or not _dirty:
		return
	_dirty = false
	if _bus != null:
		_bus.changed.emit()


static func _follow(key: String) -> void:
	var on := bool(App.get_setting(key, true))
	for f: Array in _followers.duplicate():
		var owner: Variant = (f[0] as WeakRef).get_ref()
		if owner == null or f[1] != key or not (f[2] as Callable).is_valid() or not (f[3] as Callable).is_valid():
			continue
		if bool((f[2] as Callable).call()) != on:
			(f[3] as Callable).call(on)


static func _prune() -> void:
	_views = _views.filter(func(e: Array) -> bool: return (e[0] as WeakRef).get_ref() != null)
	_followers = _followers.filter(func(f: Array) -> bool: return (f[0] as WeakRef).get_ref() != null)


## The stored values of a view, as they are in the file ({} when missing or damaged).
static func _stored(view: String) -> Dictionary:
	var all: Variant = App.get_setting(KEY, {})
	var d: Variant = (all as Dictionary).get(view, {}) if all is Dictionary else {}
	return d if d is Dictionary else {}


## Write values of one view: its own ones with one write of "graphics", the others through their owners, each only
## when it differs.
static func _write(view: String, values: Dictionary) -> void:
	var own := _stored(view).duplicate(true)
	var changed := false
	for id: String in values:
		var v: Variant = values[id]
		if view == TV and id == "res":
			if not is_equal_approx(Play.tv_render_choice(), float(v)):
				Play.set_tv_render_choice(float(v))
		elif view == TV and id == "economy":
			if Play.weather.economy() != bool(v):
				Play.weather.set_economy(bool(v))
				Play.tv_changed.emit()       # the weather tab and the display menu fill again
		else:
			var keep: Variant = v
			if view == MAIN and id == "anim":
				if str(v) == "off":
					keep = anim_rate(MAIN)   # the rate stays for the day they are switched on again
				for k: Array in ANIM_KEYS:
					if bool(App.get_setting(str(k[0]), true)) != (str(v) != "off"):
						App.set_setting(str(k[0]), str(v) != "off")
			if not _same(clean(view, id, own.get(id)), keep):      # a missing entry is the start value
				own[id] = keep
				changed = true
	if changed:
		var all: Variant = App.get_setting(KEY, {})
		var next: Dictionary = (all as Dictionary).duplicate(true) if all is Dictionary else {}
		next[view] = own
		App.set_setting(KEY, next)


static func _matches(view: String, t: Dictionary) -> bool:
	for id: String in t:
		if not _same(value(view, id), t[id]):
			return false
	return true


static func _same(a: Variant, b: Variant) -> bool:
	if (a is float or a is int) and (b is float or b is int):
		return is_equal_approx(float(a), float(b))
	return typeof(a) == typeof(b) and a == b


## Pictures per second of the screen the main window stands on (0 = unknown).
static func _screen_rate() -> float:
	if App.is_headless():
		return 0.0
	return maxf(0.0, DisplayServer.screen_get_refresh_rate(DisplayServer.window_get_current_screen()))
