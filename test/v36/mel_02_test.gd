extends GdUnitTestSuite
## Rules 3.6 wave, row MEL-02: the AI's melee estimates already read the Assault melee copy (pinned here),
## Limited is one use per game across shooting and melee, and the battle log says how many models are in
## strike reach and when a Limited weapon is used up in melee. The reach is 3" from epoch 73, 2" below.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const SEED := 902

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests: restore
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _pistol(limited: bool) -> OPRApiClient.OPRWeapon:
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Assault Pistol"
	w.range_value = 12
	w.attacks = 2
	w.count = 1
	w.special_rules.append("Assault")
	if limited:
		w.special_rules.append("Limited")
	return w


func _ccw() -> OPRApiClient.OPRWeapon:
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Claw"
	w.range_value = 0
	w.attacks = 4
	w.count = 1
	return w


## A one-model-per-spot unit of player 1 carrying exactly `weapons`.
func _unit(spots: Array, weapons: Array) -> GameUnit:
	var u := E2EBoot.make_unit(_main, 1, "Pistols", spots)
	var typed: Array[OPRApiClient.OPRWeapon] = []
	for w in weapons:
		typed.append(w)
	var src := OPRApiClient.OPRUnit.new()
	src.weapons = typed
	u.source_type = "opr"
	u.source_data = src
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## A ten-model AI target on a short line, all of it in reach of a model at the origin.
func _foe() -> GameUnit:
	var spots: Array = []
	for i in 10:
		spots.append(Vector3(0.04, 0, (float(i) - 4.5) * 0.3 * INCH))
	var foe := E2EBoot.make_unit(_main, 2, "Grunts", spots)
	_main.opr_army_manager.game_units[foe.unit_id] = foe
	return foe


func _melee_profile(unit: GameUnit) -> Dictionary:
	var weapons: Array = (unit.source_data as OPRApiClient.OPRUnit).weapons
	var melee: Array = AiShooting.melee_profiles(weapons)
	return melee[0] if not melee.is_empty() else {}


func test_a_limited_assault_weapon_is_still_available_at_72() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	var striker := _unit([Vector3.ZERO], [_pistol(true)])
	var foe := _foe()
	assert_array(_main._solo_attack_groups(striker, 0.0, true, foe)).is_empty()
	assert_bool(_main.solo_controller.is_limited_used(striker, {"name": "Assault Pistol"})).is_false()
