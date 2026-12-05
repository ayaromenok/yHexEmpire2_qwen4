class_name Unit
extends RefCounted
## A military or civilian stack on a single hex. `type` is a unit id from
## res://assets/units.yaml.

var id: int = 0
var type: String = "warrior"
var owner_id: int = 0
var coord: Vector3i = Vector3i.ZERO
var hp: int = 80
var max_hp: int = 80
var moves_left: int = 3
var max_moves: int = 3
var acted: bool = false ## True once the unit attacked or founded a city this turn.


func stats() -> Dictionary:
	return GameData.unit_entry(type)


func name() -> String:
	return GameData.unit_name(type)


func glyph() -> String:
	return str(stats().get("glyph", "?"))


func attack_power() -> int:
	return int(stats().get("attack", 0))


func vision() -> int:
	return int(stats().get("vision", 1))


func is_alive() -> bool:
	return hp > 0


func is_military() -> bool:
	return attack_power() > 0


func is_settler() -> bool:
	return type == "settler"


func can_act() -> bool:
	return is_alive() and (moves_left > 0 or not acted)


func refresh_turn() -> void:
	moves_left = max_moves
	acted = false


func center() -> Vector2:
	return HexUtil.to_pixel(coord)


func heal(amount: int) -> void:
	hp = mini(max_hp, hp + amount)
