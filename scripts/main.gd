extends Node2D
## yHexEmpire_Qwen4 - a small turn-based 4X on a hex grid (cube coordinates).
## Owns the view: drawing the world, mouse/keyboard input, and the HUD.

var game: Game = null
var camera: Camera2D = null

var selected_unit: Unit = null
var selected_city: City = null
var selected_tile: Vector3i = Vector3i.ZERO
var hover_tile: Vector3i = Vector3i.ZERO
var reach: Dictionary = {}
var plan_mode := false ## While on, a plain click plans a route instead of moving.
var plan: Dictionary = {} ## Multi-turn route of `plan_unit` towards `plan_goal`.
var plan_unit: Unit = null
var plan_goal: Vector3i = Vector3i.ZERO
var show_yields := false
var show_grid := true
var show_research := false
var file_dialog: FileDialog = null
var _save_mode := true ## True while the dialog is in "save" mode.
var _dragging := false
var _last_mouse := Vector2.ZERO
var _ui_built := false


func _ready() -> void:
	randomize()
	GameData.ensure_loaded()
	camera = Camera2D.new()
	add_child(camera)
	camera.zoom = Vector2(1.35, 1.35)
	camera.make_current()
	_new_game(-1)
	_build_ui()


func _new_game(seed_value: int) -> void:
	game = Game.new()
	game.new_game(2, seed_value)
	selected_unit = null
	selected_city = null
	selected_tile = Vector3i.ZERO
	reach.clear()
	_clear_plan()
	var focus := Vector2.ZERO
	var owned := game.cities_of(0)
	if not owned.is_empty():
		selected_tile = owned[0].coord
		focus = owned[0].center()
	camera.position = focus
	queue_redraw()


# ------------------------------------------------------------------ input ----

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			camera.zoom = (camera.zoom * 1.15).clamp(Vector2(0.45, 0.45), Vector2(2.4, 2.4))
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			camera.zoom = (camera.zoom / 1.15).clamp(Vector2(0.45, 0.45), Vector2(2.4, 2.4))
		elif mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			_handle_click(_world_at(mb.position), mb.shift_pressed)
		elif mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
			_dragging = false
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			_clear_selection()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		hover_tile = HexUtil.from_pixel(_world_at(mm.position))
		if _dragging:
			camera.position -= mm.relative / camera.zoom
		queue_redraw()
	elif event is InputEventKey and event.pressed:
		_handle_key(event)


## Screen/viewport coordinates -> world coordinates, honouring camera zoom and
## the window stretch mode.
func _world_at(viewport_pos: Vector2) -> Vector2:
	return get_viewport().get_canvas_transform().affine_inverse() * viewport_pos


## Pan direction, inverted on purpose: a key pushes the map in the direction it
## names (W slides the map up, A slides it right), so the view ends up moving the
## other way. `pan` is the amount the *camera* travels, hence the negation.
const PAN_STEP := 60.0
const PAN_INVERTED := true


func _pan_vector(keycode: Key) -> Vector2:
	var direction := Vector2.ZERO
	match keycode:
		KEY_W, KEY_UP:
			direction = Vector2(0, -1)
		KEY_S, KEY_DOWN:
			direction = Vector2(0, 1)
		KEY_A, KEY_LEFT:
			direction = Vector2(-1, 0)
		KEY_D, KEY_RIGHT:
			direction = Vector2(1, 0)
		_:
			pass
	if direction == Vector2.ZERO:
		return Vector2.ZERO
	if PAN_INVERTED:
		direction = -direction
	return direction * PAN_STEP


func _handle_key(event: InputEventKey) -> void:
	var pan := _pan_vector(event.keycode)
	match event.keycode:
		KEY_SPACE, KEY_ENTER, KEY_KP_ENTER:
			_end_turn()
		KEY_F:
			_found_city()
		KEY_Y:
			show_yields = not show_yields
		KEY_G:
			show_grid = not show_grid
		KEY_ESCAPE:
			_clear_selection()
		KEY_N:
			_new_game(randi())
		KEY_T:
			_toggle_research()
		KEY_P:
			_set_plan_mode(not plan_mode)
	if pan != Vector2.ZERO:
		camera.position += pan / camera.zoom
	queue_redraw()


