extends GdUnitTestSuite
## Spec 97 (step 97.14b): the table's "Opponent…" opens the setup's step-04 page in table mode. Bring NACHTMAHR puts
## its list into the chosen seat through the table's own loader; Two players opens the import on Player 2; Esc closes
## and changes nothing. The list index and the list come from a stub AiLists (no network); the shared rules are
## seeded, so the parse never asks the API. Red before: the game menu had no "Opponent…".

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const FIXTURE := "res://test/fixtures/setup_opponent/probe_list.json"
const MANIFEST := {"probe": {"name": "Probe", "lists": [{"points": 100, "file": "_e2e_table_opponent_probe.json"}]}}


const CACHED := "user://ai_lists_cache_v36/_e2e_table_opponent_probe.json"


class Lists extends AiLists:
	func manifest() -> Dictionary:
		return MANIFEST


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.api_client._common_rules_cache[2] = {"rules": [], "traits": []}   # 2 = gf: no API call
	TableOpponentLayer.lists_override = auto_free(Lists.new())
	DirAccess.make_dir_recursive_absolute(CACHED.get_base_dir())
	FileAccess.open(CACHED, FileAccess.WRITE).store_string(FileAccess.get_file_as_string(FIXTURE))


func after_test() -> void:
	TableOpponentLayer.lists_override = null
	DirAccess.remove_absolute(CACHED)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _open() -> Node:
	var button := _main.find_child("OpponentBtn", true, false) as Button
	assert_object(button).override_failure_message("no Opponent… in the game menu").is_not_null()
	if button == null:
		return null
	assert_str(button.text).is_equal("Opponent…")
	button.pressed.emit()
	await _runner.simulate_frames(4)
	return _main.find_child("TableOpponentLayer", false, false)


func test_bring_nachtmahr_puts_its_list_into_the_chosen_seat() -> void:
	var layer := await _open()
	if layer == null:
		return
	var page: SetupOpponentStep = layer.get("page")
	assert_bool(page.table_mode).is_true()
	(page.find_child("CreateTable", true, false) as Button).pressed.emit()
	for _i in 90:
		if _messages().contains("ready (player 2)"):
			break
		await _runner.simulate_frames(10, 100)
	assert_bool(_main.opr_army_manager.armies.has(2)).override_failure_message("no army in seat 2").is_true()
	assert_bool(_main.solo_ai_slots.has(2)).is_true()
	assert_str(_messages()).contains("ready (player 2)")
	assert_object(_main.find_child("TableOpponentLayer", false, false)).is_null()


func test_unreadable_list_shows_the_picker_label() -> void:
	FileAccess.open(CACHED, FileAccess.WRITE).store_string('{"units":[')
	var layer := await _open()
	if layer == null:
		return
	(layer.find_child("CreateTable", true, false) as Button).pressed.emit()
	await _runner.simulate_frames(3)
	var toast := _main.get_node("UI/SoloActionToast") as Label
	assert_str(toast.text).contains("NACHTMAHR · Probe · 100").not_contains(".json")


func test_opponent_replace_shows_only_the_lock_reason(playing: bool, test_parameters := [[true], [false]]) -> void:
	var held := OPRApiClient.OPRArmy.new()
	held.name = "Original"
	held.player_id = 2
	held.game_system_abbrev = "gf"
	_main.opr_army_manager.armies[2] = held
	_main.solo_ai_slots = {2: true}
	if playing:
		_main.opr_army_manager.start_game()
	else:
		preload("res://test/support/roll_off_facade.gd").new(_main).set_solo_fsm({"phase": "rolloff"})
	var layer := await _open()
	assert_object(layer).is_not_null()
	if layer == null:
		return
	var page: SetupOpponentStep = layer.get("page")
	(page.find_child("CreateTable", true, false) as Button).pressed.emit()
	await _runner.simulate_frames(3)
	var cards := get_tree().root.get_children().filter(func(node): return node is PromptCard)
	assert_int(cards.size()).is_equal(1)
	if cards.size() != 1:
		return
	cards[0].ok_button.pressed.emit()
	await _runner.simulate_frames(4)
	var reason := "Armies are locked once deployment starts. Start a new game to change armies."
	assert_str(_messages()).is_equal(reason)
	assert_object(_main.opr_army_manager.armies.get(2)).is_same(held)
	assert_bool(_main.solo_ai_slots.has(2)).is_true()


func test_two_players_open_the_import_on_player_2() -> void:
	var layer := await _open()
	if layer == null:
		return
	var page: SetupOpponentStep = layer.get("page")
	(page.find_child("Who_local", true, false) as Button).pressed.emit()
	(page.find_child("CreateTable", true, false) as Button).pressed.emit()
	await _runner.simulate_frames(2)
	assert_bool(_main.opr_import_dialog.visible).is_true()
	assert_int(_main.opr_import_dialog.player_option.get_selected_id()).is_equal(2)
	assert_bool(_main.solo_ai_slots.is_empty()).is_true()


func test_esc_closes_and_changes_nothing() -> void:
	var layer := await _open()
	if layer == null:
		return
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	layer._unhandled_key_input(esc)
	await _runner.simulate_frames(2)
	assert_object(_main.find_child("TableOpponentLayer", false, false)).is_null()
	assert_bool(_main.opr_army_manager.armies.is_empty()).is_true()


func _messages() -> String:
	var messages := PackedStringArray()
	for child in _main.get_node("UI").get_children():
		if child is Label and child.is_visible_in_tree():
			messages.append(child.text)
	return "\n".join(messages)


func test_refused_opponent_offers_another_list_and_never_reports_ready() -> void:
	assert_bool(_main.set_table_system("gf", "P1")).is_true()
	# The listed GF opponent has an AoF list in the local cache.
	_main.opr_army_manager.api_client._common_rules_cache[4] = {"rules": [], "traits": []}
	var wrong: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))
	wrong["gameSystem"] = "aof"
	FileAccess.open(CACHED, FileAccess.WRITE).store_string(JSON.stringify(wrong))
	var layer := await _open()
	if layer == null:
		return
	var page: SetupOpponentStep = layer.get("page")
	(page.find_child("CreateTable", true, false) as Button).pressed.emit()
	await _runner.simulate_frames(3)
	assert_str(_messages()).contains("Import refused")
	assert_str(_messages()).contains("Choose another list")
	assert_str(_messages()).not_contains("ready (player 2)")
	assert_bool(_main.opr_army_manager.armies.has(2)).is_false()
	assert_bool(_main.solo_ai_slots.has(2)).is_false()
	assert_array(_main.opr_army_manager.get_game_units_for_player(2)).is_empty()
