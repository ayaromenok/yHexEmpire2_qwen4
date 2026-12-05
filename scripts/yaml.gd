class_name Yaml
extends RefCounted
## A small, dependency-free YAML subset for the game's asset files.
##
## Supported on read:
##   * block mappings and block sequences nested by indentation
##   * `- key: value` sequence items that open a nested mapping
##   * flow collections: `[1, 2, 3]` and `{a: 1, b: two}`
##   * scalars: int, float, true/false/yes/no, null/~/empty, quoted strings
##   * `#` comments (outside quotes) and blank lines
##
## Supported on write: everything above is emitted back by `stringify()`, so
## `parse(stringify(parse(text))) == parse(text)` holds for asset files.
##
## Not supported (deliberately): anchors/aliases, multi-line strings, tags,
## documents with `---`, tabs for indentation.


const INDENT_WIDTH := 2


# ------------------------------------------------------------------ reading ----

## Parses `text` and returns a Dictionary, Array or scalar. Malformed input is
## reported through the error console and yields null.
static func parse(text: String) -> Variant:
	var res := try_parse(text)
	if not res["ok"]:
		push_error("YAML parse error on line %d: %s" % [res["line"], res["error"]])
		return null
	return res["value"]


## Like `parse`, but returns {ok, value, error, line} instead of printing.
static func try_parse(text: String) -> Dictionary:
	var lines := _tokenize(text)
	if lines.is_empty():
		return {"ok": true, "value": {}, "error": "", "line": 0}
	var errors: Array = []
	var base_indent: int = lines[0]["indent"]
	var result := _parse_block(lines, 0, base_indent, errors)
	if result[1] != lines.size():
		var stray: Dictionary = lines[result[1]]
		_fail(errors, stray["number"], "unexpected indentation")
	if not errors.is_empty():
		return {"ok": false, "value": null, "error": errors[0]["message"], "line": errors[0]["line"]}
	return {"ok": true, "value": result[0], "error": "", "line": 0}


## Records a parse failure and mirrors it to the console.
static func _fail(errors: Array, line: int, message: String) -> void:
	if errors.is_empty() or errors[0]["line"] != line:
		errors.append({"line": line, "message": message})
		push_error("YAML line %d: %s" % [line, message])


## Parses a file, or returns null when it is missing.
static func parse_file(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		push_error("YAML: missing asset file %s" % path)
		return null
	return parse(FileAccess.get_file_as_string(path))


## Parses a file and reports success together with the parsed value.
static func try_parse_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "value": null, "error": "file not found: %s" % path, "line": 0}
	return try_parse(FileAccess.get_file_as_string(path))


static func _tokenize(text: String) -> Array:
	var out: Array = []
	var raw_lines := text.split("\n")
	for idx in raw_lines.size():
		var number := idx + 1
		var raw := raw_lines[idx]
		if raw.contains("\t"):
			push_warning("YAML line %d uses a tab for indentation" % number)
		var stripped := _strip_comment(raw).strip_edges(false, true)
		if stripped.is_empty():
			continue
		var indent := 0
		while indent < stripped.length() and stripped[indent] == " ":
			indent += 1
		if indent % INDENT_WIDTH != 0:
			push_warning("YAML line %d is indented by %d spaces" % [number, indent])
		out.append({"indent": indent, "text": stripped.substr(indent), "number": number})
	return out


## Removes a trailing `#` comment, ignoring hashes inside quoted strings.
static func _strip_comment(line: String) -> String:
	var quote := ""
	for i in line.length():
		var ch := line[i]
		if quote.is_empty():
			if ch == "\"" or ch == "'":
				quote = ch
			elif ch == "#" and (i == 0 or line[i - 1] == " " or line[i - 1] == "\t"):
				return line.substr(0, i)
		elif ch == quote:
			if quote == "\"" and i > 0 and line[i - 1] == "\\":
				continue # escaped quote
			quote = ""
	return line