func _handle_click(world_pos: Vector2, shift := false) -> void:
	var coord := HexUtil.from_pixel(world_pos)
	if not game.tiles.has(coord):
		return
	selected_tile = coord
	var unit := game.unit_at(coord)
	var city := game.city_at(coord)
	# Shift+click (or plan mode) with a unit selected plans a route over several
	# turns instead of spending movement now.
	if (shift or plan_mode) and selected_unit != null and game.units.has(selected_unit):
		_plan_route(selected_unit, coord)
		return
	if selected_unit != null:
		if unit != null and unit.owner_id == 0:
			_select_unit(unit)
			return
		if reach.has(coord) and unit == null and city == null:
			var path := game.path_to(selected_unit, coord)
			game.move_unit(selected_unit, path)
			_update_hud()
			_select_unit(selected_unit)
			queue_redraw()
			return
		if game.can_attack(selected_unit, coord):
			var res := game.attack(selected_unit, coord)
			_message(res.get("text", ""))
			if selected_unit != null and game.units.has(selected_unit):
				_select_unit(selected_unit)
			else:
				_clear_selection()
			return
	if selected_unit != null and unit == null and city == null and game.tiles.has(coord):
		# Not in range: march as close as the movement points allow.
		var step := game.approach_path(selected_unit, coord)
		if not step.is_empty():
			game.move_unit(selected_unit, step)
			_select_unit(selected_unit)
			queue_redraw()
			return
	if unit != null and unit.owner_id == 0:
		_select_unit(unit)
	elif city != null:
		_select_city(city)
	else:
		_clear_selection()
		reach.clear()
	queue_redraw()


func _select_unit(unit: Unit) -> void:
	selected_unit = unit
	selected_city = null
	reach = game.reachable(unit) if unit.owner_id == game.current_player else {}
	if plan_goal != Vector3i.ZERO and game.tiles.has(plan_goal):
		_plan_route(unit, plan_goal)
	else:
		_clear_plan()
	_update_hud()
	queue_redraw()


## Plans (and re-plans) the route of `unit` towards `goal`, keeping the
## shortest path and the number of turns it takes on the screen.
func _plan_route(unit: Unit, goal: Vector3i) -> void:
	plan_unit = unit
	plan_goal = goal
	plan = game.plan_path(unit, goal)
	plan["goal"] = goal
	plan["unit_id"] = unit.id
	_update_hud()
	queue_redraw()


## Drops the drawn route but remembers the destination, so the plan comes back
## (recomputed) when the turn rolls over and the unit moves again.
func _clear_plan() -> void:
	plan = {}
	plan_unit = null


func _select_city(city: City) -> void:
	selected_city = city
	selected_unit = null
	reach.clear()
	_update_hud()
	queue_redraw()


func _clear_selection() -> void:
	selected_unit = null
	selected_city = null
	reach.clear()
	_clear_plan()
	plan_goal = Vector3i.ZERO
	_update_hud()
	queue_redraw()


# --------------------------------------------------------------- turn flow ----

func _end_turn() -> void:
	if game.finished:
		return
	# Remember the planned route: the turn it belongs to is over, but the
	# destination is not, so it is recomputed for the unit that follows it.
	var carried_unit := plan_unit
	var carried_goal := plan_goal
	_clear_selection()
	game.end_turn()
	var guard := 0
	while game.is_ai_turn() and guard < 4:
		guard += 1
		game.ai_take_turn()
		game.end_turn()
	if carried_unit != null and not game.finished and not game.is_ai_turn():
		plan_goal = carried_goal
		if game.units.has(carried_unit):
			_select_unit(carried_unit)
	_update_hud()
	queue_redraw()


func _found_city() -> void:
	if selected_unit == null or not selected_unit.is_settler():
		return
	var res := game.found_city(selected_unit)
	_message(res.get("text", ""))
	if res["ok"]:
		_clear_selection()
	_update_hud()


func _message(text: String) -> void:
	if message_label != null:
		message_label.text = text


# --------------------------------------------------------------------- HUD ----

var top_panel: PanelContainer = null
var status_label: Label = null
var info_label: Label = null
var message_label: Label = null
var log_label: Label = null
var action_bar: HBoxContainer = null
var build_box: VBoxContainer = null
var research_box: PanelContainer = null
var research_label: Label = null
var plan_label: Label = null
var end_turn_button: Button = null
var plan_button: Button = null
var hud_layer: CanvasLayer = null


