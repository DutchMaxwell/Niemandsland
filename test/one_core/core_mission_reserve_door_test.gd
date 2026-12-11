extends GdUnitTestSuite
## one-core-deploy 2.3: the mission reserve rules (Attack & Defend arrivals, Last Stand recycle) are decided by the
## rules core. The table throws the tray dice and lands the outcome; NmlCore.mission_arrivals, mission_reserves_lost,
## mission_recycle_due and deploy_phase_quota decide.


func _core() -> Object:
	return ClassDB.instantiate("NmlCore")


func _held(slot: int, uid: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": slot, "name": uid, "quality": 4, "defense": 4,
		"mission_reserve": true, "ambush_reserve": true}
	var m := ModelInstance.new()
	m.is_alive = true
	m.unit = u
	u.models.append(m)
	return u


func test_the_door_answers_the_arrival_die() -> void:
	var out: Array = _core().call("mission_arrivals", PackedInt64Array([3, 4, 6]), 2, 2, 4)
	assert_array(out).is_equal([false, true, true])
	assert_array(_core().call("mission_arrivals", PackedInt64Array([6]), 1, 2, 4)).is_equal([false])


func test_the_table_lands_what_the_core_says_arrives() -> void:
	var a := _held(2, "A")
	var b := _held(2, "B")
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"A": a, "B": b}
	var sc: SoloController = auto_free(SoloController.new())
	add_child(sc)
	sc.setup(army, null, null, 1, 2)
	var faces := [5, 2]
	var die := func() -> int: return int(faces.pop_front())
	var rolled: Array = sc.mission_arrival_rolls([a, b], 3, 2, 5, die)
	var want: Array = _core().call("mission_arrivals", PackedInt64Array([5, 2]), 3, 2, 5)
	assert_int(rolled.size()).is_equal(2)
	assert_array(rolled.map(func(r: Dictionary) -> bool: return bool(r["arrives"]))).is_equal(want)
	assert_int(int(a.unit_properties["mission_arrival_round"])).is_equal(3)
	assert_int(int(b.unit_properties["mission_arrival_round"])).is_equal(0)


func test_the_door_answers_the_lost_reserves_and_the_recycle() -> void:
	var core := _core()
	assert_bool(core.call("mission_reserves_lost", true, 2, 2, 0, 3)).is_true()
	assert_bool(core.call("mission_reserves_lost", true, 2, 2, 1, 3)).is_false()
	assert_bool(core.call("mission_reserves_lost", true, 1, 2, 0, 3)).is_false()
	assert_bool(core.call("mission_recycle_due", true, true, false, false, false)).is_true()
	assert_bool(core.call("mission_recycle_due", true, true, true, false, false)).is_false()
	assert_bool(core.call("mission_recycle_due", true, true, false, false, true)).is_false()


func test_the_phase_quota_is_the_cores() -> void:
	for row: Array in [["half", 5, 0], ["half", 4, 0], ["all", 5, 0], ["rest", 5, 2], ["rest", 2, 5]]:
		assert_int(SoloController.phase_quota(row[0], row[1], row[2])) \
			.is_equal(int(_core().call("deploy_phase_quota", row[0], row[1], row[2])))
