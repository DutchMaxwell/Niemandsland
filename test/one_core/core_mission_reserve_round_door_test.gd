extends GdUnitTestSuite
## D7-M (mission reserve door): who a mission reserve rule covers, which units are held, which roll the round's die and
## which a side loses with nothing on the table are the core's (NmlCore.mission_reserve_sides, mission_reserve_round).
## The witness sweeps unit facts (alive, mission reserve, held, standing on the table or on the tray) x the catalog's
## `who` x roles x recycle x rounds 1..6 against the table's filters as they stood before the door (frozen below).


func _core() -> Object:
	return ClassDB.instantiate("NmlCore")


func _unit(slot: int, uid: String, facts: Array) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": slot, "name": uid, "quality": 4, "defense": 4}
	if facts[1]:
		u.unit_properties["mission_reserve"] = true
	if facts[2]:
		u.unit_properties["ambush_reserve"] = true
	var m := ModelInstance.new()
	m.is_alive = facts[0]
	m.unit = u
	var n := Node3D.new()
	add_child(n)
	n.global_position = Vector3(0.1, 0.0, 0.1) if facts[3] else Vector3(5.0, 0.0, 0.0)   # the table or the tray
	m.node = n
	u.models.append(m)
	return u


## main.gd _solo_reserve_slots before the door.
func _frozen_slots(cfg: Dictionary) -> Array:
	var who := str(cfg.get("who", "both"))
	var out: Array = []
	for role in ["attacker", "defender"]:
		if who == "both" or who == role:
			out.append(int(SoloController.mission_roles[role]))
	return out


## main.gd _solo_recycle_reserves_lost + _solo_mission_reserve_rolls + solo_controller mission_arrival_rolls before the
## door: per covered slot {held, lost, rolls} (the loss removes the held units before the rolls). `q1` applies the lead
## ruling 10.12. Q1 (book literal: a held Ambush reserve is not on the table); false = the table as it stood.
func _frozen_round(army: OPRArmyManager, cfg: Dictionary, round_number: int, q1: bool = true) -> Array:
	var core: Object = _core()
	var out: Array = []
	var gone: Array = []
	for slot in _frozen_slots(cfg):
		var held: Array = []
		var reserves: Array = []   # q1: every held unit (mission or Ambush reserve) - the loss's count and its victims
		var on_table := 0
		for u in army.get_game_units_for_player(slot):
			var gu := u as GameUnit
			if gu == null or gu.is_destroyed():
				continue
			if bool(gu.unit_properties.get("mission_reserve", false)) and bool(gu.unit_properties.get("ambush_reserve", false)):
				held.append(gu)
				reserves.append(gu)
			elif q1 and bool(gu.unit_properties.get("ambush_reserve", false)):
				reserves.append(gu)
			else:
				on_table += 1
		if not q1:
			reserves = held
		var lost := bool(core.call("mission_reserves_lost", bool(cfg.get("recycle", false)), round_number,
				int(cfg.get("from_round", 2)), on_table, reserves.size()))
		if lost:
			gone.append_array(reserves)
		out.append({"slot": slot, "held": held, "lost": lost, "lost_units": reserves if lost else [], "rolls": []})
	if round_number < int(cfg.get("from_round", 2)):
		return out
	for side: Dictionary in out:
		for u in army.get_game_units_for_player(int(side["slot"])):
			var gu := u as GameUnit
			if gu == null or gu.is_destroyed() or gone.has(gu) or not bool(gu.unit_properties.get("mission_reserve", false)) \
					or not bool(gu.unit_properties.get("ambush_reserve", false)):
				continue
			(side["rolls"] as Array).append(gu)
	return out


