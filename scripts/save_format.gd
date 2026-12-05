class_name SaveFormat
extends RefCounted
## Saved games for yHexEmpire. One snapshot tree, two containers:
##
##   *.heb  Hex Empire Binary - compact, typed, little-endian, no dependencies
##   *.hea  Hex Empire ASCII  - the same tree as YAML, meant to be diffed,
##                              reviewed and hand-edited
##
## The snapshot is a plain Dictionary tree of ints, floats, bools, Strings,
## Dictionaries and Arrays (see Game.snapshot()), so both codecs encode exactly
## the same data and a file written by one can be read back by the other.
##
## Binary layout (all integers little-endian, strings are u16 byte length +
## UTF-8, coordinates are the three i32 components of a Vector3i):
##
##   magic   "HEB"                       3 bytes
##   version u8                          1 byte, currently SAVE_VERSION
##   state   turn u32, radius u32, seed i64, current_player u32,
##           finished u8, winner i32, next_id u32
##   players u32 count, then per player: id u32, ai u8, eliminated u8,
##           gold u32, science u32, current_tech str,
##           researched u32 count + strs, known_cities u32 count + coords,
##           fog u32 count + (coord, u8 visibility)
##   tiles   u32 count, then per tile: coord, terrain str, resource str, owner i32
##   units   u32 count, then per unit: id u32, type str, owner u32, coord,
##           hp u32, max_hp u32, moves_left u32, max_moves u32, acted u8
##   cities  u32 count, then per city: id u32, name str, owner u32, coord,
##           hp u32, max_hp u32, population u32, food u32, production u32,
##           building str, founded_turn u32
##   history u32 count + strs

const BINARY_MAGIC := "HEB"
const SAVE_VERSION := 1
const BINARY_EXTENSION := "heb"
const ASCII_EXTENSION := "hea"

## File dialog filters: `*.heb`, `*.hea` and everything else.
static func filters() -> PackedStringArray:
	return PackedStringArray(["*." + BINARY_EXTENSION, "*." + ASCII_EXTENSION])


static func filter_descriptions() -> PackedStringArray:
	return PackedStringArray([
		"Saved games",
		"Hex Empire Binary (*.%s)" % BINARY_EXTENSION,
		"Hex Empire ASCII (*.%s)" % ASCII_EXTENSION,
		"All files (*)",
	])


# ------------------------------------------------------------ dispatching ----

static func extension_for(binary: bool) -> String:
	return BINARY_EXTENSION if binary else ASCII_EXTENSION


static func is_binary_path(path: String) -> bool:
	return path.get_extension().to_lower() == BINARY_EXTENSION


## Writes `snapshot` to `path`, picking the container from the extension.
static func save(snapshot: Dictionary, path: String) -> Dictionary:
	if path.is_empty():
		return {"ok": false, "text": "No file name given."}
	var out: Dictionary
	match path.get_extension().to_lower():
		BINARY_EXTENSION:
			out = write_binary(snapshot, path)
		ASCII_EXTENSION:
			out = write_ascii(snapshot, path)
		_:
			out = {"ok": false, "text": "Unknown extension '%s' - use .%s or .%s" % [path.get_extension(), BINARY_EXTENSION, ASCII_EXTENSION]}
	if out["ok"]:
		_ensure_directory(path)
		out["text"] = "Saved %s" % path
	return out


static func load_game(path: String) -> Dictionary:
	if path.is_empty():
		return {"ok": false, "text": "No file name given."}
	match path.get_extension().to_lower():
		BINARY_EXTENSION:
			return read_binary(path)
		ASCII_EXTENSION:
			return read_ascii(path)
		_:
			return {"ok": false, "text": "Unknown extension '%s' - use .%s or .%s" % [path.get_extension(), BINARY_EXTENSION, ASCII_EXTENSION]}


# ---------------------------------------------------------------- binary ----

static func write_binary(snapshot: Dictionary, path: String) -> Dictionary:
	_ensure_directory(path)
	var out := PackedByteArray()
	_write_state(snapshot, out)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "text": "Cannot write %s (%s)" % [path, error_string(FileAccess.get_open_error())]}
	file.store_buffer(out)
	file.close()
	return {"ok": true, "text": "", "bytes": out.size()}