func _build_ui() -> void:
	hud_layer = CanvasLayer.new()
	hud_layer.name = "HUD"
	add_child(hud_layer)
	var layer := hud_layer

	top_panel = PanelContainer.new()
	layer.add_child(top_panel)
	_anchor(top_panel, Control.PRESET_TOP_LEFT, 640.0, 124.0)
	var top_v := VBoxContainer.new()
	top_panel.add_child(top_v)
	status_label = _label(top_v, 20)
	status_label.add_theme_color_override("font_color", Color(0.95, 0.95, 1.0))
	message_label = _label(top_v, 15)
	message_label.add_theme_color_override("font_color", Color(1.0, 0.9, 0.5))
	research_label = _label(top_v, 15)
	research_label.add_theme_color_override("font_color", Color(0.6, 0.9, 1.0))
	plan_label = _label(top_v, 15)
	plan_label.add_theme_color_override("font_color", Color(1.0, 0.85, 0.4))
	var hint := _label(top_v, 13)
	hint.text = "Click a unit then a hex to move, shift-click (or P) to plan a route. WASD/arrows push the map, wheel zoom, F found city, T techs, Space end turn. Save/Open keep a .heb or .hea file."
	hint.add_theme_color_override("font_color", Color(0.7, 0.75, 0.85))

	var info_panel := PanelContainer.new()
	layer.add_child(info_panel)
	_anchor(info_panel, Control.PRESET_TOP_RIGHT, 342.0, 560.0)
	var info_v := VBoxContainer.new()
	info_panel.add_child(info_v)
	info_label = _label(info_v, 15)
	log_label = _label(info_v, 13)
	log_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	log_label.custom_minimum_size = Vector2(310, 200)

	action_bar = HBoxContainer.new()
	layer.add_child(action_bar)
	_anchor(action_bar, Control.PRESET_BOTTOM_LEFT, 1200.0, 46.0)
	end_turn_button = Button.new()
	end_turn_button.text = "End Turn  [Space]"
	end_turn_button.pressed.connect(_end_turn)
	action_bar.add_child(end_turn_button)
	var found_button := Button.new()
	found_button.text = "Found City  [F]"
	found_button.pressed.connect(_found_city)
	action_bar.add_child(found_button)
	var new_button := Button.new()
	new_button.text = "New World  [N]"
	new_button.pressed.connect(func(): _new_game(randi()))
	action_bar.add_child(new_button)
	var yield_button := Button.new()
	yield_button.text = "Yields  [Y]"
	yield_button.toggle_mode = true
	yield_button.button_pressed = show_yields
	yield_button.toggled.connect(_on_toggle_yields)
	action_bar.add_child(yield_button)
	var tech_button := Button.new()
	tech_button.text = "Techs  [T]"
	tech_button.toggle_mode = true
	tech_button.button_pressed = show_research
	tech_button.toggled.connect(_on_toggle_research_button)
	action_bar.add_child(tech_button)
	var grid_button := Button.new()
	grid_button.text = "Grid  [G]"
	grid_button.toggle_mode = true
	grid_button.button_pressed = show_grid
	grid_button.toggled.connect(_on_toggle_grid)
	action_bar.add_child(grid_button)
	plan_button = Button.new()
	plan_button.text = "Plan route  [P]"
	plan_button.toggle_mode = true
	plan_button.button_pressed = plan_mode
	plan_button.tooltip_text = "Click a hex to plan the fastest multi-turn route there."
	plan_button.toggled.connect(_on_toggle_plan_mode)
	action_bar.add_child(plan_button)
	var save_button := Button.new()
	save_button.text = "Save"
	save_button.pressed.connect(func(): _open_file_dialog(true))
	action_bar.add_child(save_button)
	var load_button := Button.new()
	load_button.text = "Open"
	load_button.pressed.connect(func(): _open_file_dialog(false))
	action_bar.add_child(load_button)

	build_box = VBoxContainer.new()
	layer.add_child(build_box)
	_anchor(build_box, Control.PRESET_BOTTOM_LEFT, 340.0, 210.0)

	research_box = PanelContainer.new()
	layer.add_child(research_box)
	_anchor(research_box, Control.PRESET_BOTTOM_RIGHT, 380.0, 320.0)
	research_box.visible = false

	_ui_built = true
	game.log_message.connect(_message)
	game.state_changed.connect(_update_hud)
	_update_hud()
	_release_hud_focus()


