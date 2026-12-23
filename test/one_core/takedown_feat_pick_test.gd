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
const TG := preload("res://test/support/takedown_game_table.gd")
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


## Use opens the pick on the third model. Keeping the bonus leaves only a plain weapon.
func _drive_and_click(carrier: GameUnit, target: GameUnit, intent: Array, use_now := true) -> bool:
	var r := await TG.drive(get_tree(), _main, carrier, target, intent, false, 2, _lines, "", use_now)
	assert_bool(r["finished"]).override_failure_message("the activation never finished: %s" % [_lines]).is_true()
	assert_array(r["steps"]).contains_exactly(["card", "pick"] if use_now else ["card"])
	return r["prompted"]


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


@warning_ignore('unused_parameter')
func test_keeping_takedown_shot_with_a_plain_rifle_asks_no_pick(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var rifle := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
	var units := _table("Takedown Shot", "gff", "human_inquisition", rifle, 12.0)
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": units[1].unit_id}]
	assert_bool(await _drive_and_click(units[0], units[1], intent, false)).is_false()
	assert_bool(bool(units[0].unit_properties.get("takedown_bonus_used_Takedown Shot", false))).is_false()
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