static func _write_state(snapshot: Dictionary, out: PackedByteArray) -> void:
	for ch in BINARY_MAGIC.to_utf8_buffer():
		out.append(ch)
	_u8(out, SAVE_VERSION)

	var state: Dictionary = snapshot.get("state", {})
	_u32(out, _int(state, "turn", 1))
	_u32(out, _int(state, "radius", 0))
	_i64(out, _int(state, "seed", 0))
	_u32(out, _int(state, "current_player", 0))
	_u8(out, 1 if bool(state.get("finished", false)) else 0)
	_i32(out, _int(state, "winner", -1))
	_u32(out, _int(state, "next_id", 1))

	var players: Array = snapshot.get("players", [])
	_u32(out, players.size())
	for p in players:
		var pd: Dictionary = p
		_u32(out, _int(pd, "id", 0))
		_u8(out, 1 if bool(pd.get("ai", false)) else 0)
		_u8(out, 1 if bool(pd.get("eliminated", false)) else 0)
		_u32(out, _int(pd, "gold", 0))
		_u32(out, _int(pd, "science", 0))
		_string(out, str(pd.get("name", "")))
		_string(out, str(pd.get("current_tech", "")))
		var researched: Array = pd.get("researched", [])
		_u32(out, researched.size())
		for tech in researched:
			_string(out, str(tech))
		var known: Array = pd.get("known_cities", [])
		_u32(out, known.size())
		for c in known:
			_coord(out, c)
		var fog: Dictionary = pd.get("fog", {})
		_u32(out, fog.size())
		for key in fog.keys():
			_coord_string(out, str(key))
			_u8(out, as_int(fog[key], 0))

	var tiles: Array = snapshot.get("tiles", [])
	_u32(out, tiles.size())
	for t in tiles:
		var td: Dictionary = t
		_coord(out, td.get("coord"))
		_string(out, str(td.get("terrain", "")))
		_string(out, str(td.get("resource", "")))
		_i32(out, _int(td, "owner", -1))

	var units: Array = snapshot.get("units", [])
	_u32(out, units.size())
	for u in units:
		var ud: Dictionary = u
		_u32(out, _int(ud, "id", 0))
		_string(out, str(ud.get("type", "")))
		_u32(out, _int(ud, "owner", 0))
		_coord(out, ud.get("coord"))
		_u32(out, _int(ud, "hp", 0))
		_u32(out, _int(ud, "max_hp", 0))
		_u32(out, _int(ud, "moves_left", 0))
		_u32(out, _int(ud, "max_moves", 0))
		_u8(out, 1 if bool(ud.get("acted", false)) else 0)

	var cities: Array = snapshot.get("cities", [])
	_u32(out, cities.size())
	for c in cities:
		var cd: Dictionary = c
		_u32(out, _int(cd, "id", 0))
		_string(out, str(cd.get("name", "")))
		_u32(out, _int(cd, "owner", 0))
		_coord(out, cd.get("coord"))
		_u32(out, _int(cd, "hp", 0))
		_u32(out, _int(cd, "max_hp", 0))
		_u32(out, _int(cd, "population", 1))
		_u32(out, _int(cd, "food", 0))
		_u32(out, _int(cd, "production", 0))
		_string(out, str(cd.get("building", "")))
		_u32(out, _int(cd, "founded_turn", 1))

	var history: Array = snapshot.get("history", [])
	_u32(out, history.size())
	for line in history:
		_string(out, str(line))


