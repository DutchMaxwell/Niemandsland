extends GdUnitTestSuite
## Door and caller tests for NmlCore.human_strafe_drop_open + NmlCore.strafing_pick and their main.gd callers
## (CoreActivation.human_strafing): exercises Fire, End, and crossed-target choices while proving
## exactly one strike per activation.

const INCH := 0.0254
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const StrafeFacade := preload("res://test/support/strafe_facade.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []}
const STRAFE_GUN := {"name": "Strafe Gun", "range_in": 24, "attacks": 2, "count": 5, "rules": ["Crossing Strike"]}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


class StampProbe:
	extends RefCounted

	var answer := {"ok": true, "target_index": 0, "rule_name": "Crossing Strike"}

	func strafing_pick(_last, _round, _weapons, _epoch, _centre, _trails, _enemies) -> Dictionary:
		return answer

	func human_strafe_drop_open(_epoch: int, _inches: float, _is_ai: bool) -> bool:
		return true


func test_manual_strike_lands_the_returned_stamp_instead_of_sampling_the_round_again() -> void:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Flyer", "models": 1, "x_in": 0.0}), STRAFE_GUN)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Target", "models": 1, "x_in": 3.0}), RIFLE)
	var saved := CoreActivation._roll_core
	var probe := StampProbe.new()
	CoreActivation._roll_core = probe
	var trails := [[Vector3.ZERO, Vector3(6.0 * INCH, 0.0, 0.0)]]
	await StrafeFacade.apply_strafing(_main, att, trails)
	assert_bool(att.unit_properties.has("strafe_round")).is_false()
	probe.answer["strafe_round"] = 7
	await StrafeFacade.apply_strafing(_main, att, trails)
	CoreActivation._roll_core = saved
	assert_int(int(att.unit_properties.get("strafe_round", -1))).is_equal(7)
	_cleanup_units([att, foe])


func test_replaying_an_absent_session_strafing_receipt_does_not_spend_or_log_twice() -> void:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Ranger", "models": 1, "x_in": 0.0}), STRAFE_GUN)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Target", "models": 1, "x_in": 3.0}), RIFLE)
	var saved := CoreActivation._roll_core
	var probe := StampProbe.new()
	probe.answer["strafe_round"] = 7
	CoreActivation._roll_core = probe
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	var counted := int((CoreActivation.legacy.get("ai_strafe", {}) as Dictionary).get("_all", 0))
	var trails := [[Vector3.ZERO, Vector3(6.0 * INCH, 0.0, 0.0)]]
	assert_bool(CoreActivation.session_open(att.unit_id)).is_false()
	await StrafeFacade.apply_strafing(_main, att, trails)
	await StrafeFacade.apply_strafing(_main, att, trails)
	_main.battle_log.entry_added.disconnect(tap)
	CoreActivation._roll_core = saved
	assert_int(lines.filter(func(l: String) -> bool: return l.contains("passes over Target")).size()) \
		.override_failure_message("a replayed receipt logged the strike twice: %s" % str(lines)).is_equal(1)
	assert_int(int((CoreActivation.legacy.get("ai_strafe", {}) as Dictionary).get("_all", 0)) - counted) \
		.override_failure_message("a replayed receipt counted the handoff twice").is_equal(1)
	assert_int(int(att.unit_properties.get("strafe_round", -1))).is_equal(7)
	_cleanup_units([att, foe])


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
	SoloHarness.auto_saves(_main)
	SoloHarness.fast(_main)
	StrafeFacade.pause_autosave(_main)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _drag_through(att: GameUnit, dist_in: float) -> Array:
	var moves: Array = []
	for m in att.get_alive_models():
		var from: Vector3 = (m as ModelInstance).node.global_position
		var to := Vector3(from.x + dist_in * INCH, from.y, from.z)
		(m as ModelInstance).node.global_position = to
		moves.append({"node": (m as ModelInstance).node, "inches": dist_in,
			"path": PackedVector2Array([Vector2(from.x, from.z), Vector2(to.x, to.z)])})
	att.unit_properties["moved_round"] = _main.opr_army_manager.current_round
	return moves


func _wire_models(u: GameUnit, base_id: int) -> void:
	for i in u.models.size():
		(u.models[i] as ModelInstance).node.set_meta("network_id", base_id + i)
		(u.models[i] as ModelInstance).node.set_meta("model_instance", u.models[i])


