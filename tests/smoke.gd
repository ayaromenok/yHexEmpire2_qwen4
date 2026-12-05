extends SceneTree
## Headless smoke test: plays a few hundred turns of pure game logic and checks
## the invariants that the view relies on. Run with:
##   godot --headless --path . -s res://tests/smoke.gd


func _init() -> void:
	var failures: Array[String] = []
	for seed_value in [1, 7, 1234, 99999]:
		var g := Game.new()
		g.new_game(3, seed_value, Game.MAP_RADIUS)
		_check(g, failures, "seed %d: setup" % seed_value)
		for turn in range(200):
			if g.finished:
				break
			_play_human(g)
			g.end_turn()
			var guard := 0
			while g.is_ai_turn() and guard < 4:
				guard += 1
				g.ai_take_turn()
				g.end_turn()
			_check(g, failures, "seed %d: turn %d" % [seed_value, g.turn])
			if g.turn % 50 == 0:
				for p in g.players:
					print("    t%-4d %-8s cities %d units %d gold %d pop %d" % [
						g.turn, p.display_name, g.cities_of(p.id).size(), g.units_of(p.id).size(),
						p.gold, _population(g, p.id)])
		print("seed %-6d -> turn %3d | players %d alive %d | cities %d | units %d | finished %s" % [
			seed_value, g.turn, g.players.size(), g.alive_players().size(), g.cities.size(), g.units.size(), g.finished,
		])

	_check_mechanics(failures)
	_check_tech_tree(failures)
	_check_hex_math(failures)

	if failures.is_empty():
		print("SMOKE TEST PASSED")
		quit(0)
	else:
		print("SMOKE TEST FAILED:")
		for f in failures:
			print("  - " + f)
		quit(1)


## Targeted checks of the four X's: explore, expand, exploit, exterminate.
func _check_mechanics(failures: Array[String]) -> void:
	var g := Game.new()
	g.new_game(2, 4242, Game.MAP_RADIUS)

	# -- explore: fog starts hidden and opens up around units.
	var hidden := 0
	for c in g.tiles.keys():
		if not g.player(0).is_explored(c):
			hidden += 1
	if hidden < g.tiles.size() / 2:
		failures.append("mechanics: fog of war reveals too much at start (%d/%d)" % [hidden, g.tiles.size()])
	var scout = g.units_of(0).filter(func(u): return u.type == "scout")[0]
	var seen_before := 0
	for c in g.tiles.keys():
		if g.player(0).is_visible(c):
			seen_before += 1
	scout.coord = _best_open_spot(g, scout.coord, 8)
	g.refresh_visibility()
	var seen_after := 0
	for c in g.tiles.keys():
		if g.player(0).is_visible(c):
			seen_after += 1
	if seen_after <= seen_before:
		failures.append("mechanics: moving a scout revealed nothing")

	# -- expand: a settler founds a city and claims its borders.
	var settler: Unit = null
	for u in g.units_of(0):
		if u.is_settler():
			settler = u
	var spot := _best_open_spot(g, settler.coord, 6)
	settler.coord = spot
	var res := g.found_city(settler)
	if not res["ok"]:
		failures.append("mechanics: settler could not found a city: %s" % res["text"])
	else:
		var city: City = res["city"]
		if g.city_at(spot) != city:
			failures.append("mechanics: new city is not registered on its hex")
		if g.tile_at(spot).owner_id != 0:
			failures.append("mechanics: new city did not claim its home hex")
		if g.unit_at(spot) != null:
			failures.append("mechanics: the settler survived founding a city")

	# -- exploit: cities yield resources and finish production.
	var city2: City = g.cities_of(0)[0]
	city2.building = "scout"
	city2.production = 0
	var units_before := g.units_of(0).size()
	for i in 30:
		g.current_player = 0
		g._produce_city(city2)
	if g.units_of(0).size() <= units_before:
		failures.append("mechanics: city finished no unit after 30 production turns")
	var income := g.city_income(city2)
	if income["food"] <= 0 or income["production"] <= 0 or income["gold"] <= 0:
		failures.append("mechanics: city income is empty: %s" % income)

	# -- exterminate: adjacent combat damages, kills, and can take a city.
	var attacker := _make_unit(g, "spearman", 0, _free_neighbour(g, city2.coord))
	var defender := _make_unit(g, "warrior", 1, _free_neighbour(g, attacker.coord))
	if attacker == null or defender == null:
		failures.append("mechanics: could not stage a combat test")
	else:
		g.current_player = 0
		attacker.moves_left = attacker.max_moves
		attacker.acted = false
		var hp_before := defender.hp
		var hit := g.attack(attacker, defender.coord)
		if not hit["text"].contains("hits"):
			failures.append("mechanics: attack did nothing: %s" % hit["text"])
		if defender.hp >= hp_before:
			failures.append("mechanics: defender took no damage")

		var enemy_city: City = g.cities_of(1)[0]
		var siege := _make_unit(g, "spearman", 0, _free_neighbour(g, enemy_city.coord))
		if siege != null:
			g.current_player = 0
			siege.acted = false
			siege.moves_left = siege.max_moves
			for i in 20:
				if not enemy_city.is_alive() or enemy_city.owner_id == 0:
					break
				siege.acted = false
				siege.hp = siege.max_hp
				g.attack(siege, enemy_city.coord)
			if enemy_city.owner_id != 0:
				failures.append("mechanics: could not capture a city in 20 sieges")
			elif g.tile_at(enemy_city.coord).owner_id != 0:
				failures.append("mechanics: captured city kept its old borders")


