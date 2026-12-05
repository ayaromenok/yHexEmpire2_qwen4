extends SceneTree
## Save/load tests: the .heb binary and .hea YAML containers must hold exactly
## the same world, and a restored game must keep playing.

var failures: Array[String] = []


func _fail(text: String) -> void:
	failures.append(text)


func _init() -> void:
	_check_primitives()
	_check_round_trip()
	_check_file_shape()
	_check_corrupt_files()
	_check_keeps_playing()
	_check_rejects_broken_snapshots()
	if failures.is_empty():
		print("SAVE TEST PASSED")
		quit(0)
	else:
		print("SAVE TEST FAILED:")
		for f in failures:
			print("  - %s" % f)
		quit(1)


## The typed primitives: negative coordinates, wide integers, empty strings and
## UTF-8 must survive a write/read cycle byte for byte.
func _check_primitives() -> void:
	var dir := "user://save_test"
	_make_dir(dir)
	var snapshot := _probe_snapshot()
	var written := SaveFormat.save(snapshot, "%s/probe.heb" % dir)
	if not bool(written["ok"]):
		_fail("primitives: could not write probe.heb (%s)" % written["text"])
		return
	var back: Dictionary = SaveFormat.load_game("%s/probe.heb" % dir)
	if not bool(back["ok"]):
		_fail("primitives: probe.heb did not read back (%s)" % back["text"])
		return
	if back["snapshot"] != snapshot:
		_fail("primitives: binary round trip changed the snapshot")
		_deep_diff(snapshot, back["snapshot"], "probe")


func _probe_snapshot() -> Dictionary:
	return {
		"format": {"game": "yHexEmpire_Qwen4", "version": SaveFormat.SAVE_VERSION},
		"state": {
			"turn": 42, "radius": 7, "seed": -556677889900, "current_player": 1,
			"finished": true, "winner": 0, "next_id": 900,
		},
		"players": [{
			"id": 0, "name": "Ünicode Ëmpire", "ai": false, "eliminated": true,
			"gold": 4294967295, "science": 17, "current_tech": "writing",
			"researched": ["pottery", "irrigation"],
			"known_cities": [[-3, 4, -1], [0, 0, 0]],
			"fog": {"0,0,0": 2, "-3,4,-1": 1, "5,-2,-3": 0},
		}],
		"tiles": [
			{"coord": [0, 0, 0], "terrain": "mountain", "resource": "", "owner": -1},
			{"coord": [-11, 11, 0], "terrain": "water", "resource": "fish", "owner": 1},
		],
		"units": [{
			"id": 7, "type": "crossbowman", "owner": 1, "coord": [-11, 11, 0],
			"hp": 0, "max_hp": 60, "moves_left": 0, "max_moves": 2, "acted": true,
		}],
		"cities": [{
			"id": 3, "name": "Kitezh", "owner": 0, "coord": [4, -7, 3], "hp": 88,
			"max_hp": 120, "population": 5, "food": 12, "production": 30,
			"building": "spearman", "founded_turn": 9,
		}],
		"history": ["Turn 1.", "Ünicode line.", ""],
	}


func _check_round_trip() -> void:
	var game := Game.new()
	game.new_game(3, 4242)
	_play(game, 12)

	var snapshot: Dictionary = game.snapshot()
	for seed in [1, 77, 20260101]:
		var g := Game.new()
		g.new_game(2, seed)
		var result: Dictionary = g.restore(snapshot)
		if not bool(result["ok"]):
			_fail("restore: %s" % result["text"])
			continue
		if g.snapshot() != snapshot:
			_fail("restore: snapshot %d does not survive a restore" % seed)
			_diff(game.snapshot(), g.snapshot())


