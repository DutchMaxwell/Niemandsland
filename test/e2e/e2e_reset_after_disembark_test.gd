extends GdUnitTestSuite
## E2E, community report (issue 5600): a unit that leaves its transport inside its activation and then switches the
## movement mode ("Reset and switch") was put back where it STARTED the activation - its spot on the army tray - without
## being embarked: stuck there. The way back after a Disembark ends where the unit left the transport. Real main.tscn,
## real Disembark and selector doors, units built by hand.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Transport := preload("res://test/support/transport_facade.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(unit_name: String, at: Vector3, models: int) -> GameUnit:
	var positions: Array = []
	for i in models:
		positions.append(at + Vector3(0.04 * i, 0.0, 0.0))
	var u := E2EBoot.make_unit(_main, 1, unit_name, positions)
	_main.opr_army_manager.game_units[u.unit_id] = u
	var rifle := OPRApiClient.OPRWeapon.new()   # an army-book profile: without one the core does not take the unit
	rifle.name = "Rifle"
	rifle.range_value = 24
	rifle.attacks = 1
	rifle.count = models
	var src := OPRApiClient.OPRUnit.new()
	src.weapons.assign([rifle])
	u.source_type = "opr"
	u.source_data = src
	return u


func _spots(u: GameUnit) -> Array:
	return u.get_alive_models_with_attached().map(func(m: ModelInstance) -> Vector3: return m.node.global_position)


func _off_by(u: GameUnit, spots: Array) -> float:
	var now := _spots(u)
	var far := 0.0
	for i in now.size():
		far = maxf(far, ((now[i] as Vector3) - (spots[i] as Vector3)).length())
	return far / INCH


func _resets() -> int:
	return _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains("is back at its start")).size()


## Presses `mode` and confirms the card if one opens; true when a card asked.
func _switch(mode: int) -> bool:
	Transport.press_mode(_main, mode)   # not awaited: it waits on the card
	await _runner.simulate_frames(2)
	var card: PromptCard = null
	for c in _main.get_children():
		if c is PromptCard and not (c as Node).is_queued_for_deletion():
			card = c
	if card != null:
		card.ok_button.pressed.emit()
		await _runner.simulate_frames(3)
	return card != null


func test_reset_and_switch_after_a_disembark_stays_where_the_unit_left_the_transport(timeout := 120000) -> void:
	var tray := Node3D.new()
	_main.add_child(tray)
	tray.global_position = Vector3(0.0, 0.0, 1.2)
	_main.opr_army_manager.army_trays[1] = tray
	var truck := _unit("Truck", Vector3.ZERO, 1)
	truck.unit_properties["special_rules"] = ["Transport(6)"]
	var riders := _unit("Riders", Vector3(0.1, 0.0, 0.0), 2)
	assert_bool(_main.opr_army_manager.set_unit_embarked(riders, truck, true)).override_failure_message("fixture: embark").is_true()
	var parked := _spots(riders)
	assert_bool(CoreActivation.open_session(_main, riders)).override_failure_message("fixture: no activation").is_true()
	Transport.disembark(_main, riders)
	await _runner.simulate_frames(3)
	assert_object(_main.opr_army_manager.transport_of(riders)).is_null()
	var exit := _spots(riders)
	assert_float(_off_by(riders, parked)).override_failure_message("fixture: the exit moved the unit").is_greater(6.0)
	Transport.select(_main, riders)
	await _switch(ObjectManager.MovementCap.RUSH)
	assert_float(_off_by(riders, exit)).override_failure_message("switched right after the exit: the unit left its exit spot").is_less(0.1)
	for m: ModelInstance in riders.get_alive_models_with_attached():
		m.node.global_position += Vector3(2.0 * INCH, 0.0, 0.0)
	Transport.select(_main, riders)
	assert_int(_resets()).override_failure_message("nothing moved since the exit: no reset").is_equal(0)
	await _switch(ObjectManager.MovementCap.ADVANCE)
	assert_int(_resets()).override_failure_message("a move since the exit is reset, once").is_equal(1)
	assert_float(_off_by(riders, exit)).override_failure_message("Reset and switch does not end at the exit").is_less(0.1)
