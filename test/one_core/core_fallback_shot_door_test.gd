extends GdUnitTestSuite
## GF Core Rules v3.6.1 pp. 1–2 Shooting, Hero, Indirect and the Indirect Mark. Compare the AI's
## post-move fallback scan with the core query on identical board facts; the scan takes its verdict from the core.
const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int
var _reads: Array = []
class Probe extends SoloController:
	var picks: Array = []
	func best_shoot_target_now(unit: GameUnit, held: bool = true, rushed: bool = false) -> GameUnit:
		var pick := super.best_shoot_target_now(unit, held, rushed)
		picks.append([held, pick])
		return pick
	func _aircraft_heading(_u: GameUnit, _c: Vector3, _m: float, _w: Array) -> Dictionary: return {"dir": Vector2.RIGHT}
class PlantedProbe extends Probe:
	var planted: Array = []   # a planted core verdict per candidate
	func _fallback_shot_verdicts(_rows: Array, _sight: Callable, _granted: Callable) -> Array: return planted
func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	RulesRegistry.reset_cache()
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	RulesRegistry.reset_cache()
	Boot.free_stray_root_nodes(get_tree(), _root_before)
func _arm(u: GameUnit, rules: Array, range_in: int) -> GameUnit:
	var src := OPRApiClient.OPRUnit.new()
	if range_in > 0:
		var w := OPRApiClient.OPRWeapon.new()
		w.name = "Rifle"
		w.range_value = range_in
		src.weapons.append(w)
	u.source_type = "opr"
	u.source_data = src
	u.unit_properties.merge({"game_system": "gf", "faction_folder": "testfac", "special_rules": rules}, true)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u
func _enemy(shooter: GameUnit, name: String, gap: float, angle: float) -> GameUnit:
	var u := _arm(Boot.make_unit(_main, 1, name, [Vector3.ZERO]), [], 0)
	_place(shooter, u, gap, angle)
	return u
func _probe(p: Probe = Probe.new()) -> Probe:
	_main.add_child(p)
	p.setup(_main.opr_army_manager, null, null, 1, 2)
	_main.solo_controller = p
	return p
func _place(shooter: GameUnit, target: GameUnit, gap: float, angle: float) -> void:
	var dir := Vector3(cos(angle), 0.0, sin(angle))
	var nodes: Array = []
	for u in [target] + target.get_attached_heroes():
		for m in (u as GameUnit).models:
			var node: Node3D = (m as ModelInstance).node
			node.global_position = dir * ((gap + 2.0) * INCH + 0.05 * nodes.size())
			nodes.append(node)
	for _pass in range(2):
		var g: float = _main.solo_controller.shoot_reach_gap_in(shooter, target, 0.0)
		for node in nodes:
			node.global_position += dir * (gap - g) * INCH
func _compare(shooter: GameUnit, held: bool, expected: Array) -> void:
	var sc: SoloController = _main.solo_controller
	var enemies: Array = sc.army_manager.get_game_units_for_player(1)
	var indirect := CoreActivation.indirect_waives(shooter, held)
	var rows := []
	for hu in enemies:
		rows.append({"reserve": SoloController.unit_in_reserve(hu), "destroyed": hu.is_destroyed(),
			"combined_alive": SoloController.combined_alive(hu), "attached": hu.is_attached(),
			"reach_in": int(CoreActivation.reach_vs(sc, float(CoreActivation.joined_reach_in(sc, shooter)), hu)),
			"gap_in": sc.shoot_reach_gap_in(shooter, hu, MoveIntent.distance_inches(
				sc.unit_centre(shooter), sc.unit_centre(hu))), "indirect": indirect})
	var core: Object = CoreActivation.rules_core()
	assert_bool(core.has_method("fallback_shot_eligible")).override_failure_message(
		"NmlCore.fallback_shot_eligible is missing").is_true()
	if not core.has_method("fallback_shot_eligible"):
		return
	_reads.clear()
	var answer: Array = core.fallback_shot_eligible(rows, AiActRecorder.rules_epoch,
		func(i: int) -> bool: return sc._has_los(shooter, enemies[i]),
		func(i: int) -> bool:
			_reads.append(i)
			return CoreActivation.indirect_granted(null, enemies[i]))
	assert_array(answer).override_failure_message("eligible order %s" % str(answer)).is_equal(expected)
func test_fallback_candidates_match_the_live_retarget() -> void:
	var solo: SoloController = _main.solo_controller
	var shooter := _arm(Boot.make_unit(_main, 2, "Shooter", [Vector3.ZERO]), [], 24)
	var reserve := _enemy(shooter, "Reserve", 12.0, 2.0)
	reserve.unit_properties["ambush_reserve"] = true
	var host := _arm(Boot.make_unit(_main, 1, "Host", [Vector3.ZERO]), [], 0)
	host.models[0].is_alive = false
	var hero := _arm(Boot.make_unit(_main, 1, "Hero", [Vector3.ZERO]), ["Hero"], 0)
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	_place(shooter, host, 8.0, 0.4)
	var equal := _enemy(shooter, "Equal", 23.999, 0.0)
	var outside := _enemy(shooter, "Outside", 24.1, PI)
	var blocked := _enemy(shooter, "Blocked", 12.0, PI * 0.5)
	var marked := _enemy(shooter, "Marked", 10.0, -PI * 0.5)
	SoloHarness.record_spell_mod(_main, marked, "Indirect Mark", {"grants_rule": "Indirect",
		"beneficiary": "attackers", "duration": "once", "scope": "shooting", "no_live_grant": true})
	solo.unit_los_checker = func(_s, t): return t != blocked and t != marked
	assert_object(solo.best_shoot_target_now(shooter, true)).is_same(host)
	_compare(shooter, true, [false, true, false, true, false, false, true])
	assert_array(_reads).override_failure_message("mark reads").is_equal([5, 6])
	SoloHarness.consume_once_mods(_main, shooter, marked, false)
	assert_bool(CoreActivation.indirect_granted(null, marked)).is_false()
	_compare(shooter, true, [false, true, false, true, false, false, false])
	assert_array(_reads).override_failure_message("consumed mark reads").is_equal([5, 6])
