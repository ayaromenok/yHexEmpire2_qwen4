extends SceneTree
## Focused check of the YAML reader/writer against the shipped asset files.

func _init() -> void:
	var failures: Array[String] = []
	_check_parser(failures)
	_check_assets(failures)
	if failures.is_empty():
		print("YAML TEST PASSED")
		quit(0)
	else:
		print("YAML TEST FAILED")
		for f in failures:
			print("  - " + f)
		quit(1)


func _check_parser(failures: Array[String]) -> void:
	var doc := """
# a comment
meta:
  name: demo      # trailing comment
  version: 3
  ratio: 0.75
  enabled: true
  empty:
rules:
  colors: [0.1, 0.2, 0.3]
  list:
    - one
    - 2
    - {a: 1, b: two}
  nested:
    - terrain: grass
      yield: food
      amount: 1
    - terrain: hills
      yield: production
      amount: 2
same_indent_seq:
- alpha
- beta
quoted: "hash # and: colon"
"""
	var value = Yaml.parse(doc)
	if not (value is Dictionary):
		failures.append("root is not a mapping")
		return
	if value["meta"]["name"] != "demo":
		failures.append("inline scalar wrong: %s" % value["meta"]["name"])
	if value["meta"]["version"] != 3:
		failures.append("int scalar wrong: %s" % value["meta"]["version"])
	if value["meta"]["ratio"] != 0.75:
		failures.append("float scalar wrong: %s" % value["meta"]["ratio"])
	if value["meta"]["enabled"] != true:
		failures.append("bool scalar wrong: %s" % value["meta"]["enabled"])
	if value["meta"]["empty"] != null:
		failures.append("empty value should be null")
	if value["rules"]["colors"] != [0.1, 0.2, 0.3]:
		failures.append("flow list wrong: %s" % value["rules"]["colors"])
	if value["rules"]["list"][0] != "one" or value["rules"]["list"][1] != 2:
		failures.append("block sequence wrong: %s" % value["rules"]["list"])
	if value["rules"]["list"][2].get("b") != "two":
		failures.append("flow map wrong: %s" % value["rules"]["list"][2])
	if value["rules"]["nested"].size() != 2 or value["rules"]["nested"][1]["amount"] != 2:
		failures.append("sequence of mappings wrong: %s" % value["rules"]["nested"])
	if value["same_indent_seq"] != ["alpha", "beta"]:
		failures.append("sequence at key indent wrong: %s" % value["same_indent_seq"])
	if value["quoted"] != "hash # and: colon":
		failures.append("quoted string wrong: %s" % value["quoted"])

	# Writer round trip.
	var text: String = Yaml.stringify(value)
	var again = Yaml.parse(text)
	if again != value:
		failures.append("round trip changed the document:\n%s" % text)

	# Edge cases.
	if Yaml.parse("") != {}:
		failures.append("empty document should be an empty mapping")
	if Yaml.try_parse("a:\n  b\n c: 1")["ok"]:
		failures.append("bad indentation should fail")
	var dumped := {"s": "12", "n": 12, "t": true, "z": null, "list": ["x", "y"]}
	if Yaml.parse(Yaml.stringify(dumped)) != dumped:
		failures.append("scalar quoting round trip failed")


func _check_assets(failures: Array[String]) -> void:
	for file in ["terrain", "resources", "units", "techs", "game"]:
		var path := "res://assets/%s.yaml" % file
		var res: Dictionary = Yaml.try_parse_file(path)
		if not res["ok"]:
			failures.append("%s: %s (line %s)" % [path, res["error"], res["line"]])
			continue
		if not (res["value"] is Dictionary) or res["value"].is_empty():
			failures.append("%s: expected a non-empty mapping" % path)
			continue
		# The writer must be able to reproduce the file exactly, semantically.
		var round_tripped = Yaml.parse(Yaml.stringify(res["value"]))
		if round_tripped != res["value"]:
			failures.append("%s: writer round trip mismatch" % path)
	_check_asset_export(failures)


## GameData.dump_assets() uses the writer; the export must read back the same.
func _check_asset_export(failures: Array[String]) -> void:
	GameData.ensure_loaded()
	var written: Dictionary = GameData.dump_assets("yaml_export_test")
	for file_name in written.keys():
		if not written[file_name]:
			failures.append("export: could not write %s" % file_name)
	for file in ["terrain", "units", "techs", "game"]:
		var exported = Yaml.try_parse_file("user://yaml_export_test/%s.yaml" % file)
		if not exported["ok"]:
			failures.append("export: %s does not parse (%s)" % [file, exported["error"]])
			continue
		if (exported["value"] as Dictionary).is_empty():
			failures.append("export: %s came back empty" % file)
	# Colours survive the [r, g, b] round trip.
	var back = Yaml.parse_file("user://yaml_export_test/terrain.yaml")
	var first: String = GameData.terrain_ids()[0]
	var rgb: Array = back[first]["color"]
	if GameData.terrain_color(first) != Color(float(rgb[0]), float(rgb[1]), float(rgb[2])):
		failures.append("export: terrain colours changed through the writer")
