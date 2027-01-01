extends GdUnitTestSuite
## Core Rules 3.6.1, Ambush. Place from the tray before the first activation.
## Both the pickup and the release must recognise the current arrival pool.

const Reserve := preload("res://test/support/reserve_facade.gd")
var _t: SkirmishTable
var _mine: GameUnit
var _theirs: GameUnit
var _held: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## The local player is side 1 online, including when the guest owns that side.
func _offer(seat: String, owner: int, rule: String) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "O":
		_t.seat_guest(5.0)
	elif seat == "G":
		_t.net.is_host = false
		_t.net.peer_to_slot = {1: 2, 2: 1}
	if seat in ["O", "G"]:
		Reserve.connect_drag_owner(_t.main, _t.net)
	_t.main.opr_army_manager.current_round = 1 if rule == "Rapid Ambush" else 2
	_mine = _t.unit("gff", 1, "Mine", 1, 3, -8.0, 0.0)
	_theirs = _t.unit("gff", 2, "Theirs", 1, 3, 8.0, 0.0)
	_held = _t.unit("gff", owner, "Reserve", 1, 3, 60.0, 0.0, {}, [rule] if rule != "Mission Reserve" else [])
	_held.unit_properties["ambush_reserve"] = true
	if rule == "Mission Reserve":
		_held.unit_properties["mission_reserve"] = true
		_held.unit_properties["mission_arrival_round"] = 2
	if rule == "Rapid Ambush":
		Reserve.rapid_ambush_round_one(_t.main)
	elif seat == "S":
		Reserve.solo_round_start(_t.main, 2)
	elif seat == "G":
		_t.net.turn_state_received.emit(0)
		_t.net.command_received.emit("ambush_placing", {"slot": 1}, 1)
		_t.net.command_received.emit("request_ambush_turn", {"slot": 1, "round": 2}, 1)
	else:
		Reserve.start_round(_t.main, 1)
	await _t.runner.simulate_frames(5)
	assert_bool(Reserve.prompt_open(_t.main)).is_true()
	assert_bool(Reserve.in_arrival_pool(_t.main, _held)).is_true()


@warning_ignore("unused_parameter")
func test_drag_from_tray_then_confirm(seat: String, owner: int, rule: String, test_parameters := [
	["H", 1, "Ambush"], ["H", 2, "Ambush"], ["S", 1, "Ambush"], ["O", 1, "Ambush"], ["G", 1, "Ambush"],
	["H", 1, "Mission Reserve"], ["S", 1, "Mission Reserve"], ["O", 1, "Mission Reserve"], ["G", 1, "Mission Reserve"],
	["H", 1, "Rapid Ambush"], ["H", 2, "Rapid Ambush"],
]) -> void:
	await _offer(seat, owner, rule)
	await _t.walk(_held, -60.0, -12.0, ObjectManager.MovementCap.OFF)
	var pos: Vector3 = _held.models[0].node.global_position
	assert_float(pos.x).is_equal_approx(0.0, 0.001)
	assert_float(pos.z).is_equal_approx(-12.0 * SkirmishTable.INCH, 0.001)
	Reserve.confirm_placed(_t.main)
	await _t.runner.simulate_frames(6)
	if seat == "G":   # the guest names its unit, the host makes it arrive
		assert_array(Reserve.guest_named(_t)).is_equal([_held.unit_id])
		Reserve.host_takes(_t, _held)
	assert_bool(SoloController.unit_in_reserve(_held)).is_false()
	assert_bool(Reserve.in_arrival_pool(_t.main, _held)).is_false()
	if Reserve.prompt_open(_t.main):
		Reserve.keep_waiting(_t.main)
		await _t.runner.simulate_frames(4)


@warning_ignore("unused_parameter")
func test_only_the_open_pool_can_move(which: String, test_parameters := [
	["other side"], ["already deployed"], ["prompt closed"],
]) -> void:
	await _offer("H", 1, "Ambush")
	var unit := _theirs if which == "other side" else _mine
	if which == "prompt closed":
		Reserve.keep_waiting(_t.main)
		await _t.runner.simulate_frames(6)
		assert_bool(Reserve.prompt_open(_t.main)).is_false()
		unit = _held
	assert_bool(Reserve.in_arrival_pool(_t.main, unit)).is_false()
	var before: Vector3 = unit.models[0].node.global_position
	await _t.walk(unit, -60.0 if unit == _held else 0.0, -12.0, ObjectManager.MovementCap.OFF)
	assert_vector(unit.models[0].node.global_position).is_equal_approx(before, Vector3.ONE * 0.001)
	assert_bool(SoloController.unit_in_reserve(_held)).is_true()
	if Reserve.prompt_open(_t.main):
		Reserve.keep_waiting(_t.main)
		await _t.runner.simulate_frames(4)
