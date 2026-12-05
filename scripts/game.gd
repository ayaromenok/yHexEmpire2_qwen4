class_name Game
extends RefCounted
## Rules engine for yHexEmpire: map generation, fog of war, movement, combat,
## city economy, and a simple rival AI. Pure logic - no nodes, no drawing.

signal log_message(text: String)
signal state_changed
signal turn_started(player_id: int)
signal game_finished(winner_id: int)

const MAP_RADIUS := 11 ## Fallback; the real value comes from assets/game.yaml.
const PLAN_MAX_TURNS := 48 ## How far ahead the route planner looks.
const MAX_TURNS := 150 ## Fallback for the points-victory deadline.

var rng := RandomNumberGenerator.new()
var map_radius := 0 ## Radius of the generated world, kept for save files.
var tiles: Dictionary = {} ## Vector3i -> Tile
var units: Array = []
var cities: Array = []
var players: Array = []
var history: Array[String] = []
var turn := 1
var current_player := 0
var finished := false
var winner_id := -1

var _next_id := 1


# ---------------------------------------------------------------- setup ----

func new_game(player_count := 2, seed_value := -1, radius := 0) -> void:
	GameData.ensure_loaded()
	radius = radius if radius > 0 else GameData.rule_int("map_radius", MAP_RADIUS)
	tiles.clear()
	units.clear()
	cities.clear()
	players.clear()
	history.clear()
	turn = 1
	current_player = 0
	finished = false
	winner_id = -1
	_next_id = 1
	rng.seed = seed_value if seed_value >= 0 else Time.get_ticks_usec()
	map_radius = radius
	_generate_map(radius)
	for i in player_count:
		var p := Player.new()
		p.id = i
		p.display_name = "Player" if i == 0 else "Rival %d" % i
		p.is_ai = i != 0
		p.gold = 10
		players.append(p)
	_place_empires()
	refresh_visibility()
	_log("A new world takes shape. Turn 1 - %s." % players[0].display_name)


func _generate_map(radius: int) -> void:
	var elev := FastNoiseLite.new()
	elev.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	elev.frequency = 0.014
	elev.seed = rng.seed
	var moist := FastNoiseLite.new()
	moist.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	moist.frequency = 0.026
	moist.seed = rng.seed ^ 0x5F5F

	for c in HexUtil.area(Vector3i.ZERO, radius):
		var t := Tile.new()
		t.coord = c
		var px := HexUtil.to_pixel(c)
		var e := elev.get_noise_2d(px.x, px.y) * 0.5 + 0.5
		# Fade to ocean near the map edge so the world is island-shaped.
		var edge := float(radius - HexUtil.distance(c, Vector3i.ZERO)) / float(radius)
		e -= (1.0 - clampf(edge * 3.0, 0.0, 1.0)) * 0.45
		var m := moist.get_noise_2d(px.x, px.y) * 0.5 + 0.5
		if e < 0.30:
			t.terrain = "water"
		elif e < 0.36:
			t.terrain = "coast"
		elif e > 0.80:
			t.terrain = "mountain"
		elif e > 0.68:
			t.terrain = "hills"
		elif m > 0.56:
			t.terrain = "forest"
		elif m > 0.42:
			t.terrain = "grass"
		else:
			t.terrain = "plains"
		tiles[c] = t

	for c in tiles.keys():
		var t: Tile = tiles[c]
		if rng.randf() > 0.16:
			continue
		# Heavier resources are rarer: pick by weight among those that fit.
		var candidates: Array = GameData.resources_on(t.terrain)
		if candidates.is_empty():
			continue
		var total := 0
		for id in candidates:
			total += maxi(1, int(GameData.resource_entry(id).get("weight", 1)))
		var roll := rng.randf() * float(total)
		for id in candidates:
			roll -= maxi(1, int(GameData.resource_entry(id).get("weight", 1)))
			if roll <= 0.0:
				t.resource = id
				break


func _place_empires() -> void:
	var starts: Array[Vector3i] = []
	for i in players.size():
		var ang := TAU * float(i) / float(players.size()) + 0.4
		var ring := maxi(4, MAP_RADIUS - 3)
		var wish := Vector2(cos(ang), sin(ang)) * (ring * HexUtil.HEX_SIZE * 1.5)
		var spot := _find_start_near(HexUtil.from_pixel(wish), starts)
		if spot == Vector3i.ZERO and not starts.is_empty():
			spot = _find_start_near(starts[0], starts)
		starts.append(spot)

	for i in players.size():
		var p: Player = players[i]
		var capital := _found_city_at(starts[i], p.id, "Capital")
		if capital == null:
			_log("%s could not find a home hex." % p.display_name)
			continue
		for type in GameData.starting_units:
			if _spawn_unit_at(starts[i], type, p.id) == null:
				_log("%s has no room to deploy a %s." % [p.display_name, GameData.unit_name(type)])
		_log("%s settles %s." % [p.display_name, capital.city_name])


## Spirals outward from `wish` until a passable, unclaimed hex far enough from
## every other start is found.
func _find_start_near(wish: Vector3i, taken: Array) -> Vector3i:
	for r in range(0, MAP_RADIUS + 2):
		for c in HexUtil.area(wish, r):
			if not tiles.has(c) or not tiles[c].is_passable():
				continue
			if HexUtil.distance(c, Vector3i.ZERO) < 3:
				continue
			if city_at(c) != null or unit_at(c) != null:
				continue
			var ok := true
			for s in taken:
				if HexUtil.distance(c, s) < 8:
					ok = false
			if ok:
				return c
	for c in tiles.keys():
		if tiles[c].is_passable() and city_at(c) == null and unit_at(c) == null:
			return c
	return Vector3i.ZERO