## The keyboard drives the map, not the widgets. A HUD button that keeps focus
## swallows the shortcuts - after a click on Save, Space would open the save
## dialog again instead of ending the turn - so no control here takes focus.
func _release_hud_focus(hud: Node = null) -> void:
	var root := hud if hud != null else hud_layer
	if root == null:
		return
	for child in root.get_children():
		if child is Button:
			var button := child as Button
			button.focus_mode = Control.FOCUS_NONE
			if button.has_focus():
				button.release_focus()
		_release_hud_focus(child)


# ------------------------------------------------------------- save/load ----

const SAVE_DIR := "saves"


## Saves or loads through the same dialog. Binary is .heb, ASCII is .hea; the
## extension decides which codec SaveFormat uses.
func _open_file_dialog(for_save: bool) -> void:
	if game == null:
		return
	var dialog := _file_dialog()
	_save_mode = for_save
	dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE if for_save else FileDialog.FILE_MODE_OPEN_FILE
	dialog.title = "Save world" if for_save else "Open world"
	dialog.current_dir = _save_directory()
	dialog.invalidate()
	if for_save:
		dialog.current_file = "turn_%d.heb" % game.turn
	dialog.popup_centered(Vector2i(940, 620))


## The runtime file dialog (EditorFileDialog is editor-only, so it cannot be
## used from a shipped game).
func _file_dialog() -> FileDialog:
	if file_dialog != null:
		return file_dialog
	file_dialog = FileDialog.new()
	# Rooted at user:// so a shipped game stays inside its own data folder;
	# ACCESS_FILESYSTEM silently refuses user:// paths.
	file_dialog.access = FileDialog.ACCESS_USERDATA
	file_dialog.display_mode = FileDialog.DISPLAY_LIST
	file_dialog.filters = SaveFormat.filters()
	file_dialog.min_size = Vector2i(760, 520)
	hud_layer.add_child(file_dialog)
	_release_hud_focus(file_dialog)
	file_dialog.file_selected.connect(_on_file_chosen)
	return file_dialog


## user://saves, created on first use.
func _save_directory() -> String:
	var dir := DirAccess.open("user://")
	if dir != null and not dir.dir_exists(SAVE_DIR):
		dir.make_dir_recursive(SAVE_DIR)
	return "user://" + SAVE_DIR


func _on_file_chosen(path: String) -> void:
	# The dialog is done with, and nothing may keep the keyboard: otherwise the
	# next Space would land on a button instead of ending the turn.
	if file_dialog != null:
		file_dialog.hide()
	var target := path
	if path.get_extension().is_empty():
		# Save mode hands back a bare name; the extension picks the container.
		target = path + "." + SaveFormat.extension_for(_save_mode)
	var result: Dictionary = _write_save(target) if _save_mode else _read_save(target)
	# Both helpers already report through _message(); only forward what they left
	# for the caller (a codec error, say).
	var extra := str(result.get("text", ""))
	if extra != "":
		_message(extra)


func _write_save(path: String) -> Dictionary:
	var result: Dictionary = SaveFormat.save(game.snapshot(), path)
	if bool(result["ok"]):
		_message("%s written (%s)." % [path.get_file(), _format_name(path)])
		_update_hud()
	return result


func _read_save(path: String) -> Dictionary:
	var result: Dictionary = SaveFormat.load_game(path)
	if not bool(result["ok"]):
		_message("Could not open %s: %s" % [path.get_file(), result["text"]])
		return result
	var restored: Dictionary = game.restore(result["snapshot"])
	if not bool(restored["ok"]):
		_message("Could not load %s: %s" % [path.get_file(), restored["text"]])
		return {"ok": false, "text": restored["text"]}
	_after_load()
	_message("%s loaded (%s)." % [path.get_file(), _format_name(path)])
	return {"ok": true, "text": str(result["text"])}


## Re-points the view at the restored world: no stale selection, camera on the
## capital, HUD and production panel refreshed.
func _after_load() -> void:
	selected_unit = null
	selected_city = null
	selected_tile = Vector3i.ZERO
	reach.clear()
	var owned := game.cities_of(0)
	if not owned.is_empty():
		selected_tile = owned[0].coord
		camera.position = owned[0].center()
	_update_hud()
	queue_redraw()


static func _format_name(path: String) -> String:
	return "Hex Empire Binary" if SaveFormat.is_binary_path(path) else "Hex Empire ASCII"


