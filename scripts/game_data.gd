class_name GameData
extends RefCounted
## Static tables: terrain, resources, units, yields.


enum Terrain { WATER, COAST, GRASS, PLAINS, FOREST, HILLS, MOUNTAIN }
enum Vis { UNSEEN, EXPLORED, VISIBLE }
enum UnitType { SETTLER, SCOUT, WARRIOR, SPEARMAN }


const TERRAIN_NAMES := {
	Terrain.WATER: "Ocean",
	Terrain.COAST: "Coast",
	Terrain.GRASS: "Grass",
	Terrain.PLAINS: "Plains",
	Terrain.FOREST: "Forest",
	Terrain.HILLS: "Hills",
	Terrain.MOUNTAIN: "Mountain",
}

const TERRAIN_COLORS := {
	Terrain.WATER: Color(0.13, 0.29, 0.53),
	Terrain.COAST: Color(0.22, 0.45, 0.66),
	Terrain.GRASS: Color(0.29, 0.55, 0.28),
	Terrain.PLAINS: Color(0.55, 0.56, 0.31),
	Terrain.FOREST: Color(0.14, 0.38, 0.22),
	Terrain.HILLS: Color(0.50, 0.42, 0.31),
	Terrain.MOUNTAIN: Color(0.55, 0.55, 0.58),
}

## [food, production, gold]
const TERRAIN_YIELDS := {
	Terrain.WATER: [1, 0, 1],
	Terrain.COAST: [2, 0, 1],
	Terrain.GRASS: [2, 0, 0],
	Terrain.PLAINS: [0, 1, 0],
	Terrain.FOREST: [1, 2, 0],
	Terrain.HILLS: [0, 2, 1],
	Terrain.MOUNTAIN: [0, 3, 0],
}

## Movement cost; -1 means impassable for ground units.
const MOVE_COST := {
	Terrain.WATER: -1,
	Terrain.COAST: -1,
	Terrain.GRASS: 1,
	Terrain.PLAINS: 1,
	Terrain.FOREST: 2,
	Terrain.HILLS: 2,
	Terrain.MOUNTAIN: -1,
}

## name -> {terrain, food, production, gold}
const RESOURCES := {
	"berries": {"terrain": Terrain.GRASS, "food": 2, "production": 0, "gold": 0},
	"wheat": {"terrain": Terrain.PLAINS, "food": 2, "production": 0, "gold": 0},
	"timber": {"terrain": Terrain.FOREST, "food": 0, "production": 1, "gold": 0},
	"iron": {"terrain": Terrain.HILLS, "food": 0, "production": 2, "gold": 0},
	"silver": {"terrain": Terrain.HILLS, "food": 0, "production": 0, "gold": 3},
	"gems": {"terrain": Terrain.MOUNTAIN, "food": 0, "production": 1, "gold": 3},
	"fish": {"terrain": Terrain.COAST, "food": 2, "production": 1, "gold": 0},
}

const RESOURCE_TERRAIN := {
	"berries": Terrain.GRASS,
	"wheat": Terrain.PLAINS,
	"timber": Terrain.FOREST,
	"iron": Terrain.HILLS,
	"silver": Terrain.HILLS,
	"gems": Terrain.MOUNTAIN,
	"fish": Terrain.COAST,
}

## type -> stats
const UNITS := {
	UnitType.SETTLER: {
		"name": "Settler", "glyph": "S", "cost": 40, "move": 2, "hp": 60,
		"attack": 0, "vision": 2, "desc": "Founds a new city",
	},
	UnitType.SCOUT: {
		"name": "Scout", "glyph": "O", "cost": 20, "move": 4, "hp": 40,
		"attack": 3, "vision": 4, "desc": "Fast explorer",
	},
	UnitType.WARRIOR: {
		"name": "Warrior", "glyph": "W", "cost": 32, "move": 3, "hp": 80,
		"attack": 10, "vision": 2, "desc": "Basic melee unit",
	},
	UnitType.SPEARMAN: {
		"name": "Spearman", "glyph": "X", "cost": 48, "move": 2, "hp": 100,
		"attack": 15, "vision": 2, "desc": "Strong melee unit",
	},
}

const BUILD_ORDER: Array = [UnitType.SCOUT, UnitType.WARRIOR, UnitType.SETTLER, UnitType.SPEARMAN]

const CITY_MAX_HP := 120
const CITY_WORK_RADIUS := 2
const CITY_WORK_SLOTS := 3
const CITY_FOOD_PER_POP := 12
const VISION_UNITLESS := 1

const PLAYER_COLORS := [Color(0.25, 0.6, 1.0), Color(0.95, 0.35, 0.3), Color(0.4, 0.85, 0.5), Color(0.95, 0.8, 0.25)]


static func terrain_yield(t: int) -> Array:
	return TERRAIN_YIELDS[t]


static func is_passable(t: int) -> bool:
	return MOVE_COST[t] > 0


static func unit_name(t: int) -> String:
	return UNITS[t]["name"]


static func unit_cost(t: int) -> int:
	return UNITS[t]["cost"]
