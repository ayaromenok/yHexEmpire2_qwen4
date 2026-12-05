class_name HexUtil
extends RefCounted
## Hexagon helpers built on the cube coordinate system (q, r, s) with s = -q - r.
## Flat-top hexes. The invariant q + r + s == 0 holds for every valid coordinate.


const HEX_SIZE := 36.0 ## Circumradius of a hex in world pixels.
const DIRS: Array[Vector3i] = [
	Vector3i(1, -1, 0), Vector3i(1, 0, -1), Vector3i(0, 1, -1),
	Vector3i(-1, 1, 0), Vector3i(-1, 0, 1), Vector3i(0, -1, 1),
]
const DIR_NAMES: Array[String] = ["E", "NE", "NW", "W", "SW", "SE"]


static func make(q: int, r: int) -> Vector3i:
	return Vector3i(q, r, -q - r)


static func is_valid(c: Vector3i) -> bool:
	return c.x + c.y + c.z == 0


static func distance(a: Vector3i, b: Vector3i) -> int:
	return int(max(absi(a.x - b.x), absi(a.y - b.y), absi(a.z - b.z)))


static func neighbor(c: Vector3i, dir: int) -> Vector3i:
	return c + DIRS[dir % DIRS.size()]


static func neighbors(c: Vector3i) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	for d in DIRS:
		out.append(c + d)
	return out


static func to_pixel(c: Vector3i) -> Vector2:
	return Vector2(HEX_SIZE * 1.5 * c.x, HEX_SIZE * sqrt(3.0) * (c.y + c.x * 0.5))


static func from_pixel(p: Vector2) -> Vector3i:
	var qf := (2.0 / 3.0 * p.x) / HEX_SIZE
	var rf := ((sqrt(3.0) / 3.0 * p.y) - (p.x / 3.0)) / HEX_SIZE
	return cube_round(qf, rf)


## Snaps fractional cube coordinates to the nearest hex (rounding rule: the
## component with the largest error is recomputed so that q + r + s stays 0).
static func cube_round(qf: float, rf: float) -> Vector3i:
	var sf := -qf - rf
	var q := int(roundi(qf))
	var r := int(roundi(rf))
	var s := int(roundi(sf))
	var dq := absf(q - qf)
	var dr := absf(r - rf)
	var ds := absf(s - sf)
	if dq > dr and dq > ds:
		q = -r - s
	elif dr > ds:
		r = -q - s
	else:
		s = -q - r
	return make(q, r)


## Corner offsets of a flat-top hex, ready to be offset by a tile center.
static func polygon_points(center: Vector2, size: float = HEX_SIZE) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in 6:
		var a := PI / 3.0 * float(i)
		pts.append(center + Vector2(cos(a), sin(a)) * size)
	return pts


## Every cube coordinate inside `radius` steps of `center`.
static func area(center: Vector3i, radius: int) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	for dq in range(-radius, radius + 1):
		var dr_min := maxi(-radius, -dq - radius)
		var dr_max := mini(radius, radius - dq)
		for dr in range(dr_min, dr_max + 1):
			out.append(make(center.x + dq, center.y + dr))
	return out


## Hexes sorted by distance from `origin`, then by reading order (stable ties).
static func sorted_by_distance(origin: Vector3i, cells: Array) -> Array:
	var out := cells.duplicate()
	out.sort_custom(func(a, b):
		var da := distance(origin, a)
		var db := distance(origin, b)
		if da != db:
			return da < db
		if a.x != b.x:
			return a.x < b.x
		return a.y < b.y)
	return out


static func hash_key(c: Vector3i) -> String:
	return "%d,%d,%d" % [c.x, c.y, c.z]


static func parse_key(k: String) -> Vector3i:
	var parts := k.split(",")
	return make(int(parts[0]), int(parts[1]))
