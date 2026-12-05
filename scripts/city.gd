class_name City
extends RefCounted
## A settled city: works nearby hexes, grows, researches, and produces units.

var id: int = 0
var city_name: String = "City"
var owner_id: int = 0
var coord: Vector3i = Vector3i.ZERO
var hp: int = 120
var max_hp: int = 120
var population: int = 1
var food: int = 0
var production: int = 0
var building: String = "" ## Unit id being produced, "" for nothing.
var founded_turn: int = 1


func setup() -> void:
	max_hp = GameData.rule_int("city_max_hp", 120)
	hp = max_hp


func defense() -> int:
	return 6 + population * 3


func center() -> Vector2:
	return HexUtil.to_pixel(coord)


func is_alive() -> bool:
	return hp > 0
