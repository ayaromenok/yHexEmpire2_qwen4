class_name Player
extends RefCounted
## One empire: economy, technology, fog of war state and elimination tracking.

var id: int = 0
var display_name: String = "Empire"
var is_ai: bool = false
var eliminated: bool = false
var gold: int = 0
var science: int = 0 ## Banked research points towards `current_tech`.
var current_tech: String = ""
var researched: Array = [] ## Technology ids completed so far.
var fog: Dictionary = {} ## Vector3i coord -> GameData.Vis
var known_cities: Array = [] ## Enemy city hexes scouted at least once.

var _bonus: Dictionary = {} ## Cached terrain|yield -> amount from techs.


func visibility(coord: Vector3i) -> int:
	return fog.get(coord, GameData.Vis.UNSEEN)


func is_visible(coord: Vector3i) -> bool:
	return visibility(coord) == GameData.Vis.VISIBLE


func is_explored(coord: Vector3i) -> bool:
	return visibility(coord) != GameData.Vis.UNSEEN


func set_visibility(coord: Vector3i, v: int) -> void:
	fog[coord] = v


func clear_visibility() -> void:
	for k in fog.keys():
		fog[k] = GameData.Vis.EXPLORED if fog[k] == GameData.Vis.VISIBLE else fog[k]


## Yield bonuses granted by researched technologies.
func tech_bonus() -> Dictionary:
	if _bonus.is_empty():
		_bonus = GameData.bonus_table(researched)
	return _bonus


func knows_tech(tech_id: String) -> bool:
	return researched.has(tech_id)
