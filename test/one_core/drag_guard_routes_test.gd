extends GdUnitTestSuite
## Prove-only U23a: the Rust answer equals the live GDScript answer on the witness tape.
## GF 3.6.1 pp. 1-2 (Playing the Game / Activation / Ambush): one activation per unit in turn.
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")
const MainScript := preload("res://scripts/main.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 0.0, "game_system": "gf", "faction_folder": "robot_legions", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _core: Object
var _enforce_before: bool

func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.solo_ai_slots = {}
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	SoloHarness.controller(_main)
	_enforce_before = GraphicsSettings.enforce_movement_limit
	_core = ClassDB.instantiate("NmlCore")
	assert_object(_core).override_failure_message("NmlCore extension missing").is_not_null()
	if _core == null or not _core.has_method("drag_admission"):
		assert_bool(_core != null and _core.has_method("drag_admission")).override_failure_message("NmlCore.drag_admission binding missing").is_true()
		return

func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _enforce_before
	if _main != null:
		CoreActivation.reset_all(_main)
	CoreActivation.replace_pick = {}
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_core = null

func _unit(player: int, name: String, x_in: float) -> GameUnit:
	return ParityTable._make_unit(_main, SIDE.merged({"player": player, "name": name, "models": 1, "x_in": x_in}), RIFLE)

func _facts(gu: GameUnit, for_drag: bool) -> Dictionary:
	var host := gu
	if gu.has_method("is_attached") and gu.is_attached():
		var h: Variant = gu.get_attached_to()
		if h is GameUnit:
			host = h
	return {
		"playing": _main.opr_army_manager.game_phase == OPRArmyManager.GamePhase.PLAYING,
		"automatic": _main.solo_ai_slots.is_empty() and _main.opr_army_manager.rules_automation == RulesAutomation.Level.AUTOMATIC,
		"on_turn": RoundHarness.hotseat_side_on_turn(_main), "owner": MainScript.unit_owner_slot(gu.unit_properties),
		"replacing": CoreActivation.replacing(gu), "finished": RoundHarness.is_game_finished(_main),
		"arrival": Reserve.in_arrival_pool(_main, gu), "lifecycle": CoreActivation.is_lifecycle_unit(_main, gu),
		"open_self": CoreActivation.session_open(gu.unit_id), "open_host": CoreActivation.session_open(host.unit_id),
		"activated": gu.is_activated, "enforce": GraphicsSettings.enforce_movement_limit,
		"for_drag": for_drag, "name": gu.get_name(), "in_reserve": SoloController.unit_in_reserve(host),
		"mission_reserve": bool(host.unit_properties.get("mission_reserve", false)),
	}

func _same(gu: GameUnit, off_reason: String, drag_reason: String) -> void:
	var facts := _facts(gu, true)
	var snap: bool = _main.hotseat_off_turn_drag(gu)
	var text: String = Reserve.refusal_text(_main, gu)
	var blocked: bool = _main.core_drag_blocked(gu, true)
	var ans: Dictionary = _core.drag_admission(facts)
	assert_bool(bool(ans["off_turn"])).override_failure_message("off-turn %s: live %s rust %s" % [gu.get_name(), snap, ans]).is_equal(snap)
	assert_str(str(ans["reserve"])).override_failure_message("reserve %s: live %s rust %s" % [gu.get_name(), text, ans]).is_equal(text)
	assert_bool(bool(ans["blocked"])).override_failure_message("gate %s: live %s rust %s" % [gu.get_name(), blocked, ans]).is_equal(blocked)
	assert_str(str(ans["off_reason"])).is_equal(off_reason)
	assert_str(str(ans["drag_reason"])).is_equal(drag_reason)

func test_drag_guard_answers_match_live_on_the_witness_tape() -> void:
	var p1 := _unit(1, "Alpha", -5.0)
	var p2 := _unit(2, "Bravo", 5.0)
	SoloHarness.turn_to(_main, 1)
	var before: int = _main.battle_log.entries().size()
	_same(p2, "turn", "turn")
	var added: Array = _main.battle_log.entries().slice(before)
	assert_int(added.size()).override_failure_message("duplicate off-turn warning: %s" % [added]).is_equal(1)
	assert_str(str(added[0]["text"])).is_equal("Bravo is not on turn — moved back")
	CoreActivation.replace_pick = {"unit": p2, "out": []}
	_same(p2, "replacing", "replacing")
	CoreActivation.replace_pick = {}
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_same(p2, "on_turn", "not_lifecycle")
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var host := _unit(1, "Host", 0.0)
	var hero := _unit(1, "Hero", 1.0)
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]
	host.unit_properties["ambush_reserve"] = true
	_same(hero, "on_turn", "unopened")
	host.unit_properties["mission_reserve"] = true
	_same(hero, "on_turn", "unopened")
	host.unit_properties.erase("ambush_reserve")
	host.unit_properties.erase("mission_reserve")
	assert_bool(CoreActivation.open_session(_main, host)).override_failure_message("fixture: open host session").is_true()
	_same(hero, "on_turn", "open_host")
	CoreActivation.close_session(_main, host.unit_id)
	var held := _unit(1, "Held", 20.0)
	held.unit_properties["ambush_reserve"] = true
	(held.models[0] as ModelInstance).model_index = 0
	Reserve.open_human_ambush_prompt(_main, 1, [held])
	await _runner.simulate_frames(4)
	_same(held, "arrival", "arrival")
	Reserve.keep_waiting(_main)
	await E2EBoot.settle(get_tree())
	var loose := _unit(1, "Loose", 10.0)
	loose.is_activated = true
	GraphicsSettings.enforce_movement_limit = false
	_same(loose, "on_turn", "loose")
	GraphicsSettings.enforce_movement_limit = true
	_same(loose, "on_turn", "unopened")
	assert_bool(p1.is_activated).is_false()
