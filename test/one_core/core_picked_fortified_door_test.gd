extends GdUnitTestSuite
## A unit picked for a Fortified Aura takes hits at AP(-1) while the aura's carrier lives, and loses the rule when the carrier falls
## (GF: Firefight army books v3.6.1, Fortified Aura; the same in AoF: Skirmish). Heroes never join units there, so the pick stands alone.
## Real: the main scene, NmlCore, the table's picks at battle start, the opponent's shot, the player's Start and shot, the live deny file.
## Constructed: three units of the Mega-Corps on one board.
## RED before: the picked unit saved at the full AP(1) while its carrier stood beside it.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "models": 1, "tough": 6, "z_step_in": 1.5, "game_system": "gff", "faction_folder": "mega_corps"}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 12, "count": 1, "rules": ["AP(1)"]}
const SHRUG := "Fortified: Friend takes the hits at AP(0) instead of AP(1)"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


@warning_ignore('unused_parameter')
func test_a_picked_unit_is_fortified_while_the_carrier_lives(human: bool, fallen: bool,
		test_parameters := [[false, false], [false, true], [true, false], [true, true]]) -> void:
	if human:
		SoloHarness.start(_main, [2], 1)
	else:
		SoloHarness.start(_main, [1, 2], 2)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	var gunner := _unit(1, "Gunner", 0.0, [], RIFLE)
	var friend := _unit(2, "Friend", 12.0, [], {})
	var carrier := _unit(2, "Carrier", 16.0, ["Fortified Aura"], {})
	AuraPicks.at_battle_start(_main.opr_army_manager)
	assert_array(friend.get_special_rules()).contains(["Fortified (aura)"])
	carrier.models[0].is_alive = not fallen
	var from: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(1)
	if human:
		assert_bool(await _main.core_activation_start(gunner)).is_true()
		await SoloHarness.fire(_main, gunner, friend)
	else:
		await SoloHarness.ai_shoot_through_core(_main, {"unit": gunner, "moved": false, "action": AiDecision.Action.HOLD})
	var text := "\n".join(_main.battle_log.entries().slice(from).map(func(e: Dictionary) -> String: return str(e["text"])))
	assert_str(text).override_failure_message(text).contains("Gunner fires Rifle at Friend")
	if fallen:
		assert_str(text).override_failure_message(text).not_contains("instead of AP").contains("Friend loses Fortified")
	else:
		assert_str(text).override_failure_message(text).contains(SHRUG).not_contains("loses Fortified")


func _unit(player: int, uname: String, x_in: float, rules: Array, weapon: Dictionary) -> GameUnit:
	var u := ParityTable._make_unit(_main, SIDE.merged({"player": player, "name": uname, "x_in": x_in, "rules": rules}), weapon)
	u.is_activated = player == 2
	u.models[0].node.set_meta("network_id", 810 + int(x_in))
	u.models[0].node.set_meta("model_instance", u.models[0])
	return u
