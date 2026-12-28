extends GdUnitTestSuite
## The start-of-game button owes both armies their first Growth tick, even before a combat action.

const Growth := preload("res://test/support/growth_harness.gd")
const KEY := "growth_piercing_growth"
var t: SkirmishTable


func after_test() -> void:
	if t != null:
		t.teardown()


func _open() -> void:
	t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	t.main.opr_army_manager.start_game()


func _carrier(sys := "gff", faction := "alien_hives", rule := "Piercing Growth", side := 1) -> GameUnit:
	var u := t.unit(sys, side, faction, 1, 1, side * 4, 0, {}, [rule])
	u.unit_properties["faction_folder"] = faction
	return u


func test_first_marker_once_for_each_army(sys: String, faction: String, rule: String,
		test_parameters := [
			["gff", "alien_hives", "Piercing Growth"],
			["gff", "infected_colonies", "Precision Growth"],
			["gff", "wormhole_daemons_of_plague", "Fortified Growth"],
			["aofs", "chivalrous_kingdoms", "Precision Growth"],
			["aofs", "rift_daemons_of_plague", "Fortified Growth"],
		]) -> void:
	t = await SkirmishTable.boot(self, "H", false)
	var a := _carrier(sys, faction, rule)
	var b := _carrier(sys, faction, rule, 2)
	var key := "growth_" + rule.to_snake_case()
	assert_object(t.main.solo_controller).is_null()
	_open()
	_open()
	assert_object(t.main.solo_controller).is_not_null()
	for u in [a, b]:
		assert_int(u.unit_properties.get(key, 0)).is_equal(1)
	assert_int(t.count(rule + ":")).is_equal(2)


func test_manual_does_not_award_even_with_controller() -> void:
	t = await SkirmishTable.boot(self, "H")
	var u := _carrier()
	t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_open()
	assert_int(u.unit_properties.get(KEY, 0)).is_zero()
	assert_int(t.count("Piercing Growth:")).is_zero()


func test_solo_opening_still_owns_its_tick() -> void:
	t = await SkirmishTable.boot(self, "S")
	var u := _carrier()
	t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	Growth.open_round_one(t.main)
	assert_int(u.unit_properties.get(KEY, 0)).is_equal(1)
	assert_int(t.count("Piercing Growth:")).is_equal(1)


func test_guest_waits_for_host_marker_and_reserves_get_none() -> void:
	t = await SkirmishTable.boot(self, "O", false)
	var u := _carrier()
	var reserve := _carrier("gff", "alien_hives", "Piercing Growth", 2)
	for m in reserve.models:
		(m as ModelInstance).node.global_position = Vector3(50.0, 0.0, 50.0)
	reserve.unit_properties["ambush_reserve"] = true
	t.net.is_host = false
	_open()
	assert_int(u.unit_properties.get(KEY, 0)).is_zero()
	t.net.is_host = true
	_open()
	assert_int(u.unit_properties.get(KEY, 0)).is_equal(1)
	assert_int(reserve.unit_properties.get(KEY, 0)).is_zero()
	assert_int(t.count("Piercing Growth:")).is_equal(1)
	t.net.is_host = false
	u.unit_properties.erase(KEY)
	for frame in t.net.wire:
		if frame.t == "rpc" and frame.p.m == "sync_unit_property":
			t.net.sync_unit_property.callv(frame.p.a)
	assert_int(u.unit_properties.get(KEY, 0)).is_equal(1)


## Alien Hives 3.6.1, Piercing Growth: a marker at the start of a round while the unit is on the table. A joined Hero is where
## its unit is (GF Core Rules v3.6.1 p. 2).
func test_a_hero_with_the_rule_gets_its_marker_only_with_its_unit_on_the_table(where: String, markers: int,
		test_parameters := [["on the table", 1], ["reserve", 0], ["aboard", 0]]) -> void:
	t = await SkirmishTable.boot(self, "H")
	var squad := t.unit("gff", 1, "Grunts", 3, 1, 0, 0, {}, [])
	var hero := _carrier()
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	if where == "reserve":
		squad.unit_properties["ambush_reserve"] = true
	elif where == "aboard":
		var truck := t.unit("gff", 1, "Burrower", 1, 1, 8, 0, {}, ["Transport(6)"])
		assert_bool(t.main.opr_army_manager.set_unit_embarked(squad, truck, true)).is_true()
	assert_array(t.main.opr_army_manager.get_all_game_units()).contains([squad, hero])
	_open()
	assert_int(hero.unit_properties.get(KEY, 0)).is_equal(markers)
	assert_int(t.count("Piercing Growth:")).is_equal(markers)


func test_loading_round_one_does_not_award_another_marker() -> void:
	t = await SkirmishTable.boot(self, "H")
	var u := _carrier()
	_open()
	assert_int(u.unit_properties.get(KEY, 0)).is_equal(1)
	var state: Dictionary = t.main.save_manager.serialize_game_state()
	t.teardown()
	t = await SkirmishTable.boot(self, "H")
	t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	# The synthetic models have no asset files. Restore their saved properties before
	# the phase callback, in the same order as SaveManager.
	var loaded := _carrier()
	loaded.unit_properties = GameUnit.from_dict(state.game_units[0]).unit_properties
	assert_int(loaded.unit_properties.get(KEY, 0)).is_equal(1)
	await Growth.restore_match(t.main, state.game_state)
	assert_int(loaded.unit_properties.get(KEY, 0)).is_equal(1)
	assert_int(t.count("Piercing Growth:")).is_zero()