func _cleanup_units(units: Array) -> void:
	for u in units:
		var gu := u as GameUnit
		CoreActivation.close_session(_main, gu.unit_id)
		_main.opr_army_manager.game_units.erase(gu.unit_id)
		for m in gu.models:
			if (m as ModelInstance).node != null and is_instance_valid((m as ModelInstance).node):
				(m as ModelInstance).node.free()


func test_direct_doors_enforce_epoch_min_move_round_stamp_and_nearest_crossed() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(bool(core.call("human_strafe_drop_open", AiActRecorder.EPOCH_73_V36 - 1, 6.0, false))).is_false()
	assert_bool(bool(core.call("human_strafe_drop_open", AiActRecorder.EPOCH_73_V36, 6.0, true))).is_false()
	assert_bool(bool(core.call("human_strafe_drop_open", AiActRecorder.EPOCH_73_V36, 0.1, false))).is_false()
	assert_bool(bool(core.call("human_strafe_drop_open", AiActRecorder.EPOCH_73_V36, 0.2, false))).is_true()

	var w_cross := {"name": "Bombs", "range_value": 0, "attacks": 3, "count": 1, "special_rules": ["Crossing Strike"]}
	var w_strafe := {"name": "Bombs", "range_value": 0, "attacks": 3, "count": 1, "special_rules": ["Strafing"]}
	var w_plain := {"name": "Rifle", "range_value": 24, "attacks": 1, "count": 1, "special_rules": []}
	var trails := [[Vector3(0.0, 0.0, 0.0), Vector3(10.0 * INCH, 0.0, 0.0)]]
	var enemies := [
		{"alive": false, "in_reserve": false, "attached": false, "centre": Vector3(8.0 * INCH, 0.0, 0.0),
			"discs": PackedFloat64Array([8.0 * INCH, 0.0, 0.02])},
		{"alive": true, "in_reserve": true, "attached": false, "centre": Vector3(8.0 * INCH, 0.0, 0.0),
			"discs": PackedFloat64Array([8.0 * INCH, 0.0, 0.02])},
		{"alive": true, "in_reserve": false, "attached": true, "centre": Vector3(8.0 * INCH, 0.0, 0.0),
			"discs": PackedFloat64Array([8.0 * INCH, 0.0, 0.02])},
		{"alive": true, "in_reserve": false, "attached": false, "centre": Vector3(2.0 * INCH, 0.0, 0.0),
			"discs": PackedFloat64Array([2.0 * INCH, 0.0, 0.02])},
		{"alive": true, "in_reserve": false, "attached": false, "centre": Vector3(7.0 * INCH, 0.0, 0.0),
			"discs": PackedFloat64Array([7.0 * INCH, 0.0, 0.02])},
	]
	var uc := Vector3(10.0 * INCH, 0.0, 0.0)
	var spent: Dictionary = core.call("strafing_pick", 2, 2, [w_cross], AiActRecorder.EPOCH_73_V36, uc, trails, enemies)
	assert_bool(bool(spent["ok"])).is_false()
	assert_bool(spent.has("strafe_round")).is_false()
	assert_bool(bool(core.call("strafing_pick", -1, 2, [w_plain], AiActRecorder.EPOCH_73_V36, uc, trails, enemies)["ok"])).is_false()
	var p36: Dictionary = core.call("strafing_pick", -1, 2, [w_plain, w_cross], AiActRecorder.EPOCH_73_V36, uc, trails, enemies)
	assert_bool(bool(p36["ok"])).is_true()
	assert_int(int(p36.get("strafe_round", -1))).is_equal(2)
	assert_int(int(p36["target_index"])).is_equal(4)
	assert_str(str(p36["rule_name"])).is_equal("Crossing Strike")
	var p35: Dictionary = core.call("strafing_pick", -1, 2, [w_strafe], AiActRecorder.EPOCH_73_V36, uc, trails, enemies)
	assert_bool(bool(p35["ok"])).is_true()
	assert_int(int(p35["target_index"])).is_equal(4)
	assert_str(str(p35["rule_name"])).is_equal("Strafing")