## Pins a control to a screen corner with explicit offsets, so the HUD keeps its
## shape at any window size.
func _anchor(c: Control, preset: int, width: float, height: float) -> void:
	c.set_anchors_preset(preset, false)
	match preset:
		Control.PRESET_TOP_LEFT:
			c.offset_left = 12.0
			c.offset_top = 12.0
			c.offset_right = 12.0 + width
			c.offset_bottom = 12.0 + height
		Control.PRESET_TOP_RIGHT:
			c.offset_left = -width
			c.offset_top = 12.0
			c.offset_right = -12.0
			c.offset_bottom = 12.0 + height
		Control.PRESET_BOTTOM_LEFT:
			c.offset_left = 12.0
			c.offset_top = -height
			c.offset_right = 12.0 + width
			c.offset_bottom = -12.0
		Control.PRESET_BOTTOM_RIGHT:
			c.offset_left = -width
			c.offset_top = -height
			c.offset_right = -12.0
			c.offset_bottom = -12.0


func _label(parent: Control, size: int) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	parent.add_child(l)
	return l


## One line describing the planned route, or how to start one.
func _plan_text() -> String:
	if selected_unit == null or not game.units.has(selected_unit):
		return ""
	if plan.is_empty():
		return "%s to plan a route (%d movement points this turn)." % [
			"Click a hex" if plan_mode else "Shift-click or press P then click a hex",
			selected_unit.moves_left,
		]
	if not bool(plan.get("ok", false)):
		return "Route: %s" % plan.get("text", "unreachable")
	var turns: int = int(plan.get("turns", 0))
	if turns == 0:
		return "Route: %s" % plan.get("text", "")
	return "Route: %d turn%s, %d hexes, %d movement points" % [
		turns, "" if turns == 1 else "s",
		(plan.get("hexes", []) as Array).size() - 1,
		int(plan.get("cost", 0)),
	]


func _update_hud() -> void:
	if game == null or not _ui_built:
		return
	var p := game.player(0)
	var progress := game.research_progress(0)
	var status := "Turn %d   |   %s   |   Gold %d   |   Score %d" % [
		game.turn, p.display_name, p.gold, game.score(0),
	]
	status_label.text = status
	var cur := game.player(game.current_player)
	if game.finished:
		status = "GAME OVER - %s" % (game.player(game.winner_id).display_name if game.winner_id >= 0 else "Nobody")
		status_label.text = status
	if cur != null:
		status_label.add_theme_color_override("font_color", GameData.color_for(game.current_player))
	var tech := "Research: nothing queued"
	if progress["cost"] > 0:
		tech = "Research: %s (%d/%d)" % [progress["name"], progress["current"], progress["cost"]]
	research_label.text = tech
	plan_label.text = _plan_text()

	var lines: Array[String] = []
	if selected_unit != null:
		lines.append("=== %s (hp %d/%d, moves %d/%d) ===" % [
			selected_unit.name(), selected_unit.hp, selected_unit.max_hp,
			selected_unit.moves_left, selected_unit.max_moves,
		])
		lines.append(str(selected_unit.stats().get("desc", "")))
	if selected_city != null:
		var income := game.city_income(selected_city)
		lines.append("=== %s (size %d, hp %d/%d) ===" % [
			selected_city.city_name, selected_city.population, selected_city.hp, selected_city.max_hp,
		])
		lines.append("Income: +%d food, +%d prod, +%d gold, +%d science" % [
			income["food"], income["production"], income["gold"], income["science"]])
		lines.append("Building: %s" % (GameData.unit_name(selected_city.building) if selected_city.building != "" else "nothing"))
		lines.append("Progress: %d / %d" % [
			selected_city.production,
			GameData.unit_cost(selected_city.building) if selected_city.building != "" else 0,
		])
	var t: Tile = game.tile_at(selected_tile)
	if t != null and p.is_explored(selected_tile):
		lines.append("--- %s %s ---" % [t.terrain_name(), ("(%s)" % t.resource) if t.resource != "" else ""])
		lines.append("Yields: %s" % _yield_text_for(t))
		lines.append("Cube: (%d, %d, %d)" % [t.coord.x, t.coord.y, t.coord.z])
		var vis := p.visibility(t.coord)
		lines.append("Fog: %s" % ["seen", "explored", "visible"][vis])
	info_label.text = "\n".join(lines)

	var log_lines: Array[String] = []
	var start := maxi(0, game.history.size() - 8)
	for i in range(start, game.history.size()):
		log_lines.append(game.history[i])
	log_label.text = "\n".join(log_lines)

	_update_build_buttons()
	_update_research_box()
	_release_hud_focus()
	end_turn_button.disabled = game.finished or game.current_player != 0


