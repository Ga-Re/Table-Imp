class_name DiceThrow
extends RefCounted
## Live rolls: the dice are really thrown by an extension (dock "dice.source", see ExtDocks) and the engine works with what
## lies on top. Without an extension nothing here is used.
##
## Only callers that can wait ask for it: DiceTray.roll(formula, {"live": true}) returns {ok: true, pending: true} at once and
## records the result when the dice lie still ("then": Callable(result) gets it, too). All other rolls, and every roll the
## dice cannot do (d3, dF, many dice, a seed), are rolled by the app at once.
##
## One roll at a time; more wait in a queue. Dice without a result (they do not come to rest, the extension is switched off) are
## rolled by the app: result.app_dice says how many. Result: thrown = true.

## Without a word of the extension about it (sides(), limit()).
const SIDES := [4, 6, 8, 10, 12, 20, 100]
const MAX_DICE := 15
const MAX_QUEUE := 6
## Seconds until the app stops waiting for the dice.
const WAIT := 9.0
## Seconds the marked dice stay before the next roll of the queue.
const PAUSE := 1.3

static var _bus: Bus
static var _queue: Array[Dictionary] = []
static var _job: Dictionary = {}         # {formula, opts, finish, faces, thrown: [[key, n]], app, public, place, id}
static var _seq := 0
static var _shown: Dictionary = {}       # result whose dice lie on the table


class Bus extends RefCounted:
	signal started(job: Dictionary)      # the picture runs from now on
	signal finished(job: Dictionary, result: Dictionary)
	signal leaving(seconds: float)       # the dice over the map go away now, 0 = they only fade (DiceStage)


static func bus() -> Bus:
	if _bus == null:
		_bus = Bus.new()
		ExtDocks.bus().changed.connect(_on_dock)
	return _bus


static func source() -> Object:
	return ExtDocks.at("dice.source")


## Where the dice are thrown: "map", "tray" or "off" (no extension, or switched off in its settings).
static func place() -> String:
	var s := source()
	return str(s.call("place")) if s != null else "off"


## A roll from the dice panel has a place of its own: the panel, or (chosen so) the map. More dice than the map takes roll in the panel.
static func place_of(opts: Dictionary, count: int = 0) -> String:
	var s := source()
	var to := place()
	if bool(opts.get("in_panel", false)) and has_panel():
		to = "map" if s.has_method("place_own") and str(s.call("place_own")) == "map" else "tray"
	return "tray" if to == "map" and has_panel() and count > limit("map") else to


## The extension brings a dice panel of its own (ExtDocks "dice.source": panel()).
static func has_panel() -> bool:
	var s := source()
	return s != null and s.has_method("panel")


static func limit(where: String) -> int:
	var s := source()
	return int(s.call("limit", where)) if s != null and s.has_method("limit") else MAX_DICE


static func is_busy() -> bool:
	return not _job.is_empty()


## The dice of this result still lie there (the player display then shows them, not drawn ones).
static func on_table(res: Dictionary) -> bool:
	return not _shown.is_empty() and is_same(_shown, res)


static func takes(formula: String, opts: Dictionary) -> bool:
	if place_of(opts) == "off" or opts.has("seed") or opts.has("rng") or _queue.size() >= MAX_QUEUE:
		return false
	var n := _count(formula, opts)
	return n >= 0 and n <= limit(place_of(opts, n))


## How many dice are thrown first, -1 = the extension cannot throw them.
static func _count(formula: String, opts: Dictionary) -> int:
	var probe := DiceEngine.roll(formula, opts.merged({"faces": {}}, true))
	if not probe.has("need"):
		return -1
	var n := 0
	var can: Array = source().call("sides") if source().has_method("sides") else SIDES
	for d: Dictionary in probe["need"]:
		if not can.has(int(d["sides"])):
			return -1
		n += 2 if int(d["sides"]) == 100 else 1
	return n


## The sides of all dice a formula throws first, null = not a formula.
static func dice_of(formula: String) -> Variant:
	var probe := DiceEngine.roll(formula, {"faces": {}})
	if probe.has("need"):
		return (probe["need"] as Array).map(func(d: Dictionary) -> int: return int(d["sides"]))
	return [] if bool(probe.get("ok", false)) else null


## finish: Callable(result), called once.
static func start(formula: String, opts: Dictionary, finish: Callable) -> Dictionary:
	bus()
	_seq += 1
	_queue.append({"formula": formula, "opts": opts, "finish": finish, "faces": {"base": {}, "extra": {}}, "thrown": [], "app": 0,
		"public": str(opts.get("visibility", "gm")) == "public", "id": _seq, "part": 0})
	if _job.has("done") and bool(opts.get("in_panel", false)):
		_job = {}                            # who clicks again has seen enough of the last roll
	_next()
	return {"ok": true, "pending": true, "error": "", "formula": formula, "total": 0}


static func _next() -> void:
	if not _job.is_empty() or _queue.is_empty():
		return
	_job = _queue.pop_front()
	_shown = {}
	_job["place"] = place_of(_job["opts"], _count(str(_job["formula"]), _job["opts"])) if source() != null else "off"
	App.set_continuous("dice_throw", true)
	bus().started.emit(_job)                 # the stage sets the size of the picture
	_step()


