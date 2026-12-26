extends GdUnitTestSuite
## A melee weapon with its own Shred beside a unit rule of the Shred family no longer keeps the unit's gun from the rules core. The two
## are different rules and both pay (GF: Firefight Advanced Rules v3.6.1, Rules Priority & Stacking Effects: only the same rule does not stack).
## The core has paid both, with a line each, since EPOCH_124_SHRED_STACKS.
## Real: the main scene, NmlCore, the AI's shot, the player's Start and shot, the live deny file, a Superior Infected Brute (Infected Colonies
## v3.6.1) with a Shattering Limb and Spit Spores. Constructed: the board, 8" apart.
## RED before: the AI's volley was held ("no volley"), the player's shot was a free roll by hand and the players resolved its jumps.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "z_step_in": 1.5, "game_system": "gff", "faction_folder": "infected_colonies"}
const SPORES := {"name": "Spit Spores", "range_in": 9, "attacks": 4, "count": 1, "rules": ["AP(1)", "Assault", "Decimate"]}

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
func test_a_brute_with_a_shred_limb_shoots_through_the_core(human: bool, test_parameters := [[false], [true]]) -> void:
	if human:
		SoloHarness.start(_main, [2], 1)
	else:
		SoloHarness.start(_main, [1, 2], 2)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	var brute := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Brute", "models": 1, "tough": 18, "x_in": 0.0,
		"rules": ["Fear(2)", "Hero", "Infected"]}), SPORES)
	var limb := OPRApiClient.OPRWeapon.new()
	limb.name = "Shattering Limb"
	limb.attacks = 6
	limb.special_rules.assign(["Shred"])
	(brute.source_data as OPRApiClient.OPRUnit).weapons.append(limb)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Guard", "models": 5, "tough": 1, "x_in": 8.0, "rules": []}), {})
	foe.is_activated = true
	brute.models[0].node.set_meta("network_id", 801)
	brute.models[0].node.set_meta("model_instance", brute.models[0])
	var from: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(1)
	var rng0: int = SoloHarness.tray_rng_state(_main)
	if human:
		assert_bool(await _main.core_activation_start(brute)).is_true()
		await SoloHarness.fire(_main, brute, foe)
	else:
		await SoloHarness.ai_shoot_through_core(_main, {"unit": brute, "moved": false, "action": AiDecision.Action.HOLD})
	var text := "\n".join(_main.battle_log.entries().slice(from).map(func(e: Dictionary) -> String: return str(e["text"])))
	assert_str(text).override_failure_message(text).not_contains("no volley").not_contains("free roll").not_contains("resolved by the players")
	assert_str(text).override_failure_message(text).contains("Brute fires Spit Spores at Guard")
	assert_int(SoloHarness.tray_rng_state(_main)).override_failure_message("no die was rolled:\n%s" % text).is_not_equal(rng0)
