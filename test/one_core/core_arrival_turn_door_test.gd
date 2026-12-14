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


## GF Advanced Rulebook v3.6.0 p.7: "On each new round the player that finished activating first on the last round gets
## the first turn"; p.13: "starting with the player that activates next". The table hands the FACT (who took the last
## activation) and the core names the opener; `opener` is not read then. RED on a core without `last_activator`.
func test_the_core_names_the_opener_from_the_last_activator() -> void:
	var held := [[{"key": "a"}], [{"key": "b"}]]
	for stale in [0, 1, 2]:
		assert_int(int(_turn({"round": 2, "opener": stale, "last_activator": 1, "held": held})["slot"])).is_equal(2)
		assert_int(int(_turn({"round": 2, "opener": stale, "last_activator": 2, "held": held})["slot"])).is_equal(1)
	assert_int(int(_turn({"round": 2, "opener": 2, "held": held})["slot"])).override_failure_message(
		"without the fact the door still reads `opener`").is_equal(2)


## The solo beat's opener before the door (origin/main e20ef5d05, main.gd:10924), frozen:
## `var opener: int = hs if _solo_ai_took_last_activation else ai_slot`.
static func _frozen_table_opener(latch: bool, hs: int, ai_slot: int) -> int:
	return hs if latch else ai_slot


## Drives the hand-overs the way _solo_alternate_ambush_arrivals does (the named side lands its first ready unit, then
## `last` moves on) and returns [[slot, key, alone], ...]. `last_activator` > 0 = the door path, else `opener` is read.
func _drive(main: Node, round_no: int, opener: int, last_activator: int, held_in: Dictionary) -> Array:
	var held := {1: (held_in[1] as Array).duplicate(), 2: (held_in[2] as Array).duplicate()}
	var out: Array = []
	var last := 0
	for _i in 12:
		var step: Dictionary = main.call("_arrival_ask", round_no, opener, last, held, {}, last_activator)
		var slot := int(step.get("slot", 0))
		if slot == 0:
			break
		var gu: GameUnit = main.call("_arrival_ready_units", step, held[slot])[0]
		(held[slot] as Array).erase(gu)
		out.append([slot, gu.unit_id, bool(step["alone"])])
		last = slot
	return out


## Parity witness over both facts: for each latch value, both seat assignments, rounds 2 and 3 and every mix of held
## Ambush units and a Re-Deployment return (due in round 3) per side, the whole hand-over order through the door (`last_activator`) equals the
## order the frozen table line produced. The inverted line must differ (the witness can fail).
func test_the_opener_door_matches_the_frozen_table_line_over_both_facts() -> void:
	var main: Node = auto_free(load("res://scripts/main.gd").new())
	var mixes := [[0, 0], [1, 0], [0, 1], [1, 1], [2, 1], [1, 2], [2, 2]]
	var cases := 0
	var diffs: Array = []
	var inverted_diffs := 0
	for latch in [true, false]:
		for seats in [[1, 2], [2, 1]]:
			var hs: int = seats[0]
			var ai_slot: int = seats[1]
			for round_no in [2, 3]:
				for mix in mixes:
					for back_side in [0, 1, 2]:
						var held := {1: [], 2: []}
						for slot in [1, 2]:
							for k in int(mix[slot - 1]):
								var props := {"ambush_return_round": 3} if back_side == slot and k == 0 else {}
								held[slot].append(_unit(slot, "u%d_%d" % [slot, k], props))
						var frozen := _drive(main, round_no, _frozen_table_opener(latch, hs, ai_slot), 0, held)
						var door := _drive(main, round_no, 0, ai_slot if latch else hs, held)
						var inverted := _drive(main, round_no, _frozen_table_opener(not latch, hs, ai_slot), 0, held)
						cases += 1
						if frozen != door:
							diffs.append([latch, seats, round_no, mix, back_side, frozen, door])
						inverted_diffs += int(inverted != frozen)
	print("OPENER WITNESS: %d cases, %d diffs, inverted line differs in %d" % [cases, diffs.size(), inverted_diffs])
	assert_array(diffs).override_failure_message("door vs frozen table opener: %s" % str(diffs.slice(0, 3))).is_empty()
	assert_int(inverted_diffs).override_failure_message("the witness cannot tell the opener apart").is_greater(0)


func test_two_human_modes_finish_after_one_offer_without_an_epoch_or_before_143() -> void:
	for mode in ["hotseat", "online"]:
		for opener in [1, 2]:
			var held := [[{"key": "a"}, {"key": "b"}], [{"key": "c"}, {"key": "d"}]]
			var query := {"round": 2, "opener": opener, "mode": mode, "held": held}
			assert_int(int(_turn(query)["slot"])).is_equal(opener)
			# One placement, then a refusal or a timeout leaves the other side's pool intact.
			held[opener - 1].pop_front()
			query["last"] = opener
			assert_int(int(_turn(query)["slot"])).is_equal(3 - opener)
			query["last"] = 3 - opener
			assert_int(int(_turn(query)["slot"])).is_equal(0)
			query["rules_epoch"] = 142
			assert_int(int(_turn(query)["slot"])).is_equal(0)
			query["rules_epoch"] = 143
			query["passed"] = [opener == 2, opener == 1]
			assert_int(int(_turn(query)["slot"])).is_equal(opener)
			# Solo still alternates after a placement, including when one side has passed.
			query["mode"] = "solo"
			assert_int(int(_turn(query)["slot"])).is_equal(opener)


func test_only_solo_asks_for_the_post_placement_blockers() -> void:
	var query := {"round": 2, "opener": 1, "held": [[{"key": "a"}], [{"key": "b"}]]}
	var step := _turn(query)
	assert_int(int(step["slot"])).is_equal(1)
	assert_bool(step.has("refresh_blockers")).is_false()
	for epoch in [141, 142]:
		query["solo_epoch"] = epoch
		var solo := _turn(query)
		assert_bool(solo.get("refresh_blockers", null) == (epoch == 142)).is_true()
		solo.erase("refresh_blockers")
		assert_dict(solo).is_equal(step)
