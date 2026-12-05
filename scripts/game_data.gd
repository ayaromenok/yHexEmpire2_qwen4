class_name GameData
extends RefCounted
## Asset store: every tunable in the game lives in res://assets/*.yaml and is
## parsed here once, lazily, into typed lookups.
##
## terrain.yaml   tiles: names, colours, yields, movement cost, defence
## resources.yaml map improvements and their bonus yields
## units.yaml     the unit roster, including technology prerequisites
## techs.yaml     the technology tree: costs, prerequisites, unlocks, bonuses
## game.yaml      global rules, colours, city names, build order

const ASSET_DIR := "res://assets/"

## Fog state of a hex. Engine bookkeeping rather than a game asset.
enum Vis { UNSEEN, EXPLORED, VISIBLE }

static var loaded := false
static var terrain: Dictionary = {}
static var resources: Dictionary = {}
static var units: Dictionary = {}
static var techs: Dictionary = {}
static var rules: Dictionary = {}
static var build_order: Array = []
static var player_colors: Array = []
static var city_names: Array = []
static var starting_units: Array = []
static var meta: Dictionary = {}


# --------------------------------------------------------------- loading ----

static func ensure_loaded() -> void:
	if loaded:
		return
	loaded = true
	var settings := _dict(Yaml.parse_file(ASSET_DIR + "game.yaml"))
	meta = _dict(settings.get("meta", {}))
	rules = _dict(settings.get("rules", {}))
	build_order = _list(settings.get("build_order"))
	player_colors = _colors(settings.get("player_colors"))
	city_names = _strings(settings.get("city_names"))
	starting_units = _strings(settings.get("starting_units"))
	terrain = _dict(Yaml.parse_file(ASSET_DIR + "terrain.yaml"))
	resources = _dict(Yaml.parse_file(ASSET_DIR + "resources.yaml"))
	units = _dict(Yaml.parse_file(ASSET_DIR + "units.yaml"))
	techs = _dict(Yaml.parse_file(ASSET_DIR + "techs.yaml"))
	_validate()


static func _validate() -> void:
	for id in terrain.keys():
		var entry: Dictionary = terrain[id]
		for key in ["name", "color", "yields", "move", "defense"]:
			if not entry.has(key):
				push_error("GameData: terrain '%s' is missing '%s'" % [id, key])
	for id in resources.keys():
		var entry: Dictionary = resources[id]
		if not terrain.has(entry.get("terrain", "")):
			push_error("GameData: resource '%s' sits on unknown terrain '%s'" % [id, entry.get("terrain")])
	for id in units.keys():
		var entry: Dictionary = units[id]
		for key in ["name", "glyph", "cost", "move", "hp", "attack", "vision"]:
			if not entry.has(key):
				push_error("GameData: unit '%s' is missing '%s'" % [id, key])
		for req in entry.get("requires", []):
			if not techs.has(req):
				push_error("GameData: unit '%s' requires unknown tech '%s'" % [id, req])
	for id in techs.keys():
		var entry: Dictionary = techs[id]
		for req in entry.get("requires", []):
			if not techs.has(req):
				push_error("GameData: tech '%s' requires unknown tech '%s'" % [id, req])
		for unlock in entry.get("unlocks", []):
			if not units.has(unlock):
				push_error("GameData: tech '%s' unlocks unknown unit '%s'" % [id, unlock])


static func _dict(value: Variant) -> Dictionary:
	return value if value is Dictionary else {}


static func _list(value: Variant) -> Array:
	return value if value is Array else []


static func _strings(value: Variant) -> Array:
	var out: Array = []
	for item in _list(value):
		out.append(str(item))
	return out


static func _colors(value: Variant) -> Array:
	var out: Array = []
	for item in _list(value):
		var rgb: Array = item if item is Array else []
		var r := float(rgb[0]) if rgb.size() > 0 else 1.0
		var g := float(rgb[1]) if rgb.size() > 1 else 1.0
		var b := float(rgb[2]) if rgb.size() > 2 else 1.0
		out.append(Color(r, g, b))
	return out


# --------------------------------------------------------------- terrain ----

static func terrain_entry(id: String) -> Dictionary:
	ensure_loaded()
	return terrain.get(id, {})


static func terrain_ids() -> Array:
	ensure_loaded()
	return terrain.keys()


static func terrain_name(id: String) -> String:
	return str(terrain_entry(id).get("name", id))


static func terrain_color(id: String) -> Color:
	ensure_loaded()
	var entry: Dictionary = terrain_entry(id)
	var rgb: Array = entry.get("color", [1, 1, 1])
	while rgb.size() < 3:
		rgb.append(1.0)
	return Color(float(rgb[0]), float(rgb[1]), float(rgb[2]))


## [food, production, gold] before any resource or technology bonus.
static func terrain_yields(id: String) -> Array:
	ensure_loaded()
	var rgb: Array = terrain_entry(id).get("yields", [0, 0, 0])
	while rgb.size() < 3:
		rgb.append(0)
	return [int(rgb[0]), int(rgb[1]), int(rgb[2])]


