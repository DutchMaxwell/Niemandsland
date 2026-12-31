extends GdUnitTestSuite
## E2E — Re-Deployment with two humans at one table, on the REAL main.tscn: after all units are deployed, each side holding
## the rule may remove up to two units and deploy them again, alternating, player 1 opening. The start stays closed until
## every side has answered.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Setup := preload("res://test/support/redeploy_facade.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _answer := true
var _asked: Array = []
var _hold := false   # leave the card open


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.child_entered_tree.connect(_answer_prompt)
	_asked = []
	_answer = true
	_hold = false


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _answer_prompt(node: Node) -> void:
	if node is PromptCard and (node as PromptCard).title == "Re-Deployment":
		_asked.append((node as PromptCard).title)
		if not _hold:
			node.call_deferred("resolve", _answer)


func _unit(pid: int, unit_name: String, at: Vector3, rules: Array = []) -> GameUnit:
	var u: GameUnit = E2EBoot.make_unit(_main, pid, unit_name, [at])
	u.unit_properties.merge({"special_rules": rules, "game_system": "gff", "faction_folder": "battle_brothers"}, true)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## A unit of player 1 held in Ambush that its player has placed on the table.
func _held(unit_name: String, at: Vector3) -> GameUnit:
	var u := _unit(1, unit_name, at, ["Ambush"])
	u.unit_properties["ambush_reserve"] = true
	return u


func _press_start() -> void:
	Setup.press_start(_main)
	await _runner.simulate_frames(6)


func _playing() -> bool:
	return int(_main.opr_army_manager.game_phase) == int(OPRArmyManager.GamePhase.PLAYING)


func _count(needle: String) -> int:
	return _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains(needle)).size()


func test_the_start_waits_until_the_carrier_side_has_redeployed_and_passed(timeout := 120000) -> void:
	var carrier := _unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	var friend := _unit(1, "Friend", Vector3(-0.3, 0, 0.3))
	_unit(2, "Enemy", Vector3(0.3, 0, 0))
	await _press_start()
	assert_bool(_playing()).override_failure_message("the start waits for Re-Deployment").is_false()
	assert_int(_asked.size()).is_equal(1)
	E2EBoot.place_unit_at(friend, Vector3(-0.3, 0, -0.3))
	_answer = false   # the second unit of the side: it passes
	await _press_start()
	assert_int(_count("Re-Deployment: P1 removes Friend and deploys it again")).is_equal(1)
	assert_int(_asked.size()).is_equal(2)
	assert_int(_count("Re-Deployment: P1 passes")).is_equal(1)
	assert_bool(_playing()).is_false()
	await _press_start()
	assert_bool(_playing()).override_failure_message("every side answered: the game starts").is_true()
	assert_bool(carrier.is_activated).is_false()


