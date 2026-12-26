extends GdUnitTestSuite
## A player's Auto Advance through Dangerous ground (`_run_player_intent` -> the core's move door -> the activation's End or
## its shot through the core). GF / AoF 3.6.1 core rules, terrain and morale: a unit that moves across Dangerous ground or
## activates in it rolls ONE test per activation, as many dice as the wounds it would take to destroy it, one wound per 1;
## left at half its size or less it takes a morale test at the end of the activation. Each case reads the battle log of one
## activation: one test sentence, one dice line, the losses equal the 1s on that line, and the morale test follows that
## same roll. Real: the main scene, NmlCore, the tray. Constructed: the units and the painted Dangerous block.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const INCH := 0.0254
const TEST_LINE := "Dangerous terrain test for the whole unit"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main)
	SoloController.fast_planner = false
	SoloController.fast_planner_guard = SoloController.FAST_PLANNER_GUARD
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)   # physical dice ignore the seed
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(pid: int, unit_name: String, x_in: float, models: int) -> GameUnit:
	var spots: Array = []
	for i in models:
		spots.append(Vector3(x_in * INCH, 0, (i - (models - 1) / 2.0) * 1.5 * INCH))
	var u := E2EBoot.make_unit(_main, pid, unit_name, spots)
	var opr := OPRApiClient.OPRUnit.new()
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Rifle"
	w.range_value = 12
	w.attacks = 1
	opr.weapons = [w]
	u.source_type = "opr"
	u.source_data = opr
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## Two walkers named `name` (one wound leaves half: morale due) Auto-Advance at a foe `foe_in` away; the Dangerous block is
## painted under their start (`start_in` 0: they activate in it) or 6" ahead (they move into it). Bystanders keep the round
## open. The units are freed after the activation, so the next attempt starts on a clean table.
func _activation(name: String, seed: int, start_in: float, foe_in: float) -> Dictionary:
	var extra: Array = [_unit(1, name + "Reserves", 50.0, 1), _unit(2, name + "Watchers", -50.0, 1)]
	var walkers := _unit(1, name, start_in, 2)
	var foe := _unit(2, name + "Foe", foe_in, 1)
	foe.is_activated = true
	var block := _unit(1, name + "Marker", start_in + (0.0 if start_in == 0.0 else 6.0), 1)
	var painted: Dictionary = Harness._paint_cover(_main, block, _main.terrain_overlay.TerrainType.DANGEROUS)
	Harness._free_units(_main, [block])
	_main.seed_tray_rng(seed)
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	RoundHarness.hold_ai_reply_from(_main, _main.radial_menu_controller.activation_committed)   # no AI reply between attempts: the round stays open
	var before := walkers.get_alive_count()
	if not CoreActivation.session_open(walkers.unit_id):
		await _main.core_activation_start(walkers)
	await SoloHarness.auto_verb(_main, walkers, AiDecision.Action.ADVANCE, foe)
	for _i in 1200:   # the card's toggle ends the activation over the next frames
		if walkers.is_activated and not CoreActivation.session_open(walkers.unit_id):
			break
		await get_tree().process_frame
	_main.battle_log.entry_added.disconnect(tap)
	Harness._unpaint_cover(_main, painted)
	var cut := lines.find("%s activated (you)" % name)
	var out := {"lines": lines.slice(0, cut + 1) if cut >= 0 else lines, "lost": before - walkers.get_alive_count(),
		"alive": walkers.get_alive_count(), "size": before}
	Harness._free_units(_main, extra + [walkers, foe])
	CoreActivation.reset_all(_main)
	SoloHarness.hold_ai_reply(_main, false)
	await get_tree().process_frame
	return out


## One attempt: one test sentence, one dice line, the losses equal its 1s, the morale test exactly when that roll left
## half or less. Returns 1 when one wound left the unit at exactly half (the morale case), 0 for any other roll, -1 when
## the attempt broke an invariant.
func _attempt(seed: int, start_in: float, foe_in: float) -> int:
	var name := "Walkers%d" % seed
	var a := await _activation(name, seed, start_in, foe_in)
	var text := "\n".join(a["lines"])
	var tests := (a["lines"] as Array).filter(func(l: String) -> bool: return l.contains(TEST_LINE))
	var rolls := (a["lines"] as Array).filter(func(l: String) -> bool: return l.contains("(each 1)"))
	assert_int(tests.size()).override_failure_message("seed %d: one Dangerous test per activation, got %d:\n%s" % [
		seed, tests.size(), text]).is_equal(1)
	assert_int(rolls.size()).override_failure_message("seed %d: one Dangerous dice line, got %d:\n%s" % [
		seed, rolls.size(), text]).is_equal(1)
	if rolls.size() != 1:
		return -1
	var faces := str(rolls[0]).get_slice(":", 1).get_slice("→", 0).strip_edges().split(" ", false)
	var ones := faces.count("1")
	assert_int(int(a["lost"])).override_failure_message("seed %d: the losses follow the one roll (%s):\n%s" % [
		seed, rolls[0], text]).is_equal(ones)
	var half := int(a["alive"]) > 0 and int(a["alive"]) * 2 <= int(a["size"]) and ones > 0
	var morale := text.contains("%s passes morale" % name) or text.contains("%s fails morale" % name)
	print("DANGEROUS_CASE seed %d start %.0f foe %.0f roll [%s] lost %d half %s morale %s" % [
		seed, start_in, foe_in, rolls[0], int(a["lost"]), half, morale])
	assert_bool(morale).override_failure_message("seed %d: morale test %s after the one roll (%s):\n%s" % [
		seed, "missing at half strength" if half else "rolled above half", rolls[0], text]).is_equal(half)
	return 1 if ones == 1 and int(a["alive"]) * 2 == int(a["size"]) else 0   # only one wound to exactly half is the morale case


## Attempts until one roll leaves the unit at exactly half (at most 30): every attempt is checked, and one must reach it.
func _check(start_in: float, foe_in: float) -> void:
	var wounded := false
	for seed in 30:
		var ones := await _attempt(seed, start_in, foe_in)
		if ones != 0:
			wounded = ones > 0
			break
	assert_bool(wounded).override_failure_message("no attempt left the unit at half: the morale case was never reached").is_true()


func test_activating_in_dangerous_ground_without_a_shot(timeout := 600000) -> void:
	await _check(0.0, 40.0)


func test_moving_into_dangerous_ground_without_a_shot(timeout := 600000) -> void:
	await _check(-6.0, 40.0)


func test_activating_in_dangerous_ground_then_shooting(timeout := 600000) -> void:
	await _check(0.0, 14.0)