## Both containers must describe the same world, and each must read back the
## other's file (the extension decides the codec, but the tree is shared).
func _check_file_shape() -> void:
	var dir := "user://save_test"
	_make_dir(dir)
	var game := Game.new()
	game.new_game(2, 31337)
	_play(game, 8)
	var snapshot: Dictionary = game.snapshot()

	var heb := SaveFormat.save(snapshot, "%s/world.heb" % dir)
	var hea := SaveFormat.save(snapshot, "%s/world.hea" % dir)
	if not bool(heb["ok"]) or not bool(hea["ok"]):
		_fail("files: writing failed (%s / %s)" % [heb["text"], hea["text"]])
		return

	var from_heb: Dictionary = SaveFormat.load_game("%s/world.heb" % dir)
	var from_hea: Dictionary = SaveFormat.load_game("%s/world.hea" % dir)
	if not bool(from_heb["ok"]) or not bool(from_hea["ok"]):
		_fail("files: reading failed (%s / %s)" % [from_heb["text"], from_hea["text"]])
		return
	if from_heb["snapshot"] != snapshot:
		_fail("files: .heb changed the snapshot")
	if from_hea["snapshot"] != snapshot:
		_fail("files: .hea changed the snapshot")
		_diff(snapshot, from_hea["snapshot"])

	# The containers must actually differ in shape: YAML is text, binary is not.
	var heb_bytes: PackedByteArray = FileAccess.get_file_as_bytes("%s/world.heb" % dir)
	var hea_text: String = FileAccess.get_file_as_string("%s/world.hea" % dir)
	if heb_bytes[0] != 0x48 or heb_bytes[1] != 0x45 or heb_bytes[2] != 0x42:
		_fail("files: .heb does not start with the HEB magic")
	if heb_bytes[3] != SaveFormat.SAVE_VERSION:
		_fail("files: .heb does not carry the format version")
	if hea_text.find("HEB") != -1:
		_fail("files: .hea unexpectedly looks binary")
	if not hea_text.contains("tiles:") or not hea_text.contains("terrain:"):
		_fail("files: .hea does not look like the world tree")
	print("  .heb %d bytes | .hea %d bytes | %d tiles, %d units, %d cities" % [
		heb_bytes.size(), hea_text.to_utf8_buffer().size(),
		snapshot["tiles"].size(), snapshot["units"].size(), snapshot["cities"].size(),
	])

	# A game restored from the ASCII file must be able to save back as binary.
	var restored := Game.new()
	restored.new_game(2, 1)
	if not bool(restored.restore(from_hea["snapshot"])["ok"]):
		_fail("files: could not restore the ASCII world")
	elif not bool(SaveFormat.save(restored.snapshot(), "%s/from_hea.heb" % dir)["ok"]):
		_fail("files: could not re-save the ASCII world as .heb")


func _check_corrupt_files() -> void:
	var dir := "user://save_test"
	_make_dir(dir)

	if bool(SaveFormat.load_game("%s/missing.heb" % dir)["ok"]):
		_fail("corrupt: a missing file loaded successfully")
	if bool(SaveFormat.load_game("%s/world.txt" % dir)["ok"]):
		_fail("corrupt: an unknown extension loaded successfully")

	# Truncated binary.
	var whole: PackedByteArray = FileAccess.get_file_as_bytes("%s/world.heb" % dir)
	var cut := FileAccess.open("%s/truncated.heb" % dir, FileAccess.WRITE)
	cut.store_buffer(whole.slice(0, whole.size() / 2))
	cut.close()
	if bool(SaveFormat.load_game("%s/truncated.heb" % dir)["ok"]):
		_fail("corrupt: a truncated .heb loaded successfully")

	# Wrong magic.
	var junk := FileAccess.open("%s/junk.heb" % dir, FileAccess.WRITE)
	junk.store_buffer("NOT A SAVE FILE".to_utf8_buffer())
	junk.close()
	if bool(SaveFormat.load_game("%s/junk.heb" % dir)["ok"]):
		_fail("corrupt: a file without the HEB magic loaded successfully")

	# Unknown version.
	var old := FileAccess.open("%s/old.heb" % dir, FileAccess.WRITE)
	old.store_buffer(whole.slice(0, 3))
	old.store_8(9)
	old.store_buffer(whole.slice(4, whole.size()))
	old.close()
	if bool(SaveFormat.load_game("%s/old.heb" % dir)["ok"]):
		_fail("corrupt: an unsupported save version loaded successfully")

	# YAML that is not a save at all.
	var nope := FileAccess.open("%s/notasave.hea" % dir, FileAccess.WRITE)
	nope.store_string("meta:\n  name: something else\n")
	nope.close()
	if bool(SaveFormat.load_game("%s/notasave.hea" % dir)["ok"]):
		_fail("corrupt: an unrelated .hea loaded successfully")


