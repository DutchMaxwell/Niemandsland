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


func test_mission_arrivals_draw_matches_godot_rng_order_and_guards_round() -> void:
	var core := _core()
	# Fail closed when unbound or given null stream.
	assert_dict(core.call("mission_arrivals_draw", 2, 2, 2, 4)).is_empty()
	assert_str(str(core.call("last_error"))).is_not_empty()
	assert_bool(bool(core.call("bind_dice_stream", null))).is_false()
	assert_str(str(core.call("last_error"))).is_not_empty()

	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	assert_bool(bool(core.call("bind_dice_stream", rng))).is_true()
	var state0: int = rng.state
	# Round guard: before from_round draws nothing and does not advance the stream.
	var early: Dictionary = core.call("mission_arrivals_draw", 3, 1, 2, 4)
	assert_int((early["faces"] as PackedInt64Array).size()).is_equal(0)
	assert_array(early["arrives"]).is_empty()
	assert_int(rng.state).is_equal(state0)

	var ref := RandomNumberGenerator.new()
	ref.seed = 42
	var want_faces := PackedInt64Array()
	for _i in 4:
		want_faces.append(ref.randi_range(1, 6))
	var want_arrives: Array = core.call("mission_arrivals", want_faces, 2, 2, 4)

	var ans: Dictionary = core.call("mission_arrivals_draw", 4, 2, 2, 4)
	assert_array(Array(ans["faces"])).is_equal(Array(want_faces))
	assert_array(ans["arrives"]).is_equal(want_arrives)
	assert_int(rng.state).is_equal(ref.state)

	# Fail closed on negative count.
	assert_dict(core.call("mission_arrivals_draw", -1, 2, 2, 4)).is_empty()
	assert_str(str(core.call("last_error"))).is_not_empty()


func test_bound_dice_stream_drives_controller_mission_arrival_rolls() -> void:
	var core := _core()
	# Fail closed when unbound.
	assert_dict(core.call("mission_arrivals_draw", 2, 2, 2, 4)).is_empty()
	assert_str(str(core.call("last_error"))).is_not_empty()
	assert_bool(bool(core.call("bind_dice_stream", null))).is_false()

	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	assert_bool(bool(core.call("bind_dice_stream", rng))).is_true()

	var ref := RandomNumberGenerator.new()
	ref.seed = 77
	var want_faces := PackedInt64Array([ref.randi_range(1, 6), ref.randi_range(1, 6)])
	var want_arrives: Array = core.call("mission_arrivals", want_faces, 2, 2, 4)

	var a := _held(2, "A")
	var b := _held(2, "B")
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"A": a, "B": b}
	var sc: SoloController = auto_free(SoloController.new())
	add_child(sc)
	sc.setup(army, null, null, 1, 2)

	# Round guard: round 1 draws nothing and leaves stream untouched.
	var state_before: int = rng.state
	assert_array(sc.mission_arrival_rolls([a, b], 1, 2, 4, core)).is_empty()
	assert_int(rng.state).is_equal(state_before)

	var rolled: Array = sc.mission_arrival_rolls([a, b], 2, 2, 4, core)
	assert_int(rolled.size()).is_equal(2)
	assert_array(rolled.map(func(r: Dictionary) -> int: return int(r["roll"]))).is_equal(Array(want_faces))
	assert_array(rolled.map(func(r: Dictionary) -> bool: return bool(r["arrives"]))).is_equal(want_arrives)
	assert_int(rng.state).is_equal(ref.state)
	assert_int(int(a.unit_properties["mission_arrival_round"])).is_equal(2 if bool(want_arrives[0]) else 0)
	assert_int(int(b.unit_properties["mission_arrival_round"])).is_equal(2 if bool(want_arrives[1]) else 0)