func test_the_round_door_matches_the_frozen_table_filters() -> void:
	var facts: Array = []
	for i in 16:
		facts.append([i & 1 != 0, i & 2 != 0, i & 4 != 0, i & 8 != 0])
	var rosters: Array = [[]]
	for a in facts:
		rosters.append([a])
	for a in facts:
		for b in facts:
			if (a as Array).hash() <= (b as Array).hash():
				rosters.append([a, b])
	var others: Array = [[], [facts[0]], [facts[7]], [facts[15]]]
	var roles_before := SoloController.mission_roles
	var n := 0
	var lost_n := 0
	var roll_n := 0
	var diffs := 0
	var moved := 0
	for r1: Array in rosters:
		for r2: Array in others:
			var gus := {}
			var k := 0
			for slot_facts in [[1, r1], [2, r2]]:
				for f: Array in slot_facts[1]:
					var u := _unit(int(slot_facts[0]), "U%d" % k, f)
					gus[u.unit_id] = u
					k += 1
			var army: OPRArmyManager = auto_free(OPRArmyManager.new())
			army.game_units = gus
			var sc: SoloController = auto_free(SoloController.new())
			sc.army_manager = army
			for roles in [{"attacker": 1, "defender": 2}, {"attacker": 2, "defender": 1}]:
				SoloController.mission_roles = roles
				for cfg in [{"who": "both", "arrive_on": 4, "from_round": 2}, {"who": "attacker", "recycle": true,
						"arrive_on": 6, "from_round": 2}, {"who": "defender"}, {}]:
					assert_array(_frozen_slots(cfg)).is_equal(Array(_core().call("mission_reserve_sides",
						JSON.stringify(cfg), int(roles["attacker"]), int(roles["defender"]))["sides"]))
					for round_number in range(1, 7):
						var want := _frozen_round(army, cfg, round_number)
						moved += int(str(want) != str(_frozen_round(army, cfg, round_number, false)))
						var got: Dictionary = sc.mission_reserve_round(cfg, round_number)
						var got_sides: Array = (got["sides"] as Array).map(func(s: Dictionary) -> Dictionary:
							return {"slot": int(s["slot"]), "held": s["held"], "lost": bool(s["lost"]), "lost_units": s["lost_units"],
								"rolls": s["rolls"]})
						n += 1
						if str(got_sides) != str(want) or bool(got["open"]) != (round_number >= int(cfg.get("from_round", 2))) \
								or int(got["arrive_on"]) != int(cfg.get("arrive_on", 4)):
							diffs += 1
							if diffs <= 5:
								print("MISSION ROUND DIFF r1=%s r2=%s roles=%s cfg=%s round=%d door=%s table=%s" % [
									r1, r2, roles, cfg, round_number, got_sides, want])
						for s: Dictionary in want:
							lost_n += int(bool(s["lost"]))
							roll_n += (s["rolls"] as Array).size()
			for u in gus.values():
				for m in (u as GameUnit).models:
					((m as ModelInstance).node as Node).queue_free()
	SoloController.mission_roles = roles_before
	print("MISSION ROUND SWEEP cases=%d diffs=%d lost=%d rolls=%d moved_by_q1=%d" % [n, diffs, lost_n, roll_n, moved])
	assert_int(moved).override_failure_message("the Q1 ruling must move some Last Stand losses").is_greater(0)
	assert_int(diffs).is_equal(0)
	assert_int(lost_n).override_failure_message("the sweep must reach a Last Stand loss").is_greater(0)
	assert_int(roll_n).override_failure_message("the sweep must reach a roll").is_greater(0)


func test_a_held_ambush_reserve_does_not_stand_on_the_table() -> void:
	# Last Stand "no units on the table" (ruling 10.12. Q1): a plain Ambush reserve still held keeps nothing
	var q := {"reserves": {"who": "attacker", "recycle": true}, "attacker": 1, "defender": 2, "round": 3,
		"units": [[1, true, true, true], [1, true, false, true]]}
	var side: Dictionary = (_core().call("mission_reserve_round", JSON.stringify(q))["sides"] as Array)[0]
	assert_bool(bool(side["lost"])).is_true()
	assert_int(int(side["on_table"])).is_equal(0)
	assert_array(Array(side["rolls"])).is_equal([])
	assert_array(Array(side["lost_units"])).is_equal([0, 1])   # "any remaining reserves": the Ambush unit too


func test_a_malformed_query_fails_closed() -> void:
	var core := _core()
	assert_bool((core.call("mission_reserve_round", "{\"units\": 3}") as Dictionary).is_empty()).is_true()
	assert_str(str(core.call("last_error"))).is_not_empty()
	assert_bool((core.call("mission_reserve_sides", "[]", 1, 2) as Dictionary).is_empty()).is_true()
