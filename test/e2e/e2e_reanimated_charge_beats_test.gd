extends GdUnitTestSuite
## A player's charge the rules core resolves on a fresh board (a recapture: the unit reanimated this round, an Auto charge)
## still runs the unit's pre-attack beats. No table runs a player's beats (one-core-beats DOOR-2b), so the core's charge is
## their only door; the recapture marked them paid and they vanished without a line (a Spotter's 4+, its pick, Mend).
## Mend (army book, GF 3.5.3, no page): "Once per activation, before attacking, pick one friendly model within 3" with Tough, and
## remove D3 wounds from it." Reanimation (army book, GF Robot Legions 3.5.3, no page): "When a unit where all models have this
## rule is activated, roll as many dice as the max. number of models/wounds it could restore."
## RED on main: the reanimated charger mends nobody (no Mend line); the control charger without a reanimation mends.
## Real: the main scene, NmlCore, the card's Activate (Reanimation), the charge drop and the human charge door.
## Constructed: OPR units (ParityTable) on a clear board: a Robot Legions Mend bearer, a wounded friendly Tough(3) model beside its
## charge lane, a defender 6" ahead.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const IN2M := 0.0254
const SIDE := {"quality": 3, "defense": 4, "tough": 1, "z_step_in": 1.3, "game_system": "gf", "faction_folder": "robot_legions", "rules": []}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 2, "count": 4, "rules": []}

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


func after_test() -> void:
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(pid: int, uname: String, models: int, x_in: float, extra: Dictionary = {}) -> GameUnit:
	var u := ParityTable._make_unit(_main, SIDE.merged({"player": pid, "name": uname, "models": models, "x_in": x_in}, true).merged(extra, true),
		BLADE.merged({"count": models}, true))
	for m in u.models:
		_next_nid += 1
		(m as ModelInstance).node.set_meta("network_id", _next_nid)
		(m as ModelInstance).node.set_meta("model_instance", m)
	return u


## The player's charge: Activate on the card, the Charge selector, the drop into base contact, the pick of the target.
## `fallen` models of the charger lie dead, so Activate rolls Reanimation for them. Returns the battle-log lines it said.
func _charge(fallen: int) -> Array:
	var bots := _unit(1, "Bots", 4, 0.0, {"rules": ["Reanimation", "Mend"]})
	for i in fallen:
		var m := bots.models[3 - i] as ModelInstance
		m.wounds_current = 0
		m.is_alive = false
	var patient := _unit(1, "Patient", 1, 0.0, {"tough": 3})
	(patient.models[0] as ModelInstance).wounds_current = 1
	# within 3" of the charger's front model both where it starts and where it lands (the beats come after the charge move)
	(patient.models[0] as ModelInstance).node.global_position = Vector3(2.5 * IN2M, 0.0, -1.5 * IN2M)
	var foe := _unit(2, "Defender", 4, 6.0)
	var from: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(4)
	assert_bool(await E2EBoot.start_activation(_main, bots)).override_failure_message("Activate opened no core session").is_true()
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.CHARGE)
	var r_att := SoloController.model_base_radius_m(bots.models[0] as ModelInstance)
	var r_foe := SoloController.model_base_radius_m(foe.models[0] as ModelInstance)
	var dx: float = (foe.models[0] as ModelInstance).node.global_position.x - (r_att + r_foe) - (bots.models[0] as ModelInstance).node.global_position.x
	for m in bots.get_alive_models():
		(m as ModelInstance).node.global_position.x += dx
	assert_bool(bool(CoreActivation.place(_main, bots, CoreActivation.CAP_CHARGE, {}).get("ok", false))) \
		.override_failure_message("fixture: the charge drop was refused").is_true()
	await SoloHarness.human_charge(_main, bots, foe)
	var lines: Array = _main.battle_log.entries().slice(from).map(func(e: Dictionary) -> String: return str(e["text"]))
	RosterSweep.free_units(_main, [bots, patient, foe])
	return lines


func _said(lines: Array, needle: String) -> int:
	return lines.filter(func(l: String) -> bool: return l.contains(needle)).size()


## Control: a charger that reanimates nothing charges on its activation's own board and mends before it strikes.
func test_a_charger_mends_before_it_strikes(timeout := 120000) -> void:
	var lines := await _charge(0)
	assert_int(_said(lines, "Melee result: ")).override_failure_message("fixture: no melee:\n%s" % "\n".join(lines)).is_equal(1)
	assert_int(_said(lines, "Mend: Bots heals")).override_failure_message("no Mend:\n%s" % "\n".join(lines)).is_equal(1)


## The reanimated charger's board is captured afresh for the charge; its Mend still resolves, once.
func test_a_reanimated_charger_still_mends_before_it_strikes(timeout := 120000) -> void:
	var lines := await _charge(1)
	assert_int(_said(lines, "Reanimation: Bots rolls")).override_failure_message("fixture: no Reanimation:\n%s" % "\n".join(lines)).is_equal(1)
	assert_int(_said(lines, "Melee result: ")).override_failure_message("fixture: no melee:\n%s" % "\n".join(lines)).is_equal(1)
	assert_int(_said(lines, "Mend: Bots heals")).override_failure_message("the recaptured charge skipped Mend:\n%s" % "\n".join(lines)) \
		.is_equal(1)
