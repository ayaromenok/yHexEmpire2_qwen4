class_name City
extends RefCounted
## A settled city: works nearby hexes, grows, and produces units.

var id: int = 0
var city_name: String = "City"
var owner_id: int = 0
var coord: Vector3i = Vector3i.ZERO
var hp: int = GameData.CITY_MAX_HP
var max_hp: int = GameData.CITY_MAX_HP
var population: int = 1
var food: int = 0
var production: int = 0
var building: int = -1 ## GameData.UnitType being produced, -1 for nothing.
var founded_turn: int = 1


func defense() -> int:
	return 6 + population * 3


func center() -> Vector2:
	return HexUtil.to_pixel(coord)


func is_alive() -> bool:
	return hp > 0
