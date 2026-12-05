class_name Tile
extends RefCounted
## One hex of the world: terrain, optional resource, optional city ownership.

var coord: Vector3i = Vector3i.ZERO
var terrain: String = "grass"
var resource: String = ""
var owner_id: int = -1 ## Id of the player whose empire claims this hex, -1 if none.


func center() -> Vector2:
	return HexUtil.to_pixel(coord)


func is_passable() -> bool:
	return GameData.is_passable(terrain)


func move_cost() -> int:
	return GameData.move_cost(terrain)


func terrain_name() -> String:
	return GameData.terrain_name(terrain)


## [food, production, gold] including any resource bonus.
func yields() -> Array:
	var base: Array = GameData.terrain_yields(terrain)
	var out := [int(base[0]), int(base[1]), int(base[2])]
	if resource != "":
		var bonus: Array = GameData.resource_entry(resource).get("yields", [0, 0, 0])
		while bonus.size() < 3:
			bonus.append(0)
		out[0] += int(bonus[0])
		out[1] += int(bonus[1])
		out[2] += int(bonus[2])
	return out


func yield_text() -> String:
	var y := yields()
	var parts: Array[String] = []
	if y[0] > 0:
		parts.append("%dF" % y[0])
	if y[1] > 0:
		parts.append("%dP" % y[1])
	if y[2] > 0:
		parts.append("%dG" % y[2])
	return " + ".join(parts)


func is_water() -> bool:
	return not is_passable()


func defense_bonus() -> int:
	return GameData.defense_bonus(terrain)
