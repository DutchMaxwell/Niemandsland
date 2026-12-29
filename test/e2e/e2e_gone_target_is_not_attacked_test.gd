extends GdUnitTestSuite
## The target of an attack leaves the table by another hand while the attacker's activation is open: it falls, its unit is deleted or it
## goes aboard a transport. Then it is neither shot nor charged from the core's older board, and the activation can still end.
## Real: main.tscn, Start, the attack doors, the wounds card, the frames of the other table.

const INCH := 0.0254
const GUEST := 2
const STOPS := "The table has changed."

var _t: SkirmishTable
var _mine: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		if is_instance_valid(_t.main) and _t.net != null:
			_t.main.object_manager._network_manager = _t.real_net()
		_t.teardown()
	_t = null


## Mine with a 24" rifle at 0, the enemy's two models `at_in` inches away. This player is on turn and pressed Activate.
func _table(seat: String, at_in: float, sys := "gf") -> void:
	_t = await SkirmishTable.boot(self, seat)
	if seat == "O":
		_t.seat_guest(20.0)
		_t.main.object_manager._network_manager = _t.net
	SoloHarness.instant(_t.main)
	_t.main.opr_army_manager.current_round = 2
	_mine = _t.unit(sys, 1, "Mine", 1, 3, 0.0, 0.0)
	_foe = _t.unit(sys, 2, "Foe", 2, 3, at_in, 0.0)
	for u: GameUnit in [_mine, _foe]:
		for m: ModelInstance in u.models:
			m.node.reparent(_t.main.object_manager)
	await _t.runner.simulate_frames(3)


func _start() -> void:
	assert_bool(await _t.start(_mine)).override_failure_message("fixture: the activation did not open: %s" % [_t.lines]).is_true()


func _frame(method: String, args: Array) -> void:
	_t.net._on_raw_command(GUEST, MPCommand.encode("rpc", 1, {"m": method, "a": args}, _t.net.table_number.wire()))


## The wounds card sets model `i` of the enemy unit to `left` wounds; 0 takes it off, more brings a fallen one back.
func _wounds(i: int, left: int) -> void:
	var m: ModelInstance = _foe.models[i]
	if _t.net != null:
		_frame("sync_model_wounds", [_foe.unit_id, i, left, left > 0])
	elif left > 0 and not m.is_alive:
		_t.main.radial_menu_controller._revive_single_model(m, _foe)
	else:
		m.wounds_current = left
		m.is_alive = left > 0
		_t.main.radial_menu_controller._on_wounds_changed(m, left)


func _gone(how: String) -> void:
	match how:
		"dead":
			for i in _foe.models.size():
				_wounds(i, 0)
		"deleted": _t.main.radial_menu_controller._delete_unit({"game_unit": _foe})
		"aboard": _foe.unit_properties["embarked_in"] = "a transport"
	await _t.runner.simulate_frames(3)


func _session() -> Dictionary:
	return CoreActivation._sessions.get(_mine.unit_id, {})


## After a cast or a die the board stays as measured, but a target that has left the table is not attacked from it. End stays open.
func test_a_target_that_is_gone_is_not_attacked(seat: String, how: String, melee: bool, measured: String, test_parameters := [
	["S", "dead", false, "cast"], ["O", "dead", false, "cast"], ["H", "deleted", false, "cast"], ["H", "aboard", false, "cast"],
	["S", "dead", true, "cast"], ["O", "dead", true, "cast"], ["H", "deleted", true, "cast"], ["H", "aboard", true, "cast"],
	["H", "dead", false, "dice"], ["H", "aboard", true, "dice"], ["H", "dead", false, ""]]) -> void:
	await _table(seat, 10.0)
	await _start()
	if not measured.is_empty():
		_session()[measured] = true
	await _gone(how)
	await _t.main._run_human_attack(_mine, _foe, melee)
	await _t.runner.simulate_frames(3)
	assert_int(_t.count(STOPS)).override_failure_message("%s: %s" % [how, _t.lines]).is_equal(1)
	assert_int(int(_mine.unit_properties.get("shot_round", -1))).is_equal(-1)
	assert_int(int(_mine.unit_properties.get("fought_round", -1))).is_equal(-1)
	assert_bool(CoreActivation.session_open(_mine.unit_id)).override_failure_message("the activation closed").is_true()
	await _t.end(_mine)
	assert_int(_t.count("Mine activated")).override_failure_message("End was held up: %s" % [_t.lines]).is_equal(1)


## One volley at two units: when one of them is gone, nothing is thrown at either.
func test_a_volley_at_two_units_stops_when_one_is_gone() -> void:
	await _table("H", 10.0)
	var other := _t.unit("gf", 2, "Other", 1, 3, 10.0, 8.0)
	await _start()
	_session()["cast"] = true
	await _gone("dead")
	assert_bool(await CoreActivation.human_shoot_split(_t.main, _mine, other, _foe, ["Rifle"])).is_true()
	assert_int(_t.count(STOPS)).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(int(_mine.unit_properties.get("shot_round", -1))).is_equal(-1)
	assert_bool(CoreActivation.session_open(_mine.unit_id)).is_true()


## The target falls by hand while the dice of the shooter's Dangerous terrain test roll, which come before its shot.
func test_a_target_that_goes_during_the_ground_test_is_not_shot() -> void:
	await _table("H", 10.0)
	SoloHarness.instant(_t.main, false)
	var o: Node3D = _t.main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(1.5 * INCH, 0.0, 1.5 * INCH))] = TerrainRules.TerrainType.DANGEROUS
	await _start()
	await _t.walk(_mine, 0.0, 3.0, CoreActivation.CAP_ADVANCE)
	_t.main.seed_tray_rng(1)
	SoloHarness.fire(_t.main, _mine, _foe)
	var t0 := Time.get_ticks_msec()
	while not _session().has("ground_rolling") and Time.get_ticks_msec() - t0 < 5000:
		await get_tree().process_frame
	assert_bool(_session().has("ground_rolling")).override_failure_message("fixture: no test rolls: %s" % [_t.lines]).is_true()
	await _gone("dead")
	while _t.count(STOPS) == 0 and int(_mine.unit_properties.get("shot_round", -1)) < 0 and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	assert_int(_t.count(STOPS)).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(int(_mine.unit_properties.get("shot_round", -1))).is_equal(-1)
	assert_bool(CoreActivation.session_open(_mine.unit_id)).is_true()