# ------------------------------------------------------------- lookups ----

func tile_at(c: Vector3i) -> Tile:
	return tiles.get(c, null)


func unit_at(c: Vector3i) -> Unit:
	for u in units:
		if u.is_alive() and u.coord == c:
			return u
	return null


func city_at(c: Vector3i) -> City:
	for ct in cities:
		if ct.is_alive() and ct.coord == c:
			return ct
	return null


func units_of(player_id: int) -> Array:
	var out: Array = []
	for u in units:
		if u.is_alive() and u.owner_id == player_id:
			out.append(u)
	return out


func cities_of(player_id: int) -> Array:
	var out: Array = []
	for c in cities:
		if c.is_alive() and c.owner_id == player_id:
			out.append(c)
	return out


func alive_players() -> Array:
	var out: Array = []
	for p in players:
		if not p.eliminated:
			out.append(p)
	return out


func player(id: int) -> Player:
	return players[id] if id >= 0 and id < players.size() else null


func current_player_name() -> String:
	var p := player(current_player)
	return p.display_name if p != null else "-"


func is_ai_turn() -> bool:
	var p := player(current_player)
	return p != null and p.is_ai and not finished


# -------------------------------------------------------- save and load ----

## The whole world as plain data - ints, Strings, Dictionaries and Arrays only.
## SaveFormat turns this tree into .heb (binary) or .hea (YAML), and anything
## else that wants to store, diff or inspect a game can use it too.
##
## Hexes are written as their three cube components `[q, r, s]`; per-empire fog
## is a mapping from the "q,r,s" key to the visibility level.
func snapshot() -> Dictionary:
	var tile_list: Array = []
	for coord in tiles.keys():
		var t: Tile = tiles[coord]
		tile_list.append({
			"coord": [coord.x, coord.y, coord.z],
			"terrain": t.terrain,
			"resource": t.resource,
			"owner": t.owner_id,
		})

	var unit_list: Array = []
	for u in units:
		unit_list.append({
			"id": u.id,
			"type": u.type,
			"owner": u.owner_id,
			"coord": [u.coord.x, u.coord.y, u.coord.z],
			"hp": u.hp,
			"max_hp": u.max_hp,
			"moves_left": u.moves_left,
			"max_moves": u.max_moves,
			"acted": u.acted,
		})

	var city_list: Array = []
	for c in cities:
		city_list.append({
			"id": c.id,
			"name": c.city_name,
			"owner": c.owner_id,
			"coord": [c.coord.x, c.coord.y, c.coord.z],
			"hp": c.hp,
			"max_hp": c.max_hp,
			"population": c.population,
			"food": c.food,
			"production": c.production,
			"building": c.building,
			"founded_turn": c.founded_turn,
		})

	var player_list: Array = []
	for p in players:
		var fog: Dictionary = {}
		for coord in p.fog.keys():
			fog[HexUtil.hash_key(coord)] = p.fog[coord]
		var known: Array = []
		for coord in p.known_cities:
			known.append([coord.x, coord.y, coord.z])
		player_list.append({
			"id": p.id,
			"name": p.display_name,
			"ai": p.is_ai,
			"eliminated": p.eliminated,
			"gold": p.gold,
			"science": p.science,
			"current_tech": p.current_tech,
			"researched": p.researched.duplicate(),
			"known_cities": known,
			"fog": fog,
		})

	return {
		"format": {"game": "yHexEmpire_Qwen4", "version": SaveFormat.SAVE_VERSION},
		"state": {
			"turn": turn,
			"radius": map_radius,
			"seed": rng.seed,
			"current_player": current_player,
			"finished": finished,
			"winner": winner_id,
			"next_id": _next_id,
		},
		"players": player_list,
		"tiles": tile_list,
		"units": unit_list,
		"cities": city_list,
		"history": history.duplicate(),
	}


