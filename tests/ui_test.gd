extends SceneTree
## View-layer tests: the keyboard shortcuts and the HUD's gripes with them.
## The HUD is built headless, then real key events are pushed through it.
## Run with:
##   godot --headless --path . -s res://tests/ui_test.gd

var failures: Array[String] = []
var view: Node2D = null
var _ran := false


## SceneTree scripts run _init() before the tree is live, so the view is built
## on the first frame instead.
func _process(_delta: float) -> bool:
	if _ran:
		return true
	_ran = true
	if _build_view():
		_check_end_turn_shortcuts()
		_check_no_button_takes_focus()
		_check_save_then_end_turn()
	_report()
	return true


func _build_view() -> bool:
	view = load("res://scripts/main.gd").new()
	root.add_child(view)
	if view.get("game") == null:
		failures.append("view: the game did not start")
		return false
	return true


## Space, Enter and the numeric keypad Enter all end the turn.
func _check_end_turn_shortcuts() -> void:
	for entry in [["Space", KEY_SPACE], ["Enter", KEY_ENTER], ["Keypad Enter", KEY_KP_ENTER]]:
		var before: int = view.get("game").turn
		_press(int(entry[1]))
		var after: int = view.get("game").turn
		if after != before + 1 and not bool(view.get("game").finished):
			failures.append("shortcut: %s did not end the turn (%d -> %d)" % [entry[0], before, after])
	print("  Space, Enter and Keypad Enter each end the turn")


## No HUD control may hold keyboard focus: a focused button swallows the
## shortcuts, so Space would re-trigger whatever was clicked last.
func _check_no_button_takes_focus() -> void:
	_open_panels()
	var checked := _buttons(view)
	if checked.is_empty():
		failures.append("focus: no buttons found in the HUD")
	for button in checked:
		if int(button.focus_mode) != int(Control.FOCUS_NONE):
			failures.append("focus: '%s' can take keyboard focus" % button.text)
		if button.has_focus():
			failures.append("focus: '%s' currently holds focus" % button.text)
	print("  %d HUD buttons, none focusable" % checked.size())


## The reported bug: after saving, the End Turn button and shortcut used to open
## the save dialog again instead of finishing the turn.
func _check_save_then_end_turn() -> void:
	view.call("_open_file_dialog", true)
	var dialog: FileDialog = view.get("file_dialog")
	if dialog == null or not dialog.visible:
		failures.append("save: the save dialog did not open")
		return
	# Pretend the player picked a file, the way the dialog does.
	view.call("_on_file_chosen", "user://ui_test/turn.heb")
	if dialog.visible:
		failures.append("save: the dialog stayed open after a file was chosen")
	if not FileAccess.file_exists("user://ui_test/turn.heb"):
		failures.append("save: no file was written")
	var before: int = view.get("game").turn
	_press(KEY_SPACE)
	if view.get("game").turn == before and not bool(view.get("game").finished):
		failures.append("save: Space after saving did not end the turn")
	_press(KEY_KP_ENTER)
	if view.get("game").turn == before and not bool(view.get("game").finished):
		failures.append("save: keypad Enter after saving did not end the turn")
	for button in _buttons(view):
		if button.has_focus():
			failures.append("save: '%s' took focus back after saving" % button.text)
	print("  save then Space / keypad Enter still ends the turn")


## Opens the build and research panels so their buttons get checked too.
func _open_panels() -> void:
	var game: Game = view.get("game")
	var owned := game.cities_of(0)
	if not owned.is_empty():
		view.call("_select_city", owned[0])
	view.call("_set_plan_mode", false)
	if not bool(view.get("show_research")):
		view.call("_toggle_research")


func _press(keycode: int) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	view.call("_handle_key", event)


func _buttons(node: Node) -> Array:
	var out: Array = []
	for child in node.get_children():
		if child is Button:
			out.append(child)
		out.append_array(_buttons(child))
	return out


func _report() -> void:
	if failures.is_empty():
		print("UI TEST PASSED")
		quit(0)
	else:
		print("UI TEST FAILED:")
		for f in failures:
			print("  - %s" % f)
		quit(1)