static func _is_sequence_item(text: String) -> bool:
	return text == "-" or text.begins_with("- ")


## Parses the node that starts at `lines[i]`, which lives at `indent`.
## Returns [value, index_of_next_unconsumed_line].
static func _parse_block(lines: Array, i: int, indent: int, errors: Array) -> Array:
	if i >= lines.size():
		return [null, i]
	var line: Dictionary = lines[i]
	if _is_sequence_item(line["text"]):
		return _parse_sequence(lines, i, line["indent"], errors)
	if _split_key(line["text"])["ok"]:
		return _parse_mapping(lines, i, line["indent"], errors)
	return [_parse_scalar(line["text"]), i + 1]


static func _parse_mapping(lines: Array, i: int, indent: int, errors: Array) -> Array:
	var out := {}
	while i < lines.size():
		var line: Dictionary = lines[i]
		if line["indent"] < indent:
			break
		if line["indent"] > indent:
			_fail(errors, line["number"], "mapping item indented deeper than its parent")
			return [out, i + 1]
		if _is_sequence_item(line["text"]):
			break
		var entry := _split_key(line["text"])
		if not entry["ok"]:
			_fail(errors, line["number"], "expected 'key: value'")
			return [out, i + 1]
		i += 1
		var rest := str(entry["rest"]).strip_edges()
		if rest.is_empty():
			# Either a nested block, or (common style) a sequence at the key's
			# own indentation.
			if i < lines.size() and lines[i]["indent"] > indent:
				var nested := _parse_block(lines, i, lines[i]["indent"], errors)
				out[entry["key"]] = nested[0]
				i = nested[1]
			elif i < lines.size() and lines[i]["indent"] == indent and _is_sequence_item(lines[i]["text"]):
				var seq := _parse_sequence(lines, i, indent, errors)
				out[entry["key"]] = seq[0]
				i = seq[1]
			else:
				out[entry["key"]] = null
		else:
			out[entry["key"]] = _parse_scalar(rest)
	return [out, i]


static func _parse_sequence(lines: Array, i: int, indent: int, errors: Array) -> Array:
	var out: Array = []
	while i < lines.size():
		var line: Dictionary = lines[i]
		if line["indent"] != indent or not _is_sequence_item(line["text"]):
			break
		var raw: String = line["text"]
		var body: String = raw.substr(1) if raw == "-" else raw.substr(2)
		body = body.strip_edges()
		if body.is_empty():
			i += 1
			if i < lines.size() and lines[i]["indent"] > indent:
				var nested := _parse_block(lines, i, lines[i]["indent"], errors)
				out.append(nested[0])
				i = nested[1]
			else:
				out.append(null)
			continue
		var entry := _split_key(body)
		if entry["ok"]:
			# "- key: value" opens a mapping whose first line lives here; rewrite
			# the token so the mapping parser can consume the whole item.
			var item_indent := indent + INDENT_WIDTH
			lines[i] = {"indent": item_indent, "text": body, "number": line["number"]}
			var nested := _parse_mapping(lines, i, item_indent, errors)
			out.append(nested[0])
			i = nested[1]
		else:
			out.append(_parse_scalar(body))
			i += 1
	return [out, i]


## Splits "key: value" honouring quotes. Returns {ok, key, rest}.
static func _split_key(text: String) -> Dictionary:
	var quote := ""
	var depth := 0
	for i in text.length():
		var ch := text[i]
		if quote.is_empty():
			if ch == "\"" or ch == "'":
				quote = ch
			elif ch == "[" or ch == "{":
				depth += 1
			elif ch == "]" or ch == "}":
				depth -= 1
			elif ch == ":" and depth == 0:
				if i + 1 >= text.length() or text[i + 1] == " ":
					var key := text.substr(0, i).strip_edges()
					return {"ok": true, "key": _unquote(key), "rest": text.substr(i + 1)}
		elif ch == quote:
			quote = ""
	return {"ok": false, "key": "", "rest": ""}


