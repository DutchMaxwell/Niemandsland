extends GdUnitTestSuite
## `PENDING_EPOCH_GRANT_SCOPE` (198): Custodian Brothers Dash (`timing: "end_of_activation"`, `per_round: true`)
## leaves pre-move Bounding and runs once per round at the end of the unit's activation, reusing the existing
## drag + End activation controls for the human and `CoreActivation.dash_step` for the AI. Below 198 stays unchanged.
const INCH := 0.0254
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int
var _lines: Array = []


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.lesson_paused(_main)
	_lines = []
	_main.battle_log.entry_added.connect(_tap)


func after_test() -> void:
	_main.battle_log.entry_added.disconnect(_tap)
	CoreActivation.reset_all(_main)
	AiActRecorder.rules_epoch = _epoch_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _tap(e: Dictionary) -> void:
	_lines.append(str(e["text"]))


func _make_dash_unit(player: int, x_in: float, rules: Array = ["Dash"]) -> GameUnit:
	return ParityTable._make_unit(_main, {
		"player": player, "name": "Custodian", "models": 1, "x_in": x_in, "z_step_in": 0.0,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf",
		"faction_folder": "custodian_brothers", "rules": rules,
	}, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})


func test_dash_leaves_pre_move_bounding_and_opens_dash_roll_at_198() -> void:
	var gu := _make_dash_unit(1, 0.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 11

	AiActRecorder.rules_epoch = 198
	assert_dict(CoreActivation.bounding_roll(gu, rng)).is_empty()
	assert_float(CoreActivation.bounding_worst_reach_in(gu)).is_equal(0.0)
	var d: Dictionary = CoreActivation.dash_roll(gu, rng)
	assert_str(str(d.get("rule", ""))).is_equal("Dash")
	assert_int(int(d.get("dice", 0))).is_equal(1)
	assert_int(int(d.get("plus", 0))).is_equal(1)
	assert_bool(float(d.get("inches", 0.0)) >= 2.0 and float(d.get("inches", 0.0)) <= 4.0).is_true()

	AiActRecorder.rules_epoch = 197
	var old_b: Dictionary = CoreActivation.bounding_roll(gu, rng)
	assert_str(str(old_b.get("rule", ""))).is_equal("Dash")
	assert_float(CoreActivation.bounding_worst_reach_in(gu)).is_equal(4.0)
	assert_dict(CoreActivation.dash_roll(gu, rng)).is_empty()


func test_human_dash_opens_existing_drag_window_on_end_and_closes_on_second_end() -> void:
	AiActRecorder.rules_epoch = 198
	var gu := _make_dash_unit(1, 0.0)
	var _foe := ParityTable._make_unit(_main, {
		"player": 2, "name": "Target", "models": 1, "x_in": 12.0, "z_step_in": 0.0,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf",
		"faction_folder": "battle_brothers", "rules": [],
	}, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	assert_bool(CoreActivation.open_session(_main, gu)).is_true()
	gu.unit_properties["shot_round"] = 1
	CoreActivation.last_target = _foe

	var stay_open: bool = await CoreActivation.end(_main, gu)
	assert_bool(stay_open).is_true()
	assert_bool(CoreActivation.dash_open(gu.unit_id)).is_true()
	assert_int(int(gu.unit_properties.get("dash_round", -1))).is_equal(1)
	var b: Dictionary = CoreActivation.bands(_main, gu)
	assert_bool(int(b.get("advance", 0)) >= 2 and int(b.get("advance", 0)) <= 4).is_true()
	assert_bool(_lines.any(func(l: String) -> bool: return l.begins_with("Dash: Custodian rolled"))).is_true()
	# Post-shot Dash drag is routed through the open Dash allowance instead of being rejected as "already shot".
	assert_bool(_main.attacked_unit_drag_refused(gu, 1.5)).is_false()

	var second_end: bool = await CoreActivation.end(_main, gu)
	assert_bool(second_end).is_false()
	assert_bool(CoreActivation.dash_open(gu.unit_id)).is_false()
	# Once per round (`per_round: true`): a second activation in the same round does not re-open Dash.
	CoreActivation.close_session(_main, gu.unit_id)
	assert_bool(CoreActivation.open_session(_main, gu)).is_true()
	CoreActivation.last_target = _foe
	assert_bool(await CoreActivation.end(_main, gu)).is_false()
	assert_bool(CoreActivation.dash_open(gu.unit_id)).is_false()


func test_shaken_human_dash_unit_recovers_without_opening_dash_at_198() -> void:
	AiActRecorder.rules_epoch = 198
	var gu := _make_dash_unit(1, 0.0)
	var _foe := ParityTable._make_unit(_main, {
		"player": 2, "name": "Target", "models": 1, "x_in": 12.0, "z_step_in": 0.0,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf",
		"faction_folder": "battle_brothers", "rules": [],
	}, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	gu.is_shaken = true
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	assert_dict(CoreActivation.dash_roll(gu, rng)).is_empty()
	assert_bool(CoreActivation.open_session(_main, gu)).is_true()
	var stay_open: bool = await CoreActivation.end(_main, gu)
	assert_bool(stay_open).is_false()
	assert_bool(CoreActivation.dash_open(gu.unit_id)).is_false()
	assert_int(int(gu.unit_properties.get("dash_round", -1))).is_equal(-1)


func test_immobile_human_dash_unit_does_not_open_dash_at_198() -> void:
	AiActRecorder.rules_epoch = 198
	var gu := _make_dash_unit(1, 0.0, ["Dash", "Immobile"])
	var _foe := ParityTable._make_unit(_main, {
		"player": 2, "name": "Target", "models": 1, "x_in": 12.0, "z_step_in": 0.0,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf",
		"faction_folder": "battle_brothers", "rules": [],
	}, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	assert_dict(CoreActivation.dash_roll(gu, rng)).is_empty()
	assert_bool(CoreActivation.open_session(_main, gu)).is_true()
	gu.unit_properties["shot_round"] = 1
	CoreActivation.last_target = _foe
	var stay_open: bool = await CoreActivation.end(_main, gu)
	assert_bool(stay_open).is_false()
	assert_bool(CoreActivation.dash_open(gu.unit_id)).is_false()
	assert_int(int(gu.unit_properties.get("dash_round", -1))).is_equal(-1)


func test_ai_dash_step_stays_inert_at_197() -> void:
	AiActRecorder.rules_epoch = 197
	var gu := _make_dash_unit(2, 0.0)
	var _foe := ParityTable._make_unit(_main, {
		"player": 1, "name": "Enemy", "models": 1, "x_in": 12.0, "z_step_in": 0.0,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf",
		"faction_folder": "battle_brothers", "rules": [],
	}, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	var node: Node3D = (gu.models[0] as ModelInstance).node
	var start_pos := node.global_position

	assert_dict(CoreActivation.dash_step(_main.solo_controller, gu)).is_empty()
	assert_vector(node.global_position).is_equal(start_pos)


func test_ai_dash_step_moves_once_per_round_at_198() -> void:
	AiActRecorder.rules_epoch = 198
	var gu := _make_dash_unit(2, 0.0)
	var _foe := ParityTable._make_unit(_main, {
		"player": 1, "name": "Enemy", "models": 1, "x_in": 12.0, "z_step_in": 0.0,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf",
		"faction_folder": "battle_brothers", "rules": [],
	}, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	var node: Node3D = (gu.models[0] as ModelInstance).node
	var start_pos := node.global_position

	var r: Dictionary = CoreActivation.dash_step(_main.solo_controller, gu)
	assert_str(str(r.get("rule", ""))).is_equal("Dash")
	var moved_in := node.global_position.distance_to(start_pos) / INCH
	assert_bool(moved_in >= 1.9 and moved_in <= 4.05).is_true()
	assert_int(int(gu.unit_properties.get("dash_round", -1))).is_equal(1)
	# Once per round (`per_round: true`): a second call in the same round does not move again.
	assert_dict(CoreActivation.dash_step(_main.solo_controller, gu)).is_empty()


func test_blocked_ai_dash_still_advances_table_rng_at_198() -> void:
	AiActRecorder.rules_epoch = 198
	var gu := _make_dash_unit(2, 0.0)
	# Ring the unit on all 8 bearings inside the 1" exclusion zone so `plain_move` is blocked after `tray_dash` rolls D3+1".
	for i in 8:
		var ang := i * PI / 4.0
		var foe := ParityTable._make_unit(_main, {
			"player": 1, "name": "Blocker_%d" % i, "models": 1, "x_in": cos(ang) * 1.6, "z_step_in": 0.0,
			"quality": 4, "defense": 4, "tough": 1, "game_system": "gf",
			"faction_folder": "battle_brothers", "rules": [],
		}, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
		(foe.models[0] as ModelInstance).node.global_position.z = sin(ang) * 1.6 * INCH
	var node: Node3D = (gu.models[0] as ModelInstance).node
	var start_pos := node.global_position
	var rng_before: int = _main.solo_controller._rng.state

	var r: Dictionary = CoreActivation.dash_step(_main.solo_controller, gu)
	assert_dict(r).is_empty()
	assert_vector(node.global_position).is_equal(start_pos)
	assert_int(_main.solo_controller._rng.state).is_not_equal(rng_before)