func test_fire_and_end_core_choices_each_produce_exactly_one_strike() -> void:
	for with_fire in [true, false]:
		var att := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Flyer", "models": 5, "x_in": 0.0}), STRAFE_GUN)
		if with_fire:
			var w := OPRApiClient.OPRWeapon.new()
			w.name = "Rifle"
			w.range_value = 24
			w.attacks = 1
			w.count = 5
			(att.source_data as OPRApiClient.OPRUnit).weapons.append(w)
		var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Target", "models": 10, "x_in": 3.0}), RIFLE)
		var spare := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Spare", "models": 1, "x_in": 40.0}), {})
		foe.is_activated = true
		_wire_models(att, 1200)
		assert_bool(await _main.core_activation_start(att)).is_true()
		var lines: Array = []
		var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
		_main.battle_log.entry_added.connect(tap)
		_main.seed_tray_rng(7)
		var moves := _drag_through(att, 6.0)
		assert_bool(_main.attacked_unit_drag_refused(att, 6.0)).is_false()
		await StrafeFacade.human_strafing(_main, moves)
		var at_drop := lines.filter(func(l: String) -> bool: return l.contains("passes over Target")).size()
		assert_int(at_drop).override_failure_message("core takes the strike on Fire/End, not at drop").is_equal(0)
		if with_fire:
			await StrafeFacade.human_attack(_main, att, foe, false)
		else:
			assert_bool(await CoreActivation.end(_main, att)).is_false()
		_main.battle_log.entry_added.disconnect(tap)
		var total := lines.filter(func(l: String) -> bool: return l.contains("passes over Target")).size()
		assert_int(total).override_failure_message("with_fire=%s must strike exactly once" % str(with_fire)).is_equal(1)
		_cleanup_units([att, foe, spare])
		CoreActivation.reset_all(_main)   # the next pass re-makes "Flyer" under the same id: no round mark carries over


func test_crossed_target_nearest_pick_once_per_round_and_table_struck_single_strike() -> void:
	# Nearest crossed eligible enemy wins (farther crossed enemy & reserved enemy ignored), stamped once per round.
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Bomber", "models": 3, "x_in": 0.0}), STRAFE_GUN)
	var far_foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "FarFoe", "models": 3, "x_in": 2.0}), {})
	var near_foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "NearFoe", "models": 3, "x_in": 7.0}), {})
	var res_foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "ResFoe", "models": 3, "x_in": 9.0}), {})
	res_foe.unit_properties["ambush_reserve"] = true
	var spare := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Spare", "models": 1, "x_in": 40.0}), {})
	for u in [far_foe, near_foe, res_foe]:
		(u as GameUnit).is_activated = true
	_wire_models(att, 1300)
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	var moves := _drag_through(att, 10.0)
	att.unit_properties["strafe_round"] = 0
	await StrafeFacade.apply_strafing(_main, att, [[Vector3.ZERO, Vector3(0.0, 0.0, INCH)]])
	assert_int(int(att.unit_properties["strafe_round"])).is_equal(0)
	await StrafeFacade.human_strafing(_main, moves)
	assert_int(int(att.unit_properties["strafe_round"])).is_equal(1)
	# Repeating the drop in the same round must NOT strike a second time.
	await StrafeFacade.human_strafing(_main, moves)
	assert_int(lines.filter(func(l: String) -> bool: return l.contains("free roll: roll it")).size()).is_equal(1)
	_main.opr_army_manager.current_round = 2
	await StrafeFacade.human_strafing(_main, moves)
	assert_int(int(att.unit_properties["strafe_round"])).is_equal(2)
	assert_int(lines.filter(func(l: String) -> bool: return l.contains("free roll: roll it")).size()).is_equal(2)
	_main.opr_army_manager.current_round = 1
	_main.battle_log.entry_added.disconnect(tap)
	var near_hits := lines.filter(func(l: String) -> bool: return l.contains("passes over NearFoe")).size()
	var far_hits := lines.filter(func(l: String) -> bool: return l.contains("passes over FarFoe")).size()
	var res_hits := lines.filter(func(l: String) -> bool: return l.contains("passes over ResFoe")).size()
	assert_int(near_hits).override_failure_message("nearest crossed enemy struck once per round: %s" % str(lines)).is_equal(2)
	assert_int(far_hits).is_equal(0)
	assert_int(res_hits).is_equal(0)
	_cleanup_units([att, far_foe, near_foe, res_foe, spare])

	# Non-plain crossed enemy (`table_struck` via deny-slice `vengeance_markers`): drop hands strike to table once, End does not strike a second time.
	var att2 := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Jet", "models": 3, "x_in": 0.0}), STRAFE_GUN)
	var special_foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "SpecialFoe", "models": 5, "x_in": 3.0}), {})
	special_foe.unit_properties["vengeance_markers"] = 1
	var spare2 := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Spare2", "models": 1, "x_in": 40.0}), {})
	special_foe.is_activated = true
	_wire_models(att2, 1400)
	assert_bool(await _main.core_activation_start(att2)).is_true()
	var lines2: Array = []
	var tap2 := func(e: Dictionary) -> void: lines2.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap2)
	var moves2 := _drag_through(att2, 6.0)
	assert_bool(_main.attacked_unit_drag_refused(att2, 6.0)).is_false()
	assert_bool(CoreActivation.table_struck(att2)).is_true()
	await StrafeFacade.human_strafing(_main, moves2)
	var at_drop2 := lines2.filter(func(l: String) -> bool: return l.contains("passes over SpecialFoe")).size()
	assert_int(at_drop2).is_equal(1)
	await CoreActivation.end(_main, att2)
	_main.battle_log.entry_added.disconnect(tap2)
	var total2 := lines2.filter(func(l: String) -> bool: return l.contains("passes over SpecialFoe")).size()
	assert_int(total2).override_failure_message("table_struck drop + End must strike exactly once").is_equal(1)
	_cleanup_units([att2, special_foe, spare2])


