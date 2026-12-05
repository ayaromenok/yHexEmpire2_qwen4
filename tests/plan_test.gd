extends SceneTree
## Multi-turn route planning tests: shortest path across turns, the turn count,
## and the invariants the renderer depends on. Run with:
##   godot --headless --path . -s res://tests/plan_test.gd

var failures: Array[String] = []


func _init() -> void:
	_check_flat_route()
	_check_turn_count_grows_with_distance()
	_check_exhausted_unit_waits()
	_check_impassable_goal()
	_check_route_is_walkable()
	_check_planning_is_inert()
	_check_goal_on_self()
	if failures.is_empty():
		print("PLAN TEST PASSED")
		quit(0)
	else:
		print("PLAN TEST FAILED:")
		for f in failures:
			print("  - %s" % f)
		quit(1)


## A flat grass map with no blockers: the plan is the straight line, and the
## turn count is the movement cost divided by the unit's allowance.
func _check_flat_route() -> void:
	var g := _flat_game()
	var unit: Unit = g.units[0]
	var goal := HexUtil.make(6, 0)
	var plan: Dictionary = g.plan_path(unit, goal)
	if not bool(plan["ok"]):
		failures.append("flat: no plan (%s)" % plan["text"])
		return
	var expected_turns := int(ceil(6.0 / float(unit.max_moves)))
	if int(plan["turns"]) != expected_turns:
		failures.append("flat: %d turns planned, expected %d" % [plan["turns"], expected_turns])
	var hexes: Array = plan["hexes"]
	if (hexes[0] as Vector3i) != unit.coord:
		failures.append("flat: the route does not start where the unit stands")
	if (hexes[hexes.size() - 1] as Vector3i) != goal:
		failures.append("flat: the route does not end on the goal")
	if int(plan["cost"]) != 6:
		failures.append("flat: cost %d, expected 6 movement points" % int(plan["cost"]))
	print("  flat 6 hexes, move %d -> %d turns, cost %d" % [unit.max_moves, plan["turns"], plan["cost"]])


## Twice as far means never fewer turns, and never more than the straight line
## would need with full movement points every turn.
func _check_turn_count_grows_with_distance() -> void:
	var g := _flat_game()
	var unit: Unit = g.units[0]
	var previous := 0
	for distance in [2, 4, 6, 8, 10]:
		var plan: Dictionary = g.plan_path(unit, HexUtil.make(distance, 0))
		if not bool(plan["ok"]):
			failures.append("distance %d: no plan" % distance)
			continue
		var turns: int = int(plan["turns"])
		if turns < previous:
			failures.append("distance %d: %d turns is fewer than the %d for a closer hex" % [distance, turns, previous])
		var upper := int(ceil(float(distance) / float(unit.max_moves))) + 1
		if turns > upper:
			failures.append("distance %d: %d turns is more than the %d upper bound" % [distance, turns, upper])
		previous = turns
	print("  turn counts grow monotonically with distance")


## A unit that has already spent its movement waits a turn before the plan
## starts moving it.
func _check_exhausted_unit_waits() -> void:
	var g := _flat_game()
	var unit: Unit = g.units[0]
	var fresh: Dictionary = g.plan_path(unit, HexUtil.make(4, 0))
	unit.moves_left = 0
	var tired: Dictionary = g.plan_path(unit, HexUtil.make(4, 0))
	if int(tired["turns"]) <= int(fresh["turns"]):
		failures.append("exhausted: a unit with no movement planned %d turns, a fresh one %d" % [
			tired["turns"], fresh["turns"]])
	print("  fresh %d turns, exhausted %d turns" % [fresh["turns"], tired["turns"]])