## Rebuilds the world from a snapshot. Returns {ok, text}; a rejected snapshot
## leaves the game untouched, so a corrupt file cannot wipe a running game.
func restore(snapshot: Dictionary) -> Dictionary:
	var check := SaveFormat.validate(snapshot)
	if not bool(check["ok"]):
		return {"ok": false, "text": check["error"]}
	var state: Dictionary = snapshot.get("state", {})

	tiles.clear()
	units.clear()
	cities.clear()
	players.clear()
	history.clear()

	for entry in snapshot["tiles"]:
		var td: Dictionary = entry
		var c := _coord_of(td.get("coord"))
		var t := Tile.new()
		t.coord = c
		t.terrain = str(td.get("terrain", "grass"))
		t.resource = str(td.get("resource", ""))
		tiles[c] = t

	for entry in snapshot["units"]:
		var ud: Dictionary = entry
		var u := Unit.new()
		u.id = SaveFormat.as_int(ud.get("id"), 0)
		u.type = str(ud.get("type", "warrior"))
		u.owner_id = SaveFormat.as_int(ud.get("owner"), 0)
		u.coord = _coord_of(ud.get("coord"))
		u.max_hp = maxi(1, SaveFormat.as_int(ud.get("max_hp"), 50))
		u.hp = clampi(SaveFormat.as_int(ud.get("hp"), u.max_hp), 0, u.max_hp)
		u.max_moves = maxi(1, SaveFormat.as_int(ud.get("max_moves"), 2))
		u.moves_left = clampi(SaveFormat.as_int(ud.get("moves_left"), u.max_moves), 0, u.max_moves)
		u.acted = bool(ud.get("acted", false))
		units.append(u)

	for entry in snapshot["cities"]:
		var cd: Dictionary = entry
		var city := City.new()
		city.id = SaveFormat.as_int(cd.get("id"), 0)
		city.city_name = str(cd.get("name", "City"))
		city.owner_id = SaveFormat.as_int(cd.get("owner"), 0)
		city.coord = _coord_of(cd.get("coord"))
		city.max_hp = maxi(1, SaveFormat.as_int(cd.get("max_hp"), 120))
		city.hp = clampi(SaveFormat.as_int(cd.get("hp"), city.max_hp), 0, city.max_hp)
		city.population = maxi(1, SaveFormat.as_int(cd.get("population"), 1))
		city.food = maxi(0, SaveFormat.as_int(cd.get("food"), 0))
		city.production = maxi(0, SaveFormat.as_int(cd.get("production"), 0))
		city.building = str(cd.get("building", ""))
		city.founded_turn = SaveFormat.as_int(cd.get("founded_turn"), 1)
		cities.append(city)

	for entry in snapshot["players"]:
		var pd: Dictionary = entry
		var p := Player.new()
		p.id = SaveFormat.as_int(pd.get("id"), players.size())
		p.display_name = str(pd.get("name", "Empire %d" % p.id))
		p.is_ai = bool(pd.get("ai", false))
		p.eliminated = bool(pd.get("eliminated", false))
		p.gold = maxi(0, SaveFormat.as_int(pd.get("gold"), 0))
		p.science = maxi(0, SaveFormat.as_int(pd.get("science"), 0))
		p.current_tech = str(pd.get("current_tech", ""))
		for tech in pd.get("researched", []):
			p.researched.append(str(tech))
		for entry_known in pd.get("known_cities", []):
			p.known_cities.append(_coord_of(entry_known))
		var fog: Dictionary = pd.get("fog", {})
		for key in fog.keys():
			p.set_visibility(_parse_key(str(key)), SaveFormat.as_int(fog[key], 0))
		players.append(p)

	# Players are indexed by id, so make the array match the ids it holds.
	players.sort_custom(func(a: Player, b: Player) -> bool: return a.id < b.id)

	turn = maxi(1, SaveFormat.as_int(state.get("turn"), 1))
	map_radius = SaveFormat.as_int(state.get("radius"), map_radius)
	var seed_value := SaveFormat.as_int(state.get("seed"), 0)
	rng.seed = seed_value
	current_player = clampi(SaveFormat.as_int(state.get("current_player"), 0), 0, maxi(0, players.size() - 1))
	finished = bool(state.get("finished", false))
	winner_id = SaveFormat.as_int(state.get("winner"), -1)
	_next_id = maxi(1, SaveFormat.as_int(state.get("next_id"), _next_id))
	for line in snapshot.get("history", []):
		history.append(str(line))

	_recompute_borders()
	return {"ok": true, "text": "Loaded turn %d." % turn}


## Snapshot coords are [q, r, s]; accept a Vector3i too so callers can build
## snapshots by hand.
func _coord_of(value: Variant) -> Vector3i:
	if value is Vector3i:
		return value
	var list: Array = value if value is Array else [0, 0, 0]
	var q := SaveFormat.as_int(list[0] if list.size() > 0 else 0, 0)
	var r := SaveFormat.as_int(list[1] if list.size() > 1 else 0, 0)
	var s := SaveFormat.as_int(list[2] if list.size() > 2 else 0, 0)
	return Vector3i(q, r, s) if s == -q - r else HexUtil.make(q, r)


func _parse_key(key: String) -> Vector3i:
	return HexUtil.parse_key(key)


# ------------------------------------------------------------ fog of war ----

func refresh_visibility() -> void:
	for p in players:
		p.clear_visibility()
	for p in players:
		for u in units:
			if u.is_alive() and u.owner_id == p.id:
				_reveal(p, u.coord, u.vision())
		for c in cities:
			if c.is_alive() and c.owner_id == p.id:
				_reveal(p, c.coord, 3)
		# Anything seen stays on the map as a memory once fog rolls back in.
		for c in cities:
			if c.is_alive() and c.owner_id != p.id and p.is_visible(c.coord):
				if not p.known_cities.has(c.coord):
					p.known_cities.append(c.coord)


func _reveal(p: Player, center: Vector3i, radius: int) -> void:
	for c in HexUtil.area(center, radius):
		if tiles.has(c):
			p.set_visibility(c, GameData.Vis.VISIBLE)


# -------------------------------------------------------------- movement ----

## Dijkstra over passable hexes. Returns {coord: {"cost": int, "from": Vector3i}}.
func reachable(unit: Unit) -> Dictionary:
	var map := _reach_map(unit, unit.coord, unit.moves_left)
	var result := {}
	for k in (map["costs"] as Dictionary).keys():
		if k == unit.coord:
			continue
		result[k] = {"cost": (map["costs"] as Dictionary)[k], "from": (map["parents"] as Dictionary)[k]}
	return result


## The movement search itself, factored out so the multi-turn planner can run it
## for positions and budgets the unit has not reached yet.
## Returns {"costs": {coord: int}, "parents": {coord: Vector3i}}.
func _reach_map(unit: Unit, origin: Vector3i, budget: int) -> Dictionary:
	var costs := {origin: 0}
	var parents := {origin: origin}
	var frontier: Array = [origin]
	while not frontier.is_empty():
		var next: Array = []
		for c in frontier:
			var base_cost: int = costs[c]
			for n in HexUtil.neighbors(c):
				if not tiles.has(n):
					continue
				var t: Tile = tiles[n]
				if not t.is_passable():
					continue
				var occ := unit_at(n)
				if occ != null and occ != unit and occ.owner_id != unit.owner_id:
					continue
				var ct := city_at(n)
				if ct != null and ct.coord != origin and ct.owner_id != unit.owner_id:
					continue
				var nc := base_cost + t.move_cost()
				if nc > budget:
					continue
				if costs.has(n) and nc >= costs[n]:
					continue
				costs[n] = nc
				parents[n] = c
				next.append(n)
		frontier = next
	return {"costs": costs, "parents": parents}