static func move_cost(id: String) -> int:
	ensure_loaded()
	return int(terrain_entry(id).get("move", -1))


static func is_passable(id: String) -> bool:
	return move_cost(id) > 0


static func defense_bonus(id: String) -> int:
	ensure_loaded()
	return int(terrain_entry(id).get("defense", 0))


static func is_water(id: String) -> bool:
	return not is_passable(id)


## Resource ids that may spawn on `terrain_id`.
static func resources_on(terrain_id: String) -> Array:
	ensure_loaded()
	var out: Array = []
	for id in resources.keys():
		if str(resources[id].get("terrain", "")) == terrain_id:
			out.append(id)
	return out


static func resource_entry(id: String) -> Dictionary:
	ensure_loaded()
	return resources.get(id, {})


# ----------------------------------------------------------------- units ----

static func unit_entry(id: String) -> Dictionary:
	ensure_loaded()
	return units.get(id, {})


static func unit_name(id: String) -> String:
	return str(unit_entry(id).get("name", id))


static func unit_cost(id: String) -> int:
	return int(unit_entry(id).get("cost", 999))


static func unit_attack(id: String) -> int:
	return int(unit_entry(id).get("attack", 0))


## True when every technology required by the unit has been researched.
static func unit_available(id: String, researched: Array) -> bool:
	for req in unit_entry(id).get("requires", []):
		if not researched.has(req):
			return false
	return true


static func unit_ids_available(researched: Array) -> Array:
	ensure_loaded()
	var out: Array = []
	for id in build_order:
		if units.has(id) and unit_available(id, researched):
			out.append(id)
	return out


# ----------------------------------------------------------------- techs ----

static func tech_entry(id: String) -> Dictionary:
	ensure_loaded()
	return techs.get(id, {})


static func tech_name(id: String) -> String:
	return str(tech_entry(id).get("name", id))


static func tech_cost(id: String) -> int:
	return int(tech_entry(id).get("cost", 50))


static func tech_available(id: String, researched: Array) -> bool:
	for req in tech_entry(id).get("requires", []):
		if not researched.has(req):
			return false
	return not researched.has(id)


## Techs whose prerequisites are all researched and which are not done yet.
static func researchable_ids(researched: Array) -> Array:
	ensure_loaded()
	var out: Array = []
	for id in techs.keys():
		if tech_available(id, researched):
			out.append(id)
	out.sort_custom(func(a, b): return tech_cost(a) < tech_cost(b))
	return out


static func tech_unlocked_units(id: String) -> Array:
	return _strings(tech_entry(id).get("unlocks", []))


static func tech_bonuses(id: String) -> Array:
	return _list(tech_entry(id).get("bonus", []))


## Aggregates the yield bonuses of a researched tech list into
## { "terrain|yield": amount }.
static func bonus_table(researched: Array) -> Dictionary:
	var out := {}
	for id in researched:
		for bonus in tech_bonuses(id):
			var entry: Dictionary = bonus if bonus is Dictionary else {}
			var key := "%s|%s" % [entry.get("terrain", ""), entry.get("yield", "")]
			out[key] = int(out.get(key, 0)) + int(entry.get("amount", 0))
	return out


# ----------------------------------------------------------------- rules ----

static func rule(name: String, fallback: Variant = 0) -> Variant:
	ensure_loaded()
	return rules.get(name, fallback)


static func rule_int(name: String, fallback: int = 0) -> int:
	return int(rule(name, fallback))


# --------------------------------------------------------------- exporting ----

## Writes the loaded asset tables back out as YAML. Handy for modders and for
## proving the writer reproduces what the reader understands.
static func dump_assets(directory: String) -> Dictionary:
	ensure_loaded()
	var dir := DirAccess.open("user://")
	if dir != null and not dir.dir_exists(directory):
		dir.make_dir_recursive(directory)
	var written := {}
	var files := {
		"game.yaml": {
			"meta": meta,
			"rules": rules,
			"build_order": build_order,
			"player_colors": _rgb_lists(player_colors),
			"city_names": city_names,
			"starting_units": starting_units,
		},
		"terrain.yaml": terrain,
		"resources.yaml": resources,
		"units.yaml": units,
		"techs.yaml": techs,
	}
	for file_name: String in files.keys():
		var path: String = "user://" + directory + "/" + str(file_name)
		written[file_name] = Yaml.dump(files[file_name], path)
	return written


## Colours go back out as the [r, g, b] lists the reader expects.
static func _rgb_lists(colors: Array) -> Array:
	var out: Array = []
	for c in colors:
		var col: Color = c
		out.append([col.r, col.g, col.b])
	return out


static func color_for(player_id: int) -> Color:
	ensure_loaded()
	if player_colors.is_empty():
		return Color.WHITE
	return player_colors[player_id % player_colors.size()]


static func next_city_name(index: int) -> String:
	ensure_loaded()
	if index < city_names.size():
		return city_names[index]
	return "City %d" % (index + 1)
