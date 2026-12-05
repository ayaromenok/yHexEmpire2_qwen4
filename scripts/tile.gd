class_name Tile
extends RefCounted
## One hex of the world: terrain, optional resource, optional city ownership.

var coord: Vector3i = Vector3i.ZERO
var terrain: int = GameData.Terrain.GRASS
var resource: String = ""
var owner_id: int = -1 ## Id of the player whose city works this tile, -1 if unclaimed.


func center() -> Vector2:
	return HexUtil.to_pixel(coord)


func is_passable() -> bool:
	return GameData.MOVE_COST[terrain] > 0


func move_cost() -> int:
	return GameData.MOVE_COST[terrain]


func terrain_name() -> String:
	return GameData.TERRAIN_NAMES[terrain]


## [food, production, gold] including any resource bonus.
func yields() -> Array:
	var base: Array = GameData.TERRAIN_YIELDS[terrain]
	var out := [int(base[0]), int(base[1]), int(base[2])]
	if resource != "":
		var r: Dictionary = GameData.RESOURCES[resource]
		out[0] += int(r["food"])
		out[1] += int(r["production"])
		out[2] += int(r["gold"])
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
	return terrain == GameData.Terrain.WATER or terrain == GameData.Terrain.COAST


func defense_bonus() -> int:
	match terrain:
		GameData.Terrain.HILLS:
			return 2
		GameData.Terrain.FOREST:
			return 3
		GameData.Terrain.MOUNTAIN:
			return 4
		_:
			return 0
