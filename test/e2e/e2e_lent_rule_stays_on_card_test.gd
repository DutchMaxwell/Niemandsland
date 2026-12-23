extends GdUnitTestSuite
## Two records lend a unit the same rule (two spells, or a spell and a printed "... Buff"): the unit's card names the rule
## as long as one of them stands. Real: the main scene, the table's record, spend, round-end, load and remote doors.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const LENT := "Furious (spell)"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.controller(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(unit_name: String, x: float) -> GameUnit:
	var u := E2EBoot.make_unit(_main, 1, unit_name, [Vector3(x, 0, 0)])
	u.unit_properties["special_rules"] = []
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _lend(u: GameUnit, source: String, duration: String) -> Dictionary:
	SoloHarness.record_spell_mod(_main, u, source, {"grants_rule": "Furious", "duration": duration, "quiet": true})
	for rd: Dictionary in SoloHarness.live_spell_records(_main, u):
		if str(rd.get("spell", "")) == source:
			return rd
	return {}


func _named(u: GameUnit) -> int:
	return u.get_special_rules().count(LENT)


func _spend(u: GameUnit, source: String) -> void:
	assert_bool(SoloHarness.spend_spell_record(_main, u, source)).override_failure_message("no record of %s" % source).is_true()


func test_the_card_keeps_the_rule_while_a_second_record_lends_it(first: String, second: String, test_parameters := [
		["Battle Rage", "Furious Buff"], ["Furious Buff", "Battle Rage"]]) -> void:
	var u := _unit("Grunts", 0.0)
	_lend(u, "Battle Rage", "once")
	_lend(u, "Furious Buff", "once")
	assert_int(_named(u)).is_equal(1)
	_spend(u, first)
	assert_int(_named(u)).override_failure_message("%s ended, %s stands: %s" % [first, second, u.get_special_rules()]).is_equal(1)
	_spend(u, second)
	assert_int(_named(u)).override_failure_message("both ended: %s" % [u.get_special_rules()]).is_equal(0)


func test_the_round_end_takes_one_record_and_leaves_the_others_rule() -> void:
	var u := _unit("Grunts", 0.0)
	_lend(u, "Battle Rage", "round")
	_lend(u, "Furious Buff", "once")
	_main.opr_army_manager.current_round = 2
	SoloHarness.expire_spell_tokens(_main)
	assert_int(SoloHarness.live_spell_records(_main, u).size()).is_equal(1)
	assert_int(_named(u)).override_failure_message("the once-record stands: %s" % [u.get_special_rules()]).is_equal(1)
	_spend(u, "Furious Buff")
	assert_int(_named(u)).override_failure_message("both ended: %s" % [u.get_special_rules()]).is_equal(0)


func test_the_round_end_takes_both_records_and_the_rule() -> void:
	var u := _unit("Grunts", 0.0)
	_lend(u, "Battle Rage", "round")
	_lend(u, "Furious Buff", "round")
	_main.opr_army_manager.current_round = 2
	SoloHarness.expire_spell_tokens(_main)
	assert_int(_named(u)).override_failure_message("both ended: %s" % [u.get_special_rules()]).is_equal(0)


func test_a_load_keeps_the_second_record_as_a_lender() -> void:
	var u := _unit("Grunts", 0.0)
	_lend(u, "Battle Rage", "once")
	_lend(u, "Furious Buff", "once")
	SoloHarness.mirror_spell_state(_main)
	_main.solo_rehydrate_spell_state()   # what a load does: the records come back from the unit's properties
	_spend(u, "Battle Rage")
	assert_int(_named(u)).override_failure_message("after the load: %s" % [u.get_special_rules()]).is_equal(1)
	_spend(u, "Furious Buff")
	assert_int(_named(u)).override_failure_message("both ended: %s" % [u.get_special_rules()]).is_equal(0)


## Online the other table gets the unit's record list after every change.
func test_the_other_tables_card_follows_the_record_list() -> void:
	var u := _unit("Grunts", 0.0)
	var rage := _lend(u, "Battle Rage", "once").duplicate()
	var buff := _lend(u, "Furious Buff", "once").duplicate()
	rage.erase("granted_to")
	buff.erase("granted_to")
	SoloHarness.receive_spell_records(_main, u, [rage, buff])
	SoloHarness.receive_spell_records(_main, u, [buff])
	assert_int(_named(u)).override_failure_message("one record left: %s" % [u.get_special_rules()]).is_equal(1)
	SoloHarness.receive_spell_records(_main, u, [])
	assert_int(_named(u)).override_failure_message("no record left: %s" % [u.get_special_rules()]).is_equal(0)


## A joined unit: the records sit on different members, both lend the whole unit.
func test_a_joined_units_second_record_lends_every_member() -> void:
	var host := _unit("Grunts", 0.0)
	var hero := _unit("Boss", 0.05)
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	_lend(host, "Battle Rage", "once")
	_lend(hero, "Furious Buff", "once")
	_spend(host, "Battle Rage")
	assert_array([_named(host), _named(hero)]).is_equal([1, 1])
	_spend(hero, "Furious Buff")
	assert_array([_named(host), _named(hero)]).is_equal([0, 0])


## The token carries the spell's name: it stays while a second record of that spell stands (an open offer beside a new cast).
func test_the_spell_token_stays_while_a_second_record_of_it_stands() -> void:
	var u := _unit("Grunts", 0.0)
	SoloHarness.place_spell_tokens(_main, "Battle Rage", [u], {"grants_rule": "Furious", "once": true, "quiet": true})
	var records := SoloHarness.live_spell_records(_main, u)
	records.append((records[0] as Dictionary).duplicate(true))
	records[1].erase("granted_to")
	_spend(u, "Battle Rage")
	assert_int(_tokens(u)).override_failure_message("one record still stands").is_equal(1)
	assert_int(_named(u)).is_equal(1)
	_spend(u, "Battle Rage")
	assert_int(_tokens(u)).override_failure_message("no record left").is_equal(0)
	assert_int(_named(u)).is_equal(0)


## Two equal records: spending one of them leaves the other a lender.
func test_the_equal_record_that_stays_still_lends() -> void:
	var u := _unit("Grunts", 0.0)
	_lend(u, "Battle Rage", "once")
	var records := SoloHarness.live_spell_records(_main, u)
	var copy := {"grants_rule": "Furious", "duration": "once", "spell": "Blessing"}
	records.append(copy)
	records.append(copy.duplicate())
	SoloHarness.spend_records(_main, u, [records[2]])
	_spend(u, "Battle Rage")
	assert_int(_named(u)).override_failure_message("one Blessing stands: %s %s" % [u.get_special_rules(), records]).is_equal(1)


func _tokens(u: GameUnit) -> int:
	return SoloHarness.spell_token_count(_main, u)