static func read_binary(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "text": "No such file: %s" % path}
	var r := Reader.new(path)
	if r.error != "":
		return {"ok": false, "text": r.error}
	var magic := r.take_string(BINARY_MAGIC.length())
	if magic != BINARY_MAGIC:
		return {"ok": false, "text": "%s is not a Hex Empire Binary file" % path}
	var version := r.u8()
	if version != SAVE_VERSION:
		return {"ok": false, "text": "Save format version %d is not supported (this build reads %d)" % [version, SAVE_VERSION]}

	var snapshot := {
		"format": {"game": "yHexEmpire_Qwen4", "version": SAVE_VERSION},
		"state": {},
		"players": [],
		"tiles": [],
		"units": [],
		"cities": [],
		"history": [],
	}
	var state: Dictionary = snapshot["state"]
	state["turn"] = r.u32()
	state["radius"] = r.u32()
	state["seed"] = r.i64()
	state["current_player"] = r.u32()
	state["finished"] = r.u8() != 0
	state["winner"] = r.i32()
	state["next_id"] = r.u32()

	var players: Array = snapshot["players"]
	for _i in r.u32():
		var p := {}
		p["id"] = r.u32()
		p["ai"] = r.u8() != 0
		p["eliminated"] = r.u8() != 0
		p["gold"] = r.u32()
		p["science"] = r.u32()
		p["name"] = r.string()
		p["current_tech"] = r.string()
		var researched: Array = []
		for _t in r.u32():
			researched.append(r.string())
		p["researched"] = researched
		var known: Array = []
		for _k in r.u32():
			known.append(r.coord_list())
		p["known_cities"] = known
		var fog := {}
		for _f in r.u32():
			# Two statements, not one: the value of a dictionary assignment is
			# evaluated before its key, which would eat a byte of the next field.
			var fog_key := r.coord_string()
			var fog_level := r.u8()
			fog[fog_key] = fog_level
		p["fog"] = fog
		players.append(p)

	var tiles: Array = snapshot["tiles"]
	for _i in r.u32():
		var t := {"coord": r.coord_list(), "terrain": r.string(), "resource": r.string(), "owner": r.i32()}
		tiles.append(t)

	var units: Array = snapshot["units"]
	for _i in r.u32():
		units.append({
			"id": r.u32(), "type": r.string(), "owner": r.u32(), "coord": r.coord_list(),
			"hp": r.u32(), "max_hp": r.u32(), "moves_left": r.u32(),
			"max_moves": r.u32(), "acted": r.u8() != 0,
		})

	var cities: Array = snapshot["cities"]
	for _i in r.u32():
		cities.append({
			"id": r.u32(), "name": r.string(), "owner": r.u32(), "coord": r.coord_list(),
			"hp": r.u32(), "max_hp": r.u32(), "population": r.u32(), "food": r.u32(),
			"production": r.u32(), "building": r.string(), "founded_turn": r.u32(),
		})

	var history: Array = snapshot["history"]
	for _i in r.u32():
		history.append(r.string())

	if r.error != "":
		return {"ok": false, "text": "%s is truncated: %s" % [path, r.error]}
	if not r.at_end():
		return {"ok": false, "text": "%s has %d unread bytes" % [path, r.bytes.size() - r.pos]}
	return {"ok": true, "text": "", "snapshot": snapshot}


# ----------------------------------------------------------------- ascii ----

static func write_ascii(snapshot: Dictionary, path: String) -> Dictionary:
	_ensure_directory(path)
	if Yaml.dump(snapshot, path):
		return {"ok": true, "text": "", "bytes": FileAccess.get_file_as_bytes(path).size()}
	return {"ok": false, "text": "Cannot write %s" % path}


static func read_ascii(path: String) -> Dictionary:
	var result: Dictionary = Yaml.try_parse_file(path)
	if not bool(result["ok"]):
		return {"ok": false, "text": "%s: %s" % [path, result["error"]]}
	var snapshot: Dictionary = result["value"]
	var check := validate(snapshot)
	if not bool(check["ok"]):
		return {"ok": false, "text": "%s is not a Hex Empire save: %s" % [path, check["error"]]}
	return {"ok": true, "text": "", "snapshot": snapshot}


## Structure check shared by both readers: a save must describe a world.
static func validate(snapshot: Dictionary) -> Dictionary:
	if snapshot.get("state") == null:
		return {"ok": false, "error": "no game state"}
	if not (snapshot.get("tiles") is Array):
		return {"ok": false, "error": "no tile list"}
	if (snapshot.get("tiles") as Array).is_empty():
		return {"ok": false, "error": "the tile list is empty"}
	var tiles: Array = snapshot["tiles"]
	var first: Dictionary = tiles[0]
	if not first.has("terrain") or not first.has("coord"):
		return {"ok": false, "error": "tiles are missing terrain or coord"}
	return {"ok": true, "error": ""}


# ------------------------------------------------------------- primitives ----

## Tolerant int conversion: YAML gives floats for "3" written as 3.0 and binary
## readers hand back exact ints, both land on the same value here.
static func as_int(value: Variant, fallback: int = 0) -> int:
	if value == null:
		return fallback
	if value is bool:
		return 1 if value else 0
	if value is float:
		return int(value)
	if value is String:
		return int(value) if value.is_valid_int() else fallback
	if value is int:
		return value
	return fallback


## Creates the folder a save is about to go into, so saving into a fresh
## user://saves just works.
static func _ensure_directory(path: String) -> void:
	var dir_path := path.get_base_dir()
	if dir_path.is_empty():
		return
	var root := "user://" if dir_path.begins_with("user://") else ""
	var relative := dir_path.trim_prefix("user://")
	if relative.is_empty():
		return
	var dir := DirAccess.open(root)
	if dir != null and not dir.dir_exists(relative):
		dir.make_dir_recursive(relative)