func path_to(unit: Unit, target: Vector3i) -> Array:
	var reach := reachable(unit)
	if not reach.has(target):
		return []
	return _trace(unit, reach, target)


## Like `path_to`, but walks as far as the unit can toward a target that is out
## of reach - the classic "march toward" behaviour for AI and clicked orders.
func approach_path(unit: Unit, target: Vector3i) -> Array:
	var reach := reachable(unit)
	if reach.has(target):
		return _trace(unit, reach, target)
	var best := Vector3i.ZERO
	var best_d := 99999999
	for k in reach.keys():
		var d := HexUtil.distance(k, target)
		if d < best_d:
			best_d = d
			best = k
	if best_d >= 99999999:
		return []
	return _trace(unit, reach, best)


## Walks the parent chain backwards, dropping the hex the unit already stands on.
func _trace(unit: Unit, reach: Dictionary, target: Vector3i) -> Array:
	var path: Array = []
	var cur: Vector3i = target
	var guard := 0
	while cur != unit.coord and reach.has(cur) and guard < 4096:
		guard += 1
		path.append(cur)
		cur = reach[cur]["from"]
	path.reverse()
	return path


## Plans a route from where `unit` stands to `goal` over several turns: the
## hexes it would cross and the turn number each one falls on (turn 1 is the
## turn being played). Movement points refresh every turn, so the first turn
## uses whatever the unit has left and later turns use its full allowance.
##
## Returns {ok, hexes, turn_of_hex, turns, cost, text}.
func plan_path(unit: Unit, goal: Vector3i) -> Dictionary:
	var out := {
		"ok": false, "hexes": [], "turn_of_hex": {}, "turns": 0, "cost": 0, "text": "",
	}
	if not tiles.has(goal):
		out["text"] = "That hex is off the map."
		return out
	if not tiles[goal].is_passable():
		out["text"] = "%s cannot be entered." % tiles[goal].terrain_name()
		return out
	if goal == unit.coord:
		out["ok"] = true
		out["turns"] = 0
		out["text"] = "The unit is already on that hex."
		return out

	var hexes: Array = [unit.coord]
	var turn_of := {unit.coord: 0}
	var cost := 0
	var origin := unit.coord
	var budget := maxi(0, unit.moves_left)
	var holding := 0
	for _turn in range(PLAN_MAX_TURNS):
		var map := _reach_map(unit, origin, budget)
		var costs: Dictionary = map["costs"]
		# The leg planned here happens on the turn after the one that brought the
		# unit to `origin`.
		var turns := _planned_turn(origin, turn_of) + 1
		if budget <= 0:
			# Nothing to spend this turn: the unit holds where it is and the plan
			# starts on the next one.
			holding += 1
			if holding > 2:
				break
			turn_of[origin] = turns
			budget = maxi(1, unit.max_moves)
			continue
		if costs.has(goal):
			for step in _trace_map(map, origin, goal):
				hexes.append(step)
				turn_of[step] = turns
			cost += int(costs[goal])
			out["ok"] = true
			out["turns"] = turns
			out["hexes"] = hexes
			out["turn_of_hex"] = turn_of
			out["cost"] = cost
			out["text"] = "%s" % tiles[goal].terrain_name()
			return out
		# Out of reach this turn: march to the hex that is closest to the goal.
		var best := origin
		var best_distance := HexUtil.distance(origin, goal)
		for k in costs.keys():
			var d := HexUtil.distance(k, goal)
			if d < best_distance:
				best_distance = d
				best = k
		if best == origin:
			break
		var chain := _trace_map(map, origin, best)
		for step in chain:
			hexes.append(step)
			turn_of[step] = turns
		origin = best
		budget = unit.max_moves
		cost += int(costs[best])
	out["hexes"] = hexes
	out["turn_of_hex"] = turn_of
	out["turns"] = 0
	out["cost"] = cost
	out["text"] = "No route to there within %d turns." % PLAN_MAX_TURNS
	return out


## Turn number the unit will stand on after the leg that ended at `coord`
## (0 while it is still where it started).
func _planned_turn(coord: Vector3i, turn_of: Dictionary) -> int:
	return int(turn_of.get(coord, 0))


## Same walk as _trace(), but over a raw {"costs", "parents"} map from _reach_map.
func _trace_map(map: Dictionary, origin: Vector3i, target: Vector3i) -> Array:
	var parents: Dictionary = map["parents"]
	var path: Array = []
	var cur: Vector3i = target
	var guard := 0
	while cur != origin and parents.has(cur) and guard < 4096:
		guard += 1
		path.append(cur)
		cur = parents[cur]
	path.reverse()
	return path


## Walks a unit along `path` until movement points run out.
func move_unit(unit: Unit, path: Array) -> int:
	var steps := 0
	for step in path:
		if not tiles.has(step) or unit.moves_left <= 0:
			break
		var cost: int = tiles[step].move_cost()
		if cost <= 0 or cost > unit.moves_left:
			break
		var occ := unit_at(step)
		if occ != null and occ.id != unit.id:
			break
		unit.coord = step
		unit.moves_left -= cost
		steps += 1
	if steps > 0:
		refresh_visibility()
		state_changed.emit()
	return steps


# ---------------------------------------------------------------- combat ----

