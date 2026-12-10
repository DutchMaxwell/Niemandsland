extends GdUnitTestSuite
## A player's pre-attack beat lands its core-written stamp without a core/table split. Since #4316 no table runs a player's
## beats: the rules core resolves them with the activation's action on every human door, so it is their first writer there,
## as on the AI door (`_beat_actor`, H-8).
## Piercing Spotter (army book, GF High Elf Fleets 3.5.3, no page): "Once per activation, pick one enemy unit within 30" and in
## line of sight of this model and roll one die, on a 4+ place a marker on it."
## RED on main: the stamp lands with a push_error "land_delta: Spotter.piercing_spot_round differs (table -1, core 1)"
## (`_beat_actor` is null on the human doors).
## Real: the main scene, NmlCore, the human charge (`_run_human_attack`) and shoot (`human_shoot`) doors with their sessions.
## Constructed: a 3-model gf High Elf Fleets unit with Piercing Spotter, a 5-model foe.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const IN2M := 0.0254
const SIDE := {"quality": 3, "defense": 4, "tough": 1, "z_step_in": 1.3, "game_system": "gf", "faction_folder": "high_elf_fleets",
	"rules": []}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 2, "count": 3, "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []}

class ErrLogger extends Logger:
	var errs: PackedStringArray = PackedStringArray()

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _editor_notify: bool,
			_error_type: int, _script_backtrace: Array) -> void:
		errs.append(rationale if not rationale.is_empty() else code)

	func _log_message(_message: String, _error: bool) -> void:
		pass


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _next_nid := 900


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main, true)
	SoloHarness.auto_saves(_main, true)
	SoloHarness.fast(_main, true)
	SoloHarness.lesson_paused(_main, true)
	CoreActivation._env = 1
	CoreActivation.reset_all(_main)
	_next_nid = 900


func after_test() -> void:
	CoreActivation._charge_landing = false
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(pid: int, uname: String, models: int, x_in: float, rules: Array, weapon: Dictionary) -> GameUnit:
	var side := SIDE.merged({"player": pid, "name": uname, "models": models, "x_in": x_in, "rules": rules}, true)
	var u := ParityTable._make_unit(_main, side, weapon.merged({"count": models}, true))
	for m in u.models:
		_next_nid += 1
		(m as ModelInstance).node.set_meta("network_id", _next_nid)
		(m as ModelInstance).node.set_meta("model_instance", m)
	return u


func _log_from(n: int) -> String:
	var text := ""
	for i in range(n, _main.battle_log.entries().size()):
		text += str((_main.battle_log.entries()[i] as Dictionary)["text"]) + "\n"
	return text


## Runs `act` with an error logger; returns the battle-log text it wrote and its land_delta errors.
func _watched(act: Callable) -> Dictionary:
	var n: int = _main.battle_log.entries().size()
	var splits := CoreActivation.stamp_splits
	var log := ErrLogger.new()
	OS.add_logger(log)
	await act.call()
	OS.remove_logger(log)
	return {"text": _log_from(n), "splits": CoreActivation.stamp_splits - splits,
		"errs": Array(log.errs).filter(func(e: String) -> bool: return e.contains("land_delta"))}


func _assert_beat_landed(spotter: GameUnit, w: Dictionary) -> void:
	assert_int(str(w["text"]).count("Piercing Spotter")).override_failure_message("the core rolled no spot:\n" + str(w["text"])) \
		.is_greater(0)
	assert_int(int(spotter.unit_properties.get("piercing_spot_round", -1))).override_failure_message("the stamp did not land") \
		.is_equal(1)
	assert_int(int(w["splits"])).override_failure_message("stamp splits: %s" % [w["errs"]]).is_equal(0)
	assert_array(w["errs"]).override_failure_message("land_delta splits: %s" % [w["errs"]]).is_empty()


func test_a_player_charge_lands_its_beat_stamp_without_a_split() -> void:
	var att := _unit(1, "Spotter", 3, 0.0, ["Piercing Spotter"], BLADE)
	var foe := _unit(2, "Foe", 5, 6.0, [], BLADE)
	var anchors := [_unit(1, "Anchor", 1, -20.0, [], BLADE), _unit(2, "Anchor2", 1, 40.0, [], BLADE)]
	CoreActivation.last_target = null
	assert_bool(CoreActivation.open_session(_main, att)).is_true()
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.CHARGE)
	var r_att := SoloController.model_base_radius_m(att.models[0] as ModelInstance)
	var r_foe := SoloController.model_base_radius_m(foe.models[0] as ModelInstance)
	var dx: float = (foe.models[0] as ModelInstance).node.global_position.x - (r_att + r_foe) \
		- (att.models[0] as ModelInstance).node.global_position.x
	for m in att.get_alive_models():
		(m as ModelInstance).node.global_position.x += dx
	assert_bool(bool(CoreActivation.place(_main, att, 3, {}).get("ok", false))).override_failure_message("placement refused").is_true()
	_main.seed_tray_rng(1)
	var w := await _watched(func() -> void: await SoloHarness.human_charge(_main, att, foe, false))
	assert_bool(CoreActivation.resolved_by_core(_main, att)).override_failure_message("the core did not resolve the charge:\n" + str(w["text"])) \
		.is_true()
	_assert_beat_landed(att, w)
	RosterSweep.free_units(_main, [att, foe] + anchors)


func test_a_player_volley_lands_its_beat_stamp_without_a_split() -> void:
	var att := _unit(1, "Spotter", 3, 0.0, ["Piercing Spotter"], RIFLE)
	var foe := _unit(2, "Foe", 5, 12.0, [], RIFLE)
	CoreActivation.last_target = null
	assert_bool(CoreActivation.open_session(_main, att)).is_true()
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	_main.seed_tray_rng(1)
	var w := await _watched(func() -> void: await CoreActivation.human_shoot(_main, att, foe))
	assert_object(CoreActivation.last_target).override_failure_message("the core did not resolve the volley:\n" + str(w["text"])) \
		.is_same(foe)
	_assert_beat_landed(att, w)
	RosterSweep.free_units(_main, [att, foe])