func _update_build_buttons() -> void:
	for child in build_box.get_children():
		child.queue_free()
	if selected_city == null or selected_city.owner_id != 0:
		return
	var title := _label(build_box, 16)
	title.text = "Train in %s:" % selected_city.city_name
	var row := HBoxContainer.new()
	build_box.add_child(row)
	var my_turn := game.current_player == 0
	for type in GameData.build_order:
		var col := VBoxContainer.new()
		row.add_child(col)
		var cost := GameData.unit_cost(type)
		var gold := cost * 2
		var unlocked: bool = GameData.unit_available(type, game.player(0).researched)
		var train := Button.new()
		train.text = "%s\n%d prod" % [GameData.unit_name(type), cost] if unlocked \
				else "%s\nneeds %s" % [GameData.unit_name(type), game_missing_tech(type)]
		train.tooltip_text = str(GameData.unit_entry(type).get("desc", ""))
		train.disabled = not my_turn or not unlocked
		train.pressed.connect(_on_train.bind(type))
		col.add_child(train)
		var buy := Button.new()
		buy.text = "buy %dg" % gold
		buy.disabled = not my_turn or not game.can_buy(selected_city, type)
		buy.pressed.connect(_on_buy.bind(type))
		col.add_child(buy)
	var cancel := Button.new()
	cancel.text = "Close"
	cancel.pressed.connect(_clear_selection)
	build_box.add_child(cancel)


func _yield_text_for(t: Tile) -> String:
	var y: Array = game.tile_yields(t, 0)
	var parts: Array[String] = []
	for i in 3:
		if int(y[i]) > 0:
			parts.append("%d%s" % [int(y[i]), ["F", "P", "G"][i]])
	return " + ".join(parts) if not parts.is_empty() else "none"


func game_missing_tech(unit_id: String) -> String:
	for req in GameData.unit_entry(unit_id).get("requires", []):
		if not game.player(0).knows_tech(req):
			return GameData.tech_name(req)
	return "?"


func _toggle_research() -> void:
	show_research = not show_research
	if research_box != null:
		research_box.visible = show_research
	_update_research_box()


func _set_plan_mode(on: bool) -> void:
	plan_mode = on
	if plan_button != null:
		plan_button.button_pressed = on
	_update_hud()


func _on_toggle_plan_mode(on: bool) -> void:
	plan_mode = on
	if plan_mode and selected_unit != null and plan_goal == Vector3i.ZERO:
		_message("Plan mode: click a hex to route %s towards it." % selected_unit.name())


func _on_toggle_research_button(on: bool) -> void:
	show_research = on
	if research_box != null:
		research_box.visible = on
	_update_research_box()


func _update_research_box() -> void:
	if research_box == null or not research_box.visible:
		return
	for child in research_box.get_children():
		research_box.remove_child(child)
		child.queue_free()
	var box := VBoxContainer.new()
	research_box.add_child(box)
	var title := _label(box, 17)
	var p := game.player(0)
	title.text = "Technology (%d banked)" % p.science
	for id in p.researched:
		var done := _label(box, 14)
		done.text = "  [x] %s" % GameData.tech_name(id)
		done.add_theme_color_override("font_color", Color(0.55, 0.85, 0.6))
	for id in GameData.researchable_ids(p.researched):
		var b := Button.new()
		var unlocks := GameData.tech_unlocked_units(id)
		var names: Array[String] = []
		for u in unlocks:
			names.append(GameData.unit_name(u))
		b.text = "%s - %d sci%s" % [GameData.tech_name(id), GameData.tech_cost(id),
			("" if names.is_empty() else ", unlocks " + ", ".join(names))]
		b.tooltip_text = _tech_bonus_text(id)
		b.pressed.connect(_on_research.bind(id))
		box.add_child(b)
	var close := Button.new()
	close.text = "Close"
	close.pressed.connect(_toggle_research)
	box.add_child(close)
	_release_hud_focus(research_box)


func _tech_bonus_text(tech_id: String) -> String:
	var parts: Array[String] = []
	for bonus in GameData.tech_bonuses(tech_id):
		var entry: Dictionary = bonus if bonus is Dictionary else {}
		parts.append("+%d %s on %s" % [int(entry.get("amount", 0)), entry.get("yield", ""), GameData.terrain_name(str(entry.get("terrain", "")))])
	return "\n".join(parts) if not parts.is_empty() else "No yield bonus"


