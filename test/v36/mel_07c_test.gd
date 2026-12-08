extends GdUnitTestSuite
## Rules 3.6 wave, row MEL-07c: from rules epoch 73 (the core's EPOCH_73_V36) a defender's
## Parry(X) cancels STRIKE hits after the strike's hit rolls and before any save. Each 6+
## cancels the highest-worth hit, so AP/Rending decides the order, not the die's batch. Epoch
## 72 keeps today's behaviour (no Parry die). The core's twin is
## core/nml-core/src/tests/dice/v36_melee.rs, `mod mel_07c`.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const SEED := 7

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
	SoloHarness.start(_main, [1, 2], 2)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)
	_main._solo_dice_trace_enabled = true


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## `models` models at `x` inches with one melee weapon, `rules` and Defense `defense`; Tough(9)
## keeps every model alive so the saves never decide the strike.
func _unit(pid: int, unit_name: String, x: float, models: int, rules: Array, attacks: int,
		quality: int = 4, defense: int = 4) -> GameUnit:
	var positions: Array = []
	for i in range(models):
		positions.append(Vector3(x * INCH, 0.0, 0.02 * i))
	var u := E2EBoot.make_unit(_main, pid, unit_name, positions)
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Blade"
	w.range_value = 0
	w.attacks = attacks
	w.count = 1
	var opr := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = [w]
	opr.weapons = ws
	u.source_type = "opr"
	u.source_data = opr
	u.unit_properties["special_rules"] = rules + ["Tough(9)"]
	u.unit_properties["defense"] = defense
	u.unit_properties["quality"] = quality
	for m in u.models:
		(m as ModelInstance).wounds_max = 9
		(m as ModelInstance).wounds_current = 9
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## Battle-log index of the first line holding `needle`, -1 when none does.
func _line_of(needle: String) -> int:
	var entries: Array = _main.battle_log.entries()
	for i in range(entries.size()):
		if str((entries[i] as Dictionary)["text"]).contains(needle):
			return i
	return -1


func test_hit_ev_values_a_rending_six_above_a_plain_hit() -> void:
	var dctx := {"defense": 4, "tough": 1}
	var plain := {"ap": 0}
	var rending := {"ap": 0, "rending": true}
	assert_float(AiCombatMath.hit_ev(plain, false, dctx)) \
		.is_less(AiCombatMath.hit_ev(rending, true, dctx))