func can_attack(attacker: Unit, target: Vector3i) -> bool:
	if finished or attacker == null or not attacker.is_alive():
		return false
	if attacker.owner_id != current_player:
		return false
	if attacker.acted or attacker.attack_power() <= 0:
		return false
	if not tiles.has(target):
		return false
	var d_unit := unit_at(target)
	if d_unit != null:
		return d_unit.owner_id != attacker.owner_id and HexUtil.distance(attacker.coord, target) == 1
	var city := city_at(target)
	if city != null:
		return city.owner_id != attacker.owner_id and HexUtil.distance(attacker.coord, target) <= 2
	return false


func attack(attacker: Unit, target: Vector3i) -> Dictionary:
	var out := {"ok": false, "text": ""}
	if not can_attack(attacker, target):
		out["text"] = "Cannot attack there."
		return out
	var t: Tile = tiles[target]
	var defender_unit := unit_at(target)
	var defender_city: City = city_at(target)
	var raw := attacker.attack_power() * (0.55 + 0.45 * float(attacker.hp) / float(attacker.max_hp))
	raw *= rng.randf_range(0.85, 1.15)
	if defender_unit != null:
		var dmg := maxi(1, int(round(raw)) - t.defense_bonus())
		defender_unit.hp -= dmg
		var counter := 0
		if defender_unit.is_alive() and defender_unit.attack_power() > 0:
			counter = maxi(1, int(round(defender_unit.attack_power() * 0.5 * float(defender_unit.hp) / float(defender_unit.max_hp))) - t.defense_bonus())
			attacker.hp -= counter
		out["text"] = "%s hits %s for %d" % [attacker.name(), defender_unit.name(), dmg]
		if counter > 0:
			out["text"] += " (%d back)" % counter
		if not defender_unit.is_alive():
			_log("%s's %s is destroyed near %s" % [player(defender_unit.owner_id).display_name, defender_unit.name(), t.coord])
			units.erase(defender_unit)
			if HexUtil.distance(attacker.coord, target) == 1 and t.is_passable():
				var cost := t.move_cost()
				if attacker.moves_left >= cost:
					attacker.coord = target
					attacker.moves_left -= cost
					out["ok"] = true
					out["move"] = true
		if not attacker.is_alive():
			units.erase(attacker)
			_log("%s's %s falls in battle" % [player(attacker.owner_id).display_name, attacker.name()])
	elif defender_city != null:
		var dmg := maxi(1, int(round(raw)) - defender_city.defense() / 4)
		defender_city.hp -= dmg
		out["text"] = "%s storms %s for %d" % [attacker.name(), defender_city.city_name, dmg]
		var wall := maxi(2, defender_city.defense() / 3)
		attacker.hp -= wall
		out["text"] += " (%d wall damage)" % wall
		if defender_city.hp <= 0:
			_capture_city(defender_city, attacker.owner_id)
			out["ok"] = true
			out["capture"] = true
		if not attacker.is_alive():
			units.erase(attacker)
	else:
		out["text"] = "Nothing to attack there."
	attacker.acted = true
	refresh_visibility()
	_check_victory()
	state_changed.emit()
	return out


func _capture_city(city: City, new_owner: int) -> void:
	city.owner_id = new_owner
	city.hp = maxi(1, city.max_hp / 2)
	city.population = maxi(1, city.population - 1)
	city.production = 0
	city.building = ""
	_recompute_borders()
	_log("%s captures %s!" % [player(new_owner).display_name, city.city_name])


# ----------------------------------------------------------------- cities ----

func found_city(unit: Unit) -> Dictionary:
	var out := {"ok": false, "text": ""}
	if not unit.is_settler():
		out["text"] = "Only a settler can found a city."
		return out
	if not _city_spot_valid(unit.coord, unit.owner_id, 3):
		out["text"] = "Too close to another city."
		return out
	var city := _found_city_at(unit.coord, unit.owner_id, _next_city_name(unit.owner_id))
	if city == null:
		out["text"] = "No room to settle here."
		return out
	units.erase(unit)
	unit.moves_left = 0
	_recompute_borders()
	out["ok"] = true
	out["city"] = city
	out["text"] = "%s founded by %s." % [city.city_name, player(unit.owner_id).display_name]
	_log(out["text"])
	refresh_visibility()
	state_changed.emit()
	return out


func _found_city_at(c: Vector3i, owner_id: int, city_name: String) -> City:
	if not tiles.has(c) or not tiles[c].is_passable():
		return null
	if city_at(c) != null:
		return null
	var city := City.new()
	city.id = _next_id
	_next_id += 1
	city.coord = c
	city.owner_id = owner_id
	city.city_name = city_name
	city.setup()
	city.population = 1
	city.founded_turn = turn
	cities.append(city)
	_recompute_borders()
	return city


func _next_city_name(owner_id: int) -> String:
	return GameData.next_city_name(cities_of(owner_id).size())


func work_radius() -> int:
	return GameData.rule_int("city_work_radius", 2)


func work_slots() -> int:
	return GameData.rule_int("city_work_slots", 3)


func _city_spot_valid(c: Vector3i, _owner_id: int, min_dist: int) -> bool:
	if not tiles.has(c) or not tiles[c].is_passable():
		return false
	if city_at(c) != null:
		return false
	for other in cities:
		if HexUtil.distance(other.coord, c) < min_dist:
			return false
	return true


func _recompute_borders() -> void:
	for c in tiles.keys():
		tiles[c].owner_id = -1
	for city in cities:
		for c in HexUtil.area(city.coord, work_radius()):
			if tiles.has(c) and tiles[c].owner_id == -1:
				tiles[c].owner_id = city.owner_id