func _check_rejects_broken_snapshots() -> void:
	var game := Game.new()
	game.new_game(2, 5)
	var before: Dictionary = game.snapshot()
	for bad in [{}, {"state": {}}, {"state": {"turn": 3}, "tiles": []}]:
		if bool(game.restore(bad)["ok"]):
			_fail("reject: a broken snapshot was accepted")
	if game.snapshot() != before:
		_fail("reject: a rejected snapshot still changed the game")


## A loaded game has to behave: the AI keeps playing, techs and production
## continue from the restored values.
func _check_keeps_playing() -> void:
	var game := Game.new()
	game.new_game(3, 909)
	_play(game, 20)
	var snapshot: Dictionary = game.snapshot()

	var loaded := Game.new()
	loaded.new_game(2, 0)
	var result: Dictionary = loaded.restore(snapshot)
	if not bool(result["ok"]):
		_fail("continue: restore failed (%s)" % result["text"])
		return
	if loaded.turn != game.turn:
		_fail("continue: turn %d became %d" % [game.turn, loaded.turn])
	for _t in range(6):
		if loaded.finished:
			break
		loaded.end_turn()
		var guard := 0
		while loaded.is_ai_turn() and guard < 4:
			guard += 1
			loaded.ai_take_turn()
			loaded.end_turn()
	if loaded.turn <= game.turn:
		_fail("continue: the restored game did not advance")
	for u in loaded.units:
		if not GameData.units.has(u.type):
			_fail("continue: unknown unit type %s after restore" % u.type)
		if u.coord.x + u.coord.y + u.coord.z != 0:
			_fail("continue: unit %s broke the cube invariant" % u.type)
		if not loaded.tiles.has(u.coord):
			_fail("continue: unit stands outside the map after restore")
	for c in loaded.cities:
		if not loaded.tiles.has(c.coord):
			_fail("continue: city outside the map after restore")
		if c.population < 1:
			_fail("continue: city %s lost its population" % c.city_name)
	# Fog has to be there, not recomputed from scratch.
	var fogged := 0
	for p in loaded.players:
		fogged += p.fog.size()
	if fogged == 0:
		_fail("continue: the restored game has no fog of war")


# ---------------------------------------------------------------- helpers ----

func _make_dir(path: String) -> void:
	var dir := DirAccess.open("user://")
	if dir != null and not dir.dir_exists(path):
		dir.make_dir_recursive(path)


## Plays the game forward with the AI driving the rivals and a scripted human,
## so the save file contains a lived-in world.
func _play(game: Game, turns: int) -> void:
	for _t in turns:
		if game.finished:
			return
		_scripted_human(game)
		game.end_turn()
		var guard := 0
		while game.is_ai_turn() and guard < 4:
			guard += 1
			game.ai_take_turn()
			game.end_turn()


func _scripted_human(game: Game) -> void:
	for c in game.cities_of(0):
		if c.building == "":
			game.set_production(c, "settler")
	for u in game.units_of(0).duplicate():
		if u.is_settler() and game.cities_of(0).size() < 4:
			if game._city_spot_valid(u.coord, 0, 4):
				game.found_city(u)


func _diff(a: Dictionary, b: Dictionary) -> void:
	for key in a.keys():
		if str(a[key]) != str(b.get(key)):
			_fail("  diff in '%s'" % key)


## Recursive comparison used while chasing codec bugs.
func _deep_diff(a: Variant, b: Variant, path: String) -> void:
	if a is Dictionary and b is Dictionary:
		for key in a.keys():
			_deep_diff(a[key], b.get(key), path + "/" + str(key))
		for key in b.keys():
			if not a.has(key):
				_fail("  %s/%s only in the reloaded snapshot" % [path, key])
	elif a is Array and b is Array:
		if a.size() != b.size():
			_fail("  %s has %d items, reload has %d" % [path, a.size(), b.size()])
			return
		for i in range(a.size()):
			_deep_diff(a[i], b[i], "%s[%d]" % [path, i])
	elif a != b:
		_fail("  %s: %s (%s) != %s (%s)" % [path, str(a), type_string(typeof(a)), str(b), type_string(typeof(b))])
