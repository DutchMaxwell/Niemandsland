extends GdUnitTestSuite
## A held Ambush unit that stands on the table is judged like any other placed unit at all three
## deployment doors: a zone break is warned and allowed, an impossible place is refused (#5920).
## A held unit still on its tray and a mission reserve say nothing.

const Import := preload("res://test/support/army_import_flow.gd")
const RollOff := preload("res://test/support/roll_off_facade.gd")
const INCH := 0.0254
const GUEST_PEER := 2

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _log_text() -> String:
	var out := ""
	for e in _t.main.battle_log.entries():
		out += str((e as Dictionary).get("text", e)) + "\n"
	return out


func _valid(pid: int) -> GameUnit:
	return _t.unit(
		"gff", pid, "Guard%d" % pid, 1, 3, -10.0 if pid == 1 else 10.0, -18.0 if pid == 1 else 18.0
	)


func _held(pid: int, title: String, x_in: float, z_in: float) -> GameUnit:
	var u := _t.unit("gff", pid, title, 1, 3, x_in, z_in, {}, ["Ambush"])
	u.unit_properties["ambush_reserve"] = true
	return u


func _hotseat() -> void:
	_t = await SkirmishTable.boot(self, "H")
	SoloHarness.instant(_t.main, false)
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	_t.main.opr_army_manager.current_round = 1


func _room() -> void:
	_t = await SkirmishTable.boot(self, "O")
	SoloHarness.instant(_t.main, false)
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	_t.main.opr_army_manager.current_round = 1
	_t.net.connected_peers.append(GUEST_PEER)
	_t.net.validated_peers[GUEST_PEER] = true
	_t.net.peer_to_slot = {1: 1, GUEST_PEER: 2}
	_t.net.slot_to_peer = {1: 1, 2: GUEST_PEER}
	_t.net.human_slots = [2]
	Import.wire_ready(_t.main, _t.net)


## A guided solo deployment with one held Ambush unit on the player's tray at the Done strip.
func _guided_held() -> Array:
	_t = await SkirmishTable.boot(self, "S")
	SoloHarness.instant(_t.main, false)
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	var held := _held(1, "Stalkers", 60.0, 0.0)
	var facade := RollOff.new(_t.main)
	facade.set_solo_fsm(
		{
			"phase": "side",
			"winner_is_ai": false,
			"human_turn": false,
			"human_out": false,
			"objectives": [],
			"blocked_normal": Callable(),
			"blocked_flying": Callable(),
			"seed": 5,
			"w": 1.8288,
			"d": 1.2192,
			"human_placed": {},
			"outcome": []
		}
	)
	await facade.begin_side(false)
	return [held, facade]


func _drag(gu: GameUnit, target_x_in: float, target_z_in: float) -> bool:
	var from: Vector3 = (gu.models[0] as ModelInstance).node.global_position
	await _t.walk(
		gu, target_x_in - from.x / INCH, target_z_in - from.z / INCH, ObjectManager.MovementCap.OFF
	)
	var at: Vector3 = (gu.models[0] as ModelInstance).node.global_position
	return absf(at.x / INCH - target_x_in) < 0.2 and absf(at.z / INCH - target_z_in) < 0.2


func test_held_unit_outside_zone_is_warned_at_start_by_hand(timeout := 120000) -> void:
	await _hotseat()
	_valid(2)
	_held(1, "Stalkers", 0.0, 0.0)
	await _t.press_start()
	(
		assert_bool(_t.main.opr_army_manager.is_deployment_phase())
		. override_failure_message("Start stayed refused: %s" % _log_text())
		. is_false()
	)
	(
		assert_str(_log_text())
		. override_failure_message("no zone hint names the held unit: %s" % _log_text())
		. contains("⚠ Stalkers stands")
	)