## Best tiles worked by a city: its own hex plus the richest free neighbours.
func city_work_tiles(city: City) -> Array:
	var out: Array = [tiles[city.coord]]
	var candidates: Array = []
	for c in HexUtil.area(city.coord, work_radius()):
		if c == city.coord or not tiles.has(c):
			continue
		var t: Tile = tiles[c]
		if city_at(c) != null:
			continue
		if t.is_water() and t.terrain != "coast":
			continue
		if t.owner_id != -1 and t.owner_id != city.owner_id:
			continue
		candidates.append(t)
	candidates.sort_custom(func(a, b): return _yield_value(b) > _yield_value(a))
	for t in candidates:
		if out.size() >= work_slots() + 1:
			break
		out.append(t)
	return out


func _yield_value(t: Tile, player_id: int = -1) -> int:
	var y := tile_yields(t, player_id)
	return int(y[0]) + int(y[1]) + int(y[2])


## Tile yields with the owning player's technology bonuses applied.
func tile_yields(t: Tile, player_id: int = -1) -> Array:
	var base := t.yields()
	if player_id < 0:
		var owner := city_at(t.coord)
		player_id = owner.owner_id if owner != null else -1
	if player_id < 0:
		return base
	var bonus: Dictionary = player(player_id).tech_bonus()
	var out := [int(base[0]), int(base[1]), int(base[2])]
	for i in 3:
		var key := "%s|%s" % [t.terrain, ["food", "production", "gold"][i]]
		out[i] += int(bonus.get(key, 0))
	return out


func city_income(city: City) -> Dictionary:
	var food := 0
	var prod := 0
	var gold := 0
	for t in city_work_tiles(city):
		var y: Array = tile_yields(t, city.owner_id)
		food += int(y[0])
		prod += int(y[1])
		gold += int(y[2])
	# Every city trades, digs and studies a little on its own.
	food += GameData.rule_int("city_base_food", 1)
	prod += GameData.rule_int("city_base_production", 1)
	gold += GameData.rule_int("city_base_gold", 1) + city.population
	return {"food": food, "production": prod, "gold": gold, "science": city_science(city)}


## Research points a city banks each turn.
func city_science(city: City) -> int:
	return GameData.rule_int("city_science", 2) + city.population





func _produce_city(city: City) -> void:
	var income := city_income(city)
	player(city.owner_id).gold += int(income["gold"])
	city.food += int(income["food"])
	var need := GameData.rule_int("city_food_per_pop", 12) + city.population * 4
	if city.food >= need:
		city.food -= need
		city.population += 1
		_log("%s grows to size %d." % [city.city_name, city.population])
	city.production += int(income["production"])
	if city.building == "":
		# Idle hammers are banked, but capped so the number stays meaningful.
		city.production = mini(city.production, 3 * _max_unit_cost())
		return
	if not GameData.unit_available(city.building, player(city.owner_id).researched):
		city.building = ""
		return
	var cost := GameData.unit_cost(city.building)
	if city.production >= cost:
		city.production -= cost
		var u := _spawn_unit_at(city.coord, city.building, city.owner_id)
		if u != null:
			_log("%s finishes a %s." % [city.city_name, u.name()])
			city.building = ""
		else:
			city.production = cost


## Places a new unit on the hex or a free neighbour.
func _spawn_unit_at(c: Vector3i, type: String, owner_id: int) -> Unit:
	var target := c
	if unit_at(target) != null or city_at(target) != null:
		target = Vector3i.ZERO
		var found := false
		for n in HexUtil.neighbors(c):
			if not tiles.has(n) or not tiles[n].is_passable():
				continue
			if unit_at(n) != null or city_at(n) != null:
				continue
			target = n
			found = true
			break
		if not found:
			return null
	var u := Unit.new()
	u.id = _next_id
	_next_id += 1
	u.type = type
	u.owner_id = owner_id
	u.coord = target
	u.max_hp = int(GameData.unit_entry(type).get("hp", 50))
	u.hp = u.max_hp
	u.max_moves = int(GameData.unit_entry(type).get("move", 2))
	u.moves_left = u.max_moves
	units.append(u)
	return u


func set_production(city: City, type: String) -> Dictionary:
	if city.owner_id != current_player:
		return {"ok": false, "text": "Not your turn."}
	if not GameData.unit_available(type, player(city.owner_id).researched):
		return {"ok": false, "text": "%s needs %s." % [GameData.unit_name(type), _missing_tech(type)]}
	city.building = type
	return {"ok": true, "text": "%s is training a %s." % [city.city_name, GameData.unit_name(type)]}


func can_buy(city: City, type: String) -> bool:
	return player(city.owner_id).gold >= GameData.unit_cost(type) * 2 \
		and GameData.unit_available(type, player(city.owner_id).researched)


func buy_unit(city: City, type: String) -> Dictionary:
	var price := GameData.unit_cost(type) * 2
	if not can_buy(city, type):
		return {"ok": false, "text": "Not enough gold."}
	var u := _spawn_unit_at(city.coord, type, city.owner_id)
	if u == null:
		return {"ok": false, "text": "No room in the city."}
	player(city.owner_id).gold -= price
	u.moves_left = 0
	return {"ok": true, "text": "%s bought for %d gold." % [u.name(), price]}


# ------------------------------------------------------------------ turns ----

func end_turn() -> void:
	if finished:
		return
	_produce_for(current_player)
	_check_victory()
	if finished:
		return
	current_player = (current_player + 1) % players.size()
	if current_player == 0:
		turn += 1
		if turn > max_turns():
			_varictory_on_points()
			return
	refresh_visibility()
	_start_turn(current_player)


func _produce_for(player_id: int) -> void:
	for c in cities_of(player_id).duplicate():
		_produce_city(c)


func max_turns() -> int:
	return GameData.rule_int("max_turns", MAX_TURNS)