## Research gates units and improves yields, both driven by assets/*.yaml.
func _check_tech_tree(failures: Array[String]) -> void:
	GameData.ensure_loaded()
	if GameData.units.is_empty() or GameData.techs.is_empty() or GameData.terrain.is_empty():
		failures.append("assets: nothing loaded from the YAML asset files")
		return
	if GameData.player_colors.is_empty() or GameData.starting_units.is_empty():
		failures.append("assets: game.yaml rules are missing")

	var g := Game.new()
	g.new_game(2, 31337, 8)

	# A gated unit cannot be produced before its technology.
	var gated := ""
	for id in GameData.units.keys():
		if not GameData.unit_entry(id).get("requires", []).is_empty():
			gated = id
			break
	if gated == "":
		failures.append("assets: no unit is gated behind a technology")
	else:
		if GameData.unit_available(gated, []):
			failures.append("assets: %s should be locked at the start" % gated)
		var req: String = GameData.unit_entry(gated)["requires"][0]
		var city: City = g.cities_of(0)[0]
		if g.set_production(city, gated)["ok"]:
			failures.append("mechanics: locked unit %s could be trained" % gated)
		_research_chain(g, 0, req)
		if not g.player(0).knows_tech(req):
			failures.append("mechanics: research did not complete %s" % req)
		elif not GameData.unit_available(gated, g.player(0).researched):
			failures.append("mechanics: %s is still locked after %s" % [gated, req])

	# Tech yield bonuses change what a tile is worth.
	var tech_id := ""
	var bonus_entry: Dictionary = {}
	for id in GameData.techs.keys():
		var list: Array = GameData.tech_entry(id).get("bonus", [])
		if not list.is_empty():
			tech_id = id
			bonus_entry = list[0]
			break
	if bonus_entry.is_empty():
		failures.append("assets: no technology grants a yield bonus")
	else:
		var terrain_id := str(bonus_entry["terrain"])
		var index: int = ["food", "production", "gold"].find(str(bonus_entry["yield"]))
		var tile: Tile = null
		for c in g.tiles.keys():
			if g.tiles[c].terrain == terrain_id:
				tile = g.tiles[c]
				break
		if tile == null:
			failures.append("assets: tech bonus targets terrain %s which the map lacks" % terrain_id)
		else:
			var before: Array = g.tile_yields(tile, 0)
			g.player(0).researched.append(tech_id)
			g.player(0)._bonus = {}
			var after: Array = g.tile_yields(tile, 0)
			if index >= 0 and after[index] <= before[index]:
				failures.append("mechanics: %s did not raise the %s yield of %s" % [tech_id, bonus_entry["yield"], terrain_id])

	# The tree must be internally consistent.
	for id in GameData.techs.keys():
		for req in GameData.tech_entry(id).get("requires", []):
			if not GameData.techs.has(req):
				failures.append("assets: tech %s requires missing tech %s" % [id, req])
	# Science flows from cities into research.
	var p := g.player(0)
	p.current_tech = GameData.researchable_ids(p.researched)[0]
	var cost := GameData.tech_cost(p.current_tech)
	p.science = 0
	for c in g.cities_of(0):
		p.science += g.city_science(c)
	if p.science <= 0:
		failures.append("mechanics: cities bank no science")
	if cost <= 0:
		failures.append("assets: techs have no cost")


