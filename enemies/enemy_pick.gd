class_name EnemyPick
extends RefCounted
## What the enemies list is about to put on a map: one type in some number, or a mixed group collected with the "+" of the
## entries. EnemyPickCard shows it, the scene editor's tool and the panel in Play place it.
##
##   choose(ref) · add(ref) · set_count(ref, n) · load_group(id) · save_group() · clear()
##   members() -> [{ref, count}]        what "Place" puts down
##   EnemyPick.figures(members) -> [{ref, name, cells, face}]     one by one, for the preview (FigureGhosts)

signal changed

const MOST := 30                          # of one type

var ref := ""                            # the chosen type …
var count := 1                           # … and how many of it. Stays when another type is chosen
var mix: Array[Dictionary] = []          # [{ref, count}]: collected, from the second type on or from a saved group
var collecting := false                  # the group is what is placed, not the single type
var title := ""                          # name of the group
var saved_id := ""                       # the saved group it was loaded from
var base_name := ""
var hidden := false
var hp_roll := false

static var _looks := {}


func members() -> Array[Dictionary]:
	if collecting:
		return mix
	var one: Array[Dictionary] = []
	if not ref.is_empty():
		one.append({"ref": ref, "count": count})
	return one


func total() -> int:
	var n := 0
	for m in members():
		n += int(m["count"])
	return n


## ref -> how many are in the group (the pills in the list).
func counts() -> Dictionary:
	var out := {}
	for m in mix:
		out[str(m["ref"])] = int(m["count"])
	return out


static func name_of(r: String) -> String:
	return str(EnemyDB.record(r).get("name", ""))


## The group's name, or one made of who is in it.
func group_name() -> String:
	if not title.is_empty():
		return title
	var names := PackedStringArray()
	for m in mix.slice(0, 2):
		names.append(name_of(str(m["ref"])))
	return ", ".join(names) + (" …" if mix.size() > 2 else "")


## One type. A collected group stays in the background (show_group()).
func choose(r: String) -> void:
	if r != ref:
		base_name = ""
	ref = r
	collecting = false
	changed.emit()


## The "+" of an entry: from the second type on it is a group.
func add(r: String) -> void:
	if mix.is_empty() and (ref.is_empty() or ref == r):
		count = 1 if ref.is_empty() else mini(MOST, count + 1)
		ref = r
	else:
		if mix.is_empty():
			mix.append({"ref": ref, "count": count})
		var at := _at(r)
		if at < 0:
			mix.append({"ref": r, "count": 1})
		else:
			mix[at]["count"] = mini(MOST, int(mix[at]["count"]) + 1)
		collecting = true
	changed.emit()


func _at(r: String) -> int:
	for i in mix.size():
		if str(mix[i]["ref"]) == r:
			return i
	return -1


## Of the group; 0 takes the type out. With one type left it is no group any more (a saved one stays).
func set_member(r: String, n: int) -> void:
	var at := _at(r)
	if at < 0:
		return
	if n <= 0:
		mix.remove_at(at)
	else:
		mix[at]["count"] = mini(MOST, n)
	if mix.size() == 1 and saved_id.is_empty():
		ref = str(mix[0]["ref"])
		count = int(mix[0]["count"])
		clear_group()
		return
	if mix.is_empty():
		clear_group()
		return
	changed.emit()


func set_count(n: int) -> void:
	count = clampi(n, 1, MOST)
	changed.emit()


func show_group(on := true) -> void:
	collecting = on and not mix.is_empty()
	changed.emit()


func clear_group() -> void:
	mix = []
	collecting = false
	title = ""
	saved_id = ""
	changed.emit()


func clear() -> void:
	ref = ""
	base_name = ""
	clear_group()


## A saved group, to be placed as it is or changed first.
func load_group(id: String) -> bool:
	var g := EnemyDB.get_group(id)
	var list := EnemyDB.members_of(g)
	if list.is_empty():
		return false
	mix = list
	title = str(g["name"])
	saved_id = id
	collecting = true
	changed.emit()
	return true


func save_group(name: String) -> void:
	title = name
	saved_id = EnemyDB.save_group(saved_id, name, mix)
	changed.emit()


## Rows for the challenge and for a scene's encounter.
func entries() -> Array:
	return entries_of(members())


static func entries_of(list: Array) -> Array:
	return list.map(func(m: Dictionary) -> Dictionary: return EnemyDB.encounter_entry(str(m["ref"]), int(m["count"])))


## What is dragged from the list or from the card: the type with its number, or the whole group. open: Play places them
## visible (⌥ turns it round), as the card says.
func drag_data(r := "") -> Variant:
	if r.is_empty() and collecting:
		return {"type": "dmc_enemies", "name": group_name(), "members": mix.duplicate(true), "open": not hidden, "hp_roll": hp_roll}
	var rec := EnemyDB.record(r if not r.is_empty() else ref)
	if rec.is_empty():
		return null
	var out := EnemyDB.drag_data(rec)
	out["count"] = count
	out["open"] = not hidden
	out["hp_roll"] = hp_roll
	return out

# ================================================================ figures

## [{ref, name, cells, face}] of every single figure. one: only the first.
static func figures(list: Array, one := false) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for m: Dictionary in list:
		var look := look_of(str(m["ref"]))
		if look.is_empty():
			continue
		for i in int(m.get("count", 1)):
			out.append(look.duplicate())
			if one:
				return out
	return out


## Size and face of a type as they will stand on the map.
static func look_of(r: String) -> Dictionary:
	var key := "%s|%d" % [r, CompArt.rev]
	if not _looks.has(key):
		var rec := EnemyDB.record(r)
		if rec.is_empty():
			return {}
		if _looks.size() > 200:
			_looks.clear()
		var face := {"name": str(rec["name"]), "kind": "monster", "disposition": "hostile"}
		TokenArt.apply(face, TokenArt.of_enemy(rec))
		_looks[key] = {"ref": r, "name": str(rec["name"]), "cells": SceneFigures.cells_of(EnemyDB.creature_doc(r)), "face": face}
	return _looks[key]


## Puts figures() with their places ("pos") on Play's map. fight: they join it.
static func spawn(list: Array, hide: bool, fight: bool, roll := false) -> void:
	var by := {}
	for f: Dictionary in list:
		(by.get_or_add(str(f["ref"]), []) as Array).append(f["pos"])
	for r: String in by:
		var e := EnemyDB.encounter_entry(r, (by[r] as Array).size())
		e["hp_roll"] = roll
		Play.spawn_entry(e, true, fight, by[r][0], hide, by[r])