func _max_unit_cost() -> int:
	var worst := 0
	for type in GameData.units.keys():
		worst = maxi(worst, GameData.unit_cost(type))
	return worst


func _start_turn(player_id: int) -> void:
	_bank_science(player_id)
	for u in units_of(player_id):
		u.refresh_turn()
		# Units mend faster inside their own borders or on a friendly city.
		var t: Tile = tiles.get(u.coord, null)
		var home := city_at(u.coord)
		if home != null and home.owner_id == player_id:
			u.heal(25)
		elif t != null and t.owner_id == player_id:
			u.heal(10)
	_log("Turn %d - %s (%d gold)." % [turn, player(player_id).display_name, player(player_id).gold])
	state_changed.emit()
	turn_started.emit(player_id)


func _check_victory() -> void:
	if finished:
		return
	for p in players:
		if p.eliminated:
			continue
		if cities_of(p.id).is_empty() and units_of(p.id).is_empty():
			p.eliminated = true
			_log("%s has been eliminated!" % p.display_name)
	var alive := alive_players()
	if alive.size() <= 1 and players.size() > 1:
		finished = true
		winner_id = alive[0].id if not alive.is_empty() else -1
		_log("Victory! %s controls the world." % (player(winner_id).display_name if winner_id >= 0 else "Nobody"))
		game_finished.emit(winner_id)


func _varictory_on_points() -> void:
	var best_id := -1
	var best_score := -1
	for p in players:
		if p.eliminated:
			continue
		var s := score(p.id)
		if s > best_score:
			best_score = s
			best_id = p.id
	finished = true
	winner_id = best_id
	_log("Time runs out - %s wins on points with %d." % [player(best_id).display_name, best_score])
	game_finished.emit(winner_id)
	state_changed.emit()


# ------------------------------------------------------------- research ----

## Adds every city's science to the player's bank and completes techs.
func _bank_science(player_id: int) -> void:
	var p := player(player_id)
	for c in cities_of(player_id):
		p.science += city_science(c)
	while p.current_tech != "" and p.science >= GameData.tech_cost(p.current_tech):
		p.science -= GameData.tech_cost(p.current_tech)
		_finish_tech(p, p.current_tech)


func _finish_tech(p: Player, tech_id: String) -> void:
	p.researched.append(tech_id)
	p.current_tech = ""
	p._bonus = {}
	var unlocks := GameData.tech_unlocked_units(tech_id)
	var text := "%s researches %s." % [p.display_name, GameData.tech_name(tech_id)]
	if not unlocks.is_empty():
		var names: Array[String] = []
		for u in unlocks:
			names.append(GameData.unit_name(u))
		text += " Unlocked: %s." % ", ".join(names)
	_log(text)


## Starts researching `tech_id` for `player_id`.
func research(player_id: int, tech_id: String) -> Dictionary:
	var p := player(player_id)
	if p == null:
		return {"ok": false, "text": "No such empire."}
	if p.knows_tech(tech_id):
		return {"ok": false, "text": "%s is already known." % GameData.tech_name(tech_id)}
	if not GameData.tech_available(tech_id, p.researched):
		return {"ok": false, "text": "%s is not available yet." % GameData.tech_name(tech_id)}
	p.current_tech = tech_id
	if player_id == current_player:
		state_changed.emit()
	return {"ok": true, "text": "%s now studies %s (%d science)." % [p.display_name, GameData.tech_name(tech_id), GameData.tech_cost(tech_id)]}


## Research progress of a player as {current, cost, name}.
func research_progress(player_id: int) -> Dictionary:
	var p := player(player_id)
	if p.current_tech == "":
		return {"current": p.science, "cost": 0, "name": "nothing"}
	return {
		"current": p.science,
		"cost": GameData.tech_cost(p.current_tech),
		"name": GameData.tech_name(p.current_tech),
	}


## First unmet prerequisite of a unit, or "" when the unit is available.
func _missing_tech(unit_id: String) -> String:
	for req in GameData.unit_entry(unit_id).get("requires", []):
		if not player(current_player).knows_tech(req):
			return GameData.tech_name(req)
	return ""


# -------------------------------------------------------------------- AI ----

func ai_take_turn() -> int:
	var pid := current_player
	if not is_ai_turn():
		return 0
	var actions := 0
	var p := player(pid)
	if p.current_tech == "" and not GameData.researchable_ids(p.researched).is_empty():
		research(pid, GameData.researchable_ids(p.researched)[0])
		actions += 1
	for c in cities_of(pid):
		if c.building == "":
			var pick := _ai_choose_build(c)
			if pick != "":
				c.building = pick
				actions += 1
	for u in units_of(pid).duplicate():
		if not u.is_alive():
			continue
		actions += _ai_unit_action(u)
	actions += _ai_spend_gold(pid)
	if actions > 0:
		state_changed.emit()
	return actions


## Rich empires raise extra levies instead of letting gold rot in the vault.
func _ai_spend_gold(pid: int) -> int:
	var p := player(pid)
	var spent := 0
	for c in cities_of(pid):
		if p.gold < 250 or units_of(pid).size() >= AI_UNIT_CAP:
			break
		var pick := "warrior" if rng.randf() < 0.75 else "spearman"
		if not GameData.unit_available(pick, player(pid).researched):
			pick = "warrior"
		var res := buy_unit(c, pick)
		if res["ok"]:
			spent += 1
	return spent


const AI_UNIT_CAP := 12
const AI_CITY_CAP := 6


