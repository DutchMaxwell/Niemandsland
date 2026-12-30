extends GdUnitTestSuite
## A save made after the final scoring keeps the battle over, on the REAL scenes/main.tscn.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const SoloHarness := preload("res://test/support/solo_harness.gd")
const RoundHarness := preload("res://test/support/round_harness.gd")
const PRACTICE_ARMY := "res://assets/tutorial/tutorial_army_p1.json"
const RUNNING := "user://e2e_finished_save_running.nml"
const FINISHED := "user://e2e_finished_save_finished.nml"
const AGAIN := "user://e2e_finished_save_again.nml"
const AUTOSAVES := "user://e2e_finished_save_autosaves"

var _root_before: Array
var _runner: GdUnitSceneRunner
var _main: Node
var _real_net: Node
var _fake_net: Node


func before_test() -> void:
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(get_tree(), 6)
	_real_net = _main.network_manager


func after_test() -> void:
	_main.network_manager = _real_net
	if _fake_net != null:
		_fake_net.free()
		_fake_net = null
	for p in [RUNNING, FINISHED, AGAIN, AUTOSAVES.path_join("autosave_1.nml"), AUTOSAVES]:
		if FileAccess.file_exists(p) or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(p)):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	ProjectSettings.set_setting("niemandsland/pending_load_path", "")
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _result_words() -> String:
	var layer: Node = _main.find_child("GameOverLayer", true, false)
	return "" if layer == null else (layer.find_child("Summary", true, false) as Label).text


func _close_result() -> void:
	var layer: Node = _main.find_child("GameOverLayer", true, false)
	if layer != null:
		layer.free()


## A solo battle in its last round with one list on the table.
func _battle() -> void:
	var am: OPRArmyManager = _main.opr_army_manager
	var army = await am.api_client._parse_tts_api_response(FileAccess.get_file_as_string(PRACTICE_ARMY))
	army.player_id = 1
	am.armies[1] = army
	await am.spawn_army(army)
	SoloHarness.start(_main)
	am.start_game()
	am.current_round = 4
	await Boot.settle(get_tree(), 4)


func test_a_finished_battle_stays_finished_after_a_load(timeout := 90000) -> void:
	await _battle()
	assert_int(_main.save_manager.save_game(RUNNING)).is_equal(OK)
	RoundHarness.finish_match(_main)
	await Boot.settle(get_tree(), 4)
	var words := _result_words()
	assert_str(words).contains("rounds played")
	assert_int(_main.save_manager.save_game(FINISHED)).is_equal(OK)

	# a running battle's file: no result, not even the old panel, and the round goes on
	await SoloHarness.load_file(_main, RUNNING)
	await Boot.settle(get_tree(), 4)
	assert_bool(RoundHarness.is_game_finished(_main)).is_false()
	assert_str(_result_words()).is_equal("")

	# the finished battle's file: over again, with the same words
	await SoloHarness.load_file(_main, FINISHED)
	await Boot.settle(get_tree(), 4)
	assert_bool(RoundHarness.is_game_finished(_main)).is_true()
	assert_str(_main.next_round_btn.text).is_equal("Game over")
	assert_bool(_main.next_round_btn.disabled).is_true()
	assert_str(_result_words()).is_equal(words)


## A load replaces the table while F11 runs its whole-turn cleanup: the file's finished result stands and no old turn goes on.
func test_a_finished_battle_stays_finished_when_replaced_during_f11_cleanup(timeout := 90000) -> void:
	await _battle()
	assert_int(_main.save_manager.save_game(RUNNING)).is_equal(OK)
	RoundHarness.finish_match(_main)
	await Boot.settle(get_tree(), 4)
	var words := _result_words()
	assert_int(_main.save_manager.save_game(FINISHED)).is_equal(OK)
	await SoloHarness.load_file(_main, RUNNING)
	await Boot.settle(get_tree(), 4)
	assert_bool(RoundHarness.is_game_finished(_main)).is_false()
	SoloHarness.instant(_main, false)
	(func() -> void: await _main._run_solo_ai_turn()).call()
	await SoloHarness.load_file(_main, FINISHED)
	await Boot.settle(get_tree(), 6)
	assert_bool(RoundHarness.is_game_finished(_main)).is_true()
	assert_str(_main.next_round_btn.text).is_equal("Game over")
	assert_bool(_main.next_round_btn.disabled).is_true()
	assert_str(_result_words()).is_equal(words)

## A finished battle's file, written here, and then a table without a computer controller, as after a restart.
func _finished_file_on_a_fresh_table() -> String:
	await _battle()
	RoundHarness.finish_match(_main)
	await Boot.settle(get_tree(), 4)
	var words := _result_words()
	assert_int(_main.save_manager.save_game(FINISHED)).is_equal(OK)
	_close_result()
	_main.solo_controller.free()
	_main.solo_controller = null
	_main.solo_ai_slots = {}
	return words


func test_a_fresh_table_keeps_the_result_for_the_next_save(timeout := 90000) -> void:
	var words: String = await _finished_file_on_a_fresh_table()
	await SoloHarness.load_file(_main, FINISHED)
	await Boot.settle(get_tree(), 4)
	assert_bool(RoundHarness.is_game_finished(_main)).is_true()
	assert_int(_main.save_manager.save_game(AGAIN)).is_equal(OK)
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(AGAIN))
	assert_str(str(saved["game_state"]["match_over"])).is_equal(words)


