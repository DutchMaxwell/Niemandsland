extends GdUnitTestSuite
## Rules 3.6 wave, row MEL-11: Ravage rolls once per round, before the unit attacks, and never while
## the unit is Fatigued (a Shaken strike-back counts). Epoch 72 keeps the old roll on every strike.
## Drives the real strike phase over main.tscn (the e2e_shaken_strikeback shape).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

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
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests — restore
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


## How many Ravage pools the log shows rolled.
func _ravage_rolls() -> int:
	return _log_text().count("Ravage(2): Maulers rolls")


## The EV twin: 6 Ravage dice are worth one wound (6 x 1/6), and nothing for a Fatigued attacker at 73.
func test_a_fatigued_attacker_still_prices_ravage_at_epoch_72() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	assert_float(AiEv.ravage_ev({"ravage": 2, "models": 3, "fatigued": true}, {})).is_equal_approx(1.0, 0.000001)


func test_a_fatigued_attacker_prices_no_ravage_at_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	assert_float(AiEv.ravage_ev({"ravage": 2, "models": 3, "fatigued": true}, {})).is_equal(0.0)
	assert_float(AiEv.ravage_ev({"ravage": 2, "models": 3}, {})).is_equal_approx(1.0, 0.000001)
