class_name PlayEnemiesPanel
extends VBoxContainer
## The bestiary while playing, a movable panel: the same list as in the scene editor (EnemyFinder), the saved groups, and
## below them the card that says what is placed (EnemyPickCard). Dragging puts the figures where the pointer is; the
## button puts them around the middle of the GM's view – hidden or not, into the running fight or only on the map.
## Without a map they join the fight only.

const WIDTH := 330.0
const TABS := [["bestiary", "Bestiary", "swords"], ["groups", "Groups##enemies", "users"]]

var pick := EnemyPick.new()
var finder: EnemyFinder
var join := true                         # into the running fight too
var _tabs: AppTabs
var _page: VBoxContainer
var _card: EnemyPickCard


## What the card asks while playing.
class PlayHost extends EnemyPickCard.Host:
	var p: PlayEnemiesPanel

	func _init(panel: PlayEnemiesPanel) -> void:
		p = panel

	func groups() -> Array:
		return [[I18n.t("Into the fight too"), true], [I18n.t("Only onto the map"), false]] if PlayEnemiesPanel.fight_runs() and Play.has_map() else []

	func for_groups() -> bool:
		return true

	func target() -> Variant:
		return p.join

	func set_target(v: Variant) -> void:
		p.join = bool(v)

	func target_tip() -> String:
		return I18n.t("A fight is running: do they join the turn order?")

	func challenge() -> Dictionary:
		return p.challenge()

	func button_text(text: String) -> String:
		return text if Play.has_map() else I18n.t("Into the fight")

	func place() -> void:
		p.place()


func _init() -> void:
	name = "EnemiesPanel"
	add_theme_constant_override("separation", UI.s(8))
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	pick.hidden = true


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and _tabs == null and is_visible_in_tree():
		_build()


static func fight_runs() -> bool:
	return Play.is_running() and not Play.initiative.is_empty()


func _build() -> void:
	_tabs = AppTabs.new()
	_tabs.name = "EnemyTabs"
	for t: Array in TABS:
		_tabs.add_tab(str(t[0]), I18n.t(str(t[1])), str(t[2]))
	_tabs.select("bestiary")
	_tabs.tab_selected.connect(show_tab)
	_page = UI.vbox([], 0)
	_page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_card = EnemyPickCard.new().setup(pick, PlayHost.new(self))
	add_child(_tabs)
	add_child(_page)
	add_child(_card)
	pick.changed.connect(_mark)
	Play.initiative.changed.connect(_later)
	Play.state_changed.connect(_later)
	show_tab("bestiary")


## The fight began, grew or ended: the card says so.
func _later() -> void:
	if is_visible_in_tree():
		_card.refresh()


func show_tab(key: String) -> void:
	_tabs.select(key)
	UI.clear(_page)
	finder = null
	if key == "groups":
		var g := EnemyGroups.new().setup(_campaign(), pick.saved_id if pick.collecting else "")
		g.picked.connect(func(id: String) -> void: pick.load_group(id))
		_page.add_child(g)
		return
	var levels := EncounterMath.party_levels(_campaign())
	var sum := 0.0
	for l: Variant in levels:
		sum += float(l)
	finder = EnemyFinder.new()
	finder.drag_of = func(r: String, from: Control) -> Variant:
		var data: Variant = pick.drag_data(r)
		if data != null:
			DragCard.put(from, str((data as Dictionary)["name"]), "skull", pick.count)
		return data
	finder.setup({"place": "play", "add": true, "recent": true, "party_cr": maxf(1.0, roundf(sum / levels.size())) if not levels.is_empty() else -1.0})
	finder.picked.connect(func(r: String) -> void: pick.choose(r))
	finder.accepted.connect(func(r: String) -> void:
		pick.choose(r)
		place())
	finder.added.connect(func(r: String) -> void: pick.add(r))
	_page.add_child(finder)
	_mark()


func _mark() -> void:
	if finder != null and is_instance_valid(finder):
		finder.mark(pick.ref if not pick.collecting else "", pick.counts())


static func _campaign() -> String:
	return str(Play.active_campaign().get("id", "")) if Play.is_running() else ""


## Who is in the fight already → with them.
func challenge() -> Dictionary:
	if not Play.is_running():
		return {}
	var there: Array = []
	if fight_runs() and join:
		var n := {}
		for c: Dictionary in Play.initiative.combatants:
			var r := CombatStart.creature_ref(c)
			if str(c.get("kind", "")) == "monster" and not r.is_empty():
				n[r] = int(n.get(r, 0)) + 1
		for r: String in n:
			there.append(EnemyDB.encounter_entry(r, int(n[r])))
	var before := SceneFigures.challenge(there, _campaign()) if not there.is_empty() else {}
	return {"before": str(before.get("label_text", "")) if bool(before.get("rateable", false)) else "", "after": SceneFigures.challenge(there + pick.entries(), _campaign())}


## Around the middle of the GM's view, or straight into the fight without a map.
func place() -> void:
	var list := pick.members()
	if list.is_empty() or not Play.is_running():
		return
	if not Play.has_map():
		for e: Dictionary in pick.entries():
			Play.spawn_entry(e, false, true)
		return
	var figures := EnemyPick.figures(list)
	if not spots(figures, Play.get_view().get_center()):
		App.toast(I18n.t("No room here"), "info")
		return
	EnemyPick.spawn(figures, pick.hidden, join and fight_runs(), pick.hp_roll)


## Gives every figure its place ("pos") around p; false = no room.
static func spots(figures: Array, p: Vector2) -> bool:
	var v := Play.get_view()
	var taken: Array = Play.tokens().map(func(t: Dictionary) -> Array: return [Store.v2(t.get("pos")), Store.f(t.get("size", 1.0), 1.0)])
	var at := FigureSpots.around(p, figures.map(func(f: Dictionary) -> float: return float(f["cells"])), v.get_grid(), taken, v.get_map_rect())
	for i in at.size():
		figures[i]["pos"] = at[i]
	return not at.is_empty()
