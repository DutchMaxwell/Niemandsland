extends GdUnitTestSuite
## The Ambush arrival question locks the table to the reserve's models until it is answered. A save loaded while it is open
## replaces those models, so the lock has to go with the old table: otherwise no model of the loaded game can be moved.

const Reserve := preload("res://test/support/reserve_facade.gd")
const ROUND := 2

var t: SkirmishTable


func after_test() -> void:
	if t != null:
		t.teardown()


func test_a_load_under_the_arrival_question_leaves_the_table_movable(seat: String, test_parameters := [["S"], ["H"]]) -> void:
	t = await SkirmishTable.boot(self, seat)
	t.main.opr_army_manager.current_round = ROUND
	var reserve := t.unit("gff", 1, "Reserve", 1, 1, -6, 0, {}, ["Ambush"])
	reserve.unit_properties["ambush_reserve"] = true
	var other := t.unit("gff", 1, "Scout", 1, 1, -2, 5)
	t.unit("gff", 2, "Enemy", 1, 1, 12, 0)
	for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():   # only models that stand as spawned ones are saved
		for m: ModelInstance in unit.models:
			m.node.reparent(t.main.object_manager)
			m.node.add_to_group("selectable")
			m.node.add_to_group("opr_unit")
	Reserve.open_human_ambush_prompt(t.main, ROUND, [reserve])
	await t.runner.simulate_frames(4)
	assert_str(Reserve.prompt_text(t.main)).contains("place ONE reserve unit")
	assert_bool(t.main.object_manager.is_object_locked((other.models[0] as ModelInstance).node)).is_true()
	assert_int(await t.main.save_manager.restore_state(t.main.save_manager.serialize_game_state())).is_equal(OK)
	await t.runner.simulate_frames(4)
	var units: Array[GameUnit] = t.main.opr_army_manager.get_all_game_units()
	assert_int(units.size()).is_equal(3)
	for unit in units:
		assert_bool(t.main.object_manager.is_object_locked((unit.models[0] as ModelInstance).node)) \
			.override_failure_message("%s cannot be moved in the loaded game" % unit.get_name()).is_false()
