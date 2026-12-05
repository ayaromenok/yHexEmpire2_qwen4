class_name Player
extends RefCounted
## One empire: economy, fog of war state, and elimination tracking.

var id: int = 0
var display_name: String = "Empire"
var color: Color = Color.WHITE
var gold: int = 0
var is_ai: bool = false
var eliminated: bool = false
var fog: Dictionary = {} ## Vector3i coord -> GameData.Vis
var known_cities: Array = [] ## Enemy city hexes this empire has scouted at least once.


func visibility(coord: Vector3i) -> int:
	return fog.get(coord, GameData.Vis.UNSEEN)


func is_visible(coord: Vector3i) -> bool:
	return visibility(coord) == GameData.Vis.VISIBLE


func is_explored(coord: Vector3i) -> bool:
	return visibility(coord) != GameData.Vis.UNSEEN


func set_visibility(coord: Vector3i, v: int) -> void:
	fog[coord] = v


func clear_visibility() -> void:
	var keys := fog.keys()
	for k in keys:
		fog[k] = GameData.Vis.EXPLORED if fog[k] == GameData.Vis.VISIBLE else fog[k]
