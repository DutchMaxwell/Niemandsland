extends GdUnitTestSuite
## E2E regression tests for saving, loading, clearing, or deleting models during the 1.5 s army spawn
## drop animation (OPRArmyManager._animate_tray_drop): drop tweens and callbacks must never touch freed
## nodes, and a save taken mid-drop must persist settled surface height (y == 0.0) without any delay.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const PRACTICE_ARMY := "res://assets/tutorial/tutorial_army_p1.json"
const SAVE_EMPTY := "user://test_drop_empty.nml"
const SAVE_ARMY := "user://test_drop_army.nml"

var _root_before: Array
var _runner: GdUnitSceneRunner
var _main: Node


func before_test() -> void:
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_cleanup_files()
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(get_tree(), 6)


func after_test() -> void:
	_cleanup_files()
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _cleanup_files() -> void:
	for p in [SAVE_EMPTY, SAVE_ARMY]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))


func _spawn_practice_army() -> void:
	var am: OPRArmyManager = _main.opr_army_manager
	var text := FileAccess.get_file_as_string(PRACTICE_ARMY)
	assert_str(text).is_not_empty()
	var army = await am.api_client._parse_tts_api_response(text)
	assert_object(army).is_not_null()
	army.player_id = 1
	am.armies[1] = army
	await am.spawn_army(army)
	assert_int(am.get_all_game_units().size()).is_equal(4)


## Exact S-03 mid-drop repro: import an army, then save and immediately reload while the 1.5 s tray
## drop is still descending. The saved models must rest on the table surface (y == 0.0) and waiting
## past TRAY_DROP_DURATION must trigger zero freed-model callback errors.
func test_save_and_load_during_army_drop_has_no_freed_callbacks_and_saves_surface_y(timeout := 90000) -> void:
	await _spawn_practice_army()
	# Immediately save while the 1.5 s drop animation is still running (no settle delay).
	assert_int(_main.save_manager.save_game(SAVE_ARMY)).is_equal(OK)
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SAVE_ARMY))
	var objs: Array = saved.get("objects", [])
	assert_int(objs.size()).is_equal(24)
	for o in objs:
		var pos: Array = (o as Dictionary).get("position", [0.0, 99.0, 0.0])
		assert_float(float(pos[1])).override_failure_message(
			"mid-drop save stored floating model y=%f" % float(pos[1])).is_equal_approx(0.0, 0.001)

	# Immediately reload (frees all 24 models from the original spawn) and wait past TRAY_DROP_DURATION.
	assert_int(await _main.save_manager.load_game(SAVE_ARMY)).is_equal(OK)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	var units: Array = _main.opr_army_manager.get_all_game_units()
	assert_int(units.size()).is_equal(4)
	var count := 0
	for u in units:
		for m in (u as GameUnit).models:
			count += 1
			assert_float((m as ModelInstance).node.global_position.y).is_equal_approx(0.0, 0.001)
	assert_int(count).is_equal(24)


## Loading an empty save mid-drop (without calling save_game first) frees all descending models while
## their drop tweens are still live; waiting past TRAY_DROP_DURATION must emit zero script errors.
func test_load_empty_during_army_drop_cancels_drop_tweens_without_errors(timeout := 90000) -> void:
	assert_int(_main.save_manager.save_game(SAVE_EMPTY)).is_equal(OK)
	await _spawn_practice_army()
	# Reload the empty table immediately mid-drop (save_game is NOT called after spawn).
	assert_int(await _main.save_manager.load_game(SAVE_EMPTY)).is_equal(OK)
	assert_int(_main.opr_army_manager.get_all_game_units().size()).is_equal(0)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	assert_int(_main.opr_army_manager.get_all_game_units().size()).is_equal(0)


## Deleting a single model node mid-drop must invalidate only that model's drop tween without errors,
## while surviving models still finish cleanly at y == 0.0.
func test_freeing_single_model_during_army_drop_leaves_survivors_clean(timeout := 90000) -> void:
	await _spawn_practice_army()
	var units: Array = _main.opr_army_manager.get_all_game_units()
	var doomed_unit: GameUnit = units[0] as GameUnit
	var doomed_node: Node3D = (doomed_unit.models[0] as ModelInstance).node
	var survivor_node: Node3D = (doomed_unit.models[1] as ModelInstance).node
	doomed_node.queue_free()
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	assert_bool(is_instance_valid(doomed_node)).is_false()
	assert_bool(is_instance_valid(survivor_node)).is_true()
	assert_float(survivor_node.global_position.y).is_equal_approx(0.0, 0.001)


class ReloadErrors extends Logger:
	var errors: Array[String] = []

	func _log_error(fn: String, _file: String, _line: int, code: String, reason: String, _notify: bool,
			kind: int, _trace: Array) -> void:
		if kind == Logger.ERROR_TYPE_SCRIPT:
			errors.append("%s: %s" % [fn, reason if not reason.is_empty() else code])

	func _log_message(_message: String, _error: bool) -> void:
		pass


func test_card_refresh_waits_for_the_saved_hero_links(timeout := 90000) -> void:
	await _spawn_practice_army()
	var manager: OPRArmyManager = _main.opr_army_manager
	var units := manager.get_all_game_units()
	var host := units[0]
	var hero := units.back() as GameUnit
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	_main.unit_dock.rebuild()
	assert_int(_main.save_manager.save_game(SAVE_ARMY)).is_equal(OK)

	# Deliver the strip timer tick between model spawns, while a saved hero ID is still a string.
	var ticks: Array = []
	var tick := func() -> void:
		var loading := manager.get_game_unit_by_id(host.unit_id)
		if not ticks.is_empty() or loading == null or not loading.unit_properties.get("attached_heroes", []).has(hero.unit_id):
			return
		for child in _main.unit_dock.get_children():
			if child is Timer and not child.one_shot:
				ticks.append(child)
				child.timeout.emit()
	var log := ReloadErrors.new()
	get_tree().process_frame.connect(tick)
	OS.add_logger(log)
	var result: int = await _main.save_manager.load_game(SAVE_ARMY)
	OS.remove_logger(log)
	get_tree().process_frame.disconnect(tick)
	assert_int(result).is_equal(OK)
	assert_int(ticks.size()).is_equal(1)
	assert_array(log.errors).is_empty()
	var loaded := manager.get_game_unit_by_id(host.unit_id)
	var joined := manager.get_game_unit_by_id(hero.unit_id)
	assert_object(joined).is_not_null().is_not_same(hero)
	assert_array(loaded.get_attached_heroes()).is_equal([joined])
	assert_object(joined.get_attached_to()).is_same(loaded)
	await Boot.settle(get_tree())
