extends GdUnitTestSuite
## Every way from the table back to the main menu, with code of the table still waiting for the next frame.
##
## A scene change takes the table out of the tree at once and frees it a little later in the same frame. Done in the
## middle of the frame's signal (a question card answers there), every wait that began after the question opened, an
## army that is just coming in for one, had its turn on a table without a tree. The exported game ends there.
##
## Real: scenes/main.tscn as the current scene, the real cards and their buttons, the real menu scene.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const MENU := "scenes/startup_menu.tscn"


## Table code that waits frame by frame. It never asks for the tree itself: a red run counts, it does not crash.
class LateWait extends Node:
	var seen: Dictionary

	func run() -> void:
		var tree := get_tree()
		while true:
			await tree.process_frame
			seen.turns += 1
			_look()
			_look.call_deferred()

	func _look() -> void:
		if not is_inside_tree():
			seen.without_tree += 1


var _main: Node
var _root_before: Array
var _scene_before: Node


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	UpdateChecker.set_enabled(false)   # the menu must not reach the network from a test
	_root_before = E2EBoot.root_children(get_tree())
	_scene_before = get_tree().current_scene
	_main = load(E2EBoot.MAIN_SCENE).instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main   # as in the game: only the current scene is taken away
	await E2EBoot.settle(get_tree())


func after_test() -> void:
	ProjectSettings.set_setting("niemandsland/open_game_school", false)
	var scene := get_tree().current_scene
	if scene != null and scene != _scene_before:
		scene.queue_free()
	await get_tree().process_frame
	get_tree().current_scene = _scene_before
	_main = null
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func test_end_battle(timeout := 60000) -> void:
	_main.end_battle_btn.pressed.emit()
	await _leaves(func() -> void: _press("End Battle", "Yes, Exit"))


func test_the_host_left(timeout := 60000) -> void:
	_main.network_manager.command_received.emit("session_ended", {}, 1)
	await _leaves(func() -> void: _press("Host left", "Back to menu"))


## The chooser's Cancel is a button: it acts on input, before the physics step.
func test_the_table_setup_is_cancelled(timeout := 60000) -> void:
	await _leaves(RoundHarness.cancel_table_setup.bind(_main))


func test_a_lesson_is_left(timeout := 60000) -> void:
	await _leaves(RoundHarness.leave_lesson.bind(_main))


## A static function's wait is no part of the table: it wakes once more after the table is gone and has to end there.
func test_a_strike_waiting_for_the_dice_ends_with_the_table(timeout := 60000) -> void:
	SoloHarness.start(_main)
	var figure := Node3D.new()
	figure.set_meta("game_unit", GameUnit.new())
	_main.add_child(figure)
	var path := PackedVector2Array([Vector2.ZERO, Vector2(0.15, 0.0)])
	var over := [false]
	var strike := func() -> void:
		await RoundHarness.strike_behind_the_dice(_main, [{"node": figure, "inches": 6.0, "path": path}])
		over[0] = true
	strike.call()
	assert_bool(over[0]).override_failure_message("the strike did not wait for the dice").is_false()
	_main.end_battle_btn.pressed.emit()
	await _leaves(func() -> void: _press("End Battle", "Yes, Exit"))
	await E2EBoot.settle(get_tree())
	assert_bool(over[0]).override_failure_message("the strike went on with a table that is gone").is_true()


## The autosave's five minutes are over in the table's last frame.
func test_the_last_frame_writes_no_autosave(timeout := 60000) -> void:
	var clock := SoloHarness.autosave(_main).find_children("*", "Timer", false, false)[0] as Timer
	await _leaves_unsaved(clock.start.bind(0.001))


## The computer ends the round after the answer, still in the same signal.
func test_a_round_that_ends_in_the_last_frame_writes_no_autosave(timeout := 60000) -> void:
	var next_round := func() -> void: _main.opr_army_manager.round_advanced.emit(2)
	await _leaves_unsaved(func() -> void: get_tree().process_frame.connect(next_round, CONNECT_ONE_SHOT))