func test_receipt_reports_an_unsupported_target_and_a_spent_round() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var w_cross := {"name": "Bombs", "range_value": 0, "attacks": 3, "count": 1, "special_rules": ["Crossing Strike"]}
	var trails := [[Vector3(0.0, 0.0, 0.0), Vector3(10.0 * INCH, 0.0, 0.0)]]
	var uc := Vector3(10.0 * INCH, 0.0, 0.0)
	var row := func(supported: bool) -> Dictionary:
		return {"alive": true, "in_reserve": false, "attached": false, "supported": supported,
			"centre": Vector3(7.0 * INCH, 0.0, 0.0), "discs": PackedFloat64Array([7.0 * INCH, 0.0, 0.02])}
	var supported_pick: Dictionary = core.call("strafing_pick", -1, 2, [w_cross], AiActRecorder.EPOCH_73_V36, uc, trails, [row.call(true)])
	assert_bool(bool(supported_pick["ok"])).is_true()
	assert_bool(supported_pick.has("unsupported_target")).override_failure_message("receipt has no unsupported_target field").is_true()
	assert_bool(supported_pick.has("spent_round")).override_failure_message("receipt has no spent_round field").is_true()
	assert_bool(bool(supported_pick.get("unsupported_target", false))).is_false()
	assert_bool(bool(supported_pick.get("spent_round", false))).is_false()
	assert_int(int(supported_pick["strafe_round"])).is_equal(2)
	var unsupported_pick: Dictionary = core.call("strafing_pick", -1, 2, [w_cross], AiActRecorder.EPOCH_73_V36, uc, trails, [row.call(false)])
	assert_bool(bool(unsupported_pick["ok"])).is_true()
	assert_bool(bool(unsupported_pick.get("unsupported_target", false))).override_failure_message(
		"the receipt does not name the unsupported crossed target").is_true()
	assert_bool(bool(unsupported_pick.get("spent_round", false))).is_false()
	# A second crossing in the round the first one consumed is refused, and the receipt names the spent round.
	var spent: Dictionary = core.call("strafing_pick", int(supported_pick["strafe_round"]), 2, [w_cross],
		AiActRecorder.EPOCH_73_V36, uc, trails, [row.call(true)])
	assert_bool(bool(spent["ok"])).is_false()
	assert_bool(bool(spent.get("spent_round", false))).override_failure_message(
		"the receipt does not name the spent round").is_true()
	assert_bool(spent.has("strafe_round")).is_false()

	# The adapter passes the slice's target support through: a Vengeance-marked enemy is unsupported, a plain one is not.
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Bomber", "models": 1, "x_in": 0.0}), STRAFE_GUN)
	var plain := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "PlainFoe", "models": 1, "x_in": 7.0}), {})
	var pick_plain: Dictionary = CoreActivation.strafing_pick(_main, att, trails)
	assert_bool(pick_plain.is_empty()).override_failure_message("the plain crossed enemy was not picked").is_false()
	assert_bool(bool(pick_plain.get("unsupported_target", true))).is_false()
	plain.unit_properties["vengeance_markers"] = 1
	var pick_unsupported: Dictionary = CoreActivation.strafing_pick(_main, att, trails)
	assert_bool(pick_unsupported.is_empty()).override_failure_message("the Vengeance crossed enemy was not picked").is_false()
	assert_bool(bool(pick_unsupported.get("unsupported_target", false))).override_failure_message(
		"the adapter lost the core's unsupported_target receipt").is_true()
	_cleanup_units([att, plain])