func _on_research(tech_id: String) -> void:
	var res := game.research(0, tech_id)
	_message(res.get("text", ""))
	_update_hud()


func _on_train(type: String) -> void:
	if selected_city == null:
		return
	var res := game.set_production(selected_city, type)
	_message(res.get("text", ""))
	_update_hud()
	queue_redraw()


func _on_toggle_yields(on: bool) -> void:
	show_yields = on
	queue_redraw()


func _on_toggle_grid(on: bool) -> void:
	show_grid = on
	queue_redraw()


func _on_buy(type: String) -> void:
	if selected_city == null:
		return
	var res := game.buy_unit(selected_city, type)
	_message(res.get("text", ""))
	_update_hud()
	queue_redraw()


# ---------------------------------------------------------------- drawing ----

func _draw() -> void:
	if game == null:
		return
	var local := game.player(0)
	var size := HexUtil.HEX_SIZE
	for coord in game.tiles.keys():
		var tile: Tile = game.tiles[coord]
		var center := tile.center()
		var vis := local.visibility(coord)
		if vis == GameData.Vis.UNSEEN:
			# Only the fringe of the fog is drawn, so the world fades into black.
			if not _touches_explored(coord):
				continue
			draw_polygon(HexUtil.polygon_points(center, size - 0.8), PackedColorArray([Color(0.07, 0.08, 0.12)]))
			var fog_pts := HexUtil.polygon_points(center, size - 0.8)
			fog_pts.append(fog_pts[0])
			draw_polyline(fog_pts, Color(0.16, 0.18, 0.24), 1.0)
			continue
		var explored := vis == GameData.Vis.EXPLORED
		var fill: Color = GameData.terrain_color(tile.terrain)
		if explored:
			fill = fill.darkened(0.45)
		draw_polygon(HexUtil.polygon_points(center, size - 0.8), PackedColorArray([fill]))
		if show_grid:
			var pts := HexUtil.polygon_points(center, size - 0.8)
			pts.append(pts[0])
			draw_polyline(pts, Color(0, 0, 0, 0.22), 1.0)
		if tile.owner_id >= 0:
			var border := HexUtil.polygon_points(center, size - 2.5)
			border.append(border[0])
			draw_polyline(border, GameData.color_for(tile.owner_id), 2.5)
		if show_yields and not explored:
			_draw_centered(center + Vector2(0, size * 0.55), tile.yield_text(), 11, Color(1, 1, 1, 0.85))
		if tile.resource != "" and not explored:
			_draw_centered(center + Vector2(0, -size * 0.45), tile.resource.capitalize(), 11, Color(1, 0.95, 0.6))

	if selected_tile != Vector3i.ZERO and game.tiles.has(selected_tile) and local.visibility(selected_tile) != GameData.Vis.UNSEEN:
		var pts := HexUtil.polygon_points(game.tiles[selected_tile].center(), size - 1.0)
		pts.append(pts[0])
		draw_polyline(pts, Color(1, 1, 1, 0.9), 3.0)

	for coord in reach.keys():
		var pts := HexUtil.polygon_points(game.tiles[coord].center(), size - 3.0)
		draw_polygon(pts, PackedColorArray([Color(1.0, 0.95, 0.35, 0.16)]))
		pts.append(pts[0])
		draw_polyline(pts, Color(1.0, 0.95, 0.4, 0.75), 2.0)

	if selected_unit != null and game.units.has(selected_unit):
		var atk := HexUtil.polygon_points(game.tiles[selected_unit.coord].center(), size - 3.0)
		atk.append(atk[0])
		draw_polyline(atk, Color(1, 0.35, 0.35, 0.9), 2.5)

	if selected_unit != null and game.units.has(selected_unit) and not plan.is_empty():
		_draw_plan()

	for city in game.cities:
		if not city.is_alive() or local.visibility(city.coord) == GameData.Vis.UNSEEN:
			continue
		_draw_city(city, local)
	for unit in game.units:
		if not unit.is_alive() or local.visibility(unit.coord) == GameData.Vis.UNSEEN:
			continue
		_draw_unit(unit, local)



