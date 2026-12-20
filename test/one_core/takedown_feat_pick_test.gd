extends GdUnitTestSuite
## A human carrier of a unit-level once-per-game Takedown attack (GF: Firefight "Takedown Shot", AoF: Skirmish "Takedown
## Strike") picks the model its Takedown attack targets, the same pick a Takedown WEAPON gets. The table probes the pick
## for every unused Takedown feat as well as for a Takedown weapon; the core's `takedown_choice` decides whether the pick
## holds. Once the feat is spent, no pick is probed.
## Real: the main scene, NmlCore, `CoreActivation.pending_choices` and `drive`, the owner-choice door, the pick prompt.
## Constructed: the units (ParityTable).
## RED (on main): only weapon rules named Takedown were probed, so the prompt never opened and the core picked for the player.
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const GFF := {"quality": 4, "defense": 6, "tough": 3, "z_step_in": 1.5, "game_system": "gff",
	"faction_folder": "human_inquisition", "rules": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _lines: Array = []


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main, false)   # the pick prompt waits for the click, as on the table
	_main.seed_tray_rng(8)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.lesson_paused(_main)
	_lines = []
	_main.battle_log.entry_added.connect(_tap)


func after_test() -> void:
	_main.battle_log.entry_added.disconnect(_tap)
	CoreActivation._choice_on = {}
	SoloHarness.instant(_main)
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _tap(e: Dictionary) -> void:
	_lines.append(str(e["text"]))


## [carrier (human, one model, the feat as a unit rule, a plain weapon), target (AI, three Tough(3) models)].
func _table(feat: String, system: String, faction: String, weapon: Dictionary, gap_in: float) -> Array[GameUnit]:
	var side := GFF.merged({"game_system": system, "faction_folder": faction}, true)
	var carrier := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Assassin", "models": 1, "x_in": 0.0,
		"rules": [feat]}, true), weapon)
	var target := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Changelings", "models": 3, "x_in": gap_in},
		true), {})
	return [carrier, target]


## Drives `intent` for `carrier`, clicks the target's third model when the pick prompt opens. Returns whether it opened.
func _drive_and_click(carrier: GameUnit, target: GameUnit, intent: Array) -> bool:
	var h := CoreActivation.capture(_main)
	var done := [null]
	var on_throw := func(_kind: String, _index: int) -> void:
		SoloHarness.instant(_main, true)   # after the pick: the dice ride the seeded batch
	var go := func() -> void:
		done[0] = await CoreActivation.drive(_main, h, carrier, intent, false, on_throw)
	go.call()
	var clicked := false
	var until := Time.get_ticks_msec() + 20000   # a time budget: the prompt waits on real-time pacing, not on frames
	while Time.get_ticks_msec() < until and done[0] == null:
		if not clicked:
			clicked = SoloHarness.click_model_pick(_main, target, 2)
		await get_tree().process_frame
	assert_bool(done[0] != null).override_failure_message("the activation never finished: %s" % [_lines]).is_true()
	return clicked


func _wounds(u: GameUnit) -> Array:
	return u.models.map(func(m: ModelInstance) -> int: return m.wounds_current)


@warning_ignore('unused_parameter')
func test_an_unused_takedown_shot_asks_the_pick_and_the_click_lands(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var units := _table("Takedown Shot", "gff", "human_inquisition", {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}, 12.0)
	var carrier: GameUnit = units[0]
	var target: GameUnit = units[1]
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": target.unit_id}]
	assert_array(CoreActivation.pending_choices(_main, carrier, intent)).override_failure_message(
		"the seam never probes the Takedown Shot pick").contains(["takedown_model:%s:%s" % [carrier.unit_id, target.unit_id]])
	var clicked := await _drive_and_click(carrier, target, intent)
	assert_bool(clicked).override_failure_message("the pick prompt never opened: %s" % [_lines]).is_true()
	assert_int(_wounds(target)[2]).override_failure_message("the clicked third model is not the one killed: %s %s" % [
		_wounds(target), _lines]).is_equal(0)
	assert_int(_wounds(target)[1]).override_failure_message("a bystander took the Takedown wound: %s" % [_wounds(target)]).is_equal(3)
	assert_array(_lines.filter(func(l: String) -> bool: return l.begins_with("Takedown (Takedown Shot)"))).is_not_empty()
	RosterSweep.free_units(_main, units)


@warning_ignore('unused_parameter')
func test_an_unused_takedown_strike_asks_the_melee_pick(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var units := _table("Takedown Strike", "aofs", "furious_tribes", {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}, 6.0)
	var carrier: GameUnit = units[0]
	var target: GameUnit = units[1]
	CoreActivation._choice_on = {"post_melee": false, "push": false}   # not this test's choices
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": target.unit_id}]
	assert_array(CoreActivation.pending_choices(_main, carrier, intent)).override_failure_message(
		"the seam never probes the Takedown Strike pick").contains(["takedown_model:%s:%s:melee" % [carrier.unit_id, target.unit_id]])
	var clicked := await _drive_and_click(carrier, target, intent)
	assert_bool(clicked).override_failure_message("the melee pick prompt never opened: %s" % [_lines]).is_true()
	assert_int(_wounds(target)[2]).override_failure_message("the clicked third model is not the one killed: %s %s" % [
		_wounds(target), _lines]).is_equal(0)
	assert_int(_wounds(target)[1]).override_failure_message("a bystander took the Takedown wound: %s" % [_wounds(target)]).is_equal(3)
	assert_array(_lines.filter(func(l: String) -> bool: return l.begins_with("Takedown Strike:"))).is_not_empty()
	RosterSweep.free_units(_main, units)


## Once the feat is spent (the table's own `takedown_bonus_used_<name>` latch), nothing is probed: no pick is asked for an
## attack the carrier no longer has.
func test_a_spent_feat_asks_no_pick() -> void:
	var units := _table("Takedown Shot", "gff", "human_inquisition", {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}, 12.0)
	var carrier: GameUnit = units[0]
	var target: GameUnit = units[1]
	carrier.unit_properties["takedown_bonus_used_Takedown Shot"] = true
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": target.unit_id}]
	assert_array(CoreActivation.pending_choices(_main, carrier, intent)).not_contains(
		["takedown_model:%s:%s" % [carrier.unit_id, target.unit_id]])
	RosterSweep.free_units(_main, units)