static func _step() -> void:
	var job := _job
	var res := DiceEngine.roll(str(job["formula"]), (job["opts"] as Dictionary).merged({"faces": job["faces"]}, true))
	if not res.has("need"):
		_end(res)
		return
	var need: Array = res["need"]
	var s := source()
	var dice: Array = []
	for n: Dictionary in need:
		if int(n["sides"]) == 100:
			dice.append({"sides": 10, "tens": true})
		dice.append({"sides": 10 if int(n["sides"]) == 100 else int(n["sides"]), "tens": false})
	job["part"] = int(job["part"]) + 1
	var again := (job["thrown"] as Array).size() > 0
	if s == null or str(job["place"]) == "off" or (job["thrown"] as Array).size() + dice.size() > limit(str(job["place"])) * 2:
		_landed(int(job["id"]), int(job["part"]), need, [])
		return
	var once := _landed.bind(int(job["id"]), int(job["part"]), need)
	(Engine.get_main_loop() as SceneTree).create_timer(WAIT).timeout.connect(func() -> void: _landed(int(job["id"]), int(job["part"]), need, []))
	s.call("throw_dice", dice, again, func(values: Array) -> void: _landed_from(once, values))


static func _landed_from(once: Callable, values: Array) -> void:
	var a := once.get_bound_arguments()
	_landed(a[0], a[1], a[2], values)


## values: per thrown die its number (0 or missing = none).
static func _landed(id: int, part: int, need: Array, values: Array) -> void:
	if _job.is_empty() or int(_job["id"]) != id or int(_job["part"]) != part:
		return                                # too late: the app went on without it
	var at := 0
	for n: Dictionary in need:
		var sides := int(n["sides"])
		var v := 0
		var ok := true
		var count := 2 if sides == 100 else 1
		var got: Array = []
		for i in count:
			var x := int(values[at]) if at < values.size() else 0
			at += 1
			got.append(x)
			ok = ok and x >= 1 and x <= (10 if sides == 100 else sides)
		if ok:
			v = got[0] if count == 1 else (got[0] % 10) * 10 + got[1] % 10
			if v == 0:
				v = 100                       # 00 and 0
		else:
			v = randi_range(1, sides)
			_job["app"] = int(_job["app"]) + 1
		var q: Array = (_job["faces"][n["kind"]] as Dictionary).get_or_add(sides, [])
		if not values.is_empty():
			for i in count:
				(_job["thrown"] as Array).append(["%s:%d" % [n["kind"], sides], q.size(), ok])
		q.append(v)
	_step()


static func _end(res: Dictionary) -> void:
	var job := _job
	job["done"] = true
	job["part"] = 0                          # done: the waiting time may still run out while the dice lie there
	res["thrown"] = true
	if str(job["place"]) == "tray":
		res["in_room"] = true
	if int(job["app"]) > 0:
		res["app_dice"] = int(job["app"])
	var marks := marks_of(res, job["thrown"])
	for t: Dictionary in res.get("terms", []):
		for d: Dictionary in t.get("dice", []):
			d.erase("faces")
	var s := source()
	if s != null and not marks.is_empty():
		s.call("mark", marks)
		_shown = res
	(job["finish"] as Callable).call(res)
	bus().finished.emit(job, res)
	await (Engine.get_main_loop() as SceneTree).create_timer(float(s.call("pause")) if s != null and s.has_method("pause") else PAUSE).timeout
	if _job.is_empty() or int(_job["id"]) != int(job["id"]):
		return
	_job = {}
	App.set_continuous("dice_throw", not _queue.is_empty())
	_next()


## What each thrown die was in the result: "kept" / "dropped" where a rule chooses (advantage, 4d6kh3, reroll), "crit" /
## "fumble" (20 / 1 on a d20, or the ranges of the formula), "none" = lay badly, "" = just counts.
static func marks_of(res: Dictionary, thrown: Array) -> Array:
	var by_face := {}
	for t: Dictionary in res.get("terms", []):
		for d: Dictionary in t.get("dice", []):
			for f: Array in d.get("faces", []):
				by_face["%s:%d" % f] = mark_of(t, d)
	return thrown.map(func(x: Array) -> String: return str(by_face.get("%s:%d" % [x[0], x[1]], "")) if bool(x[2]) else "none")


static func mark_of(t: Dictionary, d: Dictionary) -> String:
	if not bool(d.get("kept", true)):
		return "dropped"
	if bool(d.get("crit", false)):
		return "crit"
	if bool(d.get("fumble", false)):
		return "fumble"
	return "kept" if not str(t.get("keep", "")).is_empty() else ""


## The dice were cleared away (DiceStage).
static func cleared() -> void:
	_shown = {}


## The app closes: a roll that is still open would be freed after the script language is gone, and the app would crash.
static func quit() -> void:
	_queue.clear()
	_job = {}
	_shown = {}


## The extension was switched off in the middle of a throw: the app finishes it.
static func _on_dock(name: String) -> void:
	if name != "dice.source" or source() != null:
		return
	_shown = {}
	if not _job.is_empty() and int(_job["part"]) > 0:
		_job["place"] = "off"
		var need: Variant = DiceEngine.roll(str(_job["formula"]), (_job["opts"] as Dictionary).merged({"faces": _job["faces"]}, true)).get("need")
		if need is Array:
			_landed(int(_job["id"]), int(_job["part"]), need, [])