## Walks the prerequisites of `tech_id` and researches them through the real
## game API (queue the tech, bank enough science, let the turn tick finish it).
func _research_chain(g: Game, pid: int, tech_id: String) -> void:
	if tech_id == "" or g.player(pid).knows_tech(tech_id):
		return
	for req in GameData.tech_entry(tech_id).get("requires", []):
		_research_chain(g, pid, str(req))
	if g.research(pid, tech_id)["ok"]:
		g.player(pid).science = GameData.tech_cost(tech_id)
		g._bank_science(pid)


func _best_open_spot(g: Game, from: Vector3i, min_dist: int) -> Vector3i:
	var best := from
	var best_d := -1
	for c in g.tiles.keys():
		if not g.tiles[c].is_passable() or g.unit_at(c) != null:
			continue
		var d := HexUtil.distance(c, from)
		if d >= min_dist and d > best_d:
			var clear := true
			for other in g.cities:
				if HexUtil.distance(other.coord, c) < 5:
					clear = false
			if clear:
				best_d = d
				best = c
	return best


func _free_neighbour(g: Game, c: Vector3i) -> Vector3i:
	for n in HexUtil.neighbors(c):
		if g.tiles.has(n) and g.tiles[n].is_passable() and g.unit_at(n) == null and g.city_at(n) == null:
			return n
	return c


func _make_unit(g: Game, type: String, owner_id: int, coord: Vector3i) -> Unit:
	var u := Unit.new()
	u.id = 9000 + g.units.size()
	u.type = type
	u.owner_id = owner_id
	u.coord = coord
	u.max_hp = int(GameData.unit_entry(type).get("hp", 50))
	u.hp = u.max_hp
	u.max_moves = int(GameData.unit_entry(type).get("move", 2))
	u.moves_left = u.max_moves
	g.units.append(u)
	return u


func _population(g: Game, pid: int) -> int:
	var total := 0
	for c in g.cities_of(pid):
		total += c.population
	return total


## Crude human policy: found cities with settlers, otherwise wander/attack.
func _play_human(g: Game) -> void:
	var settlers := 0
	for u in g.units_of(0):
		if u.is_settler():
			settlers += 1
	for c in g.cities_of(0):
		if c.building == "":
			g.set_production(c, "settler" if settlers < 2 else "warrior")
	for u in g.units_of(0).duplicate():
		if u.is_settler() and g.cities_of(0).size() < 4:
			if g._city_spot_valid(u.coord, 0, 4):
				g.found_city(u)
				continue
		if u.attack_power() > 0:
			var target := _nearest_enemy(g, u)
			if target != Vector3i.ZERO and g.can_attack(u, target):
				g.attack(u, target)
				continue
		var reach := g.reachable(u)
		if reach.is_empty():
			continue
		var keys: Array = reach.keys()
		var best: Vector3i = keys[0]
		var best_score := -1.0
		for k in keys:
			var score := float(g._yield_value(g.tiles[k])) - float(HexUtil.distance(u.coord, k)) * 0.1
			if score > best_score:
				best_score = score
				best = k
		g.move_unit(u, g.path_to(u, best))


