extends GdUnitTestSuite
## D7: whose round-start arrival it is comes from the rules core (NmlCore.arrival_turn). GF Advanced Rulebook v3.6
## p.13 (Ambush): "Players alternate in placing Ambush units, starting with the player that activates next." Army
## books 3.6: Rapid Ambush "may be deployed at the start of any round, including the first"; Ambush Re-Deployment
## returns "at the beginning of the next round". The table's solo, hot-seat and online loops carry out the answer.


func _core() -> Object:
	return ClassDB.instantiate("NmlCore")


func _turn(q: Dictionary) -> Dictionary:
	return _core().call("arrival_turn", JSON.stringify(q))


func _unit(slot: int, uid: String, props: Dictionary = {}) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = uid
	u.unit_properties = {"player_id": slot, "name": uid, "quality": 4, "defense": 4, "ambush_reserve": true}
	u.unit_properties.merge(props, true)
	var m := ModelInstance.new()
	m.is_alive = true
	m.unit = u
	u.models.append(m)
	return u


func test_the_side_that_activates_next_lands_first_and_the_sides_alternate() -> void:
	var held := [[{"key": "a"}], [{"key": "b"}, {"key": "c"}]]
	var step := _turn({"round": 2, "opener": 2, "held": held})
	assert_int(int(step["slot"])).is_equal(2)
	assert_array(Array(step["ready"])).is_equal(["b", "c"])
	assert_int(int(_turn({"round": 2, "opener": 2, "last": 2, "held": held})["slot"])).is_equal(1)
	assert_int(int(_turn({"round": 2, "opener": 2, "last": 2, "held": held, "passed": [true, false]})["slot"])).is_equal(2)
	assert_int(int(_turn({"round": 2, "opener": 1, "held": held, "passed": [true, true]})["slot"])).is_equal(0)


func test_plain_ambush_waits_for_round_two_and_rapid_ambush_may_land_in_round_one() -> void:
	var held := [[{"key": "a"}], [{"key": "r", "rapid": true}]]
	var step := _turn({"round": 1, "opener": 1, "held": held})
	assert_int(int(step["slot"])).is_equal(2)
	assert_array(Array(step["ready"])).is_equal(["r"])
	assert_bool(bool(step["alone"])).is_true()


func test_the_table_packs_a_re_deployment_return_and_a_mission_roll_for_the_door() -> void:
	var main: Node = auto_free(load("res://scripts/main.gd").new())
	var back := _unit(1, "W", {"ambush_return_round": 3})
	var rolled := _unit(2, "M", {"mission_reserve": true, "mission_arrival_round": 4})
	var held := {1: [back], 2: [rolled]}
	assert_int(int(main.call("_arrival_ask", 2, 1, 0, held, {}).get("slot", -1))).is_equal(0)
	var r3: Dictionary = main.call("_arrival_ask", 3, 2, 0, held, {})
	assert_int(int(r3["slot"])).is_equal(1)
	assert_array(main.call("_arrival_ready_units", r3, [back])).is_equal([back])
	assert_int(int(main.call("_arrival_ask", 4, 1, 0, held, {}).get("slot", -1))).is_equal(2)
