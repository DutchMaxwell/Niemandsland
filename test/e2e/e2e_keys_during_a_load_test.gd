extends GdUnitTestSuite
## A file is loading: its figures join the table one after the other, and until the last one stands the joined Heroes are
## only names from the file. F11 (the computer takes its side) waits until the game is there, and who asks for the joined
## Heroes meanwhile gets none instead of a name.
## Real: the main scene, a started game against the computer, both lists through the import door, the file through the Load
## dialog's hand-over, the host's table through the guest's door, the keys through the viewport.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")
const SAVE := "user://keys_during_a_load.nml"

var _t: SkirmishTable
var _in_gap := 0   # frames of the load in which a joined Hero is only a name


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


func _row(id: String, called: String, size: int, rules: Array = [], joins: Variant = null) -> Dictionary:
	return {"id": id, "selectionId": id + "s", "name": called, "size": size, "cost": 100, "quality": 4, "defense": 5, "rules": rules,
		"joinToUnit": joins, "combined": false, "items": [], "upgrades": [], "selectedUpgrades": [], "weapons": [], "loadout": [{
		"type": "ArmyBookWeapon", "id": id + "w", "name": "Rifle", "range": 24, "attacks": 1, "count": size, "specialRules": []}]}


## A started game: the player on seat 1, the computer on seat 2, a unit with a joined Hero on both sides, saved.
func _saved_game(room := "S") -> void:
	_t = await SkirmishTable.boot(self, room)
	_t.main.set_table_system("gf", "the test")
	for seat in [1, 2]:
		var hero := _row("h%d" % seat, "Captain %d" % seat, 1, [{"id": "r", "name": "Hero"}], "u%ds" % seat)
		await _t.import_data({"id": "l%d" % seat, "name": "List %d" % seat, "gameSystem": "gf", "specialRules": [],
			"units": [_row("u%d" % seat, "Squad %d" % seat, 5), hero]}, seat, seat == 2 and room == "S")
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	var at := -20.0
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for i in unit.models.size():
			(unit.models[i] as ModelInstance).node.global_position = Vector3((at + i * 1.4) * 0.0254, 0.0, (-14.0 if unit.unit_properties["player_id"] == 1 else 14.0) * 0.0254)
		at += 9.0
	await E2EBoot.settle(get_tree())
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)


## Builds the table again (`build`: the file is loaded) and runs `each` in every frame in which a joined Hero is only a name.
func _load(each: Callable, build := SoloHarness.load_file.bind(SAVE)) -> void:
	_in_gap = 0
	var watch := func() -> void:
		for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
			var heroes: Array = unit.unit_properties.get("attached_heroes", [])
			if not heroes.is_empty() and heroes[0] is String:
				_in_gap += 1
				each.call()
				return
	get_tree().process_frame.connect(watch)
	await build.call(_t.main)
	get_tree().process_frame.disconnect(watch)
	assert_int(_in_gap).override_failure_message("fixture: the load had no frame with a Hero that is only a name").is_greater(0)
	await E2EBoot.settle(get_tree())


func _key(code: Key, ctrl := false, shift := false) -> void:
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.pressed = down
		event.ctrl_pressed = ctrl
		event.shift_pressed = shift
		_t.main.get_viewport().push_input(event)


## What the table shows: every unit with its side's marks, its Heroes and where its figures stand.
func _table() -> Dictionary:
	var seen := {"round": _t.main.opr_army_manager.current_round, "phase": _t.main.opr_army_manager.game_phase,
		"objects": _t.main.object_manager.get_child_count(), "selected": _t.main.object_manager.get_selected_objects().size()}
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		seen[unit.get_name()] = [unit.is_activated, unit.get_alive_count(),
			unit.get_attached_heroes().map(func(h: GameUnit) -> String: return h.get_name()),
			unit.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position.snapped(Vector3.ONE * 0.001))]
	return seen


func test_f11_waits_for_the_loaded_game(timeout := 120000) -> void:
	await _saved_game()
	await _load(func() -> void: pass)
	var loaded := _table()
	await _load(_key.bind(KEY_F11))
	assert_dict(_table()).override_failure_message("the computer played while the game was loading").is_equal(loaded)
	assert_bool(_t.main._solo_ai_busy).override_failure_message("the computer's turn is still open").is_false()
	_key(KEY_F11)   # the game is there: the key works again
	var until := Time.get_ticks_msec() + 30000
	while not _table()["Squad 2"][0] and Time.get_ticks_msec() < until:
		await _t.runner.simulate_frames(2)
	assert_bool(_table()["Squad 2"][0]).override_failure_message("F11 does nothing after the load").is_true()


func test_nobody_gets_a_name_for_a_joined_hero(timeout := 120000) -> void:
	await _saved_game()
	await _nobody_gets_a_name(SoloHarness.load_file.bind(SAVE))


## The same for a guest whose table is built from the host's.
func test_nor_does_a_guest_who_joins(timeout := 120000) -> void:
	await _saved_game("O")
	_t.seat_guest(30.0)
	ArmyImportFlow.send_state(_t.main, 2)
	_t.net.is_host = false
	var state: Dictionary = {}
	for f: Dictionary in _t.net.wire:
		if str(f["t"]) == "sync_game_state":
			state = bytes_to_var(var_to_bytes(f["p"]["state"]))
	assert_dict(state).override_failure_message("fixture: the host sent no table").is_not_empty()
	_t.net.command_received.emit.call_deferred("rules_state", {"level": RulesAutomation.Level.AUTOMATIC, "wants": [1, 2], "line": ""}, 1)
	await _nobody_gets_a_name(ArmyImportFlow.join.bind(state))


func _nobody_gets_a_name(build: Callable) -> void:
	var wrong := []
	await _load(func() -> void:
		for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
			wrong.append_array(unit.get_attached_heroes().filter(func(h: Variant) -> bool: return not h is GameUnit))
			AiActRecorder._spawn_rule_strings(unit)
			UnitUtils.get_combined_unit_models((unit.models[0] as ModelInstance).node), build)
	assert_array(wrong).override_failure_message("a joined Hero was handed out as a name").is_empty()
	for seat in [1, 2]:
		assert_array(_table()["Squad %d" % seat][2]).override_failure_message("the Hero is not joined after the load") \
			.is_equal(["Captain %d" % seat])