static func _parse_scalar(text: String) -> Variant:
	var trimmed := text.strip_edges()
	if trimmed.begins_with("["):
		return _parse_flow_list(trimmed)
	if trimmed.begins_with("{"):
		return _parse_flow_map(trimmed)
	return _scalar(trimmed)


static func _scalar(text: String) -> Variant:
	if text.is_empty() or text == "~" or text == "null" or text == "Null" or text == "NULL":
		return null
	if text.length() >= 2:
		var first := text[0]
		if (first == "\"" or first == "'") and text[text.length() - 1] == first:
			return _unquote(text)
	var lower := text.to_lower()
	if lower == "true" or lower == "yes" or lower == "on":
		return true
	if lower == "false" or lower == "no" or lower == "off":
		return false
	if _is_int(text):
		return int(text)
	if _is_float(text):
		return float(text)
	return text


static func _unquote(text: String) -> String:
	if text.length() >= 2 and text[0] == "\"" and text[text.length() - 1] == "\"":
		return text.substr(1, text.length() - 2).replace("\\n", "\n").replace("\\\"", "\"").replace("\\\\", "\\")
	if text.length() >= 2 and text[0] == "'" and text[text.length() - 1] == "'":
		return text.substr(1, text.length() - 2).replace("''", "'")
	return text


static func _is_int(text: String) -> bool:
	var body := text.substr(1) if text.begins_with("+") or text.begins_with("-") else text
	if body.is_empty():
		return false
	for ch in body:
		if ch < "0" or ch > "9":
			return false
	return true


static func _is_float(text: String) -> bool:
	var body := text.substr(1) if text.begins_with("+") or text.begins_with("-") else text
	var seen_digit := false
	var seen_dot := false
	var seen_exp := false
	for ch in body:
		if ch >= "0" and ch <= "9":
			seen_digit = true
		elif ch == ".":
			if seen_dot or seen_exp:
				return false
			seen_dot = true
		elif ch == "e" or ch == "E":
			if seen_exp:
				return false
			seen_exp = true
		elif (ch == "+" or ch == "-") and not seen_exp:
			return false
		else:
			return false
	return seen_digit and seen_dot


## Splits a flow collection body on top-level commas.
static func _split_flow(text: String) -> Array:
	var parts: Array = []
	var quote := ""
	var depth := 0
	var current := ""
	for ch in text:
		if quote.is_empty():
			if ch == "\"" or ch == "'":
				quote = ch
			elif ch == "[" or ch == "{":
				depth += 1
			elif ch == "]" or ch == "}":
				depth -= 1
			elif ch == "," and depth == 0:
				parts.append(current)
				current = ""
				continue
			current += ch
		else:
			current += ch
			if ch == quote:
				quote = ""
	parts.append(current)
	var out: Array = []
	for p in parts:
		var t := str(p).strip_edges()
		if not t.is_empty():
			out.append(t)
	return out


static func _parse_flow_list(text: String) -> Array:
	if not text.ends_with("]"):
		push_error("YAML: unterminated flow list '%s'" % text)
		return []
	var out: Array = []
	for part in _split_flow(text.substr(1, text.length() - 2)):
		out.append(_parse_scalar(part))
	return out


static func _parse_flow_map(text: String) -> Dictionary:
	if not text.ends_with("}"):
		push_error("YAML: unterminated flow map '%s'" % text)
		return {}
	var out := {}
	for part in _split_flow(text.substr(1, text.length() - 2)):
		var entry := _split_key(str(part))
		if entry["ok"]:
			out[entry["key"]] = _parse_scalar(str(entry["rest"]))
		else:
			push_error("YAML: bad flow map entry '%s'" % part)
	return out


# ------------------------------------------------------------------ writing ----

## Serialises a Dictionary/Array/scalar tree back into YAML text.
static func stringify(value: Variant, indent := 0) -> String:
	return _emit(value, indent)