func test_held_unit_outside_zone_is_warned_at_ready_online(timeout := 120000) -> void:
	await _room()
	_valid(1)
	_held(1, "Stalkers", 0.0, 0.0)
	await _t.press_start()
	(
		assert_bool(_t.net.is_local_ready())
		. override_failure_message("Ready was refused: %s" % _log_text())
		. is_true()
	)
	assert_bool(_t.main.opr_army_manager.is_deployment_phase()).is_true()
	(
		assert_str(_log_text())
		. override_failure_message("no zone hint names the held unit: %s" % _log_text())
		. contains("⚠ Stalkers stands")
	)


func test_held_unit_outside_zone_is_warned_at_guided_done(timeout := 120000) -> void:
	var pair: Array = await _guided_held()
	var held: GameUnit = pair[0]
	var facade = pair[1]
	(
		assert_bool(await _drag(held, -6.0, -10.0))
		. override_failure_message(
			"precondition: the real drag of the held unit onto the table must land"
		)
		. is_true()
	)
	assert_bool(SoloController.unit_in_reserve(held)).is_true()
	facade.press_strip()
	await _t.runner.simulate_frames(3)
	(
		assert_bool(_t.main.opr_army_manager.is_deployment_phase())
		. override_failure_message("Done stayed refused: %s" % _log_text())
		. is_false()
	)
	(
		assert_str(_log_text())
		. override_failure_message("Done closed without a hint: %s" % _log_text())
		. contains("⚠ Stalkers stands")
	)


func test_guided_normal_unit_outside_zone_is_warned_once(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "S")
	SoloHarness.instant(_t.main, false)
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	var unit := _t.unit("gff", 1, "Scouts", 1, 3, 60.0, 0.0)
	_t.unit("gff", 2, "Foe", 1, 3, 60.0, 10.0)
	var facade := RollOff.new(_t.main)
	facade.set_solo_fsm(
		{
			"phase": "side",
			"winner_is_ai": false,
			"human_turn": false,
			"human_out": false,
			"objectives": [],
			"blocked_normal": Callable(),
			"blocked_flying": Callable(),
			"seed": 5,
			"w": 1.8288,
			"d": 1.2192,
			"human_placed": {},
			"outcome": []
		}
	)
	await facade.begin_side(false)
	assert_bool(await _drag(unit, -6.0, -10.0)).override_failure_message(
		"precondition: the real drag of the unit onto the table must land"
	).is_true()
	facade.human_done_one()
	await _t.runner.simulate_frames(3)
	facade.press_strip()
	await _t.runner.simulate_frames(3)
	assert_int(_log_text().count("⚠ Scouts stands")).override_failure_message(
		"the guided deployment warned the unit twice: %s" % _log_text()
	).is_equal(1)


func test_held_unit_on_tray_says_nothing_at_start(timeout := 120000) -> void:
	await _hotseat()
	_valid(2)
	_valid(1)
	var held := _held(1, "Stalkers", 60.0, 0.0)
	await _t.press_start()
	(
		assert_bool(_t.main.opr_army_manager.is_deployment_phase())
		. override_failure_message("a held unit on its tray refused the start: %s" % _log_text())
		. is_false()
	)
	assert_str(_log_text()).not_contains("⚠ Stalkers")
	assert_str(_log_text()).not_contains("Stalkers deploys normally")
	assert_bool(SoloController.unit_in_reserve(held)).is_true()


func test_mission_reserve_on_table_says_nothing_at_start(timeout := 120000) -> void:
	await _hotseat()
	_valid(2)
	_valid(1)
	var rescue := _held(1, "Rescue Team", 0.0, 0.0)
	rescue.unit_properties["mission_reserve"] = true
	await _t.press_start()
	(
		assert_bool(_t.main.opr_army_manager.is_deployment_phase())
		. override_failure_message(
			"a mission reserve on the table refused the start: %s" % _log_text()
		)
		. is_false()
	)
	assert_str(_log_text()).not_contains("⚠ Rescue Team")
	assert_str(_log_text()).not_contains("Rescue Team deploys normally")
	assert_bool(SoloController.unit_in_reserve(rescue)).is_true()