func _ai_choose_build(city: City) -> String:
	var my_units := units_of(city.owner_id)
	var settlers := 0
	for u in my_units:
		if u.is_settler():
			settlers += 1
	if cities_of(city.owner_id).size() < 3 and settlers < 2:
		return "settler"
	if my_units.size() >= AI_UNIT_CAP:
		# Keep the hammer banked instead of stacking the world with spears.
		return "settler" if cities_of(city.owner_id).size() < AI_CITY_CAP and settlers == 0 else ""
	if my_units.size() < 4:
		return "warrior" if rng.randf() < 0.7 else "scout"
	return "spearman" if (rng.randf() < 0.4 and GameData.unit_available("spearman", player(city.owner_id).researched)) else "warrior"


func _ai_unit_action(unit: Unit) -> int:
	if unit.is_settler():
		return _ai_settler(unit)
	if unit.type == "scout":
		return _ai_scout(unit)
	return _ai_military(unit)


func _ai_settler(unit: Unit) -> int:
	var pid := unit.owner_id
	if cities_of(pid).size() < AI_CITY_CAP and _city_spot_valid(unit.coord, pid, 4):
		return 1 if found_city(unit)["ok"] else 0
	var target := _best_settle_spot(unit)
	if target == Vector3i.ZERO:
		return 0
	var path := approach_path(unit, target)
	if path.is_empty():
		return 0
	move_unit(unit, path)
	return 1


func _best_settle_spot(unit: Unit) -> Vector3i:
	var best := Vector3i.ZERO
	var best_score := -1.0
	for c in tiles.keys():
		var t: Tile = tiles[c]
		if not t.is_passable():
			continue
		if not _city_spot_valid(c, unit.owner_id, 4):
			continue
		var score := float(_yield_value(t)) - float(HexUtil.distance(unit.coord, c)) * 0.25
		if score > best_score:
			best_score = score
			best = c
	return best


func _ai_scout(unit: Unit) -> int:
	var target := Vector3i.ZERO
	var best := -1.0
	var p := player(unit.owner_id)
	for c in tiles.keys():
		var t: Tile = tiles[c]
		if not t.is_passable():
			continue
		if unit_at(c) != null or city_at(c) != null:
			continue
		var unknown := 0.0
		if p.visibility(c) != GameData.Vis.VISIBLE:
			unknown = 3.0
		var lonely := float(HexUtil.distance(unit.coord, c)) * 0.4
		var score := unknown + lonely + rng.randf()
		if score > best:
			best = score
			target = c
	var path := approach_path(unit, target)
	if path.is_empty():
		return 0
	move_unit(unit, path)
	return 1


func _ai_military(unit: Unit) -> int:
	var pid := unit.owner_id
	var p := player(pid)
	var prey: Vector3i = Vector3i.ZERO
	var best := 999999
	for u in units:
		if not u.is_alive() or u.owner_id == pid or not p.is_visible(u.coord):
			continue
		var d := HexUtil.distance(unit.coord, u.coord)
		if d < best:
			best = d
			prey = u.coord
	for c in cities:
		if not c.is_alive() or c.owner_id == pid or not p.is_visible(c.coord):
			continue
		var d := HexUtil.distance(unit.coord, c.coord)
		if d < best:
			best = d
			prey = c.coord
	if prey != Vector3i.ZERO:
		if HexUtil.distance(unit.coord, prey) <= 2 and (unit.attack_power() > 0):
			var res := attack(unit, prey)
			return 1 if res["ok"] else 0
		var step := _step_toward(unit, prey)
		if step != Vector3i.ZERO:
			move_unit(unit, [step])
			if unit.attack_power() > 0 and HexUtil.distance(unit.coord, prey) <= 2:
				attack(unit, prey)
			return 1
	# Nothing in sight: press on toward the nearest enemy city we remember.
	var memory := _nearest_known_city(unit)
	if memory != Vector3i.ZERO:
		var march := approach_path(unit, memory)
		if not march.is_empty():
			move_unit(unit, march)
			return 1
	# Otherwise sweep the fog.
	var target := Vector3i.ZERO
	var best_score := -1.0
	for c in tiles.keys():
		var t: Tile = tiles[c]
		if not t.is_passable() or unit_at(c) != null:
			continue
		var score := 0.0
		if p.visibility(c) != GameData.Vis.VISIBLE:
			score += 4.0
		score -= float(HexUtil.distance(unit.coord, c)) * 0.15
		score += rng.randf() * 0.5
		if score > best_score:
			best_score = score
			target = c
	var path := approach_path(unit, target)
	if path.is_empty():
		return 0
	move_unit(unit, path)
	return 1


## Closest enemy city this empire has ever scouted, or ZERO if it knows none.
func _nearest_known_city(unit: Unit) -> Vector3i:
	var p := player(unit.owner_id)
	var best := Vector3i.ZERO
	var best_d := 99999999
	for c in p.known_cities:
		var city := city_at(c)
		if city == null or city.owner_id == unit.owner_id:
			continue
		var d := HexUtil.distance(unit.coord, c)
		if d < best_d:
			best_d = d
			best = c
	return best


func _step_toward(unit: Unit, target: Vector3i) -> Vector3i:
	var best := Vector3i.ZERO
	var best_dist := HexUtil.distance(unit.coord, target)
	for n in HexUtil.neighbors(unit.coord):
		if not tiles.has(n) or not tiles[n].is_passable():
			continue
		if unit_at(n) != null:
			continue
		var d := HexUtil.distance(n, target)
		if d < best_dist:
			best_dist = d
			best = n
	return best


# ------------------------------------------------------------------- misc ----

func _log(text: String) -> void:
	history.append(text)
	if history.size() > 200:
		history.pop_front()
	log_message.emit(text)


func score(player_id: int) -> int:
	var s := cities_of(player_id).size() * 120
	for c in cities_of(player_id):
		s += c.population * 25
	s += units_of(player_id).size() * 18
	s += player(player_id).gold
	return s