func _nearest_enemy(g: Game, u: Unit) -> Vector3i:
	var best := Vector3i.ZERO
	var best_d := 999999
	for other in g.units:
		if not other.is_alive() or other.owner_id == u.owner_id:
			continue
		var d := HexUtil.distance(u.coord, other.coord)
		if d < best_d:
			best_d = d
			best = other.coord
	for c in g.cities:
		if c.owner_id == u.owner_id:
			continue
		var d := HexUtil.distance(u.coord, c.coord)
		if d < best_d:
			best_d = d
			best = c.coord
	return best


func _check(g: Game, failures: Array[String], ctx: String) -> void:
	for u in g.units:
		if not HexUtil.is_valid(u.coord):
			failures.append("%s: unit %d has invalid cube coords" % [ctx, u.id])
		if not g.tiles.has(u.coord):
			failures.append("%s: unit %d outside map at %s" % [ctx, u.id, u.coord])
		elif not g.tiles[u.coord].is_passable():
			failures.append("%s: unit %d stands on impassable %s" % [ctx, u.id, u.coord])
		if u.hp <= 0 or u.hp > u.max_hp:
			failures.append("%s: unit %d has bad hp %d/%d" % [ctx, u.id, u.hp, u.max_hp])
		if u.moves_left < 0 or u.moves_left > u.max_moves:
			failures.append("%s: unit %d has bad moves %d/%d" % [ctx, u.id, u.moves_left, u.max_moves])
	var seen := {}
	for u in g.units:
		if seen.has(u.coord):
			failures.append("%s: two units stacked on %s" % [ctx, u.coord])
		seen[u.coord] = true
	for c in g.cities:
		if not g.tiles.has(c.coord) or g.city_at(c.coord) != c:
			failures.append("%s: city %s has bad placement" % [ctx, c.city_name])
		if c.hp <= 0:
			failures.append("%s: city %s has hp %d" % [ctx, c.city_name, c.hp])
		var income := g.city_income(c)
		if income["production"] < 0 or income["food"] < 0 or income["gold"] < 0:
			failures.append("%s: city %s has negative income" % [ctx, c.city_name])
	for coord in g.tiles.keys():
		var t: Tile = g.tiles[coord]
		if not HexUtil.is_valid(t.coord):
			failures.append("%s: tile with invalid cube coords" % ctx)
		if t.coord.x + t.coord.y + t.coord.z != 0:
			failures.append("%s: cube invariant broken at %s" % [ctx, t.coord])


func _check_hex_math(failures: Array[String]) -> void:
	for q in range(-8, 9):
		for r in range(-8, 9):
			var c := HexUtil.make(q, r)
			if not HexUtil.is_valid(c):
				failures.append("hex math: make() produced an invalid cube coord")
			var back := HexUtil.from_pixel(HexUtil.to_pixel(c))
			if back != c:
				failures.append("hex math: round trip failed for (%d,%d) -> %s" % [q, r, back])
			for d in range(6):
				var n := HexUtil.neighbor(c, d)
				if not HexUtil.is_valid(n):
					failures.append("hex math: neighbour invalid")
				if HexUtil.distance(c, n) != 1:
					failures.append("hex math: neighbour distance != 1")
	if HexUtil.distance(Vector3i.ZERO, HexUtil.make(3, -1)) != 3:
		failures.append("hex math: distance wrong")
	var area := HexUtil.area(Vector3i.ZERO, 2)
	if area.size() != 19:
		failures.append("hex math: area radius 2 has %d cells, expected 19" % area.size())