## The planned multi-turn route: one polyline per turn, coloured from bright
## (this turn) to faint (later turns), with the turn number at the hex the unit
## will camp on and the total at the destination.
func _draw_plan() -> void:
	var hexes: Array = plan.get("hexes", [])
	if hexes.size() < 2:
		return
	var turn_of: Dictionary = plan.get("turn_of_hex", {})
	var size := HexUtil.HEX_SIZE
	var total: int = maxi(1, int(plan.get("turns", 1)))
	var last_turn := 0
	for i in range(hexes.size() - 1):
		var step: Vector3i = hexes[i]
		var next: Vector3i = hexes[i + 1]
		if not game.tiles.has(step) or not game.tiles.has(next):
			continue
		var turn := int(turn_of.get(next, 1))
		var from_center: Vector2 = game.tiles[step].center()
		var to_center: Vector2 = game.tiles[next].center()
		draw_polyline(PackedVector2Array([from_center, to_center]), _plan_color(turn, total), 3.0)
		if turn != last_turn:
			# The unit stops here for the night: mark the camp and the turn it is.
			draw_circle(to_center, 5.0, _plan_color(turn, total))
			_draw_centered(to_center + Vector2(0, -14.0), str(turn), 12, Color(1, 1, 1, 0.9))
			last_turn = turn
	var goal: Vector3i = hexes[hexes.size() - 1]
	if game.tiles.has(goal):
		var goal_center: Vector2 = game.tiles[goal].center()
		draw_arc(goal_center, size * 0.34, 0, TAU, 28, Color(1, 0.9, 0.3), 3.0)
		var turns: int = int(plan.get("turns", 0))
		var caption := "%d turn%s" % [turns, "" if turns == 1 else "s"] if turns > 0 else str(plan.get("text", ""))
		_draw_centered(goal_center + Vector2(0, -size * 0.62), caption, 14, Color(1, 0.95, 0.6))


## Turn 1 is the turn being played, so it is the brightest; later turns fade.
func _plan_color(turn: int, total: int) -> Color:
	var frac := clampf(float(turn - 1) / float(maxi(1, total)), 0.0, 1.0)
	return Color(1.0, 0.92, 0.35).lerp(Color(0.35, 0.85, 1.0), frac)


func _draw_city(city: City, local: Player) -> void:
	var center := city.center()
	var color: Color = GameData.color_for(city.owner_id)
	if not local.is_explored(city.coord):
		color = Color(0.3, 0.3, 0.3)
	draw_circle(center, HexUtil.HEX_SIZE * 0.46, color)
	draw_arc(center, HexUtil.HEX_SIZE * 0.46, 0, TAU, 24, Color(1, 1, 1, 0.9), 2.0)
	_draw_centered(center + Vector2(0, -_city_label_offset()), city.city_name, 14, Color(1, 1, 1))
	_draw_bar(center + Vector2(-18, 18), 36, float(city.hp) / float(city.max_hp), Color(0.2, 0.9, 0.3))


func _draw_unit(unit: Unit, local: Player) -> void:
	var center := unit.center()
	var color: Color = GameData.color_for(unit.owner_id)
	var selected := selected_unit != null and selected_unit.id == unit.id
	draw_circle(center, HexUtil.HEX_SIZE * 0.26, color.darkened(0.55))
	draw_arc(center, HexUtil.HEX_SIZE * 0.26, 0, TAU, 20, color, 3.0)
	if selected:
		draw_arc(center, HexUtil.HEX_SIZE * 0.34, 0, TAU, 24, Color(1, 1, 0.3), 2.0)
	_draw_centered(center, unit.glyph(), 16, Color(1, 1, 1))
	_draw_bar(center + Vector2(-12, 11), 24, float(unit.hp) / float(unit.max_hp), Color(0.9, 0.85, 0.2))
	if unit.owner_id == game.current_player and unit.moves_left <= 0 and not unit.acted:
		_draw_centered(center + Vector2(0, -18), "z", 12, Color(1, 1, 1, 0.6))


func _city_label_offset() -> float:
	return HexUtil.HEX_SIZE * 0.72


func _touches_explored(coord: Vector3i) -> bool:
	var local := game.player(0)
	for n in HexUtil.neighbors(coord):
		if local.visibility(n) != GameData.Vis.UNSEEN:
			return true
	return false


func _draw_bar(pos: Vector2, width: float, frac: float, color: Color) -> void:
	draw_rect(Rect2(pos, Vector2(width, 4)), Color(0, 0, 0, 0.6))
	draw_rect(Rect2(pos, Vector2(width * clampf(frac, 0.0, 1.0), 4)), color)


func _draw_centered(pos: Vector2, text: String, size: int, color: Color) -> void:
	var font := ThemeDB.fallback_font
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	draw_string(font, pos - Vector2(w * 0.5, 0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
