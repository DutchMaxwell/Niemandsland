extends GdUnitTestSuite
## E2E — a melee strike that hits shows at the struck models (maintainer decision 03.12.: until now melee had only
## the result marks): the player's charge through the rules core sends one "melee" cue per strike that hits, the shot show bursts at the struck models nearest
## the striker, and every burst is gone again afterwards.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _melee_sounds: Array = []
var _bursts := 0


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)
	_melee_sounds = []
	_bursts = 0
	var show: Variant = _main.get("shot_show")
	if show != null:
		show.force_for_tests = true
		show.enabled = true
		show.sound_cue.connect(func(_f: int, moment: String, at: Vector3) -> void:
			if moment == "melee":
				_melee_sounds.append(at))
		(show as Node).child_entered_tree.connect(func(c: Node) -> void:
			if c is FxBurst:
				_bursts += 1)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _brawlers(pid := 1) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, "Brawlers", [Vector3.ZERO])
	(u.models[0] as ModelInstance).model_index = 0
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Great Axe"
	w.range_value = 0
	w.attacks = 12
	w.count = 1
	var src := OPRApiClient.OPRUnit.new()
	src.weapons = [w]
	u.source_type = "opr"
	u.source_data = src
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func test_a_melee_strike_that_hits_bursts_at_the_struck_models_and_cleans_up(timeout := 240000) -> void:
	var striker := _brawlers()
	var foe := E2EBoot.make_unit(_main, 2, "Grunts", [Vector3(0.5 * INCH, 0, -0.5 * INCH), Vector3(0.5 * INCH, 0, 0.5 * INCH)])
	_main.opr_army_manager.game_units[foe.unit_id] = foe
	CoreActivation._env = 1
	CoreActivation.open_session(_main, striker)   # the Charge button opens the activation
	_main.seed_tray_rng(7)
	await SoloHarness.human_charge(_main, striker, foe, true)
	# One striker, one weapon, an unarmed foe: exactly one save throw, so exactly one hit strip. It shows one cue per
	# struck model nearest the striker; the seeded tray lands at least two of the 12 attacks, so both Grunts are struck.
	assert_int(_melee_sounds.size()).override_failure_message("one cue per struck model of the one strike").is_equal(2)
	assert_int(_bursts).override_failure_message("flash, sparks and dust per struck model").is_greater_equal(3 * _melee_sounds.size())
	await get_tree().create_timer(3.0).timeout
	assert_int(_main.shot_show.get_children().filter(func(c: Node) -> bool: return c is FxBurst).size()) \
		.override_failure_message("every melee burst is gone again").is_equal(0)
	await E2EBoot.settle(get_tree())


## The AI's charge bursts the same way: its door hands the hit strip the striker too.
func test_an_ai_melee_strike_that_hits_bursts_at_the_struck_models(timeout := 240000) -> void:
	var striker := _brawlers(2)
	var foe := E2EBoot.make_unit(_main, 1, "Grunts", [Vector3(0.5 * INCH, 0, -0.5 * INCH), Vector3(0.5 * INCH, 0, 0.5 * INCH)])
	_main.opr_army_manager.game_units[foe.unit_id] = foe
	SoloHarness.auto_saves(_main)   # the charged player's saves roll without the dialog
	SoloHarness.fast(_main)
	CoreActivation._env = 1
	_main.seed_tray_rng(7)
	assert_bool(await SoloHarness.ai_charge(_main, striker, {"target": foe})).is_true()
	# One striker, one weapon, an unarmed foe: exactly one save throw, so exactly one hit strip. It shows one cue per
	# struck model nearest the striker; the seeded tray lands at least two of the 12 attacks, so both Grunts are struck.
	assert_int(_melee_sounds.size()).override_failure_message("one cue per struck model of the one strike").is_equal(2)
	assert_int(_bursts).override_failure_message("flash, sparks and dust per struck model").is_greater_equal(3 * _melee_sounds.size())
	await E2EBoot.settle(get_tree())