## Writes `value` as YAML to `path`. Returns false when the file cannot open.
static func dump(value: Variant, path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("YAML: cannot write %s" % path)
		return false
	file.store_string(stringify(value))
	file.close()
	return true


static func _emit(value: Variant, indent: int) -> String:
	var pad := " ".repeat(indent * INDENT_WIDTH)
	if value == null:
		return pad + "null\n"
	if value is Dictionary:
		var dict: Dictionary = value
		if dict.is_empty():
			return pad + "{}\n"
		var out := ""
		for key in dict.keys():
			var item = dict[key]
			var label := _emit_key(key)
			if item is Dictionary:
				var tail := ": {}\n" if item.is_empty() else ":\n" + _emit(item, indent + 1)
				out += pad + label + tail
			elif item is Array:
				if item.is_empty():
					out += pad + label + ": []\n"
				elif _is_scalar_list(item):
					out += pad + label + ": " + _emit_flow_list(item) + "\n"
				else:
					out += pad + label + ":\n" + _emit(item, indent + 1)
			else:
				out += pad + label + ": " + _emit_scalar(item) + "\n"
		return out
	if value is Array:
		var list: Array = value
		if list.is_empty():
			return pad + "[]\n"
		if _is_scalar_list(list):
			return pad + _emit_flow_list(list) + "\n"
		var out := ""
		for item in list:
			if item is Dictionary or item is Array:
				out += pad + "-\n" + _emit(item, indent + 1)
			else:
				out += pad + "- " + _emit_scalar(item) + "\n"
		return out
	return pad + _emit_scalar(value) + "\n"


## Short lists of plain scalars read better (and round-trip) as flow lists.
static func _is_scalar_list(list: Array) -> bool:
	if list.size() > 8:
		return false
	for item in list:
		if item is Dictionary or item is Array or item == null:
			return false
	return true


static func _emit_flow_list(list: Array) -> String:
	var parts: Array[String] = []
	for item in list:
		parts.append(_emit_scalar(item))
	return "[" + ", ".join(parts) + "]"


## "0.130000" -> "0.13": keep exported YAML readable.
static func _trim_zeros(text: String) -> String:
	if not text.contains("."):
		return text
	var end := text.length()
	while end > 0 and text[end - 1] == "0":
		end -= 1
	if end > 0 and text[end - 1] == ".":
		end -= 1
	return text.substr(0, end)


static func _emit_key(key: Variant) -> String:
	var text := str(key)
	return _emit_scalar(text) if _needs_quotes(text) else text


static func _emit_scalar(value: Variant) -> String:
	if value == null:
		return "null"
	if value is bool:
		return "true" if value else "false"
	if value is int:
		return str(value)
	if value is float:
		if is_equal_approx(value, roundi(value)):
			return str(value)
		return _trim_zeros("%.6f" % value)
	if value is Color:
		return "[%g, %g, %g]" % [value.r, value.g, value.b]
	if value is Vector2:
		return "[%g, %g]" % [value.x, value.y]
	if value is Vector3i:
		return "[%d, %d, %d]" % [value.x, value.y, value.z]
	var text := str(value)
	return "\"" + text.replace("\\", "\\\\").replace("\"", "\\\"") + "\"" if _needs_quotes(text) else text


static func _needs_quotes(text: String) -> bool:
	if text.is_empty():
		return true
	if _scalar(text) != null and not (_scalar(text) is String):
		return true # would read back as a number/bool/null
	var first := text[0]
	if first == "-" or first == "?" or first == ":" or first == "," or first == "#" \
			or first == "[" or first == "]" or first == "{" or first == "}" or first == "&" \
			or first == "*" or first == "!" or first == "|" or first == ">" or first == "%" \
			or first == "@" or first == "`" or first == "\"":
		return true
	return text.contains(": ") or text.contains(" #") or text != text.strip_edges()