func test_two_moved_units_are_refused_and_sides_alternate(timeout := 120000) -> void:
	var a := _unit(1, "Alpha", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	var b := _unit(1, "Bravo", Vector3(-0.3, 0, 0.3))
	var c := _unit(2, "Charlie", Vector3(0.3, 0, 0), ["Re-Deployment"])
	await _press_start()
	E2EBoot.place_unit_at(a, Vector3(-0.3, 0, -0.3))
	E2EBoot.place_unit_at(b, Vector3(-0.3, 0, -0.45))
	await _press_start()
	assert_int(_count("removes")).override_failure_message("two units at once are no re-deployment").is_equal(0)
	assert_bool(_playing()).is_false()
	E2EBoot.place_unit_at(b, Vector3(-0.3, 0, 0.3))
	await _press_start()
	assert_int(_count("Re-Deployment: P1 removes Alpha")).is_equal(1)
	E2EBoot.place_unit_at(c, Vector3(0.3, 0, -0.3))   # the other side answers next
	await _press_start()
	assert_int(_count("Re-Deployment: P2 removes Charlie")).is_equal(1)
	_answer = false
	await _press_start()
	await _press_start()
	assert_bool(_playing()).is_true()


## Start pressed while the figures still fall: coming to rest on the same spot is no new placement.
func test_a_figure_still_falling_is_not_moved(timeout := 120000) -> void:
	var carrier := _unit(1, "Carrier", Vector3(-0.3, 0.2, 0), ["Re-Deployment"])
	var friend := _unit(1, "Friend", Vector3(-0.3, 0.2, 0.3))
	_unit(2, "Enemy", Vector3(0.3, 0, 0))
	await _press_start()   # "Redeploy a unit" is answered while both are in the air
	E2EBoot.place_unit_at(carrier, Vector3(-0.3, 0, 0))
	E2EBoot.place_unit_at(friend, Vector3(-0.3, 0, 0.3))
	_answer = false
	await _press_start()
	assert_int(_asked.size()).override_failure_message("nothing was moved: the side is asked again").is_equal(2)
	assert_int(_count("removes")).is_equal(0)
	await _press_start()
	assert_bool(_playing()).override_failure_message("the side passed: the game starts").is_true()


## A step delivered twice (this room code has seen double delivery) takes one turn only.
func test_an_answer_delivered_twice_takes_one_turn(timeout := 120000) -> void:
	_unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	var friend := _unit(1, "Friend", Vector3(-0.3, 0, 0.3))
	_unit(2, "Enemy", Vector3(0.3, 0, 0))
	var step := {"pid": 1, "unit": friend.unit_id}
	Setup.remote_answer(_main, step, 1)
	Setup.remote_answer(_main, step, 1)
	assert_int(_count("Re-Deployment: P1 removes Friend")).is_equal(1)
	_answer = false
	await _press_start()
	assert_int(_asked.size()).override_failure_message("the side still has its second unit").is_equal(1)
	assert_bool(_playing()).is_false()


func test_a_manual_table_starts_at_once(timeout := 120000) -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	await _press_start()
	assert_int(_asked.size()).is_equal(0)
	assert_bool(_playing()).is_true()


func _open_cards() -> int:
	return _main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and (c as PromptCard).visible \
			and (c as PromptCard).title == "Re-Deployment" and not c.is_queued_for_deletion()).size()


## A load while the question or the move is pending closes the card, records nothing and asks afresh.
func test_a_load_clears_an_open_question_and_a_pending_move(timeout := 120000) -> void:
	_unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	var friend := _unit(1, "Friend", Vector3(-0.3, 0, 0.3))
	_hold = true
	await _press_start()
	assert_int(_open_cards()).is_equal(1)
	Setup.load_replaces_table(_main)
	await _runner.simulate_frames(6)
	assert_int(_open_cards()).override_failure_message("the load closes the card").is_equal(0)
	assert_int(_count("passes")).override_failure_message("a closed card is no Pass").is_equal(0)
	_hold = false
	await _press_start()
	Setup.load_replaces_table(_main)
	E2EBoot.place_unit_at(friend, Vector3(-0.3, 0, -0.3))
	await _press_start()
	assert_int(_count("removes")).is_equal(0)
	assert_int(_asked.size()).override_failure_message("asked afresh after each load").is_equal(3)


## Next Round is closed before the battle starts, and a unit put back where it was (what Undo does) is no re-deployment.
func test_next_round_and_a_move_taken_back_change_nothing(timeout := 120000) -> void:
	_unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	var friend := _unit(1, "Friend", Vector3(-0.3, 0, 0.3))
	await _press_start()
	var rnd: int = _main.opr_army_manager.current_round
	Setup.press_next_round(_main)
	await _runner.simulate_frames(4)
	assert_int(_main.opr_army_manager.current_round).is_equal(rnd)
	assert_bool(_playing()).is_false()
	E2EBoot.place_unit_at(friend, Vector3(-0.3, 0, -0.3))
	E2EBoot.place_unit_at(friend, Vector3(-0.3, 0, 0.3))
	await _press_start()
	assert_int(_count("removes")).is_equal(0)
	assert_int(_asked.size()).override_failure_message("nothing moved: asked again").is_equal(2)