func test_the_guest_in_the_room_gets_the_result_with_the_load(timeout := 90000) -> void:
	var words: String = await _finished_file_on_a_fresh_table()
	_fake_net = _recording_host()
	_main.network_manager = _fake_net
	await SoloHarness.load_file(_main, FINISHED)
	await Boot.settle(get_tree(), 4)
	var pushed: Array = _fake_net.sent.filter(func(s: Array) -> bool: return str(s[0]) == "sync_game_state")
	assert_array(pushed).is_not_empty()
	assert_str(str((pushed[0][1]["state"] as Dictionary).get("match_over", ""))).is_equal(words)
	_main.network_manager = _real_net
	_fake_net.free()   # in the body: the orphan count is taken before after_test
	_fake_net = null


func test_a_computer_seat_ticked_again_reopens_the_game_at_both_tables(timeout := 90000) -> void:
	await _battle()
	_main.solo_ai_slots = {3: true}   # a co-op table: the computer sits on P3
	_main.solo_coop_table = true
	RoundHarness.finish_match(_main)
	await Boot.settle(get_tree(), 4)
	_close_result()
	_fake_net = _recording_host()
	_main.network_manager = _fake_net

	RoundHarness.set_ai_seat(_main, false, 3)
	RoundHarness.set_ai_seat(_main, true, 3)
	await Boot.settle(get_tree(), 4)
	assert_bool(RoundHarness.is_game_finished(_main)).is_false()
	assert_str(_main.next_round_btn.text).is_not_equal("Game over")
	var seats: Array = _fake_net.sent.filter(func(s: Array) -> bool: return str(s[0]) == "sync_ai_slots")
	assert_int(seats.size()).is_equal(2)

	# the same table as the guest's: its own game is over, then the host's two messages arrive
	_fake_net.is_host = false
	RoundHarness.network_command(_main, "match_over", {"text": "the first result"}, 1)
	await Boot.settle(get_tree(), 4)
	assert_bool(RoundHarness.is_game_finished(_main)).is_true()
	_close_result()
	for message: Array in seats:
		RoundHarness.network_command(_main, "sync_ai_slots", message[1], 1)
	await Boot.settle(get_tree(), 4)
	assert_bool(RoundHarness.is_game_finished(_main)).is_false()
	assert_str(_main.next_round_btn.text).is_not_equal("Game over")

	# so the next result is shown here too
	RoundHarness.network_command(_main, "match_over", {"text": "the second result"}, 1)
	await Boot.settle(get_tree(), 4)
	assert_str(_result_words()).is_equal("the second result")
	_main.network_manager = _real_net
	_fake_net.free()
	_fake_net = null


## The host of a room with one guest, which only records what it sends.
func _recording_host() -> Node:
	var src := GDScript.new()
	src.source_code = "extends \"res://scripts/network_manager.gd\"\nvar sent: Array = []\n" \
		+ "func is_multiplayer_active() -> bool:\n\treturn true\n" \
		+ "func _is_session_host() -> bool:\n\treturn is_host\n" \
		+ "func broadcast_log_event(_c: int, _t: String, _a: bool = false, _d: String = \"\") -> void:\n\tpass\n" \
		+ "func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:\n" \
		+ "\tsent.append([type, payload, target_peer])\n\treturn true\n"
	assert_int(src.reload()).is_equal(OK)
	var net: Node = src.new()
	net.is_host = true
	net.connected_peers.append(2)
	return net


## A table that plays by hand has no result of its own: it shows the file's result, its players open the next round, and
## that round's autosave carries none.
func test_a_table_that_plays_by_hand_goes_on_from_a_finished_file(timeout := 90000) -> void:
	var words: String = await _finished_file_on_a_fresh_table()
	await SoloHarness.load_file(_main, FINISHED)
	await Boot.settle(get_tree(), 4)
	# a room without an agreement on Automatic falls back to Manual, with no computer seat
	_main.solo_ai_slots = {}
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	RoundHarness.update_round_button(_main)
	assert_str(_result_words()).is_equal(words)
	assert_bool(_main.next_round_btn.disabled).is_false()
	_close_result()
	var autosave: AutosaveController = _main.find_child("AutosaveController", true, false)
	autosave.test_slot_dir = AUTOSAVES
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(AUTOSAVES))
	_main.next_round_btn.pressed.emit()
	await Boot.settle(get_tree(), 4)
	SoloHarness.action_confirm(_main).resolve(true)
	await Boot.settle(get_tree(), 6)
	assert_int(_main.opr_army_manager.current_round).is_equal(5)
	assert_bool(RoundHarness.is_game_finished(_main)).is_false()
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(AUTOSAVES.path_join("autosave_1.nml")))
	assert_str(str(saved["game_state"]["match_over"])).is_equal("")


## The host of a guest's table leaves for good and the guest saves the copy. A result that stood stays in the file; the
## words of an earlier battle do not come back once the room has set up the next one.
func test_a_copy_carries_the_result_of_its_own_battle_only(next_battle: bool, test_parameters := [[true], [false]]) -> void:
	await _battle()
	_fake_net = _recording_host()
	_fake_net.is_host = false
	_main.network_manager = _fake_net
	RoundHarness.network_command(_main, "match_over", {"text": "the first result"}, 1)
	await Boot.settle(get_tree(), 4)
	_close_result()
	_main.network_manager = _real_net
	_fake_net.free()
	_fake_net = null
	if next_battle:
		_main.opr_army_manager.clear_all()
		await _battle()
	_real_net.left_as_guest.emit()
	await Boot.settle(get_tree(), 4)
	assert_int(_main.save_manager.save_game(AGAIN)).is_equal(OK)
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(AGAIN))
	assert_str(str(saved["game_state"]["match_over"])).is_equal("" if next_battle else "the first result")
	await SoloHarness.load_file(_main, AGAIN)
	await Boot.settle(get_tree(), 4)
	assert_bool(RoundHarness.is_game_finished(_main)).is_equal(not next_battle)