static func _int(dict: Dictionary, key: String, fallback: int) -> int:
	return as_int(dict.get(key), fallback)


## Everything below is explicitly little-endian, so a save written on one
## machine reads back on another.
static func _u8(out: PackedByteArray, v: int) -> void:
	out.append(v & 0xFF)


static func _u32(out: PackedByteArray, v: int) -> void:
	out.resize(out.size() + 4)
	out.encode_u32(out.size() - 4, v & 0xFFFFFFFF)


static func _i32(out: PackedByteArray, v: int) -> void:
	out.resize(out.size() + 4)
	out.encode_s32(out.size() - 4, clampi(v, -2147483648, 2147483647))


static func _i64(out: PackedByteArray, v: int) -> void:
	out.resize(out.size() + 8)
	out.encode_s64(out.size() - 8, v)


static func _string(out: PackedByteArray, value: String) -> void:
	var raw := value.to_utf8_buffer()
	_u32(out, raw.size())
	out.append_array(raw)


## Coordinates are written as three i32 cube components. Snapshots carry them as
## [q, r, s] arrays; a Vector3i is accepted too.
static func _coord(out: PackedByteArray, c: Variant) -> void:
	if c is Vector3i:
		_i32(out, c.x)
		_i32(out, c.y)
		_i32(out, c.z)
		return
	var list: Array = c if c is Array else [0, 0, 0]
	_i32(out, as_int(list[0] if list.size() > 0 else 0, 0))
	_i32(out, as_int(list[1] if list.size() > 1 else 0, 0))
	_i32(out, as_int(list[2] if list.size() > 2 else 0, 0))


static func _coord_string(out: PackedByteArray, key: String) -> void:
	var parts := key.split(",")
	_i32(out, int(parts[0]) if parts.size() > 0 else 0)
	_i32(out, int(parts[1]) if parts.size() > 1 else 0)
	_i32(out, int(parts[2]) if parts.size() > 2 else 0)


## Cursor over a save file. Every read is bounds-checked; the first failure is
## recorded in `error` and the remaining reads return zeros so callers can run
## to completion without crashing.
class Reader:
	extends RefCounted

	var bytes: PackedByteArray = PackedByteArray()
	var pos: int = 0
	var error: String = ""

	func _init(path: String) -> void:
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			error = "cannot open %s (%s)" % [path, error_string(FileAccess.get_open_error())]
			return
		bytes = file.get_buffer(file.get_length())
		file.close()

	func at_end() -> bool:
		return pos >= bytes.size()

	func _take(count: int) -> PackedByteArray:
		if error != "":
			return PackedByteArray()
		if pos + count > bytes.size():
			error = "wanted %d more bytes at offset %d" % [count, pos]
			return PackedByteArray()
		var slice := bytes.slice(pos, pos + count)
		pos += count
		return slice

	func u8() -> int:
		var b := _take(1)
		return b[0] if b.size() == 1 else 0

	func _take_int(count: int) -> bool:
		if error != "":
			return false
		if pos + count > bytes.size():
			error = "wanted %d more bytes at offset %d" % [count, pos]
			return false
		return true

	func u32() -> int:
		if not _take_int(4):
			return 0
		var v := bytes.decode_u32(pos)
		pos += 4
		return v

	func i32() -> int:
		if not _take_int(4):
			return 0
		var v := bytes.decode_s32(pos)
		pos += 4
		return v

	func i64() -> int:
		if not _take_int(8):
			return 0
		var v := bytes.decode_s64(pos)
		pos += 8
		return v

	func string() -> String:
		var size := u32()
		if error != "":
			return ""
		var b := _take(size)
		return b.get_string_from_utf8() if b.size() == size else ""

	func take_string(count: int) -> String:
		return _take(count).get_string_from_utf8()

	func coord() -> Vector3i:
		var q := i32()
		var r := i32()
		var s := i32()
		return HexUtil.make(q, r) if s == -q - r else Vector3i(q, r, s)

	## The snapshot form of a coordinate: [q, r, s], so a tree read from .heb and
	## one read from .hea compare equal.
	func coord_list() -> Array:
		var c := coord()
		return [c.x, c.y, c.z]

	func coord_string() -> String:
		var c := coord()
		return "%d,%d,%d" % [c.x, c.y, c.z]
