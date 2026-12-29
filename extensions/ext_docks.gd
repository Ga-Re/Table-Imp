class_name ExtDocks
extends RefCounted
## The fixed places where an extension joins the app. A dock holds one object; the app calls only the methods named here.
## Without an extension every dock is empty and the app works as it always did.
##
##   "dice.source"   throws the dice of live rolls (DiceThrow). Methods:
##       place() -> "map" | "tray" | "off"                          where the user wants them
##       set_area(px: Vector2i, over_map: bool)                     size of the picture, before a throw
##       texture() -> Texture2D                                     the picture (premultiplied alpha)
##       throw_dice(dice: Array[{sides, tens}], keep: bool, done: Callable)
##                                                                  keep: the dice of this roll that lie stay there;
##                                                                  done(values: Array[int]) once, 0 = no result
##       mark(marks: Array[String])                                 per die of the whole roll, in the order thrown:
##                                                                  "" | "kept" | "dropped" | "crit" | "fumble" | "none"
##       clear()
##       optional: sides() -> Array[int] · limit(place) -> int      which dice and how many of them it can throw
##                 pause() -> float                                 seconds the result stays before the next roll of the queue
##                 place_own() -> "map" | "tray"                    the same for the rolls made in its panel
##                 stay() -> float                                  seconds the dice stay over the map, below 0 = until the next throw
##                 vanish() -> float                                the dice over the map go away; seconds it takes, 0 = just fade them
##                 panel(host: Dictionary) -> Control               fills the dice tray in place of the app's own buttons. The
##                     rolls of place "tray" then happen in it; set_area says so (over_map = false) and the panel knows its
##                     size itself. The control has  show_result(result)  and  take_formula(text),  optional history_below(on: bool): the
##                     history has room under the panel, its own way there is not needed; and take_focus(): the tray was opened with
##                     the keyboard. It puts the app's own formula field (host.field: LineEdit) where it wants it. host, else all Callables:
##                       roll(formula) · again(result) · dice(formula) -> Array[sides] or null (not a formula) ·
##                       actions(result) -> Array[[label, icon, Callable]] · note(result) -> String · history() ·
##                       settings() -> Array[[label, Control]] · set(key, value) · formula(text): into the app's own field ·
##                       about(formula) -> String: what it can bring · leave(): the dice over the map go now · close()
##
##   "room.light"    lights in the room that follow the game. Methods:
##       panel() -> Control                                         the side panel tab "Light" of Play (made anew each time)
##       quick() -> Control                                         the button in Play's top bar
##       moods() / effects() -> Array[[id, name, icon, colours: Array[Color]]]     what a scene and its triggers can choose
##       run(fx: Dictionary)                                        a trigger's effect: {mood: id | "@scene" | "", effect: id | ""}

const NAMES := ["dice.source", "room.light"]

static var _docked := {}                 # name -> object
static var _bus: Bus


class Bus extends RefCounted:
	signal changed(name: String)


static func bus() -> Bus:
	if _bus == null:
		_bus = Bus.new()
	return _bus


## The object in the dock, null = empty.
static func at(name: String) -> Object:
	var o: Variant = _docked.get(name)
	return o if is_instance_valid(o) else null


## false: unknown dock, or another extension is there already.
static func dock(name: String, o: Object) -> bool:
	if not NAMES.has(name) or o == null or (at(name) != null and at(name) != o):
		return false
	_docked[name] = o
	bus().changed.emit(name)
	return true


static func undock(name: String, o: Object) -> void:
	if _docked.get(name) == o:
		_docked.erase(name)
		bus().changed.emit(name)