func _leaves_unsaved(and_then: Callable) -> void:
	var piece := Node3D.new()   # an empty table is never saved
	piece.add_to_group("selectable")
	_main.object_manager.add_child(piece)
	var saved: Array = []
	SoloHarness.autosave(_main).test_slot_dir = "user://"
	SoloHarness.autosave(_main).autosaved.connect(func(path: String) -> void: saved.append(path))
	_main.end_battle_btn.pressed.emit()
	await _leaves(func() -> void:
		_press("End Battle", "Yes, Exit")
		and_then.call())
	assert_array(saved).override_failure_message("the table was saved while it was left: %s" % [saved]).is_empty()


## Starts a wait on the table, leaves by `leave` (called outside the frame's signal, as input is) and holds the wait's count.
func _leaves(leave: Callable) -> void:
	var seen := {"turns": 0, "without_tree": 0}
	await E2EBoot.settle(get_tree())   # the question stands and waits
	await get_tree().physics_frame   # outside the signal every open wait has had its turn, so this one comes after them
	var late := LateWait.new()
	late.seen = seen
	_main.add_child(late)
	late.run()
	leave.call()
	var deadline := Time.get_ticks_msec() + 30000
	while not _in_the_menu() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_bool(_in_the_menu()).override_failure_message("the main menu did not come").is_true()
	assert_bool(is_instance_valid(_main)).override_failure_message("the table is still there").is_false()
	assert_int(seen.turns).override_failure_message("the wait on the table never had a turn").is_greater(0)
	assert_int(seen.without_tree).override_failure_message("code of the table went on after the table had left the tree").is_equal(0)


func _in_the_menu() -> bool:
	var scene := get_tree().current_scene
	return scene != null and scene.scene_file_path.ends_with(MENU)


func _press(title: String, text: String) -> void:
	for card: Node in _main.get_children():
		if card is PromptCard and card.title == title:
			for button: Button in card.find_children("*", "Button", true, false):
				if button.text == text:
					button.pressed.emit()
					return
	fail("no button '%s' on a card '%s'" % [text, title])


## End Battle while a load waits for the computer's running turn: the table goes, and the wait ends with it.
func test_end_battle_during_a_restore(timeout := 60000) -> void:
	var path := "user://end_battle_restore.nml"
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)
	var loading := [false]
	(func() -> void:
		await ReplacedTable.load_while_computer_plays(_main, path)
		loading[0] = true
	).call()
	var deadline := Time.get_ticks_msec() + 5000
	while not ReplacedTable.leaving(_main) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_bool(ReplacedTable.leaving(_main)).override_failure_message("the load never waited for the computer").is_true()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	_main.end_battle_btn.pressed.emit()
	await _leaves(func() -> void: _press("End Battle", "Yes, Exit"))
	await E2EBoot.settle(get_tree())
	assert_bool(loading[0]).override_failure_message("the load went on after the table was gone").is_false()

## A guest who keeps the table can still end the battle even if the host never sent the last answer.
func test_end_battle_after_leaving_the_host(door: String, wait: String, test_parameters := [
	["stay", "ambush"], ["disconnect", "ambush"], ["failed", "ambush"],
	["stay", "attack"], ["disconnect", "attack"], ["version", "attack"],
]) -> void:
	var state: Dictionary = _main.save_manager.serialize_game_state()
	state["_host_version"] = _main.network_manager.get_game_version()
	_main.network_manager.table_number.open_room()
	state["table_number"] = _main.network_manager.table_number.wire()
	state["turn_state"] = 0 if wait == "ambush" else 1
	state["ambush_placing"] = 1 if wait == "ambush" else 0
	state["open_attack"] = 3 if wait == "attack" else 0
	await preload("res://test/support/army_import_flow.gd").join(_main, state)
	assert_bool(CoreActivation.result_pending(_main)).is_true()
	match door:
		"stay":
			_main.network_manager.command_received.emit("session_ended", {}, 1)
			await E2EBoot.settle(get_tree())
			_press("Host left", "Stay")
		"disconnect":
			_main.disconnect_button.pressed.emit()
		"failed":
			_main.internet_lobby.relay_reconnect_failed.emit("room gone")
		"version":
			_main.network_manager.version_rejected.emit("later", "earlier")
	assert_bool(CoreActivation.result_pending(_main)).is_false()
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(1)
	_main.end_battle_btn.pressed.emit()
	await _leaves(func() -> void: _press("End Battle", "Yes, Exit"))