## Water cannot be entered, and neither can a hex off the map.
func _check_impassable_goal() -> void:
	var g := _flat_game()
	var unit: Unit = g.units[0]
	var water := HexUtil.make(2, 0)
	g.tiles[water].terrain = "water"
	var plan: Dictionary = g.plan_path(unit, water)
	if bool(plan["ok"]):
		failures.append("impassable: a plan into water was accepted")
	if str(plan["text"]) == "":
		failures.append("impassable: no explanation given")
	var offmap: Dictionary = g.plan_path(unit, HexUtil.make(99, 99))
	if bool(offmap["ok"]):
		failures.append("impassable: a hex off the map was accepted")


## Every step of the plan must be a legal move: adjacent, on the map, and
## passable - and the turn numbers must never go backwards.
func _check_route_is_walkable() -> void:
	for seed_value in [3, 11, 4242]:
		var g := Game.new()
		g.new_game(2, seed_value)
		var unit: Unit = g.units_of(0)[0]
		var goal := _far_goal(g, unit)
		var plan: Dictionary = g.plan_path(unit, goal)
		if not bool(plan["ok"]):
			continue
		var hexes: Array = plan["hexes"]
		var turn_of: Dictionary = plan["turn_of_hex"]
		var previous_turn := 0
		for i in range(hexes.size()):
			var coord: Vector3i = hexes[i]
			if not g.tiles.has(coord):
				failures.append("walkable: step %d is off the map" % i)
				break
			if not g.tiles[coord].is_passable():
				failures.append("walkable: step %d is %s" % [i, g.tiles[coord].terrain_name()])
			if i > 0:
				var before: Vector3i = hexes[i - 1]
				if not HexUtil.neighbors(before).has(coord):
					failures.append("walkable: step %d is not adjacent to the one before" % i)
			var turn := int(turn_of.get(coord, 0))
			if turn < previous_turn:
				failures.append("walkable: turn numbers go backwards at step %d" % i)
			previous_turn = turn
		if int(turn_of[hexes[hexes.size() - 1]]) != int(plan["turns"]):
			failures.append("walkable: the goal is not marked with the total turn count")


## Planning must not move anything or spend movement points.
func _check_planning_is_inert() -> void:
	var g := _flat_game()
	var unit: Unit = g.units[0]
	var before: Vector3i = unit.coord
	var moves: int = unit.moves_left
	g.plan_path(unit, HexUtil.make(5, 2))
	if unit.coord != before or unit.moves_left != moves:
		failures.append("inert: planning changed the unit")


func _check_goal_on_self() -> void:
	var g := _flat_game()
	var unit: Unit = g.units[0]
	var plan: Dictionary = g.plan_path(unit, unit.coord)
	if not bool(plan["ok"]):
		failures.append("self: planning a route onto the unit's own hex failed")
	elif int(plan["turns"]) != 0:
		failures.append("self: the unit needs %d turns to stand still" % int(plan["turns"]))


# ---------------------------------------------------------------- helpers ----

## A round grass island with one unit at the centre, so distances are exact.
func _flat_game() -> Game:
	var g := Game.new()
	g.new_game(2, 7)
	for coord in g.tiles.keys():
		g.tiles[coord].terrain = "grass"
		g.tiles[coord].resource = ""
	var unit: Unit = g.units_of(0)[0]
	unit.coord = Vector3i.ZERO
	for other in g.units_of(0):
		if other != unit:
			g.units.erase(other)
	for city in g.cities.duplicate():
		g.cities.erase(city)
	g._recompute_borders()
	unit.moves_left = unit.max_moves
	return g


## A passable hex as far from `unit` as the map allows.
func _far_goal(g: Game, unit: Unit) -> Vector3i:
	var best := unit.coord
	var best_d := -1
	for coord in g.tiles.keys():
		if not g.tiles[coord].is_passable():
			continue
		var blocked := false
		for other in g.units:
			if other != unit and other.coord == coord:
				blocked = true
		if blocked:
			continue
		var d := HexUtil.distance(coord, unit.coord)
		if d > best_d:
			best_d = d
			best = coord
	return best
