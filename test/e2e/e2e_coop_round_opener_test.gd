extends GdUnitTestSuite
## Co-op, the start of a round: the side that finished first opens, unless it has nobody left. The people are one side, so a
## unit of either partner keeps the turn with them, whichever seats the two and the computer have.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const CoopAmbush := preload("res://test/support/coop_ambush_facade.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const EVERY_SEAT := [[1], [2], [3]]

var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	var runner := scene_runner(E2EBoot.MAIN_SCENE)
	_main = runner.scene()
	await runner.simulate_frames(4)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


## A co-op table in its second round with the computer on seat `ai`; one unit for the computer and one for each seat of `people`.
## `computer_last`: the computer took the last activation of round one, so the people finished first. Returns the computer's unit
## once the round has been opened.
func _open(ai: int, people: Array, computer_last: bool) -> GameUnit:
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.solo_ai_slots = {ai: true}
	_main.solo_coop_table = true
	var seats: Array[int] = [ai]
	SoloHarness.start(_main, seats, 2 if ai == 1 else 1)
	SoloHarness.no_autosave(_main)
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.lesson_paused(_main)
	var unit := {}
	for seat: int in people + [ai]:
		unit[seat] = E2EBoot.make_unit(_main, seat, "Seat %d" % seat, [Vector3(0.2 * seat - 0.4, 0.0, -0.4 if seat == ai else 0.4)])
		_main.opr_army_manager.game_units[unit[seat].unit_id] = unit[seat]
	CoopAmbush.set_ai_took_last(_main, computer_last)
	await ReplacedTable.open_round(_main)
	return unit[ai]


## The host's own army is gone, the partner's still stands: the people finished first, so they open.
@warning_ignore("unused_parameter")
func test_the_partners_last_unit_keeps_the_first_turn(ai: int, test_parameters := EVERY_SEAT) -> void:
	var partner := 2 if ai == 3 else 3
	var foe := await _open(ai, [partner], true)
	assert_bool(foe.is_activated).override_failure_message("computer on seat %d: it opened the round of the people" % ai).is_false()


## Control: the host has the unit and the partner none.
@warning_ignore("unused_parameter")
func test_the_hosts_last_unit_keeps_the_first_turn(ai: int, test_parameters := EVERY_SEAT) -> void:
	var foe := await _open(ai, [2 if ai == 1 else 1], true)
	assert_bool(foe.is_activated).is_false()


## The people finished first and have nobody left: the computer opens and the round goes on.
@warning_ignore("unused_parameter")
func test_the_computer_opens_when_both_partners_are_gone(ai: int, test_parameters := EVERY_SEAT) -> void:
	var foe := await _open(ai, [], true)
	assert_bool(foe.is_activated).override_failure_message("computer on seat %d: nobody opened the round" % ai).is_true()


## The computer finished first: it opens, whatever its seat.
@warning_ignore("unused_parameter")
func test_the_computer_opens_when_it_finished_first(ai: int, test_parameters := EVERY_SEAT) -> void:
	var foe := await _open(ai, [1, 2, 3].filter(func(s: int) -> bool: return s != ai), false)
	assert_bool(foe.is_activated).is_true()