func test_retry_entries_match_the_eligible_pool_on_all_three_callers() -> void:
	var p := _probe()
	var shooter := _arm(Boot.make_unit(_main, 2, "Shooter", [Vector3.ZERO]), [], 24)
	var blocked := _enemy(shooter, "Blocked", 12.0, 0.8)
	var alternate := _enemy(shooter, "Alternate", 10.0, -0.8)
	p.unit_los_checker = func(_s, t): return t != blocked
	var intent := p.player_intent(shooter, AiDecision.Action.HOLD, blocked)
	intent["source"] = "ai"
	var report := p.execute_intent(intent, ActIntent.blank_report(shooter))
	assert_array(p.picks).override_failure_message("ordinary retry entry").is_equal([[true, alternate]])
	assert_bool(bool(report.can_shoot)).is_true()
	_compare(shooter, true, [false, true])
	p.army_manager.game_units.erase(alternate.unit_id)
	p.picks.clear()
	var closed := p.execute_intent(intent, ActIntent.blank_report(shooter))
	assert_array(p.picks).override_failure_message("empty ordinary pool").is_equal([[true, null]])
	assert_bool(bool(closed.can_shoot)).is_false()
	p.army_manager.game_units.clear()
	var torn := _arm(Boot.make_unit(_main, 2, "Gunners", [Vector3.ZERO, Vector3(3.9 * INCH, 0, 0)]), [], 48)
	blocked = _enemy(torn, "Blocked", 14.0, 0.9)
	alternate = _enemy(torn, "Alternate", 14.0, -0.9)
	p.unit_los_checker = func(_s, t): return t != blocked
	p.picks.clear()
	var regroup := p._act_regroup(torn, ActIntent.blank_report(torn))
	assert_array(p.picks).override_failure_message("Regroup retry entry").is_equal([[false, alternate]])
	assert_bool(bool(regroup.get("can_shoot", false))).is_true()
	_compare(torn, false, [false, true])
	p.army_manager.game_units.erase(alternate.unit_id)
	(torn.models[1] as ModelInstance).node.global_position = Vector3(3.9 * INCH, 0, 0)
	p.picks.clear()
	var closed_regroup := p._act_regroup(torn, ActIntent.blank_report(torn))
	assert_array(p.picks).override_failure_message("empty Regroup pool").is_equal([[false, null]])
	assert_bool(bool(closed_regroup.get("can_shoot", false))).is_false()
	p.army_manager.game_units.clear()
	var start := Vector3(-15.0 * INCH, 0, 0)
	var landing := Vector3(15.0 * INCH, 0, 0)
	var plane := _arm(Boot.make_unit(_main, 2, "Gunship", [start]), ["Aircraft"], 24)
	blocked = _arm(Boot.make_unit(_main, 1, "Blocked", [landing + Vector3(0, 0, 8.0 * INCH)]), [], 0)
	alternate = _arm(Boot.make_unit(_main, 1, "Alternate", [landing + Vector3(0, 0, -10.0 * INCH)]), [], 0)
	p.unit_los_checker = func(_s, t): return t != blocked
	p.picks.clear()
	var air := p._act_aircraft(plane, ActIntent.blank_report(plane))
	assert_array(p.picks).override_failure_message("Aircraft retry entry").is_equal([[false, alternate]])
	assert_bool(bool(air.get("can_shoot", false))).is_true()
	_compare(plane, false, [false, true])
	p.army_manager.game_units.erase(alternate.unit_id)
	(plane.models[0] as ModelInstance).node.global_position = start
	p.picks.clear()
	var closed_air := p._act_aircraft(plane, ActIntent.blank_report(plane))
	assert_array(p.picks).override_failure_message("empty Aircraft pool").is_equal([[false, null]])
	assert_bool(bool(closed_air.get("can_shoot", false))).is_false()
func test_the_retarget_takes_the_core_verdict() -> void:
	var p := _probe(PlantedProbe.new()) as PlantedProbe
	var shooter := _arm(Boot.make_unit(_main, 2, "Shooter", [Vector3.ZERO]), [], 24)
	var blocked := _enemy(shooter, "Blocked", 12.0, 0.8)
	var _alternate := _enemy(shooter, "Alternate", 10.0, -0.8)
	p.unit_los_checker = func(_s, t): return t != blocked
	p.planted = [true, false]   # a wrong verdict: only the unsighted enemy may be shot
	assert_object(p.best_shoot_target_now(shooter, true)).override_failure_message("planted pick").is_same(blocked)
	p.planted = [false, false]
	assert_object(p.best_shoot_target_now(shooter, true)).override_failure_message("planted empty pool").is_null()
	var intent := p.player_intent(shooter, AiDecision.Action.HOLD, blocked)
	intent["source"] = "ai"
	p.picks.clear()
	var closed := p.execute_intent(intent, ActIntent.blank_report(shooter))
	assert_array(p.picks).override_failure_message("planted ordinary retry entry").is_equal([[true, null]])
	assert_bool(bool(closed.can_shoot)).is_false()
