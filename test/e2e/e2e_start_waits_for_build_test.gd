extends GdUnitTestSuite
## A shared start waits while a table build (army stream complete, models still loading) holds
## the restore lock. Seat settlement must not spend the votes or send PLAYING; when the build ends
## the start runs and opens round one.

const SkirmishTable := preload("res://test/support/skirmish_table.gd")
const GROWTH_KEY := "growth_piercing_growth"

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _until(ready: Callable, limit_ms := 15000) -> bool:
	var end := Time.get_ticks_msec() + limit_ms
	while not ready.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	return ready.call()


func _room() -> void:
	_t = await SkirmishTable.boot(self, "O")
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_t.net.table_rebuilding = _t.main.save_manager.is_restore_in_flight
	_t.net.undeployed_seats = _t._real_net.undeployed_seats
	_t.net.on_the_way_back = _t._real_net.on_the_way_back
	_t.net.remote_game_phase_changed.connect(_t.main._on_remote_game_phase_changed)
	_t.net.connected_peers = [42]
	_t.net.validated_peers = {42: true}
	_t.net.peer_to_slot = {1: 1, 42: 2}
	_t.net.slot_to_peer = {1: 1, 2: 42}
	_t.net.token_to_slot = {"tok-1": 1, "tok-2": 2}
	_t.net._ready_by_slot = {1: true, 2: true}
	_t.net.seats_away = {2: Time.get_ticks_msec()}
	_t.seed_room([1, 2], RulesAutomation.Level.AUTOMATIC)
	_t.net.wire.clear()


func _playing_frames() -> Array:
	return _t.net.wire.filter(
		func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.get("m") == "_rpc_set_game_phase"
	)


func _growth() -> int:
	for u in _t.main.opr_army_manager.get_all_game_units():
		var gu := u as GameUnit
		if gu != null and gu.get_name() == "Hive":
			return int(gu.unit_properties.get(GROWTH_KEY, 0))
	return -1


func _table_with_growth() -> void:
	var grower := _t.unit("gf", 1, "Hive", 1, 12, -20.0, 0.0, {}, ["Piercing Growth"])
	grower.unit_properties["faction_folder"] = "alien_hives"
	_t.unit("gf", 2, "Foe", 1, 12, 20.0, 0.0)


func test_start_waits_for_build_then_opens_round_one() -> void:
	await _room()
	_table_with_growth()
	var gen: int = _t.main.save_manager.begin_restore(SaveManager.Restore.RECEIVE)
	assert_bool(_t.main.save_manager.is_restore_in_flight()).is_true()

	_t.net.seat_is_settled(2)
	await _t.runner.simulate_frames(4)

	(
		assert_bool(_t.net.all_players_ready())
		. override_failure_message("the votes were spent during the build")
		. is_true()
	)
	(
		assert_bool(_t.main.opr_army_manager.is_deployment_phase())
		. override_failure_message("the table went to PLAYING during the build")
		. is_true()
	)
	(
		assert_array(_playing_frames())
		. override_failure_message("PLAYING went out during the build")
		. is_empty()
	)

	_t.main.save_manager.end_restore(gen)
	(
		assert_bool(await _until(_started))
		. override_failure_message("the opening did not come after the build ended")
		. is_true()
	)
	(
		assert_array(_playing_frames())
		. override_failure_message("the held start did not go out once the build ended")
		. is_not_empty()
	)
	assert_int(_growth()).override_failure_message("round one's Growth marker").is_equal(1)
	(
		assert_int(_t.main._hotseat_side_on_turn())
		. override_failure_message("nobody is on turn")
		. is_not_equal(0)
	)


func _hold_restore(started: Array[bool]) -> void:
	await _t.main.save_manager.begin_restore(SaveManager.Restore.RECEIVE)
	started[0] = true


func _started() -> bool:
	if _t.main.opr_army_manager.is_deployment_phase():
		return false
	return _growth() == 1 and _t.main._hotseat_side_on_turn() != 0


func test_two_builds_in_a_row_hold_the_start_between_them() -> void:
	await _room()
	_table_with_growth()
	var first: int = _t.main.save_manager.begin_restore(SaveManager.Restore.RECEIVE)
	var second_started: Array[bool] = [false]
	_hold_restore(second_started)
	_t.net.seat_is_settled(2)
	await _t.runner.simulate_frames(4)
	(
		assert_bool(_t.main.opr_army_manager.is_deployment_phase())
		. override_failure_message("the table went to PLAYING during the first build")
		. is_true()
	)
	(
		assert_array(_playing_frames())
		. override_failure_message("PLAYING went out during the first build")
		. is_empty()
	)

	_t.main.save_manager.end_restore(first)
	await _t.runner.simulate_frames(4)
	(
		assert_bool(second_started[0])
		. override_failure_message("the second build did not wait for the first")
		. is_true()
	)
	(
		assert_bool(_t.main.opr_army_manager.is_deployment_phase())
		. override_failure_message("the start slipped in between two builds")
		. is_true()
	)
	(
		assert_array(_playing_frames())
		. override_failure_message("PLAYING went out between two builds")
		. is_empty()
	)

	_t.main.save_manager.end_restore()
	(
		assert_bool(await _until(_started))
		. override_failure_message("the start did not come after the second build ended")
		. is_true()
	)
	(
		assert_array(_playing_frames())
		. override_failure_message("the held start did not go out after the second build ended")
		. is_not_empty()
	)


func test_start_after_build_takes_the_votes_back_for_an_undeployed_army() -> void:
	await _room()
	_table_with_growth()
	var foe := _t.main.opr_army_manager.get_game_units_for_player(2)[0] as GameUnit
	var model := foe.models[0] as ModelInstance
	model.node.global_position = Vector3(200.0, 0.0, 0.0) * SkirmishTable.INCH
	var gen: int = _t.main.save_manager.begin_restore(SaveManager.Restore.RECEIVE)

	_t.net.seat_is_settled(2)
	await _t.runner.simulate_frames(4)
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()).is_true()
	assert_array(_playing_frames()).is_empty()
	assert_bool(_t.net.all_players_ready()).is_true()

	_t.main.save_manager.end_restore(gen)
	await _t.runner.simulate_frames(6)
	(
		assert_bool(_t.main.opr_army_manager.is_deployment_phase())
		. override_failure_message("an undeployed army was allowed to start")
		. is_true()
	)
	(
		assert_array(_playing_frames())
		. override_failure_message("PLAYING went out for an undeployed army")
		. is_empty()
	)
	(
		assert_bool(_t.net.is_slot_ready(2))
		. override_failure_message("the undeployed seat's vote was not taken back")
		. is_false()
	)
