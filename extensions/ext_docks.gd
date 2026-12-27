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

const NAMES := ["dice.source"]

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