## A joined Hero moves with its unit and is no second unit.
func test_a_joined_hero_counts_with_its_unit(timeout := 120000) -> void:
	_unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	var friend := _unit(1, "Friend", Vector3(-0.3, 0, 0.3))
	var hero := _unit(1, "Captain", Vector3(-0.26, 0, 0.3), ["Hero"])
	friend.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = friend
	await _press_start()
	E2EBoot.place_unit_at(friend, Vector3(-0.3, 0, -0.3))
	E2EBoot.place_unit_at(hero, Vector3(-0.26, 0, -0.3))
	_answer = false
	await _press_start()
	assert_int(_count("Re-Deployment: P1 removes Friend and deploys it again")).is_equal(1)


## The side that activates next opens, not always player 1.
func test_the_side_that_activates_next_opens(timeout := 120000) -> void:
	_unit(1, "Alpha", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	_unit(2, "Charlie", Vector3(0.3, 0, 0), ["Re-Deployment"])
	Setup.turn_to(_main, 2)
	_answer = false
	await _press_start()
	var passes: Array = _main.battle_log.entries().map(func(e: Dictionary) -> String: return str(e["text"])) \
			.filter(func(t: String) -> bool: return t.contains("passes"))
	assert_array(passes).contains_exactly(["Re-Deployment: P2 passes", "Re-Deployment: P1 passes"])


## Units set aside are excluded (3.6.1): an Ambush unit still on the tray is no redeployment when it is dragged in.
func test_an_ambush_unit_on_the_tray_is_no_redeployment(timeout := 120000) -> void:
	_unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	_unit(2, "Charlie", Vector3(0.3, 0, 0), ["Re-Deployment"])
	var one := _unit(1, "Lurker", Vector3(5.0, 0, 0), ["Ambush"])
	var two := _unit(2, "Skulker", Vector3(5.0, 0, 0.3), ["Ambush"])
	await _press_start()
	assert_bool(SoloController.unit_in_reserve(one) and SoloController.unit_in_reserve(two)).override_failure_message(
		"set aside before the question").is_true()
	E2EBoot.place_unit_at(one, Vector3(-0.3, 0, 0.3))
	await _press_start()
	E2EBoot.place_unit_at(two, Vector3(0.3, 0, 0.3))
	await _press_start()
	assert_int(_count("removes Lurker")).is_equal(0)
	assert_int(_count("removes Skulker")).is_equal(0)


## An Ambush unit that stands on the table already was not set aside: it may be redeployed like any other.
func test_an_ambush_unit_on_the_table_may_be_redeployed(timeout := 120000) -> void:
	_unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	var lurker := _unit(1, "Lurker", Vector3(-0.3, 0, 0.3), ["Ambush"])
	await _press_start()
	E2EBoot.place_unit_at(lurker, Vector3(-0.3, 0, -0.3))
	_answer = false
	await _press_start()
	assert_int(_count("Re-Deployment: P1 removes Lurker")).is_equal(1)


## A press on Start that ends in the question has started nothing: the log does not say yet that a unit held in Ambush, now on the
## table, gave it up. It may be redeployed like any other, and the real start says it once.
func test_the_question_says_nothing_yet_of_an_ambush_unit_on_the_table(timeout := 120000) -> void:
	_unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	_unit(2, "Enemy", Vector3(0.3, 0, 0))
	var lurker := _held("Lurker", Vector3(-0.3, 0, 0.3))
	await _press_start()
	assert_int(_asked.size()).is_equal(1)
	assert_int(_count("Lurker deploys normally")).override_failure_message("the log speaks of a start that was refused").is_equal(0)
	E2EBoot.place_unit_at(lurker, Vector3(-0.3, 0, -0.3))
	_answer = false
	await _press_start()
	assert_int(_count("Re-Deployment: P1 removes Lurker")).override_failure_message("it may be redeployed like any other").is_equal(1)
	assert_int(_count("Lurker deploys normally")).is_equal(0)
	assert_bool(_playing()).is_false()
	await _press_start()
	assert_bool(_playing()).is_true()
	assert_bool(SoloController.unit_in_reserve(lurker)).is_false()
	assert_int(_count("Lurker deploys normally")).is_equal(1)


## The player passes and puts the unit back on its tray before the start: it is held again, and the log never says otherwise.
func test_an_ambush_unit_taken_back_to_its_tray_is_held_again(timeout := 120000) -> void:
	_unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	_unit(2, "Enemy", Vector3(0.3, 0, 0))
	var lurker := _held("Lurker", Vector3(-0.3, 0, 0.3))
	_answer = false
	await _press_start()
	E2EBoot.place_unit_at(lurker, Vector3(5.0, 0, 0))
	await _press_start()
	assert_bool(_playing()).is_true()
	assert_bool(SoloController.unit_in_reserve(lurker)).is_true()
	assert_int(_count("Lurker deploys normally")).is_equal(0)


## The computer deploys a Scout again before the start is through: it keeps 9" from a unit held in Ambush that stands on the table.
func test_the_computers_scout_keeps_its_distance_from_a_held_unit_on_the_table(timeout := 120000) -> void:
	SoloHarness.start(_main, [2])
	Setup.objective_at(_main, Vector2.ZERO)
	Setup.roll_off(_main, {"winner_is_ai": true, "phase": "done"})
	var lurker := _held("Lurker", Vector3(0, 0, 5.0 * INCH))
	var scout := _unit(2, "Skulker", Vector3(0.8, 0, 0.4), ["Scout", "Re-Deployment"])
	await _press_start()
	assert_int(_count("Re-Deployment: Skulker is removed and deployed again")).override_failure_message("fixture: it moves").is_equal(1)
	var solo: SoloController = _main.solo_controller
	assert_float(solo.unit_centre(scout).distance_to(solo.unit_centre(lurker)) / INCH).is_greater(9.0)
	assert_int(_count("Lurker deploys normally")).is_equal(1)


## Against the computer the player gets the same card (the books' rule holds for every seat), no line "move them by hand".
func test_against_the_computer_the_player_redeploys_with_the_card(timeout := 120000) -> void:
	SoloHarness.start(_main, [2])
	_unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	var friend := _unit(1, "Friend", Vector3(-0.3, 0, 0.3))
	_unit(2, "Enemy", Vector3(0.3, 0, 0))
	await _press_start()
	assert_bool(_playing()).override_failure_message("the start waits for the player").is_false()
	E2EBoot.place_unit_at(friend, Vector3(-0.3, 0, -0.3))
	_answer = false
	await _press_start()
	await _press_start()
	assert_int(_count("Re-Deployment: P1 removes Friend and deploys it again")).is_equal(1)
	assert_int(_count("Re-Deployment: P1 passes")).is_equal(1)
	assert_int(_count("Move them by hand")).is_equal(0)
	assert_bool(_playing()).is_true()


## The roll-off winner opens: the computer places its unit before the player is asked, and only once per turn.
func test_the_computer_places_its_unit_when_it_is_its_turn(timeout := 120000) -> void:
	SoloHarness.start(_main, [2])
	Setup.objective_at(_main, Vector2(0.0, 0.0))
	Setup.roll_off(_main, {"winner_is_ai": true, "phase": "done"})
	_unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	var theirs := _unit(2, "Charlie", Vector3(0.8, 0, 0.4), ["Re-Deployment"])
	_hold = true
	await _press_start()
	assert_int(_count("Re-Deployment: Charlie is removed and deployed again")).is_equal(1)
	assert_float(_main.solo_controller.unit_centre(theirs).length()).override_failure_message("nearer the marker").is_less(0.85)
	assert_int(_asked.size()).is_equal(1)


## A player who passes hands over to the computer: its turn runs, no card for its side, and the start opens.
func test_after_the_player_passes_the_computer_takes_its_turn(timeout := 120000) -> void:
	SoloHarness.start(_main, [2])
	Setup.objective_at(_main, Vector2(0.0, 0.0))
	Setup.roll_off(_main, {"winner_is_ai": false, "phase": "done"})
	_unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	_unit(2, "Charlie", Vector3(0.8, 0, 0.4), ["Re-Deployment"])
	_answer = false
	await _press_start()
	assert_int(_asked.size()).override_failure_message("only the player is asked").is_equal(1)
	assert_int(_count("Re-Deployment: Charlie is removed and deployed again")).is_equal(1)
	await _press_start()
	assert_bool(_playing()).is_true()
	assert_int(_count("Re-Deployment: Charlie is removed and deployed again")).is_equal(1)


## The guided deployment ends at the same gate: the card first, the battle after the answer.
func test_the_guided_deployment_asks_before_round_one(timeout := 120000) -> void:
	SoloHarness.start(_main, [2])
	Setup.roll_off(_main, {"winner_is_ai": false, "phase": "main", "human_turn": true})
	_unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	_unit(2, "Enemy", Vector3(0.3, 0, 0))
	_answer = false
	await _press_start()
	assert_bool(_playing()).is_false()
	assert_int(_asked.size()).is_equal(1)
	await _press_start()
	assert_bool(_playing()).is_true()


## Two units at most, and the start itself moves nothing on top: the computer has had its turns at the gate.
func test_the_computer_moves_two_units_at_most(timeout := 120000) -> void:
	SoloHarness.start(_main, [2])
	Setup.objective_at(_main, Vector2(0.0, 0.0))
	Setup.roll_off(_main, {"winner_is_ai": true, "phase": "main", "human_turn": true})   # the guided path runs the start pass
	_unit(2, "Charlie", Vector3(0.8, 0, 0.4), ["Re-Deployment"])
	_unit(2, "Delta", Vector3(0.8, 0, -0.4))
	_unit(2, "Echo", Vector3(-0.8, 0, 0.4))
	_unit(1, "Friend", Vector3(-0.8, 0, -0.4))
	await _press_start()
	assert_bool(_playing()).override_failure_message("no card for a side without the rule").is_true()
	assert_int(_count("is removed and deployed again")).is_equal(2)


## The battle began before the computer had set up everything: no card is possible then, and the log says so.
func test_a_battle_begun_mid_deployment_says_redeployment_was_not_offered(timeout := 120000) -> void:
	SoloHarness.start(_main, [2])
	_unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	_unit(2, "Late", Vector3(0.8, 0, 0.4))
	assert_int(Setup.begin_with_the_computer_queued(_main)).override_failure_message("fixture: queued").is_greater(0)
	await _runner.simulate_frames(6)
	assert_bool(_playing()).is_true()
	assert_int(_asked.size()).is_equal(0)
	assert_int(_count("Re-Deployment was not offered: the battle has started")).is_equal(1)


## Online: an answer counts only from that player's own machine and only about one of his units.
func test_an_answer_from_another_machine_or_for_another_army_is_dropped(timeout := 120000) -> void:
	var mine := _unit(1, "Carrier", Vector3(-0.3, 0, 0), ["Re-Deployment"])
	var theirs := _unit(2, "Charlie", Vector3(0.3, 0, 0), ["Re-Deployment"])
	Setup.answer_from(_main, 7, 1, mine.unit_id)     # player 2's machine answering for player 1
	Setup.answer_from(_main, 7, 2, mine.unit_id)     # player 2 naming a unit of player 1
	Setup.answer_from(_main, 9, 2, theirs.unit_id)   # a peer without a seat
	assert_int(_count("Re-Deployment: P")).is_equal(0)
	Setup.answer_from(_main, 7, 2, theirs.unit_id)
	assert_int(_count("Re-Deployment: P2 removes Charlie")).is_equal(1)
